// Replaces hooks/useWeekData.ts, useTasksData.ts, usePolling.ts and the
// state that WeekView.tsx, BudgetView.tsx, InsightsView.tsx, WrappedView.tsx
// and TasksPage.tsx each keep: one store for every payload, the selected
// week, the prefs, the freshness poll and the write path.

import Foundation
import Observation
import CalendromeKit

/// What the shell shows about the GUI server.
public enum ServerReachability: Sendable, Hashable {
    /// Nothing has answered yet.
    case connecting
    case up
    /// No HTTP response: the server is not running, or not on this port.
    case down(message: String)

    public var isUp: Bool { self == .up }
}

/// One payload: the last good value, the last error, and whether a fetch
/// is out. A failed refetch keeps the old value, as the SPA does.
public struct Loadable<Value: Sendable>: Sendable {
    public var value: Value?
    public var error: String?
    public var isLoading = false
    var sequence = FetchSequence()

    public init(_ value: Value? = nil) {
        self.value = value
    }
}

@MainActor
@Observable
public final class AppStore {
    /// Everything the server serves. A route asks for a subset.
    public enum Resource: String, Sendable, Hashable, CaseIterable {
        case projects, week, tasks, weekPlan, envelopes, moves, supply
        case insights, wrapped, categories, agentTasks, agentRuns, health
        /// The week holding today, when it is not the selected one: feeds `nowPlaying`.
        case currentWeek
    }

    // MARK: Dependencies

    public let api: CalendromeAPI
    public let prefs: Prefs
    public let clock: AppClock
    public let toasts: ToastCenter
    public var zone: ViewerZone { clock.zone }
    @ObservationIgnored private let poller: FreshnessPoller

    // MARK: Selection and prefs

    /// The selected week's Monday. Change it with `setWeek`, `showPreviousWeek`,
    /// `showNextWeek`, `showToday`.
    public private(set) var weekStart: String
    /// True until the user picks a week: the selection then follows the
    /// clock across a Monday midnight.
    public private(set) var followsToday = true
    public var navigation: WeekNavigation { WeekNavigation(weekStart: weekStart) }

    /// Work by default, so a screen-share never shows personal items.
    public var categoryView: CategoryView {
        didSet {
            guard categoryView != oldValue else { return }
            prefs.categoryView = categoryView
            selectionChanged()
            if activeRoute == .wrapped { Task { await load(.wrapped) } }
        }
    }

    public var viewMode: WeekViewMode {
        didSet {
            guard viewMode != oldValue else { return }
            prefs.viewMode = viewMode
            selectionChanged()
        }
    }

    public var railCollapsed: Bool {
        didSet {
            guard railCollapsed != oldValue else { return }
            prefs.railCollapsed = railCollapsed
            selectionChanged()
        }
    }

    public var themePref: ThemePref {
        didSet { if themePref != oldValue { prefs.theme = themePref } }
    }

    /// The route whose payloads are kept fresh. `AppRouter` sets it.
    public private(set) var activeRoute: AppRoute = .week
    /// `#/wrapped?year=`: nil is the server's default year.
    public private(set) var wrappedYear: Int?

    // MARK: Payloads (read; write only for an optimistic overlay)

    public var projects = Loadable<[Project]>()
    /// Built from `projects`; empty until they load.
    public private(set) var meta = ProjectMeta()
    public var week = Loadable<WeekPayload>()
    public var tasks = Loadable<[TaskItem]>()
    public var weekPlan = Loadable<WeekPlanPayload>()
    public var envelopes = Loadable<EnvelopesPayload>()
    public var moves = Loadable<MovesPayload>()
    public var supply = Loadable<SupplyPayload>()
    public var insights = Loadable<InsightsPayload>()
    public var wrapped = Loadable<WrappedPayload>()
    public var categories = Loadable<[ProjectCategory]>()
    public var agentTasks = Loadable<AgentTasksPayload>()
    public var agentRuns = Loadable<AgentRunsPayload>()
    public var health = Loadable<HealthReport>()
    public var currentWeek = Loadable<WeekPayload>()

    // MARK: Server and activity

    public private(set) var reachability: ServerReachability = .connecting
    /// Writes in flight.
    public private(set) var mutatingCount = 0
    public var isMutating: Bool { mutatingCount > 0 }
    /// A drag past its threshold. `PlacementDragCoordinator` sets it.
    public private(set) var isDragging = false
    /// Open editors (an assign field, a pull menu): `beginEditing` / `endEditing`.
    public private(set) var editingCount = 0
    public var isEditing: Bool { editingCount > 0 }
    /// `usePolling(…, dragActive || mutating)` plus BudgetView's `editing !== null`.
    public var isPollingPaused: Bool { isDragging || isMutating || isEditing }
    public private(set) var isStarted = false

