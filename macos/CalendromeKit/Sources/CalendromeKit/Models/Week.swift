// Mirrors src/gui/app/types.ts (week payload) and src/gui/week-data.ts.
// Timestamps stay the server's strings (canonical UTC `YYYY-MM-DDTHH:MM:SSZ`);
// the `...Date` accessors parse them. No week or timezone math lives here.

import Foundation

public enum EntryStatus: OpenEnum {
    case unconfirmed
    case confirmed
    case unknown(String)

    public static let allKnown: [EntryStatus] = [.unconfirmed, .confirmed]

    public var rawValue: String {
        switch self {
        case .unconfirmed: "UNCONFIRMED"
        case .confirmed: "CONFIRMED"
        case .unknown(let raw): raw
        }
    }
}

public enum HabitInstanceStatus: OpenEnum {
    case planned
    case complete
    case skipped
    case unknown(String)

    public static let allKnown: [HabitInstanceStatus] = [.planned, .complete, .skipped]

    public var rawValue: String {
        switch self {
        case .planned: "PLANNED"
        case .complete: "COMPLETE"
        case .skipped: "SKIPPED"
        case .unknown(let raw): raw
        }
    }
}

/// 'placed' instances were put on the grid by hand (#138).
public enum HabitInstanceOrigin: OpenEnum {
    case generated
    case placed
    case unknown(String)

    public static let allKnown: [HabitInstanceOrigin] = [.generated, .placed]

    public var rawValue: String {
        switch self {
        case .generated: "generated"
        case .placed: "placed"
        case .unknown(let raw): raw
        }
    }
}

public enum GoalFlavor: OpenEnum {
    case byDate
    case refill
    case unknown(String)

    public static let allKnown: [GoalFlavor] = [.byDate, .refill]

    public var rawValue: String {
        switch self {
        case .byDate: "by_date"
        case .refill: "refill"
        case .unknown(let raw): raw
        }
    }
}

public enum GoalStatus: OpenEnum {
    case onTrack
    case behind
    case funded
    case complete
    case unknown(String)

    public static let allKnown: [GoalStatus] = [.onTrack, .behind, .funded, .complete]

    public var rawValue: String {
        switch self {
        case .onTrack: "on_track"
        case .behind: "behind"
        case .funded: "funded"
        case .complete: "complete"
        case .unknown(let raw): raw
        }
    }
}

/// An UNCONFIRMED placement block. Task-linked, goal-linked, or a bare project block.
public struct Placement: Codable, Sendable, Hashable, Identifiable {
    public var timeEntryID: Int
    public var taskID: Int?
    public var goalID: Int?
    public var startAt: String
    public var endAt: String
    public var status: EntryStatus
    public var durationMinutes: Int
    public var taskTitle: String?
    public var goalTitle: String?
    /// Names a task-less project block (place_block).
    public var notes: String?
    public var priority: Priority?
    public var projectID: String?

    public init(
        timeEntryID: Int,
        taskID: Int? = nil,
        goalID: Int? = nil,
        startAt: String,
        endAt: String,
        status: EntryStatus,
        durationMinutes: Int,
        taskTitle: String? = nil,
        goalTitle: String? = nil,
        notes: String? = nil,
        priority: Priority? = nil,
        projectID: String? = nil
    ) {
        self.timeEntryID = timeEntryID
        self.taskID = taskID
        self.goalID = goalID
        self.startAt = startAt
        self.endAt = endAt
        self.status = status
        self.durationMinutes = durationMinutes
        self.taskTitle = taskTitle
        self.goalTitle = goalTitle
        self.notes = notes
        self.priority = priority
        self.projectID = projectID
    }

    enum CodingKeys: String, CodingKey {
        case timeEntryID = "time_entry_id"
        case taskID = "task_id"
        case goalID = "goal_id"
        case startAt = "start_at"
        case endAt = "end_at"
        case status
        case durationMinutes = "duration_minutes"
        case taskTitle = "task_title"
        case goalTitle = "goal_title"
        case notes
        case priority
        case projectID = "project_id"
    }

