// Port of the mutation half of src/gui/app/components/WeekView.tsx:
// onDrop, placeTaskAt / placeGoalAt / placeHabitAt / placeBlockAt,
// confirmPlacement, skipPlacement, completeHabit, skipHabit. Each
// gesture becomes a plan: the exact API request, the optimistic patch,
// the overlap warning, and the toast (with its undo) on success.

import Foundation

/// One write the timeline sends, as data. `send` performs it.
public enum TimelineRequest: Sendable, Hashable {
    case placeTask(taskID: Int, start: String, end: String? = nil)
    case placeGoalBlock(goalID: Int, start: String, durationMinutes: Int)
    case placeHabitInstance(habitID: Int, start: String)
    case placeBlock(envelopeType: EnvelopeType, envelopeID: String, start: String, durationMinutes: Int)
    /// Omitting `end` keeps the duration (a move); setting it resizes.
    case movePlacement(id: Int, start: String, end: String? = nil)
    case moveHabitInstance(id: Int, start: String)
    case confirmPlacement(id: Int)
    case skipPlacement(id: Int)
    case completeHabitInstance(id: Int)
    case skipHabitInstance(id: Int)
    case reopenHabitInstance(id: Int)
    case unplaceTask(id: Int)
    case unplaceHabitInstance(id: Int)

    /// The route it posts to.
    public var path: String {
        switch self {
        case .placeTask: "/api/placements"
        case .placeGoalBlock: "/api/goal-blocks"
        case .placeHabitInstance: "/api/habit-instances"
        case .placeBlock: "/api/blocks"
        case .movePlacement(let id, _, _): "/api/placements/\(id)/move"
        case .moveHabitInstance(let id, _): "/api/habit-instances/\(id)/move"
        case .confirmPlacement(let id): "/api/placements/\(id)/confirm"
        case .skipPlacement(let id): "/api/placements/\(id)/skip"
        case .completeHabitInstance(let id): "/api/habit-instances/\(id)/complete"
        case .skipHabitInstance(let id): "/api/habit-instances/\(id)/skip"
        case .reopenHabitInstance(let id): "/api/habit-instances/\(id)/reopen"
        case .unplaceTask(let id): "/api/tasks/\(id)/unplace"
        case .unplaceHabitInstance(let id): "/api/habit-instances/\(id)/unplace"
        }
    }

    /// Performs the write through the one API client.
    public func send(_ api: CalendromeAPI) async throws -> TimelineResponse {
        switch self {
        case .placeTask(let taskID, let start, let end):
            .placedTask(try await api.placeTask(taskID: taskID, start: start, end: end))
        case .placeGoalBlock(let goalID, let start, let minutes):
            .placedBlock(try await api.placeGoalBlock(goalID: goalID, start: start, durationMinutes: minutes))
        case .placeHabitInstance(let habitID, let start):
            .placedHabit(try await api.placeHabitInstance(habitID: habitID, start: start))
        case .placeBlock(let type, let id, let start, let minutes):
            .placedBlock(try await api.placeBlock(envelopeType: type, envelopeID: id, start: start, durationMinutes: minutes))
        case .movePlacement(let id, let start, let end):
            .movedPlacement(try await api.movePlacement(id: id, start: start, end: end))
        case .moveHabitInstance(let id, let start):
            .movedHabit(try await api.moveHabitInstance(id: id, start: start))
        case .confirmPlacement(let id):
            .confirmed(try await api.confirmPlacement(id: id))
        case .skipPlacement(let id):
            .skipped(try await api.skipPlacement(id: id))
        case .completeHabitInstance(let id):
            .habit(try await api.completeHabitInstance(id: id))
        case .skipHabitInstance(let id):
            .habit(try await api.skipHabitInstance(id: id))
        case .reopenHabitInstance(let id):
            .habit(try await api.reopenHabitInstance(id: id))
        case .unplaceTask(let id):
            .unplacedTask(try await api.unplaceTask(id: id))
        case .unplaceHabitInstance(let id):
            .unplacedHabit(try await api.unplaceHabitInstance(id: id))
        }
    }
}

public enum TimelineResponse: Sendable, Hashable {
    case placedTask(PlaceTaskResult)
    /// A goal block or a task-less block.
    case placedBlock(PlaceBlockResult)
    case placedHabit(PlaceHabitInstanceResult)
    case movedPlacement(MovePlacementResult)
    case movedHabit(MoveHabitInstanceResult)
    case confirmed(ConfirmPlacementResult)
    case skipped(SkipPlacementResult)
    case habit(HabitInstanceResult)
    case unplacedTask(UnplaceTaskResult)
    case unplacedHabit(UnplaceHabitInstanceResult)