    /// Resources kept fresh whatever the route. `require(_:)` adds one.
    public private(set) var pinned: Set<Resource> = []

    @ObservationIgnored private var events: Task<Void, Never>?
    @ObservationIgnored private var pauseChain: Task<Void, Never>?
    @ObservationIgnored private var optimisticBase: WeekPayload?
    @ObservationIgnored private var projectsLoad: Task<Void, Never>?
    /// The clock crossed into a new week while something was in progress.
    @ObservationIgnored private var weekRollPending = false
    @ObservationIgnored private var selectionObservers: [@MainActor () -> Void] = []

    /// - Parameters:
    ///   - week: the Monday to open on; nil is the clock's current week.
    ///   - poller: injected by tests; defaults to one on `api`.
    public init(
        api: CalendromeAPI,
        prefs: Prefs,
        clock: AppClock,
        toasts: ToastCenter = ToastCenter(),
        week: String? = nil,
        poller: FreshnessPoller? = nil
    ) {
        self.api = api
        self.prefs = prefs
        self.clock = clock
        self.toasts = toasts
        self.poller = poller ?? FreshnessPoller(api: api)
        categoryView = prefs.categoryView
        viewMode = prefs.viewMode
        railCollapsed = prefs.railCollapsed
        themePref = prefs.theme
        if let monday = RouteHash.normalizeWeek(week) {
            weekStart = monday
            followsToday = monday == clock.currentMonday
        } else {
            weekStart = clock.currentMonday
        }
        clock.onDayChange { [weak self] _ in self?.dayChanged() }
    }

    // MARK: Lifecycle

    /// First load, the freshness poll and the clock. Idempotent.
    public func start() {
        guard !isStarted else { return }
        isStarted = true
        clock.start()
        let poller = poller
        events = Task { [weak self] in
            let stream = await poller.events()
            await poller.start()
            for await event in stream {
                guard let self else { return }
                await self.handle(event)
            }
        }
        Task { await refetch() }
    }

    public func stop() {
        guard isStarted else { return }
        isStarted = false
        events?.cancel()
        events = nil
        clock.stop()
        let poller = poller
        Task { await poller.stop() }
    }

    /// The wake signal: the window became key, the app became active, the
    /// Mac woke. Ticks the clock and checks the version stamp now.
    public func wake() async {
        await clock.wake()
        await poller.checkNow()
    }

    /// One version check outside the timer. A changed stamp refetches.
    public func checkFreshness() async {
        await poller.checkNow()
    }

    func handle(_ event: FreshnessEvent) async {
        switch event {
        case .changed:
            await refetch()
        case .reachability(true):
            let wasDown = reachability != .up
            reachability = .up
            if wasDown { await refetch() }
        case .reachability(false):
            reachability = .down(message: Self.downMessage(api.baseURL))
        }
    }

    static func downMessage(_ url: URL) -> String {
        "The calendrome server is not answering at \(url.host ?? "127.0.0.1"):\(url.port ?? CalendromeAPI.defaultPort)."
    }

    private func dayChanged() {
        rollWeek()
        Task { await refetch() }
    }

    /// Follows the clock into a new week, but never out from under a
    /// drag, a write or an open editor: the jump waits until they end.
    private func rollWeek() {
        guard followsToday, weekStart != clock.currentMonday else {
            weekRollPending = false
            return
        }
        if isPollingPaused {
            weekRollPending = true
            return
        }
        weekRollPending = false
        weekStart = clock.currentMonday
        weekPlan.value = nil
        selectionChanged()
    }

    /// Called, synchronously, whenever the week, the route, the category
    /// view or the rail's collapse changes: whoever holds an editor that
    /// belongs to the old selection closes it here.
    public func onSelectionChange(_ observer: @escaping @MainActor () -> Void) {
        selectionObservers.append(observer)
    }

    private func selectionChanged() {
        for observer in selectionObservers { observer() }
    }

    // MARK: Week and route

    /// Selects a week (any day of it). The SPA's `gotoWeek`.
    public func setWeek(_ week: String) {
        guard let monday = RouteHash.normalizeWeek(week) else { return }
        // Coming back to the current week (Back, next after previous, a
        // notification's Open) is not a pick: keep following the clock.
        followsToday = monday == clock.currentMonday
        select(monday)
    }

