// The server supervisor: the decisions (pure) and the attach / spawn /
// die paths over a scripted environment. No socket, no process.

import Foundation
import Testing
@testable import CalendromeKit
@testable import CalendromeUI

/// A scripted world for the supervisor.
final class FakeServerWorld: @unchecked Sendable {
    private let lock = NSLock()
    private var _listening: Bool
    private var _spawned: [ServerSpawnRequest] = []
    private var _alive = true
    var versionBody = Data(#"{"db":"/tmp/sandbox.db","stamp":"1"}"#.utf8)
    var routeStatus: [String: Int] = [:]
    var files: Set<String> = []
    var node: URL? = URL(fileURLWithPath: "/opt/homebrew/bin/node")
    /// Probes after a spawn before the port answers; nil never answers.
    var comesUpAfter: Int? = 2
    var diesOnSpawn = false
    private var probesSinceSpawn = 0
    private var pending = false

    init(listening: Bool) { _listening = listening }

    var spawned: [ServerSpawnRequest] { lock.withLock { _spawned } }
    func setListening(_ value: Bool) { lock.withLock { _listening = value } }

    var environment: SupervisorEnvironment {
        SupervisorEnvironment(
            answer: { [self] url in
                lock.withLock {
                    if !_listening, pending, !diesOnSpawn, let after = comesUpAfter {
                        probesSinceSpawn += 1
                        if probesSinceSpawn >= after {
                            _listening = true
                            pending = false
                        }
                    }
                    guard _listening else { return .refused }
                    if url.path == "/api/version" { return .http(status: 200, body: versionBody) }
                    return .http(status: routeStatus[url.path] ?? 200, body: Data("{}".utf8))
                }
            },
            fileExists: { [self] in files.contains($0) },
            locateNode: { [self] in node },
            spawn: { [self] request in
                lock.withLock {
                    _spawned.append(request)
                    pending = true
                    probesSinceSpawn = 0
                    if diesOnSpawn { _alive = false }
                }
                return 4242
            },
            isAlive: { [self] _ in lock.withLock { _alive } },
            sleep: { _ in },
            logTail: { _ in "boom" }
        )
    }
}

@MainActor
@Suite struct ShellServerTests {
    static let repo = URL(fileURLWithPath: "/work/calendrome", isDirectory: true)
    static let script = "/work/calendrome/dist/src/gui/server.js"
    static let log = URL(fileURLWithPath: "/tmp/server.log")

    func decide(
        _ probe: ServerProbeResult, port: Int = 3855, repo: URL? = ShellServerTests.repo, autoStart: Bool = true,
        scriptExists: Bool = true, node: URL? = URL(fileURLWithPath: "/usr/local/bin/node"),
        db: String? = "/tmp/sandbox.db", sandboxed: Bool = false, environment: [String: String] = [:]
    ) -> SupervisorStep {
        ServerSupervisorLogic.decide(
            probe: probe, endpoint: ServerEndpoint(port: port, repoDirectory: repo, databasePath: db),
            source: repo.map { .checkout($0, origin: .override) },
            autoStart: autoStart, scriptExists: scriptExists, node: node, database: db,
            baseEnvironment: environment, sandboxed: sandboxed, log: Self.log
        )
    }

    // MARK: Decisions

    @Test func aRunningServerIsAttachedToWhateverElseIsTrue() {
        #expect(decide(.calendrome(db: "/x.db"), repo: nil, autoStart: false, node: nil) == .attach(db: "/x.db"))
    }

    @Test func eachObstacleHasItsOwnProblem() {
        #expect(decide(.outdated(detail: "old")) == .fail(.outdated(port: 3855, detail: "old")))
        #expect(decide(.foreign(detail: "nginx")) == .fail(.portBusy(port: 3855, detail: "nginx")))
        #expect(decide(.notListening, autoStart: false) == .fail(.notRunning(port: 3855)))
        #expect(decide(.notListening, repo: nil) == .fail(.noRepository))
        #expect(decide(.notListening, scriptExists: false) == .fail(.notBuilt(script: Self.script)))
        #expect(decide(.notListening, node: nil) == .fail(.nodeNotFound))
    }

    @Test func aSandboxedLaunchNeverSpawnsOnTheRealPortOrDatabase() {
        #expect(decide(.notListening, db: nil, sandboxed: true) == .fail(.spawnFailed(detail: ShellCopy.Server.sandboxNeedsDatabase)))
        #expect(decide(.notListening, port: 3737, sandboxed: true) == .fail(.spawnFailed(detail: ShellCopy.Server.sandboxNeedsPort)))
        // A real launch may: that is the product.
        guard case .spawn = decide(.notListening, port: 3737, db: nil) else {
            Issue.record("a real launch spawns on 3737")
            return
        }
    }

