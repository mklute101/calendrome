// No React source: connecting Claude Code to this app, as data. What
// Claude has (`claude mcp get`, `claude plugin list`) goes in; the exact
// commands Connect or Disconnect would run come out. Nothing here runs
// anything.

import Foundation

/// A calendrome MCP server as Claude has it registered.
public struct MCPRegistration: Codable, Sendable, Hashable {
    /// `user`, `local` or `project`.
    public var scope: String
    public var command: String
    public var args: [String]
    public var environment: [String: String]

    public init(scope: String = "user", command: String, args: [String] = [], environment: [String: String] = [:]) {
        self.scope = scope
        self.command = command
        self.args = args
        self.environment = environment
    }

    /// The command as a person would type it.
    public var commandLine: String {
        ([command] + args).map(ClaudeLauncher.quoteIfNeeded).joined(separator: " ")
    }

    /// The database that server opens, when it can be told: its
    /// `CALENDROME_DB`, else the default of a `dist/src/mcp/server.js`
    /// (`calendrome.db` beside `dist/`).
    public var database: String? {
        if let db = environment["CALENDROME_DB"], !db.isEmpty { return db }
        let suffix = "/dist/src/mcp/server.js"
        guard let script = ([command] + args).first(where: { $0.hasSuffix(suffix) }) else { return nil }
        return String(script.dropLast(suffix.count)) + "/calendrome.db"
    }
}

/// What Claude Code has, as far as calendrome goes.
public struct ClaudeState: Sendable, Hashable {
    /// Where `claude` is; nil when it is not installed.
    public var claudePath: String?
    public var registration: MCPRegistration?
    public var pluginInstalled: Bool
    public var marketplaceAdded: Bool

    public init(
        claudePath: String?, registration: MCPRegistration? = nil, pluginInstalled: Bool = false, marketplaceAdded: Bool = false
    ) {
        self.claudePath = claudePath
        self.registration = registration
        self.pluginInstalled = pluginInstalled
        self.marketplaceAdded = marketplaceAdded
    }
}

/// One thing Connect or Disconnect does.
public enum ConnectStep: Sendable, Hashable, Identifiable {
    /// (Re)write the launcher script Claude's registration points at.
    case writeLauncher(path: String)
    /// `claude <arguments>`
    case claude([String])

    public var id: String { display }

    /// The line shown before anything runs.
    public var display: String {
        switch self {
        case .writeLauncher(let path): ShellCopy.Claude.writeLauncher(SettingsValidation.abbreviate(path))
        case .claude(let arguments):
            (["claude"] + arguments).map(ClaudeLauncher.quoteIfNeeded).joined(separator: " ")
        }
    }
}

public struct ConnectPlan: Sendable, Hashable {
    public var steps: [ConnectStep]
    /// A registration that points somewhere else. It is only replaced
    /// when asked (`replaceExisting`); otherwise it is left as it is.
    public var existing: MCPRegistration?
    /// True when `existing` is being replaced by this plan.
    public var replaces: Bool

    /// Nothing but the launcher refresh: already connected.
    public var isNoOp: Bool { !steps.contains { if case .claude = $0 { true } else { false } } }
}

/// What Connect did, so Disconnect undoes exactly that and nothing the
/// user set up themselves.
public struct ConnectionRecord: Codable, Sendable, Hashable {
    public var registered = false
    /// The registration Connect replaced, to put back.
    public var previous: MCPRegistration?
    public var addedMarketplace = false
    public var installedPlugin = false

    public init() {}

    public var isEmpty: Bool { !registered && previous == nil && !addedMarketplace && !installedPlugin }
}

/// Is Claude on the database the app is on?
public enum ClaudeDatabaseCheck: Sendable, Hashable {
    case notRegistered
    case same
    /// Claude plans against one file and this window shows another.
    case different(claude: String, app: String)
    /// The registration does not say which file it opens.
    case unknown
}

