// The Shell directory's hook into the app: the server supervisor, the
// menu bar item, notifications, the global hotkey, onboarding, settings,
// the command palette. Owner: the shell agent.

import SwiftUI
import CalendromeKit

@MainActor
public enum ShellFeature {
    /// Install the real `context.supervisor`, the notification scheduler
    /// and the global hotkey here, and register the shell's commands.
    /// Honour `context.options.isSandboxed`: no login item, no global
    /// hotkey and no posted notifications on such a launch.
    public static func register(in context: AppContext) {}

    public static var snapshots: [SnapshotEntry] {
        [
            SnapshotEntry(name: "menu-bar", summary: "The menu bar extra's content", size: CGSize(width: 320, height: 240)) { _ in
                MenuBarContentView()
            },
            SnapshotEntry(name: "settings", summary: "The Settings scene", size: CGSize(width: 520, height: 420)) { _ in
                SettingsView()
            },
            SnapshotEntry(name: "onboarding", summary: "First-run onboarding", size: CGSize(width: 640, height: 480)) { _ in
                OnboardingView()
            },
            SnapshotEntry(name: "command-palette", summary: "The command palette", size: CGSize(width: 640, height: 420)) { _ in
                CommandPaletteView()
            },
        ]
    }
}
