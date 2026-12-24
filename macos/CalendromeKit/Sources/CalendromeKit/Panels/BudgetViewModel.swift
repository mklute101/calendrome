// Port of src/gui/app/components/BudgetView.tsx: YNAB's category screen,
// hours edition. Envelope rows grouped by category then project with
// Assigned / Activity / Available columns; inline assign; click-to-pull on
// an overspent pill; Recent Moves as the pull audit trail.

import Foundation

/// The strip above the table: "supply 40h | assigned 32h | To Be Assigned: 8h".
public struct SupplyStripModel: Sendable, Hashable {
    public var supply: String
    public var assigned: String
    public var toBeAssigned: String
    public var isOvercommitted: Bool
    public var tooltip: String

    public init(_ supply: SupplyPayload) {
        isOvercommitted = supply.toBeAssignedMinutes < 0
        self.supply = Copy.Budget.supply(Format.hours(supply.totalSupplyMinutes))
        assigned = Copy.Budget.assigned(Format.hours(supply.assignedMinutes))
        toBeAssigned = isOvercommitted
            ? Copy.Budget.overcommittedBy(Format.hours(-supply.toBeAssignedMinutes))
            : Copy.Budget.toBeAssigned(Format.hours(supply.toBeAssignedMinutes))
        tooltip = Copy.Budget.supplyTooltip
    }
}

/// One donor in the "Cover from…" menu.
public struct PullSourceModel: Sendable, Hashable, Identifiable {
    public var source: BudgetEnvelope
    public var id: String
    public var title: String
    /// "3h free"
    public var free: String
    /// What a click pulls: the shortfall, capped at what the donor can spare.
    public var minutes: Int
}

public struct BudgetRowModel: Sendable, Hashable, Identifiable {
    public var row: BudgetEnvelope
    public var id: String
    public var title: String
    public var color: String
    public var state: EnvState
    public var isSub: Bool
    /// "goal" / "habit" beside the title of a sub-row.
    public var typeLabel: String?
    /// "3/4" for a habit with a week score.
    public var weekScore: String?
    /// Activity against the assignment, 0...1.
    public var fraction: Double
    public var statusLine: String
    public var funding: EnvelopeFunding
    /// The Assigned cell: "10h", or "—" for snoozed / uncapped.
    public var assigned: String
    /// What the inline editor opens with: hours, two decimals at most ("0" when unassigned).
    public var assignInitial: String
    public var activity: String
    /// The Available pill. Its number shares a basis with the status line:
    /// overspent -> the overage, underfunded -> the uncovered ask, nil
    /// assignment -> "—", else available.
    public var pill: String
    public var pillTooltip: String
    /// Only an overspent cap opens the donor picker (#119): an underfunded
    /// floor needs sessions placed, not hours moved.
    public var isPullable: Bool
    /// The overage a pull would cover.
    public var shortfallMinutes: Int
    /// "Cover 2h from…"
    public var pullHeading: String
    /// Every other visible envelope with hours to spare.
    public var sources: [PullSourceModel]
    /// "Nothing has hours to spare." when the menu would be empty.
    public var noSourcesText: String?

    public init(row: BudgetEnvelope, meta: ProjectMeta, visible: [BudgetEnvelope]) {
        self.row = row
        id = Envelopes.key(row)
        title = row.title
        color = meta.color(of: row.projectID)
        state = EnvState(row: row)
        isSub = row.envelopeType != .project
        typeLabel = isSub ? row.envelopeType.rawValue : nil
        weekScore = row.weekScore.map { "\($0.done)/\($0.target)" }
        funding = row.funding
        statusLine = row.statusLine

        let activityTotal = Envelopes.activity(row)
        let assignedMinutes = row.assigned ?? 0
        fraction = assignedMinutes > 0 ? min(1, Double(activityTotal) / Double(assignedMinutes)) : 0
        assigned = row.assigned.map { Format.hours($0) } ?? Copy.Budget.noValue
        assignInitial = JSNumber.trimmed(Double(assignedMinutes) / 60, 2)
        activity = Format.hours(activityTotal)

        let shortfall = max(0, activityTotal - assignedMinutes)
        shortfallMinutes = shortfall
        isPullable = row.funding == .overspent && shortfall > 0

        if row.assigned == nil {
            pill = Copy.Budget.noValue
        } else if row.funding == .overspent {
            pill = Format.hours(activityTotal - assignedMinutes)
        } else if row.funding == .underfunded {
            pill = Format.hours(row.neededMinutes)
        } else {
            pill = Format.hours(row.available)
        }
        if isPullable {
            pillTooltip = Copy.Budget.pillPullable(Copy.Budget.funding(row.funding))
        } else if row.funding == .underfunded {
            pillTooltip = Copy.Budget.pillUnderfunded
        } else {
            pillTooltip = Copy.Budget.funding(row.funding)
        }

        pullHeading = Copy.Budget.coverFrom(Format.hours(shortfall))
        let key = Envelopes.key(row)
        sources = visible.filter { Envelopes.key($0) != key && $0.available > 0 }.map { source in
            PullSourceModel(
                source: source,
                id: Envelopes.key(source),
                title: source.title,
                free: Copy.Budget.free(Format.hours(source.available)),
                minutes: min(shortfall, source.available)
            )
        }
        noSourcesText = sources.isEmpty ? Copy.Budget.nothingToSpare : nil
    }
}

