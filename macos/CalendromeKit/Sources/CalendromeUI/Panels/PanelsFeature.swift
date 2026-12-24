// The Panels directory's hook into the app: commands and snapshot entries.
// Owner: the panels agent. Core calls `register` once per AppContext.

import SwiftUI
import CalendromeKit

@MainActor
public enum PanelsFeature {
    /// Register panel commands here (`context.commands.register`).
    public static func register(in context: AppContext) {}

    public static var snapshots: [SnapshotEntry] {
        [
            SnapshotEntry(name: "task-panel", summary: "The task panel alone", size: CGSize(width: 340, height: 800)) { _ in
                TaskPanelView()
            },
            SnapshotEntry(name: "envelope-rail", summary: "The envelope rail alone", size: CGSize(width: 232, height: 800)) { _ in
                EnvelopeRailView()
            },
            SnapshotEntry(name: "week-plan-bar", summary: "The week plan bar alone", size: CGSize(width: 900, height: 120)) { _ in
                WeekPlanBarView()
            },
        ]
    }
}
