// No React source: the terminal pane's states for `calendrome-snap`.
// No process runs: tabs show a canned transcript.

import SwiftUI
import CalendromeKit

@MainActor
enum TerminalSnapshots {
    static let paneSize = CGSize(width: 520, height: 700)

    static var entries: [SnapshotEntry] {
        [
            SnapshotEntry(name: "terminal", summary: "The terminal pane with no session: quick launches", size: paneSize) { _ in
                TerminalPaneView()
            },
            SnapshotEntry(
                name: "terminal/tabs", summary: "Three tabs: Claude planning the week, a shell, a renamed tab (hovered)",
                size: paneSize,
                prepare: { context in
                    guard let pane = context.terminalPane else { return }
                    pane.addPreview(kind: .claude, transcript: claudeTranscript)
                    let shell = pane.addPreview(kind: .shell, transcript: shellTranscript, activate: false)
                    pane.addPreview(kind: .claude, title: "Friday wrap-up", transcript: "", activate: false)
                    pane.hoveredTabID = shell.id
                }
            ) { _ in TerminalPaneView() },
            SnapshotEntry(
                name: "terminal/exited", summary: "A process that exited with a status: the restart banner",
                size: paneSize,
                prepare: { context in
                    guard let pane = context.terminalPane else { return }
                    pane.addPreview(kind: .claude, transcript: claudeTranscript, activate: false)
                    pane.addPreview(kind: .command, title: "npm test", transcript: failedTranscript, state: .exited(1))
                }
            ) { _ in TerminalPaneView() },
            SnapshotEntry(
                name: "terminal/finished", summary: "A process that finished cleanly",
                size: paneSize,
                prepare: { context in
                    context.terminalPane?.addPreview(kind: .shell, transcript: shellTranscript, state: .exited(0))
                }
            ) { _ in TerminalPaneView() },
            SnapshotEntry(
                name: "terminal/ask", summary: "Ask Claude about a task: the composer names the item",
                size: paneSize,
                prepare: { context in
                    context.terminalPane?.addPreview(kind: .claude, transcript: claudeTranscript)
                },
                afterLayout: { context in
                    guard let task = context.store.tasks.value?.first else { return }
                    context.askClaude(about: .task(task))
                    context.terminalPane?.composer?.text = "Move this to Thursday morning"
                }
            ) { _ in TerminalPaneView() },
            SnapshotEntry(
                name: "terminal/block-time", summary: "Block time…: one sentence for /calendrome:block",
                size: paneSize,
                afterLayout: { context in context.terminalPane?.launch(.blockTime) }
            ) { _ in TerminalPaneView() },
            SnapshotEntry(
                name: "terminal/not-started", summary: "A Claude tab a sandboxed launch did not start",
                size: paneSize,
                afterLayout: { context in context.terminalPane?.launch(.planWeek) }
            ) { _ in TerminalPaneView() },
            SnapshotEntry(
                name: "terminal/rename", summary: "A tab being renamed",
                size: paneSize,
                prepare: { context in
                    guard let pane = context.terminalPane else { return }
                    let first = pane.addPreview(kind: .claude, transcript: claudeTranscript)
                    pane.addPreview(kind: .shell, transcript: shellTranscript, activate: false)
                    pane.renamingID = first.id
                }
            ) { _ in TerminalPaneView() },
            SnapshotEntry(
                name: "terminal/detached", summary: "The docked slot while the terminal is in its own window",
                size: paneSize,
                prepare: { context in context.terminalPane?.setDetachedForPreview(true) }
            ) { _ in TerminalPaneView() },
            SnapshotEntry(
                name: "terminal/window", summary: "The pop-out window's content: tabs beside the window buttons",
                size: CGSize(width: 820, height: 560),
                prepare: { context in
                    guard let pane = context.terminalPane else { return }
                    pane.addPreview(kind: .claude, transcript: claudeTranscript)
                    pane.addPreview(kind: .shell, transcript: shellTranscript, activate: false)
                }
            ) { _ in TerminalPaneView(detached: true) },
            SnapshotEntry(
                name: "terminal/settings", summary: "Terminal settings: directory, command, sessions, appearance",
                size: CGSize(width: 440, height: 520),
                prepare: { context in context.terminalPane?.setCommandStatusForPreview(.found("/opt/homebrew/bin/claude")) }
            ) { _ in TerminalSettingsView() },
            SnapshotEntry(
                name: "window/terminal", summary: "The main window with Claude beside the week",
                size: CoreSnapshots.windowSize, chrome: true,
                prepare: { context in
                    guard let pane = context.terminalPane else { return }
                    pane.addPreview(kind: .claude, transcript: claudeTranscript)
                    pane.addPreview(kind: .shell, transcript: shellTranscript, activate: false)
                    context.layout.terminalVisible = true
                }
            ) { _ in MainWindowView() },
        ]
    }