    public var id: Int { timeEntryID }

    public var startAtDate: Date? { CanonicalUTC.date(from: startAt) }
    public var endAtDate: Date? { CanonicalUTC.date(from: endAt) }
}

/// A habit instance as the week payload joins it (display span + habit columns).
public struct HabitInstance: Codable, Sendable, Hashable, Identifiable {
    public var id: Int
    public var habitID: Int
    public var origin: HabitInstanceOrigin
    /// Immutable slot identity (regeneration dedupe); never moves.
    public var scheduledStart: String
    public var scheduledEnd: String
    /// SKIPPED instances stay in the payload for the weekly meter; the timeline filters them out.
    public var status: HabitInstanceStatus
    public var timeEntryID: Int?
    /// Display truth: the linked entry's span, falling back to the slot.
    public var startAt: String
    public var endAt: String
    public var habitTitle: String
    public var projectID: String
    public var habitDuration: Int
    /// Server extra.
    public var calendarEventID: String?
    /// Server extra.
    public var completedAt: String?

    public init(
        id: Int,
        habitID: Int,
        origin: HabitInstanceOrigin,
        scheduledStart: String,
        scheduledEnd: String,
        status: HabitInstanceStatus,
        timeEntryID: Int? = nil,
        startAt: String,
        endAt: String,
        habitTitle: String,
        projectID: String,
        habitDuration: Int,
        calendarEventID: String? = nil,
        completedAt: String? = nil
    ) {
        self.id = id
        self.habitID = habitID
        self.origin = origin
        self.scheduledStart = scheduledStart
        self.scheduledEnd = scheduledEnd
        self.status = status
        self.timeEntryID = timeEntryID
        self.startAt = startAt
        self.endAt = endAt
        self.habitTitle = habitTitle
        self.projectID = projectID
        self.habitDuration = habitDuration
        self.calendarEventID = calendarEventID
        self.completedAt = completedAt
    }

    enum CodingKeys: String, CodingKey {
        case id
        case habitID = "habit_id"
        case origin
        case scheduledStart = "scheduled_start"
        case scheduledEnd = "scheduled_end"
        case status
        case timeEntryID = "time_entry_id"
        case startAt = "start_at"
        case endAt = "end_at"
        case habitTitle = "habit_title"
        case projectID = "project_id"
        case habitDuration = "habit_duration"
        case calendarEventID = "calendar_event_id"
        case completedAt = "completed_at"
    }

    public var scheduledStartDate: Date? { CanonicalUTC.date(from: scheduledStart) }
    public var scheduledEndDate: Date? { CanonicalUTC.date(from: scheduledEnd) }
    public var startAtDate: Date? { CanonicalUTC.date(from: startAt) }
    public var endAtDate: Date? { CanonicalUTC.date(from: endAt) }
    public var completedAtDate: Date? { CanonicalUTC.date(from: completedAt) }
}

/// A CONFIRMED entry in the legacy time_logs shape.
public struct TimeLog: Codable, Sendable, Hashable, Identifiable {
    public var id: Int
    public var taskID: Int?
    public var goalID: Int?
    public var startedAt: String
    public var stoppedAt: String
    public var durationMinutes: Int
    public var notes: String?
    public var taskTitle: String?
    public var goalTitle: String?
    public var projectID: String?

    public init(
        id: Int,
        taskID: Int? = nil,
        goalID: Int? = nil,
        startedAt: String,
        stoppedAt: String,
        durationMinutes: Int,
        notes: String? = nil,
        taskTitle: String? = nil,
        goalTitle: String? = nil,
        projectID: String? = nil
    ) {
        self.id = id
        self.taskID = taskID
        self.goalID = goalID
        self.startedAt = startedAt
        self.stoppedAt = stoppedAt
        self.durationMinutes = durationMinutes
        self.notes = notes
        self.taskTitle = taskTitle
        self.goalTitle = goalTitle
        self.projectID = projectID
    }

