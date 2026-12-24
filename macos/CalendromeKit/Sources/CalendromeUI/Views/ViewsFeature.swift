// The Views directory's hook into the app: commands and snapshot entries
// for the secondary views. Owner: the views agent.

import SwiftUI
import CalendromeKit

@MainActor
public enum ViewsFeature {
    /// Register view commands here (`context.commands.register`).
    public static func register(in context: AppContext) {}

    public static var snapshots: [SnapshotEntry] {
        [
            SnapshotEntry(name: "compact", summary: "The compact week grid alone") { _ in CompactGridView() },
            SnapshotEntry(name: "tasks", summary: "The tasks page alone", route: .tasks) { _ in TasksPageView() },
            SnapshotEntry(name: "budget", summary: "The budget view alone", route: .budget) { _ in BudgetView() },
            SnapshotEntry(name: "insights", summary: "The insights view alone", route: .insights) { _ in InsightsView() },
            SnapshotEntry(name: "wrapped", summary: "The wrapped view alone", route: .wrapped) { _ in WrappedView() },
        ]
    }
}
