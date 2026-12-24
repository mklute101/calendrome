// No React source: keeps a sandboxed launch out of the real preferences.
//
// A sandboxed launch keeps its own prefs in a suite (or in memory), but
// SwiftUI and AppKit still write window frames, split positions and
// status-item state to the bundle's own domain. The real answer is a
// bundle of its own: `scripts/run-sandbox.sh` launches
// `CalendromeSandbox.app`, whose identifier is not the app's, so nothing
// here runs. This guard is for the other case, the real bundle started by
// hand with `--defaults-suite`, `--script`, `--snapshot` or `--fixtures`.

import Foundation
import CalendromeKit

/// What a sandboxed launch on the real bundle must undo, and nothing more.
public struct SandboxDefaultsGuard {
    /// The app's own keys: a sandboxed launch never writes them to the
    /// real domain (its `Prefs` is a suite or in memory), so a change to
    /// one was made by the user's real app meanwhile and is left alone.
    public static let appKeyPrefix = "calendrome-"

    /// The keys to delete and the values to put back so that every key
    /// AppKit wrote during the run reads as it did before it.
    public static func undo(
        before: [String: Any], now: [String: Any]
    ) -> (remove: [String], restore: [String: Any]) {
        var remove: [String] = []
        var restore: [String: Any] = [:]
        for (key, value) in now where !key.hasPrefix(appKeyPrefix) {
            guard let old = before[key] else {
                remove.append(key)
                continue
            }
            if !(old as AnyObject).isEqual(value) { restore[key] = old }
        }
        for (key, old) in before where !key.hasPrefix(appKeyPrefix) && now[key] == nil {
            restore[key] = old
        }
        return (remove.sorted(), restore)
    }

    let bundleID: String
    private let before: [String: Any]
    private let hadFile: Bool
    private var signals: [DispatchSourceSignal] = []

    /// Nil unless this launch is sandboxed and runs as the real bundle.
    /// Taken before anything reads or resets a pref.
    @MainActor
    init?(options: LaunchOptions, bundleID: String? = Bundle.main.bundleIdentifier, realBundleID: String) {
        guard options.isSandboxed, let bundleID, bundleID == realBundleID else { return nil }
        self.bundleID = bundleID
        before = UserDefaults.standard.persistentDomain(forName: bundleID) ?? [:]
        hadFile = !before.isEmpty || FileManager.default.fileExists(atPath: Self.preferencesFile(bundleID).path)
    }

    /// Ctrl-C and `kill` skip `applicationWillTerminate`: undo there too.
    @MainActor
    mutating func undoOnSignals() {
        for number in [SIGINT, SIGTERM] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            let copy = self
            source.setEventHandler {
                copy.undo()
                exit(128 + number)
            }
            source.resume()
            signals.append(source)
        }
    }

    func undo() {
        let defaults = UserDefaults.standard
        let now = defaults.persistentDomain(forName: bundleID) ?? [:]
        let plan = Self.undo(before: before, now: now)
        for key in plan.remove { defaults.removeObject(forKey: key) }
        for (key, value) in plan.restore { defaults.set(value, forKey: key) }
        defaults.synchronize()
        if !hadFile, (defaults.persistentDomain(forName: bundleID) ?? [:]).isEmpty {
            // There was no file before this launch: leave none behind.
            defaults.removePersistentDomain(forName: bundleID)
            defaults.synchronize()
            try? FileManager.default.removeItem(at: Self.preferencesFile(bundleID))
        }
    }

    static func preferencesFile(_ bundleID: String) -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Preferences/\(bundleID).plist")
    }
}
