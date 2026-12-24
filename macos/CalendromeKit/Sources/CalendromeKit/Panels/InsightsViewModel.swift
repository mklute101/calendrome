// Port of src/gui/app/components/InsightsView.tsx: read-only. How the week
// is working against projects, goals and habits, then what the rest of
// the week looks like. Every number is the /api/insights payload.
//
// The Work/All view filters client-side: rows by their project's category,
// and the look-ahead's open capacity by the category's own supply slice,
// so the work view never counts evening hours as room for work.

import Foundation

/// A run of text; `strong` runs are set in bold ink.
public struct TextRun: Sendable, Hashable {
    public var text: String
    public var strong: Bool

    public init(_ text: String, strong: Bool = false) {
        self.text = text
        self.strong = strong
    }
}

public struct InsightsTile: Sendable, Hashable, Identifiable {
    public var label: String
    public var value: String
    public var note: String
    /// The tile's left stripe and, for overspent / underfunded, its value colour.
    public var state: EnvState
    public var id: String { label }

    init(_ label: String, _ value: String, _ note: String, _ state: EnvState = .neutral) {
        self.label = label
        self.value = value
        self.note = note
        self.state = state
    }
}

/// `Bar`: confirmed (solid) then scheduled (hatched) against a cap tick.
public struct InsightsBar: Sendable, Hashable {
    /// Fractions of the track, 0...1.
    public var confirmed: Double
    public var scheduled: Double
    /// The assignment tick; nil when uncapped.
    public var mark: Double?
    public var accessibilityLabel: String

    public init(confirmed: Int, scheduled: Int, cap: Int?) {
        let activity = confirmed + scheduled
        let track = Double(max(cap ?? 0, activity, 1))
        self.confirmed = Double(confirmed) / track
        self.scheduled = Double(scheduled) / track
        mark = cap.map { Double($0) / track }
        accessibilityLabel = Copy.Insights.barLabel(
            confirmed: PanelFormat.hours(confirmed),
            scheduled: PanelFormat.hours(scheduled),
            assigned: cap.map { PanelFormat.hours($0) }
        )
    }
}

public struct ProjectInsightRow: Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var color: String
    public var state: EnvState
    public var stateLabel: String
    public var bar: InsightsBar
    /// "2h confirmed", "4h scheduled", "10h assigned" / "snoozed" / "no cap".
    public var figures: [String]
    /// "over by 2h", when overspent.
    public var overBy: String?

    init(row: BudgetEnvelope, meta: ProjectMeta) {
        id = row.envelopeID
        title = row.title
        color = meta.color(of: row.projectID)
        state = EnvState(row: row)
        stateLabel = state.label
        bar = InsightsBar(confirmed: row.activity.confirmedMinutes, scheduled: row.activity.scheduledMinutes, cap: row.assigned)
        let assigned = row.assigned.map { Copy.Insights.assigned(PanelFormat.hours($0)) }
            ?? (row.funding == .snoozed ? Copy.Insights.snoozed : Copy.Insights.noCap)
        figures = [
            Copy.Insights.confirmed(PanelFormat.hours(row.activity.confirmedMinutes)),
            Copy.Insights.scheduled(PanelFormat.hours(row.activity.scheduledMinutes)),
            assigned,
        ]
        overBy = row.funding == .overspent
            ? Copy.Insights.overBy(PanelFormat.hours(Envelopes.activity(row) - (row.assigned ?? 0)))
            : nil
    }
}

/// One column of a goal's recent-weeks spark.
public struct GoalSparkColumn: Sendable, Hashable, Identifiable {
    public var weekStart: String
    /// "Oct 12", joined by a no-break space so the label never wraps.
    public var label: String
    /// Heights as fractions of the track, 0...1.
    public var confirmed: Double
    public var planned: Double
    /// The week's ask as a tick; nil when the ask was 0.
    public var ask: Double?
    /// Met weeks fill in the done colour.
    public var met: Bool
    /// The last column is the current week: outlined.
    public var isCurrent: Bool
    public var tooltip: String
    public var id: String { weekStart }
}

