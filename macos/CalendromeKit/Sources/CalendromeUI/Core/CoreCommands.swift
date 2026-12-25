// No React source: the commands the foundation itself owns (navigation,
// week, panes, refresh) and the hook each feature registers through.

import SwiftUI
import CalendromeKit

/// Every feature's `register(in:)`, called once when an `AppContext` is
/// built. A feature adds its commands (and installs its services) there;
/// nothing outside its own directory changes.
@MainActor
enum FeatureRegistry {
    static func registerAll(in context: AppContext) {
        TimelineFeature.register(in: context)
        PanelsFeature.register(in: context)
        ViewsFeature.register(in: context)
        ShellFeature.register(in: context)
        TerminalFeature.register(in: context)
        WidgetsFeature.register(in: context)
    }
}

@MainActor
enum CoreCommands {
    static func register(in context: AppContext) {
        let store = context.store
        let router = context.router
        let layout = context.layout

        // Go: one command per destination, ⌘1…⌘6.
        for (index, destination) in AppDestination.allCases.enumerated() {
            context.commands.register(AppCommand(
                id: "go.\(destination.rawValue)",
                title: destination.title,
                subtitle: "Go to \(destination.title)",
                symbol: destination.symbol,
                group: .navigate,
                order: index,
                shortcut: KeyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command),
                isOn: { [weak router] in router?.destination == destination },
                action: { [weak router] in router?.go(destination) }
            ))
        }
        context.commands.register([
            AppCommand(
                id: "go.back", title: "Back", symbol: "chevron.backward", group: .navigate, order: 100,
                shortcut: KeyboardShortcut("[", modifiers: .command),
                isEnabled: { [weak router] in router?.canGoBack ?? false },
                action: { [weak router] in router?.goBack() }
            ),
            AppCommand(
                id: "go.forward", title: "Forward", symbol: "chevron.forward", group: .navigate, order: 101,
                shortcut: KeyboardShortcut("]", modifiers: .command),
                isEnabled: { [weak router] in router?.canGoForward ?? false },
                action: { [weak router] in router?.goForward() }
            ),

            // Week
            AppCommand(
                id: "week.previous", title: Copy.TopBar.previousWeek.capitalized, symbol: "chevron.left",
                group: .week, order: 0, shortcut: KeyboardShortcut(.leftArrow, modifiers: .command),
                action: { [weak store] in store?.showPreviousWeek() }
            ),
            AppCommand(
                id: "week.next", title: Copy.TopBar.nextWeek.capitalized, symbol: "chevron.right",
                group: .week, order: 1, shortcut: KeyboardShortcut(.rightArrow, modifiers: .command),
                action: { [weak store] in store?.showNextWeek() }
            ),
            AppCommand(
                id: "week.today", title: Copy.TopBar.today, subtitle: "Go to the current week", symbol: "calendar",
                group: .week, order: 2, shortcut: KeyboardShortcut("t", modifiers: .command),
                action: { [weak store] in store?.showToday() }
            ),
            AppCommand(
                id: "week.refresh", title: "Refresh", subtitle: "Reload from the server", symbol: "arrow.clockwise",
                group: .week, order: 100, shortcut: KeyboardShortcut("r", modifiers: .command),
                action: { [weak store] in Task { await store?.refetch() } }
            ),

            // View
            AppCommand(
                id: "view.category.work", title: Copy.TopBar.work, subtitle: Copy.TopBar.workTooltip,
                symbol: "briefcase", group: .view, order: 0,
                shortcut: KeyboardShortcut("1", modifiers: [.command, .option]),
                isOn: { [weak store] in store?.categoryView == .work },
                action: { [weak store] in store?.categoryView = .work }
            ),
            AppCommand(
                id: "view.category.all", title: Copy.TopBar.all, subtitle: Copy.TopBar.allTooltip,
                symbol: "square.grid.2x2", group: .view, order: 1,
                shortcut: KeyboardShortcut("2", modifiers: [.command, .option]),
                isOn: { [weak store] in store?.categoryView == .all },
                action: { [weak store] in store?.categoryView = .all }
            ),
            AppCommand(
                id: "view.rail", title: "Envelope Rail", subtitle: "Show or collapse the envelope rail",
                symbol: "sidebar.left", group: .view, order: 100,
                shortcut: KeyboardShortcut("e", modifiers: [.command, .option]),
                isEnabled: { [weak router] in router?.destination.route == .week },
                isOn: { [weak store] in !(store?.railCollapsed ?? true) },
                action: { [weak store] in store?.railCollapsed.toggle() }
            ),
            AppCommand(
                id: "view.taskPanel", title: "Task Panel", subtitle: Copy.TopBar.tasksButtonTooltip,
                symbol: "sidebar.right", group: .view, order: 101,
                shortcut: KeyboardShortcut("t", modifiers: [.command, .option]),
                isEnabled: { [weak router] in router?.destination.route == .week },
                isOn: { [weak layout] in layout?.taskPanelOpen ?? false },
                action: { [weak layout] in layout?.taskPanelOpen.toggle() }
            ),
            AppCommand(
                id: "view.terminal", title: "Terminal", subtitle: "Show or hide the Claude Code terminal",
                symbol: "terminal", group: .view, order: 102,
                shortcut: KeyboardShortcut("j", modifiers: .command),
                isOn: { [weak layout] in layout?.terminalVisible ?? false },
                action: { [weak layout] in layout?.terminalVisible.toggle() }
            ),
            AppCommand(
                id: "view.theme", title: "Cycle Theme", subtitle: "Auto, light, dark", symbol: "circle.lefthalf.filled",
                group: .view, order: 200,
                action: { [weak store] in if let store { store.themePref = store.themePref.next } }
            ),
            AppCommand(
                id: "view.palette", title: "Command Palette…", symbol: "command", group: .view, order: 201,
                shortcut: KeyboardShortcut("k", modifiers: .command), showsInPalette: false,
                action: { [weak layout] in layout?.paletteOpen.toggle() }
            ),

            // Terminal: the seam in use. The Terminal feature adds its own.
            AppCommand(
                id: "terminal.planWeek", title: "Plan This Week with Claude",
                subtitle: "Run /calendrome:week in the terminal pane", symbol: "sparkles",
                group: .terminal, order: 0, shortcut: KeyboardShortcut("p", modifiers: [.command, .shift]),
                action: { [weak context] in
                    guard let context else { return }
                    context.terminal.run(command: "\(context.endpoint.claudeCommand) \"/calendrome:week\"")
                }
            ),
            AppCommand(
                id: "terminal.today", title: "Start the Day with Claude",
                subtitle: "Run /calendrome:today in the terminal pane", symbol: "sun.max",
                group: .terminal, order: 1,
                action: { [weak context] in
                    guard let context else { return }
                    context.terminal.run(command: "\(context.endpoint.claudeCommand) \"/calendrome:today\"")
                }
            ),
        ])
    }
}

