// Raw table rows the write routes return: src/time-entry.ts (TimeEntryRow),
// src/habits.ts (HabitInstance row). Distinct from the joined week-payload shapes.

import Foundation

public enum TimeEntrySource: OpenEnum {
    case placement
    case agentPlacement
    case gcalSync
    case habit
    case manual
    case unknown(String)

    public static let allKnown: [TimeEntrySource] = [.placement, .agentPlacement, .gcalSync, .habit, .manual]

    public var rawValue: String {
        switch self {
        case .placement: "placement"
        case .agentPlacement: "agent_placement"
        case .gcalSync: "gcal-sync"
        case .habit: "habit"
        case .manual: "manual"
        case .unknown(let raw): raw
        }
    }
}

/// A raw `time_entry` row. `id` here is the week payload's `time_entry_id`.
public struct TimeEntryRow: Codable, Sendable, Hashable, Identifiable {
    public var id: Int
    public var taskID: Int?
    public var projectID: String?
    public var goalID: Int?
    public var startAt: String
    public var endAt: String
    public var actualMinutes: Int?
    public var status: EntryStatus
    public var confirmedAt: String?
    public var source: TimeEntrySource
    public var externalID: String?
    /// SQLite 0/1.
    public var isMeeting: Int
    public var syncedAt: String?
    public var harvestEntryID: Int?
    public var notes: String?
    public var feedsTimeEntryID: Int?
    public var createdAt: String
    public var updatedAt: String

    public init(
        id: Int,
        taskID: Int? = nil,
        projectID: String? = nil,
        goalID: Int? = nil,
        startAt: String,
        endAt: String,
        actualMinutes: Int? = nil,
        status: EntryStatus,
        confirmedAt: String? = nil,
        source: TimeEntrySource,
        externalID: String? = nil,
        isMeeting: Int,
        syncedAt: String? = nil,
        harvestEntryID: Int? = nil,
        notes: String? = nil,
        feedsTimeEntryID: Int? = nil,
        createdAt: String,
        updatedAt: String
    ) {
        self.id = id
        self.taskID = taskID
        self.projectID = projectID
        self.goalID = goalID
        self.startAt = startAt
        self.endAt = endAt
        self.actualMinutes = actualMinutes
        self.status = status
        self.confirmedAt = confirmedAt
        self.source = source
        self.externalID = externalID
        self.isMeeting = isMeeting
        self.syncedAt = syncedAt
        self.harvestEntryID = harvestEntryID
        self.notes = notes
        self.feedsTimeEntryID = feedsTimeEntryID
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id
        case taskID = "task_id"
        case projectID = "project_id"
        case goalID = "goal_id"
        case startAt = "start_at"
        case endAt = "end_at"
        case actualMinutes = "actual_minutes"
        case status
        case confirmedAt = "confirmed_at"
        case source
        case externalID = "external_id"
        case isMeeting = "is_meeting"
        case syncedAt = "synced_at"
        case harvestEntryID = "harvest_entry_id"
        case notes
        case feedsTimeEntryID = "feeds_time_entry_id"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    public var startAtDate: Date? { CanonicalUTC.date(from: startAt) }
    public var endAtDate: Date? { CanonicalUTC.date(from: endAt) }
    public var confirmedAtDate: Date? { CanonicalUTC.date(from: confirmedAt) }
    public var syncedAtDate: Date? { CanonicalUTC.date(from: syncedAt) }
    public var createdAtDate: Date? { CanonicalUTC.date(from: createdAt) }
    public var updatedAtDate: Date? { CanonicalUTC.date(from: updatedAt) }
}

/// A raw `habit_instances` row: no display span, no habit title. The week payload's `HabitInstance` is the joined shape.
public struct HabitInstanceRow: Codable, Sendable, Hashable, Identifiable {
    public var id: Int
    public var habitID: Int
    public var scheduledStart: String
    public var scheduledEnd: String
    public var status: HabitInstanceStatus
    public var calendarEventID: String?
    public var completedAt: String?
    public var timeEntryID: Int?
    public var origin: HabitInstanceOrigin

    public init(
        id: Int,
        habitID: Int,
        scheduledStart: String,
        scheduledEnd: String,
        status: HabitInstanceStatus,
        calendarEventID: String? = nil,
        completedAt: String? = nil,
        timeEntryID: Int? = nil,
        origin: HabitInstanceOrigin
    ) {
        self.id = id
        self.habitID = habitID
        self.scheduledStart = scheduledStart
        self.scheduledEnd = scheduledEnd
        self.status = status
        self.calendarEventID = calendarEventID
        self.completedAt = completedAt
        self.timeEntryID = timeEntryID
        self.origin = origin
    }

    enum CodingKeys: String, CodingKey {
        case id
        case habitID = "habit_id"
        case scheduledStart = "scheduled_start"
        case scheduledEnd = "scheduled_end"
        case status
        case calendarEventID = "calendar_event_id"
        case completedAt = "completed_at"
        case timeEntryID = "time_entry_id"
        case origin
    }

    public var scheduledStartDate: Date? { CanonicalUTC.date(from: scheduledStart) }
    public var scheduledEndDate: Date? { CanonicalUTC.date(from: scheduledEnd) }
    public var completedAtDate: Date? { CanonicalUTC.date(from: completedAt) }
}
