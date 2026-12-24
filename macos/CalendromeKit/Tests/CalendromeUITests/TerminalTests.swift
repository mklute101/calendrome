// The terminal pane: shell and PATH resolution, the pty environment,
// command lines and prompts, session state, and a real pty end to end.

import Foundation
import Testing
import CalendromeKit
@testable import CalendromeUI

/// Polls on the main actor for up to `seconds`: a pty takes longer than `eventually`.
@MainActor
private func waitFor(
    _ seconds: Double = 15, _ comment: Comment = "condition never held",
    sourceLocation: SourceLocation = #_sourceLocation,
    _ condition: @MainActor () -> Bool
) async {
    let deadline = ContinuousClock.now + .seconds(seconds)
    while ContinuousClock.now < deadline {
        if condition() { return }
        try? await Task.sleep(for: .milliseconds(20))
    }
    Issue.record(comment, sourceLocation: sourceLocation)
}

@MainActor
@Suite struct TerminalShellTests {
    @Test func quotingSurvivesTheShell() {
        #expect(ShellQuote.quote("claude") == "claude")
        #expect(ShellQuote.quote("/calendrome:week") == "/calendrome:week")
        #expect(ShellQuote.quote("") == "''")
        #expect(ShellQuote.quote("two words") == "'two words'")
        #expect(ShellQuote.quote("it's") == "'it'\\''s'")
        #expect(ShellQuote.quote("$(rm -rf ~); `x`") == "'$(rm -rf ~); `x`'")
        #expect(ShellQuote.join(["claude", "--model", "a b"]) == "claude --model 'a b'")
    }

    @Test func theLoginShellAndItsArguments() {
        let zsh = LoginShell(path: "/bin/zsh")
        #expect(zsh.name == "zsh")
        #expect(zsh.arguments(running: nil) == ["-l"])
        #expect(zsh.arguments(running: "  ") == ["-l"])
        #expect(zsh.arguments(running: "claude") == ["-l", "-i", "-c", "claude"])
        #expect(LoginShell(path: "/bin/sh").arguments(running: "claude") == ["-l", "-c", "claude"])
        #expect(LoginShell.resolve(shellVariable: "/opt/nu", isExecutable: { _ in true }).flavor == .other)
        #expect(LoginShell.resolve(shellVariable: "/usr/local/bin/fish", isExecutable: { _ in true }).flavor == .fish)
        #expect(LoginShell.resolve(shellVariable: "/gone/zsh", isExecutable: { _ in false }).path == "/bin/zsh")
        #expect(LoginShell.resolve(shellVariable: nil).path == "/bin/zsh")
        #expect(FileManager.default.isExecutableFile(atPath: LoginShell.current().path))
    }

