// Replaces `ensure_server` of src-tauri/src/main.rs and `guiStatus` /
// `guiStart` of src/gui/launcher.ts: the decisions, with no I/O. The
// supervisor (ServerSupervisor.swift) feeds them real probes and spawns.

import Foundation
import CalendromeKit

/// What answered on the port.
public enum ServerProbeResult: Sendable, Hashable {
    /// Nothing accepts connections.
    case notListening
    /// A calendrome GUI server this app can talk to, serving `db`.
    case calendrome(db: String)
    /// A calendrome server from an older build than the app needs.
    case outdated(detail: String)
    /// Something else owns the port.
    case foreign(detail: String)
}

/// One raw HTTP answer, as the probe classifies it.
public enum ProbeAnswer: Sendable, Hashable {
    /// The connection was refused or reset.
    case refused
    /// Connected, no answer in time.
    case timedOut
    /// Connected, and what came back was not HTTP.
    case garbled
    case http(status: Int, body: Data)
}

/// Why the server is not usable, in words a person can act on.
public enum ServerProblem: Sendable, Hashable {
    /// No calendrome checkout is known.
    case noRepository
    /// The checkout has no `dist/src/gui/server.js`.
    case notBuilt(script: String)
    case nodeNotFound
    /// Another program answers on the port.
    case portBusy(port: Int, detail: String)
    /// The app's own server is incomplete: files missing from
    /// Contents/Resources/server, by relative path.
    case bundleDamaged(missing: [String])
    /// A calendrome server too old for this app, started by something else.
    case outdated(port: Int, detail: String)
    /// The same, but this app started it: it may restart it.
    case outdatedOwn(port: Int, detail: String)
    /// Asked to stop, the app's own server kept running.
    case wouldNotStop(pid: Int32)
    /// Auto-start is off and nothing is listening.
    case notRunning(port: Int)
    case spawnFailed(detail: String)
    /// Spawned, never answered.
    case timedOut(port: Int, seconds: Int, log: String?)
    /// Spawned, exited before answering.
    case exited(log: String?)

    public var title: String {
        switch self {
        case .noRepository: ShellCopy.Server.noRepositoryTitle
        case .notBuilt: ShellCopy.Server.notBuiltTitle
        case .nodeNotFound: ShellCopy.Server.nodeNotFoundTitle
        case .portBusy(let port, _): ShellCopy.Server.portBusyTitle(port)
        case .bundleDamaged: ShellCopy.Server.bundleDamagedTitle
        case .outdated, .outdatedOwn: ShellCopy.Server.outdatedTitle
        case .wouldNotStop: ShellCopy.Server.wouldNotStopTitle
        case .notRunning: ShellCopy.Server.notRunningTitle
        case .spawnFailed, .exited: ShellCopy.Server.spawnFailedTitle
        case .timedOut: ShellCopy.Server.timedOutTitle
        }
    }

    public var detail: String {
        switch self {
        case .noRepository: ShellCopy.Server.noRepositoryDetail
        case .notBuilt(let script): ShellCopy.Server.notBuiltDetail(script)
        case .nodeNotFound: ShellCopy.Server.nodeNotFoundDetail
        case .portBusy(let port, let detail): ShellCopy.Server.portBusyDetail(port, detail)
        case .bundleDamaged(let missing): ShellCopy.Server.bundleDamagedDetail(missing)
        case .outdated(let port, let detail): ShellCopy.Server.outdatedDetail(port, detail)
        case .outdatedOwn(let port, let detail): ShellCopy.Server.outdatedOwnDetail(port, detail)
        case .wouldNotStop(let pid): ShellCopy.Server.wouldNotStopDetail(pid)
        case .notRunning(let port): ShellCopy.Server.notRunningDetail(port)
        case .spawnFailed(let detail): detail
        case .timedOut(let port, let seconds, let log): ShellCopy.Server.timedOutDetail(port, seconds, log)
        case .exited(let log): ShellCopy.Server.exitedDetail(log)
        }
    }

    /// A shell line that fixes it, when one does.
    public var command: String? {
        switch self {
        case .notBuilt: "npm run build"
        case .notRunning: "npm run gui"
        default: nil
        }
    }

    /// True when restarting the app's own server is the fix.
    public var offersRestart: Bool {
        switch self {
        case .outdatedOwn, .wouldNotStop: true
        default: false
        }
    }

    /// True when Settings is where the fix is.
    public var pointsAtSettings: Bool {
        switch self {
        case .noRepository, .notBuilt, .portBusy, .nodeNotFound: true
        default: false
        }
    }
}

