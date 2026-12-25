// No React source: the developer's bug capture. Off by default and
// local only: one keystroke writes a folder under the support directory
// (report.md, window.png, state.json, recent.log) for the owner, or a
// Claude session in the repo, to read. Nothing here runs unless
// developer mode is on.

import Foundation
import CalendromeKit

/// Developer mode: a preference, or `CALENDROME_DEVELOPER=1` for one launch.
public enum DeveloperMode {
    public static let prefKey = "calendrome-developer-mode"
    public static let environmentKey = "CALENDROME_DEVELOPER"

    public static func forced(by environment: [String: String]) -> Bool {
        environment[environmentKey] == "1"
    }
}

/// state.json: what the app knew when the report was taken. This is the
/// owner's own machine, so paths are written in full.
public struct DeveloperState: Codable, Sendable, Hashable {
    public struct Layout: Codable, Sendable, Hashable {
        public var sidebarVisible: Bool
        public var railCollapsed: Bool
        public var taskPanelOpen: Bool
        public var taskPanelWidth: Double
        public var terminalVisible: Bool
        public var terminalWidth: Double
        public var paletteOpen: Bool
        public var onboardingPresented: Bool
    }

    public struct Server: Codable, Sendable, Hashable {
        public var endpoint: String
        public var reachability: String
        public var supervisor: String
        /// `spawned` (this app started it), `attached` or `none`.
        public var ownership: String
        public var pid: Int32?
        public var runningDatabase: String?
        public var configuredDatabase: String?
        public var databaseMismatch: Bool
        public var source: String
        public var bundledVersion: String?
    }

    public struct Claude: Codable, Sendable, Hashable {
        public var command: String?
        /// `none`, `launcher`, `other` or `unknown`.
        public var mcp: String
        public var pluginInstalled: Bool?
        public var database: String
    }

    /// One store payload: whether it is loaded, and which rows it holds.
    public struct Payload: Codable, Sendable, Hashable {
        public var loaded: Bool
        public var loading: Bool
        public var error: String?
        public var counts: [String: Int]
        public var ids: [String: [String]]

        public init(loaded: Bool, loading: Bool = false, error: String? = nil, counts: [String: Int] = [:], ids: [String: [String]] = [:]) {
            self.loaded = loaded
            self.loading = loading
            self.error = error
            self.counts = counts
            self.ids = ids
        }
    }

    public struct Toast: Codable, Sendable, Hashable {
        public var at: String
        public var kind: String
        public var message: String
    }

    public var capturedAt: String
    public var note: String
    public var app: ReportFacts
    public var route: String
    public var week: String
    public var followsToday: Bool
    public var categoryView: String
    public var viewMode: String
    public var appearance: String
    public var themePreference: String
    public var windowSize: String?
    public var layout: Layout
    public var server: Server
    public var claude: Claude
    public var payloads: [String: Payload]
    /// The newest error toast, when there was one.
    public var lastError: String?
    public var toasts: [Toast]
}

/// One line of reports/index.jsonl.
public struct ReportIndexLine: Codable, Sendable, Hashable {
    public var timestamp: String
    public var note: String
    public var folder: String
    public var commit: String
}

/// Writes one report folder. The only code that puts a report on disk.
public enum BugReportWriter {
    public static let directoryName = "reports"
    public static let indexName = "index.jsonl"

    public struct Input: Sendable {
        public var note: String
        public var facts: ReportFacts
        public var state: DeveloperState
        public var window: Data?
        public var log: [String]
        public var at: Date

        public init(note: String, facts: ReportFacts, state: DeveloperState, window: Data?, log: [String], at: Date) {
            self.note = note
            self.facts = facts
            self.state = state
            self.window = window
            self.log = log
            self.at = at
        }
    }

    public static func directory(in support: AppSupport) -> URL {
        support.directory.appending(path: directoryName, directoryHint: .isDirectory)
    }

    /// `20261224T153000Z`
    public static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return formatter.string(from: date)
    }

    /// The note as a folder-name suffix: `drag-lands-an-hour-late`.
    public static func slug(_ note: String) -> String {
        let words = note.lowercased()
            .split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
            .prefix(6)
            .joined(separator: "-")
        let cut = String(words.prefix(40)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return cut.isEmpty ? "report" : cut
    }

    /// report.md: the note, then everything the public report has.
    public static func markdown(_ input: Input) -> String {
        let note = input.note.trimmingCharacters(in: .whitespacesAndNewlines)
        var lines = [
            "# \(note.isEmpty ? "Bug report" : note)", "",
            "Captured \(input.at.formatted(.iso8601)) by the Calendrome Mac app (developer mode).", "",
        ]
        lines += input.facts.lines.map { "- \($0)" }
        lines += [
            "- Week \(input.state.week), \(input.state.categoryView) view, \(input.state.viewMode)",
            "- Server \(input.state.server.endpoint): \(input.state.server.supervisor), \(input.state.server.reachability)", "",
            "Files: `state.json` (what the app knew), `window.png`" + (input.window == nil ? " (not captured)" : "")
                + ", `recent.log` (the app's last log lines).",
        ]
        if let error = input.state.lastError { lines += ["", "Last error shown: \(error)"] }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Makes `<support>/reports/<stamp>-<slug>/` (0700, files 0600) and
    /// appends the index line. Returns the folder.
    @discardableResult
    public static func write(_ input: Input, support: AppSupport) throws -> URL {
        let files = FileManager.default
        let root = directory(in: support)
        try files.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        let base = "\(stamp(input.at))-\(slug(input.note))"
        var name = base
        var suffix = 2
        while files.fileExists(atPath: root.appending(path: name).path) {
            name = "\(base)-\(suffix)"
            suffix += 1
        }
        let folder = root.appending(path: name, directoryHint: .isDirectory)
        try files.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])

        func put(_ data: Data, _ file: String) throws {
            let url = folder.appending(path: file)
            guard files.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try put(Data(markdown(input).utf8), "report.md")
        try put(encoder.encode(input.state), "state.json")
        try put(Data((input.log.joined(separator: "\n") + "\n").utf8), "recent.log")
        if let window = input.window { try put(window, "window.png") }

        let line = ReportIndexLine(
            timestamp: input.at.formatted(.iso8601), note: input.note.trimmingCharacters(in: .whitespacesAndNewlines),
            folder: name, commit: input.facts.commit
        )
        let lineEncoder = JSONEncoder()
        lineEncoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var record = try lineEncoder.encode(line)
        record.append(0x0A)
        let index = root.appending(path: indexName)
        if !files.fileExists(atPath: index.path) {
            guard files.createFile(atPath: index.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        let handle = try FileHandle(forWritingTo: index)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: record)
        return folder
    }

    /// What "Send to Claude" pastes.
    public static func claudePrompt(folder: URL) -> String {
        "A bug report from the Calendrome Mac app is at \(folder.path). Read report.md, state.json and window.png, find the cause in the calendrome repo and propose a fix."
    }
}
