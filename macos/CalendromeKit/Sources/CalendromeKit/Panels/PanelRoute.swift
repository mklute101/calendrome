// Port of src/gui/app/lib/route.ts, the route switch in App.tsx and the
// tab list in components/TopBar.tsx. The hash form is kept so a native
// window can open, or be opened from, the same deep links as the web GUI.

import Foundation

/// `Route` of App.tsx.
public enum AppRoute: String, Sendable, Hashable, CaseIterable {
    case week
    case tasks
    case budget
    case insights
    case wrapped

    /// The hash path: `#/`, `#/tasks`, ...
    public var path: String {
        self == .week ? "#/" : "#/\(rawValue)"
    }

    /// `useHashRoute`: prefix match, anything else is the week.
    public init(hash: String) {
        self = [.tasks, .budget, .insights, .wrapped].first { hash.hasPrefix($0.path) } ?? .week
    }
}

/// One tab of the top bar.
public struct RouteTab: Sendable, Hashable, Identifiable {
    public var route: AppRoute
    public var label: String
    public var tooltip: String
    public var isActive: Bool
    /// The cross-view link, carrying the week along (#120).
    public var href: String
    public var id: String { route.rawValue }

    /// TopBar.tsx: Week, Budget, Insights, Wrapped. Tasks has no tab; it is
    /// reached from the panel's expand link.
    public static func tabs(active: AppRoute, week: String) -> [RouteTab] {
        let specs: [(AppRoute, String, String)] = [
            (.week, Copy.TopBar.tabWeek, Copy.TopBar.tabWeekTooltip),
            (.budget, Copy.TopBar.tabBudget, Copy.TopBar.tabBudgetTooltip),
            (.insights, Copy.TopBar.tabInsights, Copy.TopBar.tabInsightsTooltip),
            (.wrapped, Copy.TopBar.tabWrapped, Copy.TopBar.tabWrappedTooltip),
        ]
        return specs.map { route, label, tooltip in
            RouteTab(route: route, label: label, tooltip: tooltip, isActive: route == active, href: RouteHash.weekHref(route.path, week: week))
        }
    }
}

/// Week-in-the-hash helpers (#120): `#/?week=2026-07-13`.
public enum RouteHash {
    private static func query(_ hash: String) -> (path: String, items: [(String, String)]) {
        guard let q = hash.firstIndex(of: "?") else { return (hash, []) }
        let path = String(hash[..<q])
        let items = hash[hash.index(after: q)...].split(separator: "&", omittingEmptySubsequences: true).map { pair -> (String, String) in
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let decode = { (s: Substring) in
                String(s).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? String(s)
            }
            return (decode(parts[0]), parts.count > 1 ? decode(parts[1]) : "")
        }
        return (path, items)
    }

    private static func isISODay(_ s: String) -> Bool {
        let c = Array(s.utf8)
        guard c.count == 10 else { return false }
        for (i, ch) in c.enumerated() {
            if i == 4 || i == 7 { if ch != 45 { return false } } else if ch < 48 || ch > 57 { return false }
        }
        return true
    }

    /// `parseWeekFromHash`: `week` from a hash, nil when absent or malformed.
    public static func parseWeek(_ hash: String) -> String? {
        guard let week = query(hash).items.first(where: { $0.0 == "week" })?.1, isISODay(week) else { return nil }
        return week
    }

    /// `parseYearFromHash`: `year` from `#/wrapped?year=YYYY`.
    public static func parseYear(_ hash: String) -> Int? {
        guard let year = query(hash).items.first(where: { $0.0 == "year" })?.1,
              year.utf8.count == 4, year.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 })
        else { return nil }
        return Int(year)
    }

    /// `hashWithWeek`: the hash with its `week` query set, or removed for nil
    /// (the "Today" reset). Other params survive; an empty hash is `#/`.
    public static func hashWithWeek(_ hash: String, _ week: String?) -> String {
        let base = hash.isEmpty ? "#/" : hash
        var (path, items) = query(base)
        if let week {
            if let index = items.firstIndex(where: { $0.0 == "week" }) {
                items[index].1 = week
                items = items.enumerated().filter { $0.offset == index || $0.element.0 != "week" }.map(\.element)
            } else {
                items.append(("week", week))
            }
        } else {
            items.removeAll { $0.0 == "week" }
        }
        if items.isEmpty { return path }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "*-._"))
        let encode = { (s: String) in
            (s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s).replacingOccurrences(of: "%20", with: "+")
        }
        return path + "?" + items.map { "\(encode($0.0))=\(encode($0.1))" }.joined(separator: "&")
    }

    /// `normalizeWeek`: a week param snapped to its Monday; nil for nil or an impossible date.
    public static func normalizeWeek(_ week: String?) -> String? {
        guard let week else { return nil }
        return PanelFormat.mondayOf(week)
    }

    /// `routeWeek`: the hash's week as a Monday.
    public static func routeWeek(_ hash: String) -> String? {
        normalizeWeek(parseWeek(hash))
    }

    /// `weekHref`: a cross-view link that carries the week along.
    public static func weekHref(_ path: String, week: String) -> String {
        hashWithWeek(path, week)
    }

    /// `wrappedHref` (lib/wrapped-deck.ts): the year arrows.
    public static func wrappedHref(year: Int) -> String {
        "#/wrapped?year=\(year)"
    }
}

/// Week navigation shared by the week, budget and insights headers.
public struct WeekNavigation: Sendable, Hashable {
    /// The Monday on show.
    public var weekStart: String

    public init(weekStart: String) {
        self.weekStart = weekStart
    }

    /// Initial week: the route's, else this week (`routeWeek() ?? getMonday(new Date())`).
    public init(hash: String = "", now: Date = Date(), timeZone: TimeZone = .current) {
        weekStart = RouteHash.routeWeek(hash) ?? PanelFormat.getMonday(now, timeZone: timeZone)
    }

    public var previous: String { PanelFormat.addDays(weekStart, -7) }
    public var next: String { PanelFormat.addDays(weekStart, 7) }

    /// `gotoToday`: the current week; the route drops its week param.
    public static func today(now: Date = Date(), timeZone: TimeZone = .current) -> String {
        PanelFormat.getMonday(now, timeZone: timeZone)
    }

    /// Budget and insights: "Oct 12 – Oct 18" from the week start.
    public var label: String { PanelFormat.weekRange(weekStart) }

    /// Week view: the payload's own range, "…" while loading.
    public static func label(for data: WeekPayload?) -> String {
        guard let data else { return Copy.TopBar.weekLoading }
        return "\(PanelFormat.date(data.start)) – \(PanelFormat.date(data.end))"
    }
}
