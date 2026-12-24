// Replaces `useHashRoute` in App.tsx and the hash links of lib/route.ts.
// A destination is Kit's AppRoute plus the week view's layout; a deep link
// is the SPA's hash behind a `calendrome://` scheme.

import Foundation
import Observation
import CalendromeKit

/// Where the main window can be.
public enum AppDestination: String, Sendable, Hashable, CaseIterable, Identifiable {
    case timeline, compact, tasks, budget, insights, wrapped

    public var id: String { rawValue }

    /// The SPA route this is.
    public var route: AppRoute {
        switch self {
        case .timeline, .compact: .week
        case .tasks: .tasks
        case .budget: .budget
        case .insights: .insights
        case .wrapped: .wrapped
        }
    }

    /// The week view's layout, nil off the week route.
    public var viewMode: WeekViewMode? {
        switch self {
        case .timeline: .timeline
        case .compact: .compact
        default: nil
        }
    }

    public init(route: AppRoute, viewMode: WeekViewMode) {
        switch route {
        case .week: self = viewMode == .compact ? .compact : .timeline
        case .tasks: self = .tasks
        case .budget: self = .budget
        case .insights: self = .insights
        case .wrapped: self = .wrapped
        }
    }

    public var title: String {
        switch self {
        case .timeline: "Week"
        case .compact: "Compact"
        case .tasks: "Tasks"
        case .budget: Copy.TopBar.tabBudget
        case .insights: Copy.TopBar.tabInsights
        case .wrapped: Copy.TopBar.tabWrapped
        }
    }

    /// SF Symbol for the sidebar and menus.
    public var symbol: String {
        switch self {
        case .timeline: "calendar.day.timeline.left"
        case .compact: "rectangle.split.3x1"
        case .tasks: "checklist"
        case .budget: "chart.bar.doc.horizontal"
        case .insights: "chart.line.uptrend.xyaxis"
        case .wrapped: "sparkles.rectangle.stack"
        }
    }

    /// Whether the selected week means anything here (`RouteTab` carries
    /// it to Week, Budget and Insights).
    public var usesWeek: Bool {
        switch self {
        case .timeline, .compact, .budget, .insights: true
        case .tasks, .wrapped: false
        }
    }
}

/// A parsed `calendrome://` link.
public struct DeepLink: Sendable, Hashable {
    public var destination: AppDestination
    /// Any day of the week to show.
    public var week: String?
    /// `calendrome://wrapped?year=2026`
    public var year: Int?
    /// `calendrome://command/<id>`: run a navigation command (`allowsCommand`).
    public var command: String?

    public static let scheme = "calendrome"

    /// The commands a link may run. Anyone can hand the app a
    /// `calendrome://` URL (a chat message, a calendar invite, a web
    /// page), so a link only ever navigates: no writes, no leaving the
    /// work view, nothing that starts a process. The menus, the palette
    /// and the automation script run everything else.
    public static func allowsCommand(_ id: String) -> Bool {
        if id.hasPrefix("go.") { return true }
        return ["week.previous", "week.next", "week.today", "week.refresh"].contains(id)
    }

    /// Accepted forms:
    /// `calendrome://timeline`, `calendrome://week?week=2026-10-12` (the
    /// stored layout), `calendrome://compact`, `calendrome://tasks`,
    /// `calendrome://budget?week=…`, `calendrome://insights?week=…`,
    /// `calendrome://wrapped?year=2026`, `calendrome://command/<id>`, and
    /// the SPA's own hash, `calendrome://#/budget?week=…`.
    public init?(url: URL, viewMode: WeekViewMode = .timeline) {
        guard url.scheme?.lowercased() == Self.scheme else { return nil }
        let raw = url.absoluteString.dropFirst("\(Self.scheme):".count)
        var rest = String(raw.drop { $0 == "/" })
        if rest.hasPrefix("#") { rest = String(rest.dropFirst().drop { $0 == "/" }) }
        let head = rest.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        let parts = head.split(separator: "/").map(String.init)
        let hash = "#/" + rest
        let name = parts.first?.lowercased() ?? ""
        command = nil
        switch name {
        case "", "week":
            destination = AppDestination(route: .week, viewMode: viewMode)
        case "command":
            guard parts.count > 1 else { return nil }
            destination = AppDestination(route: .week, viewMode: viewMode)
            command = parts.dropFirst().joined(separator: "/")
        default:
            guard let destination = AppDestination(rawValue: name) else { return nil }
            self.destination = destination
        }
        week = RouteHash.routeWeek(hash)
        year = RouteHash.parseYear(hash)
    }

