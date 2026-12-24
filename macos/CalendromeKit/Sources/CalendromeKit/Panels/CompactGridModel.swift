// Port of src/gui/app/components/CompactGrid.tsx and the parts of
// lib/weekdays.ts it reads (buildDays, the overdue cues, placementLabel,
// goalChip): seven columns of stacked lists. Read-only: no placement
// affordances.
//
// Bucketing is by the viewer's local calendar day, never the UTC date.

import Foundation

/// How a block's state stripe is drawn (`border-left-style` in styles.css).
public enum StripeStyle: String, Sendable, Hashable {
    case solid
    /// Meetings: a 4px double rule.
    case double
    /// Habits.
    case dotted
    /// Goal blocks and deadlines.
    case dashed
}

/// One cell of a compact day column.
public struct CompactBlock: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable, Hashable {
        case meeting, habit, placement, deadline, logged
    }

    /// "m-<id>", "h-<id>", "p-<entry>", "d-<task>", "l-<log>"
    public var id: String
    public var kind: Kind
    public var title: String
    /// The mono line under the title.
    public var meta: String
    /// The project dot; nil for a meeting with no project.
    public var dotColor: String?
    public var state: EnvState
    public var stripe: StripeStyle
    /// Started, still unconfirmed: the title takes a "! " prefix and an amber ring.
    public var needsReview: Bool
    /// A completed habit: dimmed.
    public var isComplete: Bool
    /// A goal block's bucket progress, "4.5/10h".
    public var goalChip: String?
}

public struct CompactDayModel: Sendable, Hashable, Identifiable {
    /// `YYYY-MM-DD`
    public var date: String
    /// "Mon Oct 12"
    public var name: String
    /// Human hours on the day: placements, habits, meetings. Never agent time.
    public var totalMinutes: Int
    public var hours: String
    public var isToday: Bool
    /// Meetings, habits, placements, deadlines, logs, in that order.
    public var blocks: [CompactBlock]
    /// "No items" when the day has nothing.
    public var emptyText: String?
    public var id: String { date }
}

public enum CompactGrid {
    /// `placementLabel`: task title, else goal title, else the entry's notes, else "(untitled)".
    public static func placementLabel(taskTitle: String?, goalTitle: String?, notes: String?) -> String {
        taskTitle ?? goalTitle ?? notes ?? Copy.Compact.untitled
    }

    /// `goalChip`: "4.5/10h". By-date goals show the whole bucket; refill
    /// goals this week's confirmed against the weekly ask.
    public static func goalChip(_ progress: GoalProgress) -> String {
        let (done, target) = progress.flavor == .byDate
            ? (progress.confirmedMinutes, progress.targetMinutes)
            : (progress.weekConfirmed, progress.weeklyAsk)
        func h(_ m: Int) -> String { JSNumber.trimmed(Double(m) / 60, 1) }
        return Copy.Compact.goalChip(h(done), h(target))
    }

    /// `localDay`: the viewer's calendar day of a timestamp.
    static func localDay(_ iso: String, timeZone: TimeZone) -> String? {
        PanelInstant.date(from: iso, timeZone: timeZone).map { PanelFormat.localISODate($0, timeZone: timeZone) }
    }

    /// `dueDay`: a plain date or a UTC-midnight stamp names a calendar day
    /// as written; a due with a real time is an instant and buckets like one.
    static func dueDay(_ due: String, timeZone: TimeZone) -> String? {
        let c = Array(due.utf8)
        func digits(_ range: Range<Int>) -> Bool { range.allSatisfy { $0 < c.count && c[$0] >= 48 && c[$0] <= 57 } }
        let isDay = c.count >= 10 && digits(0..<4) && c[4] == 45 && digits(5..<7) && c[7] == 45 && digits(8..<10)
        if isDay {
            let rest = String(due.dropFirst(10))
            if rest.isEmpty || rest == "T00:00Z" || rest == "T00:00:00Z" { return String(due.prefix(10)) }
            if rest.hasPrefix("T00:00:00."), rest.hasSuffix("Z"),
               rest.dropFirst(10).dropLast().allSatisfy(\.isNumber), rest.count > 11 {
                return String(due.prefix(10))
            }
        }
        return localDay(due, timeZone: timeZone)
    }

    static func isPast(_ iso: String, now: Date) -> Bool {
        PanelInstant.date(from: iso).map { $0 < now } ?? false
    }

    /// `isOverdueEvent` / `isOverduePlacement` / `isOverdueHabit`: started, still open.
    public static func needsReview(_ event: CalendarEvent, now: Date) -> Bool {
        event.status == .unconfirmed && isPast(event.start, now: now)
    }

    public static func needsReview(_ placement: Placement, now: Date) -> Bool {
        placement.status == .unconfirmed && isPast(placement.startAt, now: now)
    }

    public static func needsReview(_ habit: HabitInstance, now: Date) -> Bool {
        habit.status == .planned && isPast(habit.startAt, now: now)
    }