    @Test func thePtyEnvironment() {
        let shell = LoginShell(path: "/bin/zsh")
        let env = TerminalEnvironment.build(
            base: [
                "PATH": "/usr/bin", "TERM": "dumb", "CLAUDECODE": "1", "CLAUDE_CODE_ENTRYPOINT": "cli",
                "CALENDROME_APP_NOW": "2026-10-16T12:45:00Z", "CALENDROME_GUI_PORT": "3856", "KEEP": "yes",
            ],
            shell: shell, localeIdentifier: "de_DE", version: "1.2"
        )
        #expect(env["TERM"] == "xterm-256color")
        #expect(env["COLORTERM"] == "truecolor")
        #expect(env["TERM_PROGRAM"] == "Calendrome")
        #expect(env["TERM_PROGRAM_VERSION"] == "1.2")
        #expect(env["LANG"] == "de_DE.UTF-8")
        #expect(env["SHELL"] == "/bin/zsh")
        #expect(env["HOME"] != nil && env["USER"] != nil && env["LOGNAME"] != nil)
        #expect(env["KEEP"] == "yes")
        // A claude in the pane is its own session; the app's switches stay with the app.
        #expect(env["CLAUDECODE"] == nil && env["CLAUDE_CODE_ENTRYPOINT"] == nil)
        #expect(env["CALENDROME_APP_NOW"] == nil)
        // The sandbox port reaches the shell: an MCP server started there can see it.
        #expect(env["CALENDROME_GUI_PORT"] == "3856")

        // A UTF-8 locale is kept as it is; a non-UTF-8 one is replaced.
        let kept = TerminalEnvironment.build(base: ["LANG": "fr_FR.UTF-8"], shell: shell, localeIdentifier: "en_US")
        #expect(kept["LANG"] == "fr_FR.UTF-8")
        let fixed = TerminalEnvironment.build(base: ["LANG": "C", "LC_ALL": "POSIX"], shell: shell, localeIdentifier: "en_US")
        #expect(fixed["LANG"] == "en_US.UTF-8" && fixed["LC_ALL"] == nil)
        #expect(fixed["PATH"] == "/usr/bin:/bin:/usr/sbin:/sbin")

        #expect(TerminalEnvironment.lang(for: "en_GB") == "en_GB.UTF-8")
        #expect(TerminalEnvironment.lang(for: "zh-Hans_CN") == "zh_CN.UTF-8")
        #expect(TerminalEnvironment.lang(for: "en_US@rg=dezzzz") == "en_US.UTF-8")
        #expect(TerminalEnvironment.lang(for: "en") == "en_US.UTF-8")
        #expect(TerminalEnvironment.list(["B": "2", "A": "1"]) == ["A=1", "B=2"])
    }

    @Test func theProbeReadsTheEnvironmentBetweenTheMarkers() throws {
        var raw = Data("motd from an rc file\n\(ShellProbe.marker)".utf8)
        raw.append(Data("PATH=/opt/homebrew/bin:/usr/bin\0MULTI=a=b\nc\0EMPTY=\0".utf8))
        raw.append(Data("\(ShellProbe.marker)trailing".utf8))
        let probe = try #require(ShellProbe.parse(raw))
        #expect(probe.path == ["/opt/homebrew/bin", "/usr/bin"])
        #expect(probe.environment["MULTI"] == "a=b\nc")
        #expect(probe.environment["EMPTY"] == "")
        #expect(ShellProbe.parse(Data("no markers".utf8)) == nil)

        let present: Set<String> = ["/usr/bin/claude", "/Users/planner/bin/claude"]
        #expect(probe.resolve("claude", isExecutable: present.contains) == "/usr/bin/claude")
        #expect(probe.resolve("missing", isExecutable: present.contains) == nil)
        #expect(probe.resolve("/Users/planner/bin/claude", isExecutable: present.contains) == "/Users/planner/bin/claude")
        #expect(probe.resolve("/nowhere/claude", isExecutable: present.contains) == nil)

        #expect(ShellProbe.executableWord(of: "claude --model opus") == "claude")
        #expect(ShellProbe.executableWord(of: "  '/Applications/My Tools/claude' -c") == "/Applications/My Tools/claude")
        #expect(ShellProbe.executableWord(of: "   ") == nil)
    }

    @Test func theProbeAsksARealLoginShell() async throws {
        // /bin/sh, not the account's shell: quick, and no rc files of the user's run.
        let probe = try #require(await ShellProbe.capture(
            shell: LoginShell(path: "/bin/sh"), base: ["PATH": "/usr/bin:/bin", "HOME": NSTemporaryDirectory()]
        ))
        #expect(probe.environment["TERM"] == "xterm-256color")
        #expect(probe.resolve("env") == "/usr/bin/env")
        #expect(probe.resolve("definitely-not-a-command-\(UUID().uuidString)") == nil)
    }
}