    enum CodingKeys: String, CodingKey {
        case id
        case taskID = "task_id"
        case goalID = "goal_id"
        case startedAt = "started_at"
        case stoppedAt = "stopped_at"
        case durationMinutes = "duration_minutes"
        case notes
        case taskTitle = "task_title"
        case goalTitle = "goal_title"
        case projectID = "project_id"
    }

    public var startedAtDate: Date? { CanonicalUTC.date(from: startedAt) }
    public var stoppedAtDate: Date? { CanonicalUTC.date(from: stoppedAt) }
}

public struct Budget: Codable, Sendable, Hashable {
    public var projectID: String
    /// nil = uncapped, or snoozed when `snoozed` is true; 0 = a real 0h cap.
    public var assignedMinutes: Int?
    public var confirmedMinutes: Int
    public var scheduledMinutes: Int
    public var snoozed: Bool
    /// Server extra.
    public var weekStart: String?
    /// Server extra: nil when uncapped.
    public var availableMinutes: Int?
    /// Server extra.
    public var overspent: Bool?

    public init(
        projectID: String,
        assignedMinutes: Int? = nil,
        confirmedMinutes: Int,
        scheduledMinutes: Int,
        snoozed: Bool,
        weekStart: String? = nil,
        availableMinutes: Int? = nil,
        overspent: Bool? = nil
    ) {
        self.projectID = projectID
        self.assignedMinutes = assignedMinutes
        self.confirmedMinutes = confirmedMinutes
        self.scheduledMinutes = scheduledMinutes
        self.snoozed = snoozed
        self.weekStart = weekStart
        self.availableMinutes = availableMinutes
        self.overspent = overspent
    }

    enum CodingKeys: String, CodingKey {
        case projectID = "project_id"
        case assignedMinutes = "assigned_minutes"
        case confirmedMinutes = "confirmed_minutes"
        case scheduledMinutes = "scheduled_minutes"
        case snoozed
        case weekStart = "week_start"
        case availableMinutes = "available_minutes"
        case overspent
    }
}

public struct CalendarEvent: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    /// The mirroring time_entry row (an agent placement may feed it).
    public var timeEntryID: Int?
    public var calendarID: String
    public var projectID: String?
    public var summary: String
    public var start: String
    public var end: String
    public var durationMinutes: Int
    /// SQLite 0/1.
    public var isMeeting: Int
    public var status: EntryStatus
    /// Server extra.
    public var syncedAt: String?

    public init(
        id: String,
        timeEntryID: Int? = nil,
        calendarID: String,
        projectID: String? = nil,
        summary: String,
        start: String,
        end: String,
        durationMinutes: Int,
        isMeeting: Int,
        status: EntryStatus,
        syncedAt: String? = nil
    ) {
        self.id = id
        self.timeEntryID = timeEntryID
        self.calendarID = calendarID
        self.projectID = projectID
        self.summary = summary
        self.start = start
        self.end = end
        self.durationMinutes = durationMinutes
        self.isMeeting = isMeeting
        self.status = status
        self.syncedAt = syncedAt
    }

    enum CodingKeys: String, CodingKey {
        case id
        case timeEntryID = "time_entry_id"
        case calendarID = "calendar_id"
        case projectID = "project_id"
        case summary
        case start
        case end
        case durationMinutes = "duration_minutes"
        case isMeeting = "is_meeting"
        case status
        case syncedAt = "synced_at"
    }

    public var startDate: Date? { CanonicalUTC.date(from: start) }
    public var endDate: Date? { CanonicalUTC.date(from: end) }
    public var syncedAtDate: Date? { CanonicalUTC.date(from: syncedAt) }
}

public struct AvailabilityOverride: Codable, Sendable, Hashable, Identifiable {
    public var id: Int
    public var start: String
    public var end: String
    /// 0 = blocked (block_time), 1 = open (open_time).
    public var available: Int
    public var categoryID: String?
    public var reason: String?
    /// Server extra.
    public var createdAt: String?

    public init(
        id: Int,
        start: String,
        end: String,
        available: Int,
        categoryID: String? = nil,
        reason: String? = nil,
        createdAt: String? = nil
    ) {
        self.id = id
        self.start = start
        self.end = end
        self.available = available
        self.categoryID = categoryID
        self.reason = reason
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id
        case start
        case end
        case available
        case categoryID = "category_id"
        case reason
        case createdAt = "created_at"
    }

