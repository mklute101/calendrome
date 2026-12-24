// The downloaded app: the server inside the bundle, the database
// choice, whose server is running, and connecting Claude Code. Pure
// decisions and scripted I/O: no process, no socket, no real directory.

import Foundation
import Testing
@testable import CalendromeKit
@testable import CalendromeUI

/// Disk, processes and the port, scripted.
final class BundleWorld: @unchecked Sendable {
    static let server = "/app/Calendrome.app/Contents/Resources/server"
    static let support = AppSupport(directory: URL(fileURLWithPath: "/support", isDirectory: true))
    static let version = "0.5.0\nv22.12.0\nabc1234"

    private let lock = NSLock()
    var files: Set<String> = Set(BundledServer.requiredFiles.map { "\(BundleWorld.server)/\($0)" })
    var texts: [String: String] = ["\(BundleWorld.server)/VERSION": BundleWorld.version + "\n"]
    var listeningDB: String?
    var routeStatus: [String: Int] = [:]
    var starts: [Int32: Double] = [:]
    var terminated: [Int32] = []
    var spawned: [ServerSpawnRequest] = []
    var removed: [String] = []
    /// A server told to stop does.
    var obeysTerminate = true

    var environment: SupervisorEnvironment {
        SupervisorEnvironment(
            answer: { [self] url in
                lock.withLock {
                    guard let db = listeningDB else { return .refused }
                    if url.path == "/api/version" { return .http(status: 200, body: Data(#"{"db":"\#(db)","stamp":"1"}"#.utf8)) }
                    return .http(status: routeStatus[url.path] ?? 200, body: Data("{}".utf8))
                }
            },
            fileExists: { [self] path in lock.withLock { files.contains(path) } },
            locateNode: { URL(fileURLWithPath: "/opt/homebrew/bin/node") },
            spawn: { [self] request in
                lock.withLock {
                    spawned.append(request)
                    let pid = Int32(5000 + spawned.count)
                    starts[pid] = 1000 + Double(spawned.count)
                    listeningDB = request.environment["CALENDROME_DB"] ?? "\(request.workingDirectory.path)/calendrome.db"
                    return pid
                }
            },
            isAlive: { [self] pid in lock.withLock { starts[pid] != nil } },
            sleep: { _ in },
            readText: { [self] url in lock.withLock { texts[url.path] } },
            write: { [self] url, data, _ in lock.withLock { texts[url.path] = String(decoding: data, as: UTF8.self) } },
            remove: { [self] url in lock.withLock { texts[url.path] = nil; removed.append(url.path) } },
            processStart: { [self] pid in lock.withLock { starts[pid] } },
            terminate: { [self] pid in
                lock.withLock {
                    terminated.append(pid)
                    if obeysTerminate {
                        starts[pid] = nil
                        listeningDB = nil
                    }
                }
            }
        )
    }
}

@MainActor
@Suite struct ShellBundleTests {
    static var contexts: [AppContext] = []
    static let bundled = BundledServer(root: URL(fileURLWithPath: BundleWorld.server, isDirectory: true))
    static let log = URL(fileURLWithPath: "/tmp/server.log")

    func supervisor(
        _ world: BundleWorld, database: String? = nil, repo: URL? = nil, support: AppSupport? = BundleWorld.support,
        bundle: Bool = true
    ) throws -> (ServerSupervisor, AppContext) {
        let environment = bundle ? [BundledServer.environmentKey: BundleWorld.server] : ["CALENDROME_TEST": "1"]
        let context = try AppContext.fixtures(options: LaunchOptions(environment: environment), registersFeatures: false)
        Self.contexts.append(context)
        context.endpoint = ServerEndpoint(port: 3855, repoDirectory: repo, databasePath: database, databaseOrigin: .settings)
        return (ServerSupervisor(context: context, environment: world.environment, support: support), context)
    }

    // MARK: Where the server comes from

    @Test func theOverrideBeatsTheBundleWhichBeatsADiscoveredCheckout() {
        let override = URL(fileURLWithPath: "/dev/calendrome")
        let found = URL(fileURLWithPath: "/found/calendrome")
        #expect(ServerSource.resolve(override: override, bundled: Self.bundled, discovered: found) == .checkout(override, origin: .override))
        #expect(ServerSource.resolve(override: nil, bundled: Self.bundled, discovered: found) == .bundled(Self.bundled))
        #expect(ServerSource.resolve(override: nil, bundled: nil, discovered: found) == .checkout(found, origin: .discovered))
        #expect(ServerSource.resolve(override: nil, bundled: nil, discovered: nil) == nil)
    }

    @Test func aBundleIsFoundInTheAppOrWhereTheEnvironmentSays() {
        let app = URL(fileURLWithPath: "/app/Calendrome.app")
        let inside = BundledServer.locate(bundle: app, environment: [:]) { $0 == BundleWorld.server }
        #expect(inside?.root.path == BundleWorld.server)
        #expect(inside?.node.path == BundleWorld.server + "/node")
        #expect(inside?.mcpScript.path == BundleWorld.server + "/dist/src/mcp/server.js")
        #expect(BundledServer.locate(bundle: app, environment: [:]) { _ in false } == nil)
        let staged = BundledServer.locate(bundle: app, environment: [BundledServer.environmentKey: "/staged"]) { _ in false }
        #expect(staged?.root.path == "/staged")
    }

    @Test func aDamagedBundleNamesWhatIsMissing() {
        let whole = Self.bundled.missing(fileExists: { _ in true }, isExecutable: { _ in true })
        #expect(whole.isEmpty)
        let noNode = Self.bundled.missing(fileExists: { _ in true }, isExecutable: { _ in false })
        #expect(noNode == ["node"])
        let gutted = Self.bundled.missing(fileExists: { !$0.hasSuffix("node_modules") && !$0.hasSuffix("VERSION") }, isExecutable: { _ in true })
        #expect(gutted == ["node_modules", "VERSION"])
        #expect(ServerProblem.bundleDamaged(missing: gutted).detail.contains("node_modules, VERSION"))
        #expect(ServerProblem.bundleDamaged(missing: gutted).detail.contains("database is not in the app"))
    }

    func decide(
        missing: [String] = [], database: String? = "/support/calendrome.db", sandboxed: Bool = false,
        sandboxHasSupport: Bool = false, chosen: String? = nil
    ) -> SupervisorStep {
        ServerSupervisorLogic.decide(
            probe: .notListening, endpoint: ServerEndpoint(port: 3855, databasePath: chosen),
            source: .bundled(Self.bundled), autoStart: true, scriptExists: false, missing: missing, node: nil,
            database: database, baseEnvironment: ["PATH": "/bin"], sandboxed: sandboxed,
            sandboxHasSupport: sandboxHasSupport, log: Self.log
        )
    }

    @Test func theBundledServerRunsOnItsOwnNodeWithTheDatabaseNamed() {
        guard case .spawn(let request) = decide() else {
            Issue.record("expected a spawn")
            return
        }
        #expect(request.node.path == BundleWorld.server + "/node")
        #expect(request.script.path == BundleWorld.server + "/dist/src/gui/server.js")
        #expect(request.environment["CALENDROME_DB"] == "/support/calendrome.db")
        #expect(request.environment["CALENDROME_GUI_PORT"] == "3855")
    }

    @Test func aBundledServerNeverStartsDamagedOrWithoutADatabase() {
        #expect(decide(missing: ["node"]) == .fail(.bundleDamaged(missing: ["node"])))
        // No database named: the server would make one inside the app bundle.
        #expect(decide(database: nil) == .fail(.spawnFailed(detail: ShellCopy.Server.noDatabaseLocation)))
        #expect(decide(sandboxed: true) == .fail(.spawnFailed(detail: ShellCopy.Server.sandboxNeedsDatabase)))
        guard case .spawn = decide(sandboxed: true, sandboxHasSupport: true) else {
            Issue.record("a sandbox with its own support directory may spawn")
            return
        }
    }

    // MARK: Directories and paths

    @Test func applicationSupportIsOnlyRealForTheRealApp() {
        #expect(AppSupport.resolve(environment: [:], isRealApp: false) == nil)
        let real = AppSupport.resolve(environment: [:], isRealApp: true, home: "/Users/sam")
        #expect(real?.defaultDatabase.path == "/Users/sam/Library/Application Support/Calendrome/calendrome.db")
        #expect(real?.launcher.path == "/Users/sam/Library/Application Support/Calendrome/bin/calendrome-mcp")
        let moved = AppSupport.resolve(environment: [AppSupport.environmentKey: "/tmp/x"], isRealApp: true)
        #expect(moved?.directory.path == "/tmp/x")
        #expect(AppSupport.resolve(environment: [AppSupport.environmentKey: "/tmp/x"], isRealApp: false)?.serverRecord(port: 3900).path == "/tmp/x/server-3900.json")
    }

    @Test func theDefaultDatabaseIsNeverInsideTheApp() {
        #expect(ServerSource.bundled(Self.bundled).defaultDatabase(support: BundleWorld.support) == "/support/calendrome.db")
        #expect(ServerSource.bundled(Self.bundled).defaultDatabase(support: nil) == nil)
        let checkout = ServerSource.checkout(URL(fileURLWithPath: "/dev/calendrome"), origin: .override)
        #expect(checkout.defaultDatabase(support: BundleWorld.support) == "/dev/calendrome/calendrome.db")
    }

    @Test func twoSpellingsOfOneFileAreNotAMismatch() {
        let identity: (String) -> String = { $0.replacingOccurrences(of: "/private/tmp", with: "/tmp") }
        #expect(DatabaseMismatch.check(running: "/private/tmp/a.db", configured: "/tmp/a.db", chosen: true, canonical: identity) == nil)
        #expect(DatabaseMismatch.check(running: "/tmp/a.db", configured: nil, chosen: false, canonical: identity) == nil)
        let mismatch = DatabaseMismatch.check(running: "/tmp/a.db", configured: "/tmp/b.db", chosen: true, canonical: identity)
        #expect(mismatch == DatabaseMismatch(running: "/tmp/a.db", configured: "/tmp/b.db", chosen: true))
        #expect(PathIdentity.canonical("/tmp/../tmp/x.db") == PathIdentity.canonical("/private/tmp/x.db"))
    }

    @Test func aRecordedServerIsOursOnlyWhileThatVeryProcessRuns() {
        let record = ServerRecord(pid: 77, startedAt: 1000, port: 3855, version: nil, database: nil, source: "/x")
        #expect(record.isRunning(port: 3855) { _ in 1000.4 })
        // The pid was reused by something else.
        #expect(!record.isRunning(port: 3855) { _ in 2000 })
        #expect(!record.isRunning(port: 3855) { _ in nil })
        #expect(!record.isRunning(port: 3856) { _ in 1000 })
    }

    // MARK: The supervisor

    @Test func aNewUserGetsTheBundledServerOnTheDefaultDatabase() async throws {
        let world = BundleWorld()
        let (supervisor, _) = try supervisor(world)
        await supervisor.ensureRunning()
        #expect(supervisor.state == .spawned(pid: 5001, db: "/support/calendrome.db"))
        #expect(world.spawned.first?.node.path == BundleWorld.server + "/node")
        #expect(supervisor.mismatch == nil)
        #expect(supervisor.ownedPID == 5001)
        let record = try #require(world.texts["/support/server-3855.json"])
        let decoded = try JSONDecoder().decode(ServerRecord.self, from: Data(record.utf8))
        #expect(decoded.version == BundleWorld.version)
        #expect(decoded.database == "/support/calendrome.db")
    }

    @Test func theNextLaunchKnowsItsOwnServerAndRestartsOnlyThat() async throws {
        let world = BundleWorld()
        let (first, _) = try supervisor(world)
        await first.ensureRunning()
        // A new launch of the app: same disk, same process table.
        let (second, _) = try supervisor(world)
        await second.ensureRunning()
        #expect(second.state == .spawned(pid: 5001, db: "/support/calendrome.db"))
        #expect(!second.updateAvailable)
        await second.restartOwnServer()
        #expect(world.terminated == [5001])
        #expect(second.state == .spawned(pid: 5002, db: "/support/calendrome.db"))
        #expect(world.removed == ["/support/server-3855.json"])
    }

    @Test func aServerSomeoneElseStartedIsNeverStopped() async throws {
        let world = BundleWorld()
        world.listeningDB = "/support/calendrome.db"
        world.starts[900] = 50
        let (supervisor, _) = try supervisor(world)
        await supervisor.ensureRunning()
        #expect(supervisor.state == .attached(db: "/support/calendrome.db"))
        #expect(supervisor.ownedPID == nil)
        await supervisor.restartOwnServer()
        #expect(world.terminated.isEmpty)
        // A stale record whose pid now belongs to another process is not ownership either.
        world.texts["/support/server-3855.json"] = #"{"pid":900,"startedAt":10,"port":3855,"source":"/x"}"#
        await supervisor.ensureRunning()
        #expect(supervisor.ownedPID == nil)
        await supervisor.restartOwnServer()
        #expect(world.terminated.isEmpty)
    }

    @Test func aServerThatWillNotStopIsReportedNotForced() async throws {
        let world = BundleWorld()
        let (supervisor, _) = try supervisor(world)
        await supervisor.ensureRunning()
        world.obeysTerminate = false
        await supervisor.restartOwnServer()
        #expect(world.terminated == [5001])
        #expect(supervisor.state == .failed(.wouldNotStop(pid: 5001)))
        #expect(world.spawned.count == 1)
    }

    @Test func anUpdatedAppOffersToRestartItsOlderServer() async throws {
        let world = BundleWorld()
        let (first, _) = try supervisor(world)
        await first.ensureRunning()
        world.texts["\(BundleWorld.server)/VERSION"] = "0.6.0\nv22.12.0\ndef5678\n"
        let (second, _) = try supervisor(world)
        await second.ensureRunning()
        #expect(second.updateAvailable)
        #expect(ServerBanner(state: second.state, reachability: .up, connecting: "", updateAvailable: true) == .updated)
        // Too old to use at all: the restart is offered instead of "quit whatever started it".
        world.routeStatus["/api/week-plan"] = 404
        await second.ensureRunning()
        #expect(second.state == .failed(.outdatedOwn(port: 3855, detail: ShellCopy.Server.probeMissingRoute("/api/week-plan"))))
        #expect(second.state.problem?.offersRestart == true)
        world.routeStatus = [:]
        await second.restartOwnServer()
        #expect(second.state == .spawned(pid: 5002, db: "/support/calendrome.db"))
        #expect(!second.updateAvailable)
    }

    @Test func aForeignOutdatedServerGetsNoRestartButton() async throws {
        let world = BundleWorld()
        world.listeningDB = "/x.db"
        world.routeStatus["/api/week-plan"] = 404
        let (supervisor, _) = try supervisor(world)
        await supervisor.ensureRunning()
        #expect(supervisor.state.problem?.offersRestart == false)
        #expect(supervisor.ownedPID == nil)
    }

    @Test func attachingToAnotherDatabaseIsSaidNotHidden() async throws {
        let world = BundleWorld()
        world.listeningDB = "/dev/calendrome/calendrome.db"
        let (supervisor, context) = try supervisor(world, database: "/chosen/mine.db")
        await supervisor.ensureRunning()
        #expect(supervisor.mismatch == DatabaseMismatch(running: "/dev/calendrome/calendrome.db", configured: "/chosen/mine.db", chosen: true))
        #expect(ServerBanner(state: supervisor.state, reachability: .up, connecting: "", mismatch: supervisor.mismatch) == .mismatch(supervisor.mismatch!))
        // Adopting names the running file; nothing is stopped or copied.
        await supervisor.adoptRunningDatabase()
        #expect(supervisor.mismatch == nil)
        #expect(context.endpoint.databasePath == "/dev/calendrome/calendrome.db")
        #expect(world.terminated.isEmpty && world.spawned.isEmpty)
    }

    @Test func nothingChosenYetIsItsOwnWarning() async throws {
        let world = BundleWorld()
        world.listeningDB = "/dev/calendrome/calendrome.db"
        let (supervisor, _) = try supervisor(world)
        await supervisor.ensureRunning()
        #expect(supervisor.mismatch?.chosen == false)
        #expect(supervisor.mismatch?.configured == "/support/calendrome.db")
    }

    @Test func changingTheDatabaseRestartsOnlyAnOwnedServer() async throws {
        let world = BundleWorld()
        let (supervisor, _) = try supervisor(world)
        await supervisor.ensureRunning()
        await supervisor.chooseDatabase("/elsewhere/plan.db")
        #expect(world.terminated == [5001])
        #expect(supervisor.state == .spawned(pid: 5002, db: "/elsewhere/plan.db"))
        #expect(world.spawned.last?.environment["CALENDROME_DB"] == "/elsewhere/plan.db")
        #expect(supervisor.mismatch == nil)
    }

    @Test func firstRunWaitsForTheDatabaseStep() async throws {
        let world = BundleWorld()
        let (supervisor, context) = try supervisor(world)
        context.layout.onboardingPresented = true
        await supervisor.ensureRunning()
        #expect(supervisor.state == .waitingForSetup)
        #expect(world.spawned.isEmpty)
        #expect(ServerBanner(state: supervisor.state, reachability: .down(message: "x"), connecting: "") == .hidden)
        await supervisor.chooseDatabase("/support/calendrome.db")
        #expect(supervisor.state == .spawned(pid: 5001, db: "/support/calendrome.db"))
    }

    @Test func aDeveloperOverrideStillRunsTheCheckout() async throws {
        let world = BundleWorld()
        world.files.insert("/dev/calendrome/dist/src/gui/server.js")
        let (supervisor, _) = try supervisor(world, repo: URL(fileURLWithPath: "/dev/calendrome"))
        await supervisor.ensureRunning()
        #expect(world.spawned.first?.node.path == "/opt/homebrew/bin/node")
        #expect(world.spawned.first?.script.path == "/dev/calendrome/dist/src/gui/server.js")
        #expect(supervisor.bundledVersion == nil)
    }

    // MARK: Onboarding

    @Test func theDatabaseStepShowsOnlyWhenThereIsSomethingToAsk() {
        let asked = OnboardingFlow.steps(serverReady: false, notifications: .authorized, databaseNeeded: true)
        #expect(asked == [.welcome, .database, .server, .setup, .claude, .handoff])
        #expect(!OnboardingFlow.steps(serverReady: true, notifications: .authorized).contains(.database))
    }

    // MARK: Connect Claude Code

    static let launcher = "/support/bin/calendrome-mcp"
    static let claude = "/usr/local/bin/claude"

    @Test func aFreshClaudeGetsTheLauncherTheMarketplaceAndThePlugin() {
        let plan = ClaudeConnectPlanner.connect(state: ClaudeState(claudePath: Self.claude), launcher: Self.launcher, replaceExisting: false)
        #expect(plan.steps == [
            .writeLauncher(path: Self.launcher),
            .claude(["mcp", "add", "-s", "user", "calendrome", "--", Self.launcher]),
            .claude(["plugin", "marketplace", "add", "mklute101/calendrome"]),
            .claude(["plugin", "install", "calendrome@mklute101-calendrome"]),
        ])
        #expect(plan.existing == nil && !plan.isNoOp)
        #expect(plan.steps[1].display == "claude mcp add -s user calendrome -- /support/bin/calendrome-mcp")
        let spaced = ConnectStep.claude(["mcp", "add", "--", "/Users/sam/Library/Application Support/Calendrome/bin/calendrome-mcp"])
        #expect(spaced.display.hasSuffix("-- '/Users/sam/Library/Application Support/Calendrome/bin/calendrome-mcp'"))
    }

    @Test func connectingTwiceChangesNothing() {
        let connected = ClaudeState(
            claudePath: Self.claude, registration: MCPRegistration(command: Self.launcher), pluginInstalled: true, marketplaceAdded: true
        )
        let plan = ClaudeConnectPlanner.connect(state: connected, launcher: Self.launcher, replaceExisting: true)
        #expect(plan.steps == [.writeLauncher(path: Self.launcher)])
        #expect(plan.isNoOp && plan.existing == nil)
        // Half done (the plugin install failed last time): only the rest.
        let half = ClaudeState(claudePath: Self.claude, registration: MCPRegistration(command: Self.launcher), marketplaceAdded: true)
        #expect(ClaudeConnectPlanner.connect(state: half, launcher: Self.launcher, replaceExisting: false).steps.last
            == .claude(["plugin", "install", "calendrome@mklute101-calendrome"]))
        #expect(ClaudeConnectPlanner.connect(state: half, launcher: Self.launcher, replaceExisting: false).steps.count == 2)
    }

