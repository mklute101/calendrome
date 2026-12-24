// Mirrors src/gui/app/types.ts (insights view) and src/insights.ts. Read-only.

import Foundation

public enum GoalPace: OpenEnum {
    case complete
    case funded
    case onPace
    case behind
    case unknown(String)

    public static let allKnown: [GoalPace] = [.complete, .funded, .onPace, .behind]

    public var rawValue: String {
        switch self {
        case .complete: "complete"
        case .funded: "funded"
        case .onPace: "on_pace"
        case .behind: "behind"
        case .unknown(let raw): raw
        }
    }
}

public enum LookaheadKind: OpenEnum {
    case task
    case goal
    case habit
    case block
    case unknown(String)

    public static let allKnown: [LookaheadKind] = [.task, .goal, .habit, .block]

    public var rawValue: String {
        switch self {
        case .task: "task"
        case .goal: "goal"
        case .habit: "habit"
        case .block: "block"
        case .unknown(let raw): raw
        }
    }
}

public struct HabitWeekPoint: Codable, Sendable, Hashable {
    public var weekStart: String
    public var done: Int
    public var target: Int
    public var met: Bool

    public init(
        weekStart: String,
        done: Int,
        target: Int,
        met: Bool
    ) {
        self.weekStart = weekStart
        self.done = done
        self.target = target
        self.met = met
    }

    enum CodingKeys: String, CodingKey {
        case weekStart = "week_start"
        case done
        case target
        case met
    }
}

public struct HabitInsight: Codable, Sendable, Hashable, Identifiable {
    public var habitID: Int
    public var title: String
    public var projectID: String
    public var durationMinutes: Int
    public var done: Int
    public var target: Int
    public var streakWeeks: Int
    /// Oldest to newest, ending at the requested week.
    public var recent: [HabitWeekPoint]

    public init(
        habitID: Int,
        title: String,
        projectID: String,
        durationMinutes: Int,
        done: Int,
        target: Int,
        streakWeeks: Int,
        recent: [HabitWeekPoint]
    ) {
        self.habitID = habitID
        self.title = title
        self.projectID = projectID
        self.durationMinutes = durationMinutes
        self.done = done
        self.target = target
        self.streakWeeks = streakWeeks
        self.recent = recent
    }

    enum CodingKeys: String, CodingKey {
        case habitID = "habit_id"
        case title
        case projectID = "project_id"
        case durationMinutes = "duration_minutes"
        case done
        case target
        case streakWeeks = "streak_weeks"
        case recent
    }

    public var id: Int { habitID }
}

public struct TrendPoint: Codable, Sendable, Hashable {
    public var weekStart: String
    public var assigned: Int?
    public var confirmed: Int
    public var scheduled: Int
    public var funding: EnvelopeFunding

    public init(
        weekStart: String,
        assigned: Int? = nil,
        confirmed: Int,
        scheduled: Int,
        funding: EnvelopeFunding
    ) {
        self.weekStart = weekStart
        self.assigned = assigned
        self.confirmed = confirmed
        self.scheduled = scheduled
        self.funding = funding
    }

    enum CodingKeys: String, CodingKey {
        case weekStart = "week_start"
        case assigned
        case confirmed
        case scheduled
        case funding
    }
}

public struct WeekTotals: Codable, Sendable, Hashable {
    public var weekStart: String
    public var supply: Int
    public var assigned: Int
    public var confirmed: Int
    public var scheduled: Int

    public init(
        weekStart: String,
        supply: Int,
        assigned: Int,
        confirmed: Int,
        scheduled: Int
    ) {
        self.weekStart = weekStart
        self.supply = supply
        self.assigned = assigned
        self.confirmed = confirmed
        self.scheduled = scheduled
    }

    enum CodingKeys: String, CodingKey {
        case weekStart = "week_start"
        case supply
        case assigned
        case confirmed
        case scheduled
    }
}

public struct LookaheadEntry: Codable, Sendable, Hashable, Identifiable {
    public var timeEntryID: Int
    public var startAt: String
    public var endAt: String
    /// Minutes still ahead (a running block counts only its remainder).
    public var minutes: Int
    public var title: String
    public var projectID: String?
    public var kind: LookaheadKind
    /// Local civil date in the entry's category timezone (server-computed).
    public var day: String
    public var inProgress: Bool

    public init(
        timeEntryID: Int,
        startAt: String,
        endAt: String,
        minutes: Int,
        title: String,
        projectID: String? = nil,
        kind: LookaheadKind,
        day: String,
        inProgress: Bool
    ) {
        self.timeEntryID = timeEntryID
        self.startAt = startAt
        self.endAt = endAt
        self.minutes = minutes
        self.title = title
        self.projectID = projectID
        self.kind = kind
        self.day = day
        self.inProgress = inProgress
    }

    enum CodingKeys: String, CodingKey {
        case timeEntryID = "time_entry_id"
        case startAt = "start_at"
        case endAt = "end_at"
        case minutes
        case title
        case projectID = "project_id"
        case kind
        case day
        case inProgress = "in_progress"
    }

    public var id: Int { timeEntryID }