    public func showPreviousWeek() { setWeek(navigation.previous) }
    public func showNextWeek() { setWeek(navigation.next) }

    /// The SPA's `gotoToday`: back to the current week, following the clock.
    public func showToday() {
        followsToday = true
        select(clock.currentMonday)
    }

    private func select(_ monday: String) {
        guard monday != weekStart else { return }
        weekStart = monday
        // WeekView.tsx clears the plan on a week change; the bar hides
        // until the new one arrives.
        weekPlan.value = nil
        selectionChanged()
        Task { await refetch() }
    }

    /// `AppRouter` calls this; a view navigates through the router.
    public func setRoute(_ route: AppRoute, wrappedYear year: Int? = nil) {
        let changed = route != activeRoute || year != wrappedYear
        activeRoute = route
        wrappedYear = year
        if changed { selectionChanged() }
        if changed, isStarted { Task { await refetch() } }
    }

    /// The payloads a route shows, as each SPA view fetches them.
    public static func resources(for route: AppRoute) -> Set<Resource> {
        switch route {
        case .week: [.projects, .week, .tasks, .weekPlan]
        case .tasks: [.projects, .tasks]
        case .budget: [.projects, .envelopes, .moves, .supply]
        case .insights: [.projects, .insights]
        // Projects ride along: the menu bar and the Dock filter the
        // current week through them whatever the route.
        case .wrapped: [.projects, .wrapped]
        }
    }

    /// Payloads that mean nothing without the projects: every one the
    /// category view filters. They are never fetched ahead of them.
    static let projectIndependent: Set<Resource> = [.projects, .wrapped, .categories, .health]

    /// What `refetch()` loads now.
    public var activeResources: Set<Resource> {
        var set = Self.resources(for: activeRoute).union(pinned)
        // The selected week already is the current one: no second fetch.
        if set.contains(.week), weekStart == clock.currentMonday {
            set.remove(.currentWeek)
        } else {
            set.insert(.currentWeek)
        }
        return set
    }

    /// Keeps a resource fresh on every route (the menu bar needs the
    /// tasks, a badge needs the agent runs) and loads it now.
    public func require(_ resource: Resource) {
        guard !pinned.contains(resource) else { return }
        pinned.insert(resource)
        Task { await load(resource) }
    }

    public func release(_ resource: Resource) {
        pinned.remove(resource)
    }

    // MARK: Loading

    /// The SPA's `refetchAll`: every payload the active route shows, in
    /// parallel. Server truth replaces any optimistic overlay.
    public func refetch() async {
        await load(activeResources)
    }

    /// The SPA loads projects and the week as one unit (`Promise.all` in
    /// useWeekData.ts) and shows neither when either fails. Here the
    /// projects go first and the rest follow only on fresh projects, so
    /// the work view never filters a week through missing or stale
    /// metadata: an unknown project reads as "work".
    public func load(_ resources: Set<Resource>) async {
        var rest = resources
        if rest.remove(.projects) != nil || !rest.isSubset(of: Self.projectIndependent) {
            await loadProjects()
        }
        await withTaskGroup(of: Void.self) { group in
            for resource in rest {
                group.addTask { await self.load(resource, projectsChecked: true) }
            }
        }
    }

    public func load(_ resource: Resource) async {
        await load(resource, projectsChecked: false)
    }

    /// One projects fetch at a time; a second caller waits for the first.
    private func loadProjects() async {
        if let projectsLoad {
            await projectsLoad.value
            return
        }
        let api = api
        let task = Task { [weak self] in
            guard let self else { return }
            await self.fetch(\.projects) { try await api.fetchProjects() }
            if let list = self.projects.value {
                let next = ProjectMeta(projects: list)
                if next != self.meta { self.meta = next }
            }
        }
        projectsLoad = task
        await task.value
        projectsLoad = nil
    }

    /// The projects answered and nothing failed since.
    private var projectsAreFresh: Bool { projects.value != nil && projects.error == nil }