public struct BudgetGroupModel: Sendable, Hashable, Identifiable {
    public var category: String
    public var rows: [BudgetRowModel]
    public var id: String { category }
}

/// One line of Recent Moves.
public struct MoveRowModel: Sendable, Hashable, Identifiable {
    public var move: EnvelopeMove
    public var id: Int
    /// "2h"
    public var minutes: String
    /// "Acme → Globex"; a side with no envelope reads "Unassigned".
    public var path: String
    public var note: String?
}

public struct BudgetViewModel: Sendable, Hashable {
    public var weekStart: String
    /// "Oct 12 – Oct 18"
    public var weekLabel: String
    public var supply: SupplyStripModel?
    public var groups: [BudgetGroupModel]
    /// The empty state when the view has no envelopes at all.
    public var emptyText: String?
    public var moves: [MoveRowModel]
    /// "No moves this week."
    public var noMovesText: String?
    public var columnHeads: [String]
    /// The freshness poll pauses while a cell is being edited or the pull
    /// menu is open, so a poll cannot yank the UI away.
    public var pausesPolling: Bool

    private var titles: [String: String]
    private var visible: [BudgetEnvelope]

    public init(
        weekStart: String,
        envelopes: [BudgetEnvelope],
        supply: SupplyPayload?,
        moves: [EnvelopeMove] = [],
        meta: ProjectMeta,
        view: CategoryView,
        editingKey: String? = nil,
        pullOpenKey: String? = nil
    ) {
        self.weekStart = weekStart
        weekLabel = Format.weekRange(weekStart)
        self.supply = supply.map(SupplyStripModel.init)
        let visible = Envelopes.filter(envelopes, view: view, meta: meta)
        self.visible = visible
        groups = Envelopes.group(visible, meta: meta).map { group in
            BudgetGroupModel(category: group.category, rows: group.rows.map { BudgetRowModel(row: $0, meta: meta, visible: visible) })
        }
        emptyText = groups.isEmpty ? Copy.Budget.empty : nil
        columnHeads = [Copy.Budget.columnAssigned, Copy.Budget.columnActivity, Copy.Budget.columnAvailable]
        pausesPolling = editingKey != nil || pullOpenKey != nil

        // Names come from every envelope, not only the visible ones.
        var titles: [String: String] = [:]
        for e in envelopes { titles[Envelopes.key(e)] = e.title }
        self.titles = titles
        self.moves = []
        noMovesText = moves.isEmpty ? Copy.Budget.noMoves : nil
        self.moves = moves.map { m in
            MoveRowModel(
                move: m,
                id: m.id,
                minutes: Format.hours(m.minutes),
                path: "\(sideName(m.fromType, m.fromID)) \(Copy.Budget.movesArrow) \(sideName(m.toType, m.toID))",
                note: (m.note ?? "").isEmpty ? nil : m.note
            )
        }
    }

    /// `sideName`: the envelope's title, "Unassigned" for the supply side,
    /// "<type> <id>" for an envelope no longer in the payload.
    public func sideName(_ type: EnvelopeType?, _ id: String?) -> String {
        guard let type, let id else { return Copy.Budget.unassigned }
        return titles["\(type.rawValue):\(id)"] ?? "\(type.rawValue) \(id)"
    }

    /// `undoMove`: the reverse pull, with a toast naming the original direction.
    public func undo(_ move: EnvelopeMove) -> Mutation {
        BudgetFlows.undo(move, fromName: sideName(move.fromType, move.fromID), toName: sideName(move.toType, move.toID))
    }
}