public struct GoalInsightRow: Sendable, Hashable, Identifiable {
    public var id: Int
    public var title: String
    public var color: String
    public var state: EnvState
    /// "by Nov 30" or "weekly".
    public var kind: String
    public var pace: GoalPace
    public var paceText: String
    public var bar: InsightsBar
    public var figures: [String]
    /// "71% of the week gone · pace point 2.1h · confirmed this week 1h"
    public var paceLine: String
    public var spark: [GoalSparkColumn]
    public var sparkLabel: String

    init(goal: GoalInsight, meta: ProjectMeta) {
        let p = goal.progress
        let byDate = p.flavor == .byDate
        id = goal.id
        title = goal.title
        color = meta.color(of: goal.projectID)
        pace = goal.pace
        // PACE_STATE, with a blown date escalating to overspent.
        if goal.pace == .behind, p.status == .behind {
            state = .overspent
        } else {
            switch goal.pace {
            case .complete: state = .done
            case .funded, .onPace: state = .onTrack
            case .behind: state = .underfunded
            default: state = .neutral
            }
        }
        kind = byDate ? Copy.Insights.byDate(PanelFormat.date(String((goal.due ?? "").prefix(10)))) : Copy.Insights.weekly
        switch goal.pace {
        case .complete:
            paceText = Copy.Insights.paceComplete
        case .funded:
            paceText = p.weekScheduled > 0 ? Copy.Insights.paceFundedPlaced : Copy.Insights.paceFunded
        case .onPace:
            paceText = Copy.Insights.paceOnPace(PanelFormat.hours(p.neededThisWeek))
        case .behind:
            paceText = p.status == .behind ? Copy.Insights.paceBehindDate : Copy.Insights.paceBehind(PanelFormat.hours(p.neededThisWeek))
        default:
            paceText = goal.pace.rawValue
        }
        if byDate {
            bar = InsightsBar(confirmed: p.confirmedMinutes, scheduled: p.scheduledMinutes, cap: p.targetMinutes)
            figures = [
                Copy.Insights.banked(PanelFormat.hours(p.confirmedMinutes), of: PanelFormat.hours(p.targetMinutes)),
                Copy.Insights.scheduled(PanelFormat.hours(p.scheduledMinutes)),
                p.remainingMinutes.map { Copy.Insights.toGo(PanelFormat.hours($0)) } ?? "",
                p.weeksLeft.map { Copy.Insights.weeksLeft($0, ask: PanelFormat.hours(p.weeklyAsk)) } ?? "",
            ]
        } else {
            bar = InsightsBar(confirmed: p.weekConfirmed, scheduled: p.weekScheduled, cap: p.weeklyAsk)
            figures = [
                Copy.Insights.thisWeek(PanelFormat.hours(p.weekConfirmed), of: PanelFormat.hours(p.weeklyAsk)),
                Copy.Insights.scheduled(PanelFormat.hours(p.weekScheduled)),
                Copy.Insights.allTime(PanelFormat.hours(p.confirmedMinutes)),
            ]
        }
        paceLine = Copy.Insights.paceLine(
            percent: Int(JSNumber.round(goal.elapsed * 100)),
            expected: PanelFormat.hours(goal.expectedMinutes),
            confirmed: PanelFormat.hours(p.weekConfirmed)
        )
        let points = goal.recent
        let top = Double(max(1, points.map { max($0.weeklyAsk, $0.weekConfirmed + $0.weekScheduled) }.max() ?? 1))
        spark = points.enumerated().map { i, pt in
            GoalSparkColumn(
                weekStart: pt.weekStart,
                label: PanelFormat.date(pt.weekStart).replacingOccurrences(of: " ", with: "\u{00A0}"),
                confirmed: Double(pt.weekConfirmed) / top,
                planned: Double(pt.weekConfirmed + pt.weekScheduled) / top,
                ask: pt.weeklyAsk > 0 ? Double(pt.weeklyAsk) / top : nil,
                met: pt.met,
                isCurrent: i == points.count - 1,
                tooltip: Copy.Insights.sparkTooltip(
                    day: PanelFormat.date(pt.weekStart),
                    confirmed: PanelFormat.hours(pt.weekConfirmed),
                    scheduled: PanelFormat.hours(pt.weekScheduled),
                    ask: PanelFormat.hours(pt.weeklyAsk)
                )
            )
        }
        sparkLabel = points.map {
            Copy.Insights.sparkLabel(day: PanelFormat.date($0.weekStart), confirmed: PanelFormat.hours($0.weekConfirmed), ask: PanelFormat.hours($0.weeklyAsk))
        }.joined(separator: "; ")
    }
}