    private func load(_ resource: Resource, projectsChecked: Bool) async {
        let api = api
        let week = weekStart
        if resource == .projects {
            await loadProjects()
            return
        }
        if !Self.projectIndependent.contains(resource) {
            if !projectsChecked, !projectsAreFresh { await loadProjects() }
            guard projectsAreFresh else {
                // Fail closed: keep what was there (it matches the old
                // projects) and say why nothing newer is shown.
                setError(projects.error ?? Self.downMessage(api.baseURL), for: resource)
                return
            }
        }
        switch resource {
        case .projects:
            break
        case .week:
            let applied = await fetch(\.week) { try await api.fetchWeek(start: week) }
            // Only an answer that became the value retires the rollback
            // base: a fetch dropped as stale says nothing about the write.
            if applied { optimisticBase = nil }
        case .tasks:
            await fetch(\.tasks) { try await api.fetchTasks().tasks }
        case .weekPlan:
            await fetch(\.weekPlan) { try await api.fetchWeekPlan(week: week) }
            // "The grid's own error line covers a dead server; the bar just hides."
            if weekPlan.error != nil { weekPlan.value = nil }
        case .envelopes:
            await fetch(\.envelopes) { try await api.fetchEnvelopes(week: week) }
        case .moves:
            await fetch(\.moves) { try await api.fetchMoves(week: week) }
        case .supply:
            await fetch(\.supply) { try await api.fetchSupply(week: week) }
        case .insights:
            await fetch(\.insights) { try await api.fetchInsights(week: week, weeks: InsightsViewModel.trendWeeks) }
        case .wrapped:
            let year = wrappedYear
            let category = categoryView.wrappedCategory
            await fetch(\.wrapped) { try await api.fetchWrapped(year: year, category: category) }
        case .categories:
            await fetch(\.categories) { try await api.fetchCategories() }
        case .agentTasks:
            await fetch(\.agentTasks) { try await api.fetchAgentTasks() }
        case .agentRuns:
            await fetch(\.agentRuns) { try await api.fetchAgentRuns() }
        case .health:
            await fetch(\.health) { try await api.fetchHealth() }
        case .currentWeek:
            let monday = clock.currentMonday
            await fetch(\.currentWeek) { try await api.fetchWeek(start: monday) }
        }
    }

    /// One sequence-guarded fetch: a response that a newer fetch overtook
    /// is dropped (`if (mySeq !== seq.current) return`).
    private func setError(_ message: String, for resource: Resource) {
        switch resource {
        case .projects, .wrapped, .categories, .health: break
        case .week: week.error = message
        case .tasks: tasks.error = message
        case .weekPlan: weekPlan.value = nil
        case .envelopes: envelopes.error = message
        case .moves: moves.error = message
        case .supply: supply.error = message
        case .insights: insights.error = message
        case .agentTasks: agentTasks.error = message
        case .agentRuns: agentRuns.error = message
        case .currentWeek: currentWeek.error = message
        }
    }

    /// Returns whether the answer became the slot's value.
    @discardableResult
    private func fetch<Value: Sendable>(
        _ slot: ReferenceWritableKeyPath<AppStore, Loadable<Value>>,
        _ operation: @Sendable () async throws -> Value
    ) async -> Bool {
        let token = self[keyPath: slot].sequence.begin()
        self[keyPath: slot].isLoading = true
        do {
            let value = try await operation()
            guard self[keyPath: slot].sequence.isCurrent(token) else { return false }
            self[keyPath: slot].value = value
            self[keyPath: slot].error = nil
            self[keyPath: slot].isLoading = false
            if reachability != .up { reachability = .up }
            return true
        } catch {
            guard self[keyPath: slot].sequence.isCurrent(token) else { return false }
            self[keyPath: slot].isLoading = false
            let apiError = error as? CalendromeAPIError
            if apiError?.isCancelled == true || error is CancellationError { return false }
            self[keyPath: slot].error = apiError?.message ?? error.localizedDescription
            if apiError?.isServerUnreachable == true {
                reachability = .down(message: Self.downMessage(api.baseURL))
                // The poller only reports transitions it saw itself: tell
                // it, so its next success announces the server is back
                // and the store refetches.
                await poller.noteUnreachable()
            }
            return false
        }
    }

    // MARK: Derived

    /// The week payload through the category view (`filterWeekData`).
    public var filteredWeek: WeekPayload? {
        week.value.map { categoryView.filter($0, meta: meta) }
    }

    /// `buildDays`: what `TimelinePlanner.drop` and `.pick` take.
    public var dayBuckets: [DayBucket]? {
        filteredWeek.map { WeekDays.buildDays($0, weekStart: weekStart, zone: zone) }
    }

