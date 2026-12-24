// The write calls the views make, as data: one case per function of
// src/gui/app/api.ts that the timeline, a panel, the budget view or the
// week plan bar calls. A view model returns an APICall; a store sends it with
// `send(with:)`. `method`, `path` and `body()` describe the same request
// without sending it (tests pin the two against each other).

import Foundation

public enum APICall: Sendable, Hashable {
    // tasks (hooks/useTaskActions.ts)
    case completeTask(id: Int)
    case reopenTask(id: Int, status: TaskStatus)
    case snoozeTask(id: Int, until: String?)
    case unplaceTask(id: Int)
    // placing (WeekView.tsx placeTaskAt / placeGoalAt / placeHabitAt / placeBlockAt)
    case placeTask(taskID: Int, start: String, end: String? = nil)
    case placeGoalBlock(goalID: Int, start: String, durationMinutes: Int)
    case placeHabitInstance(habitID: Int, start: String)
    case placeBlock(envelopeType: EnvelopeType, envelopeID: String, start: String, durationMinutes: Int)
    // blocks (WeekView.tsx onDrop, confirmPlacement, skipPlacement)
    /// Omitting `end` keeps the duration (a move); setting it resizes.
    case movePlacement(id: Int, start: String, end: String? = nil)
    case moveHabitInstance(id: Int, start: String)
    case confirmPlacement(id: Int)
    case skipPlacement(id: Int)
    // habit instances
    case completeHabitInstance(id: Int)
    case skipHabitInstance(id: Int)
    case reopenHabitInstance(id: Int)
    case unplaceHabitInstance(id: Int)
    // envelopes (BudgetView.tsx, WeekView.tsx)
    case assignEnvelope(envelopeType: EnvelopeType, envelopeID: String, week: String, minutes: Int?)
    case pullEnvelope(week: String, from: EnvelopeRef?, to: EnvelopeRef?, minutes: Int, note: String?)
    case snoozeEnvelope(envelopeType: EnvelopeType, envelopeID: String, week: String)
    case unsnoozeEnvelope(envelopeType: EnvelopeType, envelopeID: String, week: String)
    // week plan
    case setWeekMode(week: String, mode: WeekMode, confirmCeilings: [String]?)
    case lockWeek(week: String)

    public var method: String { "POST" }

    /// The route, as api.ts writes it.
    public var path: String {
        switch self {
        case let .completeTask(id): "/api/tasks/\(id)/complete"
        case let .reopenTask(id, _): "/api/tasks/\(id)/reopen"
        case let .snoozeTask(id, _): "/api/tasks/\(id)/snooze"
        case let .unplaceTask(id): "/api/tasks/\(id)/unplace"
        case .placeTask: "/api/placements"
        case .placeGoalBlock: "/api/goal-blocks"
        case .placeHabitInstance: "/api/habit-instances"
        case .placeBlock: "/api/blocks"
        case let .movePlacement(id, _, _): "/api/placements/\(id)/move"
        case let .moveHabitInstance(id, _): "/api/habit-instances/\(id)/move"
        case let .confirmPlacement(id): "/api/placements/\(id)/confirm"
        case let .skipPlacement(id): "/api/placements/\(id)/skip"
        case let .completeHabitInstance(id): "/api/habit-instances/\(id)/complete"
        case let .skipHabitInstance(id): "/api/habit-instances/\(id)/skip"
        case let .reopenHabitInstance(id): "/api/habit-instances/\(id)/reopen"
        case let .unplaceHabitInstance(id): "/api/habit-instances/\(id)/unplace"
        case .assignEnvelope: "/api/assign"
        case .pullEnvelope: "/api/pull"
        case .snoozeEnvelope: "/api/envelope-snooze"
        case .unsnoozeEnvelope: "/api/envelope-unsnooze"
        case .setWeekMode: "/api/week-mode"
        case .lockWeek: "/api/week-lock"
        }
    }

