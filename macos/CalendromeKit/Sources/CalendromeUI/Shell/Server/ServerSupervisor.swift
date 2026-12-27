// Replaces `ensure_server` of src-tauri/src/main.rs and src/gui/launcher.ts:
// attach if the port answers, else spawn `node dist/src/gui/server.js`
// detached and leave it running on quit (MCP sessions and browser tabs
// share it). Never kills a server.

import Foundation
import Observation
import CalendromeKit

/// The I/O the supervisor needs, injectable so its tests open no socket
/// and start no process.
public struct SupervisorEnvironment: Sendable {
    public var answer: @Sendable (URL) async -> ProbeAnswer
    public var fileExists: @Sendable (String) -> Bool
    public var locateNode: @Sendable () async -> URL?
    /// Starts the process and returns its pid.
    public var spawn: @Sendable (ServerSpawnRequest) throws -> Int32
    public var isAlive: @Sendable (Int32) -> Bool
    public var sleep: @Sendable (Duration) async -> Void
    public var logTail: @Sendable (URL) -> String?
    public var isExecutable: @Sendable (String) -> Bool
    public var readText: @Sendable (URL) -> String?
    /// Writes a file with the given POSIX permissions, making its directory.
    public var write: @Sendable (URL, Data, Int) throws -> Void
    public var remove: @Sendable (URL) -> Void
    public var makeDirectory: @Sendable (URL) -> Void
    /// When a live process started (seconds since 1970); nil for no such process.
    public var processStart: @Sendable (Int32) -> Double?
    /// SIGTERM, never more. Only ever called on a server this app started.
    public var terminate: @Sendable (Int32) -> Void

    public init(
        answer: @escaping @Sendable (URL) async -> ProbeAnswer,
        fileExists: @escaping @Sendable (String) -> Bool,
        locateNode: @escaping @Sendable () async -> URL?,
        spawn: @escaping @Sendable (ServerSpawnRequest) throws -> Int32,
        isAlive: @escaping @Sendable (Int32) -> Bool,
        sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) },
        logTail: @escaping @Sendable (URL) -> String? = { _ in nil },
        isExecutable: (@Sendable (String) -> Bool)? = nil,
        readText: @escaping @Sendable (URL) -> String? = { _ in nil },
        write: @escaping @Sendable (URL, Data, Int) throws -> Void = { _, _, _ in },
        remove: @escaping @Sendable (URL) -> Void = { _ in },
        makeDirectory: @escaping @Sendable (URL) -> Void = { _ in },
        processStart: @escaping @Sendable (Int32) -> Double? = { _ in nil },
        terminate: @escaping @Sendable (Int32) -> Void = { _ in }
    ) {
        self.answer = answer
        self.fileExists = fileExists
        self.locateNode = locateNode
        self.spawn = spawn
        self.isAlive = isAlive
        self.sleep = sleep
        self.logTail = logTail
        self.isExecutable = isExecutable ?? fileExists
        self.readText = readText
        self.write = write
        self.remove = remove
        self.makeDirectory = makeDirectory
        self.processStart = processStart
        self.terminate = terminate
    }
}

@MainActor
@Observable
public final class ServerSupervisor: ServerSupervising {
    public static let autoStartKey = "calendrome-server-autostart"
    /// How long a spawned server gets to answer (main.rs waits 10 s).
    public static let startTimeout: Duration = .seconds(15)
    public static let pollStep: Duration = .milliseconds(200)

    public private(set) var state: SupervisorState = .idle
    public private(set) var didSpawn = false
    /// True once a spawn was tried this run: there is a log to show.
    public private(set) var didAttemptSpawn = false
    /// The node the last spawn used, for Settings.
    public private(set) var nodePath: String?
    /// The running server has another database open than the one this
    /// app is set to use. Never silent: the window says so.
    public private(set) var mismatch: DatabaseMismatch?
    /// This app's own server is still the one from before an update.
    public private(set) var updateAvailable = false
    /// "Later" on the update banner, for this launch.
    public var updateDismissed = false
    public private(set) var isRestarting = false
    /// Application Support for this launch; nil when there must be none.
    public let support: AppSupport?
    /// Runs after every attach or spawn settles (the MCP launcher is rewritten then).
    @ObservationIgnored public var onSettled: (@MainActor () -> Void)?

