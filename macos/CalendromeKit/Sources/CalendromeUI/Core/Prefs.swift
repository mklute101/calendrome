// Replaces the localStorage reads in App.tsx (`usePref`), WeekView.tsx
// (the rail) and hooks/useTheme.ts. The four SPA keys are Kit's; the rest
// are native-only.

import Foundation
import CalendromeKit

/// Typed access to one UserDefaults suite. The suite is injectable so a
/// test, a snapshot or a sandbox launch never writes the real preferences.
@MainActor
public final class Prefs {
    public enum Key {
        // SPA keys, kept verbatim.
        public static let theme = ThemePref.storageKey
        public static let categoryView = CategoryView.storageKey
        public static let viewMode = WeekViewMode.storageKey
        public static let rail = RailPref.storageKey
        // Native layout.
        public static let taskPanelOpen = "calendrome-task-panel-open"
        public static let taskPanelWidth = "calendrome-task-panel-width"
        public static let terminalVisible = "calendrome-terminal-visible"
        public static let terminalWidth = "calendrome-terminal-width"
        public static let sidebarVisible = "calendrome-sidebar-visible"
        // First run.
        public static let onboarded = "calendrome-onboarded"
        // Server endpoint (Settings).
        public static let serverHost = "calendrome-server-host"
        public static let serverPort = "calendrome-server-port"
        public static let repoDirectory = "calendrome-repo-dir"
        public static let claudeDirectory = "calendrome-claude-dir"
        public static let claudeCommand = "calendrome-claude-command"
        /// The database file the server is started on.
        public static let databasePath = "calendrome-database-path"
    }

    /// nil for an in-memory store.
    private let defaults: UserDefaults?
    private var memory: [String: Any] = [:]
    /// The suite name; nil for `.standard` and for an in-memory store.
    public let suiteName: String?
    public var isEphemeral: Bool { defaults == nil }

    /// - Parameter suiteName: nil is the app's own domain.
    public init(suiteName: String? = nil) {
        self.suiteName = suiteName
        defaults = suiteName.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    private init(inMemory: Void) {
        suiteName = nil
        defaults = nil
    }

    /// Kept in memory only, never on disk: tests and snapshots.
    public static func ephemeral() -> Prefs {
        Prefs(inMemory: ())
    }

    // MARK: Raw access (features add their own keys, prefixed `calendrome-`)

    private func object(_ key: String) -> Any? {
        defaults.map { $0.object(forKey: key) } ?? memory[key]
    }

    private func store(_ value: Any?, _ key: String) {
        if let defaults {
            if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
        } else {
            memory[key] = value
        }
    }

    public func string(_ key: String) -> String? { object(key) as? String }
    public func set(_ value: String?, for key: String) { store(value, key) }

    public func bool(_ key: String, default fallback: Bool = false) -> Bool {
        (object(key) as? Bool) ?? fallback
    }
    public func set(_ value: Bool, for key: String) { store(value, key) }

    public func double(_ key: String) -> Double? {
        (object(key) as? NSNumber)?.doubleValue
    }
    public func set(_ value: Double, for key: String) { store(value, key) }

    public func int(_ key: String) -> Int? {
        (object(key) as? NSNumber)?.intValue
    }
    public func set(_ value: Int?, for key: String) { store(value, key) }

    /// Wipes every calendrome key of the suite: `--reset-defaults` and tests.
    public func reset() {
        if let defaults {
            for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("calendrome-") {
                defaults.removeObject(forKey: key)
            }
        } else {
            memory.removeAll()
        }
    }

    // MARK: SPA prefs

    public var theme: ThemePref {
        get { ThemePref(stored: string(Key.theme)) }
        set { set(newValue.rawValue, for: Key.theme) }
    }

    public var categoryView: CategoryView {
        get { CategoryView(stored: string(Key.categoryView)) }
        set { set(newValue.rawValue, for: Key.categoryView) }
    }

    public var viewMode: WeekViewMode {
        get { WeekViewMode(stored: string(Key.viewMode)) }
        set { set(newValue.rawValue, for: Key.viewMode) }
    }

    public var railCollapsed: Bool {
        get { RailPref.isCollapsed(stored: string(Key.rail)) }
        set { set(RailPref.storedValue(collapsed: newValue), for: Key.rail) }
    }

    // MARK: First run

    public var onboarded: Bool {
        get { bool(Key.onboarded) }
        set { set(newValue, for: Key.onboarded) }
    }
}
