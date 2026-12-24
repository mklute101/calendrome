// Request bodies of the POST routes, one per call in src/gui/app/api.ts.
// A nil optional is omitted from the JSON, as `JSON.stringify` drops undefined.

import Foundation

/// `{type, id}` reference to an envelope in a pull.
public struct EnvelopeRef: Codable, Sendable, Hashable {
    public var type: EnvelopeType
    public var id: String

    public init(type: EnvelopeType, id: String) {
        self.type = type
        self.id = id
    }

    enum CodingKeys: String, CodingKey {
        case type
        case id
    }
}

/// POST /api/placements.
public struct PlaceTaskBody: Codable, Sendable, Hashable {
    public var taskID: Int
    public var start: String
    /// Defaults server-side to start + the task's duration.
    public var end: String?

    public init(taskID: Int, start: String, end: String? = nil) {
        self.taskID = taskID
        self.start = start
        self.end = end
    }

    enum CodingKeys: String, CodingKey {
        case taskID = "task_id"
        case start
        case end
    }
}

/// POST /api/goal-blocks. One of `duration_minutes` / `end` is required.
public struct PlaceGoalBlockBody: Codable, Sendable, Hashable {
    public var goalID: Int
    public var start: String
    public var durationMinutes: Int?
    public var end: String?

    public init(
        goalID: Int,
        start: String,
        durationMinutes: Int? = nil,
        end: String? = nil
    ) {
        self.goalID = goalID
        self.start = start
        self.durationMinutes = durationMinutes
        self.end = end
    }

    enum CodingKeys: String, CodingKey {
        case goalID = "goal_id"
        case start
        case durationMinutes = "duration_minutes"
        case end
    }
}

/// POST /api/placements/:id/move and /api/habit-instances/:id/move. Omitting `end` keeps the duration.
public struct MoveBody: Codable, Sendable, Hashable {
    public var start: String
    public var end: String?

    public init(start: String, end: String? = nil) {
        self.start = start
        self.end = end
    }

    enum CodingKeys: String, CodingKey {
        case start
        case end
    }
}

/// POST /api/placements/:id/confirm.
public struct ConfirmPlacementBody: Codable, Sendable, Hashable {
    public var actualMinutes: Int?
    public var notes: String?

    public init(actualMinutes: Int? = nil, notes: String? = nil) {
        self.actualMinutes = actualMinutes
        self.notes = notes
    }

    enum CodingKeys: String, CodingKey {
        case actualMinutes = "actual_minutes"
        case notes
    }
}

/// POST /api/tasks/:id/reopen. The server accepts NEW, SCHEDULED or IN_PROGRESS.
public struct ReopenTaskBody: Codable, Sendable, Hashable {
    public var status: TaskStatus

    public init(status: TaskStatus) {
        self.status = status
    }

    enum CodingKeys: String, CodingKey {
        case status
    }
}

/// POST /api/habit-instances.
public struct PlaceHabitInstanceBody: Codable, Sendable, Hashable {
    public var habitID: Int
    public var start: String

    public init(habitID: Int, start: String) {
        self.habitID = habitID
        self.start = start
    }

    enum CodingKeys: String, CodingKey {
        case habitID = "habit_id"
        case start
    }
}

/// POST /api/pull. Omit `from` to fund from unassigned supply, `to` to release back to it.
public struct PullEnvelopeBody: Codable, Sendable, Hashable {
    public var week: String
    public var from: EnvelopeRef?
    public var to: EnvelopeRef?
    public var minutes: Int
    public var note: String?

    public init(
        week: String,
        from: EnvelopeRef? = nil,
        to: EnvelopeRef? = nil,
        minutes: Int,
        note: String? = nil
    ) {
        self.week = week
        self.from = from
        self.to = to
        self.minutes = minutes
        self.note = note
    }

    enum CodingKeys: String, CodingKey {
        case week
        case from
        case to
        case minutes
        case note
    }
}

/// POST /api/week-mode.
public struct WeekModeBody: Codable, Sendable, Hashable {
    public var week: String
    public var mode: WeekMode
    /// Project ids whose ceiling may be scaled.
    public var confirmCeilings: [String]?
    /// Accepted by the server; api.ts never sends it.
    public var overrideManual: Bool?

    public init(
        week: String,
        mode: WeekMode,
        confirmCeilings: [String]? = nil,
        overrideManual: Bool? = nil
    ) {
        self.week = week
        self.mode = mode
        self.confirmCeilings = confirmCeilings
        self.overrideManual = overrideManual
    }

    enum CodingKeys: String, CodingKey {
        case week
        case mode
        case confirmCeilings = "confirm_ceilings"
        case overrideManual = "override_manual"
    }
}

/// POST /api/week-lock.
public struct WeekLockBody: Codable, Sendable, Hashable {
    public var week: String

    public init(week: String) {
        self.week = week
    }

    enum CodingKeys: String, CodingKey {
        case week
    }
}

/// POST /api/envelope-snooze and /api/envelope-unsnooze.
public struct EnvelopeWeekBody: Codable, Sendable, Hashable {
    public var envelopeType: EnvelopeType
    public var envelopeID: String
    public var week: String

    public init(envelopeType: EnvelopeType, envelopeID: String, week: String) {
        self.envelopeType = envelopeType
        self.envelopeID = envelopeID
        self.week = week
    }

    enum CodingKeys: String, CodingKey {
        case envelopeType = "envelope_type"
        case envelopeID = "envelope_id"
        case week
    }
}

/// POST /api/blocks. `envelope_type` is project or goal; a habit is refused.
public struct PlaceBlockBody: Codable, Sendable, Hashable {
    public var envelopeType: EnvelopeType
    public var envelopeID: String
    public var start: String
    public var durationMinutes: Int?
    public var end: String?

    public init(
        envelopeType: EnvelopeType,
        envelopeID: String,
        start: String,
        durationMinutes: Int? = nil,
        end: String? = nil
    ) {
        self.envelopeType = envelopeType
        self.envelopeID = envelopeID
        self.start = start
        self.durationMinutes = durationMinutes
        self.end = end
    }

    enum CodingKeys: String, CodingKey {
        case envelopeType = "envelope_type"
        case envelopeID = "envelope_id"
        case start
        case durationMinutes = "duration_minutes"
        case end
    }
}
