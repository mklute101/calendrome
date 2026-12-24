// Mirrors src/gui/app/types.ts (wrapped) and src/wrapped.ts. Read-only.
// A card's payload is nil when its skip rule dropped it from `deck`.

import Foundation

public enum WrappedCardID: OpenEnum {
    case intro
    case topProjects
    case archetype
    case shape
    case deepHour
    case gotAway
    case habits
    case goals
    case weeksKept
    case agents
    case roast
    case outro
    case unknown(String)

    public static let allKnown: [WrappedCardID] = [.intro, .topProjects, .archetype, .shape, .deepHour, .gotAway, .habits, .goals, .weeksKept, .agents, .roast, .outro]

    public var rawValue: String {
        switch self {
        case .intro: "intro"
        case .topProjects: "top_projects"
        case .archetype: "archetype"
        case .shape: "shape"
        case .deepHour: "deep_hour"
        case .gotAway: "got_away"
        case .habits: "habits"
        case .goals: "goals"
        case .weeksKept: "weeks_kept"
        case .agents: "agents"
        case .roast: "roast"
        case .outro: "outro"
        case .unknown(let raw): raw
        }
    }
}

public enum WrappedRoastKind: OpenEnum {
    case skippedHabit
    case snoozedEnvelope
    case reviewBacklog
    case estimateMiss
    case unknown(String)

    public static let allKnown: [WrappedRoastKind] = [.skippedHabit, .snoozedEnvelope, .reviewBacklog, .estimateMiss]

    public var rawValue: String {
        switch self {
        case .skippedHabit: "skipped_habit"
        case .snoozedEnvelope: "snoozed_envelope"
        case .reviewBacklog: "review_backlog"
        case .estimateMiss: "estimate_miss"
        case .unknown(let raw): raw
        }
    }
}

public struct WrappedTotals: Codable, Sendable, Hashable {
    public var workMinutes: Int
    public var meetingMinutes: Int
    public var goalMinutes: Int
    public var habitMinutes: Int
    public var trackedMinutes: Int
    public var workedDays: Int
    public var entries: Int
    public var firstDay: String?
    public var lastDay: String?

    public init(
        workMinutes: Int,
        meetingMinutes: Int,
        goalMinutes: Int,
        habitMinutes: Int,
        trackedMinutes: Int,
        workedDays: Int,
        entries: Int,
        firstDay: String? = nil,
        lastDay: String? = nil
    ) {
        self.workMinutes = workMinutes
        self.meetingMinutes = meetingMinutes
        self.goalMinutes = goalMinutes
        self.habitMinutes = habitMinutes
        self.trackedMinutes = trackedMinutes
        self.workedDays = workedDays
        self.entries = entries
        self.firstDay = firstDay
        self.lastDay = lastDay
    }

    enum CodingKeys: String, CodingKey {
        case workMinutes = "work_minutes"
        case meetingMinutes = "meeting_minutes"
        case goalMinutes = "goal_minutes"
        case habitMinutes = "habit_minutes"
        case trackedMinutes = "tracked_minutes"
        case workedDays = "worked_days"
        case entries
        case firstDay = "first_day"
        case lastDay = "last_day"
    }
}

public struct WrappedProject: Codable, Sendable, Hashable {
    public var projectID: String
    public var name: String
    public var color: String?
    public var minutes: Int
    public var meetingMinutes: Int
    /// Share of all project work, 0...1.
    public var share: Double

    public init(
        projectID: String,
        name: String,
        color: String? = nil,
        minutes: Int,
        meetingMinutes: Int,
        share: Double
    ) {
        self.projectID = projectID
        self.name = name
        self.color = color
        self.minutes = minutes
        self.meetingMinutes = meetingMinutes
        self.share = share
    }

    enum CodingKeys: String, CodingKey {
        case projectID = "project_id"
        case name
        case color
        case minutes
        case meetingMinutes = "meeting_minutes"
        case share
    }
}

public struct WrappedTopProjects: Codable, Sendable, Hashable {
    public var totalMinutes: Int
    public var projects: [WrappedProject]