    @Test func theSpawnCarriesThePortTheDatabaseAndNotTheAppClock() throws {
        let step = decide(.notListening, environment: ["PATH": "/bin", "CALENDROME_APP_NOW": "-3d", "CALENDROME_NOW": "2026-10-16T12:45:00Z"])
        guard case .spawn(let request) = step else {
            Issue.record("expected a spawn, got \(step)")
            return
        }
        #expect(request.script.path == Self.script)
        #expect(request.workingDirectory == Self.repo)
        #expect(request.environment["CALENDROME_GUI_PORT"] == "3855")
        #expect(request.environment["PORT"] == "3855")
        #expect(request.environment["CALENDROME_DB"] == "/tmp/sandbox.db")
        #expect(request.environment["CALENDROME_NOW"] == "2026-10-16T12:45:00Z")
        #expect(request.environment["CALENDROME_APP_NOW"] == nil)
        #expect(request.environment["PATH"] == "/bin")
    }

    @Test func versionAnswersAreClassified() {
        let good = Data(#"{"db":"/x.db","stamp":"7"}"#.utf8)
        #expect(ServerSupervisorLogic.classifyVersion(.refused) == .notListening)
        #expect(ServerSupervisorLogic.classifyVersion(.http(status: 200, body: good)) == .calendrome(db: "/x.db"))
        #expect(ServerSupervisorLogic.classifyVersion(.http(status: 404, body: Data())) == .foreign(detail: ShellCopy.Server.probeNotCalendrome(404)))
        #expect(ServerSupervisorLogic.classifyVersion(.http(status: 200, body: Data("<html>".utf8))) == .foreign(detail: ShellCopy.Server.probeNotCalendrome(200)))
        #expect(ServerSupervisorLogic.classifyVersion(.timedOut) == .foreign(detail: ShellCopy.Server.probeSilent))
    }

    @Test func aMissingOrFailingRouteMeansAnOldBuild() {
        #expect(ServerSupervisorLogic.classifyRoute("/api/health", .http(status: 200, body: Data())) == nil)
        #expect(ServerSupervisorLogic.classifyRoute("/api/week-plan?week=2026-10-12", .http(status: 404, body: Data()))
            == ShellCopy.Server.probeMissingRoute("/api/week-plan"))
        let body = Data(#"{"error":"no such column: weekly_budget_minutes"}"#.utf8)
        #expect(ServerSupervisorLogic.classifyRoute("/api/health", .http(status: 500, body: body))
            == ShellCopy.Server.probeFailingRoute("/api/health", "no such column: weekly_budget_minutes"))
        // A dropped connection says nothing about the build.
        #expect(ServerSupervisorLogic.classifyRoute("/api/health", .refused) == nil)
    }

    @Test func nodeIsReadFromANoisyLoginShell() {
        let output = "Welcome back!\nnvm: using v22\n/Users/sam/.nvm/versions/node/v22.3.0/bin/node\n"
        #expect(NodeLocator.parse(shellOutput: output) == "/Users/sam/.nvm/versions/node/v22.3.0/bin/node")
        #expect(NodeLocator.parse(shellOutput: "node not found\n") == nil)
        #expect(NodeLocator.parse(shellOutput: "node: aliased to /usr/bin/node\n") == nil)
        #expect(NodeLocator.parse(shellOutput: "/opt/homebrew/bin/claude\n", command: "claude") == "/opt/homebrew/bin/claude")
        let candidates = NodeLocator.candidates(home: "/Users/sam", nvmVersions: ["v20.11.1", "v22.3.0", "v8.0.0"])
        #expect(candidates.first == "/opt/homebrew/bin/node")
        let nvm = candidates.filter { $0.contains(".nvm") }
        #expect(nvm.first == "/Users/sam/.nvm/versions/node/v22.3.0/bin/node")
        #expect(nvm.last == "/Users/sam/.nvm/versions/node/v8.0.0/bin/node")
    }

    @Test func theCheckoutIsFoundAboveTheAppBundle() {
        let files: Set<String> = ["/work/calendrome/package.json", "/work/calendrome/src/gui/server.ts"]
        let bundle = URL(fileURLWithPath: "/work/calendrome/macos/build/Calendrome.app")
        let named: (URL) -> String? = { $0.path == "/work/calendrome" ? "calendrome" : nil }
        #expect(RepositoryLocator.guess(bundle: bundle, environment: [:], fileExists: files.contains, packageName: named)?.path == "/work/calendrome")
        #expect(RepositoryLocator.guess(bundle: URL(fileURLWithPath: "/Applications/Calendrome.app"), environment: [:], fileExists: files.contains, packageName: named) == nil)
        // A built server.js above the bundle is not enough: an app in
        // Downloads must not run whatever `dist/` an archive left there.
        let stray: Set<String> = ["/Users/sam/Downloads/dist/src/gui/server.js"]
        let copied = URL(fileURLWithPath: "/Users/sam/Downloads/Calendrome.app")
        #expect(RepositoryLocator.guess(bundle: copied, environment: [:], fileExists: stray.contains, packageName: { _ in nil }) == nil)
        #expect(RepositoryLocator.guess(bundle: copied, environment: [:], fileExists: stray.contains, packageName: { _ in "something-else" }) == nil)
        #expect(RepositoryLocator.guess(bundle: nil, environment: ["CALENDROME_DIR": "/elsewhere"], fileExists: { _ in false })?.path == "/elsewhere")
    }

