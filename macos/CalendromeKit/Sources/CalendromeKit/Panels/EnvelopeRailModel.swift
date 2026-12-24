// Port of src/gui/app/components/EnvelopeRail.tsx and the envelope snooze /
// unsnooze flows of components/WeekView.tsx.
//
// The rail is the week's budget state beside the grid: To-Be-Assigned on
// top, then every envelope under the category view, grouped category ->
// project with goals and habits nested. Bars and fractions are coloured by
// state, never by project; the project is the dot.

import Foundation

/// The supply block at the top of the rail.
public struct RailSupplyModel: Sendable, Hashable {
    /// "Supply" / "40h"
    public var supplyLabel: String
    public var supply: String
    /// "Assigned" / "32h"
    public var assignedLabel: String
    public var assigned: String
    /// "To assign" or "Overcommitted", and the absolute hours.
    public var toAssignLabel: String
    public var toAssign: String
    /// To Be Assigned is negative: the big row reads overspent.
    public var isOvercommitted: Bool
    public var tooltip: String

    public init(_ supply: SupplyPayload) {
        isOvercommitted = supply.toBeAssignedMinutes < 0
        supplyLabel = Copy.Rail.supply
        self.supply = PanelFormat.hours(supply.totalSupplyMinutes)
        assignedLabel = Copy.Rail.assigned
        assigned = PanelFormat.hours(supply.assignedMinutes)
        toAssignLabel = isOvercommitted ? Copy.Rail.overcommitted : Copy.Rail.toAssign
        toAssign = PanelFormat.hours(abs(supply.toBeAssignedMinutes))
        tooltip = Copy.Rail.supplyTooltip
    }
}

/// The button a rail row carries.
public enum RailRowAction: Sendable, Hashable {
    case snooze
    case unsnooze

    public var label: String {
        self == .snooze ? Copy.Rail.snooze : Copy.Rail.unsnooze
    }

    public var tooltip: String {
        self == .snooze ? Copy.Rail.snoozeTooltip : Copy.Rail.unsnoozeTooltip
    }
}

/// The glyph that leads a row: a project dot, or the goal / habit outline.
public enum RailGlyph: Sendable, Hashable {
    case projectDot
    /// `.rail-kind-goal`: a dashed square.
    case goal
    /// `.rail-kind-habit`: a dotted circle.
    case habit
    /// A sub-row of a type this build does not know: a solid outline square.
    case other
}

public struct RailRowModel: Sendable, Hashable, Identifiable {
    public var row: BudgetEnvelope
    /// "<type>:<id>"
    public var id: String
    public var title: String
    /// The project colour, for the dot or the kind glyph.
    public var color: String
    public var state: EnvState
    public var glyph: RailGlyph
    /// Goals and habits nest under their project (indented, quieter name).
    public var isSub: Bool
    public var isSnoozed: Bool
    /// confirmed + scheduled minutes.
    public var activityMinutes: Int
    /// "snoozed", "2h · no cap" or "6h/10h". Hidden when the row has a
    /// meter, or is snoozed with its Unsnooze button showing.
    public var fraction: String
    public var showsFraction: Bool
    /// Habits: the weekly meter replaces the fraction and the bar.
    public var meter: HabitMeter?
    /// The bar, absent for a habit with a week score.
    public var bar: BudgetCardModel?
    /// "asks 0 this week", "over by 2h", "3h more needed"; nil when on track.
    public var note: String?
    /// Snooze or Unsnooze; nil on a finished week (read-only).
    public var action: RailRowAction?
    /// The button's accessibility label: "Snooze Acme this week".
    public var actionLabel: String?
    /// Timeline view: a project or goal row drags onto the grid as a task-less block.
    public var isDraggable: Bool
    /// "Acme: 6h of 10h (on track)"
    public var tooltip: String