    /// The out-of-window / over-block mention the place routes return.
    /// Informational: the placement already happened.
    public var note: String? {
        switch self {
        case .placedTask(let r): r.note
        case .placedBlock(let r): r.note
        case .placedHabit(let r): r.note
        default: nil
        }
    }
}

public struct TimelineToast: Sendable, Hashable {
    public enum Kind: String, Sendable, Hashable {
        case info, warn, error
    }

    public var kind: Kind
    public var message: String
    /// The request an Undo button sends, followed by a refetch.
    public var undo: TimelineRequest?

    public init(kind: Kind, message: String, undo: TimelineRequest? = nil) {
        self.kind = kind
        self.message = message
        self.undo = undo
    }
}

/// The optimistic overlay (`applyLocal`): patch the local payload so a
/// dropped block does not snap back while the POST is in flight. The
/// refetch that follows every mutation is authoritative, and is also the
/// rollback when the server refuses.
public enum TimelineOptimisticPatch: Sendable, Hashable {
    case movePlacement(id: Int, start: String, end: String)
    case resizePlacement(id: Int, end: String, durationMinutes: Int)
    case moveHabit(id: Int, start: String, end: String)

    public func apply(to payload: WeekPayload) -> WeekPayload {
        var out = payload
        switch self {
        case .movePlacement(let id, let start, let end):
            for i in out.placements.indices where out.placements[i].timeEntryID == id {
                out.placements[i].startAt = start
                out.placements[i].endAt = end
            }
        case .resizePlacement(let id, let end, let minutes):
            for i in out.placements.indices where out.placements[i].timeEntryID == id {
                out.placements[i].endAt = end
                out.placements[i].durationMinutes = minutes
            }
        case .moveHabit(let id, let start, let end):
            for i in out.habitInstances.indices where out.habitInstances[i].id == id {
                out.habitInstances[i].startAt = start
                out.habitInstances[i].endAt = end
            }
        }
        return out
    }
}

/// Everything one gesture does, decided before anything is sent.
public struct TimelinePlan: Sendable, Hashable {
    /// How the success toast gets its undo.
    enum Undo: Sendable, Hashable {
        case none
        case request(TimelineRequest)
        /// Skip the entry the response created (a goal or task-less block).
        case skipCreatedEntry
        /// Unplace the instance the response created.
        case unplaceCreatedHabit
        /// Re-place the task whose placement the response deleted, if it had one.
        case replaceSkippedTask
    }

    public var request: TimelineRequest
    /// Applied before the request is sent.
    public var optimistic: TimelineOptimisticPatch?
    /// Shown before the request is sent: an overlap is mentioned, never refused.
    public var warning: TimelineToast?
    /// The success toast's text.
    public var message: String
    var undo: Undo

    /// The toasts a successful response shows: the result with its undo,
    /// then the server's note when it sent one.
    public func toasts(for response: TimelineResponse) -> [TimelineToast] {
        var out = [TimelineToast(kind: .info, message: message, undo: undoRequest(for: response))]
        if let note = response.note, !note.isEmpty {
            out.append(TimelineToast(kind: .info, message: note))
        }
        return out
    }

    func undoRequest(for response: TimelineResponse) -> TimelineRequest? {
        switch undo {
        case .none:
            return nil
        case .request(let r):
            return r
        case .skipCreatedEntry:
            guard case .placedBlock(let r) = response else { return nil }
            return .skipPlacement(id: r.entry.id)
        case .unplaceCreatedHabit:
            guard case .placedHabit(let r) = response else { return nil }
            return .unplaceHabitInstance(id: r.instance.id)
        case .replaceSkippedTask:
            guard case .skipped(let r) = response, let taskID = r.deleted.taskID, taskID != 0 else { return nil }
            return .placeTask(taskID: taskID, start: r.deleted.startAt, end: r.deleted.endAt)
        }
    }
}

public enum TimelinePlanner {
    // MARK: Drops (WeekView.tsx onDrop)