public struct HabitWeekCell: Sendable, Hashable, Identifiable {
    public enum Fill: Sendable, Hashable { case empty, partial, met }

    public var weekStart: String
    public var done: Int
    public var fill: Fill
    public var isCurrent: Bool
    /// "Oct 12: 2/3"
    public var tooltip: String
    public var id: String { weekStart }
}

public struct HabitInsightRow: Sendable, Hashable, Identifiable {
    public var id: Int
    public var title: String
    public var color: String
    /// Done once the week's target is met, on track otherwise.
    public var state: EnvState
    public var meter: HabitMeter
    public var streakWeeks: Int
    /// "3 wk streak" or "no streak".
    public var streak: String
    public var weeks: [HabitWeekCell]
    public var weeksLabel: String

    init(habit: HabitInsight, meta: ProjectMeta) {
        id = habit.habitID
        title = habit.title
        color = meta.color(of: habit.projectID)
        state = habit.target > 0 && habit.done >= habit.target ? .done : .onTrack
        meter = HabitMeter(done: habit.done, target: habit.target)
        streakWeeks = habit.streakWeeks
        streak = Copy.Insights.streak(habit.streakWeeks)
        weeks = habit.recent.enumerated().map { i, r in
            HabitWeekCell(
                weekStart: r.weekStart,
                done: r.done,
                fill: r.met ? .met : (r.done > 0 ? .partial : .empty),
                isCurrent: i == habit.recent.count - 1,
                tooltip: Copy.Insights.habitWeekTooltip(day: PanelFormat.date(r.weekStart), done: r.done, target: r.target)
            )
        }
        weeksLabel = habit.recent.map {
            Copy.Insights.habitWeekLabel(day: PanelFormat.date($0.weekStart), done: $0.done, target: $0.target)
        }.joined(separator: "; ")
    }
}

/// One week's bar in a trend card, in the card's 220 x 72 coordinate space (origin top-left).
public struct TrendBar: Sendable, Hashable, Identifiable {
    public var weekStart: String
    public var x: Double
    public var width: Double
    /// The solid (confirmed) rect.
    public var confirmedY: Double
    public var confirmedHeight: Double
    /// The hatched (scheduled) rect, stacked above with a 1pt gap when both show.
    public var scheduledY: Double
    public var scheduledHeight: Double
    /// The assignment tick: y, spanning x - 2 ... x + width + 2. Nil when uncapped.
    public var assignedY: Double?
    /// overspent, snoozed or on track.
    public var state: EnvState
    public var tooltip: String
    public var id: String { weekStart }
}