    public init(totalMinutes: Int, projects: [WrappedProject]) {
        self.totalMinutes = totalMinutes
        self.projects = projects
    }

    enum CodingKeys: String, CodingKey {
        case totalMinutes = "total_minutes"
        case projects
    }
}

public struct WrappedPlanningAxis: Codable, Sendable, Hashable {
    /// 'P' or 'I'.
    public var letter: String
    public var placementShare: Double
    public var placementMinutes: Int
    public var manualMinutes: Int

    public init(
        letter: String,
        placementShare: Double,
        placementMinutes: Int,
        manualMinutes: Int
    ) {
        self.letter = letter
        self.placementShare = placementShare
        self.placementMinutes = placementMinutes
        self.manualMinutes = manualMinutes
    }

    enum CodingKeys: String, CodingKey {
        case letter
        case placementShare = "placement_share"
        case placementMinutes = "placement_minutes"
        case manualMinutes = "manual_minutes"
    }
}

public struct WrappedChronotypeAxis: Codable, Sendable, Hashable {
    /// 'L' or 'O'.
    public var letter: String
    public var medianStartHour: Double

    public init(letter: String, medianStartHour: Double) {
        self.letter = letter
        self.medianStartHour = medianStartHour
    }

    enum CodingKeys: String, CodingKey {
        case letter
        case medianStartHour = "median_start_hour"
    }
}

public struct WrappedEstimateAxis: Codable, Sendable, Hashable {
    /// 'D' or 'R'.
    public var letter: String
    public var ratio: Double
    public var tasks: Int
    public var estimatedMinutes: Int
    public var actualMinutes: Int

    public init(
        letter: String,
        ratio: Double,
        tasks: Int,
        estimatedMinutes: Int,
        actualMinutes: Int
    ) {
        self.letter = letter
        self.ratio = ratio
        self.tasks = tasks
        self.estimatedMinutes = estimatedMinutes
        self.actualMinutes = actualMinutes
    }

    enum CodingKeys: String, CodingKey {
        case letter
        case ratio
        case tasks
        case estimatedMinutes = "estimated_minutes"
        case actualMinutes = "actual_minutes"
    }
}

public struct WrappedFocusAxis: Codable, Sendable, Hashable {
    /// 'M' or 'J'.
    public var letter: String
    public var meanProjectsPerDay: Double
    public var workedDays: Int

    public init(letter: String, meanProjectsPerDay: Double, workedDays: Int) {
        self.letter = letter
        self.meanProjectsPerDay = meanProjectsPerDay
        self.workedDays = workedDays
    }

    enum CodingKeys: String, CodingKey {
        case letter
        case meanProjectsPerDay = "mean_projects_per_day"
        case workedDays = "worked_days"
    }
}

public struct WrappedArchetypeAxes: Codable, Sendable, Hashable {
    public var planning: WrappedPlanningAxis
    public var chronotype: WrappedChronotypeAxis
    public var estimate: WrappedEstimateAxis
    public var focus: WrappedFocusAxis

    public init(
        planning: WrappedPlanningAxis,
        chronotype: WrappedChronotypeAxis,
        estimate: WrappedEstimateAxis,
        focus: WrappedFocusAxis
    ) {
        self.planning = planning
        self.chronotype = chronotype
        self.estimate = estimate
        self.focus = focus
    }

    enum CodingKeys: String, CodingKey {
        case planning
        case chronotype
        case estimate
        case focus
    }
}

public struct WrappedArchetype: Codable, Sendable, Hashable {
    /// Four letters, axis order fixed: planning, chronotype, estimate, focus.
    public var letters: String
    public var axes: WrappedArchetypeAxes

    public init(letters: String, axes: WrappedArchetypeAxes) {
        self.letters = letters
        self.axes = axes
    }

    enum CodingKeys: String, CodingKey {
        case letters
        case axes
    }
}

public struct WrappedWeek: Codable, Sendable, Hashable {
    public var weekStart: String
    public var minutes: Int

