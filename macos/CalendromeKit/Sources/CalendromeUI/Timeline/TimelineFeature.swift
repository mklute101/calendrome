// The Timeline directory's hook into the app: commands and snapshot entries.
// Owner: the timeline agent. Core calls `register` once per AppContext.

import SwiftUI
import CalendromeKit

@MainActor
public enum TimelineFeature {
    /// Register timeline commands here (`context.commands.register`).
    public static func register(in context: AppContext) {}

    /// Snapshot entries for `calendrome-snap`. Add one per state worth
    /// looking at: mid-drag ghost, hover actions, picker open, now-line.
    public static var snapshots: [SnapshotEntry] {
        [
            SnapshotEntry(
                name: "timeline", summary: "The week timeline alone, demo week",
                size: CGSize(width: 1100, height: 980)
            ) { _ in WeekTimelineView() },
        ]
    }
}