    @ObservationIgnored private weak var context: AppContext?
    @ObservationIgnored private let environment: SupervisorEnvironment
    @ObservationIgnored private let attachOnly: Bool
    @ObservationIgnored private let inert: Bool
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var watching = false
    @ObservationIgnored private var lastReachability: ServerReachability?

    /// - Parameters:
    ///   - attachOnly: `--no-supervisor`: never spawn.
    ///   - inert: fixtures, tests, snapshots: there is no server, so
    ///     nothing is probed either (the endpoint may well say 3737).
    public init(
        context: AppContext, environment: SupervisorEnvironment = .live, attachOnly: Bool = false, inert: Bool = false,
        support: AppSupport? = nil
    ) {
        self.support = support
        self.context = context
        self.environment = environment
        self.attachOnly = attachOnly
        self.inert = inert
    }

    public static let fixtureDatabase = "fixtures"

    public var autoStart: Bool {
        get { context?.prefs.bool(Self.autoStartKey, default: true) ?? true }
        set { context?.prefs.set(newValue, for: Self.autoStartKey) }
    }

    public var statusLine: String? {
        switch state {
        case .idle: nil
        case .checking: ShellCopy.Server.checking
        case .starting: ShellCopy.Server.starting
        case .waitingForSetup: ShellCopy.Server.waitingForSetup
        case .attached, .spawned: nil
        case .failed(let problem): problem.title
        }
    }

    /// The log a spawned server writes to.
    public var logURL: URL {
        let port = context?.endpoint.port ?? CalendromeAPI.defaultPort
        return FileManager.default.temporaryDirectory.appending(path: "calendrome-server-\(port).log")
    }

    /// Puts the supervisor in a state without probing: snapshots and tests.
    public func preview(
        _ state: SupervisorState, node: String? = nil, mismatch: DatabaseMismatch? = nil, updateAvailable: Bool = false
    ) {
        self.state = state
        self.mismatch = mismatch
        self.updateAvailable = updateAvailable
        nodePath = node
        if case .failed(.exited) = state { didAttemptSpawn = true }
    }

    // MARK: ServerSupervising

    /// Attach or spawn. Concurrent calls share one run.
    public func ensureRunning() async {
        if inert {
            if case .idle = state { state = .attached(db: Self.fixtureDatabase) }
            return
        }
        if let running {
            await running.value
            return
        }
        let task = Task { await self.run() }
        running = task
        await task.value
        running = nil
        watch()
    }

    private func run() async {
        guard let context else { return }
        let endpoint = context.endpoint
        state = .checking
        let probe = await Self.probe(endpoint.baseURL, week: context.clock.currentMonday, environment: environment)
        let source = self.source
        let database = configuredDatabase
        var node: URL?
        var scriptExists = false
        var missing: [String] = []
        if probe == .notListening, autoStart, !attachOnly, let source {
            switch source {
            case .bundled(let server):
                missing = server.missing(fileExists: environment.fileExists, isExecutable: environment.isExecutable)
                // First run: the database step of setup says where to start.
                if missing.isEmpty, endpoint.databaseOrigin == .fallback, context.layout.onboardingPresented {
                    state = .waitingForSetup
                    return
                }
            case .checkout:
                scriptExists = environment.fileExists(source.guiScript.path)
                if scriptExists { node = await environment.locateNode() }
            }
        }
        let step = ServerSupervisorLogic.decide(
            probe: probe, endpoint: endpoint, source: source, autoStart: autoStart && !attachOnly,
            scriptExists: scriptExists, missing: missing, node: node, database: database,
            baseEnvironment: processEnvironment(context),
            sandboxed: context.options.isSandboxed, sandboxHasSupport: support != nil, log: logURL
        )
        switch step {
        case .attach(let db):
            AppLog.debug("supervisor: attached to \(endpoint.baseURL.absoluteString), db \(db)")
            settle(db: db, context: context)
            await resync(context.store)
        case .fail(.outdated(let port, let detail)) where owned(port: port) != nil:
            state = .failed(.outdatedOwn(port: port, detail: detail))
        case .fail(let problem):
            AppLog.debug("supervisor: \(problem.title): \(problem.detail)")
            state = .failed(problem)
            mismatch = nil
        case .spawn(let request):
            await spawn(request, endpoint: endpoint, context: context)
        }
        onSettled?()
    }

