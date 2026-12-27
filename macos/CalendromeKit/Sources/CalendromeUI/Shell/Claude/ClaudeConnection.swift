// No React source: the Connect Claude Code step, alive. Looks at what
// Claude has, shows the commands, runs them only when asked, and keeps
// the MCP launcher script current. The decisions are in
// ClaudeConnectLogic.swift; this file is the I/O around them.

import Foundation
import Observation
import CalendromeKit

public struct CommandResult: Sendable, Hashable {
    public var status: Int32
    public var output: String

    public init(status: Int32, output: String) {
        self.status = status
        self.output = output
    }

    public var ok: Bool { status == 0 }
}

/// The I/O of connecting, injectable: tests run no process.
public struct ClaudeIO: Sendable {
    /// Where the `claude` command is, through the login shell.
    public var locate: @Sendable (String) async -> String?
    /// Runs `claude` at a path with arguments.
    public var run: @Sendable (String, [String]) async -> CommandResult
    public var locateNode: @Sendable () async -> URL?
    public var readText: @Sendable (URL) -> String?
    public var write: @Sendable (URL, Data, Int) throws -> Void

    public init(
        locate: @escaping @Sendable (String) async -> String?,
        run: @escaping @Sendable (String, [String]) async -> CommandResult,
        locateNode: @escaping @Sendable () async -> URL? = { nil },
        readText: @escaping @Sendable (URL) -> String? = { _ in nil },
        write: @escaping @Sendable (URL, Data, Int) throws -> Void = { _, _, _ in }
    ) {
        self.locate = locate
        self.run = run
        self.locateNode = locateNode
        self.readText = readText
        self.write = write
    }

    public static let live = ClaudeIO(
        locate: { await LiveServerIO.locateCommand($0) },
        run: { await ClaudeProcess.run($0, $1) },
        locateNode: { await LiveServerIO.locateNode() },
        readText: { try? String(contentsOf: $0, encoding: .utf8) },
        write: { try LiveServerIO.write($0, $1, permissions: $2) }
    )
}

@MainActor
@Observable
public final class ClaudeConnection {
    public enum Phase: Sendable, Hashable {
        case idle, looking, ready, running
        /// This launch must not look at or change Claude's configuration.
        case unavailable(String)
    }

    public struct StepResult: Sendable, Hashable, Identifiable {
        public var step: ConnectStep
        public var ok: Bool
        /// What the command printed, kept for a failure.
        public var output: String
        public var id: String { step.id }
    }

    public private(set) var phase: Phase = .idle
    public private(set) var state: ClaudeState?
    /// The outcome of the last Connect or Disconnect, step by step.
    public private(set) var results: [StepResult] = []
    public private(set) var lastAction: Action?
    public enum Action: Sendable, Hashable { case connect, disconnect }

    @ObservationIgnored private weak var context: AppContext?
    @ObservationIgnored private let supervisor: ServerSupervisor
    @ObservationIgnored private let io: ClaudeIO
    @ObservationIgnored private let blocked: String?
    /// The node a checkout's launcher runs, once found.
    @ObservationIgnored private var checkoutNode: String?

    /// - Parameter blocked: why this launch leaves Claude alone, nil when it may not.
    init(context: AppContext, supervisor: ServerSupervisor, io: ClaudeIO, blocked: String?) {
        self.context = context
        self.supervisor = supervisor
        self.io = io
        self.blocked = blocked
        if let blocked { phase = .unavailable(blocked) }
    }

    // MARK: Reading

    public var support: AppSupport? { supervisor.support }
    public var launcherPath: String? { support?.launcher.path ?? (context?.prefs.isEphemeral == true ? ShellFeature.previewLauncher : nil) }

    /// Claude has both the server and the plugin; nil while unknown.
    public var isConnected: Bool? {
        state.map { $0.registration != nil && $0.pluginInstalled }
    }

