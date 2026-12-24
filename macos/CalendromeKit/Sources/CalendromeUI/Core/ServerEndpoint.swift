// Replaces the port and path resolution of src-tauri/src/main.rs and
// src/gui/launcher.ts (`guiPort`). Pure configuration: the Shell's
// supervisor is what attaches to, or spawns, the server it describes.

import Foundation
import CalendromeKit

public struct ServerEndpoint: Sendable, Hashable {
    /// Where a value came from, for the Settings pane.
    public enum Origin: String, Sendable, Hashable {
        case environment, settings, fallback
    }

    public var host: String
    public var port: Int
    public var portOrigin: Origin
    /// The calendrome checkout holding `dist/src/gui/server.js`, nil when unknown.
    public var repoDirectory: URL?
    /// The directory the terminal pane starts `claude` in.
    public var claudeDirectory: URL
    /// The command the terminal pane runs.
    public var claudeCommand: String
    /// `CALENDROME_DB`, passed through to a spawned server when set.
    public var databasePath: String?

    public static let defaultHost = "127.0.0.1"
    public static let defaultClaudeCommand = "claude"

    public var baseURL: URL {
        URL(string: "http://\(host):\(port)") ?? CalendromeAPI.baseURL(port: port)
    }

    /// The script a supervisor spawns with `node`.
    public var serverScript: URL? {
        repoDirectory?.appending(path: "dist/src/gui/server.js")
    }

    /// True for the port the user's real server and database live on. Any
    /// test, snapshot or sandbox run must be on another one.
    public var isProductionPort: Bool { port == CalendromeAPI.defaultPort }

    public init(
        host: String = ServerEndpoint.defaultHost,
        port: Int = CalendromeAPI.defaultPort,
        portOrigin: Origin = .fallback,
        repoDirectory: URL? = nil,
        claudeDirectory: URL = URL(fileURLWithPath: NSHomeDirectory()),
        claudeCommand: String = ServerEndpoint.defaultClaudeCommand,
        databasePath: String? = nil
    ) {
        self.host = host
        self.port = port
        self.portOrigin = portOrigin
        self.repoDirectory = repoDirectory
        self.claudeDirectory = claudeDirectory
        self.claudeCommand = claudeCommand
        self.databasePath = databasePath
    }

    /// Resolution order, each value on its own: the environment
    /// (`CALENDROME_GUI_PORT`, then `PORT`; `CALENDROME_REPO_DIR`;
    /// `CALENDROME_CLAUDE_DIR`; `CALENDROME_DB`), then Settings, then the
    /// default (3737; no repo; the home directory).
    @MainActor
    public static func resolve(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        prefs: Prefs
    ) -> ServerEndpoint {
        var endpoint = ServerEndpoint()
        func port(_ raw: String?) -> Int? {
            guard let raw, let value = Int(raw.trimmingCharacters(in: .whitespaces)), (1...65535).contains(value) else { return nil }
            return value
        }
        if let value = port(environment["CALENDROME_GUI_PORT"]) ?? port(environment["PORT"]) {
            endpoint.port = value
            endpoint.portOrigin = .environment
        } else if let value = prefs.int(Prefs.Key.serverPort), (1...65535).contains(value) {
            endpoint.port = value
            endpoint.portOrigin = .settings
        }
        if let host = prefs.string(Prefs.Key.serverHost), !host.isEmpty {
            endpoint.host = host
        }
        func directory(_ raw: String?) -> URL? {
            guard let raw, !raw.isEmpty else { return nil }
            return URL(fileURLWithPath: (raw as NSString).expandingTildeInPath, isDirectory: true)
        }
        endpoint.repoDirectory = directory(environment["CALENDROME_REPO_DIR"]) ?? directory(prefs.string(Prefs.Key.repoDirectory))
        let repo = endpoint.repoDirectory
        endpoint.claudeDirectory = directory(environment["CALENDROME_CLAUDE_DIR"])
            ?? directory(prefs.string(Prefs.Key.claudeDirectory))
            ?? repo
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        if let command = prefs.string(Prefs.Key.claudeCommand), !command.isEmpty {
            endpoint.claudeCommand = command
        }
        endpoint.databasePath = environment["CALENDROME_DB"].flatMap { $0.isEmpty ? nil : $0 }
        return endpoint
    }

    /// Saves the user-editable parts. The environment still wins on the next launch.
    @MainActor
    public func save(to prefs: Prefs) {
        prefs.set(host == Self.defaultHost ? nil : host, for: Prefs.Key.serverHost)
        prefs.set(port == CalendromeAPI.defaultPort ? nil : port, for: Prefs.Key.serverPort)
        prefs.set(repoDirectory?.path, for: Prefs.Key.repoDirectory)
        prefs.set(claudeDirectory.path, for: Prefs.Key.claudeDirectory)
        prefs.set(claudeCommand == Self.defaultClaudeCommand ? nil : claudeCommand, for: Prefs.Key.claudeCommand)
    }
}

/// The Shell's server supervisor, as the rest of the app sees it. Port of
/// the lifecycle in src-tauri/src/main.rs: attach if the port answers,
/// else spawn `node dist/src/gui/server.js` and leave it running on quit.
@MainActor
public protocol ServerSupervising: AnyObject {
    /// Attach or spawn. Called once at launch and again from "Retry".
    func ensureRunning() async
    /// True when this process started the server.
    var didSpawn: Bool { get }
    /// What is happening, for the status view: "Starting server…".
    var statusLine: String? { get }
}

/// The default until the Shell installs its own: does nothing, so a
/// launch against a sandbox server never spawns a second one.
@MainActor
public final class NoServerSupervisor: ServerSupervising {
    public init() {}
    public func ensureRunning() async {}
    public var didSpawn: Bool { false }
    public var statusLine: String? { nil }
}
