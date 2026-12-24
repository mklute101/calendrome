// No React source: the composition root. One object owns the store and
// every seam, and puts them all in the SwiftUI Environment.

import SwiftUI
import Observation
import CalendromeKit

@MainActor
@Observable
public final class AppContext {
    public let options: LaunchOptions
    public let prefs: Prefs
    public let clock: AppClock
    public let toasts: ToastCenter
    public let store: AppStore
    public let router: AppRouter
    public let commands: CommandRegistry
    public let drag: PlacementDragCoordinator
    public let layout: WindowLayout
    public let picker: PlacePickerPresentation
    /// Where the server is and what the terminal runs. Settings edits it.
    public var endpoint: ServerEndpoint
    /// The terminal pane's API. The Terminal feature replaces the default.
    public var terminal: any TerminalBridge
    /// The Shell replaces the default with the real supervisor.
    public var supervisor: any ServerSupervising

    /// - Parameters:
    ///   - zone: nil is the system's zone, followed when it changes.
    ///   - transport: nil talks HTTP to `endpoint`; tests and snapshots pass a stub.
    ///   - clockSource: nil reads `CALENDROME_APP_NOW`, else the system clock.
    ///   - registersFeatures: false skips the features' `register` hooks.
    public init(
        options: LaunchOptions = LaunchOptions(environment: [:]),
        prefs: Prefs? = nil,
        transport: (any HTTPTransport)? = nil,
        clockSource: ClockSource? = nil,
        zone: ViewerZone? = nil,
        poller: FreshnessPoller? = nil,
        monitorsEscape: Bool = true,
        registersFeatures: Bool = true
    ) {
        self.options = options
        let prefs = prefs ?? options.makePrefs()
        self.prefs = prefs
        if options.resetDefaults { prefs.reset() }
        if options.resetOnboarding { prefs.onboarded = false }

        let endpoint = ServerEndpoint.resolve(environment: options.environment, prefs: prefs)
        self.endpoint = endpoint
        let api: CalendromeAPI
        if let transport {
            api = CalendromeAPI(baseURL: transport is FixtureTransport ? FixtureTransport.baseURL : endpoint.baseURL, transport: transport)
        } else {
            api = CalendromeAPI(baseURL: endpoint.baseURL)
        }

        // No zone given: the system's, followed when it changes.
        let clock = AppClock(
            source: clockSource ?? .environment(options.environment), zone: zone ?? .current,
            followsSystemZone: zone == nil
        )
        self.clock = clock
        let toasts = ToastCenter()
        self.toasts = toasts
        let store = AppStore(api: api, prefs: prefs, clock: clock, toasts: toasts, week: options.week, poller: poller)
        self.store = store
        router = AppRouter(store: store, destination: options.destination)
        commands = CommandRegistry()
        drag = PlacementDragCoordinator(zone: clock.zone, monitorsEscape: monitorsEscape)
        let layout = WindowLayout(prefs: prefs)
        if options.skipOnboarding { layout.onboardingPresented = false }
        self.layout = layout
        picker = PlacePickerPresentation()
        terminal = PendingTerminalBridge { [weak layout] in layout?.terminalVisible = true }
        supervisor = NoServerSupervisor()

        wire()
        CoreCommands.register(in: self)
        if registersFeatures { FeatureRegistry.registerAll(in: self) }
    }

    /// A context on the recorded fixtures, its clock frozen in the demo
    /// week: snapshots and UI tests. Nothing touches a server or the
    /// user's preferences.
    public static func fixtures(
        set: String = FixtureTransport.defaultSet,
        now: Date = AppContext.demoNow,
        zone: ViewerZone = AppContext.demoZone,
        options: LaunchOptions = LaunchOptions(environment: [:]),
        registersFeatures: Bool = true
    ) throws -> AppContext {
        var options = options
        options.skipOnboarding = true
        return AppContext(
            options: options,
            prefs: .ephemeral(),
            transport: try FixtureTransport(set: set),
            clockSource: .fixed(now),
            zone: zone,
            monitorsEscape: false,
            registersFeatures: registersFeatures
        )
    }

    /// `CALENDROME_NOW` of the recorded fixtures: Fri 2026-10-16, 12:45 UTC.
    public static let demoNow = Date(timeIntervalSince1970: 1_792_154_700)
    /// The demo story is told in New York time (08:45 on that Friday).
    public static let demoZone = ViewerZone(TimeZone(identifier: "America/New_York") ?? .current)

    private func wire() {
        // A drag past its threshold pauses the freshness poll.
        drag.onDraggingChange = { [weak store] dragging in store?.setDragging(dragging) }
        // A valid drop: Kit plans it, the store runs it.
        drag.onDrop = { [weak self] source, target in self?.drop(source, at: target) }
        router.performCommand = { [weak commands] id in commands?.perform(id) }
        // A drop is timed in the viewer's zone as it is now.
        clock.onZoneChange { [weak drag] zone in drag?.zone = zone }
        // The picker is anchored to a slot of the week and grid on screen:
        // when either changes it closes, so a pick can never land in the
        // week the user left.
        var shown = PickerScope(store)
        store.onSelectionChange { [weak store, weak picker] in
            guard let store else { return }
            let now = PickerScope(store)
            if now != shown { picker?.close() }
            shown = now
        }
    }

    // MARK: The two placement paths (WeekView.tsx onDrop / onPick…)

    /// What a drop does. The coordinator calls it; a script may too.
    public func drop(_ source: TimelineDragSource, at target: TimelineDropTarget) {
        guard let days = store.dayBuckets,
              let plan = TimelinePlanner.drop(source, at: target, days: days, zone: store.zone)
        else { return }
        Task { await store.run(plan) }
    }

    /// A row picked in the empty-slot picker: place it at the open
    /// anchor, then close the picker.
    public func pick(_ item: PickerRow.Item) {
        defer { picker.close() }
        guard let anchor = picker.anchor, let days = store.dayBuckets,
              let plan = TimelinePlanner.pick(item, at: anchor, days: days, zone: store.zone)
        else { return }
        Task { await store.run(plan) }
    }
}

/// What an open place picker is anchored to.
private struct PickerScope: Equatable {
    var week: String
    var route: AppRoute
    var viewMode: WeekViewMode

    @MainActor init(_ store: AppStore) {
        week = store.weekStart
        route = store.activeRoute
        viewMode = store.viewMode
    }
}

extension View {
    /// Everything a feature view reads, in one modifier. Applied by the
    /// scenes and by the snapshot renderer; a feature never calls it.
    public func appContext(_ context: AppContext) -> some View {
        self
            .environment(context)
            .environment(context.store)
            .environment(context.clock)
            .environment(context.router)
            .environment(context.commands)
            .environment(context.drag)
            .environment(context.layout)
            .environment(context.picker)
            .environment(context.toasts)
            .themed(context.store.themePref)
    }
}