    public init(destination: AppDestination, week: String? = nil, year: Int? = nil) {
        self.destination = destination
        self.week = week
        self.year = year
        command = nil
    }

    /// The link for a place in the app: what a notification or a widget opens.
    public var url: URL {
        var components = URLComponents()
        components.scheme = Self.scheme
        components.host = destination.rawValue
        var items: [URLQueryItem] = []
        if let week { items.append(URLQueryItem(name: "week", value: week)) }
        if let year { items.append(URLQueryItem(name: "year", value: String(year))) }
        if !items.isEmpty { components.queryItems = items }
        return components.url ?? URL(string: "\(Self.scheme)://\(destination.rawValue)")!
    }
}

@MainActor
@Observable
public final class AppRouter {
    /// One history entry. The week rides along, as it does in the SPA's hash (#120).
    public struct Entry: Sendable, Hashable {
        public var destination: AppDestination
        public var week: String
        public var year: Int?
    }

    public private(set) var destination: AppDestination
    public private(set) var back: [Entry] = []
    public private(set) var forward: [Entry] = []
    public var canGoBack: Bool { !back.isEmpty }
    public var canGoForward: Bool { !forward.isEmpty }

    @ObservationIgnored private let store: AppStore
    /// Runs a `calendrome://command/<id>` link. `AppContext` wires it to the registry.
    @ObservationIgnored public var performCommand: (@MainActor (String) -> Void)?

    public init(store: AppStore, destination: AppDestination? = nil) {
        self.store = store
        let start = destination ?? AppDestination(route: .week, viewMode: store.viewMode)
        self.destination = start
        apply(start, year: nil)
    }

    private var entry: Entry {
        Entry(destination: destination, week: store.weekStart, year: store.wrappedYear)
    }

    /// Goes somewhere, pushing where we were onto the back stack. Going
    /// to `.timeline` or `.compact` also stores the layout pref, as the
    /// SPA's segmented control does.
    public func go(_ destination: AppDestination, week: String? = nil, year: Int? = nil) {
        let before = entry
        if let week { store.setWeek(week) }
        apply(destination, year: year)
        if entry != before {
            back.append(before)
            forward.removeAll()
        }
    }

    /// Week navigation is the store's (`showPreviousWeek`, `setWeek`, …):
    /// like the SPA's `replaceState`, it adds no history entry.
    public func goBack() {
        guard let target = back.popLast() else { return }
        forward.append(entry)
        restore(target)
    }

    public func goForward() {
        guard let target = forward.popLast() else { return }
        back.append(entry)
        restore(target)
    }

    /// Opens a `calendrome://` link. False when it is not one of ours,
    /// or names a command a link may not run (`DeepLink.allowsCommand`).
    @discardableResult
    public func open(_ url: URL) -> Bool {
        guard let link = DeepLink(url: url, viewMode: store.viewMode) else { return false }
        if let command = link.command {
            guard DeepLink.allowsCommand(command) else {
                AppLog.debug("router: refused link command \(command)")
                return false
            }
            performCommand?(command)
            return true
        }
        go(link.destination, week: link.week, year: link.year)
        return true
    }

    /// The link to the current place.
    public var link: DeepLink {
        DeepLink(
            destination: destination,
            week: destination.usesWeek ? store.weekStart : nil,
            year: destination == .wrapped ? store.wrappedYear : nil
        )
    }

    private func restore(_ target: Entry) {
        store.setWeek(target.week)
        apply(target.destination, year: target.year)
    }

    private func apply(_ destination: AppDestination, year: Int?) {
        self.destination = destination
        if let mode = destination.viewMode { store.viewMode = mode }
        store.setRoute(destination.route, wrappedYear: destination == .wrapped ? year : nil)
    }
}