    public init(row: BudgetEnvelope, meta: ProjectMeta, readOnly: Bool = false, canDrag: Bool = false) {
        self.row = row
        id = Envelopes.key(row)
        title = row.title
        color = meta.color(of: row.projectID)
        state = EnvState(row: row)
        isSnoozed = row.funding == .snoozed
        isSub = row.envelopeType != .project
        switch row.envelopeType {
        case .project: glyph = .projectDot
        case .goal: glyph = .goal
        case .habit: glyph = .habit
        default: glyph = .other
        }
        let activity = Envelopes.activity(row)
        activityMinutes = activity

        // Caps overflow (red past the assignment line); floors never do: a
        // goal or habit past its week's ask is simply full (#119), so the
        // track stretches to the activity instead of painting an overage.
        let barAssigned = isSub ? row.assigned.map { max($0, activity) } : row.assigned
        let card = BudgetCardModel(
            assignedMinutes: barAssigned,
            confirmedMinutes: row.activity.confirmedMinutes,
            scheduledMinutes: row.activity.scheduledMinutes,
            snoozed: isSnoozed
        )

        if isSnoozed {
            fraction = Copy.Rail.fractionSnoozed
        } else if let assigned = row.assigned {
            fraction = Copy.Rail.fraction(PanelFormat.hours(activity), PanelFormat.hours(assigned))
        } else {
            fraction = Copy.Rail.fractionNoCap(PanelFormat.hours(activity))
        }

        // Floors explain themselves only when something is owed; caps only
        // when blown. "On track" is silence.
        if isSnoozed {
            note = Copy.Rail.noteSnoozed
        } else if row.funding == .overspent {
            note = Copy.Rail.noteOver(PanelFormat.hours(activity - (row.assigned ?? 0)))
        } else if row.funding == .underfunded {
            note = Copy.Rail.noteNeeded(PanelFormat.hours(row.neededMinutes))
        } else {
            note = nil
        }

        if readOnly {
            action = nil
            actionLabel = nil
        } else if isSnoozed {
            action = .unsnooze
            actionLabel = Copy.Rail.unsnoozeLabel(row.title)
        } else {
            action = .snooze
            actionLabel = Copy.Rail.snoozeLabel(row.title)
        }

        meter = row.weekScore.map { HabitMeter.rail(done: $0.done, target: $0.target) }
        bar = row.weekScore == nil ? card : nil
        showsFraction = row.weekScore == nil && !(isSnoozed && action == .unsnooze)
        isDraggable = canDrag && row.envelopeType != .habit
        tooltip = Copy.Rail.rowTooltip(title: row.title, statusLine: row.statusLine, state: state.label)
    }
}

public struct RailGroupModel: Sendable, Hashable, Identifiable {
    /// The category id, shown as the group heading.
    public var category: String
    public var rows: [RailRowModel]
    public var id: String { category }
}

/// The whole rail.
public struct EnvelopeRailModel: Sendable, Hashable {
    public var isCollapsed: Bool
    /// The vertical strip's text when collapsed: "Envelopes", "To assign 8h" or "Overcommitted 2h".
    public var stripText: String
    /// The strip reads overspent when overcommitted.
    public var isOvercommitted: Bool
    public var supply: RailSupplyModel?
    public var groups: [RailGroupModel]
    /// "No envelopes in this view." when there are no groups.
    public var emptyText: String?
    /// The Budget link, carrying the week.
    public var budgetHref: String

    /// - Parameters:
    ///   - envelopes: the week payload's envelopes, unfiltered.
    ///   - readOnly: a finished week (`plan.finished`): no snooze controls.
    ///   - viewMode: block drags are offered in the timeline only.
    public init(
        envelopes: [BudgetEnvelope],
        supply: SupplyPayload?,
        meta: ProjectMeta,
        view: CategoryView,
        weekStart: String,
        collapsed: Bool = false,
        readOnly: Bool = false,
        viewMode: WeekViewMode = .timeline
    ) {
        isCollapsed = collapsed
        let tba = supply?.toBeAssignedMinutes
        isOvercommitted = (tba ?? 0) < 0
        if let tba {
            stripText = tba < 0 ? Copy.Rail.overcommittedStrip(PanelFormat.hours(-tba)) : Copy.Rail.toAssignStrip(PanelFormat.hours(tba))
        } else {
            stripText = Copy.Rail.title
        }
        self.supply = supply.map(RailSupplyModel.init)
        let visible = Envelopes.filter(envelopes, view: view, meta: meta)
        groups = Envelopes.group(visible, meta: meta).map { group in
            RailGroupModel(
                category: group.category,
                rows: group.rows.map { RailRowModel(row: $0, meta: meta, readOnly: readOnly, canDrag: viewMode.allowsPlacement) }
            )
        }
        emptyText = groups.isEmpty ? Copy.Rail.empty : nil
        budgetHref = RouteHash.weekHref(AppRoute.budget.path, week: weekStart)
    }
}

/// The one-week snooze: an envelope asks 0 this week and is not counted as missed.
public enum EnvelopeFlows {
    /// `snoozeEnvelope`: undo is the unsnooze of the same envelope and week.
    public static func snooze(_ row: BudgetEnvelope, week: String) -> PanelMutation {
        PanelMutation(call: .snoozeEnvelope(envelopeType: row.envelopeType, envelopeID: row.envelopeID, week: week)) { result in
            var cascades = 0
            if case let .snoozedEnvelope(snoozed) = result { cascades = snoozed.cascadesTo.count }
            return [.info(
                Copy.Toast.envelopeSnoozed(row.title, cascades: cascades),
                undo: .unsnoozeEnvelope(envelopeType: row.envelopeType, envelopeID: row.envelopeID, week: week)
            )]
        }
    }

    /// `unsnoozeEnvelope`: no undo.
    public static func unsnooze(_ row: BudgetEnvelope, week: String) -> PanelMutation {
        PanelMutation(
            call: .unsnoozeEnvelope(envelopeType: row.envelopeType, envelopeID: row.envelopeID, week: week),
            toast: .info(Copy.Toast.envelopeBack(row.title))
        )
    }

    /// The mutation behind a rail row's button.
    public static func mutation(for action: RailRowAction, row: BudgetEnvelope, week: String) -> PanelMutation {
        action == .snooze ? snooze(row, week: week) : unsnooze(row, week: week)
    }
}