@MainActor
@Suite struct ClaudePromptTests {
    @Test func theCommandLine() {
        #expect(ClaudeCommandLine.line(command: "claude") == "claude")
        #expect(ClaudeCommandLine.line(command: "  ", prompt: "/calendrome:week") == "claude /calendrome:week")
        #expect(
            ClaudeCommandLine.line(command: "claude", extraArguments: " --model opus ", prompt: "it's a plan; $HOME")
                == "claude --model opus 'it'\\''s a plan; $HOME'"
        )
        #expect(ClaudeCommandLine.line(command: "claude", resume: .latest) == "claude --continue")
        #expect(ClaudeCommandLine.line(command: "claude", resume: .session("ab 12")) == "claude --resume 'ab 12'")
        #expect(ClaudeCommandLine.isClaude("claude \"/calendrome:week\"", command: "claude"))
        #expect(ClaudeCommandLine.isClaude("/opt/homebrew/bin/claude --continue", command: "cc"))
        #expect(ClaudeCommandLine.isClaude("cc --continue", command: "cc --model opus"))
        #expect(!ClaudeCommandLine.isClaude("echo claude", command: "claude"))
    }

    @Test func quickLaunchesNameRealSkills() throws {
        #expect(ClaudeQuickLaunch.planWeek.prompt() == "/calendrome:week")
        #expect(ClaudeQuickLaunch.today.prompt() == "/calendrome:today")
        #expect(ClaudeQuickLaunch.status.prompt() == "/calendrome:status")
        #expect(ClaudeQuickLaunch.blockTime.prompt(sentence: " Tuesday night\noff ") == "/calendrome:block Tuesday night off")
        #expect(ClaudeQuickLaunch.blockTime.takesSentence && !ClaudeQuickLaunch.planWeek.takesSentence)
        // Every slash command is a skill directory of the plugin in this repo.
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let skills = root.appendingPathComponent("plugin/skills")
        try #require(FileManager.default.fileExists(atPath: skills.path))
        for quick in ClaudeQuickLaunch.allCases {
            let name = try #require(quick.slashCommand.split(separator: ":").last.map(String.init))
            #expect(quick.slashCommand.hasPrefix("/calendrome:"))
            #expect(FileManager.default.fileExists(atPath: skills.appendingPathComponent("\(name)/SKILL.md").path), "no skill \(name)")
        }
    }

    @Test func aPromptIsOneCleanLine() {
        #expect(ClaudePrompt.flatten("  two\n lines\tand \u{1b}[31m a bell\u{07} ") == "two lines and [31m a bell")
        #expect(ClaudePrompt.flatten("") == "")
    }

    @Test func handingOverATaskABlockAndAnEnvelope() async throws {
        let context = try AppContext.fixtures()
        await context.store.load([.week, .tasks, .projects])
        context.router.go(.budget)
        await context.store.load(.envelopes)
        let store = context.store
        let zone = AppContext.demoZone

        let task = try #require(store.tasks.value?.first)
        let asked = ClaudePrompt.ask(about: .task(task), question: "Move this to Thursday", weekStart: "2026-10-12", meta: store.meta, zone: zone)
        #expect(asked.hasPrefix("About calendrome task id \(task.id) \""))
        #expect(asked.contains(task.title))
        #expect(asked.contains("week_start 2026-10-12"))
        #expect(asked.hasSuffix("): Move this to Thursday " + ClaudePrompt.guardSentence))
        #expect(!asked.contains("\n"))

        let placement = try #require(store.week.value?.placements.first)
        let block = ClaudePrompt.ask(about: .placement(placement), weekStart: "2026-10-12", meta: store.meta, zone: zone)
        #expect(block.contains("time_entry_id \(placement.timeEntryID)"))
        #expect(block.contains(placement.startAt) && block.contains("America/New_York"))
        #expect(block.hasSuffix(ClaudePrompt.defaultQuestion + " " + ClaudePrompt.guardSentence))

        let envelope = try #require(store.envelopes.value?.envelopes.first)
        let line = ClaudePrompt.context(.envelope(envelope), weekStart: "2026-10-12", meta: store.meta, zone: zone)
        #expect(line.contains("envelope_type \(envelope.envelopeType.rawValue)"))
        #expect(line.contains("envelope_id \(envelope.envelopeID)"))

        #expect(ClaudePrompt.context(.week, weekStart: "2026-10-12") == "my calendrome week (week_start 2026-10-12)")
        #expect(ClaudePrompt.label(.task(task), weekStart: "2026-10-12") == "Task #\(task.id): \(task.title)")
        // The bridge fills in the week on screen.
        let pane = try #require(context.terminalPane)
        #expect(pane.prompt(about: .week, question: "What is left?") == "About my calendrome week (week_start 2026-10-12): What is left? " + ClaudePrompt.guardSentence)
    }
}