    /// `buildDays` + the CompactGrid render.
    /// - Parameters:
    ///   - data: the week payload already cut to the category view (`CategoryView.filter`).
    ///   - goals: the unfiltered payload's goals, for the progress chips.
    ///   - envelopes: the unfiltered payload's envelopes, for block state.
    public static func days(
        data: WeekPayload,
        weekStart: String,
        meta: ProjectMeta,
        goals: [Goal]? = nil,
        envelopes: [BudgetEnvelope]? = nil,
        now: Date = Date(),
        timeZone: TimeZone = .current
    ) -> [CompactDayModel] {
        let dates = (0..<7).map { PanelFormat.addDays(weekStart, $0) }
        let index = Dictionary(uniqueKeysWithValues: dates.enumerated().map { ($1, $0) })
        let states = EnvelopeStateLookup(envelopes ?? data.envelopes)
        var goalsByID: [Int: Goal] = [:]
        for g in goals ?? data.goals { goalsByID[g.id] = g }
        let today = PanelFormat.localISODate(now, timeZone: timeZone)

        var meetings = Array(repeating: [CompactBlock](), count: 7)
        var habits = meetings, placed = meetings, deadlines = meetings, logs = meetings
        var totals = Array(repeating: 0, count: 7)

        // Only placements that bucket into this week suppress a deadline
        // marker: the payload carries a day of slack either side.
        var placedTaskIDs = Set<Int>()
        for p in data.placements {
            guard let day = localDay(p.startAt, timeZone: timeZone).flatMap({ index[$0] }) else { continue }
            totals[day] += p.durationMinutes
            if let taskID = p.taskID { placedTaskIDs.insert(taskID) }
            let goal = p.goalID.flatMap { goalsByID[$0] }
            placed[day].append(CompactBlock(
                id: "p-\(p.timeEntryID)",
                kind: .placement,
                title: placementLabel(taskTitle: p.taskTitle, goalTitle: p.goalTitle, notes: p.notes),
                meta: Copy.Compact.placementMeta(
                    hours: PanelFormat.hours(p.durationMinutes),
                    priority: p.priority.flatMap { $0.rawValue.isEmpty ? nil : $0.rawValue },
                    projectID: p.projectID ?? ""
                ),
                dotColor: meta.color(of: p.projectID),
                state: states.blockState(.placement(projectID: p.projectID, goalID: p.goalID)),
                stripe: p.goalID != nil ? .dashed : .solid,
                needsReview: needsReview(p, now: now),
                isComplete: false,
                goalChip: goal.map { goalChip($0.progress) }
            ))
        }
        for t in data.tasks {
            guard let due = t.due, !due.isEmpty, t.status != .archived, !placedTaskIDs.contains(t.id),
                  let day = dueDay(due, timeZone: timeZone).flatMap({ index[$0] })
            else { continue }
            deadlines[day].append(CompactBlock(
                id: "d-\(t.id)",
                kind: .deadline,
                title: t.title,
                meta: Copy.Compact.deadlineMeta(projectID: t.projectID),
                dotColor: meta.color(of: t.projectID),
                state: states.state(.project, t.projectID),
                stripe: .dashed,
                needsReview: false,
                isComplete: false,
                goalChip: nil
            ))
        }
        for hi in data.habitInstances {
            // SKIPPED stays in the payload for the weekly meter but never renders.
            // `start_at` is display truth, so a moved instance lands on its new day.
            guard hi.status != .skipped, let day = localDay(hi.startAt, timeZone: timeZone).flatMap({ index[$0] }) else { continue }
            totals[day] += hi.habitDuration
            let complete = hi.status == .complete
            habits[day].append(CompactBlock(
                id: "h-\(hi.id)",
                kind: .habit,
                title: (complete ? Copy.Compact.habitCompletePrefix : "") + hi.habitTitle,
                meta: Copy.Compact.habitMeta(PanelFormat.hours(hi.habitDuration)),
                dotColor: meta.color(of: hi.projectID),
                state: states.blockState(.habit(habitID: hi.habitID, complete: complete)),
                stripe: .dotted,
                needsReview: false,
                isComplete: complete,
                goalChip: nil
            ))
        }
        for tl in data.timeLogs {
            guard tl.durationMinutes != 0, let day = localDay(tl.startedAt, timeZone: timeZone).flatMap({ index[$0] }) else { continue }
            logs[day].append(CompactBlock(
                id: "l-\(tl.id)",
                kind: .logged,
                title: placementLabel(taskTitle: tl.taskTitle, goalTitle: tl.goalTitle, notes: tl.notes),
                meta: Copy.Compact.loggedMeta(hours: PanelFormat.hours(tl.durationMinutes), time: PanelFormat.time(tl.startedAt, timeZone: timeZone)),
                dotColor: meta.color(of: tl.projectID),
                state: .done,
                stripe: .solid,
                needsReview: false,
                isComplete: false,
                goalChip: nil
            ))
        }
        for ce in data.calendarEvents {
            guard let day = localDay(ce.start, timeZone: timeZone).flatMap({ index[$0] }) else { continue }
            totals[day] += ce.durationMinutes
            let hasProject = !(ce.projectID ?? "").isEmpty
            meetings[day].append(CompactBlock(
                id: "m-\(ce.id)",
                kind: .meeting,
                title: ce.summary,
                meta: Copy.Compact.timeRange(PanelFormat.time(ce.start, timeZone: timeZone), PanelFormat.time(ce.end, timeZone: timeZone)),
                dotColor: hasProject ? meta.color(of: ce.projectID) : nil,
                state: .neutral,
                stripe: .double,
                needsReview: needsReview(ce, now: now),
                isComplete: false,
                goalChip: nil
            ))
        }

        return dates.enumerated().map { i, date in
            let blocks = meetings[i] + habits[i] + placed[i] + deadlines[i] + logs[i]
            return CompactDayModel(
                date: date,
                name: "\(PanelFormat.days[i]) \(PanelFormat.date(date))",
                totalMinutes: totals[i],
                hours: PanelFormat.hours(totals[i]),
                isToday: date == today,
                blocks: blocks,
                emptyText: blocks.isEmpty ? Copy.Compact.empty : nil
            )
        }
    }
}