    /// The JSON body, nil for a bodyless POST.
    public func body() throws -> Data? {
        let encoder = CalendromeAPI.makeEncoder()
        switch self {
        case .completeTask, .unplaceTask, .skipPlacement, .completeHabitInstance,
             .skipHabitInstance, .reopenHabitInstance, .unplaceHabitInstance:
            return nil
        case let .reopenTask(_, status):
            return try encoder.encode(ReopenTaskBody(status: status))
        case let .snoozeTask(_, until):
            return try encoder.encode(SnoozeTaskBody(until: until))
        case let .placeTask(taskID, start, end):
            return try encoder.encode(PlaceTaskBody(taskID: taskID, start: start, end: end))
        case let .placeGoalBlock(goalID, start, durationMinutes):
            return try encoder.encode(PlaceGoalBlockBody(goalID: goalID, start: start, durationMinutes: durationMinutes))
        case let .placeHabitInstance(habitID, start):
            return try encoder.encode(PlaceHabitInstanceBody(habitID: habitID, start: start))
        case let .placeBlock(envelopeType, envelopeID, start, durationMinutes):
            return try encoder.encode(PlaceBlockBody(envelopeType: envelopeType, envelopeID: envelopeID, start: start, durationMinutes: durationMinutes))
        case let .movePlacement(_, start, end):
            return try encoder.encode(MoveBody(start: start, end: end))
        case let .moveHabitInstance(_, start):
            return try encoder.encode(MoveBody(start: start, end: nil))
        case .confirmPlacement:
            return try encoder.encode(ConfirmPlacementBody())
        case let .assignEnvelope(envelopeType, envelopeID, week, minutes):
            return try encoder.encode(AssignEnvelopeBody(envelopeType: envelopeType, envelopeID: envelopeID, week: week, minutes: minutes))
        case let .pullEnvelope(week, from, to, minutes, note):
            return try encoder.encode(PullEnvelopeBody(week: week, from: from, to: to, minutes: minutes, note: note))
        case let .snoozeEnvelope(envelopeType, envelopeID, week), let .unsnoozeEnvelope(envelopeType, envelopeID, week):
            return try encoder.encode(EnvelopeWeekBody(envelopeType: envelopeType, envelopeID: envelopeID, week: week))
        case let .setWeekMode(week, mode, confirmCeilings):
            return try encoder.encode(WeekModeBody(week: week, mode: mode, confirmCeilings: confirmCeilings))
        case let .lockWeek(week):
            return try encoder.encode(WeekLockBody(week: week))
        }
    }

    /// The exact request `send(with:)` puts on the wire.
    public func urlRequest(using api: CalendromeAPI) throws -> URLRequest {
        try api.urlRequest(method: method, path: path, body: try body())
    }

    /// Sends the call through the typed client method.
    public func send(with api: CalendromeAPI) async throws -> APICallResult {
        switch self {
        case let .completeTask(id):
            .task(try await api.completeTask(id: id))
        case let .reopenTask(id, status):
            .task(try await api.reopenTask(id: id, status: status))
        case let .snoozeTask(id, until):
            .task(try await api.snoozeTask(id: id, until: until))
        case let .unplaceTask(id):
            .unplacedTask(try await api.unplaceTask(id: id))
        case let .placeTask(taskID, start, end):
            .placedTask(try await api.placeTask(taskID: taskID, start: start, end: end))
        case let .placeGoalBlock(goalID, start, durationMinutes):
            .placedBlock(try await api.placeGoalBlock(goalID: goalID, start: start, durationMinutes: durationMinutes))
        case let .placeHabitInstance(habitID, start):
            .placedHabit(try await api.placeHabitInstance(habitID: habitID, start: start))
        case let .placeBlock(envelopeType, envelopeID, start, durationMinutes):
            .placedBlock(try await api.placeBlock(envelopeType: envelopeType, envelopeID: envelopeID, start: start, durationMinutes: durationMinutes))
        case let .movePlacement(id, start, end):
            .movedPlacement(try await api.movePlacement(id: id, start: start, end: end))
        case let .moveHabitInstance(id, start):
            .movedHabit(try await api.moveHabitInstance(id: id, start: start))
        case let .confirmPlacement(id):
            .confirmedPlacement(try await api.confirmPlacement(id: id))
        case let .skipPlacement(id):
            .skippedPlacement(try await api.skipPlacement(id: id))
        case let .completeHabitInstance(id):
            .habitInstance(try await api.completeHabitInstance(id: id))
        case let .skipHabitInstance(id):
            .habitInstance(try await api.skipHabitInstance(id: id))
        case let .reopenHabitInstance(id):
            .habitInstance(try await api.reopenHabitInstance(id: id))
        case let .unplaceHabitInstance(id):
            .unplacedHabit(try await api.unplaceHabitInstance(id: id))
        case let .assignEnvelope(envelopeType, envelopeID, week, minutes):
            .assigned(try await api.assignEnvelope(envelopeType: envelopeType, envelopeID: envelopeID, week: week, minutes: minutes))
        case let .pullEnvelope(week, from, to, minutes, note):
            .pulled(try await api.pullEnvelope(week: week, from: from, to: to, minutes: minutes, note: note))
        case let .snoozeEnvelope(envelopeType, envelopeID, week):
            .snoozedEnvelope(try await api.snoozeEnvelope(envelopeType: envelopeType, envelopeID: envelopeID, week: week))
        case let .unsnoozeEnvelope(envelopeType, envelopeID, week):
            .unsnoozedEnvelope(try await api.unsnoozeEnvelope(envelopeType: envelopeType, envelopeID: envelopeID, week: week))
        case let .setWeekMode(week, mode, confirmCeilings):
            .weekMode(try await api.setWeekMode(week: week, mode: mode, confirmCeilings: confirmCeilings))
        case let .lockWeek(week):
            .weekLock(try await api.lockWeek(week: week))
        }
    }
}

