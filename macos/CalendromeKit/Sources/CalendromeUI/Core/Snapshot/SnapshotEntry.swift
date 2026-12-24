// No React source: the registry behind `calendrome-snap`. A feature lists
// the states of its views worth looking at; the tool renders them to PNG
// from the recorded fixtures, with no server and no clicking.

import SwiftUI
import CalendromeKit

public struct SnapshotEntry: Identifiable {
    /// `timeline`, `timeline/drag-ghost`: `--view` takes it.
    public var name: String
    public var summary: String
    /// The default canvas, in points. `--size` overrides it.
    public var size: CGSize
    /// Go here before loading, so the route's payloads are fetched.
    public var route: AppDestination?
    /// Overrides the tool's `--fixture` (`rare`, `empty`, …).
    public var fixtureSet: String?
    /// Render inside a titled window, toolbar included: the main window.
    public var chrome: Bool
    /// Builds the context itself (a dead server, a custom clock). Nil
    /// uses the tool's source.
    public var makeContext: (@MainActor () throws -> AppContext)?
    /// Runs before the payloads load: set prefs, the layout, the route.
    public var prepare: (@MainActor (AppContext) async -> Void)?
    /// Runs after the view was laid out once: start a drag, open a
    /// picker, anything that needs measured frames. The view settles
    /// again before the picture is taken.
    public var afterLayout: (@MainActor (AppContext) async -> Void)?
    public var view: @MainActor (AppContext) -> AnyView

    public var id: String { name }

    public static let defaultSize = CGSize(width: 1100, height: 760)

    public init<Content: View>(
        name: String,
        summary: String,
        size: CGSize = SnapshotEntry.defaultSize,
        route: AppDestination? = nil,
        fixtureSet: String? = nil,
        chrome: Bool = false,
        makeContext: (@MainActor () throws -> AppContext)? = nil,
        prepare: (@MainActor (AppContext) async -> Void)? = nil,
        afterLayout: (@MainActor (AppContext) async -> Void)? = nil,
        @ViewBuilder view: @escaping @MainActor (AppContext) -> Content
    ) {
        self.name = name
        self.summary = summary
        self.size = size
        self.route = route
        self.fixtureSet = fixtureSet
        self.chrome = chrome
        self.makeContext = makeContext
        self.prepare = prepare
        self.afterLayout = afterLayout
        self.view = { AnyView(view($0)) }
    }
}

@MainActor
public enum SnapshotRegistry {
    /// Core's entries, then each feature's, in directory order.
    public static var entries: [SnapshotEntry] {
        CoreSnapshots.entries
            + TimelineFeature.snapshots
            + PanelsFeature.snapshots
            + ViewsFeature.snapshots
            + ShellFeature.snapshots
            + TerminalFeature.snapshots
            + WidgetsFeature.snapshots
    }

    public static func entry(named name: String) -> SnapshotEntry? {
        entries.first { $0.name == name }
    }
}

/// Where a snapshot's data comes from.
public enum SnapshotSource: Sendable, Hashable {
    /// The recorded fixtures: `demo`, `after-writes`, `rare`, `empty`, `lossy`.
    case fixtures(String)
    /// A sandbox server. Port 3737 is refused.
    case live(URL)
}

public struct SnapshotRequest: Sendable {
    public var source: SnapshotSource = .fixtures(FixtureTransport.defaultSet)
    public var size: CGSize?
    public var appearance: ThemeScheme = .light
    public var scale: Double = 2
    /// Seconds to let the view settle before the picture.
    public var settle: Double = 0.35
    /// The frozen clock. Nil is the demo's Friday 08:45 New York.
    public var now: Date?
    public var zone: ViewerZone?
    /// Any day of the week to show. Nil is the clock's week.
    public var week: String?
    public var category: CategoryView?

    public init() {}
}

public enum SnapshotError: Error, CustomStringConvertible {
    case unknownView(String)
    case productionPort
    case renderFailed

    public var description: String {
        switch self {
        case .unknownView(let name): "no snapshot entry named '\(name)'; run with --list"
        case .productionPort: "port 3737 is the user's real server: point --live at a sandbox"
        case .renderFailed: "the view produced no bitmap"
        }
    }
}

@MainActor
public enum SnapshotRunner {
    /// Renders one entry to PNG data.
    public static func render(_ entry: SnapshotEntry, _ request: SnapshotRequest = SnapshotRequest()) async throws -> Data {
        let context = try entry.makeContext?() ?? makeContext(entry, request)
        if let category = request.category { context.store.categoryView = category }
        if let route = entry.route { context.router.go(route) }
        await entry.prepare?(context)
        // One load, no polling: the picture is of a fixed state.
        await context.store.refetch()
        let size = request.size ?? entry.size
        return try await SnapshotRenderer.render(
            SnapshotCanvas { entry.view(context) }.appContext(context),
            size: size, appearance: request.appearance, scale: request.scale,
            settle: request.settle, chrome: entry.chrome
        ) {
            await entry.afterLayout?(context)
        }
    }

    public static func render(view name: String, _ request: SnapshotRequest = SnapshotRequest()) async throws -> Data {
        guard let entry = SnapshotRegistry.entry(named: name) else { throw SnapshotError.unknownView(name) }
        return try await render(entry, request)
    }

    static func makeContext(_ entry: SnapshotEntry, _ request: SnapshotRequest) throws -> AppContext {
        var options = LaunchOptions(environment: [:])
        options.week = request.week
        options.skipOnboarding = true
        let now = request.now ?? AppContext.demoNow
        let zone = request.zone ?? AppContext.demoZone
        switch request.source {
        case .fixtures(let set):
            return try AppContext.fixtures(set: entry.fixtureSet ?? set, now: now, zone: zone, options: options)
        case .live(let url):
            guard let port = url.port, port != CalendromeAPI.defaultPort else { throw SnapshotError.productionPort }
            options.environment = ["CALENDROME_GUI_PORT": String(port)]
            return AppContext(
                options: options, prefs: .ephemeral(), clockSource: .fixed(now), zone: zone, monitorsEscape: false
            )
        }
    }
}

/// The page a lone view is drawn on: the theme's background, edge to edge.
struct SnapshotCanvas<Content: View>: View {
    @Environment(\.theme) private var theme
    @ViewBuilder let content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.color(.bg))
    }
}