public enum ClaudeConnectPlanner {
    public static let serverName = "calendrome"
    /// `.claude-plugin/marketplace.json` of the public repository.
    public static let marketplaceName = "mklute101-calendrome"
    public static let marketplaceSource = "mklute101/calendrome"
    public static let pluginID = "calendrome@mklute101-calendrome"

    static func add(_ registration: MCPRegistration) -> ConnectStep {
        var arguments = ["mcp", "add", "-s", registration.scope, serverName]
        for key in registration.environment.keys.sorted() {
            arguments += ["-e", "\(key)=\(registration.environment[key] ?? "")"]
        }
        return .claude(arguments + ["--", registration.command] + registration.args)
    }

    public static func isLauncher(_ registration: MCPRegistration?, launcher: String) -> Bool {
        guard let registration else { return false }
        return registration.args.isEmpty && PathIdentity.same(registration.command, launcher)
    }

    /// Given what Claude has, the steps that connect it. Idempotent: a
    /// step whose result is already there is not planned.
    public static func connect(state: ClaudeState, launcher: String, replaceExisting: Bool) -> ConnectPlan {
        var plan = ConnectPlan(steps: [.writeLauncher(path: launcher)], existing: nil, replaces: false)
        let ours = MCPRegistration(command: launcher)
        if let registration = state.registration {
            if !isLauncher(registration, launcher: launcher) {
                plan.existing = registration
                if replaceExisting {
                    plan.replaces = true
                    // A local or project registration belongs to that project: only shadowed, never removed.
                    if registration.scope == "user" {
                        plan.steps.append(.claude(["mcp", "remove", "-s", "user", serverName]))
                    }
                    plan.steps.append(add(ours))
                }
            }
        } else {
            plan.steps.append(add(ours))
        }
        if !state.pluginInstalled {
            if !state.marketplaceAdded {
                plan.steps.append(.claude(["plugin", "marketplace", "add", marketplaceSource]))
            }
            plan.steps.append(.claude(["plugin", "install", pluginID]))
        }
        return plan
    }

    /// What Connect would add to the record, given the state before it ran.
    public static func record(_ record: ConnectionRecord?, after plan: ConnectPlan, state: ClaudeState) -> ConnectionRecord {
        var record = record ?? ConnectionRecord()
        for case .claude(let arguments) in plan.steps {
            if arguments.starts(with: ["mcp", "add"]) {
                record.registered = true
                if plan.replaces, record.previous == nil, plan.existing?.scope == "user" { record.previous = plan.existing }
            }
            if arguments.starts(with: ["plugin", "marketplace", "add"]) { record.addedMarketplace = true }
            if arguments.starts(with: ["plugin", "install"]) { record.installedPlugin = true }
        }
        return record
    }

    /// Undo: only what Connect did. A registration that is not the
    /// launcher, or a plugin the user installed themselves, stays.
    public static func disconnect(state: ClaudeState, record: ConnectionRecord?, launcher: String) -> [ConnectStep] {
        var steps: [ConnectStep] = []
        if isLauncher(state.registration, launcher: launcher), state.registration?.scope == "user" {
            steps.append(.claude(["mcp", "remove", "-s", "user", serverName]))
            if let previous = record?.previous { steps.append(add(previous)) }
        }
        if record?.installedPlugin == true, state.pluginInstalled {
            steps.append(.claude(["plugin", "uninstall", pluginID]))
        }
        if record?.addedMarketplace == true, state.marketplaceAdded {
            steps.append(.claude(["plugin", "marketplace", "remove", marketplaceName]))
        }
        return steps
    }

    /// - Parameters:
    ///   - launcherDatabase: the `CALENDROME_DB` the launcher on disk sets.
    ///   - app: the database the app is set to use.
    public static func databaseCheck(
        state: ClaudeState, launcher: String, launcherDatabase: String?, app: String?,
        canonical: (String) -> String = PathIdentity.canonical
    ) -> ClaudeDatabaseCheck {
        guard let registration = state.registration else { return .notRegistered }
        let claude = isLauncher(registration, launcher: launcher) ? launcherDatabase : registration.database
        guard let claude, let app else { return .unknown }
        return PathIdentity.same(claude, app, canonical: canonical) ? .same : .different(claude: claude, app: app)
    }
}