    private func processEnvironment(_ context: AppContext) -> [String: String] {
        context.options.environment.isEmpty ? ProcessInfo.processInfo.environment : context.options.environment
    }

    // MARK: Whose server, which database

    /// This launch's spawn, kept even when there is no support directory.
    private var spawnedRecord: ServerRecord?

    /// The record of the server on `port` when this app started it (this
    /// launch or an earlier one) and that very process is still running.
    private func owned(port: Int) -> ServerRecord? {
        if let record = spawnedRecord, record.port == port, environment.isAlive(record.pid) { return record }
        guard let support, let text = environment.readText(support.serverRecord(port: port)),
              let record = try? JSONDecoder().decode(ServerRecord.self, from: Data(text.utf8)),
              record.isRunning(port: port, processStart: environment.processStart)
        else { return nil }
        return record
    }

    /// The pid of the running server, only when this app started it.
    public var ownedPID: Int32? {
        guard state.isUsable || state.problem?.offersRestart == true, let context else { return nil }
        return owned(port: context.endpoint.port)?.pid
    }

    /// A server answers with `db` open: say whose it is and whether it
    /// is the database this app is set to.
    private func settle(db: String, context: AppContext) {
        let endpoint = context.endpoint
        let record = owned(port: endpoint.port)
        state = record.map { .spawned(pid: $0.pid, db: db) } ?? .attached(db: db)
        let source = self.source
        let chosen = endpoint.databaseOrigin != .fallback
        // A checkout with nothing chosen runs on the server's own default: nothing to contradict.
        mismatch = chosen || source?.isBundled == true
            ? DatabaseMismatch.check(running: db, configured: configuredDatabase, chosen: chosen)
            : nil
        updateAvailable = record != nil && source?.isBundled == true && record?.version != bundledVersion
    }

    /// Where the server would be started from: the developer override,
    /// the server inside the app, a checkout found on its own.
    public var source: ServerSource? {
        guard let context else { return nil }
        let bundled = BundledServer.locate(
            bundle: Bundle.main.bundleURL, environment: processEnvironment(context), directoryExists: environment.fileExists
        )
        let override = context.endpoint.repoDirectory
        let discovered = override == nil && bundled == nil
            ? RepositoryLocator.guess(
                bundle: Bundle.main.bundleURL, environment: context.options.environment, fileExists: environment.fileExists
            )
            : nil
        return ServerSource.resolve(override: override, bundled: bundled, discovered: discovered)
    }

    /// The database a server started now would open.
    public var configuredDatabase: String? {
        guard let context else { return nil }
        return context.endpoint.databasePath ?? source?.defaultDatabase(support: support)
    }

    /// The VERSION of the server inside the app; nil for a checkout.
    public var bundledVersion: String? {
        guard case .bundled(let server) = source else { return nil }
        return BundleVersion.normalize(environment.readText(server.versionFile))
    }

    /// Names the database file (nil: back to the default). Nothing is
    /// copied or moved. A server this app started is restarted on it; a
    /// server it did not start keeps running and the window says so.
    public func chooseDatabase(_ path: String?) async {
        guard let context else { return }
        context.endpoint.chooseDatabase(path, prefs: context.prefs)
        switch state {
        case .attached(let db), .spawned(_, let db):
            settle(db: db, context: context)
            if mismatch != nil, ownedPID != nil { await restartOwnServer() }
            onSettled?()
        default:
            await ensureRunning()
        }
    }

    /// Sets the app to the database the running server already has open.
    public func adoptRunningDatabase() async {
        guard let db = state.database else { return }
        await chooseDatabase(db)
    }