    @Test func problemsSayWhatToDo() {
        #expect(ServerProblem.notBuilt(script: Self.script).command == "npm run build")
        #expect(ServerProblem.notBuilt(script: Self.script).detail.contains("npm run build"))
        #expect(ServerProblem.outdated(port: 3737, detail: "x").title == "Restart the server")
        #expect(ServerProblem.noRepository.pointsAtSettings)
        #expect(!ServerProblem.outdated(port: 1, detail: "").pointsAtSettings)
        #expect(ServerProblem.exited(log: "boom").detail.contains("boom"))
    }

    // MARK: The supervisor

    /// The supervisor holds its context weakly; a test would drop it.
    static var contexts: [AppContext] = []

    func supervisor(_ world: FakeServerWorld, attachOnly: Bool = false) throws -> (ServerSupervisor, AppContext) {
        let context = try AppContext.fixtures(registersFeatures: false)
        Self.contexts.append(context)
        context.endpoint = ServerEndpoint(port: 3855, repoDirectory: Self.repo, databasePath: "/tmp/sandbox.db")
        return (ServerSupervisor(context: context, environment: world.environment, attachOnly: attachOnly), context)
    }

    @Test func attachesWhenThePortAnswers() async throws {
        let world = FakeServerWorld(listening: true)
        let (supervisor, _) = try supervisor(world)
        await supervisor.ensureRunning()
        #expect(supervisor.state == .attached(db: "/tmp/sandbox.db"))
        #expect(!supervisor.didSpawn)
        #expect(world.spawned.isEmpty)
        #expect(supervisor.statusLine == nil)
    }

    @Test func spawnsWhenNothingAnswersAndWaitsForThePort() async throws {
        let world = FakeServerWorld(listening: false)
        world.files = [Self.script]
        let (supervisor, _) = try supervisor(world)
        await supervisor.ensureRunning()
        #expect(supervisor.state == .spawned(pid: 4242, db: "/tmp/sandbox.db"))
        #expect(supervisor.didSpawn)
        #expect(world.spawned.count == 1)
        #expect(world.spawned.first?.environment["CALENDROME_GUI_PORT"] == "3855")
        #expect(supervisor.nodePath == "/opt/homebrew/bin/node")
        // Asked again with the server up: no second spawn.
        await supervisor.ensureRunning()
        #expect(world.spawned.count == 1)
        #expect(supervisor.state == .spawned(pid: 4242, db: "/tmp/sandbox.db"))
    }

    @Test func aServerThatDiesIsStartedAgainOnTheNextCall() async throws {
        let world = FakeServerWorld(listening: false)
        world.files = [Self.script]
        let (supervisor, _) = try supervisor(world)
        await supervisor.ensureRunning()
        world.setListening(false)
        world.comesUpAfter = 1
        await supervisor.ensureRunning()
        #expect(world.spawned.count == 2)
        #expect(supervisor.state.isUsable)
    }

    @Test func reportsAServerThatExitsOrNeverAnswers() async throws {
        let dying = FakeServerWorld(listening: false)
        dying.files = [Self.script]
        dying.diesOnSpawn = true
        let (first, _) = try supervisor(dying)
        await first.ensureRunning()
        #expect(first.state == .failed(.exited(log: "boom")))
        #expect(first.didAttemptSpawn)

        let silent = FakeServerWorld(listening: false)
        silent.files = [Self.script]
        silent.comesUpAfter = nil
        let (second, _) = try supervisor(silent)
        await second.ensureRunning()
        #expect(second.state == .failed(.timedOut(port: 3855, seconds: 15, log: "boom")))
    }

    @Test func namesWhatIsMissingInsteadOfSpawning() async throws {
        let unbuilt = FakeServerWorld(listening: false)
        let (first, _) = try supervisor(unbuilt)
        await first.ensureRunning()
        #expect(first.state == .failed(.notBuilt(script: Self.script)))
        #expect(first.statusLine == ShellCopy.Server.notBuiltTitle)

        let nodeless = FakeServerWorld(listening: false)
        nodeless.files = [Self.script]
        nodeless.node = nil
        let (second, _) = try supervisor(nodeless)
        await second.ensureRunning()
        #expect(second.state == .failed(.nodeNotFound))
        #expect(nodeless.spawned.isEmpty)
    }