    /// True when a planner skill would land in a session without the
    /// plugin. Unknown is not a reason to stand in the way.
    public var blocksSkills: Bool { state.map { $0.claudePath != nil && !$0.pluginInstalled } ?? false }
    /// True when a question about the week would reach a Claude with no calendrome tools.
    public var blocksQuestions: Bool { state.map { $0.claudePath != nil && $0.registration == nil } ?? false }

    public func plan(replaceExisting: Bool) -> ConnectPlan? {
        guard let state, let launcherPath else { return nil }
        return ClaudeConnectPlanner.connect(state: state, launcher: launcherPath, replaceExisting: replaceExisting)
    }

    public var disconnectSteps: [ConnectStep] {
        guard let state, let launcherPath else { return [] }
        return ClaudeConnectPlanner.disconnect(state: state, record: record, launcher: launcherPath)
    }

    public var databaseCheck: ClaudeDatabaseCheck {
        guard let state, let support else { return .notRegistered }
        return ClaudeConnectPlanner.databaseCheck(
            state: state, launcher: support.launcher.path,
            launcherDatabase: ClaudeLauncher.database(in: io.readText(support.launcher)),
            app: supervisor.state.database ?? supervisor.configuredDatabase
        )
    }

    private var record: ConnectionRecord? {
        guard let support, let text = io.readText(support.connectionRecord) else { return nil }
        return try? JSONDecoder().decode(ConnectionRecord.self, from: Data(text.utf8))
    }

    /// Puts the model in a state without running anything: snapshots and tests.
    public func preview(_ state: ClaudeState?, results: [StepResult] = [], action: Action? = nil, phase: Phase = .ready) {
        self.state = state
        self.results = results
        lastAction = action
        self.phase = phase
    }

    // MARK: Acting

    /// Looks at what Claude has. Read-only.
    public func refresh() async {
        guard blocked == nil, phase != .running, phase != .looking, let context else { return }
        phase = .looking
        guard let path = await io.locate(context.endpoint.claudeCommand) else {
            state = ClaudeState(claudePath: nil)
            phase = .ready
            return
        }
        async let get = io.run(path, ["mcp", "get", ClaudeConnectPlanner.serverName])
        async let plugins = io.run(path, ["plugin", "list", "--json"])
        async let markets = io.run(path, ["plugin", "marketplace", "list", "--json"])
        let (registration, pluginList, marketList) = await (get, plugins, markets)
        state = ClaudeState(
            claudePath: path,
            registration: registration.ok ? ClaudeOutput.registration(registration.output) : nil,
            pluginInstalled: ClaudeOutput.pluginInstalled(pluginList.output),
            marketplaceAdded: ClaudeOutput.marketplaceAdded(marketList.output)
        )
        phase = .ready
    }

    /// Runs the plan that was shown. Stops at the first failure.
    public func connect(replaceExisting: Bool = false) async {
        guard blocked == nil, phase == .ready, let state, let path = state.claudePath, let support,
              let plan = plan(replaceExisting: replaceExisting)
        else { return }
        phase = .running
        lastAction = .connect
        results = []
        var done = ConnectPlan(steps: [], existing: plan.existing, replaces: plan.replaces)
        for step in plan.steps {
            let result = await run(step, claude: path)
            results.append(result)
            guard result.ok else { break }
            done.steps.append(step)
        }
        let updated = ClaudeConnectPlanner.record(record, after: done, state: state)
        if !updated.isEmpty, let data = try? JSONEncoder().encode(updated) {
            try? io.write(support.connectionRecord, data, 0o644)
        }
        phase = .idle
        await refresh()
    }

    /// Undoes what Connect did.
    public func disconnect() async {
        guard blocked == nil, phase == .ready, let path = state?.claudePath, let support else { return }
        let steps = disconnectSteps
        phase = .running
        lastAction = .disconnect
        results = []
        var failed = false
        for step in steps {
            let result = await run(step, claude: path)
            results.append(result)
            if !result.ok {
                failed = true
                break
            }
        }
        if !failed, let data = try? JSONEncoder().encode(ConnectionRecord()) {
            try? io.write(support.connectionRecord, data, 0o644)
        }
        phase = .idle
        await refresh()
    }