/// Reading what the `claude` CLI prints.
public enum ClaudeOutput {
    /// `claude mcp get calendrome`: nil when there is no such server.
    public static func registration(_ text: String) -> MCPRegistration? {
        var scope = "user"
        var command: String?
        var args: [String] = []
        var environment: [String: String] = [:]
        var inEnvironment = false
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            func value(_ label: String) -> String? {
                line.hasPrefix(label) ? String(line.dropFirst(label.count)).trimmingCharacters(in: .whitespaces) : nil
            }
            if let text = value("Scope:") {
                inEnvironment = false
                let lower = text.lowercased()
                scope = lower.hasPrefix("local") ? "local" : (lower.hasPrefix("project") ? "project" : "user")
            } else if let text = value("Command:") {
                inEnvironment = false
                command = text
            } else if let text = value("Args:") {
                inEnvironment = false
                // Printed joined by spaces: an argument with a space in it cannot be told apart.
                args = text.split(separator: " ").map(String.init)
            } else if line.hasPrefix("Environment:") {
                inEnvironment = true
            } else if inEnvironment, let equals = line.firstIndex(of: "="), !line.contains(" ") || line.hasPrefix("CALENDROME") {
                environment[String(line[..<equals])] = String(line[line.index(after: equals)...])
            } else if line.isEmpty || line.hasPrefix("To remove") {
                inEnvironment = false
            }
        }
        guard let command, !command.isEmpty else { return nil }
        return MCPRegistration(scope: scope, command: command, args: args, environment: environment)
    }

    /// `claude plugin list --json`: is calendrome from the public marketplace installed?
    public static func pluginInstalled(_ json: String) -> Bool {
        struct Plugin: Decodable { var id: String }
        return decodeArray(json, as: Plugin.self).contains { $0.id == ClaudeConnectPlanner.pluginID }
    }

    /// `claude plugin marketplace list --json`
    public static func marketplaceAdded(_ json: String) -> Bool {
        struct Marketplace: Decodable { var name: String }
        return decodeArray(json, as: Marketplace.self).contains { $0.name == ClaudeConnectPlanner.marketplaceName }
    }

    /// The JSON array in the output, whatever was printed around it.
    private static func decodeArray<T: Decodable>(_ text: String, as type: T.Type) -> [T] {
        guard let start = text.firstIndex(of: "["), let end = text.lastIndex(of: "]"), start < end else { return [] }
        return (try? JSONDecoder().decode([T].self, from: Data(text[start...end].utf8))) ?? []
    }
}

/// `<support>/bin/calendrome-mcp`: what Claude's registration runs. The
/// app rewrites it on every launch, so moving or updating the app, or
/// choosing another database, never leaves Claude on a stale path.
public enum ClaudeLauncher {
    static func quote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func quoteIfNeeded(_ text: String) -> String {
        let plain = text.allSatisfy { $0.isLetter || $0.isNumber || "-_./=:@,+".contains($0) }
        return plain && !text.isEmpty ? text : quote(text)
    }

    public static func script(node: String, mcpScript: String, database: String) -> String {
        """
        #!/bin/sh
        # Written by Calendrome on every launch; edits are overwritten.
        # Claude Code's "calendrome" MCP server points here.
        CALENDROME_DB=\(quote(database))
        export CALENDROME_DB
        exec \(quote(node)) \(quote(mcpScript)) "$@"

        """
    }

    /// The database a launcher script sets; nil when it is not one of ours.
    public static func database(in script: String?) -> String? {
        guard let script else { return nil }
        let prefix = "CALENDROME_DB='"
        guard let line = script.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix(prefix) }),
              line.hasSuffix("'")
        else { return nil }
        return String(line.dropFirst(prefix.count).dropLast()).replacingOccurrences(of: "'\\''", with: "'")
    }
}
