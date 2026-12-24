// Mirrors src/gui/app/types.ts (budget view, #106 M2), src/gui/budget-data.ts,
// src/assignments.ts and src/supply.ts.

import Foundation

public enum EnvelopeType: OpenEnum {
    case project
    case goal
    case habit
    case unknown(String)

    public static let allKnown: [EnvelopeType] = [.project, .goal, .habit]

    public var rawValue: String {
        switch self {
        case .project: "project"
        case .goal: "goal"
        case .habit: "habit"
        case .unknown(let raw): raw
        }
    }
}

public enum EnvelopeFunding: OpenEnum {
    case overspent
    case underfunded
    case onTrack
    case snoozed
    case unknown(String)

    public static let allKnown: [EnvelopeFunding] = [.overspent, .underfunded, .onTrack, .snoozed]

    public var rawValue: String {
        switch self {
        case .overspent: "overspent"
        case .underfunded: "underfunded"
        case .onTrack: "on_track"
        case .snoozed: "snoozed"
        case .unknown(let raw): raw
        }
    }
}

/// Who wrote a week's assignment row; a week mode only rewrites its own.
public enum AssignmentOrigin: OpenEnum {
    case manual
    case mode
    case snooze
    case unknown(String)

    public static let allKnown: [AssignmentOrigin] = [.manual, .mode, .snooze]

    public var rawValue: String {
        switch self {
        case .manual: "manual"
        case .mode: "mode"
        case .snooze: "snooze"
        case .unknown(let raw): raw
        }
    }
}

public struct EnvelopeActivity: Codable, Sendable, Hashable {
    public var confirmedMinutes: Int
    public var scheduledMinutes: Int

    public init(confirmedMinutes: Int, scheduledMinutes: Int) {
        self.confirmedMinutes = confirmedMinutes
        self.scheduledMinutes = scheduledMinutes
    }

    enum CodingKeys: String, CodingKey {
        case confirmedMinutes = "confirmed_minutes"
        case scheduledMinutes = "scheduled_minutes"
    }
}

/// A habit envelope's weekly frequency meter.
public struct WeekScore: Codable, Sendable, Hashable {
    public var done: Int
    public var target: Int

    public init(done: Int, target: Int) {
        self.done = done
        self.target = target
    }

    enum CodingKeys: String, CodingKey {
        case done
        case target
    }
}

/// An envelope row (`getEnvelopes` + owning project). TS `BudgetEnvelope`.
public struct BudgetEnvelope: Codable, Sendable, Hashable {
    public var envelopeType: EnvelopeType
    public var envelopeID: String
    public var title: String
    /// nil = snoozed for the week, or an uncapped project (#150); `funding` tells them apart.
    public var assigned: Int?
    public var activity: EnvelopeActivity
    /// assigned - (confirmed + scheduled).
    public var available: Int
    public var funding: EnvelopeFunding
    public var statusLine: String
    /// Minutes of this week's ask not yet covered; 0 for projects.
    public var neededMinutes: Int
    /// Habit envelopes only; the key is absent otherwise.
    public var weekScore: WeekScore?
    /// Owning project: the grouping key.
    public var projectID: String
    public var direction: TargetDirection?
    public var billable: Bool?
    /// The floor project this goal/habit is an activity of, else nil.
    public var umbrellaID: String?
    /// nil when the standing target applies.
    public var assignmentOrigin: AssignmentOrigin?
    public var standingMinutes: Int?

    public init(
        envelopeType: EnvelopeType,
        envelopeID: String,
        title: String,
        assigned: Int? = nil,
        activity: EnvelopeActivity,
        available: Int,
        funding: EnvelopeFunding,
        statusLine: String,
        neededMinutes: Int,
        weekScore: WeekScore? = nil,
        projectID: String,
        direction: TargetDirection? = nil,
        billable: Bool? = nil,
        umbrellaID: String? = nil,
        assignmentOrigin: AssignmentOrigin? = nil,
        standingMinutes: Int? = nil
    ) {
        self.envelopeType = envelopeType
        self.envelopeID = envelopeID
        self.title = title
        self.assigned = assigned
        self.activity = activity
        self.available = available
        self.funding = funding
        self.statusLine = statusLine
        self.neededMinutes = neededMinutes
        self.weekScore = weekScore
        self.projectID = projectID
        self.direction = direction
        self.billable = billable
        self.umbrellaID = umbrellaID
        self.assignmentOrigin = assignmentOrigin
        self.standingMinutes = standingMinutes
    }

    enum CodingKeys: String, CodingKey {
        case envelopeType = "envelope_type"
        case envelopeID = "envelope_id"
        case title
        case assigned
        case activity
        case available
        case funding
        case statusLine = "status_line"
        case neededMinutes = "needed_minutes"
        case weekScore = "week_score"
        case projectID = "project_id"
        case direction
        case billable
        case umbrellaID = "umbrella_id"
        case assignmentOrigin = "assignment_origin"
        case standingMinutes = "standing_minutes"
    }
}

/// GET /api/envelopes.
public struct EnvelopesPayload: Codable, Sendable, Hashable {
    public var week: String
    public var envelopes: [BudgetEnvelope]

    public init(week: String, envelopes: [BudgetEnvelope]) {
        self.week = week
        self.envelopes = envelopes
    }

    enum CodingKeys: String, CodingKey {
        case week
        case envelopes
    }
}

public struct EnvelopeMove: Codable, Sendable, Hashable, Identifiable {
    public var id: Int
    public var weekStart: String
    /// nil = funded from unassigned supply.
    public var fromType: EnvelopeType?
    public var fromID: String?
    /// nil = released back to supply.
    public var toType: EnvelopeType?
    public var toID: String?
    public var minutes: Int
    public var note: String?
    public var createdAt: String