public enum SupervisorState: Sendable, Hashable {
    /// `ensureRunning` has not been called.
    case idle
    case checking
    /// Nothing is running and first-run setup has not said which
    /// database to start on: the server waits for that answer.
    case waitingForSetup
    /// Someone else's server; this app only talks to it.
    case attached(db: String)
    /// Spawned, waiting for the port.
    case starting
    /// This app started it, in this launch or an earlier one.
    case spawned(pid: Int32, db: String)
    case failed(ServerProblem)

    public var problem: ServerProblem? {
        if case .failed(let problem) = self { return problem }
        return nil
    }

    public var isUsable: Bool {
        switch self {
        case .attached, .spawned: true
        default: false
        }
    }

    /// The database file the running server has open.
    public var database: String? {
        switch self {
        case .attached(let db), .spawned(_, let db): db
        default: nil
        }
    }
}

/// What to run, as data.
public struct ServerSpawnRequest: Sendable, Hashable {
    public var node: URL
    public var script: URL
    public var workingDirectory: URL
    public var environment: [String: String]
    public var log: URL
}

public enum SupervisorStep: Sendable, Hashable {
    case attach(db: String)
    case spawn(ServerSpawnRequest)
    case fail(ServerProblem)
}

public enum ServerSupervisorLogic {
    /// The routes this app cannot work without, newest first. A 404 on
    /// one means the server predates it.
    public static func requiredRoutes(week: String) -> [String] {
        ["/api/health", "/api/week-plan?week=\(week)", "/api/agent-runs"]
    }

    /// `/api/version` answered: is it calendrome at all?
    public static func classifyVersion(_ answer: ProbeAnswer) -> ServerProbeResult {
        switch answer {
        case .refused:
            return .notListening
        case .timedOut:
            return .foreign(detail: ShellCopy.Server.probeSilent)
        case .garbled:
            return .foreign(detail: ShellCopy.Server.probeNotHTTP)
        case .http(let status, let body):
            guard status == 200, let payload = try? JSONDecoder().decode(VersionPayload.self, from: body) else {
                return .foreign(detail: ShellCopy.Server.probeNotCalendrome(status))
            }
            return .calendrome(db: payload.db)
        }
    }

    /// A required route answered: 404 is an old build; a 5xx on a read is
    /// what an old build does against a migrated database (#173).
    public static func classifyRoute(_ path: String, _ answer: ProbeAnswer) -> String? {
        guard case .http(let status, let body) = answer else { return nil }
        let name = path.split(separator: "?").first.map(String.init) ?? path
        if status == 404 { return ShellCopy.Server.probeMissingRoute(name) }
        if status >= 500 {
            let message = (try? JSONDecoder().decode(APIErrorBody.self, from: body))?.error
            return ShellCopy.Server.probeFailingRoute(name, message)
        }
        return nil
    }

    /// The whole decision of `ensure_server`, given what was found.
    /// - Parameters:
    ///   - source: where the server would be started from; nil when none is known.
    ///   - scriptExists: a checkout's `dist/src/gui/server.js` is there.
    ///   - missing: what a bundled server lacks (`BundledServer.missing`).
    ///   - node: the system's node; a bundled server brings its own.
    ///   - database: the file to start on (`ServerSupervisor.configuredDatabase`).
    ///   - sandboxed: a test launch; it must name its own database, with
    ///     `CALENDROME_DB` or by moving Application Support
    ///     (`sandboxHasSupport`).
    public static func decide(
        probe: ServerProbeResult,
        endpoint: ServerEndpoint,
        source: ServerSource?,
        autoStart: Bool,
        scriptExists: Bool,
        missing: [String] = [],
        node: URL?,
        database: String?,
        baseEnvironment: [String: String],
        sandboxed: Bool,
        sandboxHasSupport: Bool = false,
        log: URL
    ) -> SupervisorStep {
        switch probe {
        case .calendrome(let db):
            return .attach(db: db)
        case .outdated(let detail):
            return .fail(.outdated(port: endpoint.port, detail: detail))
        case .foreign(let detail):
            return .fail(.portBusy(port: endpoint.port, detail: detail))
        case .notListening:
            break
        }
        guard autoStart else { return .fail(.notRunning(port: endpoint.port)) }
        guard let source else { return .fail(.noRepository) }
        let runtime: URL
        switch source {
        case .bundled(let server):
            guard missing.isEmpty else { return .fail(.bundleDamaged(missing: missing)) }
            runtime = server.node
            // Without a database the server would make one inside the app bundle.
            guard database != nil else { return .fail(.spawnFailed(detail: ShellCopy.Server.noDatabaseLocation)) }
        case .checkout:
            guard scriptExists else { return .fail(.notBuilt(script: source.guiScript.path)) }
            guard let node else { return .fail(.nodeNotFound) }
            runtime = node
        }
        if sandboxed, endpoint.databasePath == nil, !sandboxHasSupport {
            return .fail(.spawnFailed(detail: ShellCopy.Server.sandboxNeedsDatabase))
        }
        if sandboxed, endpoint.isProductionPort {
            return .fail(.spawnFailed(detail: ShellCopy.Server.sandboxNeedsPort))
        }
        var environment = baseEnvironment
        // server.ts reads CALENDROME_GUI_PORT, then PORT.
        environment["CALENDROME_GUI_PORT"] = String(endpoint.port)
        environment["PORT"] = String(endpoint.port)
        if let database { environment["CALENDROME_DB"] = database }
        // The app's own clock override is not the server's.
        environment.removeValue(forKey: ClockSource.environmentKey)
        return .spawn(ServerSpawnRequest(
            node: runtime, script: source.guiScript, workingDirectory: source.root, environment: environment, log: log
        ))
    }
}