    public init(weekStart: String, minutes: Int) {
        self.weekStart = weekStart
        self.minutes = minutes
    }

    enum CodingKeys: String, CodingKey {
        case weekStart = "week_start"
        case minutes
    }
}

public struct WrappedShape: Codable, Sendable, Hashable {
    public var weeks: [WrappedWeek]
    public var peak: WrappedWeek
    public var quietest: WrappedWeek?
    public var zeroWeeks: Int
    public var longestRunWeeks: Int

    public init(
        weeks: [WrappedWeek],
        peak: WrappedWeek,
        quietest: WrappedWeek? = nil,
        zeroWeeks: Int,
        longestRunWeeks: Int
    ) {
        self.weeks = weeks
        self.peak = peak
        self.quietest = quietest
        self.zeroWeeks = zeroWeeks
        self.longestRunWeeks = longestRunWeeks
    }

    enum CodingKeys: String, CodingKey {
        case weeks
        case peak
        case quietest
        case zeroWeeks = "zero_weeks"
        case longestRunWeeks = "longest_run_weeks"
    }
}

public struct WrappedDeepHour: Codable, Sendable, Hashable {
    /// 24 entries, minutes per local hour.
    public var byHour: [Int]
    public var peakHour: Int
    public var peakMinutes: Int
    public var peakShare: Double
    public var morningShare: Double

    public init(
        byHour: [Int],
        peakHour: Int,
        peakMinutes: Int,
        peakShare: Double,
        morningShare: Double
    ) {
        self.byHour = byHour
        self.peakHour = peakHour
        self.peakMinutes = peakMinutes
        self.peakShare = peakShare
        self.morningShare = morningShare
    }

    enum CodingKeys: String, CodingKey {
        case byHour = "by_hour"
        case peakHour = "peak_hour"
        case peakMinutes = "peak_minutes"
        case peakShare = "peak_share"
        case morningShare = "morning_share"
    }
}

public struct WrappedRunnerUp: Codable, Sendable, Hashable {
    public var title: String
    public var sessions: Int

    public init(title: String, sessions: Int) {
        self.title = title
        self.sessions = sessions
    }

    enum CodingKeys: String, CodingKey {
        case title
        case sessions
    }
}

public struct WrappedGotAway: Codable, Sendable, Hashable {
    public var taskID: Int
    public var title: String
    public var projectID: String
    public var sessions: Int
    public var minutes: Int
    public var estimateMinutes: Int
    public var ratio: Double
    public var firstSession: String
    public var lastSession: String
    public var spanDays: Int
    public var runnerUp: WrappedRunnerUp?

    public init(
        taskID: Int,
        title: String,
        projectID: String,
        sessions: Int,
        minutes: Int,
        estimateMinutes: Int,
        ratio: Double,
        firstSession: String,
        lastSession: String,
        spanDays: Int,
        runnerUp: WrappedRunnerUp? = nil
    ) {
        self.taskID = taskID
        self.title = title
        self.projectID = projectID
        self.sessions = sessions
        self.minutes = minutes
        self.estimateMinutes = estimateMinutes
        self.ratio = ratio
        self.firstSession = firstSession
        self.lastSession = lastSession
        self.spanDays = spanDays
        self.runnerUp = runnerUp
    }

    enum CodingKeys: String, CodingKey {
        case taskID = "task_id"
        case title
        case projectID = "project_id"
        case sessions
        case minutes
        case estimateMinutes = "estimate_minutes"
        case ratio
        case firstSession = "first_session"
        case lastSession = "last_session"
        case spanDays = "span_days"
        case runnerUp = "runner_up"
    }
}

public struct WrappedHabit: Codable, Sendable, Hashable, Identifiable {
    public var habitID: Int
    public var title: String
    public var projectID: String
    public var completed: Int
    public var skipped: Int
    public var longestStreakWeeks: Int
    public var currentStreakWeeks: Int
    public var metWeeks: Int
    public var countedWeeks: Int

