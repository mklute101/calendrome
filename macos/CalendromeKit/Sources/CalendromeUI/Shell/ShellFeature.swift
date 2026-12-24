// The Shell directory's hook into the app: the server supervisor, the
// menu bar item, notifications, the global hotkeys, onboarding, settings,
// the command palette, and the commands only a native app has.

import SwiftUI
import AppKit
import CalendromeKit

@MainActor
public enum ShellFeature {
    /// Installs the real `context.supervisor` and the shell's commands.
    /// The services start with the app (`ShellServices.followAppLifecycle`),
    /// and a sandboxed launch touches nothing outside its own process: no
    /// login item, no global hotkey, no posted notification.
    public static func register(in context: AppContext) {
        let services = ShellServices.of(context)
        context.supervisor = services.supervisor
        services.restoreRoute()
        services.followAppLifecycle()
        registerCommands(in: context, services: services)
    }

    /// The Dock icon's menu. The app delegate asks for it.
    public static func dockMenu(for context: AppContext) -> NSMenu {
        ShellServices.of(context).dockMenu()
    }

    // MARK: Commands

    static func registerCommands(in context: AppContext, services: ShellServices) {
        let store = context.store

        /// The quick action of one kind on the block in focus.
        func focusAction(_ kind: BlockQuickAction.Kind) -> BlockQuickAction? {
            guard let block = MenuBarModel(playing: store.nowPlaying).focus else { return nil }
            return ShellBlockActions.actions(
                for: block, week: store.todayWeek, tasks: store.tasks.value, now: context.clock.now, zone: store.zone
            ).first { $0.kind == kind || (kind == .confirm && $0.kind == .done) }
        }
        func blockCommand(_ id: String, _ title: String, _ symbol: String, _ kind: BlockQuickAction.Kind, order: Int, shortcut: KeyboardShortcut? = nil) -> AppCommand {
            AppCommand(
                id: id, title: title, subtitle: ShellCopy.Commands.currentSubtitle, symbol: symbol,
                group: .week, order: order, shortcut: shortcut,
                isEnabled: { focusAction(kind) != nil },
                action: { if let action = focusAction(kind) { Task { await store.run(action) } } }
            )
        }

        context.commands.register([
            // Week: the block the clock is in.
            blockCommand(
                "block.confirm", ShellCopy.Commands.confirmCurrent, "checkmark.circle", .confirm, order: 200,
                shortcut: KeyboardShortcut(.return, modifiers: [.command, .shift])
            ),
            blockCommand("block.complete", ShellCopy.Commands.completeCurrent, "checkmark.seal", .complete, order: 201),
            blockCommand("block.skip", ShellCopy.Commands.skipCurrent, "forward.end", .skip, order: 202),

            // File
            AppCommand(
                id: "server.reconnect", title: ShellCopy.Commands.reconnect, subtitle: ShellCopy.Commands.reconnectSubtitle,
                symbol: "bolt.horizontal", group: .file, order: 0,
                action: { [weak context] in
                    Task {
                        await context?.supervisor.ensureRunning()
                        await context?.store.refetch()
                    }
                }
            ),
            AppCommand(
                id: "server.log", title: ShellCopy.Commands.serverLog, symbol: "doc.text.magnifyingglass", group: .none,
                isEnabled: { [weak services] in services?.supervisor.didAttemptSpawn ?? false },
                action: { [weak services] in if let services { NSWorkspace.shared.open(services.supervisor.logURL) } }
            ),
            AppCommand(
                id: "link.copy", title: ShellCopy.Commands.copyLink, symbol: "link", group: .file, order: 100,
                shortcut: KeyboardShortcut("c", modifiers: [.command, .shift]),
                action: { [weak context] in
                    guard let context else { return }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(context.router.link.url.absoluteString, forType: .string)
                    context.toasts.info(ShellCopy.Commands.linkCopied)
                }
            ),

            // Terminal
            AppCommand(
                id: "terminal.onboard", title: ShellCopy.Commands.setup, subtitle: ShellCopy.Commands.setupSubtitle,
                symbol: "wand.and.sparkles", group: .terminal, order: 100,
                action: { [weak services] in services?.openClaude(prompt: ShellCopy.Onboarding.onboardPrompt) }
            ),

            // Window
            AppCommand(
                id: "window.main", title: ShellCopy.Commands.mainWindow, symbol: "macwindow", group: .window, order: 0,
                shortcut: KeyboardShortcut("0", modifiers: .command), showsInPalette: false,
                action: { [weak services] in services?.showMainWindow() }
            ),

            // Palette only
            AppCommand(
                id: "app.settings", title: ShellCopy.Commands.settings, symbol: "gearshape", group: .none,
                action: { [weak services] in services?.showSettings() }
            ),

            // Help
            AppCommand(
                id: "help.docs", title: ShellCopy.Commands.help, subtitle: ShellCopy.Commands.helpSubtitle,
                symbol: "questionmark.circle", group: .help, order: 0,
                shortcut: KeyboardShortcut("?", modifiers: .command),
                action: { [weak services] in if let services { NSWorkspace.shared.open(services.docsURL) } }
            ),
            AppCommand(
                id: "help.onboarding", title: ShellCopy.Commands.onboarding, subtitle: ShellCopy.Commands.onboardingSubtitle,
                symbol: "hand.wave", group: .help, order: 1,
                action: { [weak services] in services?.replayOnboarding() }
            ),
            AppCommand(
                id: "help.repository", title: ShellCopy.Commands.repository, symbol: "chevron.left.forwardslash.chevron.right",
                group: .help, order: 100,
                action: { NSWorkspace.shared.open(ShellCopy.repositoryURL) }
            ),
            AppCommand(
                id: "help.issue", title: ShellCopy.Commands.issue, symbol: "exclamationmark.bubble", group: .help, order: 101,
                action: { NSWorkspace.shared.open(ShellCopy.issuesURL) }
            ),
        ])
    }
}
