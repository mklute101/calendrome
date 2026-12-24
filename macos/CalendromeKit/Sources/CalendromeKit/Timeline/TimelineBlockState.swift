// Port of the block-stripe half of src/gui/app/lib/envelope-state.ts
// (EnvState, STATE_LABEL, rowState, buildStateLookup, blockState). The
// rail's grouping and filtering in that file are not timeline logic.

import Foundation

/// The state a block's stripe is coloured by: the envelope it credits.
public enum TimelineBlockState: String, Sendable, Hashable, CaseIterable {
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

    /// The theme.css custom property: `--st-<state>`.
    public var cssToken: String { "--st-\(rawValue)" }

    /// envelope-state.ts `STATE_LABEL`.
    public var label: String {
        switch self {
        case .neutral: "no cap"
        case .onTrack: "on track"
        case .underfunded: "underfunded"
        case .overspent: "overspent"
        case .snoozed: "snoozed"
        case .done: "done"
        }
    }

    /// theme.css values of `--st-<state>`: (light, dark).
    public var hex: (light: String, dark: String) {
        switch self {
        case .neutral: ("#8b929c", "#6f7783")
        case .onTrack: ("#5c6b7a", "#8a98a8")
        case .underfunded: ("#c08a2e", "#d9a441")
        case .overspent: ("#b4462f", "#e0674f")
        case .snoozed: ("#a9afb8", "#5d636c")
        case .done: ("#4f8a6b", "#5fa97e")
        }
    }

    /// envelope-state.ts `rowState`: an uncapped project reads neutral,
    /// not on track. A funding value this build does not know is neutral.
    public init(row: BudgetEnvelope?) {
        guard let row else {
            self = .neutral
            return
        }
        switch row.funding {
        case .onTrack: self = row.assigned == nil ? .neutral : .onTrack
        case .overspent: self = .overspent
        case .underfunded: self = .underfunded
        case .snoozed: self = .snoozed
        case .unknown: self = .neutral
        }
    }
}

/// envelope-state.ts `StateLookup`, over `WeekPayload.envelopes`.
public struct TimelineStateLookup: Sendable, Hashable {
    private var rows: [String: BudgetEnvelope] = [:]

    public init(envelopes: [BudgetEnvelope] = []) {
        for e in envelopes { rows["\(e.envelopeType.rawValue):\(e.envelopeID)"] = e }
    }

    public func row(_ type: EnvelopeType, _ id: String) -> BudgetEnvelope? {
        rows["\(type.rawValue):\(id)"]
    }

    public func state(_ type: EnvelopeType, _ id: String?) -> TimelineBlockState {
        guard let id else { return .neutral }
        return TimelineBlockState(row: row(type, id))
    }

    public func state(_ type: EnvelopeType, _ id: Int?) -> TimelineBlockState {
        state(type, id.map(String.init))
    }

    /// envelope-state.ts `blockState` for a placement: a goal block credits
    /// its goal, anything else its project cap.
    public func placementState(projectID: String?, goalID: Int?) -> TimelineBlockState {
        goalID != nil ? state(.goal, goalID) : state(.project, projectID)
    }

    /// A completed habit is `done`; otherwise the habit's own envelope.
    public func habitState(habitID: Int, complete: Bool) -> TimelineBlockState {
        complete ? .done : state(.habit, habitID)
    }
}