@MainActor
@Suite struct TerminalSettingsTests {
    @Test func settingsRoundTripAndClamp() {
        let prefs = Prefs.ephemeral()
        var settings = TerminalSettings(prefs: prefs)
        #expect(settings == TerminalSettings())
        settings.extraArguments = "--model opus"
        settings.fontName = "Menlo"
        settings.fontSize = 15
        settings.scrollback = 2000
        settings.restoreSessions = true
        settings.newTabKind = .shell
        settings.save(to: prefs)
        #expect(TerminalSettings(prefs: prefs) == settings)
        #expect(TerminalSettings.clampFont(99) == 28 && TerminalSettings.clampFont(1) == 9)
        #expect(TerminalSettings.clampScrollback(1) == 500)
        #expect(settings.font.isFixedPitch)
        settings.fontName = "Not A Font"
        #expect(settings.font.isFixedPitch)
    }

    @Test func bothPalettesAreReadable() {
        for scheme in [ThemeScheme.light, .dark] {
            let palette = TerminalPalette.palette(for: scheme)
            #expect(palette.ansi.count == 16)
            #expect(TerminalPalette.contrast(palette.foreground, palette.background) >= 7)
            #expect(TerminalPalette.contrast(palette.cursor, palette.background) >= 3)
            // Every hue but the one meant to sink into the background.
            for (index, color) in palette.ansi.enumerated() where index != 0 && index != 8 && !(scheme == .light && index == 15) {
                #expect(TerminalPalette.contrast(color, palette.background) >= 3, "\(scheme) ansi \(index)")
            }
        }
        #expect(TerminalPalette.palette(for: .light).background != TerminalPalette.palette(for: .dark).background)
    }
}

