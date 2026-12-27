// No React source: what the Shell keeps alive for one `AppContext`: the
// supervisor, the notification scheduler, the global shortcuts, the
// login item, the palette and onboarding state, and the window actions
// only SwiftUI can hand out.

import SwiftUI
import AppKit
import ObjectiveC
import ServiceManagement
import CalendromeKit

@MainActor
@Observable
public final class ShellServices {
    public static let bundleID = "dev.calendrome.mac"

    public let supervisor: ServerSupervisor
    public let notifications: NotificationScheduler
    public let hotKeys: HotKeyCenter
    public let loginItem: LoginItem
    public let palette: PaletteState
    public let onboarding: OnboardingModel
    /// Claude Code's side: what it has, Connect, the MCP launcher.
    public let claude: ClaudeConnection
    /// "Report a Problem" and the developer's bug capture.
    public private(set) var reports: ReportCenter!
    /// The Settings tab showing; set it before `showSettings()` to land on one.
    public var settingsTab: SettingsTab = .general
    /// True when this launch may touch the machine: post notifications,
    /// register global shortcuts and a login item. False for tests,
    /// snapshots, fixtures and sandboxed launches.
    public let isLive: Bool

    @ObservationIgnored private weak var context: AppContext?
    /// Captured from a view that is always alive (the menu bar label).
    @ObservationIgnored public var openWindow: OpenWindowAction?
    @ObservationIgnored public var openSettings: OpenSettingsAction?
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []
    @ObservationIgnored private var started = false

    init(context: AppContext) {
        self.context = context
        let usesFixtures = context.store.api.baseURL == FixtureTransport.baseURL
        let live = !context.options.isSandboxed && !usesFixtures && Bundle.main.bundleIdentifier == Self.bundleID
        isLive = live
        // No server behind fixtures or an in-memory context: probe nothing.
        let offline = usesFixtures || context.prefs.isEphemeral
        let environment = context.options.environment.isEmpty ? ProcessInfo.processInfo.environment : context.options.environment
        // Tests and snapshots get no directory at all, whatever the environment says.
        let support = offline ? nil : AppSupport.resolve(environment: environment, isRealApp: live)
        supervisor = ServerSupervisor(
            context: context, attachOnly: context.options.noSupervisor, inert: offline, support: support
        )
        // Claude's real configuration is only for the real app. A test
        // launch may use one it was handed.
        let ownsClaudeConfig = live || !(environment["CLAUDE_CONFIG_DIR"] ?? "").isEmpty
        claude = ClaudeConnection(
            context: context, supervisor: supervisor, io: .live,
            blocked: offline || !ownsClaudeConfig || support == nil ? ShellCopy.Claude.sandboxBlocked : nil
        )
        let holder = ResponseRelay()
        let client: any NotificationClient = live
            ? SystemNotificationClient { action, block, title, body, category in
                await holder.forward(action, block, title, body, category)
            }
            // A rehearsal of first run gets to answer the permission step.
            : RecordingNotificationClient(state: context.layout.onboardingPresented ? .notDetermined : .authorized)
        notifications = NotificationScheduler(context: context, client: client, isLive: live)
        hotKeys = HotKeyCenter(prefs: context.prefs, registersGlobally: live)
        loginItem = LoginItem(isLive: live)
        palette = PaletteState()
        onboarding = OnboardingModel(context: context, locateClaude: ClaudeCommand.locator(fixtures: offline))
        holder.scheduler = notifications
        notifications.showMainWindow = { [weak self] in self?.showMainWindow() }
        hotKeys.onFire = { [weak self] action in self?.fired(action) }
        onboarding.services = self
        supervisor.onSettled = { [weak self] in self?.claude.refreshLauncher() }
        reports = ReportCenter(context: context, services: self, support: support, isLive: live)
    }

    private static let key = malloc(1)!

