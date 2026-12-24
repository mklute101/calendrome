// Mirrors src/gui/app/types.ts (Task, Project) and the server rows behind them
// (src/tasks.ts, src/projects.ts, src/categories.ts, src/agent-tasks.ts).
// Optionals decode from a null or an absent key alike; fields the SPA types
// do not name ("server extra") are optional so an older server still decodes.

import Foundation

public enum TaskStatus: OpenEnum {
    case new
    case scheduled
    case inProgress
    case complete
    case archived
    case unknown(String)

    public static let allKnown: [TaskStatus] = [.new, .scheduled, .inProgress, .complete, .archived]

    public var rawValue: String {
        switch self {
        case .new: "NEW"
        case .scheduled: "SCHEDULED"
        case .inProgress: "IN_PROGRESS"
        case .complete: "COMPLETE"
        case .archived: "ARCHIVED"
        case .unknown(let raw): raw
        }
    }
}

public enum Priority: OpenEnum {
    case critical
    case high
    case medium
    case low
    case unknown(String)

    public static let allKnown: [Priority] = [.critical, .high, .medium, .low]

    public var rawValue: String {
        switch self {
        case .critical: "CRITICAL"
        case .high: "HIGH"
        case .medium: "MEDIUM"
        case .low: "LOW"
        case .unknown(let raw): raw
        }
    }
}

/// Who executes a task (#36): the human (default) or an agent.
public enum TaskActor: OpenEnum {
    case human
    case agent
    case unknown(String)

    public static let allKnown: [TaskActor] = [.human, .agent]

    public var rawValue: String {
        switch self {
        case .human: "human"
        case .agent: "agent"
        case .unknown(let raw): raw
        }
    }
}

/// A ceiling nags down, a floor nags up (docs/unified-envelope.md).
public enum TargetDirection: OpenEnum {
    case ceiling
    case floor
    case unknown(String)

    public static let allKnown: [TargetDirection] = [.ceiling, .floor]

    public var rawValue: String {
        switch self {
        case .ceiling: "ceiling"
        case .floor: "floor"
        case .unknown(let raw): raw
        }
    }
}

/// TS `Task`. Renamed: `Task` would shadow Swift concurrency's `Task`.
public struct TaskItem: Codable, Sendable, Hashable, Identifiable {
    public var id: Int
    public var projectID: String
    public var title: String
    public var notes: String?
    public var priority: Priority
    public var status: TaskStatus
    public var durationMinutes: Int
    /// A pure deadline (date or timestamp string); never positions a block (#79).
    public var due: String?
    public var snoozeUntil: String?
    /// Server extra.
    public var dependsOn: Int?
    /// Server extra; absent on a pre-#36 server, where every task is the human's.
    public var actor: TaskActor?
    /// Server extra.
    public var createdAt: String?
    /// Server extra.
    public var updatedAt: String?

    public init(
        id: Int,
        projectID: String,
        title: String,
        notes: String? = nil,
        priority: Priority,
        status: TaskStatus,
        durationMinutes: Int,
        due: String? = nil,
        snoozeUntil: String? = nil,
        dependsOn: Int? = nil,
        actor: TaskActor? = nil,
        createdAt: String? = nil,
        updatedAt: String? = nil
    ) {
        self.id = id
        self.projectID = projectID
        self.title = title
        self.notes = notes
        self.priority = priority
        self.status = status
        self.durationMinutes = durationMinutes
        self.due = due
        self.snoozeUntil = snoozeUntil
        self.dependsOn = dependsOn
        self.actor = actor
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id
        case projectID = "project_id"
        case title
        case notes
        case priority
        case status
        case durationMinutes = "duration_minutes"
        case due
        case snoozeUntil = "snooze_until"
        case dependsOn = "depends_on"
        case actor
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    public var createdAtDate: Date? { CanonicalUTC.date(from: createdAt) }
    public var updatedAtDate: Date? { CanonicalUTC.date(from: updatedAt) }
}

/// GET /api/tasks.
public struct TasksPayload: Codable, Sendable, Hashable {
    public var tasks: [TaskItem]

    public init(tasks: [TaskItem]) {
        self.tasks = tasks
    }

    enum CodingKeys: String, CodingKey {
        case tasks
    }
}

/// A due agent task: the task plus the placement that makes it due (src/agent-tasks.ts).
/// One row per placement, so a task placed twice appears twice with the same
/// `id`. Not `Identifiable` for that reason: key lists on `timeEntryID`.
public struct DueAgentTask: Codable, Sendable, Hashable {
    /// The task's id. Not unique within the payload.
    public var id: Int
    public var projectID: String
    public var title: String
    public var notes: String?
    public var priority: Priority
    public var status: TaskStatus
    public var durationMinutes: Int
    /// A pure deadline (date or timestamp string); never positions a block (#79).
    public var due: String?
    public var snoozeUntil: String?
    /// Server extra.
    public var dependsOn: Int?
    /// Server extra; absent on a pre-#36 server, where every task is the human's.
    public var actor: TaskActor?
    /// Server extra.
    public var createdAt: String?
    /// Server extra.
    public var updatedAt: String?
    public var timeEntryID: Int
    public var startAt: String
    public var endAt: String