    /// The plan for a drag released at `target`. `days` are the rendered
    /// buckets (`TimelineModel.buckets`). Nil when the target day is not
    /// one of them.
    public static func drop(
        _ source: TimelineDragSource,
        at target: TimelineDropTarget,
        days: [TimelineDayBucket],
        zone: TimelineZone = .current
    ) -> TimelinePlan? {
        guard days.indices.contains(target.dayIndex) else { return nil }
        let day = days[target.dayIndex]
        guard let startISO = zone.localDateTimeISO(day.date, minutes: target.startMinutes) else { return nil }
        let when = "\(TimelineFormat.date(day.date)) \(TimelineFormat.time(startISO, zone: zone))"

        switch source.payload {
        case .move(let p):
            guard let endISO = zone.localDateTimeISO(day.date, minutes: target.startMinutes + target.durationMinutes)
            else { return nil }
            return TimelinePlan(
                // Only the start is sent: the server keeps the duration.
                request: .movePlacement(id: p.timeEntryID, start: startISO),
                optimistic: .movePlacement(id: p.timeEntryID, start: startISO, end: endISO),
                warning: overlapWarning(target, day: day, excludeEntryID: p.timeEntryID, zone: zone),
                message: "Moved “\(TimelineWeekDays.label(p))” to \(when)",
                undo: .request(.movePlacement(id: p.timeEntryID, start: p.startAt, end: p.endAt))
            )
        case .resize(let p):
            // Resize keeps the block's own start instant; only the end
            // moves, computed from that instant (#181), never from the UTC
            // date of `start_at` read as a local day.
            guard let endISO = zone.resizeEndISO(startAt: p.startAt, durationMinutes: target.durationMinutes)
            else { return nil }
            return TimelinePlan(
                request: .movePlacement(id: p.timeEntryID, start: p.startAt, end: endISO),
                optimistic: .resizePlacement(id: p.timeEntryID, end: endISO, durationMinutes: target.durationMinutes),
                warning: nil,
                message: "Resized “\(TimelineWeekDays.label(p))” to \(target.durationMinutes) min",
                undo: .request(.movePlacement(id: p.timeEntryID, start: p.startAt, end: p.endAt))
            )
        case .moveHabit(let hi):
            // The server re-enforces the habit's week edge (409).
            guard let endISO = zone.localDateTimeISO(day.date, minutes: target.startMinutes + target.durationMinutes)
            else { return nil }
            return TimelinePlan(
                request: .moveHabitInstance(id: hi.id, start: startISO),
                optimistic: .moveHabit(id: hi.id, start: startISO, end: endISO),
                warning: overlapWarning(target, day: day, excludeEntryID: hi.timeEntryID, zone: zone),
                message: "Moved “\(hi.habitTitle)” to \(when)",
                undo: .request(.moveHabitInstance(id: hi.id, start: hi.startAt))
            )
        case .place(let task):
            return placeTask(task, startISO: startISO, when: when, target: target, day: day, zone: zone)
        case .placeGoal(let goal):
            return placeGoal(goal, startISO: startISO, when: when, target: target, day: day, zone: zone)
        case .placeHabit(let habit):
            return placeHabit(habit, startISO: startISO, when: when, target: target, day: day, zone: zone)
        case .placeBlock(let type, let id, let title, _):
            return placeBlock(
                envelopeType: type, envelopeID: id, title: title,
                startISO: startISO, when: when, target: target, day: day, zone: zone
            )
        }
    }

    // MARK: Picks (WeekView.tsx onPickTask / onPickGoal / onPickHabit / onPickProject)

    /// The plan for a row picked in the empty-slot picker: the same
    /// placement a drop makes, at the clicked slot.
    public static func pick(
        _ choice: TimelinePickerChoice,
        at anchor: TimelinePickerAnchor,
        days: [TimelineDayBucket],
        zone: TimelineZone = .current
    ) -> TimelinePlan? {
        guard days.indices.contains(anchor.dayIndex) else { return nil }
        let day = days[anchor.dayIndex]
        let target = anchor.target(durationMinutes: choice.durationMinutes)
        guard let startISO = zone.localDateTimeISO(day.date, minutes: target.startMinutes) else { return nil }
        let when = "\(TimelineFormat.date(day.date)) \(TimelineFormat.time(startISO, zone: zone))"
        switch choice {
        case .task(let task):
            return placeTask(task, startISO: startISO, when: when, target: target, day: day, zone: zone)
        case .goal(let goal):
            return placeGoal(goal, startISO: startISO, when: when, target: target, day: day, zone: zone)
        case .habit(let habit):
            return placeHabit(habit, startISO: startISO, when: when, target: target, day: day, zone: zone)
        case .project(let projectID, let name):
            return placeBlock(
                envelopeType: .project, envelopeID: projectID, title: name,
                startISO: startISO, when: when, target: target, day: day, zone: zone
            )
        }
    }

    // MARK: Block actions

    /// The plan for a block's hover button.
    public static func action(_ action: TimelineBlockAction, on block: TimelineBlock) -> TimelinePlan? {
        switch (action, block.source) {
        case (.confirm, .placement(let p)): confirm(p)
        case (.skip, .placement(let p)): skip(p)
        case (.completeHabit, .habit(let hi)): completeHabit(hi)
        case (.skipHabit, .habit(let hi)): skipHabit(hi)
        default: nil
        }
    }