    public init(
        habitID: Int,
        title: String,
        projectID: String,
        completed: Int,
        skipped: Int,
        longestStreakWeeks: Int,
        currentStreakWeeks: Int,
        metWeeks: Int,
        countedWeeks: Int
    ) {
        self.habitID = habitID
        self.title = title
        self.projectID = projectID
        self.completed = completed
        self.skipped = skipped
        self.longestStreakWeeks = longestStreakWeeks
        self.currentStreakWeeks = currentStreakWeeks
        self.metWeeks = metWeeks
        self.countedWeeks = countedWeeks
    }

    enum CodingKeys: String, CodingKey {
        case habitID = "habit_id"
        case title
        case projectID = "project_id"
        case completed
        case skipped
        case longestStreakWeeks = "longest_streak_weeks"
        case currentStreakWeeks = "current_streak_weeks"
        case metWeeks = "met_weeks"
        case countedWeeks = "counted_weeks"
    }

    public var id: Int { habitID }
}

public struct WrappedBestHabit: Codable, Sendable, Hashable {
    public var habitID: Int
    public var longestStreakWeeks: Int

    public init(habitID: Int, longestStreakWeeks: Int) {
        self.habitID = habitID
        self.longestStreakWeeks = longestStreakWeeks
    }

    enum CodingKeys: String, CodingKey {
        case habitID = "habit_id"
        case longestStreakWeeks = "longest_streak_weeks"
    }
}

public struct WrappedHabits: Codable, Sendable, Hashable {
    public var habits: [WrappedHabit]
    public var best: WrappedBestHabit
    public var totalCompleted: Int

    public init(habits: [WrappedHabit], best: WrappedBestHabit, totalCompleted: Int) {
        self.habits = habits
        self.best = best
        self.totalCompleted = totalCompleted
    }

    enum CodingKeys: String, CodingKey {
        case habits
        case best
        case totalCompleted = "total_completed"
    }
}

public struct WrappedGoal: Codable, Sendable, Hashable, Identifiable {
    public var goalID: Int
    public var title: String
    public var projectID: String
    public var flavor: GoalFlavor
    public var targetMinutes: Int
    public var confirmedMinutes: Int
    public var active: Bool

    public init(
        goalID: Int,
        title: String,
        projectID: String,
        flavor: GoalFlavor,
        targetMinutes: Int,
        confirmedMinutes: Int,
        active: Bool
    ) {
        self.goalID = goalID
        self.title = title
        self.projectID = projectID
        self.flavor = flavor
        self.targetMinutes = targetMinutes
        self.confirmedMinutes = confirmedMinutes
        self.active = active
    }

    enum CodingKeys: String, CodingKey {
        case goalID = "goal_id"
        case title
        case projectID = "project_id"
        case flavor
        case targetMinutes = "target_minutes"
        case confirmedMinutes = "confirmed_minutes"
        case active
    }

    public var id: Int { goalID }
}

public struct WrappedGoals: Codable, Sendable, Hashable {
    public var goals: [WrappedGoal]
    public var totalMinutes: Int

    public init(goals: [WrappedGoal], totalMinutes: Int) {
        self.goals = goals
        self.totalMinutes = totalMinutes
    }

    enum CodingKeys: String, CodingKey {
        case goals
        case totalMinutes = "total_minutes"
    }
}

public struct WrappedModeTally: Codable, Sendable, Hashable {
    public var total: Int
    public var kept: Int

    public init(total: Int, kept: Int) {
        self.total = total
        self.kept = kept
    }

    enum CodingKeys: String, CodingKey {
        case total
        case kept
    }
}

public struct WrappedWeeksKept: Codable, Sendable, Hashable {
    public var counted: Int
    public var kept: Int
    /// Keyed by the mode's raw value; see `tally(for:)`.
    public var byMode: [String: WrappedModeTally]
    public var longestRun: Int

    public init(
        counted: Int,
        kept: Int,
        byMode: [String: WrappedModeTally],
        longestRun: Int
    ) {
        self.counted = counted
        self.kept = kept
        self.byMode = byMode
        self.longestRun = longestRun
    }