    public var startDate: Date? { CanonicalUTC.date(from: start) }
    public var endDate: Date? { CanonicalUTC.date(from: end) }
    public var createdAtDate: Date? { CanonicalUTC.date(from: createdAt) }
}

/// `goalProgress` output embedded per goal (#106).
public struct GoalProgress: Codable, Sendable, Hashable {
    public var goalID: Int
    public var weekStart: String
    public var flavor: GoalFlavor
    public var targetMinutes: Int
    public var confirmedMinutes: Int
    public var scheduledMinutes: Int
    public var weekConfirmed: Int
    public var weekScheduled: Int
    /// by-date only.
    public var remainingMinutes: Int?
    /// by-date only.
    public var weeksLeft: Int?
    public var weeklyAsk: Int
    public var neededThisWeek: Int
    public var status: GoalStatus

    public init(
        goalID: Int,
        weekStart: String,
        flavor: GoalFlavor,
        targetMinutes: Int,
        confirmedMinutes: Int,
        scheduledMinutes: Int,
        weekConfirmed: Int,
        weekScheduled: Int,
        remainingMinutes: Int? = nil,
        weeksLeft: Int? = nil,
        weeklyAsk: Int,
        neededThisWeek: Int,
        status: GoalStatus
    ) {
        self.goalID = goalID
        self.weekStart = weekStart
        self.flavor = flavor
        self.targetMinutes = targetMinutes
        self.confirmedMinutes = confirmedMinutes
        self.scheduledMinutes = scheduledMinutes
        self.weekConfirmed = weekConfirmed
        self.weekScheduled = weekScheduled
        self.remainingMinutes = remainingMinutes
        self.weeksLeft = weeksLeft
        self.weeklyAsk = weeklyAsk
        self.neededThisWeek = neededThisWeek
        self.status = status
    }

    enum CodingKeys: String, CodingKey {
        case goalID = "goal_id"
        case weekStart = "week_start"
        case flavor
        case targetMinutes = "target_minutes"
        case confirmedMinutes = "confirmed_minutes"
        case scheduledMinutes = "scheduled_minutes"
        case weekConfirmed = "week_confirmed"
        case weekScheduled = "week_scheduled"
        case remainingMinutes = "remaining_minutes"
        case weeksLeft = "weeks_left"
        case weeklyAsk = "weekly_ask"
        case neededThisWeek = "needed_this_week"
        case status
    }
}

public struct Goal: Codable, Sendable, Hashable, Identifiable {
    public var id: Int
    public var projectID: String
    public var title: String
    public var notes: String?
    public var targetMinutes: Int
    public var due: String?
    public var refillPeriod: String?
    public var minChunkMinutes: Int?
    public var progress: GoalProgress
    /// Server extra: SQLite 0/1.
    public var active: Int?
    /// Server extra.
    public var createdAt: String?

    public init(
        id: Int,
        projectID: String,
        title: String,
        notes: String? = nil,
        targetMinutes: Int,
        due: String? = nil,
        refillPeriod: String? = nil,
        minChunkMinutes: Int? = nil,
        progress: GoalProgress,
        active: Int? = nil,
        createdAt: String? = nil
    ) {
        self.id = id
        self.projectID = projectID
        self.title = title
        self.notes = notes
        self.targetMinutes = targetMinutes
        self.due = due
        self.refillPeriod = refillPeriod
        self.minChunkMinutes = minChunkMinutes
        self.progress = progress
        self.active = active
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id
        case projectID = "project_id"
        case title
        case notes
        case targetMinutes = "target_minutes"
        case due
        case refillPeriod = "refill_period"
        case minChunkMinutes = "min_chunk_minutes"
        case progress
        case active
        case createdAt = "created_at"
    }

    public var createdAtDate: Date? { CanonicalUTC.date(from: createdAt) }
}