@MainActor
@Suite struct TerminalBridgeTests {
    private func pane() throws -> (AppContext, SwiftTermBridge) {
        let context = try AppContext.fixtures()
        return (context, try #require(context.terminalPane))
    }

    @Test func theFeatureInstallsTheBridgeAndItsCommands() throws {
        let (context, pane) = try pane()
        #expect(pane.policy == .nothing)
        #expect(pane.tabs.isEmpty && context.terminal.sessions.isEmpty)
        for id in [
            "terminal.planWeek", "terminal.today", "terminal.status", "terminal.blockTime", "terminal.askWeek",
            "terminal.new", "terminal.newShell", "terminal.continue", "terminal.closeTab", "terminal.renameTab",
            "terminal.nextTab", "terminal.previousTab", "terminal.find", "terminal.clear", "terminal.restart",
            "terminal.bigger", "terminal.smaller", "terminal.actualSize", "terminal.detach", "terminal.settings",
        ] {
            #expect(context.commands.command(id) != nil, "missing \(id)")
        }
        #expect(Set(context.commands.commands.map(\.id)).count == context.commands.commands.count)
        // Nothing to close, find in or clear yet.
        #expect(!context.commands.perform("terminal.closeTab"))
        #expect(!context.commands.perform("terminal.find"))

        // Cmd-J shows and hides the docked pane.
        #expect(context.commands.perform("view.terminal"))
        #expect(context.layout.terminalVisible && pane.isVisible)
        #expect(context.commands.perform("view.terminal"))
        #expect(!context.layout.terminalVisible)
    }

    @Test func quickLaunchStartsAClaudeSessionAndReusesIt() throws {
        let (context, pane) = try pane()
        #expect(context.commands.perform("terminal.planWeek"))
        #expect(context.layout.terminalVisible)
        let session = try #require(pane.activeSession)
        #expect(session.launch.kind == .claude)
        #expect(session.launch.commandLine == "claude /calendrome:week")
        #expect(session.launch.arguments.last == "exec claude /calendrome:week")
        #expect(session.launch.environment["TERM"] == "xterm-256color")
        // Tests spawn nothing.
        #expect(session.state == .idle && session.idleNote != nil)
        #expect(context.terminal.sessions.map(\.title) == ["Claude"])

        // A running Claude takes the next prompt; no second tab.
        session.setPreviewState(.running)
        #expect(pane.reusableClaudeSession === session)
        #expect(context.commands.perform("terminal.status"))
        #expect(pane.tabs.count == 1)
        // A shell in front does not take it either: the Claude tab comes forward.
        let shell = pane.newShellSession()
        #expect(pane.activeSessionID == shell.id)
        pane.claude(prompt: "hello")
        #expect(pane.tabs.count == 2 && pane.activeSessionID == session.id)
    }

    @Test func blockTimeAndAskOpenTheComposer() async throws {
        let (context, pane) = try pane()
        await context.store.load([.tasks, .projects])
        #expect(context.commands.perform("terminal.blockTime"))
        #expect(pane.composer?.chip == "/calendrome:block")
        #expect(pane.tabs.isEmpty)
        pane.composer?.text = "Tuesday night off"
        pane.submitComposer()
        #expect(pane.composer == nil)
        #expect(pane.activeSession?.launch.commandLine == "claude '/calendrome:block Tuesday night off'")

        let task = try #require(context.store.tasks.value?.first)
        context.askClaude(about: .task(task))
        #expect(pane.composer?.chip == "Task #\(task.id): \(task.title)")
        pane.cancelComposer()
        #expect(pane.composer == nil && pane.tabs.count == 1)

        context.askClaude(about: .task(task), question: "Snooze it to Monday")
        let line = try #require(pane.activeSession?.launch.commandLine)
        #expect(line.hasPrefix("claude 'About calendrome task id \(task.id) "))
        #expect(line.hasSuffix(": Snooze it to Monday \(ClaudePrompt.guardSentence)'"))
        #expect(pane.tabs.count == 2)

        #expect(context.commands.perform("terminal.askWeek"))
        #expect(pane.composer?.chip == "Week of 2026-10-12")
    }

    @Test func theSeamRunsSendsAndReveals() throws {
        let (context, pane) = try pane()
        context.terminal.run(command: "claude \"/calendrome:week\"")
        #expect(pane.activeSession?.launch.kind == .claude)
        context.terminal.run(command: "npm test")
        #expect(pane.activeSession?.launch.kind == .command)
        #expect(pane.activeSession?.title == "npm")
        #expect(pane.activeSession?.launch.arguments.last == "npm test")
        // The active session first.
        #expect(context.terminal.sessions.map(\.title) == ["npm", "Claude"])
        #expect(context.terminal.activeSessionID == pane.activeSession?.id)
        // Nothing runs, so send starts a shell to type into.
        context.terminal.send(text: "ls\n")
        #expect(pane.tabs.count == 3 && pane.activeSession?.launch.kind == .shell)
        context.layout.terminalVisible = false
        context.terminal.reveal()
        #expect(context.layout.terminalVisible)
    }

    @Test func tabsCloseRenameReorderAndCycle() throws {
        let (_, pane) = try pane()
        let a = pane.addPreview(kind: .claude)
        let b = pane.addPreview(kind: .shell, state: .exited(0))
        let c = pane.addPreview(kind: .shell, title: "logs")
        #expect(pane.tabs.map(\.id) == [a.id, b.id, c.id] && pane.activeSessionID == c.id)
        #expect(c.title == "logs")

        pane.rename(b.id, to: "  build  ")
        #expect(b.title == "build")
        pane.rename(b.id, to: " ")
        #expect(b.customTitle == nil && b.title == b.defaultTitle)

        pane.move(c.id, to: 0)
        #expect(pane.tabs.map(\.id) == [c.id, a.id, b.id])
        pane.move(c.id, by: 1)
        #expect(pane.tabs.map(\.id) == [a.id, c.id, b.id])
        #expect(!pane.canMove(a.id, by: -1) && pane.canMove(a.id, by: 1))

        pane.select(a.id)
        pane.selectPrevious()
        #expect(pane.activeSessionID == b.id)
        pane.selectNext()
        #expect(pane.activeSessionID == a.id)

        // A running tab asks first; an ended one just closes.
        pane.requestClose(a.id)
        #expect(pane.closeConfirmationID == a.id && pane.tabs.count == 3)
        pane.requestClose(b.id)
        #expect(pane.tabs.map(\.id) == [a.id, c.id])
        pane.close(a.id)
        #expect(pane.closeConfirmationID == nil && pane.activeSessionID == c.id)
        pane.close(c.id)
        #expect(pane.tabs.isEmpty && pane.activeSessionID == nil)
    }

    @Test func zoomAndSettingsPersist() throws {
        let (context, pane) = try pane()
        pane.zoom(by: 2)
        #expect(pane.settings.fontSize == 14)
        #expect(context.prefs.double(TerminalSettings.Key.fontSize) == 14)
        pane.zoom(by: 100)
        #expect(pane.settings.fontSize == 28)
        #expect(!context.commands.perform("terminal.bigger"))
        #expect(context.commands.perform("terminal.actualSize"))
        #expect(pane.settings.fontSize == TerminalSettings.defaultFontSize)

        pane.settings.extraArguments = "--model opus"
        #expect(pane.claudeLine(prompt: "/calendrome:today") == "claude --model opus /calendrome:today")
        pane.setClaude(directory: "/tmp", command: "cc")
        #expect(context.endpoint.claudeCommand == "cc" && context.endpoint.claudeDirectory.path == "/tmp")
        #expect(pane.claudeLine() == "cc --model opus")
        pane.setClaude(command: " ")
        #expect(context.endpoint.claudeCommand == ServerEndpoint.defaultClaudeCommand)
    }

    @Test func tabsAreRestoredAndClaudeContinues() throws {
        let prefs = Prefs.ephemeral()
        func context() throws -> AppContext {
            AppContext(prefs: prefs, transport: try FixtureTransport(), clockSource: .fixed(Harness.now), zone: Harness.zone, monitorsEscape: false)
        }
        let first = try #require(try context().terminalPane)
        first.settings.restoreSessions = true
        first.newClaudeSession()
        first.newShellSession()
        first.rename(first.tabs[1].id, to: "logs")
        first.run(command: "npm test")   // one-off commands are not restored

        let second = try #require(try context().terminalPane)
        #expect(second.tabs.map(\.launch.kind) == [.claude, .shell])
        #expect(second.tabs[0].launch.commandLine == "claude --continue")
        #expect(second.tabs[1].title == "logs")
        #expect(second.tabs.allSatisfy { $0.startsWhenShown && $0.state == .idle })
        #expect(second.activeSessionID == second.tabs[0].id)

        second.settings.restoreSessions = false
        #expect(try #require(try context().terminalPane).tabs.isEmpty)
    }

    @Test func aSandboxedLaunchStartsShellsOnly() throws {
        var options = LaunchOptions(environment: [:])
        options.defaultsSuite = "dev.calendrome.mac.tests.unused"
        // Ephemeral prefs win: nothing spawns under test whatever the flags say.
        let context = AppContext(
            options: options, prefs: .ephemeral(), transport: try FixtureTransport(),
            clockSource: .fixed(Harness.now), zone: Harness.zone, monitorsEscape: false, registersFeatures: false
        )
        #expect(SwiftTermBridge.policy(for: context) == .nothing)
        #expect(context.options.isSandboxed)
    }
}

/// Real processes on a real pty, through the session class the pane uses.
@MainActor
@Suite(.serialized) struct TerminalPtyTests {
    private func launch(_ line: String?, kind: TerminalSession.Kind = .command) -> TerminalSession.Launch {
        // /bin/sh: no rc files of the user's, and quick.
        let shell = LoginShell(path: "/bin/sh")
        let directory = NSTemporaryDirectory()
        return TerminalSession.Launch(
            kind: kind, commandLine: line, directory: directory, shell: shell,
            environment: TerminalEnvironment.build(
                base: ["PATH": "/usr/bin:/bin", "HOME": directory, "CALENDROME_TEST_MARK": "mark-42"], shell: shell
            )
        )
    }