/// Finds `node`. A GUI app inherits launchd's PATH, not the shell's, so
/// the login shell is asked first.
public enum NodeLocator {
    /// The line of a login shell's `command -v node` output that is a
    /// path: rc files may print anything before it.
    public static func parse(shellOutput: String, command: String = "node") -> String? {
        shellOutput
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .last { $0.hasPrefix("/") && $0.hasSuffix("/" + command) }
    }

    /// Where node usually lives when the shell cannot say.
    public static func candidates(home: String, nvmVersions: [String] = []) -> [String] {
        var out = [
            "/opt/homebrew/bin/node",
            "/usr/local/bin/node",
            "\(home)/.volta/bin/node",
            "\(home)/.local/share/mise/shims/node",
            "\(home)/.asdf/shims/node",
            "\(home)/.local/bin/node",
        ]
        // Newest nvm version first: v22.3.0 before v20.11.1.
        let sorted = nvmVersions.sorted { a, b in
            a.compare(b, options: .numeric) == .orderedDescending
        }
        out += sorted.map { "\(home)/.nvm/versions/node/\($0)/bin/node" }
        out.append("/usr/bin/node")
        return out
    }
}

/// Finds the calendrome checkout when neither the environment nor
/// Settings names one: a repo-built app sits inside it (the Tauri shell's
/// compile-time parent, done at run time).
public enum RepositoryLocator {
    public static func isCheckout(_ directory: URL, fileExists: (String) -> Bool) -> Bool {
        fileExists(directory.appending(path: "dist/src/gui/server.js").path)
            || (fileExists(directory.appending(path: "package.json").path)
                && fileExists(directory.appending(path: "src/gui/server.ts").path))
    }

    public static let expectedPackage = "calendrome"

    /// The `name` of a directory's `package.json`, nil without one.
    public static func packageName(of directory: URL) -> String? {
        struct Package: Decodable { var name: String? }
        guard let data = try? Data(contentsOf: directory.appending(path: "package.json")) else { return nil }
        return (try? JSONDecoder().decode(Package.self, from: data))?.name
    }

    /// `CALENDROME_DIR`, else a walk up from the app bundle.
    ///
    /// The walk runs a `server.js` nobody chose, so a built server alone
    /// is not enough: the directory must also be the calendrome package
    /// (`package.json` named `calendrome`). An app copied to Downloads or
    /// /Applications never picks up a stray `dist/` above it; that takes
    /// `CALENDROME_DIR` or Settings.
    public static func guess(
        bundle: URL?, environment: [String: String], fileExists: (String) -> Bool,
        packageName: (URL) -> String? = RepositoryLocator.packageName(of:)
    ) -> URL? {
        if let raw = environment["CALENDROME_DIR"], !raw.isEmpty {
            return URL(fileURLWithPath: (raw as NSString).expandingTildeInPath, isDirectory: true)
        }
        var directory = bundle?.deletingLastPathComponent()
        for _ in 0..<8 {
            guard let current = directory, current.path != "/" else { break }
            if isCheckout(current, fileExists: fileExists), packageName(current) == expectedPackage { return current }
            directory = current.deletingLastPathComponent()
        }
        return nil
    }
}