/// The menus, built from the registry. `CalendromeScenes` attaches it.
public struct AppCommands: Commands {
    let context: AppContext

    public init(context: AppContext) {
        self.context = context
    }

    public var body: some Commands {
        // The About panel carries the privacy line.
        CommandGroup(replacing: .appInfo) {
            Button(ShellCopy.About.command) { ShellFeature.showAbout() }
        }
        // One window: no "New Window".
        CommandGroup(replacing: .newItem) { CommandItems(context: context, group: .file) }
        CommandGroup(after: .appSettings) { CommandItems(context: context, group: .app) }
        CommandGroup(before: .toolbar) { CommandItems(context: context, group: .view) }
        CommandMenu(CommandMenuGroup.navigate.title) { CommandItems(context: context, group: .navigate) }
        CommandMenu(CommandMenuGroup.week.title) { CommandItems(context: context, group: .week) }
        CommandMenu(CommandMenuGroup.tasks.title) { CommandItems(context: context, group: .tasks) }
        CommandMenu(CommandMenuGroup.terminal.title) { CommandItems(context: context, group: .terminal) }
        CommandGroup(after: .windowArrangement) { CommandItems(context: context, group: .window) }
        // Replaces the system's "Help isn't available" item.
        CommandGroup(replacing: .help) { CommandItems(context: context, group: .help) }
    }
}

/// One menu's items, with a divider wherever `order` jumps by 100.
public struct CommandItems: View {
    let context: AppContext
    let group: CommandMenuGroup

    public init(context: AppContext, group: CommandMenuGroup) {
        self.context = context
        self.group = group
    }

    public var body: some View {
        let commands = context.commands.commands(in: group)
        ForEach(Array(commands.enumerated()), id: \.element.id) { index, command in
            if index > 0, command.order / 100 != commands[index - 1].order / 100 {
                Divider()
            }
            CommandItem(command: command)
        }
    }
}

/// A command as a button (or a checked toggle): menus, context menus, toolbars.
public struct CommandItem: View {
    let command: AppCommand

    public init(command: AppCommand) {
        self.command = command
    }

    public var body: some View {
        Group {
            if let isOn = command.isOn {
                Toggle(isOn: Binding(get: { isOn() }, set: { _ in run() })) { label }
            } else {
                Button(action: run) { label }
            }
        }
        .keyboardShortcut(command.shortcut)
        .disabled(!command.isEnabled())
        .accessibilityIdentifier("command.\(command.id)")
    }

    /// A focused text field keeps its editing keys (`CommandKeyRouting`).
    private func run() {
        if CommandKeyRouting.yieldToTextInput(command) { return }
        command.action()
    }

    @ViewBuilder private var label: some View {
        if let symbol = command.symbol {
            Label(command.title, systemImage: symbol)
        } else {
            Text(command.title)
        }
    }
}