    /// Stops the server this app started and starts the current one.
    /// Does nothing to a server it did not start. SIGTERM only.
    public func restartOwnServer() async {
        guard !isRestarting, let pid = ownedPID, let context else { return }
        isRestarting = true
        defer { isRestarting = false }
        AppLog.debug("supervisor: restarting own server pid \(pid)")
        environment.terminate(pid)
        var stopped = false
        for _ in 0..<50 where !stopped {
            await environment.sleep(.milliseconds(100))
            stopped = !environment.isAlive(pid)
        }
        guard stopped else {
            state = .failed(.wouldNotStop(pid: pid))
            return
        }
        spawnedRecord = nil
        didSpawn = false
        if let support { environment.remove(support.serverRecord(port: context.endpoint.port)) }
        updateAvailable = false
        updateDismissed = false
        await ensureRunning()
        await context.store.refetch()
    }

    private func spawn(_ request: ServerSpawnRequest, endpoint: ServerEndpoint, context: AppContext) async {
        state = .starting
        nodePath = request.node.path
        didAttemptSpawn = true
        // The default database's folder is made on demand; the file is the server's to create.
        if let support, let database = request.environment["CALENDROME_DB"],
           PathIdentity.same(database, support.defaultDatabase.path) {
            environment.makeDirectory(support.directory)
        }
        let pid: Int32
        do {
            pid = try environment.spawn(request)
        } catch {
            state = .failed(.spawnFailed(detail: ShellCopy.Server.spawnError(request.node.path, "\(error)")))
            return
        }
        AppLog.debug("supervisor: spawned pid \(pid): \(request.node.path) \(request.script.path) on :\(endpoint.port)")
        let steps = Int(Self.startTimeout / Self.pollStep)
        for _ in 0..<steps {
            await environment.sleep(Self.pollStep)
            let probe = await Self.probe(endpoint.baseURL, week: context.clock.currentMonday, environment: environment)
            switch probe {
            case .calendrome(let db):
                guard environment.isAlive(pid) else {
                    // Our child lost the port (EADDRINUSE) to a server
                    // somebody else started in the same moment.
                    AppLog.debug("supervisor: pid \(pid) exited; another server answers, db \(db)")
                    settle(db: db, context: context)
                    await resync(context.store)
                    return
                }
                didSpawn = true
                remember(pid: pid, request: request, endpoint: endpoint)
                settle(db: db, context: context)
                AppLog.debug("supervisor: server up, db \(db)")
                await resync(context.store)
                return
            case .outdated(let detail):
                state = .failed(.outdated(port: endpoint.port, detail: detail))
                return
            case .foreign(let detail):
                state = .failed(.portBusy(port: endpoint.port, detail: detail))
                return
            case .notListening:
                if !environment.isAlive(pid) {
                    state = .failed(.exited(log: environment.logTail(request.log)))
                    return
                }
            }
        }
        let seconds = Int(Self.startTimeout / .seconds(1))
        state = .failed(.timedOut(port: endpoint.port, seconds: seconds, log: environment.logTail(request.log)))
    }

    /// The server answers. A store that saw it down refetches now: the
    /// poller may never have noticed the gap, and the version stamp of a
    /// restarted server on the same database is unchanged.
    private func resync(_ store: AppStore) async {
        if case .down = store.reachability {
            await store.refetch()
        } else {
            await store.checkFreshness()
        }
    }

    /// Writes down the server just started, so a later launch knows it is ours.
    private func remember(pid: Int32, request: ServerSpawnRequest, endpoint: ServerEndpoint) {
        let record = ServerRecord(
            pid: pid, startedAt: environment.processStart(pid) ?? Date().timeIntervalSince1970, port: endpoint.port,
            version: bundledVersion, database: request.environment["CALENDROME_DB"], source: request.workingDirectory.path
        )
        spawnedRecord = record
        guard let support, let data = try? JSONEncoder().encode(record) else { return }
        try? environment.write(support.serverRecord(port: endpoint.port), data, 0o644)
    }

    /// The checkout the supervisor would spawn from, when it is one.
    public var resolvedRepository: URL? {
        if case .checkout(let url, _) = source { return url }
        return nil
    }

    // MARK: Probe