    /// The services of a context, made on first use.
    public static func of(_ context: AppContext) -> ShellServices {
        if let existing = objc_getAssociatedObject(context, key) as? ShellServices { return existing }
        let services = ShellServices(context: context)
        objc_setAssociatedObject(context, key, services, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return services
    }

    // MARK: Lifecycle

    public static let lastRouteKey = "calendrome-last-route"

    /// Starts with the app and stops with it. Nothing happens in a
    /// process that never launches an NSApplication (tests, snapshots).
    func followAppLifecycle() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: NSApplication.didFinishLaunchingNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.start() }
        })
        observers.append(center.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        })
    }

    /// Once the app is up: follow the week for notifications, register
    /// the shortcuts. The supervisor is started by the app delegate.
    public func start() {
        guard !started else { return }
        started = true
        if isLive, yieldToRunningInstance() { return }
        rememberRoute()
        presentMainWindowIfMissing()
        notifications.start()
        hotKeys.start()
        Task { await notifications.refreshAuthorization() }
        Task { await claude.refresh() }
    }

    /// Quit: drop the shortcuts. Pending notifications stay (they are the
    /// point), and so does a server this app started.
    public func stop() {
        hotKeys.stop()
    }

    /// SwiftUI holds the main window back when the app is launched
    /// without a user session in front of it (a locked screen, a login
    /// item at boot). Ask for it once the scene actions are in hand.
    private func presentMainWindowIfMissing() {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard let self, self.mainWindow == nil, let openWindow = self.openWindow else { return }
            AppLog.debug("shell: no main window after launch; opening it")
            openWindow(id: CalendromeScenes.mainWindowID)
        }
    }

    /// One Calendrome per login session: a second copy brings the first
    /// forward and quits. Only a real launch checks.
    private func yieldToRunningInstance() -> Bool {
        let me = NSRunningApplication.current
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID)
            .filter { $0.processIdentifier != me.processIdentifier && !$0.isTerminated }
        guard let first = others.first else { return false }
        AppLog.debug("shell: already running as pid \(first.processIdentifier); handing over")
        first.activate()
        NSApp.terminate(nil)
        return true
    }

    /// Reopen on the view that was showing (the week itself always
    /// starts on today).
    private func rememberRoute() {
        guard let context else { return }
        withObservationTracking {
            _ = context.router.destination
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, let context = self.context else { return }
                context.prefs.set(context.router.destination.rawValue, for: Self.lastRouteKey)
                self.rememberRoute()
            }
        }
    }

    func restoreRoute() {
        guard let context, context.options.destination == nil,
              let stored = context.prefs.string(Self.lastRouteKey).flatMap(AppDestination.init(rawValue:)),
              stored != context.router.destination
        else { return }
        context.router.go(stored)
    }

    // MARK: Dock

    /// Today's current and next block, and the two things worth doing
    /// from the Dock.
    public func dockMenu() -> NSMenu {
        let menu = NSMenu()
        guard let context else { return menu }
        let playing = context.store.nowPlaying
        func info(_ title: String) {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }
        if let title = playing.currentTitle {
            info(ShellCopy.Dock.now([title, playing.currentDetail].compactMap { $0 }.joined(separator: " · ")))
        } else {
            info(ShellCopy.Dock.free)
        }
        if let next = playing.nextLine { info(next) }
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(title: ShellCopy.Dock.palette) { [weak self] in self?.openPalette() })
        menu.addItem(ClosureMenuItem(title: ShellCopy.Dock.plan) { [weak self] in
            self?.openClaude(prompt: ShellCopy.Onboarding.weekPrompt)
        })
        return menu
    }

    // MARK: Onboarding

    public func replayOnboarding() {
        showMainWindow()
        context?.layout.onboardingPresented = true
    }

    // MARK: Windows

    public var mainWindow: NSWindow? {
        let candidates = NSApp?.windows.filter { !$0.isSheet && $0.canBecomeMain } ?? []
        return candidates.first { $0.identifier?.rawValue.hasPrefix(CalendromeScenes.mainWindowID) == true }
    }

    /// Brings the main window forward, reopening it when it was closed.
    public func showMainWindow() {
        // No application in a test or a snapshot.
        guard NSApp != nil else { return }
        NSApp.activate()
        if let window = mainWindow, window.isVisible || openWindow == nil {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        } else {
            openWindow?(id: CalendromeScenes.mainWindowID)
        }
    }

    /// The summon shortcut: forward when hidden or behind, hidden when frontmost.
    public func toggleApp() {
        guard NSApp != nil else { return }
        if NSApp.isActive, mainWindow?.isKeyWindow == true {
            NSApp.hide(nil)
        } else {
            showMainWindow()
        }
    }

    public func openPalette() {
        showMainWindow()
        palette.reset()
        context?.layout.paletteOpen = true
    }

    public func showSettings() {
        guard NSApp != nil else { return }
        NSApp.activate()
        if let openSettings {
            openSettings()
        } else {
            NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
        }
    }

    private func fired(_ action: HotKeyAction) {
        switch action {
        case .summon: toggleApp()
        case .palette: openPalette()
        }
    }

    // MARK: Terminal

    /// A new Claude session in the terminal pane, optionally with a
    /// first prompt (a slash command or a sentence).
    public func openClaude(prompt: String? = nil) {
        guard let context else { return }
        // A skill sent into a session without the plugin is a dead end.
        if prompt?.hasPrefix("/") == true, claude.blocksSkills {
            offerConnect()
            return
        }
        showMainWindow()
        // Quoted for the login shell that will read it (`ClaudeCommand.line`
        // is the form shown to a person).
        context.terminal.run(command: ClaudeCommandLine.line(
            command: context.endpoint.claudeCommand, prompt: prompt, shell: LoginShell.current().flavor
        ))
    }

    /// Claude is not connected: say so and open the step that fixes it.
    public func offerConnect() {
        context?.toasts.info(ShellCopy.Claude.notConnectedToast)
        settingsTab = .claude
        showSettings()
    }

    // MARK: Help

    /// The docs page the running server serves; the repository when it is down.
    public var docsURL: URL {
        guard let context, context.store.reachability.isUp else { return ShellCopy.repositoryURL }
        return context.endpoint.baseURL.appending(path: ShellCopy.docsPath)
    }
}

