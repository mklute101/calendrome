// Results of the POST routes: mirrors the return types in src/gui/app/api.ts,
// corrected against src/gui/mutations.ts where the two disagree (noted per type).

import Foundation

public struct CalendarEventRef: Codable, Sendable, Hashable {
    public var id: String

    public init(id: String) {
        self.id = id
    }

    enum CodingKeys: String, CodingKey {
        case id
    }
}

/// POST /api/placements.
public struct PlaceTaskResult: Codable, Sendable, Hashable {
    public var task: TaskItem
    public var event: CalendarEventRef
    public var timeEntryID: Int
    /// Informational out-of-window / over-block note; the key is absent when there is none.
    public var note: String?

    public init(
        task: TaskItem,
        event: CalendarEventRef,
        timeEntryID: Int,
        note: String? = nil
    ) {
        self.task = task
        self.event = event
        self.timeEntryID = timeEntryID
        self.note = note
    }

    enum CodingKeys: String, CodingKey {
        case task
        case event
        case timeEntryID = "time_entry_id"
        case note
    }
}

/// POST /api/goal-blocks and POST /api/blocks. The server returns the whole row; api.ts names only id/start_at/end_at.
public struct PlaceBlockResult: Codable, Sendable, Hashable {
    public var entry: TimeEntryRow
    public var note: String?

    public init(entry: TimeEntryRow, note: String? = nil) {
        self.entry = entry
        self.note = note
    }

    enum CodingKeys: String, CodingKey {
        case entry
        case note
    }
}

/// POST /api/placements/:id/move. api.ts types this as a `Placement`; the server returns the raw time_entry row.
public struct MovePlacementResult: Codable, Sendable, Hashable {
    public var placement: TimeEntryRow

    public init(placement: TimeEntryRow) {
        self.placement = placement
    }

    enum CodingKeys: String, CodingKey {
        case placement
    }
}

/// POST /api/placements/:id/confirm. api.ts leaves `time_entry` untyped.
public struct ConfirmPlacementResult: Codable, Sendable, Hashable {
    public var timeEntry: TimeEntryRow

    public init(timeEntry: TimeEntryRow) {
        self.timeEntry = timeEntry
    }

    enum CodingKeys: String, CodingKey {
        case timeEntry = "time_entry"
    }
}

public struct DeletedPlacement: Codable, Sendable, Hashable {
    public var taskID: Int?
    public var startAt: String
    public var endAt: String

    public init(taskID: Int? = nil, startAt: String, endAt: String) {
        self.taskID = taskID
        self.startAt = startAt
        self.endAt = endAt
    }

    enum CodingKeys: String, CodingKey {
        case taskID = "task_id"
        case startAt = "start_at"
        case endAt = "end_at"
    }

    public var startAtDate: Date? { CanonicalUTC.date(from: startAt) }
    public var endAtDate: Date? { CanonicalUTC.date(from: endAt) }
}

/// POST /api/placements/:id/skip: the deleted span, for undo.
public struct SkipPlacementResult: Codable, Sendable, Hashable {
    public var deleted: DeletedPlacement

    public init(deleted: DeletedPlacement) {
        self.deleted = deleted
    }

    enum CodingKeys: String, CodingKey {
        case deleted
    }
}

public struct PlacementSpan: Codable, Sendable, Hashable {
    public var startAt: String
    public var endAt: String

    public init(startAt: String, endAt: String) {
        self.startAt = startAt
        self.endAt = endAt
    }

    enum CodingKeys: String, CodingKey {
        case startAt = "start_at"
        case endAt = "end_at"
    }

    public var startAtDate: Date? { CanonicalUTC.date(from: startAt) }
    public var endAtDate: Date? { CanonicalUTC.date(from: endAt) }
}

/// POST /api/tasks/:id/unplace.
public struct UnplaceTaskResult: Codable, Sendable, Hashable {
    public var task: TaskItem
    /// The removed placement's span, for undo; nil when the task had none.
    public var was: PlacementSpan?

    public init(task: TaskItem, was: PlacementSpan? = nil) {
        self.task = task
        self.was = was
    }

    enum CodingKeys: String, CodingKey {
        case task
        case was
    }
}

/// POST /api/tasks/:id/complete, /reopen, /snooze.
public struct TaskResult: Codable, Sendable, Hashable {
    public var task: TaskItem

    public init(task: TaskItem) {
        self.task = task
    }

    enum CodingKeys: String, CodingKey {
        case task
    }
}

/// POST /api/habit-instances/:id/complete, /skip, /reopen. A raw row, not the week payload's joined shape.
public struct HabitInstanceResult: Codable, Sendable, Hashable {
    public var instance: HabitInstanceRow

    public init(instance: HabitInstanceRow) {
        self.instance = instance
    }

    enum CodingKeys: String, CodingKey {
        case instance
    }
}

/// POST /api/habit-instances.
public struct PlaceHabitInstanceResult: Codable, Sendable, Hashable {
    public var instance: HabitInstanceRow
    public var entry: TimeEntryRow
    public var note: String?

    public init(instance: HabitInstanceRow, entry: TimeEntryRow, note: String? = nil) {
        self.instance = instance
        self.entry = entry
        self.note = note
    }

    enum CodingKeys: String, CodingKey {
        case instance
        case entry
        case note
    }
}

/// POST /api/habit-instances/:id/unplace.
public struct UnplaceHabitInstanceResult: Codable, Sendable, Hashable {
    public var deleted: HabitInstanceRow

    public init(deleted: HabitInstanceRow) {
        self.deleted = deleted
    }

    enum CodingKeys: String, CodingKey {
        case deleted
    }
}

/// POST /api/habit-instances/:id/move.
public struct MoveHabitInstanceResult: Codable, Sendable, Hashable {
    public var instance: HabitInstanceRow
    public var entry: TimeEntryRow

    public init(instance: HabitInstanceRow, entry: TimeEntryRow) {
        self.instance = instance
        self.entry = entry
    }

    enum CodingKeys: String, CodingKey {
        case instance
        case entry
    }
}

/// POST /api/assign.
public struct AssignEnvelopeResult: Codable, Sendable, Hashable {
    public var assignment: Assignment

    public init(assignment: Assignment) {
        self.assignment = assignment
    }

    enum CodingKeys: String, CodingKey {
        case assignment
    }
}

/// POST /api/pull.
public struct PullEnvelopeResult: Codable, Sendable, Hashable {
    public var move: EnvelopeMove

    public init(move: EnvelopeMove) {
        self.move = move
    }

    enum CodingKeys: String, CodingKey {
        case move
    }
}