public struct TrendCardModel: Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var color: String
    public var width: Double
    public var height: Double
    /// The baseline: y, from `padding` to `width - padding`.
    public var axisY: Double
    public var padding: Double
    public var bars: [TrendBar]
    /// "Oct 12" under each slot.
    public var weekLabels: [String]
    public var accessibilityLabel: String

    init(project: ProjectTrend, weeks: [String], meta: ProjectMeta) {
        let W = DesignTokens.Geometry.trendCard.width
        let H = DesignTokens.Geometry.trendCard.height
        let PAD = DesignTokens.Geometry.trendCard.padding
        let points = project.points
        let n = points.count
        let slot = n > 0 ? (W - PAD * 2) / Double(n) : 0
        let barW = max(6, slot - 8)
        let top = Double(max(1, points.map { max($0.confirmed + $0.scheduled, $0.assigned ?? 0) }.max() ?? 1))
        func y(_ m: Int) -> Double { H - PAD - (Double(m) / top) * (H - PAD * 2) }

        id = project.projectID
        title = project.title
        color = meta.color(of: project.projectID)
        width = W
        height = H
        padding = PAD
        axisY = H - PAD
        weekLabels = weeks.map { PanelFormat.date($0) }
        accessibilityLabel = Copy.Insights.trendCardLabel(title: project.title, weeks: n)
        bars = points.enumerated().map { i, p in
            let x = PAD + Double(i) * slot + (slot - barW) / 2
            let over = p.assigned.map { p.confirmed + p.scheduled > $0 } ?? false
            let hC = (H - PAD) - y(p.confirmed)
            let hS = y(p.confirmed) - y(p.confirmed + p.scheduled)
            return TrendBar(
                weekStart: p.weekStart,
                x: x,
                width: barW,
                confirmedY: y(p.confirmed),
                confirmedHeight: hC,
                scheduledY: y(p.confirmed + p.scheduled),
                scheduledHeight: max(0, hS - (hC > 0 ? 1 : 0)),
                assignedY: p.assigned.map(y),
                state: over ? .overspent : (p.funding == .snoozed ? .snoozed : .onTrack),
                tooltip: Copy.Insights.trendTooltip(
                    day: PanelFormat.date(p.weekStart),
                    confirmed: PanelFormat.hours(p.confirmed),
                    scheduled: PanelFormat.hours(p.scheduled),
                    assigned: p.assigned.map { PanelFormat.hours($0) }
                )
            )
        }
    }
}

/// One row of the totals table (All view only).
public struct TrendTotalsRow: Sendable, Hashable, Identifiable {
    public var weekStart: String
    /// Week, Supply, Assigned, Confirmed, Scheduled, To assign.
    public var cells: [String]
    /// The last cell warns when the week was overcommitted.
    public var isOvercommitted: Bool
    public var id: String { weekStart }
}

/// One entry on a look-ahead day card.
public struct LookaheadEntryModel: Sendable, Hashable, Identifiable {
    public var id: Int
    /// "now" while in progress, else "9:00 AM".
    public var time: String
    public var color: String
    public var title: String
    /// "goal", "habit", "block"; nil for a task.
    public var kindLabel: String?
    public var kind: LookaheadKind
    public var minutes: String
}

/// A look-ahead day as the active view sees it: its own capacity slice, its own entries.
public struct LookaheadDayModel: Sendable, Hashable, Identifiable {
    public var date: String
    /// "Fri Oct 16" plus " · today".
    public var heading: String
    public var isToday: Bool
    public var openMinutes: Int
    public var scheduledMinutes: Int
    public var headroomMinutes: Int
    public var isOverbooked: Bool
    /// "3h / 6h"
    public var totals: String
    /// The capacity bar: planned as a fraction of max(open, planned); the open mark when overbooked.
    public var fill: Double
    public var mark: Double?
    public var capLabel: String
    public var capTooltip: String
    /// "overbooked by 1h" or "3h free", plus " · 2h meetings".
    public var room: String
    public var entries: [LookaheadEntryModel]
    /// "Nothing placed."
    public var emptyText: String?
    public var id: String { date }
}

public struct RiskItem: Sendable, Hashable, Identifiable {
    /// "day:2026-10-16", "asks", "due:12", "review"
    public var id: String
    public var state: EnvState
    public var text: [TextRun]
    /// The project dot leading a due-task item.
    public var dotColor: String?

    /// The item as one string.
    public var plain: String { text.map(\.text).joined() }
}

public struct LookaheadModel: Sendable, Hashable {
    /// "This week is over — nothing left to look ahead to." replaces everything.
    public var overText: String?
    public var tiles: [InsightsTile]
    public var riskHeading: String
    public var risks: [RiskItem]
    /// Shown, in the done colour, when `risks` is empty.
    public var nothingAtRisk: String?
    public var days: [LookaheadDayModel]
    /// "Nothing left of the week."
    public var noDaysText: String?