/// Weekly frequency meter for a habit: "3/4 this week".
public struct HabitScore: Codable, Sendable, Hashable, Identifiable {
    public var habitID: Int
    public var title: String
    public var projectID: String
    public var durationMinutes: Int
    public var done: Int
    public var target: Int
    /// Instances still placeable this week: target - (PLANNED + COMPLETE).
    public var remaining: Int

    public init(
        habitID: Int,
        title: String,
        projectID: String,
        durationMinutes: Int,
        done: Int,
        target: Int,
        remaining: Int
    ) {
        self.habitID = habitID
        self.title = title
        self.projectID = projectID
        self.durationMinutes = durationMinutes
        self.done = done
        self.target = target
        self.remaining = remaining
    }

    enum CodingKeys: String, CodingKey {
        case habitID = "habit_id"
        case title
        case projectID = "project_id"
        case durationMinutes = "duration_minutes"
        case done
        case target
        case remaining
    }

    public var id: Int { habitID }
}

/// Week-level envelope totals.
public struct EnvelopeSummary: Codable, Sendable, Hashable {
    public var assignedMinutes: Int
    public var confirmedMinutes: Int
    public var scheduledMinutes: Int

    public init(assignedMinutes: Int, confirmedMinutes: Int, scheduledMinutes: Int) {
        self.assignedMinutes = assignedMinutes
        self.confirmedMinutes = confirmedMinutes
        self.scheduledMinutes = scheduledMinutes
    }

    enum CodingKeys: String, CodingKey {
        case assignedMinutes = "assigned_minutes"
        case confirmedMinutes = "confirmed_minutes"
        case scheduledMinutes = "scheduled_minutes"
    }
}

/// Latest sync_log row, judged against the requested week (#133).
public struct LastSync: Codable, Sendable, Hashable {
    public var syncedAt: String
    public var windowFrom: String?
    public var windowTo: String?
    public var received: Int
    public var inserted: Int
    public var updated: Int
    public var deleted: Int
    public var warnings: [String]
    public var coversRange: Bool

    public init(
        syncedAt: String,
        windowFrom: String? = nil,
        windowTo: String? = nil,
        received: Int,
        inserted: Int,
        updated: Int,
        deleted: Int,
        warnings: [String],
        coversRange: Bool
    ) {
        self.syncedAt = syncedAt
        self.windowFrom = windowFrom
        self.windowTo = windowTo
        self.received = received
        self.inserted = inserted
        self.updated = updated
        self.deleted = deleted
        self.warnings = warnings
        self.coversRange = coversRange
    }

    enum CodingKeys: String, CodingKey {
        case syncedAt = "synced_at"
        case windowFrom = "window_from"
        case windowTo = "window_to"
        case received
        case inserted
        case updated
        case deleted
        case warnings
        case coversRange = "covers_range"
    }

    public var syncedAtDate: Date? { CanonicalUTC.date(from: syncedAt) }
}

public enum AgentLaneState: OpenEnum {
    case queued
    case running
    case review
    case reviewed
    case failed
    case unknown(String)

    public static let allKnown: [AgentLaneState] = [.queued, .running, .review, .reviewed, .failed]

    public var rawValue: String {
        switch self {
        case .queued: "queued"
        case .running: "running"
        case .review: "review"
        case .reviewed: "reviewed"
        case .failed: "failed"
        case .unknown(let raw): raw
        }
    }
}

/// One agent placement or run in the week's agent lane (src/gui/agent-lane.ts). Read-only; never human hours.
public struct AgentLaneItem: Codable, Sendable, Hashable, Identifiable {
    /// Stable key: `p-<time_entry_id>` or `r-<run_id>`.
    public var key: String
    public var timeEntryID: Int?
    public var runID: Int?
    public var taskID: Int
    public var title: String
    public var projectID: String
    public var startAt: String
    public var endAt: String
    public var minutes: Int
    public var state: AgentLaneState
    public var agent: String?
    public var summary: String?
    public var feedsTimeEntryID: Int?
    public var feedsStartAt: String?
    public var feedsTitle: String?