    /// `/api/version` first; when it is calendrome, the routes this app needs.
    public static func probe(_ base: URL, week: String, environment: SupervisorEnvironment) async -> ServerProbeResult {
        func url(_ path: String) -> URL { URL(string: path, relativeTo: base)?.absoluteURL ?? base }
        let version = ServerSupervisorLogic.classifyVersion(await environment.answer(url("/api/version")))
        guard case .calendrome = version else { return version }
        for path in ServerSupervisorLogic.requiredRoutes(week: week) {
            if let detail = ServerSupervisorLogic.classifyRoute(path, await environment.answer(url(path))) {
                return .outdated(detail: detail)
            }
        }
        return version
    }

    // MARK: Mid-session: the server died or came back

    /// Follows `store.reachability`. Down: try to bring it back (once per
    /// transition). Up again: re-check the build, since a restart may
    /// have changed it.
    private func watch() {
        guard !watching, let store = context?.store else { return }
        watching = true
        lastReachability = store.reachability
        observe(store)
    }

    private func observe(_ store: AppStore) {
        withObservationTracking {
            _ = store.reachability
        } onChange: { [weak self, weak store] in
            Task { @MainActor in
                guard let self, let store else { return }
                self.reachabilityChanged(store.reachability)
                self.observe(store)
            }
        }
    }

    private func reachabilityChanged(_ now: ServerReachability) {
        let before = lastReachability
        lastReachability = now
        guard now != before else { return }
        switch now {
        case .down:
            AppLog.debug("supervisor: server went away")
            Task { await ensureRunning() }
        case .up:
            if case .down = before {
                AppLog.debug("supervisor: server is back")
                Task { await ensureRunning() }
            }
        case .connecting:
            break
        }
    }
}

// MARK: Live I/O

extension SupervisorEnvironment {
    public static let live = SupervisorEnvironment(
        answer: { await LiveServerIO.answer($0) },
        fileExists: { FileManager.default.fileExists(atPath: $0) },
        locateNode: { await LiveServerIO.locateNode() },
        spawn: { try LiveServerIO.spawn($0) },
        isAlive: { LiveServerIO.isAlive($0) },
        logTail: { LiveServerIO.tail($0) },
        isExecutable: { FileManager.default.isExecutableFile(atPath: $0) },
        readText: { try? String(contentsOf: $0, encoding: .utf8) },
        write: { try LiveServerIO.write($0, $1, permissions: $2) },
        remove: { try? FileManager.default.removeItem(at: $0) },
        makeDirectory: { try? FileManager.default.createDirectory(at: $0, withIntermediateDirectories: true) },
        processStart: { LiveServerIO.processStart($0) },
        terminate: { _ = kill($0, SIGTERM) }
    )
}

enum LiveServerIO {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 2
        configuration.timeoutIntervalForResource = 3
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    static func answer(_ url: URL) async -> ProbeAnswer {
        do {
            let (data, response) = try await session.data(from: url)
            return .http(status: (response as? HTTPURLResponse)?.statusCode ?? 0, body: data)
        } catch let error as URLError where error.code == .timedOut {
            return .timedOut
        } catch let error as URLError where error.code == .badServerResponse || error.code == .cannotParseResponse {
            // Something accepted the connection and did not speak HTTP.
            return .garbled
        } catch {
            return .refused
        }
    }