    init(data: InsightsPayload, meta: ProjectMeta, view: CategoryView, timeZone: TimeZone) {
        let la = data.lookahead
        riskHeading = Copy.Insights.atRisk
        guard la.inWeek || !la.days.isEmpty else {
            overText = Copy.Insights.weekOver
            tiles = []
            risks = []
            nothingAtRisk = nil
            days = []
            noDaysText = nil
            return
        }
        overText = nil
        func slice(_ all: Int, _ byCategory: [String: Int]) -> Int {
            view.isAll ? all : (byCategory[view.id] ?? 0)
        }
        func visible(_ projectID: String?) -> Bool { view.showsOptional(projectID: projectID, meta: meta) }

        struct DayView {
            var day: LookaheadDay
            var open: Int
            var entries: [LookaheadEntry]
            var scheduled: Int
            var headroom: Int
        }
        let dayViews = la.days.map { day -> DayView in
            let entries = day.entries.filter { visible($0.projectID) }
            let scheduled = entries.reduce(0) { $0 + $1.minutes }
            let open = slice(day.openMinutes, day.openByCategory)
            return DayView(day: day, open: open, entries: entries, scheduled: scheduled, headroom: open - scheduled)
        }
        let openTotal = slice(la.remainingSupplyMinutes, la.remainingSupplyByCategory)
        let scheduled = dayViews.reduce(0) { $0 + $1.scheduled }
        let blocks = dayViews.reduce(0) { $0 + $1.entries.count }
        let headroom = openTotal - scheduled
        let placeable = dayViews.reduce(0) { $0 + max(0, $1.headroom) }
        let overbooked = dayViews.filter { $0.headroom < 0 }
        let asks = la.asks.filter { visible($0.projectID) }
        let unmet = asks.reduce(0) { $0 + $1.neededMinutes }
        let shortfall = max(0, unmet - placeable)
        let due = la.dueUnplaced.filter { visible($0.projectID) }
        let scope = Copy.Insights.scope(view)
        let h = { (m: Int) in PanelFormat.hours(m) }

        tiles = [
            InsightsTile(
                Copy.Insights.tileOpen,
                h(openTotal),
                la.inWeek
                    ? Copy.Insights.tileOpenNoteInWeek(time: PanelFormat.time(la.now, timeZone: timeZone), scope: scope)
                    : Copy.Insights.tileOpenNoteAhead(scope: scope)
            ),
            InsightsTile(
                Copy.Insights.tilePlanned,
                h(scheduled),
                Copy.Insights.tilePlannedNote(blocks: blocks, meetings: h(la.remainingMeetingMinutes)),
                .onTrack
            ),
            InsightsTile(
                headroom < 0 ? Copy.Insights.tileOverbooked : Copy.Insights.tileHeadroom,
                h(abs(headroom)),
                headroom < 0 ? Copy.Insights.tileOverbookedNote : Copy.Insights.tileHeadroomNote,
                headroom < 0 ? .overspent : .neutral
            ),
            InsightsTile(
                Copy.Insights.tileAsks,
                h(unmet),
                unmet == 0 ? Copy.Insights.tileAsksCovered
                    : (shortfall > 0 ? Copy.Insights.tileAsksShort(h(shortfall)) : Copy.Insights.tileAsksFits(h(placeable))),
                unmet == 0 ? .done : (shortfall > 0 ? .overspent : .underfunded)
            ),
        ]

        // What is at risk of not fitting, in one list. Nothing here is a
        // gate: it is the list the planner should act on.
        var items: [RiskItem] = []
        for d in overbooked {
            items.append(RiskItem(
                id: "day:\(d.day.date)",
                state: .overspent,
                text: [
                    TextRun(Copy.Insights.riskDayStrong(PanelFormat.dayName(d.day.date), PanelFormat.date(d.day.date)), strong: true),
                    TextRun(Copy.Insights.riskDayRest(over: h(-d.headroom), planned: h(d.scheduled), open: h(d.open))),
                ],
                dotColor: nil
            ))
        }
        if !asks.isEmpty {
            let names = asks.map { Copy.Insights.riskAskName($0.title, h($0.neededMinutes)) }.joined(separator: ", ")
            items.append(RiskItem(
                id: "asks",
                state: shortfall > 0 ? .overspent : .underfunded,
                text: shortfall > 0
                    ? [TextRun(Copy.Insights.riskAsksShortStrong(h(shortfall)), strong: true), TextRun(Copy.Insights.riskAsksShortRest(names: names, placeable: h(placeable)))]
                    : [TextRun(Copy.Insights.riskAsksStrong, strong: true), TextRun(Copy.Insights.riskAsksRest(names: names, placeable: h(placeable)))],
                dotColor: nil
            ))
        }
        for t in due {
            items.append(RiskItem(
                id: "due:\(t.taskID)",
                state: t.overdue ? .overspent : .underfunded,
                text: [
                    TextRun(t.title, strong: true),
                    TextRun(Copy.Insights.riskDueRest(duration: h(t.durationMinutes), day: PanelFormat.date(String(t.due.prefix(10))), overdue: t.overdue)),
                ],
                dotColor: meta.color(of: t.projectID)
            ))
        }
        if la.awaitingReview.count > 0 {
            items.append(RiskItem(
                id: "review",
                state: .neutral,
                text: [
                    TextRun(Copy.Insights.riskReviewStrong(la.awaitingReview.count), strong: true),
                    TextRun(Copy.Insights.riskReviewRest(h(la.awaitingReview.minutes))),
                ],
                dotColor: nil
            ))
        }
        risks = items
        nothingAtRisk = items.isEmpty ? Copy.Insights.nothingAtRisk : nil

        days = dayViews.enumerated().map { i, d in
            let today = la.inWeek && i == 0
            let track = Double(max(d.open, d.scheduled, 1))
            let over = d.headroom < 0
            func fraction(_ m: Int) -> Double { min(Double(m), track) / track }
            return LookaheadDayModel(
                date: d.day.date,
                heading: "\(PanelFormat.dayName(d.day.date)) \(PanelFormat.date(d.day.date))" + (today ? Copy.Insights.todaySuffix : ""),
                isToday: today,
                openMinutes: d.open,
                scheduledMinutes: d.scheduled,
                headroomMinutes: d.headroom,
                isOverbooked: over,
                totals: Copy.Insights.dayTotals(planned: h(d.scheduled), open: h(d.open)),
                fill: fraction(d.scheduled),
                mark: over ? fraction(d.open) : nil,
                capLabel: Copy.Insights.capLabel(planned: h(d.scheduled), open: h(d.open), over: over ? h(-d.headroom) : nil),
                capTooltip: Copy.Insights.capTooltip(planned: h(d.scheduled), open: h(d.open), meetings: h(d.day.meetingMinutes)),
                room: (over ? Copy.Insights.overbookedBy(h(-d.headroom)) : Copy.Insights.free(h(d.headroom)))
                    + (d.day.meetingMinutes > 0 ? Copy.Insights.meetings(h(d.day.meetingMinutes)) : ""),
                entries: d.entries.map { r in
                    LookaheadEntryModel(
                        id: r.timeEntryID,
                        time: r.inProgress ? Copy.Insights.entryNow : PanelFormat.time(r.startAt, timeZone: timeZone),
                        color: meta.color(of: r.projectID),
                        title: r.title,
                        kindLabel: r.kind == .task ? nil : r.kind.rawValue,
                        kind: r.kind,
                        minutes: h(r.minutes)
                    )
                },
                emptyText: d.entries.isEmpty ? Copy.Insights.nothingPlaced : nil
            )
        }
        noDaysText = days.isEmpty ? Copy.Insights.nothingLeft : nil
    }
}