    public init(
        id: Int,
        weekStart: String,
        fromType: EnvelopeType? = nil,
        fromID: String? = nil,
        toType: EnvelopeType? = nil,
        toID: String? = nil,
        minutes: Int,
        note: String? = nil,
        createdAt: String
    ) {
        self.id = id
        self.weekStart = weekStart
        self.fromType = fromType
        self.fromID = fromID
        self.toType = toType
        self.toID = toID
        self.minutes = minutes
        self.note = note
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id
        case weekStart = "week_start"
        case fromType = "from_type"
        case fromID = "from_id"
        case toType = "to_type"
        case toID = "to_id"
        case minutes
        case note
        case createdAt = "created_at"
    }

    public var createdAtDate: Date? { CanonicalUTC.date(from: createdAt) }
}

/// GET /api/moves: newest first.
public struct MovesPayload: Codable, Sendable, Hashable {
    public var week: String
    public var moves: [EnvelopeMove]

    public init(week: String, moves: [EnvelopeMove]) {
        self.week = week
        self.moves = moves
    }

    enum CodingKeys: String, CodingKey {
        case week
        case moves
    }
}

/// One category's slice of the week's supply (src/supply.ts CategorySupply).
public struct CategorySupply: Codable, Sendable, Hashable {
    public var categoryID: String
    /// window - events - blocked + opened + scheduled_outside.
    public var supplyMinutes: Int
    /// Server extra.
    public var windowMinutes: Int?
    /// Server extra.
    public var eventMinutes: Int?
    /// Server extra.
    public var blockedMinutes: Int?
    /// Server extra.
    public var openedMinutes: Int?
    /// Server extra.
    public var scheduledOutsideMinutes: Int?

    public init(
        categoryID: String,
        supplyMinutes: Int,
        windowMinutes: Int? = nil,
        eventMinutes: Int? = nil,
        blockedMinutes: Int? = nil,
        openedMinutes: Int? = nil,
        scheduledOutsideMinutes: Int? = nil
    ) {
        self.categoryID = categoryID
        self.supplyMinutes = supplyMinutes
        self.windowMinutes = windowMinutes
        self.eventMinutes = eventMinutes
        self.blockedMinutes = blockedMinutes
        self.openedMinutes = openedMinutes
        self.scheduledOutsideMinutes = scheduledOutsideMinutes
    }

    enum CodingKeys: String, CodingKey {
        case categoryID = "category_id"
        case supplyMinutes = "supply_minutes"
        case windowMinutes = "window_minutes"
        case eventMinutes = "event_minutes"
        case blockedMinutes = "blocked_minutes"
        case openedMinutes = "opened_minutes"
        case scheduledOutsideMinutes = "scheduled_outside_minutes"
    }
}

/// GET /api/supply (also embedded in the week and insights payloads).
public struct SupplyPayload: Codable, Sendable, Hashable {
    public var weekStart: String
    public var totalSupplyMinutes: Int
    public var assignedMinutes: Int
    /// Negative = overcommitted.
    public var toBeAssignedMinutes: Int
    public var byCategory: [CategorySupply]?

    public init(
        weekStart: String,
        totalSupplyMinutes: Int,
        assignedMinutes: Int,
        toBeAssignedMinutes: Int,
        byCategory: [CategorySupply]? = nil
    ) {
        self.weekStart = weekStart
        self.totalSupplyMinutes = totalSupplyMinutes
        self.assignedMinutes = assignedMinutes
        self.toBeAssignedMinutes = toBeAssignedMinutes
        self.byCategory = byCategory
    }

    enum CodingKeys: String, CodingKey {
        case weekStart = "week_start"
        case totalSupplyMinutes = "total_supply_minutes"
        case assignedMinutes = "assigned_minutes"
        case toBeAssignedMinutes = "to_be_assigned_minutes"
        case byCategory = "by_category"
    }
}

/// A week's assignment row (src/assignments.ts), returned by POST /api/assign.
public struct Assignment: Codable, Sendable, Hashable {
    public var envelopeType: EnvelopeType
    public var envelopeID: String
    public var weekStart: String
    /// nil = snoozed for the week.
    public var minutes: Int?
    public var note: String?
    public var updatedAt: String
    public var origin: AssignmentOrigin
    public var priorMinutes: Int?
    public var priorOrigin: AssignmentOrigin?
    public var priorNote: String?

    public init(
        envelopeType: EnvelopeType,
        envelopeID: String,
        weekStart: String,
        minutes: Int? = nil,
        note: String? = nil,
        updatedAt: String,
        origin: AssignmentOrigin,
        priorMinutes: Int? = nil,
        priorOrigin: AssignmentOrigin? = nil,
        priorNote: String? = nil
    ) {
        self.envelopeType = envelopeType
        self.envelopeID = envelopeID
        self.weekStart = weekStart
        self.minutes = minutes
        self.note = note
        self.updatedAt = updatedAt
        self.origin = origin
        self.priorMinutes = priorMinutes
        self.priorOrigin = priorOrigin
        self.priorNote = priorNote
    }

    enum CodingKeys: String, CodingKey {
        case envelopeType = "envelope_type"
        case envelopeID = "envelope_id"
        case weekStart = "week_start"
        case minutes
        case note
        case updatedAt = "updated_at"
        case origin
        case priorMinutes = "prior_minutes"
        case priorOrigin = "prior_origin"
        case priorNote = "prior_note"
    }

    public var updatedAtDate: Date? { CanonicalUTC.date(from: updatedAt) }
}