    enum CodingKeys: String, CodingKey {
        case counted
        case kept
        case byMode = "by_mode"
        case longestRun = "longest_run"
    }
}

public struct WrappedAgents: Codable, Sendable, Hashable {
    public var runs: Int
    public var succeeded: Int
    public var failed: Int
    public var minutes: Int
    public var agents: Int
    public var topAgent: String?
    public var reviewOpen: Int

    public init(
        runs: Int,
        succeeded: Int,
        failed: Int,
        minutes: Int,
        agents: Int,
        topAgent: String? = nil,
        reviewOpen: Int
    ) {
        self.runs = runs
        self.succeeded = succeeded
        self.failed = failed
        self.minutes = minutes
        self.agents = agents
        self.topAgent = topAgent
        self.reviewOpen = reviewOpen
    }

    enum CodingKeys: String, CodingKey {
        case runs
        case succeeded
        case failed
        case minutes
        case agents
        case topAgent = "top_agent"
        case reviewOpen = "review_open"
    }
}

public struct WrappedRoast: Codable, Sendable, Hashable {
    public var kind: WrappedRoastKind
    public var title: String
    /// A count, or a ratio rounded to one decimal for `estimate_miss`.
    public var count: Double
    public var minutes: Int?
    public var projectID: String?

    public init(
        kind: WrappedRoastKind,
        title: String,
        count: Double,
        minutes: Int? = nil,
        projectID: String? = nil
    ) {
        self.kind = kind
        self.title = title
        self.count = count
        self.minutes = minutes
        self.projectID = projectID
    }

    enum CodingKeys: String, CodingKey {
        case kind
        case title
        case count
        case minutes
        case projectID = "project_id"
    }
}

/// GET /api/wrapped.
public struct WrappedPayload: Codable, Sendable, Hashable {
    public var year: Int
    public var generatedAt: String
    public var categoryID: String?
    /// Card ids present after skip rules, in deck order. Render exactly this.
    public var deck: [WrappedCardID]
    public var totals: WrappedTotals
    public var topProjects: WrappedTopProjects?
    public var archetype: WrappedArchetype?
    public var shape: WrappedShape?
    public var deepHour: WrappedDeepHour?
    public var gotAway: WrappedGotAway?
    public var habits: WrappedHabits?
    public var goals: WrappedGoals?
    public var weeksKept: WrappedWeeksKept?
    public var agents: WrappedAgents?
    public var roast: WrappedRoast?

    public init(
        year: Int,
        generatedAt: String,
        categoryID: String? = nil,
        deck: [WrappedCardID],
        totals: WrappedTotals,
        topProjects: WrappedTopProjects? = nil,
        archetype: WrappedArchetype? = nil,
        shape: WrappedShape? = nil,
        deepHour: WrappedDeepHour? = nil,
        gotAway: WrappedGotAway? = nil,
        habits: WrappedHabits? = nil,
        goals: WrappedGoals? = nil,
        weeksKept: WrappedWeeksKept? = nil,
        agents: WrappedAgents? = nil,
        roast: WrappedRoast? = nil
    ) {
        self.year = year
        self.generatedAt = generatedAt
        self.categoryID = categoryID
        self.deck = deck
        self.totals = totals
        self.topProjects = topProjects
        self.archetype = archetype
        self.shape = shape
        self.deepHour = deepHour
        self.gotAway = gotAway
        self.habits = habits
        self.goals = goals
        self.weeksKept = weeksKept
        self.agents = agents
        self.roast = roast
    }

    enum CodingKeys: String, CodingKey {
        case year
        case generatedAt = "generated_at"
        case categoryID = "category_id"
        case deck
        case totals
        case topProjects = "top_projects"
        case archetype
        case shape
        case deepHour = "deep_hour"
        case gotAway = "got_away"
        case habits
        case goals
        case weeksKept = "weeks_kept"
        case agents
        case roast
    }

    public var generatedAtDate: Date? { CanonicalUTC.date(from: generatedAt) }
}
