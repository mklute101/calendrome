// No React source: what Settings accepts, as pure checks.

import Foundation

public enum SettingsTab: String, Sendable, Hashable, CaseIterable, Identifiable {
    case general, server, claude, notifications, shortcuts
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .general: ShellCopy.Settings.general
        case .server: ShellCopy.Settings.server
        case .claude: ShellCopy.Settings.claude
        case .notifications: ShellCopy.Settings.notifications
        case .shortcuts: ShellCopy.Settings.shortcuts
        }
    }

    public var symbol: String {
        switch self {
        case .general: "gearshape"
        case .server: "server.rack"
        case .claude: "terminal"
        case .notifications: "bell.badge"
        case .shortcuts: "keyboard"
        }
    }
}

public enum SettingsValidation {
    /// A TCP port, or nil.
    public static func port(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.allSatisfy(\.isNumber), let value = Int(trimmed), (1...65535).contains(value) else {
            return nil
        }
        return value
    }

    public enum Repository: Sendable, Hashable {
        case none, missing, notCalendrome, notBuilt, ready

        public var message: String? {
            switch self {
            case .none: nil
            case .missing: ShellCopy.Settings.repositoryMissing
            case .notCalendrome: ShellCopy.Settings.repositoryNotCalendrome
            case .notBuilt: ShellCopy.Settings.repositoryNotBuilt
            case .ready: ShellCopy.Settings.repositoryOK
            }
        }

        /// False for a folder that must not be saved.
        public var isAcceptable: Bool { self == .ready || self == .notBuilt || self == .none }
    }

    public static func repository(_ directory: URL?, fileExists: (String) -> Bool) -> Repository {
        guard let directory else { return .none }
        guard fileExists(directory.path) else { return .missing }
        if fileExists(directory.appending(path: "dist/src/gui/server.js").path) { return .ready }
        if RepositoryLocator.isCheckout(directory, fileExists: fileExists) { return .notBuilt }
        return .notCalendrome
    }

    /// The terminal command, trimmed; nil when empty.
    public static func command(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public static func directoryExists(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// `/Users/sam/dev` → `~/dev`
    public static func abbreviate(_ path: String, home: String = NSHomeDirectory()) -> String {
        path == home ? "~" : (path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path)
    }
}
