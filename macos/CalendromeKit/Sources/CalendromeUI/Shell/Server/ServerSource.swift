// No React source: where the server comes from. A downloaded app carries
// its own (Contents/Resources/server: a Node runtime, the built GUI and
// MCP servers, production node_modules); a developer build runs the one
// in a checkout. Pure: the supervisor feeds it what is on disk.

import Foundation

/// The server inside the app bundle, as the build pipeline lays it out.
public struct BundledServer: Sendable, Hashable {
    /// `CALENDROME_BUNDLED_SERVER_DIR`: a staged copy of the layout, for
    /// a developer build that has no server in its bundle.
    public static let environmentKey = "CALENDROME_BUNDLED_SERVER_DIR"
    public static let resourcePath = "Contents/Resources/server"

    public var root: URL

    public init(root: URL) {
        self.root = root
    }

    public var node: URL { root.appending(path: "node") }
    public var guiScript: URL { root.appending(path: "dist/src/gui/server.js") }
    public var mcpScript: URL { root.appending(path: "dist/src/mcp/server.js") }
    public var versionFile: URL { root.appending(path: "VERSION") }

    /// What must be there, by path relative to `root`.
    public static let requiredFiles = [
        "node", "dist/src/gui/server.js", "dist/src/mcp/server.js", "node_modules", "package.json", "VERSION",
    ]

    /// The required files that are not there (`node` must also be
    /// executable). Empty for a whole bundle.
    public func missing(fileExists: (String) -> Bool, isExecutable: (String) -> Bool) -> [String] {
        Self.requiredFiles.filter { name in
            let path = root.appending(path: name).path
            return name == "node" ? !isExecutable(path) : !fileExists(path)
        }
    }

    /// `CALENDROME_BUNDLED_SERVER_DIR`, else the app bundle's own
    /// `Contents/Resources/server`. nil when neither directory exists:
    /// a developer build.
    public static func locate(
        bundle: URL?, environment: [String: String], directoryExists: (String) -> Bool
    ) -> BundledServer? {
        if let raw = environment[environmentKey], !raw.isEmpty {
            // Named explicitly: a missing directory is a damaged bundle, not "no bundle".
            return BundledServer(root: URL(fileURLWithPath: (raw as NSString).expandingTildeInPath, isDirectory: true))
        }
        guard let root = bundle?.appending(path: resourcePath, directoryHint: .isDirectory),
              directoryExists(root.path)
        else { return nil }
        return BundledServer(root: root)
    }
}

/// The VERSION file of a bundled server: app version, node version, git
/// commit. Compared as a whole; only shown, never interpreted.
public enum BundleVersion {
    public static func normalize(_ text: String?) -> String? {
        guard let text else { return nil }
        let lines = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// One line for Settings.
    public static func summary(_ version: String?) -> String? {
        guard let version = normalize(version) else { return nil }
        return version.split(separator: "\n").joined(separator: " · ")
    }
}

/// What the supervisor starts.
public enum ServerSource: Sendable, Hashable {
    public enum CheckoutOrigin: Sendable, Hashable {
        /// `CALENDROME_REPO_DIR` or the developer setting: it was asked for.
        case override
        /// `CALENDROME_DIR` or a walk up from a repo-built app.
        case discovered
    }

    case bundled(BundledServer)
    case checkout(URL, origin: CheckoutOrigin)

    /// The developer override, then the bundled server, then (a build
    /// with no bundle) the checkout found on its own.
    public static func resolve(override: URL?, bundled: BundledServer?, discovered: URL?) -> ServerSource? {
        if let override { return .checkout(override, origin: .override) }
        if let bundled { return .bundled(bundled) }
        if let discovered { return .checkout(discovered, origin: .discovered) }
        return nil
    }

    public var isBundled: Bool {
        if case .bundled = self { return true }
        return false
    }

    public var root: URL {
        switch self {
        case .bundled(let server): server.root
        case .checkout(let repo, _): repo
        }
    }

    public var guiScript: URL { root.appending(path: "dist/src/gui/server.js") }
    public var mcpScript: URL { root.appending(path: "dist/src/mcp/server.js") }

    /// The database when none was chosen. A bundled server gets the one
    /// in Application Support (never a file inside the app bundle, which
    /// is what the server itself would fall back to). A checkout keeps
    /// the server's own default, `<checkout>/calendrome.db`.
    public func defaultDatabase(support: AppSupport?) -> String? {
        switch self {
        case .bundled: support?.defaultDatabase.path
        case .checkout(let repo, _): repo.appending(path: "calendrome.db").path
        }
    }
}

/// The server this app started, remembered across launches: it outlives
/// the app, so the next launch must be able to tell "mine" from "someone
/// else's" before it offers to restart anything.
public struct ServerRecord: Codable, Sendable, Hashable {
    public var pid: Int32
    /// When that process started, seconds since 1970. A pid is reused;
    /// a pid with the same start time is the same process.
    public var startedAt: Double
    public var port: Int
    /// The bundled VERSION it was started from; nil for a checkout.
    public var version: String?
    public var database: String?
    /// The directory it was started from.
    public var source: String

    public init(pid: Int32, startedAt: Double, port: Int, version: String?, database: String?, source: String) {
        self.pid = pid
        self.startedAt = startedAt
        self.port = port
        self.version = version
        self.database = database
        self.source = source
    }

    /// True when the process `pid` names today is the one recorded.
    /// - Parameter processStart: the start time of a live pid, nil when
    ///   there is no such process.
    public func isRunning(port: Int, processStart: (Int32) -> Double?) -> Bool {
        guard self.port == port, let now = processStart(pid) else { return false }
        return abs(now - startedAt) < 1.5
    }
}

/// The window is showing one database and the app is set to another.
public struct DatabaseMismatch: Sendable, Hashable {
    /// What the server on the port has open.
    public var running: String
    /// What this app would start a server on.
    public var configured: String
    /// False when nothing was ever chosen: `configured` is only the default.
    public var chosen: Bool

    /// nil when they are the same file, or when either is unknown.
    public static func check(
        running: String?, configured: String?, chosen: Bool,
        canonical: (String) -> String = PathIdentity.canonical
    ) -> DatabaseMismatch? {
        guard let running, let configured, !running.isEmpty, !configured.isEmpty,
              !PathIdentity.same(running, configured, canonical: canonical)
        else { return nil }
        return DatabaseMismatch(running: running, configured: configured, chosen: chosen)
    }
}