/// A menu item that runs a closure (the Dock menu has no responder chain to lean on).
final class ClosureMenuItem: NSMenuItem {
    private nonisolated let handler: @MainActor () -> Void

    init(title: String, handler: @escaping @MainActor () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not decodable") }

    @objc private func run() {
        // AppKit sends menu actions on the main thread.
        let handler = handler
        MainActor.assumeIsolated { handler() }
    }
}

/// Hands a notification response to the scheduler, which is built after
/// the client that reports it.
private final class ResponseRelay: @unchecked Sendable {
    @MainActor weak var scheduler: NotificationScheduler?

    func forward(_ action: String?, _ block: String, _ title: String, _ body: String, _ category: String) async {
        await MainActor.run { scheduler }?.handle(
            actionID: action, blockID: block, title: title, body: body, categoryID: category
        )
    }
}

/// The shell line the terminal runs for Claude.
public enum ClaudeCommand {
    /// Finds the command on this Mac; fixtures answer without a shell.
    nonisolated static func locator(fixtures: Bool) -> @Sendable (String) async -> String? {
        if fixtures { return { _ in "/opt/homebrew/bin/claude" } }
        return { await LiveServerIO.locateCommand($0) }
    }

    /// `claude "/calendrome:week"`: the line as onboarding shows it to a
    /// person. What the terminal runs is `ClaudeCommandLine.line`.
    public static func line(_ command: String, prompt: String?) -> String {
        guard let prompt, !prompt.isEmpty else { return command }
        var escaped = ""
        for character in prompt {
            if "\\\"$`".contains(character) { escaped.append("\\") }
            escaped.append(character)
        }
        return "\(command) \"\(escaped)\""
    }
}

/// Launch at login, through SMAppService. Off the record on a test launch.
@MainActor
@Observable
public final class LoginItem {
    public private(set) var isEnabled = false
    public private(set) var error: String?
    public let isLive: Bool

    init(isLive: Bool) {
        self.isLive = isLive
        refresh()
    }

    public func refresh() {
        guard isLive else { return }
        isEnabled = SMAppService.mainApp.status == .enabled
    }

    public func set(_ enabled: Bool) {
        error = nil
        guard isLive else {
            isEnabled = enabled
            return
        }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            self.error = ShellCopy.Settings.loginItemFailed(error.localizedDescription)
        }
        refresh()
    }
}
