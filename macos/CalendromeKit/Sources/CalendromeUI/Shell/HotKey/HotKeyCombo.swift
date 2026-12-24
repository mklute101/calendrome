// No React source: a global shortcut as data. Parsed from and written
// to prefs as `ctrl+opt+space`; shown as `⌃⌥Space`.

import Foundation

public struct HotKeyCombo: Sendable, Hashable {
    public struct Modifiers: OptionSet, Sendable, Hashable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let control = Modifiers(rawValue: 1 << 0)
        public static let option = Modifiers(rawValue: 1 << 1)
        public static let shift = Modifiers(rawValue: 1 << 2)
        public static let command = Modifiers(rawValue: 1 << 3)

        /// The order macOS draws them in.
        static let ordered: [(Modifiers, name: String, glyph: String)] = [
            (.control, "ctrl", "⌃"), (.option, "opt", "⌥"), (.shift, "shift", "⇧"), (.command, "cmd", "⌘"),
        ]
    }

    /// A virtual key code (`kVK_*`), layout-independent.
    public var keyCode: UInt16
    public var modifiers: Modifiers

    public init(keyCode: UInt16, modifiers: Modifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    // MARK: Keys

    /// (code, stored name, shown name)
    static let keys: [(code: UInt16, name: String, display: String)] = {
        var out: [(UInt16, String, String)] = []
        let letters: [(String, UInt16)] = [
            ("a", 0), ("s", 1), ("d", 2), ("f", 3), ("h", 4), ("g", 5), ("z", 6), ("x", 7), ("c", 8), ("v", 9),
            ("b", 11), ("q", 12), ("w", 13), ("e", 14), ("r", 15), ("y", 16), ("t", 17), ("o", 31), ("u", 32),
            ("i", 34), ("p", 35), ("l", 37), ("j", 38), ("k", 40), ("n", 45), ("m", 46),
        ]
        out += letters.map { ($0.1, $0.0, $0.0.uppercased()) }
        let digits: [(String, UInt16)] = [
            ("1", 18), ("2", 19), ("3", 20), ("4", 21), ("6", 22), ("5", 23), ("9", 25), ("7", 26), ("8", 28), ("0", 29),
        ]
        out += digits.map { ($0.1, $0.0, $0.0) }
        out += [
            (49, "space", "Space"), (36, "return", "↩"), (48, "tab", "⇥"), (53, "escape", "⎋"), (51, "delete", "⌫"),
            (123, "left", "←"), (124, "right", "→"), (125, "down", "↓"), (126, "up", "↑"),
            (27, "-", "-"), (24, "=", "="), (33, "[", "["), (30, "]", "]"), (41, ";", ";"), (39, "'", "'"),
            (43, ",", ","), (47, ".", "."), (44, "/", "/"), (42, "\\", "\\"), (50, "`", "`"),
        ]
        let functionKeys: [UInt16] = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]
        out += functionKeys.enumerated().map { ($0.element, "f\($0.offset + 1)", "F\($0.offset + 1)") }
        return out
    }()

    static let aliases: [String: String] = [
        "control": "ctrl", "ctl": "ctrl", "⌃": "ctrl",
        "option": "opt", "alt": "opt", "⌥": "opt",
        "⇧": "shift",
        "command": "cmd", "meta": "cmd", "super": "cmd", "⌘": "cmd",
        "esc": "escape", "enter": "return", "spacebar": "space", "backspace": "delete",
    ]

    public var isFunctionKey: Bool {
        Self.keys.first { $0.code == keyCode }?.name.hasPrefix("f") == true
            && (Self.keys.first { $0.code == keyCode }?.name.count ?? 0) > 1
    }

    // MARK: Text

    /// `ctrl+opt+space`. Nil for an unknown key, no key, or two keys.
    public init?(_ text: String) {
        let parts = text.lowercased()
            .split(separator: "+", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard !parts.isEmpty else { return nil }
        var modifiers: Modifiers = []
        var code: UInt16?
        for (index, raw) in parts.enumerated() {
            // `ctrl++` is not supported; "+" is not a key of its own here.
            guard !raw.isEmpty else { return nil }
            let part = Self.aliases[raw] ?? raw
            if let modifier = Modifiers.ordered.first(where: { $0.name == part }) {
                // A modifier is never last.
                guard index < parts.count - 1 else { return nil }
                modifiers.insert(modifier.0)
            } else if let key = Self.keys.first(where: { $0.name == part }) {
                guard code == nil else { return nil }
                code = key.code
            } else {
                return nil
            }
        }
        guard let code else { return nil }
        self.init(keyCode: code, modifiers: modifiers)
    }

    /// The stored form; `init(_:)` reads it back.
    public var stored: String {
        let names = Modifiers.ordered.filter { modifiers.contains($0.0) }.map(\.name)
        let key = Self.keys.first { $0.code == keyCode }?.name ?? "key\(keyCode)"
        return (names + [key]).joined(separator: "+")
    }

    /// `⌃⌥Space`
    public var display: String {
        let glyphs = Modifiers.ordered.filter { modifiers.contains($0.0) }.map(\.glyph).joined()
        let key = Self.keys.first { $0.code == keyCode }?.display ?? "Key \(keyCode)"
        return glyphs + key
    }

    // MARK: Validation

    public enum Problem: Sendable, Hashable {
        /// A bare key, or Shift alone, would swallow typing everywhere.
        case needsModifier
        /// macOS or every app already uses it.
        case reserved(String)
        case duplicate

        public var message: String {
            switch self {
            case .needsModifier: ShellCopy.HotKey.needsModifier
            case .reserved(let use): ShellCopy.HotKey.reserved(use)
            case .duplicate: ShellCopy.HotKey.duplicate
            }
        }
    }

    static let reservedCombos: [(String, String)] = [
        ("cmd+space", "Spotlight"), ("cmd+tab", "the app switcher"), ("cmd+q", "Quit"), ("cmd+w", "Close"),
        ("cmd+h", "Hide"), ("cmd+m", "Minimize"), ("cmd+c", "Copy"), ("cmd+v", "Paste"), ("cmd+x", "Cut"),
        ("cmd+z", "Undo"), ("cmd+a", "Select All"), ("cmd+s", "Save"), ("cmd+,", "Settings"),
        ("ctrl+cmd+q", "Lock Screen"), ("shift+cmd+3", "screenshots"), ("shift+cmd+4", "screenshots"),
        ("shift+cmd+5", "screenshots"), ("ctrl+cmd+space", "the emoji picker"), ("opt+cmd+escape", "Force Quit"),
        ("cmd+`", "window cycling"),
    ]

    /// Nil when the combo can be registered as a global shortcut.
    public func problem(conflictingWith other: HotKeyCombo? = nil) -> Problem? {
        let strong = modifiers.intersection([.control, .option, .command])
        if strong.isEmpty, !isFunctionKey { return .needsModifier }
        if let reserved = Self.reservedCombos.first(where: { HotKeyCombo($0.0) == self }) {
            return .reserved(reserved.1)
        }
        if let other, other == self { return .duplicate }
        return nil
    }

    // MARK: Carbon

    /// `cmdKey | optionKey | …` for RegisterEventHotKey.
    public var carbonModifiers: UInt32 {
        var out: UInt32 = 0
        if modifiers.contains(.command) { out |= 0x0100 }
        if modifiers.contains(.shift) { out |= 0x0200 }
        if modifiers.contains(.option) { out |= 0x0800 }
        if modifiers.contains(.control) { out |= 0x1000 }
        return out
    }
}

/// The two global shortcuts and where they are stored.
public enum HotKeyAction: String, Sendable, Hashable, CaseIterable, Identifiable {
    /// Bring the app forward, or hide it when it already is.
    case summon
    /// Bring the app forward with the command palette open.
    case palette

    public var id: String { rawValue }
    public var prefsKey: String { "calendrome-hotkey-\(rawValue)" }
    public var title: String {
        switch self {
        case .summon: ShellCopy.HotKey.summonTitle
        case .palette: ShellCopy.HotKey.paletteTitle
        }
    }
    public var detail: String {
        switch self {
        case .summon: ShellCopy.HotKey.summonDetail
        case .palette: ShellCopy.HotKey.paletteDetail
        }
    }
    /// Unset until the user records one: a global shortcut is opt-in.
    public var suggestion: HotKeyCombo {
        switch self {
        case .summon: HotKeyCombo("ctrl+opt+space")!
        case .palette: HotKeyCombo("ctrl+opt+k")!
        }
    }
    var carbonID: UInt32 {
        switch self {
        case .summon: 1
        case .palette: 2
        }
    }
}
