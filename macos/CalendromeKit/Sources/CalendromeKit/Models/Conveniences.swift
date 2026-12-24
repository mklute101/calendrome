// Typed accessors over the wire shapes in src/gui/app/types.ts: SQLite 0/1
// flags as Bools, mode-keyed records, stable identities. No new semantics.

import Foundation

extension BudgetEnvelope: Identifiable {
    /// `<type>:<id>`: envelope ids are only unique within a type.
    public var id: String { "\(envelopeType.rawValue):\(envelopeID)" }

    public var ref: EnvelopeRef { EnvelopeRef(type: envelopeType, id: envelopeID) }
}

extension KeptEnvelopeSummary: Identifiable {
    public var id: String { "\(envelopeType.rawValue):\(envelopeID)" }
}

extension WeekPayload {
    /// The agent lane, empty when the server predates it.
    public var agentLaneItems: [AgentLaneItem] { agentLane ?? [] }
}

extension WeekPlanPayload {
    /// The configured factor for a mode (`factors` is keyed by raw value).
    public func factor(for mode: WeekMode) -> Double? { factors[mode.rawValue] }
}

extension WrappedWeeksKept {
    public func tally(for mode: WeekMode) -> WrappedModeTally? { byMode[mode.rawValue] }
}

extension TaskItem {
    /// An agent's task; false for the human's and on a pre-#36 server.
    public var isAgentTask: Bool { actor == .agent }
}

extension Project {
    public var isBillable: Bool { billable == 1 }
}

extension CalendarEvent {
    public var isMeetingEvent: Bool { isMeeting != 0 }
}

extension TimeEntryRow {
    public var isMeetingEntry: Bool { isMeeting != 0 }
}

extension AvailabilityOverride {
    /// True for an `open_time` override, false for a `block_time` one.
    public var isOpen: Bool { available != 0 }
}

extension WeekIntent {
    public var isSnoozed: Bool { snoozed != 0 }
}

extension Goal {
    public var isActive: Bool { active != 0 }
}

extension SupplyPayload {
    /// One category's supply minutes, nil when the split is absent.
    public func supplyMinutes(forCategory id: String) -> Int? {
        byCategory?.first { $0.categoryID == id }?.supplyMinutes
    }
}
