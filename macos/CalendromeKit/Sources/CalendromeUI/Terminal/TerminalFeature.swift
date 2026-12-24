// The Terminal directory's hook into the app. Owner: the terminal agent.

import SwiftUI
import SwiftTerm
import CalendromeKit

@MainActor
public enum TerminalFeature {
    /// The SwiftTerm view the pane hosts: here so the dependency is
    /// linked and proven to build before the real pane exists.
    public static let engine: LocalProcessTerminalView.Type = LocalProcessTerminalView.self

    /// Install the real bridge here:
    ///
    ///     let pending = context.terminal as? PendingTerminalBridge
    ///     context.terminal = MyBridge(endpoint: context.endpoint, layout: context.layout)
    ///     pending?.drain()   // replay what was asked before the pane existed
    ///
    /// and register the terminal's commands (new session, clear, …).
    public static func register(in context: AppContext) {}

    public static var snapshots: [SnapshotEntry] {
        [
            SnapshotEntry(name: "terminal", summary: "The terminal pane alone", size: CGSize(width: 520, height: 700)) { _ in
                TerminalPaneView()
            },
        ]
    }
}
