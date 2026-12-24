// Port of src/gui/app/lib/weekdays.ts: week payload -> per-day buckets
// (buildDays), the "needs review" cues, block labels, the goal chip and
// the warn-don't-block overlap check. `filterWeekData` is
// `CategoryView.filter` (CategoryView.swift). Shared by the timeline and
// the compact grid.

import Foundation

/// One rendered day of the week.
public struct DayBucket: Sendable, Hashable {
    public var date: String
    public var placed: [Placement] = []
    public var deadlines: [TaskItem] = []
    public var habits: [HabitInstance] = []
    public var logs: [TimeLog] = []
    public var meetings: [CalendarEvent] = []
    /// Human hours: placements, habits, meetings. Never agent time (D1).
    public var totalMin = 0
    /// Agent placements and runs for the agent lane.
    public var agent: [AgentLaneItem] = []
    /// Agent wall-clock, shown beside (never added to) the human total.
    public var agentMin = 0

    public init(date: String) {
        self.date = date
    }
}

public enum WeekDays {
    /// A due that is a date, not an instant: a plain date or a UTC-midnight stamp.
    private static var dateOnlyDue: Regex<(Substring, Substring?, Substring?, Substring?)> {
        /^\d{4}-\d{2}-\d{2}(T00:00(:00(\.\d+)?)?Z)?$/
    }

    /// weekdays.ts `dueDay`: the calendar day a `task.due` names. A due
    /// with a real time is an instant and buckets like one.
    public static func dueDay(_ due: String, zone: ViewerZone) -> String? {
        (try? dateOnlyDue.wholeMatch(in: due)) != nil ? String(due.prefix(10)) : zone.localDay(due)
    }

    /// weekdays.ts `buildDays`. Entries bucket by the viewer's LOCAL day
    /// (#82), never the raw UTC date. `task.due` never positions a block
    /// (#79): an unplaced task due in the week is a deadline marker only.
    public static func buildDays(_ data: WeekPayload, weekStart: String, zone: ViewerZone) -> [DayBucket] {
        var days = (0..<7).map { DayBucket(date: ViewerZone.addDays(weekStart, $0)) }
        func index(_ day: String?) -> Int? {
            guard let day else { return nil }
            return days.firstIndex { $0.date == day }
        }
        // Only placements that bucket into THIS week suppress a deadline
        // marker: the payload carries a day of slack either side (#133).
        var placedTaskIDs = Set<Int>()
        for p in data.placements {
            guard let i = index(zone.localDay(p.startAt)) else { continue }
            days[i].placed.append(p)
            days[i].totalMin += p.durationMinutes
            if let id = p.taskID { placedTaskIDs.insert(id) }
        }
        for t in data.tasks {
            guard let due = t.due, !due.isEmpty, t.status != .archived, !placedTaskIDs.contains(t.id) else { continue }
            if let i = index(dueDay(due, zone: zone)) { days[i].deadlines.append(t) }
        }
        for hi in data.habitInstances {
            // SKIPPED stays in the payload for the weekly meter but never
            // renders (#118). Bucketing uses `start_at`, the linked entry's span.
            if hi.status == .skipped { continue }
            guard let i = index(zone.localDay(hi.startAt)) else { continue }
            days[i].habits.append(hi)
            days[i].totalMin += hi.habitDuration
        }
        for tl in data.timeLogs {
            guard let i = index(zone.localDay(tl.startedAt)), tl.durationMinutes != 0 else { continue }
            days[i].logs.append(tl)
        }
        for ce in data.calendarEvents {
            guard let i = index(zone.localDay(ce.start)) else { continue }
            days[i].meetings.append(ce)
            days[i].totalMin += ce.durationMinutes
        }
        for it in data.agentLaneItems {
            guard let i = index(zone.localDay(it.startAt)) else { continue }
            days[i].agent.append(it)
            days[i].agentMin += it.minutes
        }
        return days
    }

    // MARK: "Needs review" cues

    /// A gcal-sync event whose start has passed while still UNCONFIRMED.
    public static func isOverdue(_ ce: CalendarEvent, now: Date, zone: ViewerZone) -> Bool {
        ce.status == .unconfirmed && started(ce.start, now: now, zone: zone)
    }

    public static func isOverdue(_ p: Placement, now: Date, zone: ViewerZone) -> Bool {
        p.status == .unconfirmed && started(p.startAt, now: now, zone: zone)
    }

    /// Same cue for habit instances (#118): started but neither done nor skipped.
    public static func isOverdue(_ hi: HabitInstance, now: Date, zone: ViewerZone) -> Bool {
        hi.status == .planned && started(hi.startAt, now: now, zone: zone)
    }

    private static func started(_ iso: String, now: Date, zone: ViewerZone) -> Bool {
        guard let start = zone.date(iso) else { return false }
        return start < now
    }

    // MARK: Labels

    /// weekdays.ts `placementLabel`: task title, else goal title, else the
    /// notes of a task-less project block, else untitled. Shared by the
    /// timeline, toasts and the drag ghost so a block never changes name
    /// mid-gesture.
    public static func placementLabel(taskTitle: String?, goalTitle: String?, notes: String?) -> String {
        taskTitle ?? goalTitle ?? notes ?? Copy.Compact.untitled
    }

    public static func label(_ p: Placement) -> String {
        placementLabel(taskTitle: p.taskTitle, goalTitle: p.goalTitle, notes: p.notes)
    }

    public static func label(_ log: TimeLog) -> String {
        placementLabel(taskTitle: log.taskTitle, goalTitle: log.goalTitle, notes: log.notes)
    }

    /// weekdays.ts `goalChip`: `4.5/10h`. By-date goals show the whole
    /// bucket; refill goals show this week's confirmed / weekly ask.
    public static func goalChip(_ progress: GoalProgress) -> String {
        let (done, target) = progress.flavor == .byDate
            ? (progress.confirmedMinutes, progress.targetMinutes)
            : (progress.weekConfirmed, progress.weeklyAsk)
        func h(_ m: Int) -> String { JSNumber.trimmed(Double(m) / 60, 1) }
        return Copy.Compact.goalChip(h(done), h(target))
    }

    // MARK: Overlap

    /// weekdays.ts `findOverlap`: the first block in `day` overlapping
    /// [startMin, endMin). The drop always completes (#24); the UI only
    /// mentions what it collides with. A moving block excludes itself by
    /// its time_entry id.
    public static func findOverlap(
        in day: DayBucket,
        startMin: Int,
        endMin: Int,
        excludeEntryID: Int? = nil,
        zone: ViewerZone
    ) -> String? {
        var spans: [(start: Int, end: Int, label: String)] = []
        for p in day.placed {
            if p.timeEntryID == excludeEntryID { continue }
            guard let s = zone.minutesOfDay(p.startAt) else { continue }
            spans.append((s, s + p.durationMinutes, p.taskTitle ?? "placement"))
        }
        for m in day.meetings {
            guard let s = zone.minutesOfDay(m.start) else { continue }
            spans.append((s, s + m.durationMinutes, m.summary))
        }
        for h in day.habits {
            if let id = h.timeEntryID, id == excludeEntryID { continue }
            guard let s = zone.minutesOfDay(h.startAt) else { continue }
            spans.append((s, s + (h.habitDuration != 0 ? h.habitDuration : 30), h.habitTitle))
        }
        for l in day.logs {
            guard let s = zone.minutesOfDay(l.startedAt) else { continue }
            spans.append((s, s + l.durationMinutes, l.taskTitle ?? "logged time"))
        }
        for span in spans where startMin < span.end && endMin > span.start {
            return span.label
        }
        return nil
    }
}
