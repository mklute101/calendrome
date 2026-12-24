// Port of src/gui/app/components/CompactGrid.tsx over the day buckets of
// lib/weekdays.ts (WeekDays.swift): seven columns of stacked lists.
// Read-only: no placement affordances.

import Foundation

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
    /// `buildDays` (WeekDays.swift) + the CompactGrid render.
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
        zone: ViewerZone = .current
    ) -> [CompactDayModel] {
        let states = EnvelopeStateLookup(envelopes ?? data.envelopes)
        var goalsByID: [Int: Goal] = [:]
        for g in goals ?? data.goals { goalsByID[g.id] = g }
        let today = zone.localISODate(now)

        return WeekDays.buildDays(data, weekStart: weekStart, zone: zone).enumerated().map { i, day in
            let meetings = day.meetings.map { ce in
                CompactBlock(
                    id: "m-\(ce.id)",
                    kind: .meeting,
                    title: ce.summary,
                    meta: Copy.Compact.timeRange(Format.time(ce.start, zone: zone), Format.time(ce.end, zone: zone)),
                    dotColor: (ce.projectID ?? "").isEmpty ? nil : meta.color(of: ce.projectID),
                    state: states.blockState(.meeting),
                    stripe: .double,
                    needsReview: WeekDays.isOverdue(ce, now: now, zone: zone),
                    isComplete: false,
                    goalChip: nil
                )
            }
            // `start_at` is display truth, so a moved instance lands on its new day.
            let habits = day.habits.map { hi in
                let complete = hi.status == .complete
                return CompactBlock(
                    id: "h-\(hi.id)",
                    kind: .habit,
                    title: (complete ? Copy.Compact.habitCompletePrefix : "") + hi.habitTitle,
                    meta: Copy.Compact.habitMeta(Format.hours(hi.habitDuration)),
                    dotColor: meta.color(of: hi.projectID),
                    state: states.blockState(.habit(habitID: hi.habitID, complete: complete)),
                    stripe: .dotted,
                    needsReview: false,
                    isComplete: complete,
                    goalChip: nil
                )
            }
            let placed = day.placed.map { p in
                CompactBlock(
                    id: "p-\(p.timeEntryID)",
                    kind: .placement,
                    title: WeekDays.label(p),
                    meta: Copy.Compact.placementMeta(
                        hours: Format.hours(p.durationMinutes),
                        priority: p.priority.flatMap { $0.rawValue.isEmpty ? nil : $0.rawValue },
                        projectID: p.projectID ?? ""
                    ),
                    dotColor: meta.color(of: p.projectID),
                    state: states.blockState(.placement(projectID: p.projectID, goalID: p.goalID)),
                    stripe: p.goalID != nil ? .dashed : .solid,
                    needsReview: WeekDays.isOverdue(p, now: now, zone: zone),
                    isComplete: false,
                    goalChip: p.goalID.flatMap { goalsByID[$0] }.map { WeekDays.goalChip($0.progress) }
                )
            }
            let deadlines = day.deadlines.map { t in
                CompactBlock(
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
                )
            }
            let logs = day.logs.map { tl in
                CompactBlock(
                    id: "l-\(tl.id)",
                    kind: .logged,
                    title: WeekDays.label(tl),
                    meta: Copy.Compact.loggedMeta(hours: Format.hours(tl.durationMinutes), time: Format.time(tl.startedAt, zone: zone)),
                    dotColor: meta.color(of: tl.projectID),
                    state: states.blockState(.logged),
                    stripe: .solid,
                    needsReview: false,
                    isComplete: false,
                    goalChip: nil
                )
            }
            let blocks = meetings + habits + placed + deadlines + logs
            return CompactDayModel(
                date: day.date,
                name: "\(Format.days[i]) \(Format.date(day.date))",
                totalMinutes: day.totalMin,
                hours: Format.hours(day.totalMin),
                isToday: day.date == today,
                blocks: blocks,
                emptyText: blocks.isEmpty ? Copy.Compact.empty : nil
            )
        }
    }
}
