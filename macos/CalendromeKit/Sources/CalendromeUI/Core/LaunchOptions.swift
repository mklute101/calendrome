// No React source: the launch flags and environment the app and the
// tools read. See macos/ARCHITECTURE.md, "Running and snapshotting".

import Foundation
import CalendromeKit

public struct LaunchOptions: Sendable, Hashable {
    /// `--defaults-suite <name>`: the UserDefaults suite for every pref.
    public var defaultsSuite: String?
    /// `--route <timeline|compact|tasks|budget|insights|wrapped>`
    public var destination: AppDestination?
    /// `--week <YYYY-MM-DD>`: any day of the week to open on.
    public var week: String?
    /// `--snapshot <path>`: write the main window to a PNG, then quit.
    public var snapshotPath: String?
    /// `--after <seconds>`: how long to wait before `--snapshot`.
    public var snapshotDelay: Double = 2
    /// `--script <file>`: run the automation script after launch.
    public var scriptPath: String?
    /// `--reset-onboarding`: forget that onboarding ran (this suite only).
    public var resetOnboarding = false
    /// `--reset-defaults`: wipe every calendrome key of the suite first.
    public var resetDefaults = false
    /// `--fixtures [set]`: answer from the recorded fixtures instead of a server.
    public var fixtureSet: String?
    /// `--size <W>x<H>`: the main window's content size.
    public var windowSize: CGSize?
    /// `--appearance <light|dark>`
    public var appearance: ThemeScheme?
    /// `--skip-onboarding`: do not present first-run onboarding.
    public var skipOnboarding = false
    /// `--no-supervisor`: never spawn a server, only attach.
    public var noSupervisor = false
    public var environment: [String: String]

    /// True for any launch that must leave the user's real preferences
    /// alone: a named suite, a snapshot, a script, fixtures.
    public var isSandboxed: Bool {
        defaultsSuite != nil || snapshotPath != nil || scriptPath != nil || fixtureSet != nil
    }

    /// The prefs this launch uses. A named suite is that suite. A
    /// sandboxed launch without one (`--snapshot`, `--script`,
    /// `--fixtures` alone) keeps its prefs in memory: it must neither
    /// read nor write the user's real settings, and `--reset-defaults`
    /// must have nothing real to wipe.
    @MainActor public func makePrefs() -> Prefs {
        if let defaultsSuite { return Prefs(suiteName: defaultsSuite) }
        return isSandboxed ? .ephemeral() : Prefs()
    }

    /// No flags: tests and snapshots.
    public init(environment: [String: String]) {
        self.environment = environment
    }

    /// This process's own flags and environment. The app delegate's only source.
    public static func process() -> LaunchOptions {
        LaunchOptions(
            arguments: Array(ProcessInfo.processInfo.arguments.dropFirst()),
            environment: ProcessInfo.processInfo.environment
        )
    }

    public init(arguments: [String], environment: [String: String]) {
        self.environment = environment
        var index = 0
        func value() -> String? {
            guard index + 1 < arguments.count else { return nil }
            index += 1
            return arguments[index]
        }
        while index < arguments.count {
            switch arguments[index] {
            case "--defaults-suite": defaultsSuite = value()
            case "--route": destination = value().flatMap { AppDestination(rawValue: $0 == "week" ? "timeline" : $0) }
            case "--week": week = value()
            case "--snapshot": snapshotPath = value()
            case "--after": snapshotDelay = value().flatMap(Double.init) ?? snapshotDelay
            case "--script": scriptPath = value()
            case "--reset-onboarding": resetOnboarding = true
            case "--reset-defaults": resetDefaults = true
            case "--skip-onboarding": skipOnboarding = true
            case "--no-supervisor": noSupervisor = true
            case "--fixtures":
                if index + 1 < arguments.count, !arguments[index + 1].hasPrefix("--") {
                    fixtureSet = value()
                } else {
                    fixtureSet = FixtureTransport.defaultSet
                }
            case "--size": windowSize = value().flatMap(Self.parseSize)
            case "--appearance": appearance = value().flatMap(ThemeScheme.init(rawValue:))
            default: break
            }
            index += 1
        }
    }

    /// `1440x900`
    public static func parseSize(_ raw: String) -> CGSize? {
        let parts = raw.lowercased().split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2, parts[0] > 0, parts[1] > 0 else { return nil }
        return CGSize(width: parts[0], height: parts[1])
    }
}

/// `CALENDROME_DEBUG=1` prints the launch sequence to stderr. The last
/// lines are also kept in memory, whatever the variable says: nothing
/// writes them anywhere except a developer bug report.
public enum AppLog {
    public static let enabled = ProcessInfo.processInfo.environment["CALENDROME_DEBUG"] != nil

    public static func debug(_ message: @autoclosure () -> String) {
        let text = message()
        ring.append(text)
        guard enabled else { return }
        FileHandle.standardError.write(Data("calendrome: \(text)\n".utf8))
    }

    /// The lines kept, oldest first, each with its time.
    public static var recent: [String] { ring.lines }

    static let ring = LogRing(capacity: 400)
}

/// The last `capacity` log lines.
public final class LogRing: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer: [String] = []
    private let capacity: Int
    private let now: @Sendable () -> Date

    public static let maxLine = 1000

    public init(capacity: Int, now: @escaping @Sendable () -> Date = { Date() }) {
        self.capacity = max(1, capacity)
        self.now = now
    }

    public func append(_ message: String) {
        // One line each, bounded: the ring cannot grow with what it is told.
        let flat = message.split(whereSeparator: \.isNewline).joined(separator: " ")
        let line = "\(now().formatted(.iso8601)) \(flat.count > Self.maxLine ? String(flat.prefix(Self.maxLine)) + "…" : flat)"
        lock.lock()
        defer { lock.unlock() }
        buffer.append(line)
        if buffer.count > capacity { buffer.removeFirst(buffer.count - capacity) }
    }

    public var lines: [String] {
        lock.lock()
        defer { lock.unlock() }
        return buffer
    }
}
