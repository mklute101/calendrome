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
        registerDeveloperCommands(in: context, services: services)
        services.reports.onDeveloperModeChange = { [weak context, weak services] _ in
            if let context, let services { registerDeveloperCommands(in: context, services: services) }
        }
        registerScriptSteps()
    }

    // MARK: Automation

    /// `--script` steps for what only the Shell has:
    ///
    ///     onboarding <next|back|skip|show>
    ///     database <fresh|running|use <path>>     the database step's choice
    ///     server <retry|restart|adopt|choose <path>>
    ///     claude <refresh|connect|replace|disconnect>
    ///     report <open|close|capture [note…]>     capture needs developer mode
    ///     developer <on|off>
    ///     expect developer|reports|report-sheet <value>
    ///     expect onboarding-step|server|server-db|configured-db|mismatch|owned|claude-mcp|claude-db|claude-plugin|claude-results <value>
    static func registerScriptSteps() {
        typealias Failure = AppScript.Failure
        AppScript.extraSteps["onboarding"] = { context, args in
            let model = ShellServices.of(context).onboarding
            switch args.first {
            case "next": model.advance()
            case "back": model.back()
            case "skip": model.skip()
            case "show": context.layout.onboardingPresented = true
            default: throw Failure("expected next|back|skip|show")
            }
        }
        AppScript.extraSteps["database"] = { context, args in
            let model = ShellServices.of(context).onboarding
            switch args.first {
            case "fresh": model.databaseChoice = .fresh
            case "running":
                guard let db = ShellServices.of(context).supervisor.state.database else { throw Failure("no server is running") }
                model.databaseChoice = .running(db)
            case "use" where args.count >= 2: model.databaseChoice = .existing(args.dropFirst().joined(separator: " "))
            default: throw Failure("expected fresh|running|use <path>")
            }
        }
        AppScript.extraSteps["server"] = { context, args in
            let supervisor = ShellServices.of(context).supervisor
            switch args.first {
            case "retry": await supervisor.ensureRunning()
            case "restart": await supervisor.restartOwnServer()
            case "adopt": await supervisor.adoptRunningDatabase()
            case "choose" where args.count >= 2: await supervisor.chooseDatabase(args.dropFirst().joined(separator: " "))
            default: throw Failure("expected retry|restart|adopt|choose <path>")
            }
            await context.store.refetch()
        }
        AppScript.extraSteps["claude"] = { context, args in
            let claude = ShellServices.of(context).claude
            switch args.first {
            case "refresh": await claude.refresh()
            case "connect": await claude.connect()
            case "replace": await claude.connect(replaceExisting: true)
            case "disconnect": await claude.disconnect()
            default: throw Failure("expected refresh|connect|replace|disconnect")
            }
        }
        AppScript.extraSteps["report"] = { context, args in
            let reports = ShellServices.of(context).reports!
            switch args.first {
            case "open": reports.openSheet()
            case "close": reports.closeSheet()
            case "capture":
                guard reports.developerMode else { throw Failure("developer mode is off") }
                reports.beginCapture()
                guard reports.saveCapture(note: args.dropFirst().joined(separator: " ")) != nil else {
                    throw Failure("nothing was saved")
                }
            default: throw Failure("expected open|close|capture [note]")
            }
        }
        AppScript.extraSteps["developer"] = { context, args in
            guard let word = args.first, ["on", "off"].contains(word) else { throw Failure("expected on|off") }
            ShellServices.of(context).reports.setDeveloperMode(word == "on")
        }
        AppScript.extraValues["developer"] = { String(ShellServices.of($0).reports.developerMode) }
        AppScript.extraValues["report-sheet"] = { String(ShellServices.of($0).reports.sheetPresented) }
        AppScript.extraValues["reports"] = { context in
            guard let directory = ShellServices.of(context).reports.reportsDirectory,
                  let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path)
            else { return "0" }
            return String(names.filter { $0 != BugReportWriter.indexName && !$0.hasPrefix(".") }.count)
        }
        AppScript.extraValues["onboarding-step"] = { ShellServices.of($0).onboarding.step.rawValue }
        AppScript.extraValues["server"] = { context in
            switch ShellServices.of(context).supervisor.state {
            case .idle: "idle"
            case .checking: "checking"
            case .waitingForSetup: "waiting"
            case .attached: "attached"
            case .starting: "starting"
            case .spawned: "spawned"
            case .failed(let problem): "failed: \(problem.title)"
            }
        }
        AppScript.extraValues["server-db"] = { ShellServices.of($0).supervisor.state.database ?? "none" }
        AppScript.extraValues["configured-db"] = { ShellServices.of($0).supervisor.configuredDatabase ?? "none" }
        AppScript.extraValues["mismatch"] = { context in
            ShellServices.of(context).supervisor.mismatch.map { $0.chosen ? "chosen" : "unchosen" } ?? "none"
        }
        AppScript.extraValues["owned"] = { String(ShellServices.of($0).supervisor.ownedPID != nil) }
        AppScript.extraValues["claude-mcp"] = { context in
            let claude = ShellServices.of(context).claude
            guard let state = claude.state else { return "unknown" }
            guard let registration = state.registration else { return "none" }
            return ClaudeConnectPlanner.isLauncher(registration, launcher: claude.launcherPath ?? "") ? "launcher" : "other"
        }
        AppScript.extraValues["claude-db"] = { context in
            switch ShellServices.of(context).claude.databaseCheck {
            case .notRegistered: "none"
            case .same: "same"
            case .different: "different"
            case .unknown: "unknown"
            }
        }
        AppScript.extraValues["claude-plugin"] = { context in
            ShellServices.of(context).claude.state.map { String($0.pluginInstalled) } ?? "unknown"
        }
        AppScript.extraValues["claude-results"] = { context in
            let results = ShellServices.of(context).claude.results
            return "\(results.filter(\.ok).count)/\(results.count)"
        }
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
                id: "help.report", title: ShellCopy.Report.command, subtitle: ShellCopy.Report.commandSubtitle,
                symbol: "exclamationmark.bubble", group: .help, order: 101,
                shortcut: KeyboardShortcut("r", modifiers: [.command, .option]),
                action: { [weak services] in services?.reports.openSheet() }
            ),
        ])
    }

    static let developerCommandIDs = ["developer.capture", "developer.reports"]

    /// Developer mode's two commands exist only while it is on: off, the
    /// menus and the palette have no trace of them.
    static func registerDeveloperCommands(in context: AppContext, services: ShellServices) {
        guard services.reports.developerMode else {
            developerCommandIDs.forEach(context.commands.unregister)
            return
        }
        context.commands.register([
            AppCommand(
                id: "developer.capture", title: ShellCopy.Report.capture, subtitle: ShellCopy.Report.captureSubtitle,
                symbol: "ladybug", group: .help, order: 200,
                shortcut: KeyboardShortcut("b", modifiers: [.command, .control]),
                action: { [weak services] in services?.reports.beginCapture() }
            ),
            AppCommand(
                id: "developer.reports", title: ShellCopy.Report.reportsFolder, symbol: "folder", group: .help, order: 201,
                action: { [weak services] in services?.reports.openReportsFolder() }
            ),
        ])
    }

    // MARK: About

    /// The standard About panel, with the privacy line under the version.
    public static func showAbout() {
        guard NSApp != nil else { return }
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: aboutOptions)
    }

    static var aboutOptions: [NSApplication.AboutPanelOptionKey: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        return [.credits: NSAttributedString(string: ShellCopy.privacyLine, attributes: [
            .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: paragraph,
        ])]
    }
}
