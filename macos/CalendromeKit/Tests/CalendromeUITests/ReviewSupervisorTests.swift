// Regression tests for the review findings in the server supervisor:
// a lost port race, the unreaped child, the unbounded node lookup.

import Foundation
import Testing
import CalendromeKit
@testable import CalendromeUI

@MainActor
@Suite struct ReviewSupervisorTests {
    @Test func aSpawnThatLostThePortIsNotReportedAsOurs() async throws {
        let lock = NSLock()
        nonisolated(unsafe) var spawned = false
        let version = Data(#"{"db":"/tmp/sandbox.db","stamp":"1"}"#.utf8)
        let environment = SupervisorEnvironment(
            answer: { url in
                guard lock.withLock({ spawned }) else { return .refused }
                return .http(status: 200, body: url.path == "/api/version" ? version : Data("{}".utf8))
            },
            fileExists: { _ in true },
            locateNode: { URL(fileURLWithPath: "/opt/homebrew/bin/node") },
            spawn: { _ in lock.withLock { spawned = true }; return 4242 },
            isAlive: { _ in false },               // our child died: EADDRINUSE
            sleep: { _ in })
        let context = try AppContext.fixtures(registersFeatures: false)
        context.endpoint = ServerEndpoint(port: 3855, repoDirectory: URL(fileURLWithPath: "/work/calendrome"), databasePath: "/tmp/sandbox.db")
        let supervisor = ServerSupervisor(context: context, environment: environment)
        await supervisor.ensureRunning()
        #expect(supervisor.state == .attached(db: "/tmp/sandbox.db"))
        #expect(!supervisor.didSpawn)
    }

    @Test func aServerThatExitsAfterStartupIsReaped() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "review-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let script = dir.appending(path: "server.sh")
        try "exit 0\n".write(to: script, atomically: true, encoding: .utf8)
        let pid = try LiveServerIO.spawn(ServerSpawnRequest(
            node: URL(fileURLWithPath: "/bin/sh"), script: script,
            workingDirectory: dir, environment: [:], log: dir.appending(path: "log")))
        try await Task.sleep(for: .milliseconds(500))
        let ps = Process()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-o", "stat=", "-p", String(pid)]
        let pipe = Pipe()
        ps.standardOutput = pipe
        try ps.run()
        ps.waitUntilExit()
        let stat = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(!stat.hasPrefix("Z"))
        #expect(!LiveServerIO.isAlive(pid))
    }

    @Test func aListenerThatDoesNotSpeakHTTPIsAForeignServer() {
        guard case .foreign = ServerSupervisorLogic.classifyVersion(.garbled) else {
            Issue.record("a non-HTTP listener owns the port")
            return
        }
    }

    /// `$SHELL` is process-wide, so the two shell cases run in one test.
    @Test func shellWhichIsBoundedWhateverTheShellDoes() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "review-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func shell(_ name: String, _ body: String) throws -> String {
            let url = dir.appending(path: name)
            try "#!/bin/sh\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            return url.path
        }
        let old = ProcessInfo.processInfo.environment["SHELL"]
        defer { if let old { setenv("SHELL", old, 1) } else { unsetenv("SHELL") } }

        // Something the rc file started keeps the pipe open for half a minute:
        // the answer is already there, so it comes back when the shell
        // exits, long before the holder or the limit. (The margins are
        // wide: `sh -il` reads this machine's own profile first.)
        setenv("SHELL", try shell("holder", "sleep 30 &\necho /opt/homebrew/bin/node"), 1)
        var started = ContinuousClock.now
        let found = await LiveServerIO.shellWhich("node", timeout: 40)
        #expect(found == "/opt/homebrew/bin/node")
        #expect(ContinuousClock.now - started < .seconds(20))

        // A shell that ignores SIGTERM and never answers is killed at the limit.
        setenv("SHELL", try shell("stuck", "trap '' TERM\nsleep 30"), 1)
        started = ContinuousClock.now
        let missing = await LiveServerIO.shellWhich("node", timeout: 1)
        #expect(missing == nil)
        #expect(ContinuousClock.now - started < .seconds(20))
    }
}

@MainActor
@Suite struct ReviewSandboxDefaultsTests {
    @Test func aSandboxedLaunchWithoutASuiteKeepsItsPrefsInMemory() {
        for flag in [["--fixtures"], ["--script", "/tmp/x"], ["--snapshot", "/tmp/x.png"], ["--fixtures", "--reset-defaults"]] {
            let options = LaunchOptions(arguments: flag, environment: [:])
            #expect(options.isSandboxed)
            #expect(options.makePrefs().isEphemeral, "\(flag)")
        }
        let suite = LaunchOptions(arguments: ["--defaults-suite", "dev.calendrome.mac.tests.unused"], environment: [:])
        #expect(suite.makePrefs().suiteName == "dev.calendrome.mac.tests.unused")
        #expect(!LaunchOptions(arguments: [], environment: [:]).isSandboxed)
    }

    @Test func onlyARealBundleInASandboxedLaunchIsGuarded() {
        let sandboxed = LaunchOptions(arguments: ["--fixtures"], environment: [:])
        let real = "dev.calendrome.mac"
        #expect(SandboxDefaultsGuard(options: sandboxed, bundleID: real, realBundleID: real) != nil)
        // The sandbox copy has its own domain: nothing to undo.
        #expect(SandboxDefaultsGuard(options: sandboxed, bundleID: "dev.calendrome.mac.sandbox", realBundleID: real) == nil)
        #expect(SandboxDefaultsGuard(options: LaunchOptions(arguments: [], environment: [:]), bundleID: real, realBundleID: real) == nil)
    }

    /// The undo touches the keys AppKit wrote and nothing the real app
    /// may have saved meanwhile.
    @Test func theUndoRevertsWindowStateAndLeavesTheAppsOwnKeysAlone() {
        let before: [String: Any] = [
            "NSWindow Frame main": "0 0 1440 900",
            "NSStatusItem Visible Item-0": true,
            "calendrome-category-view": "work",
        ]
        let now: [String: Any] = [
            "NSWindow Frame main": "0 0 980 620",                // the sandbox resized it
            "NSSplitView Subview Frames main": ["0, 0, 188, 938"], // the sandbox added it
            "calendrome-category-view": "all",                    // the real app changed it meanwhile
            "calendrome-server-port": 3737,                       // and added this
        ]
        let plan = SandboxDefaultsGuard.undo(before: before, now: now)
        #expect(plan.remove == ["NSSplitView Subview Frames main"])
        #expect(Set(plan.restore.keys) == ["NSWindow Frame main", "NSStatusItem Visible Item-0"])
        #expect(plan.restore["NSWindow Frame main"] as? String == "0 0 1440 900")
        // Nothing changed: nothing to do.
        let same = SandboxDefaultsGuard.undo(before: before, now: before)
        #expect(same.remove.isEmpty && same.restore.isEmpty)
    }
}