/// What an APICall returned.
public enum APICallResult: Sendable, Hashable {
    case task(TaskResult)
    case unplacedTask(UnplaceTaskResult)
    case placedTask(PlaceTaskResult)
    case placedBlock(PlaceBlockResult)
    case placedHabit(PlaceHabitInstanceResult)
    case movedPlacement(MovePlacementResult)
    case movedHabit(MoveHabitInstanceResult)
    case confirmedPlacement(ConfirmPlacementResult)
    case skippedPlacement(SkipPlacementResult)
    case habitInstance(HabitInstanceResult)
    case unplacedHabit(UnplaceHabitInstanceResult)
    case assigned(AssignEnvelopeResult)
    case pulled(PullEnvelopeResult)
    case snoozedEnvelope(SnoozeEnvelopeResult)
    case unsnoozedEnvelope(UnsnoozeEnvelopeResult)
    case weekMode(WeekModeResult)
    case weekLock(WeekLockResult)

    /// The out-of-window / over-block mention the place routes return.
    /// Informational: the placement already happened.
    public var note: String? {
        switch self {
        case let .placedTask(r): r.note
        case let .placedBlock(r): r.note
        case let .placedHabit(r): r.note
        default: nil
        }
    }
}

/// One user action, ported from the SPA's `run` / `runMutation` wrappers:
/// send `call`; on success show `toasts(result)`; on failure show the
/// error's message as an error toast; either way refetch afterwards
/// (server truth wins). An undo is itself a call followed by a refetch.
public struct Mutation: Sendable {
    public var call: APICall
    /// Toasts to show after a success, in order.
    public var toasts: @Sendable (APICallResult) -> [ToastSpec]

    public init(call: APICall, toasts: @escaping @Sendable (APICallResult) -> [ToastSpec]) {
        self.call = call
        self.toasts = toasts
    }

    /// A mutation whose toast does not depend on the response.
    public init(call: APICall, toast: ToastSpec?) {
        self.call = call
        self.toasts = { _ in toast.map { [$0] } ?? [] }
    }

    /// The error toast of the `catch` branch: `err.message`.
    public static func errorToast(_ error: any Error) -> ToastSpec {
        let message = (error as? CalendromeAPIError)?.message ?? error.localizedDescription
        return ToastSpec(kind: .error, message: message)
    }

    /// Runs the whole flow against a client and returns the toasts to show.
    /// The caller still owns the refetch that follows.
    public func run(with api: CalendromeAPI) async -> [ToastSpec] {
        do {
            return toasts(try await call.send(with: api))
        } catch {
            return [Self.errorToast(error)]
        }
    }
}