    // MARK: Canned output (fictional)

    private static let esc = "\u{1b}["
    private static func sgr(_ code: String, _ text: String) -> String { "\(esc)\(code)m\(text)\(esc)0m" }
    private static func lines(_ rows: [String]) -> String { rows.joined(separator: "\r\n") + "\r\n" }

    /// A planning session, in the shape Claude Code prints one.
    static let claudeTranscript = lines([
        sgr("38;5;4", "╭──────────────────────────────────────────────╮"),
        sgr("38;5;4", "│") + sgr("1", " ✻ Claude Code") + "                                " + sgr("38;5;4", "│"),
        sgr("38;5;4", "│") + sgr("2", "   ~/planning") + "                                 " + sgr("38;5;4", "│"),
        sgr("38;5;4", "╰──────────────────────────────────────────────╯"),
        "",
        sgr("2", "> ") + "/calendrome:week",
        "",
        sgr("32", "⏺") + " " + sgr("1", "calendrome - get_envelopes") + sgr("2", " (week_start: \"2026-10-12\")"),
        sgr("2", "  ⎿  9 envelopes, 2 underfunded"),
        sgr("32", "⏺") + " " + sgr("1", "calendrome - list_tasks") + sgr("2", " (status: \"active\")"),
        sgr("2", "  ⎿  14 tasks"),
        "",
        sgr("35", "⏺") + " Here is where the week stands:",
        "",
        "  " + sgr("1", "ACME") + "     14.0h of 20h   " + sgr("33", "4.5h still unplaced"),
        "  " + sgr("1", "GLBX") + "      6.0h of 6h    " + sgr("32", "funded"),
        "  " + sgr("1", "Spanish") + "   1.0h of 3h    " + sgr("31", "2h short"),
        "",
        "  Thursday afternoon is open from 1:00 to 4:30. I can",
        "  place " + sgr("36", "ACME-212 Fix the export") + " there and move",
        "  Spanish to Saturday morning.",
        "",
        sgr("2", "  Docs: ") + sgr("4;34", "https://example.com/calendrome/week"),
        "",
        sgr("1", "  Place both?") + sgr("2", " (the week beside this updates as I go)"),
        "",
        sgr("2", "> ") + sgr("7", " "),
    ])

    static let shellTranscript = lines([
        sgr("32", "planner") + sgr("2", " ~/planning ") + "% git status --short",
        sgr("31", " M") + " notes/2026-10-12.md",
        sgr("32", "planner") + sgr("2", " ~/planning ") + "% ls",
        sgr("34", "archive") + "   " + sgr("34", "notes") + "   README.md",
        sgr("32", "planner") + sgr("2", " ~/planning ") + "% ",
    ])

    static let failedTranscript = lines([
        "> planner@1.4.0 test",
        "> vitest run",
        "",
        sgr("32", " ✓") + " tests/week.test.ts " + sgr("2", "(12 tests)"),
        sgr("31", " ✗") + " tests/budget.test.ts " + sgr("2", "(1 failed)"),
        "",
        sgr("1;31", " FAIL ") + " budget > rolls over at local midnight",
        sgr("2", "   expected 180, received 120"),
        "",
        sgr("31", " Tests  1 failed") + " | 26 passed",
    ])
}