    public static func confirm(_ p: Placement) -> TimelinePlan {
        TimelinePlan(
            request: .confirmPlacement(id: p.timeEntryID), optimistic: nil, warning: nil,
            message: "Confirmed “\(TimelineWeekDays.label(p))”", undo: .none
        )
    }

    /// Skip deletes the row; undo re-places the task at the deleted span.
    /// A goal or task-less block has no task, so no undo.
    public static func skip(_ p: Placement) -> TimelinePlan {
        TimelinePlan(
            request: .skipPlacement(id: p.timeEntryID), optimistic: nil, warning: nil,
            message: "Skipped “\(TimelineWeekDays.label(p))”", undo: .replaceSkippedTask
        )
    }

    /// Habit done/skip (#118) mirror confirm/skip; both undo via reopen.
    public static func completeHabit(_ hi: HabitInstance) -> TimelinePlan {
        TimelinePlan(
            request: .completeHabitInstance(id: hi.id), optimistic: nil, warning: nil,
            message: "Done “\(hi.habitTitle)”", undo: .request(.reopenHabitInstance(id: hi.id))
        )
    }

    public static func skipHabit(_ hi: HabitInstance) -> TimelinePlan {
        TimelinePlan(
            request: .skipHabitInstance(id: hi.id), optimistic: nil, warning: nil,
            message: "Skipped “\(hi.habitTitle)”", undo: .request(.reopenHabitInstance(id: hi.id))
        )
    }

    // MARK: Placement plans

    private static func placeTask(
        _ task: TaskItem, startISO: String, when: String,
        target: TimelineDropTarget, day: TimelineDayBucket, zone: TimelineZone
    ) -> TimelinePlan {
        TimelinePlan(
            // No end: the server uses the task's own duration.
            request: .placeTask(taskID: task.id, start: startISO),
            optimistic: nil,
            warning: overlapWarning(target, day: day, excludeEntryID: nil, zone: zone),
            message: "Placed “\(task.title)” on \(when)",
            undo: .request(.unplaceTask(id: task.id))
        )
    }

    private static func placeGoal(
        _ goal: Goal, startISO: String, when: String,
        target: TimelineDropTarget, day: TimelineDayBucket, zone: TimelineZone
    ) -> TimelinePlan {
        TimelinePlan(
            request: .placeGoalBlock(goalID: goal.id, start: startISO, durationMinutes: target.durationMinutes),
            optimistic: nil,
            warning: overlapWarning(target, day: day, excludeEntryID: nil, zone: zone),
            message: "Placed “\(goal.title)” on \(when)",
            undo: .skipCreatedEntry
        )
    }

    private static func placeHabit(
        _ habit: HabitScore, startISO: String, when: String,
        target: TimelineDropTarget, day: TimelineDayBucket, zone: TimelineZone
    ) -> TimelinePlan {
        TimelinePlan(
            request: .placeHabitInstance(habitID: habit.habitID, start: startISO),
            optimistic: nil,
            warning: overlapWarning(target, day: day, excludeEntryID: nil, zone: zone),
            message: "Placed “\(habit.title)” on \(when)",
            undo: .unplaceCreatedHabit
        )
    }

    private static func placeBlock(
        envelopeType: EnvelopeType, envelopeID: String, title: String, startISO: String, when: String,
        target: TimelineDropTarget, day: TimelineDayBucket, zone: TimelineZone
    ) -> TimelinePlan {
        TimelinePlan(
            request: .placeBlock(
                envelopeType: envelopeType, envelopeID: envelopeID, start: startISO,
                durationMinutes: target.durationMinutes
            ),
            optimistic: nil,
            warning: overlapWarning(target, day: day, excludeEntryID: nil, zone: zone),
            message: "Placed a \(title) block on \(when)",
            undo: .skipCreatedEntry
        )
    }

    /// WeekView.tsx `warnOverlap`: checked against the day as it was
    /// rendered, before the optimistic patch.
    static func overlapWarning(
        _ target: TimelineDropTarget, day: TimelineDayBucket, excludeEntryID: Int?, zone: TimelineZone
    ) -> TimelineToast? {
        TimelineWeekDays.findOverlap(
            in: day, startMin: target.startMinutes, endMin: target.startMinutes + target.durationMinutes,
            excludeEntryID: excludeEntryID, zone: zone
        ).map { TimelineToast(kind: .warn, message: "Overlaps “\($0)” — placed anyway") }
    }
}
