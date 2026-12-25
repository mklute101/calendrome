// No React source: the terminal pane's model and the `TerminalBridge`
// every feature calls. Tabs, the planner's quick launches, the context
// hand-off, the pop-out window, settings and session restore.

import AppKit
import Observation
import CalendromeKit

@MainActor
@Observable
public final class SwiftTermBridge: TerminalBridge {
    /// What this launch may start.
    public enum SpawnPolicy: Sendable, Hashable {
        /// Everything: a normal launch.
        case live
        /// Shells only. A sandboxed launch shows another database than
        /// the one a real Claude session would write to.
        case shellsOnly
        /// Nothing: tests and snapshots.
        case nothing
    }

    /// The line under the tab strip that takes one sentence for Claude.
    public struct Composer: Sendable, Hashable {
        public enum Mode: Sendable, Hashable {
            case quick(ClaudeQuickLaunch)
            case ask(ClaudeSubject)
        }

        public var mode: Mode
        /// What the sentence is about: the slash command or the item.
        public var chip: String
        public var placeholder: String
        public var text = ""
    }

    /// Where the configured Claude command is, as the login shell sees it.
    public enum CommandStatus: Sendable, Hashable {
        case unknown, checking
        case found(String)
        case missing
    }

    /// A saved tab, for restore.
    struct SavedSession: Codable, Hashable {
        var kind: TerminalSession.Kind
        var title: String?
        var directory: String
    }

    // MARK: State

    public private(set) var tabs: [TerminalSession] = []
    public private(set) var activeSessionID: UUID?
    public var settings: TerminalSettings {
        didSet {
            guard settings != oldValue else { return }
            settings.save(to: prefs)
            applyAppearance()
            if !settings.restoreSessions { prefs.set(nil as String?, for: TerminalSettings.Key.sessions) } else { saveSessions() }
        }
    }
    public var composer: Composer?
    /// The tab whose name is being edited.
    public var renamingID: UUID?
    /// The tab under the pointer (a seam: snapshots set it).
    public var hoveredTabID: UUID?
    /// The tab being dragged along the strip.
    @ObservationIgnored public var draggingTabID: UUID?
    /// The running tab the user asked to close.
    public var closeConfirmationID: UUID?
    public var settingsPresented = false
    /// True while the pane lives in its own window.
    public private(set) var isDetached: Bool
    public private(set) var commandStatus: CommandStatus = .unknown
    public private(set) var scheme: ThemeScheme = .light

    @ObservationIgnored public let policy: SpawnPolicy
    @ObservationIgnored private weak var context: AppContext?
    @ObservationIgnored private let prefs: Prefs
    @ObservationIgnored private let layout: WindowLayout
    @ObservationIgnored private let baseEnvironment: [String: String]
    @ObservationIgnored private var window: TerminalWindowController?
    @ObservationIgnored private var terminationObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var probedCommand: String?