    /// `CALENDROME_NODE`, then the login shell's answer, then the usual places.
    static func locateNode() async -> URL? {
        let files = FileManager.default
        if let raw = ProcessInfo.processInfo.environment["CALENDROME_NODE"], files.isExecutableFile(atPath: raw) {
            return URL(fileURLWithPath: raw)
        }
        if let path = await shellWhich("node"), files.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        let home = NSHomeDirectory()
        let nvm = (try? files.contentsOfDirectory(atPath: "\(home)/.nvm/versions/node")) ?? []
        return NodeLocator.candidates(home: home, nvmVersions: nvm)
            .first { files.isExecutableFile(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
    }

    /// Where the terminal's command lives: an absolute path as it is,
    /// else the login shell's answer for its first word.
    static func locateCommand(_ line: String) async -> String? {
        guard let name = line.split(separator: " ").first.map(String.init),
              name.allSatisfy({ $0.isLetter || $0.isNumber || "._/-~".contains($0) })
        else { return nil }
        if name.hasPrefix("/") || name.hasPrefix("~") {
            let path = (name as NSString).expandingTildeInPath
            return FileManager.default.isExecutableFile(atPath: path) ? path : nil
        }
        return await shellWhich(name)
    }

    /// `$SHELL -ilc 'command -v <name>'`, `timeout` seconds at most.
    ///
    /// The limit is on the read, not only on the shell: an rc file that
    /// leaves something running with the pipe open never sends
    /// end-of-file, and an interactive zsh ignores SIGTERM.
    static func shellWhich(_ name: String, timeout: TimeInterval = 5) async -> String? {
        await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: shellWhichBlocking(name, timeout: timeout))
            }
        }
    }

    private static func shellWhichBlocking(_ name: String, timeout: TimeInterval) -> String? {
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell)
        process.arguments = ["-ilc", "command -v \(name)"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice

        let output = ShellOutput()
        let finished = DispatchSemaphore(value: 0)
        let reader = pipe.fileHandleForReading
        reader.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                finished.signal()
            } else {
                output.append(chunk)
            }
        }
        // The shell is gone but something it started holds the pipe:
        // what it printed is already here, so stop waiting soon after.
        process.terminationHandler = { _ in
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { finished.signal() }
        }
        do { try process.run() } catch {
            reader.readabilityHandler = nil
            return nil
        }
        if finished.wait(timeout: .now() + timeout) == .timedOut, process.isRunning {
            kill(process.processIdentifier, SIGKILL)
        }
        reader.readabilityHandler = nil
        return NodeLocator.parse(shellOutput: String(decoding: output.data, as: UTF8.self), command: name)
    }

    private final class ShellOutput: @unchecked Sendable {
        private let lock = NSLock()
        private var buffer = Data()
        func append(_ chunk: Data) { lock.withLock { buffer.append(chunk) } }
        var data: Data { lock.withLock { buffer } }
    }

    struct SpawnError: Error, CustomStringConvertible {
        var code: Int32
        var description: String { String(cString: strerror(code)) }
    }

    /// posix_spawn in its own session, so the server outlives the app and
    /// never gets the app's signals. stdin is /dev/null, output goes to the log.
    static func spawn(_ request: ServerSpawnRequest) throws -> Int32 {
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&actions, 1, request.log.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        posix_spawn_file_actions_adddup2(&actions, 1, 2)
        posix_spawn_file_actions_addchdir(&actions, request.workingDirectory.path)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))

        let arguments = [request.node.path, request.script.path]
        let argv: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) } + [nil]
        let envp: [UnsafeMutablePointer<CChar>?] = request.environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            for pointer in argv + envp { free(pointer) }
        }
        var pid: pid_t = 0
        let code = posix_spawn(&pid, request.node.path, &actions, &attributes, argv, envp)
        guard code == 0 else { throw SpawnError(code: code) }
        reapWhenExited(pid)
        return pid
    }

    /// The server is never stopped by the app, but it is the app's child:
    /// when something else stops it, collect it so it does not stay
    /// `<defunct>` until the app quits.
    private static func reapWhenExited(_ pid: pid_t) {
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .global(qos: .utility))
        source.setEventHandler {
            var status: Int32 = 0
            _ = waitpid(pid, &status, WNOHANG)
            source.cancel()
        }
        source.resume()
    }

    static func isAlive(_ pid: Int32) -> Bool {
        // A child that exited stays a zombie until reaped: reap it here.
        var status: Int32 = 0
        if waitpid(pid, &status, WNOHANG) == pid { return false }
        return kill(pid, 0) == 0
    }

    static func write(_ url: URL, _ data: Data, permissions: Int) throws {
        let files = FileManager.default
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        try files.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
    }

    /// The start time of `pid` from the kernel; nil when it is not running.
    static func processStart(_ pid: Int32) -> Double? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&name, 4, &info, &size, nil, 0) == 0, size > 0, info.kp_proc.p_pid == pid,
              info.kp_proc.p_stat != SZOMB
        else { return nil }
        let start = info.kp_proc.p_starttime
        return Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000
    }

    static func tail(_ url: URL, lines: Int = 6) -> String? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let all = text.split(whereSeparator: \.isNewline).suffix(lines).joined(separator: "\n")
        return all.isEmpty ? nil : all
    }
}