    public var startAtDate: Date? { CanonicalUTC.date(from: startAt) }
    public var endAtDate: Date? { CanonicalUTC.date(from: endAt) }
}

public struct LookaheadDay: Codable, Sendable, Hashable {
    public var date: String
    public var openMinutes: Int
    /// Keyed by category id.
    public var openByCategory: [String: Int]
    public var scheduledMinutes: Int
    public var meetingMinutes: Int
    /// open - scheduled; negative = overbooked.
    public var headroomMinutes: Int
    public var overbookedMinutes: Int
    public var entries: [LookaheadEntry]

    public init(
        date: String,
        openMinutes: Int,
        openByCategory: [String: Int],
        scheduledMinutes: Int,
        meetingMinutes: Int,
        headroomMinutes: Int,
        overbookedMinutes: Int,
        entries: [LookaheadEntry]
    ) {
        self.date = date
        self.openMinutes = openMinutes
        self.openByCategory = openByCategory
        self.scheduledMinutes = scheduledMinutes
        self.meetingMinutes = meetingMinutes
        self.headroomMinutes = headroomMinutes
        self.overbookedMinutes = overbookedMinutes
        self.entries = entries
    }

    enum CodingKeys: String, CodingKey {
        case date
        case openMinutes = "open_minutes"
        case openByCategory = "open_by_category"
        case scheduledMinutes = "scheduled_minutes"
        case meetingMinutes = "meeting_minutes"
        case headroomMinutes = "headroom_minutes"
        case overbookedMinutes = "overbooked_minutes"
        case entries
    }
}

public struct DueUnplaced: Codable, Sendable, Hashable, Identifiable {
    public var taskID: Int
    public var title: String
    public var projectID: String
    public var due: String
    public var durationMinutes: Int
    public var priority: Priority
    public var overdue: Bool

    public init(
        taskID: Int,
        title: String,
        projectID: String,
        due: String,
        durationMinutes: Int,
        priority: Priority,
        overdue: Bool
    ) {
        self.taskID = taskID
        self.title = title
        self.projectID = projectID
        self.due = due
        self.durationMinutes = durationMinutes
        self.priority = priority
        self.overdue = overdue
    }

    enum CodingKeys: String, CodingKey {
        case taskID = "task_id"
        case title
        case projectID = "project_id"
        case due
        case durationMinutes = "duration_minutes"
        case priority
        case overdue
    }

    public var id: Int { taskID }
}

/// A goal or habit whose week's ask is not covered yet.
public struct AskAtRisk: Codable, Sendable, Hashable {
    public var type: EnvelopeType
    public var id: String
    public var title: String
    public var projectID: String
    public var neededMinutes: Int

    public init(
        type: EnvelopeType,
        id: String,
        title: String,
        projectID: String,
        neededMinutes: Int
    ) {
        self.type = type
        self.id = id
        self.title = title
        self.projectID = projectID
        self.neededMinutes = neededMinutes
    }

    enum CodingKeys: String, CodingKey {
        case type
        case id
        case title
        case projectID = "project_id"
        case neededMinutes = "needed_minutes"
    }
}

public struct AwaitingReview: Codable, Sendable, Hashable {
    public var count: Int
    public var minutes: Int

    public init(count: Int, minutes: Int) {
        self.count = count
        self.minutes = minutes
    }

    enum CodingKeys: String, CodingKey {
        case count
        case minutes
    }
}

public struct AtRisk: Codable, Sendable, Hashable {
    public var overbookedDays: [String]
    public var unmetAskMinutes: Int
    public var placeableHeadroomMinutes: Int
    public var askShortfallMinutes: Int

    public init(
        overbookedDays: [String],
        unmetAskMinutes: Int,
        placeableHeadroomMinutes: Int,
        askShortfallMinutes: Int
    ) {
        self.overbookedDays = overbookedDays
        self.unmetAskMinutes = unmetAskMinutes
        self.placeableHeadroomMinutes = placeableHeadroomMinutes
        self.askShortfallMinutes = askShortfallMinutes
    }

    enum CodingKeys: String, CodingKey {
        case overbookedDays = "overbooked_days"
        case unmetAskMinutes = "unmet_ask_minutes"
        case placeableHeadroomMinutes = "placeable_headroom_minutes"
        case askShortfallMinutes = "ask_shortfall_minutes"
    }
}

public struct Lookahead: Codable, Sendable, Hashable {
    /// The instant the look-ahead starts from (server clock).
    public var now: String
    public var inWeek: Bool
    public var remaining: [LookaheadEntry]
    public var remainingScheduledMinutes: Int
    public var remainingMeetingMinutes: Int
    public var remainingSupplyMinutes: Int
    /// Keyed by category id.
    public var remainingSupplyByCategory: [String: Int]
    public var headroomMinutes: Int
    public var days: [LookaheadDay]
    public var awaitingReview: AwaitingReview
    public var dueUnplaced: [DueUnplaced]
    public var asks: [AskAtRisk]
    public var atRisk: AtRisk