    public init(
        id: Int,
        projectID: String,
        title: String,
        notes: String? = nil,
        priority: Priority,
        status: TaskStatus,
        durationMinutes: Int,
        due: String? = nil,
        snoozeUntil: String? = nil,
        dependsOn: Int? = nil,
        actor: TaskActor? = nil,
        createdAt: String? = nil,
        updatedAt: String? = nil,
        timeEntryID: Int,
        startAt: String,
        endAt: String
    ) {
        self.id = id
        self.projectID = projectID
        self.title = title
        self.notes = notes
        self.priority = priority
        self.status = status
        self.durationMinutes = durationMinutes
        self.due = due
        self.snoozeUntil = snoozeUntil
        self.dependsOn = dependsOn
        self.actor = actor
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.timeEntryID = timeEntryID
        self.startAt = startAt
        self.endAt = endAt
    }

    enum CodingKeys: String, CodingKey {
        case id
        case projectID = "project_id"
        case title
        case notes
        case priority
        case status
        case durationMinutes = "duration_minutes"
        case due
        case snoozeUntil = "snooze_until"
        case dependsOn = "depends_on"
        case actor
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case timeEntryID = "time_entry_id"
        case startAt = "start_at"
        case endAt = "end_at"
    }

    public var createdAtDate: Date? { CanonicalUTC.date(from: createdAt) }
    public var updatedAtDate: Date? { CanonicalUTC.date(from: updatedAt) }
    public var startAtDate: Date? { CanonicalUTC.date(from: startAt) }
    public var endAtDate: Date? { CanonicalUTC.date(from: endAt) }
}

/// GET /api/agent-tasks.
public struct AgentTasksPayload: Codable, Sendable, Hashable {
    public var tasks: [DueAgentTask]

    public init(tasks: [DueAgentTask]) {
        self.tasks = tasks
    }

    enum CodingKeys: String, CodingKey {
        case tasks
    }
}

/// One row of GET /api/projects (active projects only).
public struct Project: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var prefix: String
    public var color: String?
    public var categoryID: String?
    public var calendarID: String?
    /// Server extra: the standing weekly cap; nil = uncapped (#173).
    public var weeklyBudgetMinutes: Int?
    /// Server extra.
    public var harvestProjectID: Int?
    /// Server extra.
    public var harvestTaskID: Int?
    /// Server extra: SQLite 0/1.
    public var active: Int?
    /// Server extra.
    public var targetDirection: TargetDirection?
    /// Server extra: SQLite 0/1 (the envelope rows carry it as a Bool).
    public var billable: Int?
    /// Server extra.
    public var createdAt: String?
    /// Server extra.
    public var updatedAt: String?

    public init(
        id: String,
        name: String,
        prefix: String,
        color: String? = nil,
        categoryID: String? = nil,
        calendarID: String? = nil,
        weeklyBudgetMinutes: Int? = nil,
        harvestProjectID: Int? = nil,
        harvestTaskID: Int? = nil,
        active: Int? = nil,
        targetDirection: TargetDirection? = nil,
        billable: Int? = nil,
        createdAt: String? = nil,
        updatedAt: String? = nil
    ) {
        self.id = id
        self.name = name
        self.prefix = prefix
        self.color = color
        self.categoryID = categoryID
        self.calendarID = calendarID
        self.weeklyBudgetMinutes = weeklyBudgetMinutes
        self.harvestProjectID = harvestProjectID
        self.harvestTaskID = harvestTaskID
        self.active = active
        self.targetDirection = targetDirection
        self.billable = billable
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case prefix
        case color
        case categoryID = "category_id"
        case calendarID = "calendar_id"
        case weeklyBudgetMinutes = "weekly_budget_minutes"
        case harvestProjectID = "harvest_project_id"
        case harvestTaskID = "harvest_task_id"
        case active
        case targetDirection = "target_direction"
        case billable
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    public var createdAtDate: Date? { CanonicalUTC.date(from: createdAt) }
    public var updatedAtDate: Date? { CanonicalUTC.date(from: updatedAt) }
}

/// A category's default scheduling window. `days` is 0=Sun..6=Sat, times are 'HH:MM' local.
public struct CategoryWindow: Codable, Sendable, Hashable {
    public var days: [Int]
    public var start: String
    public var end: String

    public init(days: [Int], start: String, end: String) {
        self.days = days
        self.start = start
        self.end = end
    }

    enum CodingKeys: String, CodingKey {
        case days
        case start
        case end
    }
}

/// One row of GET /api/categories (src/categories.ts).
public struct ProjectCategory: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var displayOrder: Int
    public var defaultWindow: CategoryWindow?
    /// IANA zone; week math for the category happens server-side in this zone.
    public var timezone: String
    public var createdAt: String

    public init(
        id: String,
        name: String,
        displayOrder: Int,
        defaultWindow: CategoryWindow? = nil,
        timezone: String,
        createdAt: String
    ) {
        self.id = id
        self.name = name
        self.displayOrder = displayOrder
        self.defaultWindow = defaultWindow
        self.timezone = timezone
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case displayOrder = "display_order"
        case defaultWindow = "default_window"
        case timezone
        case createdAt = "created_at"
    }

    public var createdAtDate: Date? { CanonicalUTC.date(from: createdAt) }
}
