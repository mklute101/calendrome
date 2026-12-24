// Port of src/gui/app/lib/budget-card.ts: the layout and label of one
// budget bar. Three assignment states stay distinct: capped (a number, 0
// included), uncapped (nil, not snoozed) and snoozed (nil, unfunded for
// the week; activity draws plain, never as overflow).

import Foundation

public struct BudgetCardModel: Sendable, Hashable {
    public enum State: String, Sendable, Hashable {
        case capped, uncapped, snoozed
    }

    /// Segment widths in percent of the track.
    public struct Widths: Sendable, Hashable {
        public var confirmedIn: Double
        public var confirmedOver: Double
        public var schedIn: Double
        public var schedOver: Double
    }

    public var state: State
    public var widths: Widths
    public var over: Bool
    /// Marker position (percent) at the cap line when over; nil otherwise.
    public var markAt: Double?
    public var label: String

    /// `budgetCardModel`
    public init(assignedMinutes: Int?, confirmedMinutes: Int, scheduledMinutes: Int, snoozed: Bool) {
        let confirmed = Double(confirmedMinutes)
        let sched = Double(scheduledMinutes)
        let activity = confirmed + sched
        state = snoozed ? .snoozed : (assignedMinutes == nil ? .uncapped : .capped)
        let cap: Double? = state == .capped ? assignedMinutes.map(Double.init) : nil

        let track = cap.map { max($0, activity) } ?? activity
        func w(_ m: Double) -> Double { track != 0 ? (m / track) * 100 : 0 }
        let confirmedIn = cap.map { min(confirmed, $0) } ?? confirmed
        let schedIn = cap.map { min(sched, max(0, $0 - confirmed)) } ?? sched
        let isOver = cap.map { activity > $0 } ?? false

        let assignedText: String
        switch state {
        case .snoozed: assignedText = Copy.Budget.cardSnoozed
        case .uncapped: assignedText = Copy.Budget.cardUncapped
        case .capped: assignedText = Copy.Budget.cardAssigned(PanelFormat.hours(cap ?? 0))
        }
        var overLabel = ""
        if isOver, let cap {
            overLabel = cap > 0
                ? Copy.Budget.cardOverPercent(Int(JSNumber.round((activity / cap) * 100 - 100)))
                : Copy.Budget.cardOverZeroCap
        }

        widths = Widths(
            confirmedIn: w(confirmedIn),
            confirmedOver: w(confirmed - confirmedIn),
            schedIn: w(schedIn),
            schedOver: w(sched - schedIn)
        )
        over = isOver
        markAt = isOver ? cap.map(w) : nil
        label = Copy.Budget.cardLabel(
            confirmed: PanelFormat.hours(confirmed),
            scheduled: PanelFormat.hours(sched),
            assigned: assignedText,
            over: overLabel
        )
    }

    public init(_ budget: Budget) {
        self.init(
            assignedMinutes: budget.assignedMinutes,
            confirmedMinutes: budget.confirmedMinutes,
            scheduledMinutes: budget.scheduledMinutes,
            snoozed: budget.snoozed
        )
    }
}