    @Test func anOldBuildIsToldToRestart() async throws {
        let world = FakeServerWorld(listening: true)
        world.routeStatus["/api/week-plan"] = 404
        let (supervisor, _) = try supervisor(world)
        await supervisor.ensureRunning()
        #expect(supervisor.state == .failed(.outdated(port: 3855, detail: ShellCopy.Server.probeMissingRoute("/api/week-plan"))))
        #expect(world.spawned.isEmpty)
    }

    @Test func attachOnlyNeverSpawns() async throws {
        let world = FakeServerWorld(listening: false)
        world.files = [Self.script]
        let (supervisor, _) = try supervisor(world, attachOnly: true)
        await supervisor.ensureRunning()
        #expect(supervisor.state == .failed(.notRunning(port: 3855)))
        #expect(world.spawned.isEmpty)
    }

    @Test func autoStartOffLeavesTheServerAlone() async throws {
        let world = FakeServerWorld(listening: false)
        world.files = [Self.script]
        let (supervisor, _) = try supervisor(world)
        supervisor.autoStart = false
        await supervisor.ensureRunning()
        #expect(supervisor.state == .failed(.notRunning(port: 3855)))
        #expect(world.spawned.isEmpty)
    }

    // MARK: Banner

    @Test func theBannerFollowsTheSupervisorThenTheStore() {
        func banner(_ state: SupervisorState, _ reach: ServerReachability) -> ServerBanner {
            ServerBanner(state: state, reachability: reach, connecting: "Connecting…")
        }
        #expect(banner(.attached(db: "x"), .up) == .hidden)
        #expect(banner(.checking, .up) == .hidden)
        #expect(banner(.checking, .connecting) == .working(ShellCopy.Server.checking))
        #expect(banner(.starting, .down(message: "gone")) == .working(ShellCopy.Server.starting))
        #expect(banner(.idle, .connecting) == .working("Connecting…"))
        #expect(banner(.attached(db: "x"), .down(message: "gone")) == .offline("gone"))
        // An old build answers /api/version, so the store says "up": the problem still shows.
        #expect(banner(.failed(.outdated(port: 1, detail: "d")), .up) == .problem(.outdated(port: 1, detail: "d")))
    }

    // MARK: Settings checks

    @Test func settingsValidateWhatTheyAccept() {
        #expect(SettingsValidation.port("3855") == 3855)
        #expect(SettingsValidation.port(" 80 ") == 80)
        #expect(SettingsValidation.port("0") == nil)
        #expect(SettingsValidation.port("65536") == nil)
        #expect(SettingsValidation.port("37a7") == nil)
        #expect(SettingsValidation.port("") == nil)
        #expect(SettingsValidation.command("  claude --model opus \n") == "claude --model opus")
        #expect(SettingsValidation.command("   ") == nil)

        let built: Set<String> = ["/a", "/a/dist/src/gui/server.js"]
        let source: Set<String> = ["/b", "/b/package.json", "/b/src/gui/server.ts"]
        #expect(SettingsValidation.repository(nil, fileExists: { _ in false }) == .none)
        #expect(SettingsValidation.repository(URL(fileURLWithPath: "/gone"), fileExists: { _ in false }) == .missing)
        #expect(SettingsValidation.repository(URL(fileURLWithPath: "/a"), fileExists: built.contains) == .ready)
        #expect(SettingsValidation.repository(URL(fileURLWithPath: "/b"), fileExists: source.contains) == .notBuilt)
        #expect(SettingsValidation.repository(URL(fileURLWithPath: "/c"), fileExists: ["/c"].contains) == .notCalendrome)
        #expect(!SettingsValidation.Repository.notCalendrome.isAcceptable)
        #expect(SettingsValidation.abbreviate("/Users/sam/dev", home: "/Users/sam") == "~/dev")
        #expect(SettingsValidation.abbreviate("/Users/samantha", home: "/Users/sam") == "/Users/samantha")
    }

    @Test func theClaudeLineQuotesItsPrompt() {
        #expect(ClaudeCommand.line("claude", prompt: nil) == "claude")
        #expect(ClaudeCommand.line("claude", prompt: "/calendrome:onboard") == #"claude "/calendrome:onboard""#)
        #expect(ClaudeCommand.line("claude --model opus", prompt: #"say "hi" for $5 `now`"#)
            == #"claude --model opus "say \"hi\" for \$5 \`now\`""#)
    }
}