public struct InsightsViewModel: Sendable, Hashable {
    /// `TREND_WEEKS`: weeks of history requested (the API allows up to 26).
    public static let trendWeeks = 6

    public var weekStart: String
    public var weekLabel: String
    /// Supply, Assigned, Confirmed, Scheduled, To assign / Overcommitted, Off the rails.
    public var tiles: [InsightsTile]
    public var projects: [ProjectInsightRow]
    public var noProjectsText: String?
    public var goals: [GoalInsightRow]
    public var goalsSub: String
    public var noGoalsText: String?
    public var habits: [HabitInsightRow]
    public var habitsSub: String
    public var noHabitsText: String?
    public var trend: [TrendCardModel]
    public var trendSub: String
    public var noTrendText: String?
    /// The week totals table: All view only, nil otherwise.
    public var totals: [TrendTotalsRow]?
    public var lookahead: LookaheadModel

    public init(data: InsightsPayload, meta: ProjectMeta, view: CategoryView, timeZone: TimeZone = .current) {
        weekStart = data.weekStart
        weekLabel = PanelFormat.weekRange(data.weekStart)
        let envelopes = Envelopes.filter(data.envelopes, view: view, meta: meta)
        func visible(_ projectID: String?) -> Bool { view.showsOptional(projectID: projectID, meta: meta) }
        let h = { (m: Int) in PanelFormat.hours(m) }

        // WeekTiles
        let confirmed = envelopes.reduce(0) { $0 + $1.activity.confirmedMinutes }
        let scheduled = envelopes.reduce(0) { $0 + $1.activity.scheduledMinutes }
        let assigned = envelopes.reduce(0) { $0 + ($1.assigned ?? 0) }
        // The work view reads work supply against work envelopes; "all" is
        // the whole week's supply against every envelope.
        let supply = view.isAll
            ? data.supply.totalSupplyMinutes
            : (data.supply.byCategory ?? []).first { $0.categoryID == view.id }?.supplyMinutes ?? 0
        let tba = supply - assigned
        let over = tba < 0
        let overspent = envelopes.filter { $0.funding == .overspent }.count
        let underfunded = envelopes.filter { $0.funding == .underfunded }.count
        let scope = Copy.Insights.scope(view)
        tiles = [
            InsightsTile(Copy.Insights.tileSupply, h(supply), Copy.Insights.tileSupplyNote(scope: scope)),
            InsightsTile(Copy.Insights.tileAssigned, h(assigned), view.isAll ? Copy.Insights.tileAssignedNoteAll : Copy.Insights.tileAssignedNoteView),
            InsightsTile(Copy.Insights.tileConfirmed, h(confirmed), Copy.Insights.tileConfirmedNote, .done),
            InsightsTile(Copy.Insights.tileScheduled, h(scheduled), Copy.Insights.tileScheduledNote, .onTrack),
            InsightsTile(
                over ? Copy.Insights.tileOvercommitted : Copy.Insights.tileToAssign,
                h(abs(tba)),
                over ? Copy.Insights.tileOvercommittedNote : Copy.Insights.tileToAssignNote(scope: scope),
                over ? .overspent : .neutral
            ),
            InsightsTile(
                Copy.Insights.tileOffRails,
                String(overspent + underfunded),
                Copy.Insights.tileOffRailsNote(overspent: overspent, underfunded: underfunded),
                overspent > 0 ? .overspent : (underfunded > 0 ? .underfunded : .neutral)
            ),
        ]

        projects = envelopes.filter { $0.envelopeType == .project }.map { ProjectInsightRow(row: $0, meta: meta) }
        noProjectsText = projects.isEmpty ? Copy.Insights.noProjects : nil
        goals = data.goals.filter { visible($0.projectID) }.map { GoalInsightRow(goal: $0, meta: meta) }
        goalsSub = Copy.Insights.goalsSub(weeks: Self.trendWeeks)
        noGoalsText = goals.isEmpty ? Copy.Insights.noGoals : nil
        habits = data.habits.filter { visible($0.projectID) }.map { HabitInsightRow(habit: $0, meta: meta) }
        habitsSub = Copy.Insights.habitsSub(weeks: Self.trendWeeks)
        noHabitsText = habits.isEmpty ? Copy.Insights.noHabits : nil
        trend = data.trend.projects.filter { visible($0.projectID) }.map { TrendCardModel(project: $0, weeks: data.trend.weeks, meta: meta) }
        trendSub = Copy.Insights.trendSub(weeks: data.trend.weeks.count)
        noTrendText = trend.isEmpty ? Copy.Insights.noTrend : nil
        totals = view.isAll
            ? data.trend.totals.map { t in
                TrendTotalsRow(
                    weekStart: t.weekStart,
                    cells: [PanelFormat.date(t.weekStart), h(t.supply), h(t.assigned), h(t.confirmed), h(t.scheduled), h(t.supply - t.assigned)],
                    isOvercommitted: t.supply - t.assigned < 0
                )
            }
            : nil
        lookahead = LookaheadModel(data: data, meta: meta, view: view, timeZone: timeZone)
    }
}
