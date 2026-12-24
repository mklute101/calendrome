// Port of src/gui/app/lib/envelope-state.ts.
//
// Colour encodes the state of the envelope a block credits, never the
// project. State comes from the same getEnvelopes rows the budget view
// renders, so the grid, the rail and the budget view cannot disagree.

import Foundation

/// `EnvState`
public enum EnvState: String, Sendable, Hashable, CaseIterable {
    /// Uncapped project, meeting, no envelope at all.
    case neutral
    case onTrack = "on_track"
    /// A floor (goal/habit) whose week's ask is uncovered.
    case underfunded
    /// A cap (project) whose activity exceeds the assignment.
    case overspent
    case snoozed
    /// Confirmed time: already happened.
    case done

    /// `STATE_LABEL`
    public var label: String {
        switch self {
        case .neutral: Copy.State.neutral
        case .onTrack: Copy.State.onTrack
        case .underfunded: Copy.State.underfunded
        case .overspent: Copy.State.overspent
        case .snoozed: Copy.State.snoozed
        case .done: Copy.State.done
        }
    }

    /// The `--st-<state>` token the `.st-<state>` class selects.
    public var colorToken: ColorToken {
        switch self {
        case .neutral: .stNeutral
        case .onTrack: .stOnTrack
        case .underfunded: .stUnderfunded
        case .overspent: .stOverspent
        case .snoozed: .stSnoozed
        case .done: .stDone
        }
    }

    /// `rowState`: one envelope row's state. An uncapped project reads
    /// neutral, not on track; an unknown funding value reads neutral.
    public init(row: BudgetEnvelope?) {
        guard let row else { self = .neutral; return }
        if row.funding == .onTrack, row.assigned == nil { self = .neutral; return }
        self = EnvState(rawValue: row.funding.rawValue) ?? .neutral
    }
}

/// How a block's state stripe is drawn (`border-left-style` in styles.css).
public enum StripeStyle: String, Sendable, Hashable {
    /// A task placement or a logged entry.
    case solid
    /// Meetings: a 4px double rule.
    case double
    /// Habits.
    case dotted
    /// Goal blocks and deadlines.
    case dashed
}

/// What a timeline or compact-grid block is, for `blockState`.
public enum BlockKind: Sendable, Hashable {
    case placement(projectID: String?, goalID: Int?)
    case habit(habitID: Int, complete: Bool)
    case meeting
    case logged
}

/// `StateLookup` / `buildStateLookup`
public struct EnvelopeStateLookup: Sendable, Hashable {
    private var rows: [String: BudgetEnvelope]

    public init(_ envelopes: [BudgetEnvelope]? = nil) {
        var rows: [String: BudgetEnvelope] = [:]
        for e in envelopes ?? [] { rows["\(e.envelopeType.rawValue):\(e.envelopeID)"] = e }
        self.rows = rows
    }

    public func row(_ type: EnvelopeType, _ id: String) -> BudgetEnvelope? {
        rows["\(type.rawValue):\(id)"]
    }

    public func row(_ type: EnvelopeType, _ id: Int) -> BudgetEnvelope? {
        row(type, String(id))
    }

    public func state(_ type: EnvelopeType, _ id: String?) -> EnvState {
        guard let id else { return .neutral }
        return EnvState(row: row(type, id))
    }

    public func state(_ type: EnvelopeType, _ id: Int?) -> EnvState {
        state(type, id.map(String.init))
    }

    /// `blockState`: confirmed time is done regardless of envelope; a goal
    /// block credits its goal; a habit instance its habit; a task placement
    /// its project cap. Meetings carry no envelope.
    public func blockState(_ block: BlockKind) -> EnvState {
        switch block {
        case .logged:
            .done
        case .meeting:
            .neutral
        case let .habit(habitID, complete):
            complete ? .done : state(.habit, habitID)
        case let .placement(projectID, goalID):
            goalID != nil ? state(.goal, goalID) : state(.project, projectID)
        }
    }
}

/// `EnvelopeGroup`
public struct EnvelopeGroup: Sendable, Hashable, Identifiable {
    public var category: String
    public var rows: [BudgetEnvelope]
    public var id: String { category }
}

public enum Envelopes {
    /// `localeCompare` for the ids, names and titles the SPA sorts: the
    /// locale's collation at full strength, so strings that differ only
    /// by case or accent still order ("b" before "B", "resume" before
    /// "résumé") instead of tying and falling back to input order.
    static func localeCompare(_ a: String, _ b: String) -> ComparisonResult {
        a.compare(b, options: [], range: nil, locale: Locale(identifier: "en_US"))
    }

    private static func typeOrder(_ type: EnvelopeType) -> Int {
        switch type {
        case .project: 0
        case .goal: 1
        case .habit: 2
        default: 3
        }
    }

    /// `groupEnvelopes`: category groups, work first then alphabetical;
    /// inside a group rows sort by project, the project envelope leading
    /// its goals and habits. Shared by the rail and the budget view.
    public static func group(_ rows: [BudgetEnvelope], meta: ProjectMeta) -> [EnvelopeGroup] {
        var order: [String] = []
        var byCategory: [String: [BudgetEnvelope]] = [:]
        for e in rows {
            let category = meta.category(of: e.projectID)
            if byCategory[category] == nil { order.append(category) }
            byCategory[category, default: []].append(e)
        }
        let categories = order.enumerated().sorted { a, b in
            let aw = a.element != "work", bw = b.element != "work"
            if aw != bw { return !aw }
            let c = localeCompare(a.element, b.element)
            return c == .orderedSame ? a.offset < b.offset : c == .orderedAscending
        }
        return categories.map { item in
            let list = (byCategory[item.element] ?? []).enumerated().sorted { a, b in
                let p = localeCompare(a.element.projectID, b.element.projectID)
                if p != .orderedSame { return p == .orderedAscending }
                let ta = typeOrder(a.element.envelopeType), tb = typeOrder(b.element.envelopeType)
                if ta != tb { return ta < tb }
                let t = localeCompare(a.element.title, b.element.title)
                return t == .orderedSame ? a.offset < b.offset : t == .orderedAscending
            }
            return EnvelopeGroup(category: item.element, rows: list.map(\.element))
        }
    }

    /// `filterEnvelopes`: envelopes under the active category view.
    public static func filter(_ rows: [BudgetEnvelope], view: CategoryView, meta: ProjectMeta) -> [BudgetEnvelope] {
        if view.isAll { return rows }
        return rows.filter { meta.category(of: $0.projectID) == view.id }
    }

    /// `keyOf`: "<type>:<id>".
    public static func key(_ e: BudgetEnvelope) -> String {
        "\(e.envelopeType.rawValue):\(e.envelopeID)"
    }

    /// confirmed + scheduled.
    public static func activity(_ e: BudgetEnvelope) -> Int {
        e.activity.confirmedMinutes + e.activity.scheduledMinutes
    }
}