    public init(
        now: String,
        inWeek: Bool,
        remaining: [LookaheadEntry],
        remainingScheduledMinutes: Int,
        remainingMeetingMinutes: Int,
        remainingSupplyMinutes: Int,
        remainingSupplyByCategory: [String: Int],
        headroomMinutes: Int,
        days: [LookaheadDay],
        awaitingReview: AwaitingReview,
        dueUnplaced: [DueUnplaced],
        asks: [AskAtRisk],
        atRisk: AtRisk
    ) {
        self.now = now
        self.inWeek = inWeek
        self.remaining = remaining
        self.remainingScheduledMinutes = remainingScheduledMinutes
        self.remainingMeetingMinutes = remainingMeetingMinutes
        self.remainingSupplyMinutes = remainingSupplyMinutes
        self.remainingSupplyByCategory = remainingSupplyByCategory
        self.headroomMinutes = headroomMinutes
        self.days = days
        self.awaitingReview = awaitingReview
        self.dueUnplaced = dueUnplaced
        self.asks = asks
        self.atRisk = atRisk
    }

    enum CodingKeys: String, CodingKey {
        case now
        case inWeek = "in_week"
        case remaining
        case remainingScheduledMinutes = "remaining_scheduled_minutes"
        case remainingMeetingMinutes = "remaining_meeting_minutes"
        case remainingSupplyMinutes = "remaining_supply_minutes"
        case remainingSupplyByCategory = "remaining_supply_by_category"
        case headroomMinutes = "headroom_minutes"
        case days
        case awaitingReview = "awaiting_review"
        case dueUnplaced = "due_unplaced"
        case asks
        case atRisk = "at_risk"
    }

    public var nowDate: Date? { CanonicalUTC.date(from: now) }
}

public struct GoalWeekPoint: Codable, Sendable, Hashable {
    public var weekStart: String
    public var weeklyAsk: Int
    public var weekConfirmed: Int
    public var weekScheduled: Int
    public var status: GoalStatus
    public var met: Bool

    public init(
        weekStart: String,
        weeklyAsk: Int,
        weekConfirmed: Int,
        weekScheduled: Int,
        status: GoalStatus,
        met: Bool
    ) {
        self.weekStart = weekStart
        self.weeklyAsk = weeklyAsk
        self.weekConfirmed = weekConfirmed
        self.weekScheduled = weekScheduled
        self.status = status
        self.met = met
    }

    enum CodingKeys: String, CodingKey {
        case weekStart = "week_start"
        case weeklyAsk = "weekly_ask"
        case weekConfirmed = "week_confirmed"
        case weekScheduled = "week_scheduled"
        case status
        case met
    }
}

/// A goal row of the insights payload: the week-view Goal plus pace and history.
public struct GoalInsight: Codable, Sendable, Hashable, Identifiable {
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
    public var pace: GoalPace
    /// Share of the week elapsed at the server's now, 0...1.
    public var elapsed: Double
    public var expectedMinutes: Int
    public var recent: [GoalWeekPoint]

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
        createdAt: String? = nil,
        pace: GoalPace,
        elapsed: Double,
        expectedMinutes: Int,
        recent: [GoalWeekPoint]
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
        self.pace = pace
        self.elapsed = elapsed
        self.expectedMinutes = expectedMinutes
        self.recent = recent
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
        case pace
        case elapsed
        case expectedMinutes = "expected_minutes"
        case recent
    }

    public var createdAtDate: Date? { CanonicalUTC.date(from: createdAt) }
}

public struct ProjectTrend: Codable, Sendable, Hashable {
    public var projectID: String
    public var title: String
    public var points: [TrendPoint]

    public init(projectID: String, title: String, points: [TrendPoint]) {
        self.projectID = projectID
        self.title = title
        self.points = points
    }

    enum CodingKeys: String, CodingKey {
        case projectID = "project_id"
        case title
        case points
    }
}

public struct InsightsTrend: Codable, Sendable, Hashable {
    public var weeks: [String]
    public var projects: [ProjectTrend]
    public var totals: [WeekTotals]

    public init(weeks: [String], projects: [ProjectTrend], totals: [WeekTotals]) {
        self.weeks = weeks
        self.projects = projects
        self.totals = totals
    }

    enum CodingKeys: String, CodingKey {
        case weeks
        case projects
        case totals
    }
}

/// GET /api/insights.
public struct InsightsPayload: Codable, Sendable, Hashable {
    public var weekStart: String
    public var supply: SupplyPayload
    public var envelopes: [BudgetEnvelope]
    public var goals: [GoalInsight]
    public var habits: [HabitInsight]
    public var trend: InsightsTrend
    public var lookahead: Lookahead

    public init(
        weekStart: String,
        supply: SupplyPayload,
        envelopes: [BudgetEnvelope],
        goals: [GoalInsight],
        habits: [HabitInsight],
        trend: InsightsTrend,
        lookahead: Lookahead
    ) {
        self.weekStart = weekStart
        self.supply = supply
        self.envelopes = envelopes
        self.goals = goals
        self.habits = habits
        self.trend = trend
        self.lookahead = lookahead
    }

    enum CodingKeys: String, CodingKey {
        case weekStart = "week_start"
        case supply
        case envelopes
        case goals
        case habits
        case trend
        case lookahead
    }
}
