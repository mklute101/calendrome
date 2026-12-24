// No React source: what the App Intents (macos/CalendromeIntents) do,
// against the running app's context. Each one is a thin `AppIntent` over
// a method here, so the behaviour is tested without Shortcuts. Writes are
// Kit's own plans through `store.run`: nothing a click cannot do.

import Foundation
import CalendromeKit

/// What an intent says when it cannot do its job.
public struct IntentFailure: LocalizedError, Hashable, Sendable {
    public var message: String

    public init(_ message: String) {
        self.message = message
    }

    public var errorDescription: String? { message }
}

@MainActor
public struct IntentActions {
    public let context: AppContext

    public init(context: AppContext) {
        self.context = context
    }

    /// The running app's context: set by `WidgetsFeature.register`, read
    /// by the intents, which the system creates outside any view.
    public static weak var appContext: AppContext?

    /// The actions on the running app, nil before the app has a context.
    public static var current: IntentActions? {
        appContext.map(IntentActions.init)
    }

    private var store: AppStore { context.store }

    // MARK: Reads

    /// The week holding now, fetched for this answer: an intent may run
    /// in an app that was launched in the background a moment ago.
    func today() async throws -> (week: WeekPayload, meta: ProjectMeta) {
        await store.load([.projects, .currentWeek])
        guard store.currentWeek.error == nil, let week = store.currentWeek.value else {
            throw IntentFailure(Copy.Intent.unreachable(store.api.baseURL.absoluteString))
        }
        return (week, store.meta)
    }

    func playing() async throws -> NowPlaying {
        let (week, meta) = try await today()
        return NowPlaying(week: week, meta: meta, view: store.categoryView, now: store.clock.now, zone: store.zone)
    }

    /// "Deep work, 25m left, until 3:00 PM."
    public func nowSummary() async throws -> String {
        IntentPlanner.nowSummary(try await playing())
    }

    /// "Next is Standup at 2:00 PM."
    public func nextSummary() async throws -> String {
        IntentPlanner.nextSummary(try await playing())
    }

    // MARK: Entities

    /// The tasks "Place Task" offers, narrowed by what was typed.
    public func taskRows(query: String = "") async throws -> [PickerRow] {
        await store.load([.projects, .tasks])
        guard store.tasks.error == nil, let tasks = store.tasks.value else {
            throw IntentFailure(Copy.Intent.unreachable(store.api.baseURL.absoluteString))
        }
        return IntentPlanner.taskRows(tasks: tasks, meta: store.meta, view: store.categoryView, query: query)
    }

    /// The projects and goals "Block Time" can hold time against.
    public func blockRows(query: String = "") async throws -> [PickerRow] {
        let (week, meta) = try await today()
        return IntentPlanner.blockRows(week: week, meta: meta, view: store.categoryView, query: query)
    }

    // MARK: Navigation

    /// The week view on the week holding `day`, or on today's.
    public func openWeek(_ day: Date? = nil) {
        if let day {
            store.setWeek(store.zone.localISODate(day))
        } else {
            store.showToday()
        }
        context.router.go(AppDestination(route: .week, viewMode: store.viewMode))
    }

    public func open(_ destination: AppDestination) {
        context.router.go(destination)
    }

    /// The Focus filter: work only, or everything.
    @discardableResult
    public func setView(_ view: CategoryView) -> String {
        store.categoryView = view
        return Copy.Intent.focusSet(view == .work ? Copy.Intent.focusWork : Copy.Intent.focusAll)
    }

    // MARK: Writes

    /// Places the row with this key (`t-21`, `g-3`, `p-acme`) and says
    /// what the toast says.
    public func place(key: String, in rows: [PickerRow], start: Date?, minutes: Double? = nil) async throws -> String {
        guard let row = IntentPlanner.rows(withKeys: [key], in: rows).first else {
            throw IntentFailure(Copy.Intent.notFound)
        }
        let mutation = IntentPlanner.place(row, start: start, durationMinutes: minutes, now: store.clock.now, zone: store.zone)
        return try await run(mutation)
    }

    public func placeTask(key: String, start: Date?) async throws -> String {
        try await place(key: key, in: try await taskRows(), start: start)
    }

    public func blockTime(key: String, start: Date?, minutes: Double?) async throws -> String {
        try await place(key: key, in: try await blockRows(), start: start, minutes: minutes)
    }

    /// Confirms the block the clock is in, or marks the habit done.
    public func completeCurrent() async throws -> String {
        let (week, meta) = try await today()
        let outcome = IntentPlanner.completeCurrent(
            week: week, meta: meta, view: store.categoryView, now: store.clock.now, zone: store.zone
        )
        switch outcome {
        case .unavailable(let why):
            return why
        case .run(let mutation, let title):
            let said = try await run(mutation)
            return said.isEmpty ? Copy.Intent.completed(title) : said
        }
    }

    /// The Terminal menu's own command, so the session starts exactly as
    /// it does from the app.
    public func planWeek() throws -> String {
        guard context.commands.perform(Self.planCommand) else {
            throw IntentFailure(Copy.Intent.planUnavailable)
        }
        return Copy.Intent.planStarted
    }

    public static let planCommand = "terminal.planWeek"

    private func run(_ mutation: Mutation) async throws -> String {
        guard let result = await store.run(mutation) else {
            let said = context.toasts.toasts.last { $0.kind == .error }?.message
            throw IntentFailure(said ?? Copy.Intent.unreachable(store.api.baseURL.absoluteString))
        }
        return IntentPlanner.spoken(mutation.toasts(result))
    }
}