    @Test func aCommandRunsPrintsAndReportsItsExitStatus() async {
        let session = TerminalSession(launch: launch("echo calendrome-pty-ok $TERM $COLORTERM $CALENDROME_TEST_MARK; pwd; exit 3"))
        var states: [TerminalSession.State] = []
        session.onStateChange = { states.append($0.state) }
        #expect(session.state == .idle && session.processID == nil)
        session.start()
        #expect(session.state == .running)
        #expect(session.processID != nil)
        await waitFor { session.state == .exited(3) }
        await waitFor { session.transcript.contains("calendrome-pty-ok") }
        #expect(session.transcript.contains("calendrome-pty-ok xterm-256color truecolor mark-42"))
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().path
        #expect(session.transcript.contains(directory))
        #expect(states == [.running, .exited(3)])
        #expect(session.processID == nil)
        #expect(!session.info.isRunning)

        // Restart runs it again in the same tab.
        session.restart()
        #expect(session.state == .running)
        await waitFor { session.state == .exited(3) }
        await waitFor { session.transcript.components(separatedBy: "calendrome-pty-ok").count == 3 }
    }

    @Test func aCleanExitIsStatusZero() async {
        let session = TerminalSession(launch: launch("true"))
        session.start()
        await waitFor { session.state == .exited(0) }
    }

