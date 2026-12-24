// No React source: where a downloaded app keeps what is not a
// preference: the default database, the MCP launcher Claude's
// registration points at, and the record of the server it started.

import Foundation

/// `~/Library/Application Support/Calendrome`, or wherever
/// `CALENDROME_APP_SUPPORT_DIR` says. Paths only: nothing here touches
/// the disk.
public struct AppSupport: Sendable, Hashable {
    public static let environmentKey = "CALENDROME_APP_SUPPORT_DIR"
    public static let directoryName = "Calendrome"

    public var directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// The database a new user gets.
    public var defaultDatabase: URL { directory.appending(path: "calendrome.db") }
    /// What Claude's MCP registration runs. Stable across app moves and updates.
    public var launcher: URL { directory.appending(path: "bin/calendrome-mcp") }
    /// What Connect did, so Disconnect undoes exactly that.
    public var connectionRecord: URL { directory.appending(path: "claude-connection.json") }

    /// The server this app started on `port`: pid and start time.
    public func serverRecord(port: Int) -> URL {
        directory.appending(path: "server-\(port).json")
    }

    /// The directory of this launch, nil when there must be none.
    ///
    /// The environment variable always wins. Without it only the real
    /// app on a real launch gets the real directory: a test, a snapshot,
    /// a sandboxed launch or a copy under another bundle identifier
    /// would otherwise write next to the user's own database.
    public static func resolve(
        environment: [String: String], isRealApp: Bool, home: String = NSHomeDirectory()
    ) -> AppSupport? {
        if let raw = environment[environmentKey], !raw.isEmpty {
            return AppSupport(directory: URL(fileURLWithPath: (raw as NSString).expandingTildeInPath, isDirectory: true))
        }
        guard isRealApp else { return nil }
        return AppSupport(directory: URL(fileURLWithPath: home, isDirectory: true)
            .appending(path: "Library/Application Support/\(directoryName)", directoryHint: .isDirectory))
    }
}

/// Two paths that name the same file, however they are spelled
/// (`/tmp` and `/private/tmp`, a trailing `..`, a symlinked folder).
public enum PathIdentity {
    /// The parent directory resolved through the file system, then the
    /// last component: the file itself may not exist yet.
    public static func canonical(_ path: String) -> String {
        guard !path.isEmpty else { return path }
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL
        let parent = url.deletingLastPathComponent().resolvingSymlinksInPath()
        let whole = parent.appending(path: url.lastPathComponent)
        // A database that is itself a symlink names its target.
        return FileManager.default.fileExists(atPath: whole.path) ? whole.resolvingSymlinksInPath().path : whole.path
    }

    public static func same(_ a: String, _ b: String, canonical: (String) -> String = PathIdentity.canonical) -> Bool {
        canonical(a) == canonical(b)
    }
}
