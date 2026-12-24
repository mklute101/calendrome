// Mirrors src/agent-runs.ts (AgentRun, AgentRunListRow, buildAgentRunsPayload).
// The SPA has no types for these routes yet; the server shape is the contract.

import Foundation

public enum AgentRunStatus: OpenEnum {
    case running
    case succeeded
    case failed
    case cancelled
    case unknown(String)

    public static let allKnown: [AgentRunStatus] = [.running, .succeeded, .failed, .cancelled]

    public var rawValue: String {
        switch self {
        case .running: "running"
        case .succeeded: "succeeded"
        case .failed: "failed"
        case .cancelled: "cancelled"
        case .unknown(let raw): raw
        }
    }
}

/// A reference to something a run produced: a branch, a file, a URL, a PR.
public struct AgentRunOutput: Codable, Sendable, Hashable {
    public var kind: String
    public var ref: String
    /// The key is absent when the run gave no label.
    public var label: String?

    public init(kind: String, ref: String, label: String? = nil) {
        self.kind = kind
        self.ref = ref
        self.label = label
    }

    enum CodingKeys: String, CodingKey {
        case kind
        case ref
        case label
    }
}

/// One row of GET /api/agent-runs: the run plus its task, review and fed-block state.
public struct AgentRun: Codable, Sendable, Hashable, Identifiable {
    public var id: Int
    public var taskID: Int
    public var agent: String?
    public var status: AgentRunStatus
    public var startedAt: String
    public var finishedAt: String?
    public var timeEntryID: Int?
    public var summary: String?
    public var outputs: [AgentRunOutput]
    public var notes: String?
    public var reviewNeeded: Bool
    public var reviewTaskID: Int?
    public var feedsTimeEntryID: Int?
    public var handedBackAt: String?
    public var createdAt: String
    public var updatedAt: String
    public var taskTitle: String
    public var projectID: String
    public var taskStatus: TaskStatus
    public var reviewTaskTitle: String?
    public var reviewTaskStatus: TaskStatus?
    public var reviewStartAt: String?
    public var reviewEndAt: String?
    public var placementStartAt: String?
    public var placementEndAt: String?
    public var feedsStartAt: String?
    public var feedsEndAt: String?
    public var feedsStatus: EntryStatus?
    public var feedsTitle: String?
    /// Derived: the human still has to look at this.
    public var reviewOpen: Bool

    public init(
        id: Int,
        taskID: Int,
        agent: String? = nil,
        status: AgentRunStatus,
        startedAt: String,
        finishedAt: String? = nil,
        timeEntryID: Int? = nil,
        summary: String? = nil,
        outputs: [AgentRunOutput],
        notes: String? = nil,
        reviewNeeded: Bool,
        reviewTaskID: Int? = nil,
        feedsTimeEntryID: Int? = nil,
        handedBackAt: String? = nil,
        createdAt: String,
        updatedAt: String,
        taskTitle: String,
        projectID: String,
        taskStatus: TaskStatus,
        reviewTaskTitle: String? = nil,
        reviewTaskStatus: TaskStatus? = nil,
        reviewStartAt: String? = nil,
        reviewEndAt: String? = nil,
        placementStartAt: String? = nil,
        placementEndAt: String? = nil,
        feedsStartAt: String? = nil,
        feedsEndAt: String? = nil,
        feedsStatus: EntryStatus? = nil,
        feedsTitle: String? = nil,
        reviewOpen: Bool
    ) {
        self.id = id
        self.taskID = taskID
        self.agent = agent
        self.status = status
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.timeEntryID = timeEntryID
        self.summary = summary
        self.outputs = outputs
        self.notes = notes
        self.reviewNeeded = reviewNeeded
        self.reviewTaskID = reviewTaskID
        self.feedsTimeEntryID = feedsTimeEntryID
        self.handedBackAt = handedBackAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.taskTitle = taskTitle
        self.projectID = projectID
        self.taskStatus = taskStatus
        self.reviewTaskTitle = reviewTaskTitle
        self.reviewTaskStatus = reviewTaskStatus
        self.reviewStartAt = reviewStartAt
        self.reviewEndAt = reviewEndAt
        self.placementStartAt = placementStartAt
        self.placementEndAt = placementEndAt
        self.feedsStartAt = feedsStartAt
        self.feedsEndAt = feedsEndAt
        self.feedsStatus = feedsStatus
        self.feedsTitle = feedsTitle
        self.reviewOpen = reviewOpen
    }

    enum CodingKeys: String, CodingKey {
        case id
        case taskID = "task_id"
        case agent
        case status
        case startedAt = "started_at"
        case finishedAt = "finished_at"
        case timeEntryID = "time_entry_id"
        case summary
        case outputs
        case notes
        case reviewNeeded = "review_needed"
        case reviewTaskID = "review_task_id"
        case feedsTimeEntryID = "feeds_time_entry_id"
        case handedBackAt = "handed_back_at"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case taskTitle = "task_title"
        case projectID = "project_id"
        case taskStatus = "task_status"
        case reviewTaskTitle = "review_task_title"
        case reviewTaskStatus = "review_task_status"
        case reviewStartAt = "review_start_at"
        case reviewEndAt = "review_end_at"
        case placementStartAt = "placement_start_at"
        case placementEndAt = "placement_end_at"
        case feedsStartAt = "feeds_start_at"
        case feedsEndAt = "feeds_end_at"
        case feedsStatus = "feeds_status"
        case feedsTitle = "feeds_title"
        case reviewOpen = "review_open"
    }

    public var startedAtDate: Date? { CanonicalUTC.date(from: startedAt) }
    public var finishedAtDate: Date? { CanonicalUTC.date(from: finishedAt) }
    public var handedBackAtDate: Date? { CanonicalUTC.date(from: handedBackAt) }
    public var createdAtDate: Date? { CanonicalUTC.date(from: createdAt) }
    public var updatedAtDate: Date? { CanonicalUTC.date(from: updatedAt) }
    public var reviewStartAtDate: Date? { CanonicalUTC.date(from: reviewStartAt) }
    public var reviewEndAtDate: Date? { CanonicalUTC.date(from: reviewEndAt) }
    public var placementStartAtDate: Date? { CanonicalUTC.date(from: placementStartAt) }
    public var placementEndAtDate: Date? { CanonicalUTC.date(from: placementEndAt) }
    public var feedsStartAtDate: Date? { CanonicalUTC.date(from: feedsStartAt) }
    public var feedsEndAtDate: Date? { CanonicalUTC.date(from: feedsEndAt) }
}

public struct AgentRunCounts: Codable, Sendable, Hashable {
    public var running: Int
    public var reviewOpen: Int

    public init(running: Int, reviewOpen: Int) {
        self.running = running
        self.reviewOpen = reviewOpen
    }

    enum CodingKeys: String, CodingKey {
        case running
        case reviewOpen = "review_open"
    }
}

/// GET /api/agent-runs.
public struct AgentRunsPayload: Codable, Sendable, Hashable {
    public var runs: [AgentRun]
    public var counts: AgentRunCounts

    public init(runs: [AgentRun], counts: AgentRunCounts) {
        self.runs = runs
        self.counts = counts
    }

    enum CodingKeys: String, CodingKey {
        case runs
        case counts
    }
}