    private func run(_ step: ConnectStep, claude: String) async -> StepResult {
        switch step {
        case .writeLauncher:
            if case .checkout = supervisor.source, checkoutNode == nil {
                if let known = supervisor.nodePath {
                    checkoutNode = known
                } else {
                    checkoutNode = await io.locateNode()?.path
                }
            }
            let problem = writeLauncher()
            return StepResult(step: step, ok: problem == nil, output: problem ?? "")
        case .claude(let arguments):
            let result = await io.run(claude, arguments)
            return StepResult(step: step, ok: result.ok, output: result.output.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    // MARK: The launcher

    /// Rewrites the launcher for the server and database of this launch.
    /// Called on every launch and whenever the database changes.
    public func refreshLauncher() {
        guard blocked == nil else { return }
        // A checkout's launcher needs a node: written once one is known, or on Connect.
        if case .checkout = supervisor.source, checkoutNode == nil {
            guard let node = supervisor.nodePath else { return }
            checkoutNode = node
        }
        _ = writeLauncher()
    }

    /// nil when written, else why not.
    @discardableResult
    private func writeLauncher() -> String? {
        guard let support, let source = supervisor.source else { return ShellCopy.Claude.launcherNoServer }
        let node: String
        switch source {
        case .bundled(let server): node = server.node.path
        case .checkout:
            guard let checkoutNode else { return ShellCopy.Server.nodeNotFoundTitle }
            node = checkoutNode
        }
        // The database the app is set to. When the window shows another
        // one (a server someone else started), both places say so.
        guard let database = supervisor.configuredDatabase else {
            return ShellCopy.Server.noDatabaseLocation
        }
        let text = ClaudeLauncher.script(node: node, mcpScript: source.mcpScript.path, database: database)
        if io.readText(support.launcher) == text { return nil }
        do {
            try io.write(support.launcher, Data(text.utf8), 0o755)
            AppLog.debug("claude: wrote launcher \(support.launcher.path) for \(database)")
            return nil
        } catch {
            return "\(error.localizedDescription)"
        }
    }
}

/// Runs the `claude` CLI and collects what it prints.
enum ClaudeProcess {
    static func run(_ path: String, _ arguments: [String], timeout: TimeInterval = 180) async -> CommandResult {
        await withCheckedContinuation { (continuation: CheckedContinuation<CommandResult, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: runBlocking(path, arguments, timeout: timeout))
            }
        }
    }

    private static func runBlocking(_ path: String, _ arguments: [String], timeout: TimeInterval) -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        // A folder Claude has not been told to trust: `mcp get` then
        // reports the registration without starting the server.
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        var environment = ProcessInfo.processInfo.environment
        // A GUI app has launchd's PATH: claude may need node and git beside it.
        let directory = (path as NSString).deletingLastPathComponent
        environment["PATH"] = [directory, "/opt/homebrew/bin", "/usr/local/bin", environment["PATH"] ?? "/usr/bin:/bin"]
            .joined(separator: ":")
        process.environment = environment
        let output = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "calendrome-claude-\(UUID().uuidString).out")
        FileManager.default.createFile(atPath: output.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: output) }
        guard let handle = try? FileHandle(forWritingTo: output) else {
            return CommandResult(status: -1, output: "cannot capture output")
        }
        process.standardOutput = handle
        process.standardError = handle
        process.standardInput = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do { try process.run() } catch {
            return CommandResult(status: -1, output: "\(error.localizedDescription)")
        }
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            return CommandResult(status: -1, output: ShellCopy.Claude.timedOut(Int(timeout)))
        }
        try? handle.close()
        let text = (try? String(contentsOf: output, encoding: .utf8)) ?? ""
        return CommandResult(status: process.terminationStatus, output: text)
    }
}