    @Test func anExistingRegistrationIsShownAndOnlyReplacedWhenAsked() {
        let theirs = MCPRegistration(command: "node", args: ["/dev/calendrome/dist/src/mcp/server.js"])
        let state = ClaudeState(claudePath: Self.claude, registration: theirs, pluginInstalled: true)
        let kept = ClaudeConnectPlanner.connect(state: state, launcher: Self.launcher, replaceExisting: false)
        #expect(kept.existing == theirs && !kept.replaces && kept.isNoOp)
        let replaced = ClaudeConnectPlanner.connect(state: state, launcher: Self.launcher, replaceExisting: true)
        #expect(replaced.replaces)
        #expect(replaced.steps.dropFirst() == [
            .claude(["mcp", "remove", "-s", "user", "calendrome"]),
            .claude(["mcp", "add", "-s", "user", "calendrome", "--", Self.launcher]),
        ])
        // Disconnect puts the old one back, and leaves a plugin Connect did not install.
        let record = ClaudeConnectPlanner.record(nil, after: replaced, state: state)
        #expect(record.previous == theirs && record.registered && !record.installedPlugin)
        let after = ClaudeState(claudePath: Self.claude, registration: MCPRegistration(command: Self.launcher), pluginInstalled: true)
        #expect(ClaudeConnectPlanner.disconnect(state: after, record: record, launcher: Self.launcher) == [
            .claude(["mcp", "remove", "-s", "user", "calendrome"]),
            .claude(["mcp", "add", "-s", "user", "calendrome", "--", "node", "/dev/calendrome/dist/src/mcp/server.js"]),
        ])
    }

    @Test func disconnectUndoesOnlyWhatConnectDid() {
        let fresh = ClaudeState(claudePath: Self.claude)
        let plan = ClaudeConnectPlanner.connect(state: fresh, launcher: Self.launcher, replaceExisting: false)
        let record = ClaudeConnectPlanner.record(nil, after: plan, state: fresh)
        let connected = ClaudeState(
            claudePath: Self.claude, registration: MCPRegistration(command: Self.launcher), pluginInstalled: true, marketplaceAdded: true
        )
        #expect(ClaudeConnectPlanner.disconnect(state: connected, record: record, launcher: Self.launcher) == [
            .claude(["mcp", "remove", "-s", "user", "calendrome"]),
            .claude(["plugin", "uninstall", "calendrome@mklute101-calendrome"]),
            .claude(["plugin", "marketplace", "remove", "mklute101-calendrome"]),
        ])
        // No record: the user's own registration and plugin are not ours to remove.
        let own = ClaudeState(claudePath: Self.claude, registration: MCPRegistration(command: "node", args: ["/x/dist/src/mcp/server.js"]), pluginInstalled: true)
        #expect(ClaudeConnectPlanner.disconnect(state: own, record: nil, launcher: Self.launcher).isEmpty)
    }

    @Test func claudeOnAnotherDatabaseIsCaught() {
        let identity: (String) -> String = { $0 }
        let checkout = ClaudeState(claudePath: Self.claude, registration: MCPRegistration(command: "node", args: ["/dev/calendrome/dist/src/mcp/server.js"]))
        #expect(ClaudeConnectPlanner.databaseCheck(state: checkout, launcher: Self.launcher, launcherDatabase: nil, app: "/support/calendrome.db", canonical: identity)
            == .different(claude: "/dev/calendrome/calendrome.db", app: "/support/calendrome.db"))
        #expect(ClaudeConnectPlanner.databaseCheck(state: checkout, launcher: Self.launcher, launcherDatabase: nil, app: "/dev/calendrome/calendrome.db", canonical: identity) == .same)
        let env = ClaudeState(claudePath: Self.claude, registration: MCPRegistration(command: "node", args: ["/x/dist/src/mcp/server.js"], environment: ["CALENDROME_DB": "/data/a.db"]))
        #expect(ClaudeConnectPlanner.databaseCheck(state: env, launcher: Self.launcher, launcherDatabase: nil, app: "/data/a.db", canonical: identity) == .same)
        let ours = ClaudeState(claudePath: Self.claude, registration: MCPRegistration(command: Self.launcher))
        #expect(ClaudeConnectPlanner.databaseCheck(state: ours, launcher: Self.launcher, launcherDatabase: "/old.db", app: "/new.db", canonical: identity)
            == .different(claude: "/old.db", app: "/new.db"))
        let opaque = ClaudeState(claudePath: Self.claude, registration: MCPRegistration(command: "npx", args: ["calendrome"]))
        #expect(ClaudeConnectPlanner.databaseCheck(state: opaque, launcher: Self.launcher, launcherDatabase: nil, app: "/a.db", canonical: identity) == .unknown)
        #expect(ClaudeConnectPlanner.databaseCheck(state: ClaudeState(claudePath: Self.claude), launcher: Self.launcher, launcherDatabase: nil, app: "/a.db") == .notRegistered)
    }

    @Test func whatTheCLIPrintsIsRead() {
        let output = """
        calendrome:
          Scope: User config (available in all your projects)
          Status: - Not checked (folder not trusted; run `claude` here)
          Type: stdio
          Command: /Users/sam/Library/Application Support/Calendrome/bin/calendrome-mcp
          Args: --flag
          Environment:
            CALENDROME_DB=/x/y.db

        To remove this server, run: claude mcp remove calendrome -s user
        """
        let registration = ClaudeOutput.registration(output)
        #expect(registration == MCPRegistration(
            scope: "user", command: "/Users/sam/Library/Application Support/Calendrome/bin/calendrome-mcp",
            args: ["--flag"], environment: ["CALENDROME_DB": "/x/y.db"]
        ))
        #expect(ClaudeOutput.registration(#"No MCP server named "calendrome". Run `claude mcp add` to add one."#) == nil)
        #expect(ClaudeOutput.registration("calendrome:\n  Scope: Local config (private to you in this project)\n  Command: node\n  Args: a b")?.scope == "local")
        #expect(ClaudeOutput.pluginInstalled(#"[{"id":"cc-plugin-verbs@builtin"},{"id":"calendrome@mklute101-calendrome","version":"0.4.1"}]"#))
        #expect(!ClaudeOutput.pluginInstalled(#"[{"id":"calendrome@some-fork"}]"#))
        #expect(!ClaudeOutput.pluginInstalled("not json"))
        #expect(ClaudeOutput.marketplaceAdded(#"warning\n[{"name":"mklute101-calendrome","source":"github"}]"#))
        #expect(!ClaudeOutput.marketplaceAdded("[]"))
    }

    @Test func theLauncherQuotesItsPathsAndSaysItsDatabase() {
        let script = ClaudeLauncher.script(
            node: "/Applications/Calendrome.app/Contents/Resources/server/node",
            mcpScript: "/Applications/Calendrome.app/Contents/Resources/server/dist/src/mcp/server.js",
            database: "/Users/sam/Library/Application Support/Calendrome/it's.db"
        )
        #expect(script.hasPrefix("#!/bin/sh\n"))
        #expect(script.contains("exec '/Applications/Calendrome.app/Contents/Resources/server/node' '/Applications/Calendrome.app/Contents/Resources/server/dist/src/mcp/server.js' \"$@\""))
        #expect(script.contains(#"CALENDROME_DB='/Users/sam/Library/Application Support/Calendrome/it'\''s.db'"#))
        #expect(ClaudeLauncher.database(in: script) == "/Users/sam/Library/Application Support/Calendrome/it's.db")
        #expect(ClaudeLauncher.database(in: "#!/bin/sh\nexec node x") == nil)
    }

    // MARK: The connection, over a scripted claude

    final class FakeClaude: @unchecked Sendable {
        private let lock = NSLock()
        var calls: [[String]] = []
        var written: [String: String] = [:]
        var registered: String?
        var plugin = false
        var failing: String?

        var io: ClaudeIO {
            ClaudeIO(
                locate: { _ in "/usr/local/bin/claude" },
                run: { [self] _, arguments in
                    lock.withLock {
                        calls.append(arguments)
                        if let failing, arguments.contains(failing) { return CommandResult(status: 1, output: "no network") }
                        switch arguments.prefix(2).joined(separator: " ") {
                        case "mcp get":
                            guard let registered else { return CommandResult(status: 1, output: "No MCP server named") }
                            return CommandResult(status: 0, output: "calendrome:\n  Scope: User config\n  Command: \(registered)\n")
                        case "mcp add": registered = arguments.last
                        case "mcp remove": registered = nil
                        case "plugin list": return CommandResult(status: 0, output: plugin ? #"[{"id":"calendrome@mklute101-calendrome"}]"# : "[]")
                        case "plugin install": plugin = true
                        case "plugin uninstall": plugin = false
                        case "plugin marketplace": return CommandResult(status: 0, output: "[]")
                        default: break
                        }
                        return CommandResult(status: 0, output: "")
                    }
                },
                readText: { [self] url in lock.withLock { written[url.path] } },
                write: { [self] url, data, _ in lock.withLock { written[url.path] = String(decoding: data, as: UTF8.self) } }
            )
        }
    }

    func connection(_ fake: FakeClaude, blocked: String? = nil) async throws -> ClaudeConnection {
        let (supervisor, context) = try supervisor(BundleWorld())
        await supervisor.ensureRunning()
        return ClaudeConnection(context: context, supervisor: supervisor, io: fake.io, blocked: blocked)
    }

    @Test func connectRunsWhatItShowedAndDisconnectUndoesIt() async throws {
        let fake = FakeClaude()
        let claude = try await connection(fake)
        await claude.refresh()
        #expect(claude.isConnected == false && claude.blocksSkills && claude.blocksQuestions)
        let shown = try #require(claude.plan(replaceExisting: false)).steps
        fake.calls = []
        await claude.connect()
        let ran = fake.calls.filter { $0.first != "mcp" || $0[1] != "get" }.filter { !$0.contains("list") }
        #expect(ran.map(ConnectStep.claude) == Array(shown.dropFirst()))
        #expect(claude.results.count == 4 && claude.results.allSatisfy(\.ok))
        #expect(claude.isConnected == true && !claude.blocksSkills)
        let launcher = try #require(fake.written[Self.launcher])
        #expect(ClaudeLauncher.database(in: launcher) == "/support/calendrome.db")
        #expect(launcher.contains(BundleWorld.server + "/node"))
        #expect(claude.databaseCheck == .same)
        // Again: nothing to do.
        #expect(claude.plan(replaceExisting: false)?.isNoOp == true)
        await claude.disconnect()
        #expect(fake.registered == nil && !fake.plugin)
        #expect(claude.isConnected == false)
    }

    @Test func aFailedStepStopsTheRest() async throws {
        let fake = FakeClaude()
        fake.failing = "marketplace"
        let claude = try await connection(fake)
        await claude.refresh()
        fake.failing = "add"
        await claude.connect()
        #expect(claude.results.map(\.ok) == [true, false])
        #expect(claude.results.last?.output == "no network")
        #expect(!fake.calls.contains { $0.contains("install") })
    }

    @Test func aTestLaunchLeavesClaudeAlone() async throws {
        let fake = FakeClaude()
        let claude = try await connection(fake, blocked: ShellCopy.Claude.sandboxBlocked)
        await claude.refresh()
        await claude.connect()
        claude.refreshLauncher()
        #expect(fake.calls.isEmpty && fake.written.isEmpty)
        #expect(claude.phase == .unavailable(ShellCopy.Claude.sandboxBlocked))
        #expect(!claude.blocksSkills)
    }
}