    /// The timeline's model for the selected week, nil until it loads.
    public func timelineModel(dragOrigin: TimelineDragSource? = nil) -> TimelineModel? {
        week.value.map {
            TimelineModel(
                payload: $0, meta: meta, weekStart: weekStart, view: categoryView,
                now: clock.now, zone: zone, dragOrigin: dragOrigin
            )
        }
    }

    /// The payload of the week holding today, whichever week is selected.
    public var todayWeek: WeekPayload? {
        if weekStart == clock.currentMonday, let selected = week.value, activeRoute == .week {
            return selected
        }
        return currentWeek.value ?? (weekStart == clock.currentMonday ? week.value : nil)
    }

    /// Current and next block, for the menu bar, notifications and widgets.
    public var nowPlaying: NowPlaying {
        NowPlaying(week: todayWeek, meta: meta, view: categoryView, now: clock.now, zone: zone)
    }

    // MARK: Polling pause

    /// `PlacementDragCoordinator` reports a drag past its threshold.
    public func setDragging(_ dragging: Bool) {
        guard dragging != isDragging else { return }
        isDragging = dragging
        syncPause()
    }

    /// A field took focus or a menu opened: hold the poll so a refetch
    /// cannot replace what the user is editing. Balance with `endEditing`.
    public func beginEditing() {
        editingCount += 1
        syncPause()
    }

    public func endEditing() {
        editingCount = max(0, editingCount - 1)
        syncPause()
    }

    private func beginMutation() {
        mutatingCount += 1
        syncPause()
    }

    private func endMutation() {
        mutatingCount = max(0, mutatingCount - 1)
        syncPause()
    }

    private func syncPause() {
        let paused = isPollingPaused
        let poller = poller
        let previous = pauseChain
        // Chained so two quick changes reach the poller in order.
        pauseChain = Task {
            await previous?.value
            await poller.setPaused(paused)
        }
        if weekRollPending, !paused {
            rollWeek()
            Task { await refetch() }
        }
    }

    /// Waits until the poller has the latest pause state. Tests.
    func settlePause() async {
        await pauseChain?.value
    }

    // MARK: Writes

    /// Runs a panel flow's `Mutation`: send, toast the result or the
    /// server's error, then refetch. Returns the response, nil on failure.
    @discardableResult
    public func run(_ mutation: Mutation) async -> APICallResult? {
        beginMutation()
        var result: APICallResult?
        do {
            let response = try await mutation.call.send(with: api)
            result = response
            toasts.show(mutation.toasts(response))
        } catch {
            toasts.show(Mutation.errorToast(error))
        }
        endMutation()
        await refetch()
        return result
    }

    /// Runs a timeline gesture's plan in the SPA's order: optimistic
    /// patch, overlap warning, send, toast, refetch. A failed write rolls
    /// the patch back even when the refetch cannot reach the server.
    @discardableResult
    public func run(_ plan: TimelinePlan) async -> APICallResult? {
        let result = await TimelineMutation.run(plan, api: api, hooks: timelineHooks)
        if result == nil, let base = optimisticBase {
            // The refetch that should have replaced the overlay failed too.
            week.value = base
        }
        optimisticBase = nil
        return result
    }

    /// The hooks `TimelineMutation.run` drives; `run(_ plan:)` is the usual way in.
    public var timelineHooks: TimelineMutationHooks {
        TimelineMutationHooks(
            applyLocal: { [weak self] patch in await self?.applyLocal(patch) },
            show: { [weak self] toast in _ = await self?.toasts.show(toast) },
            setMutating: { [weak self] on in
                await MainActor.run { if on { self?.beginMutation() } else { self?.endMutation() } }
            },
            refetch: { [weak self] in await self?.refetch() }
        )
    }

    /// The optimistic overlay: patch the week now, keep the pre-patch
    /// payload for the rollback.
    public func applyLocal(_ patch: TimelineOptimisticPatch) {
        guard let current = week.value else { return }
        if optimisticBase == nil { optimisticBase = current }
        // A GET already out would land pre-write data on top of the patch.
        _ = week.sequence.begin()
        week.isLoading = false
        week.value = patch.apply(to: current)
    }

    /// A toast's Undo button: send the inverse call, then refetch. A
    /// failure is toasted and nothing is refetched, as in the SPA.
    public func undo(toast id: Int) async {
        guard let call = toasts.takeUndo(id) else { return }
        beginMutation()
        do {
            _ = try await call.send(with: api)
        } catch {
            endMutation()
            toasts.show(Mutation.errorToast(error))
            return
        }
        endMutation()
        await refetch()
    }
}