    public init(context: AppContext, policy: SpawnPolicy? = nil) {
        self.context = context
        prefs = context.prefs
        layout = context.layout
        baseEnvironment = context.options.environment.isEmpty ? ProcessInfo.processInfo.environment : context.options.environment
        self.policy = policy ?? Self.policy(for: context)
        settings = TerminalSettings(prefs: context.prefs)
        isDetached = context.prefs.bool(TerminalSettings.Key.detached)
        restoreSessions()
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.terminateAll() }
        }
    }

    /// In-memory prefs (tests, snapshots) start nothing; a sandboxed
    /// launch starts shells only, unless `CALENDROME_TERMINAL_LIVE` is set.
    static func policy(for context: AppContext) -> SpawnPolicy {
        if context.prefs.isEphemeral { return .nothing }
        if context.options.isSandboxed, context.options.environment["CALENDROME_TERMINAL_LIVE"] == nil { return .shellsOnly }
        return .live
    }

    // MARK: TerminalBridge

    public var sessions: [TerminalSessionInfo] {
        let active = tabs.filter { $0.id == activeSessionID }
        return (active + tabs.filter { $0.id != activeSessionID }).map(\.info)
    }

    public var activeSession: TerminalSession? {
        tabs.first { $0.id == activeSessionID }
    }

    public func session(_ id: UUID) -> TerminalSession? {
        tabs.first { $0.id == id }
    }

    /// A new session running `command`. A line that starts the configured
    /// Claude command makes a Claude session, which later prompts reuse.
    public func run(command: String) {
        run(command: command, forceLive: false)
    }

    @discardableResult
    func run(command: String, forceLive: Bool) -> TerminalSession {
        let kind: TerminalSession.Kind = ClaudeCommandLine.isClaude(command, command: endpoint.claudeCommand) ? .claude : .command
        let session = makeSession(kind: kind, commandLine: command, forceLive: forceLive)
        add(session)
        session.start()
        reveal()
        return session
    }

    /// Types into the active session; with none, into a new shell.
    public func send(text: String) {
        let session = activeSession.flatMap { $0.state.isRunning ? $0 : nil } ?? newShellSession()
        session.send(text)
        reveal()
    }

    public func reveal() {
        if isDetached {
            showWindow()
        } else {
            layout.terminalVisible = true
        }
        focusSoon()
    }

    // MARK: Sessions

    private var endpoint: ServerEndpoint { context?.endpoint ?? ServerEndpoint() }

    private func makeSession(
        kind: TerminalSession.Kind, commandLine: String?, title: String? = nil, forceLive: Bool = false
    ) -> TerminalSession {
        let shell = LoginShell.current(environment: baseEnvironment)
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        let launch = TerminalSession.Launch(
            kind: kind,
            commandLine: commandLine,
            directory: endpoint.claudeDirectory.path,
            shell: shell,
            environment: TerminalEnvironment.build(base: baseEnvironment, shell: shell, version: version)
        )
        let spawns: Bool
        switch policy {
        case .live: spawns = true
        case .shellsOnly: spawns = kind == .shell || forceLive
        case .nothing: spawns = forceLive
        }
        let session = TerminalSession(launch: launch, title: title, spawns: spawns, scrollback: settings.scrollback)
        session.apply(palette: .palette(for: scheme), font: settings.font, scrollback: settings.scrollback)
        session.onStateChange = { [weak self] _ in self?.saveSessions() }
        return session
    }

    private func add(_ session: TerminalSession, activate: Bool = true) {
        tabs.append(session)
        if activate || activeSessionID == nil { activeSessionID = session.id }
        saveSessions()
    }

    /// The command line of a Claude session.
    public func claudeLine(prompt: String? = nil, resume: ClaudeCommandLine.Resume? = nil) -> String {
        ClaudeCommandLine.line(
            command: endpoint.claudeCommand, extraArguments: settings.extraArguments, resume: resume, prompt: prompt,
            shell: LoginShell.current(environment: baseEnvironment).flavor
        )
    }

    @discardableResult
    public func newClaudeSession(prompt: String? = nil, resume: ClaudeCommandLine.Resume? = nil) -> TerminalSession {
        let session = makeSession(kind: .claude, commandLine: claudeLine(prompt: prompt, resume: resume))
        add(session)
        session.start()
        reveal()
        return session
    }

    @discardableResult
    public func newShellSession() -> TerminalSession {
        let session = makeSession(kind: .shell, commandLine: nil)
        add(session)
        session.start()
        reveal()
        return session
    }

    /// What the + button starts.
    @discardableResult
    public func newTab() -> TerminalSession {
        settings.newTabKind == .shell ? newShellSession() : newClaudeSession()
    }

    public func select(_ id: UUID) {
        guard session(id) != nil else { return }
        activeSessionID = id
        startActiveIfWaiting()
        focusSoon()
    }

    public func selectNext() { step(1) }
    public func selectPrevious() { step(-1) }

    private func step(_ delta: Int) {
        guard !tabs.isEmpty, let index = tabs.firstIndex(where: { $0.id == activeSessionID }) else { return }
        select(tabs[(index + delta + tabs.count) % tabs.count].id)
    }

    /// The pane came on screen: a restored tab starts now, not at launch.
    public func startActiveIfWaiting() {
        guard let session = activeSession, session.startsWhenShown, session.state == .idle else { return }
        session.start()
    }

    /// Closes a tab, asking first when a process still runs in it.
    public func requestClose(_ id: UUID) {
        guard let session = session(id) else { return }
        if session.state.isRunning {
            closeConfirmationID = id
        } else {
            close(id)
        }
    }

    /// Closes a tab and ends its process.
    public func close(_ id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let session = tabs.remove(at: index)
        session.onStateChange = nil
        session.terminate()
        session.view.removeFromSuperview()
        if closeConfirmationID == id { closeConfirmationID = nil }
        if renamingID == id { renamingID = nil }
        if activeSessionID == id {
            activeSessionID = tabs.isEmpty ? nil : tabs[min(index, tabs.count - 1)].id
            startActiveIfWaiting()
        }
        saveSessions()
    }

    /// An empty name goes back to the terminal's own title.
    public func rename(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        session(id)?.customTitle = trimmed.isEmpty ? nil : trimmed
        if renamingID == id { renamingID = nil }
        saveSessions()
    }

    /// Moves a tab to `index` of the strip.
    public func move(_ id: UUID, to index: Int) {
        guard let from = tabs.firstIndex(where: { $0.id == id }) else { return }
        let session = tabs.remove(at: from)
        tabs.insert(session, at: max(0, min(tabs.count, index)))
        saveSessions()
    }

    public func move(_ id: UUID, by delta: Int) {
        guard let from = tabs.firstIndex(where: { $0.id == id }) else { return }
        move(id, to: from + delta)
    }

    public func canMove(_ id: UUID, by delta: Int) -> Bool {
        guard let from = tabs.firstIndex(where: { $0.id == id }) else { return false }
        return tabs.indices.contains(from + delta)
    }

    public func restart(_ id: UUID) {
        session(id)?.restart()
    }

    /// Ends every process: the app is quitting.
    public func terminateAll() {
        for session in tabs { session.terminate() }
    }

    // MARK: Claude

    /// The session a prompt goes to: the active tab when it is a running
    /// Claude, else the first running Claude.
    public var reusableClaudeSession: TerminalSession? {
        func usable(_ session: TerminalSession) -> Bool { session.launch.kind == .claude && session.state.isRunning }
        if let active = activeSession, usable(active) { return active }
        return tabs.first(where: usable)
    }

    /// Hands `prompt` to Claude. With no Claude running it is the first
    /// prompt of a new session (an argument: nothing is typed). Into a
    /// running session it is pasted and left for the user to send: the
    /// app cannot see what that session is showing, and a Return there
    /// could answer a permission dialog.
    @discardableResult
    public func claude(prompt: String) -> TerminalSession {
        if let session = reusableClaudeSession { return paste(prompt, into: session) }
        return newClaudeSession(prompt: prompt)
    }

    /// Puts `prompt` in front of Claude and never sends it: pasted into
    /// the running session, or into a new one started without a prompt.
    @discardableResult
    public func pasteToClaude(_ prompt: String) -> TerminalSession {
        paste(prompt, into: reusableClaudeSession ?? newClaudeSession())
    }

    private func paste(_ prompt: String, into session: TerminalSession) -> TerminalSession {
        activeSessionID = session.id
        session.paste(prompt) { [weak self] pasted in
            guard let toasts = self?.context?.toasts else { return }
            if pasted {
                toasts.show(.info(TerminalCopy.pastedIntoClaude))
            } else {
                toasts.error(TerminalCopy.claudeNotReady)
            }
        }
        reveal()
        return session
    }

    /// A planner skill: runs at once, or opens the composer when the
    /// skill wants a sentence.
    public func launch(_ quick: ClaudeQuickLaunch, sentence: String? = nil) {
        // Without the plugin the skill is an unknown command in that session.
        if let context, ShellServices.of(context).claude.blocksSkills {
            ShellServices.of(context).offerConnect()
            return
        }
        if quick.takesSentence, sentence == nil {
            composer = Composer(mode: .quick(quick), chip: quick.slashCommand, placeholder: quick.placeholder)
            reveal()
        } else {
            claude(prompt: quick.prompt(sentence: sentence))
        }
    }

    /// The prompt that hands `subject` to Claude, for the week on screen.
    public func prompt(about subject: ClaudeSubject, question: String? = nil) -> String {
        guard let store = context?.store else {
            return ClaudePrompt.ask(about: subject, question: question, weekStart: "")
        }
        return ClaudePrompt.ask(
            about: subject, question: question, weekStart: store.weekStart, meta: store.meta, zone: store.zone
        )
    }

    /// "Ask Claude about this": opens the composer on the subject, so the
    /// user says what they want. A `question` sends at once.
    public func ask(about subject: ClaudeSubject, question: String? = nil) {
        // Without the MCP server Claude cannot see the week it is asked about.
        if let context, ShellServices.of(context).claude.blocksQuestions {
            ShellServices.of(context).offerConnect()
            return
        }
        if let question {
            claude(prompt: prompt(about: subject, question: question))
        } else {
            composer = Composer(
                mode: .ask(subject),
                chip: ClaudePrompt.label(subject, weekStart: context?.store.weekStart ?? ""),
                placeholder: TerminalCopy.askPlaceholder
            )
            reveal()
        }
    }

    /// Sends what the composer holds and closes it.
    public func submitComposer() {
        guard let composer else { return }
        self.composer = nil
        switch composer.mode {
        case .quick(let quick): claude(prompt: quick.prompt(sentence: composer.text))
        case .ask(let subject): claude(prompt: prompt(about: subject, question: composer.text))
        }
    }

    public func cancelComposer() {
        composer = nil
        focusSoon()
    }

    // MARK: View actions

    public func clear() { activeSession?.clear() }
    public func find() { activeSession?.showFind() }

    public func zoom(by delta: Double) {
        settings.fontSize = TerminalSettings.clampFont(settings.fontSize + delta)
    }

    public func resetZoom() {
        settings.fontSize = TerminalSettings.defaultFontSize
    }

    /// The scheme the pane is drawn in; recolours every session.
    public func setScheme(_ scheme: ThemeScheme) {
        guard scheme != self.scheme else { return }
        self.scheme = scheme
        applyAppearance()
    }

    private func applyAppearance() {
        let palette = TerminalPalette.palette(for: scheme)
        let font = settings.font
        for session in tabs { session.apply(palette: palette, font: font, scrollback: settings.scrollback) }
    }

    public var palette: TerminalPalette { .palette(for: scheme) }

    private func focusSoon() {
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(60))
            guard let self, self.composer == nil else { return }
            self.activeSession?.focus()
        }
    }

    // MARK: Pane and window

    /// True when the terminal is on screen, docked or in its window.
    public var isVisible: Bool {
        isDetached ? (window?.isVisible ?? false) : layout.terminalVisible
    }

    /// Cmd-J: show or hide, wherever the pane lives.
    public func toggleVisibility() {
        if isDetached {
            if window?.isVisible == true { window?.hide() } else { reveal() }
        } else if layout.terminalVisible {
            layout.terminalVisible = false
        } else {
            reveal()
        }
    }

    /// Moves the pane into its own window.
    public func detach() {
        guard !isDetached else { return showWindow() }
        isDetached = true
        prefs.set(true, for: TerminalSettings.Key.detached)
        layout.terminalVisible = false
        showWindow()
        focusSoon()
    }

    /// Puts the pane back beside the week.
    public func attach() {
        guard isDetached else { return }
        isDetached = false
        prefs.set(false, for: TerminalSettings.Key.detached)
        window?.close()
        window = nil
        layout.terminalVisible = true
        focusSoon()
    }

    /// The window was closed: the terminal is hidden, still detached,
    /// and the next reveal shows the same window again.
    func windowDidClose() {}

    private func showWindow() {
        // No windows without an app on screen (tests, snapshots).
        guard policy != .nothing, let context else { return }
        if window == nil { window = TerminalWindowController(bridge: self, context: context, prefs: prefs) }
        window?.show()
        AppLog.debug("terminal window shown: \(window?.frameDescription ?? "none")")
    }

    // MARK: Settings

    /// Saves the directory and the command (they live in `ServerEndpoint`).
    public func setClaude(directory: String? = nil, command: String? = nil) {
        guard let context else { return }
        var endpoint = context.endpoint
        if let directory {
            let trimmed = directory.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return }
            endpoint.claudeDirectory = URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath, isDirectory: true)
        }
        if let command {
            let trimmed = command.trimmingCharacters(in: .whitespaces)
            endpoint.claudeCommand = trimmed.isEmpty ? ServerEndpoint.defaultClaudeCommand : trimmed
        }
        guard endpoint != context.endpoint else { return }
        context.endpoint = endpoint
        endpoint.save(to: prefs)
        if command != nil { commandStatus = .unknown }
    }

    public var claudeDirectory: String { endpoint.claudeDirectory.path }
    public var claudeCommand: String { endpoint.claudeCommand }

    /// Asks the login shell where the Claude command is. Cached per command.
    public func checkCommand(force: Bool = false) async {
        let command = endpoint.claudeCommand
        if !force, probedCommand == command, commandStatus != .unknown { return }
        guard policy != .nothing else { return }
        probedCommand = command
        commandStatus = .checking
        let shell = LoginShell.current(environment: baseEnvironment)
        let probe = await ShellProbe.capture(shell: shell, base: baseEnvironment)
        guard probedCommand == command else { return }
        let word = ShellProbe.executableWord(of: command) ?? command
        if let path = probe?.resolve(word) {
            commandStatus = .found(path)
        } else {
            commandStatus = .missing
        }
    }

    // MARK: Restore

    private func saveSessions() {
        guard settings.restoreSessions else { return }
        let saved = tabs.filter { $0.launch.kind != .command }.map {
            SavedSession(kind: $0.launch.kind, title: $0.customTitle, directory: $0.launch.directory)
        }
        let data = (try? JSONEncoder().encode(saved)) ?? Data()
        prefs.set(String(data: data, encoding: .utf8), for: TerminalSettings.Key.sessions)
    }

    static func decodeSessions(_ raw: String?) -> [SavedSession] {
        guard let raw, let data = raw.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([SavedSession].self, from: data)) ?? []
    }

    /// Reopens the saved tabs, not yet started. A Claude tab continues
    /// the latest conversation of its directory (`claude --continue`)
    /// when it is first shown.
    private func restoreSessions() {
        guard settings.restoreSessions else { return }
        for saved in Self.decodeSessions(prefs.string(TerminalSettings.Key.sessions)) {
            let line = saved.kind == .claude ? claudeLine(resume: .latest) : nil
            let session = makeSession(kind: saved.kind, commandLine: line, title: saved.title)
            session.startsWhenShown = true
            tabs.append(session)
        }
        activeSessionID = tabs.first?.id
    }

    /// A tab that shows `transcript` with no process behind it: snapshots.
    @discardableResult
    func addPreview(
        kind: TerminalSession.Kind, title: String? = nil, transcript: String = "",
        state: TerminalSession.State = .running, note: String? = nil, activate: Bool = true
    ) -> TerminalSession {
        let session = makeSession(kind: kind, commandLine: kind == .claude ? claudeLine() : nil, title: title)
        session.feed(transcript)
        session.setPreviewState(state, note: note)
        session.markPreview()
        add(session, activate: activate)
        return session
    }

    func setDetachedForPreview(_ detached: Bool) { isDetached = detached }
    func setCommandStatusForPreview(_ status: CommandStatus) { commandStatus = status }

    /// Takes over the requests made before the pane existed.
    public func replay(_ request: PendingTerminalBridge.Request) {
        switch request {
        case .run(let command): run(command: command)
        case .send(let text): send(text: text)
        case .reveal: reveal()
        }
    }
}

extension AppContext {
    /// The terminal pane's model, once the Terminal feature installed it.
    public var terminalPane: SwiftTermBridge? { terminal as? SwiftTermBridge }

    /// "Ask Claude about this": the context-menu action of a task, a
    /// block or an envelope. Opens the pane with the item named; a
    /// `question` sends at once.
    public func askClaude(about subject: ClaudeSubject, question: String? = nil) {
        if let pane = terminalPane {
            pane.ask(about: subject, question: question)
        } else {
            let prompt = ClaudePrompt.ask(
                about: subject, question: question, weekStart: store.weekStart, meta: store.meta, zone: store.zone
            )
            terminal.run(command: ClaudeCommandLine.line(
                command: endpoint.claudeCommand, prompt: prompt, shell: LoginShell.current().flavor
            ))
        }
    }
}