    @Test func inputReachesTheProcessAndTerminateEndsIt() async throws {
        let session = TerminalSession(launch: launch(nil, kind: .shell))
        session.start()
        let pid = try #require(session.processID)
        #expect(kill(pid, 0) == 0)
        session.send("echo typed-$((40 + 2))\n")
        await waitFor { session.transcript.contains("typed-42") }
        session.terminate()
        await waitFor { !session.state.isRunning }
        await waitFor { kill(pid, 0) != 0 }
        // Input after the end goes nowhere, and does not crash.
        session.send("echo late\n")
        session.terminate()
    }

    @Test func closingATabEndsItsChildProcesses() async throws {
        let context = try AppContext.fixtures()
        let pane = try #require(context.terminalPane)
        // forceLive: the one way a test context spawns.
        let session = pane.run(command: "sleep 600", forceLive: true)
        defer { session.kill() }
        // Swap the user's shell for /bin/sh semantics is not possible here; the login shell runs `sleep`.
        let pid = try #require(session.processID)
        await waitFor { kill(pid, 0) == 0 }
        pane.requestClose(session.id)
        #expect(pane.closeConfirmationID == session.id)
        pane.close(session.id)
        #expect(pane.tabs.isEmpty)
        await waitFor { kill(pid, 0) != 0 }

        // Quitting ends every tab's process.
        let other = pane.run(command: "sleep 600", forceLive: true)
        defer { other.kill() }
        let otherPID = try #require(other.processID)
        pane.terminateAll()
        await waitFor { kill(otherPID, 0) != 0 }
    }
}
