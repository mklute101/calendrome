// The Terminal directory's hook into the app: installs the bridge,
// registers the terminal's commands and lists its snapshots.

import SwiftUI
import SwiftTerm
import CalendromeKit

@MainActor
public enum TerminalFeature {
    /// `CALENDROME_TERMINAL_AUTORUN=<shell line>` starts one session
    /// running that line at launch, sandboxed or not: how a scripted
    /// launch shows a real pty at work.
    public static let autorunKey = "CALENDROME_TERMINAL_AUTORUN"

    public static func register(in context: AppContext) {
        let pending = context.terminal as? PendingTerminalBridge
        let bridge = SwiftTermBridge(context: context)
        context.terminal = bridge
        for request in pending?.drain() ?? [] { bridge.replay(request) }
        TerminalCommands.register(bridge, in: context)
        // The terminal owns its keys like any text field: a menu shortcut
        // on an editing chord goes to the shell, not to the week.
        CommandKeyRouting.isExtraTextInput = { $0 is TerminalView }
        if let line = context.options.environment[autorunKey], !line.trimmingCharacters(in: .whitespaces).isEmpty {
            bridge.run(command: line, forceLive: true)
        }
    }

    public static var snapshots: [SnapshotEntry] { TerminalSnapshots.entries }
}

@MainActor
enum TerminalCommands {
    static func register(_ bridge: SwiftTermBridge, in context: AppContext) {
        let hasTab: @MainActor () -> Bool = { [weak bridge] in bridge?.activeSession != nil }
        var list: [AppCommand] = []

        // The planner's skills. `terminal.planWeek` and `terminal.today`
        // replace Core's placeholders of the same id.
        for (index, quick) in ClaudeQuickLaunch.allCases.enumerated() {
            list.append(AppCommand(
                id: quick.commandID, title: quick.title, subtitle: quick.subtitle, symbol: quick.symbol,
                group: .terminal, order: index, shortcut: shortcut(quick),
                action: { [weak bridge] in bridge?.launch(quick) }
            ))
        }
        list += [
            AppCommand(
                id: "terminal.askWeek", title: TerminalCopy.askWeek,
                subtitle: "Hand the week on screen to Claude with a question", symbol: "sparkle",
                group: .terminal, order: 10,
                action: { [weak bridge] in bridge?.ask(about: .week) }
            ),
            AppCommand(
                id: "terminal.askToday", title: TerminalCopy.askToday,
                subtitle: "Hand today to Claude with a question", symbol: "sparkle",
                group: .terminal, order: 11,
                action: { [weak bridge, weak context] in
                    guard let context else { return }
                    bridge?.ask(about: .day(context.clock.today))
                }
            ),

            // Tabs
            AppCommand(
                id: "terminal.new", title: TerminalCopy.newClaude, subtitle: "A new Claude Code tab", symbol: "sparkle",
                group: .terminal, order: 200, shortcut: KeyboardShortcut("t", modifiers: [.command, .control]),
                action: { [weak bridge] in bridge?.newClaudeSession() }
            ),
            AppCommand(
                id: "terminal.newShell", title: TerminalCopy.newShell, subtitle: "A new login shell tab", symbol: "terminal",
                group: .terminal, order: 201, shortcut: KeyboardShortcut("t", modifiers: [.command, .control, .shift]),
                action: { [weak bridge] in bridge?.newShellSession() }
            ),
            AppCommand(
                id: "terminal.continue", title: TerminalCopy.continueLast,
                subtitle: "claude --continue in the working directory", symbol: "arrow.uturn.backward",
                group: .terminal, order: 202,
                action: { [weak bridge] in bridge?.newClaudeSession(resume: .latest) }
            ),
            AppCommand(
                id: "terminal.closeTab", title: TerminalCopy.closeTab, symbol: "xmark",
                group: .terminal, order: 203, shortcut: KeyboardShortcut("w", modifiers: [.command, .control]),
                isEnabled: hasTab,
                action: { [weak bridge] in
                    if let id = bridge?.activeSessionID { bridge?.requestClose(id) }
                }
            ),
            AppCommand(
                id: "terminal.renameTab", title: TerminalCopy.renameTab, symbol: "pencil",
                group: .terminal, order: 204, isEnabled: hasTab,
                action: { [weak bridge] in
                    bridge?.reveal()
                    bridge?.renamingID = bridge?.activeSessionID
                }
            ),
            AppCommand(
                id: "terminal.nextTab", title: TerminalCopy.nextTab, symbol: "chevron.right",
                group: .terminal, order: 205, shortcut: KeyboardShortcut("]", modifiers: [.command, .shift]),
                isEnabled: { [weak bridge] in (bridge?.tabs.count ?? 0) > 1 },
                action: { [weak bridge] in bridge?.selectNext() }
            ),
            AppCommand(
                id: "terminal.previousTab", title: TerminalCopy.previousTab, symbol: "chevron.left",
                group: .terminal, order: 206, shortcut: KeyboardShortcut("[", modifiers: [.command, .shift]),
                isEnabled: { [weak bridge] in (bridge?.tabs.count ?? 0) > 1 },
                action: { [weak bridge] in bridge?.selectPrevious() }
            ),

            // The active tab
            AppCommand(
                id: "terminal.find", title: TerminalCopy.find, subtitle: "Search the terminal's scrollback",
                symbol: "magnifyingglass", group: .terminal, order: 400,
                shortcut: KeyboardShortcut("f", modifiers: [.command, .shift]), isEnabled: hasTab,
                action: { [weak bridge] in bridge?.find() }
            ),
            AppCommand(
                id: "terminal.clear", title: TerminalCopy.clear, subtitle: "Drop the terminal's scrollback",
                symbol: "eraser", group: .terminal, order: 401,
                shortcut: KeyboardShortcut("k", modifiers: [.command, .shift]), isEnabled: hasTab,
                action: { [weak bridge] in bridge?.clear() }
            ),
            AppCommand(
                id: "terminal.restart", title: TerminalCopy.restart, subtitle: "End the tab's process and start it again",
                symbol: "arrow.clockwise", group: .terminal, order: 402, isEnabled: hasTab,
                action: { [weak bridge] in
                    if let id = bridge?.activeSessionID { bridge?.restart(id) }
                }
            ),
            AppCommand(
                id: "terminal.bigger", title: TerminalCopy.bigger, symbol: "textformat.size.larger",
                group: .terminal, order: 600, shortcut: KeyboardShortcut("=", modifiers: [.command, .control]),
                isEnabled: { [weak bridge] in (bridge?.settings.fontSize ?? 0) < TerminalSettings.fontSizeRange.upperBound },
                action: { [weak bridge] in bridge?.zoom(by: 1) }
            ),
            AppCommand(
                id: "terminal.smaller", title: TerminalCopy.smaller, symbol: "textformat.size.smaller",
                group: .terminal, order: 601, shortcut: KeyboardShortcut("-", modifiers: [.command, .control]),
                isEnabled: { [weak bridge] in (bridge?.settings.fontSize ?? 0) > TerminalSettings.fontSizeRange.lowerBound },
                action: { [weak bridge] in bridge?.zoom(by: -1) }
            ),
            AppCommand(
                id: "terminal.actualSize", title: TerminalCopy.actualSize, symbol: "textformat.size",
                group: .terminal, order: 602, shortcut: KeyboardShortcut("0", modifiers: [.command, .control]),
                isEnabled: { [weak bridge] in bridge?.settings.fontSize != TerminalSettings.defaultFontSize },
                action: { [weak bridge] in bridge?.resetZoom() }
            ),

            // The pane
            AppCommand(
                id: "terminal.detach", title: TerminalCopy.popOut, subtitle: "Pop the terminal out, or dock it again",
                symbol: "macwindow.on.rectangle", group: .terminal, order: 800,
                shortcut: KeyboardShortcut("j", modifiers: [.command, .shift]),
                isOn: { [weak bridge] in bridge?.isDetached ?? false },
                action: { [weak bridge] in
                    guard let bridge else { return }
                    if bridge.isDetached { bridge.attach() } else { bridge.detach() }
                }
            ),
            AppCommand(
                id: "terminal.settings", title: TerminalCopy.settings,
                subtitle: "Working directory, command, font, scrollback", symbol: "gearshape",
                group: .terminal, order: 801,
                action: { [weak bridge] in
                    bridge?.reveal()
                    bridge?.settingsPresented = true
                }
            ),

            // Core's Cmd-J, now aware of the pop-out window.
            AppCommand(
                id: "view.terminal", title: "Terminal", subtitle: "Show or hide the Claude Code terminal",
                symbol: "terminal", group: .view, order: 102,
                shortcut: KeyboardShortcut("j", modifiers: .command),
                isOn: { [weak bridge] in bridge?.isVisible ?? false },
                action: { [weak bridge] in bridge?.toggleVisibility() }
            ),
        ]
        context.commands.register(list)
    }

    private static func shortcut(_ quick: ClaudeQuickLaunch) -> KeyboardShortcut? {
        switch quick {
        case .planWeek: KeyboardShortcut("p", modifiers: [.command, .shift])
        case .blockTime: KeyboardShortcut("b", modifiers: [.command, .shift])
        case .today, .status: nil
        }
    }
}