    public init(
        key: String,
        timeEntryID: Int? = nil,
        runID: Int? = nil,
        taskID: Int,
        title: String,
        projectID: String,
        startAt: String,
        endAt: String,
        minutes: Int,
        state: AgentLaneState,
        agent: String? = nil,
        summary: String? = nil,
        feedsTimeEntryID: Int? = nil,
        feedsStartAt: String? = nil,
        feedsTitle: String? = nil
    ) {
        self.key = key
        self.timeEntryID = timeEntryID
        self.runID = runID
        self.taskID = taskID
        self.title = title
        self.projectID = projectID
        self.startAt = startAt
        self.endAt = endAt
        self.minutes = minutes
        self.state = state
        self.agent = agent
        self.summary = summary
        self.feedsTimeEntryID = feedsTimeEntryID
        self.feedsStartAt = feedsStartAt
        self.feedsTitle = feedsTitle
    }

    enum CodingKeys: String, CodingKey {
        case key
        case timeEntryID = "time_entry_id"
        case runID = "run_id"
        case taskID = "task_id"
        case title
        case projectID = "project_id"
        case startAt = "start_at"
        case endAt = "end_at"
        case minutes
        case state
        case agent
        case summary
        case feedsTimeEntryID = "feeds_time_entry_id"
        case feedsStartAt = "feeds_start_at"
        case feedsTitle = "feeds_title"
    }

    public var id: String { key }

    public var startAtDate: Date? { CanonicalUTC.date(from: startAt) }
    public var endAtDate: Date? { CanonicalUTC.date(from: endAt) }
    public var feedsStartAtDate: Date? { CanonicalUTC.date(from: feedsStartAt) }
}

/// GET /api/week. Timeline entities carry one day of slack on each edge (#133).
public struct WeekPayload: Codable, Sendable, Hashable {
    public var start: String
    public var end: String
    public var tasks: [TaskItem]
    public var placements: [Placement]
    public var habitInstances: [HabitInstance]
    public var timeLogs: [TimeLog]
    public var budgets: [Budget]
    public var calendarEvents: [CalendarEvent]
    public var availability: [AvailabilityOverride]
    public var goals: [Goal]
    public var habitScores: [HabitScore]
    public var envelopeSummary: EnvelopeSummary
    /// Same rows as /api/envelopes.
    public var envelopes: [BudgetEnvelope]
    /// Same as /api/supply.
    public var supply: SupplyPayload
    /// Absent on a server that predates the agent lane; see `agentLaneItems`.
    public var agentLane: [AgentLaneItem]?
    public var lastSync: LastSync?

    public init(
        start: String,
        end: String,
        tasks: [TaskItem],
        placements: [Placement],
        habitInstances: [HabitInstance],
        timeLogs: [TimeLog],
        budgets: [Budget],
        calendarEvents: [CalendarEvent],
        availability: [AvailabilityOverride],
        goals: [Goal],
        habitScores: [HabitScore],
        envelopeSummary: EnvelopeSummary,
        envelopes: [BudgetEnvelope],
        supply: SupplyPayload,
        agentLane: [AgentLaneItem]? = nil,
        lastSync: LastSync? = nil
    ) {
        self.start = start
        self.end = end
        self.tasks = tasks
        self.placements = placements
        self.habitInstances = habitInstances
        self.timeLogs = timeLogs
        self.budgets = budgets
        self.calendarEvents = calendarEvents
        self.availability = availability
        self.goals = goals
        self.habitScores = habitScores
        self.envelopeSummary = envelopeSummary
        self.envelopes = envelopes
        self.supply = supply
        self.agentLane = agentLane
        self.lastSync = lastSync
    }

    enum CodingKeys: String, CodingKey {
        case start
        case end
        case tasks
        case placements
        case habitInstances = "habit_instances"
        case timeLogs = "time_logs"
        case budgets
        case calendarEvents = "calendar_events"
        case availability
        case goals
        case habitScores = "habit_scores"
        case envelopeSummary = "envelope_summary"
        case envelopes
        case supply
        case agentLane = "agent_lane"
        case lastSync = "last_sync"
    }
}