/// The inline assign editor (`AssignInput`): hours in, decimals fine.
public enum AssignInput {
    public enum Outcome: Sendable, Hashable {
        /// Enter or blur with a valid number: assign these minutes.
        case commit(minutes: Int)
        /// Not a number, or negative: close the editor, send nothing.
        case cancel
    }

    /// `Number(value)` then `Math.round(hours * 60)`. An empty field is 0, as in JS.
    public static func parse(_ text: String) -> Outcome {
        guard let hours = number(text), hours.isFinite, hours >= 0 else { return .cancel }
        return .commit(minutes: Int(JSNumber.round(hours * 60)))
    }

    /// The hours a field's text means, nil when it is not a number.
    ///
    /// The SPA's `<input type="number">` never hands over "7,5": the
    /// browser normalises it. A plain text field does, on every Mac whose
    /// region writes decimals with a comma, so a lone comma is read as
    /// the decimal separator. Everything else is `Number(value)`.
    public static func number(_ text: String) -> Double? {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return 0 }
        if !trimmed.contains("."), trimmed.filter({ $0 == "," }).count == 1 {
            trimmed = trimmed.replacingOccurrences(of: ",", with: ".")
        }
        return Double(trimmed)
    }

    /// What to tell the user when the text was thrown away: nil when it
    /// parsed, or when it is a negative number (a quiet cancel, as in the SPA).
    public static func rejection(_ text: String) -> String? {
        guard number(text) == nil else { return nil }
        return Copy.Native.assignRejected(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// The field's stepper increment and floor, in hours.
    public static let step = 0.25
    public static let minimum = 0.0
}

public enum BudgetFlows {
    /// `commitAssign`: assign minutes to an envelope for the week.
    public static func assign(_ row: BudgetEnvelope, minutes: Int, week: String) -> Mutation {
        Mutation(
            call: .assignEnvelope(envelopeType: row.envelopeType, envelopeID: row.envelopeID, week: week, minutes: minutes),
            toast: .info(Copy.Toast.assigned(Format.hours(minutes), to: row.title))
        )
    }

    /// The optimistic overlay shown while the assign POST flies: the new
    /// assignment and `available = minutes - activity`. The refetch that
    /// follows is authoritative.
    public static func applyAssign(_ envelopes: [BudgetEnvelope], row: BudgetEnvelope, minutes: Int) -> [BudgetEnvelope] {
        let key = Envelopes.key(row)
        return envelopes.map { e in
            guard Envelopes.key(e) == key else { return e }
            var out = e
            out.assigned = minutes
            out.available = minutes - Envelopes.activity(e)
            return out
        }
    }

    private static func ref(_ e: BudgetEnvelope?) -> EnvelopeRef? {
        e.map { EnvelopeRef(type: $0.envelopeType, id: $0.envelopeID) }
    }

    /// `runPull`: move minutes between envelopes; nil is unassigned supply.
    /// Undo is the reverse pull, noted "undo".
    public static func pull(from: BudgetEnvelope?, to: BudgetEnvelope?, minutes: Int, note: String, week: String) -> Mutation {
        Mutation(
            call: .pullEnvelope(week: week, from: ref(from), to: ref(to), minutes: minutes, note: note),
            toast: .info(
                Copy.Toast.covered(Format.hours(minutes), from: from?.title ?? Copy.Budget.unassigned, to: to?.title ?? Copy.Budget.unassigned),
                undo: .pullEnvelope(week: week, from: ref(to), to: ref(from), minutes: minutes, note: Copy.Budget.undoNote)
            )
        )
    }

    /// A click in the "Cover from…" menu: cover `target`'s overage from `source`.
    public static func cover(_ target: BudgetRowModel, from source: PullSourceModel, week: String) -> Mutation {
        pull(from: source.source, to: target.row, minutes: source.minutes, note: Copy.Budget.coverNote(target.row.title), week: week)
    }

    /// `undoMove`: the reverse of a recorded move. A side missing its type or id is unassigned supply.
    public static func undo(_ move: EnvelopeMove, fromName: String, toName: String) -> Mutation {
        func side(_ type: EnvelopeType?, _ id: String?) -> EnvelopeRef? {
            guard let type, let id, !id.isEmpty, !type.rawValue.isEmpty else { return nil }
            return EnvelopeRef(type: type, id: id)
        }
        return Mutation(
            call: .pullEnvelope(
                week: move.weekStart,
                from: side(move.toType, move.toID),
                to: side(move.fromType, move.fromID),
                minutes: move.minutes,
                note: Copy.Budget.undoNote
            ),
            toast: .info(Copy.Toast.undid(Format.hours(move.minutes), from: fromName, to: toName))
        )
    }
}
