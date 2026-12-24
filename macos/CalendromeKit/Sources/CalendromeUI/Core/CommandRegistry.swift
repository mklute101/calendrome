// No React source: the SPA has buttons only. One list of named commands
// feeds the menu bar menus, the command palette, deep links
// (`calendrome://command/<id>`) and the automation script.

import SwiftUI
import Observation

/// The menu a command sits in. `.none` is palette-only.
public enum CommandMenuGroup: String, Sendable, Hashable, CaseIterable {
    case app, file, view, navigate, week, tasks, terminal, window, help, none

    /// The title of the menus this app adds (the system ones keep theirs).
    public var title: String {
        switch self {
        case .app: "Calendrome"
        case .file: "File"
        case .view: "View"
        case .navigate: "Go"
        case .week: "Week"
        case .tasks: "Tasks"
        case .terminal: "Terminal"
        case .window: "Window"
        case .help: "Help"
        case .none: ""
        }
    }
}

public struct AppCommand: Identifiable {
    /// Stable, dotted: `week.next`, `terminal.toggle`. Scripts and deep links use it.
    public var id: String
    public var title: String
    /// Extra words the palette matches and shows: "Show the envelope budget".
    public var subtitle: String?
    public var symbol: String?
    public var group: CommandMenuGroup
    /// Orders commands inside a menu; a gap of 100 or more draws a divider.
    public var order: Int
    public var shortcut: KeyboardShortcut?
    public var showsInPalette: Bool
    /// Greys the menu item and hides the palette row while false.
    public var isEnabled: @MainActor () -> Bool
    /// A checkmark in the menu, for toggles.
    public var isOn: (@MainActor () -> Bool)?
    public var action: @MainActor () -> Void

    public init(
        id: String,
        title: String,
        subtitle: String? = nil,
        symbol: String? = nil,
        group: CommandMenuGroup = .none,
        order: Int = 0,
        shortcut: KeyboardShortcut? = nil,
        showsInPalette: Bool = true,
        isEnabled: @escaping @MainActor () -> Bool = { true },
        isOn: (@MainActor () -> Bool)? = nil,
        action: @escaping @MainActor () -> Void
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.group = group
        self.order = order
        self.shortcut = shortcut
        self.showsInPalette = showsInPalette
        self.isEnabled = isEnabled
        self.isOn = isOn
        self.action = action
    }
}

@MainActor
@Observable
public final class CommandRegistry {
    public private(set) var commands: [AppCommand] = []

    public init() {}

    /// Adds a command; one with the same id is replaced in place.
    public func register(_ command: AppCommand) {
        if let index = commands.firstIndex(where: { $0.id == command.id }) {
            commands[index] = command
        } else {
            commands.append(command)
        }
    }

    public func register(_ list: [AppCommand]) {
        for command in list { register(command) }
    }

    public func unregister(_ id: String) {
        commands.removeAll { $0.id == id }
    }

    public func command(_ id: String) -> AppCommand? {
        commands.first { $0.id == id }
    }

    /// A menu's commands, in order.
    public func commands(in group: CommandMenuGroup) -> [AppCommand] {
        commands
            .enumerated()
            .filter { $0.element.group == group }
            .sorted { ($0.element.order, $0.offset) < ($1.element.order, $1.offset) }
            .map(\.element)
    }

    /// Runs a command by id. False when it is unknown or disabled.
    @discardableResult
    public func perform(_ id: String) -> Bool {
        guard let command = command(id), command.isEnabled() else { return false }
        command.action()
        return true
    }

    /// The palette's rows: enabled commands whose title or subtitle holds
    /// every word of the query, best match first (title prefix, then
    /// title, then subtitle), ties in registration order.
    public func search(_ query: String) -> [AppCommand] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        let pool = commands.filter { $0.showsInPalette && $0.isEnabled() }
        guard !words.isEmpty else { return pool }
        func score(_ command: AppCommand) -> Int? {
            let title = command.title.lowercased()
            let rest = (command.subtitle ?? "").lowercased() + " " + command.id.lowercased()
            var total = 0
            for word in words {
                if title.hasPrefix(word) { total += 0 }
                else if title.contains(word) { total += 1 }
                else if rest.contains(word) { total += 2 }
                else { return nil }
            }
            return total
        }
        return pool.enumerated()
            .compactMap { index, command in score(command).map { ($0, index, command) } }
            .sorted { ($0.0, $0.1) < ($1.0, $1.1) }
            .map(\.2)
    }
}
