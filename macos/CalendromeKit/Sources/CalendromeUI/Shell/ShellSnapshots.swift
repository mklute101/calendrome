// The Shell's entries for `calendrome-snap`: every native-only surface
// and the states of each worth looking at.

import SwiftUI
import CalendromeKit

extension ShellFeature {
    /// A weekday morning inside the demo week, mid-block (Fri 10:20 New York).
    static let midBlock = Date(timeIntervalSince1970: 1_792_154_700 + 95 * 60)

    /// The same Friday at 13:20: inside a placement, so the quick actions show.
    static let midPlacement = Date(timeIntervalSince1970: 1_792_154_700 + 275 * 60)

    public static var snapshots: [SnapshotEntry] {
        menuBarSnapshots + settingsSnapshots + onboardingSnapshots + paletteSnapshots + serverSnapshots + reportSnapshots
    }

    private static func framed<Content: View>(_ content: Content) -> some View {
        FramedSnapshot { content }
    }

    // MARK: Reports

    private static var reportSnapshots: [SnapshotEntry] {
        let note = "Dragging a block to Thursday lands it an hour late."
        return [
            SnapshotEntry(
                name: "report", summary: "Report a Problem: the sheet, nothing written yet",
                size: CGSize(width: 520, height: 470), route: .timeline
            ) { _ in ReportProblemSheet() },
            SnapshotEntry(
                name: "report/filled", summary: "Report a Problem: a note, the screenshot box ticked",
                size: CGSize(width: 520, height: 500), route: .budget
            ) { _ in ReportProblemSheet(note: note, screenshot: true) },
            SnapshotEntry(
                name: "developer/prompt", summary: "Developer mode: the one-line bug capture over the week",
                size: CGSize(width: 1100, height: 420),
                prepare: { context in
                    let reports = ShellServices.of(context).reports!
                    reports.setDeveloperMode(true)
                    reports.capturePromptOpen = true
                }
            ) { _ in
                WeekRouteView().overlay(alignment: .top) { CaptureBugPrompt(note: note).padding(.top, 60) }
            },
            SnapshotEntry(
                name: "developer/toast", summary: "Developer mode: the saved-report toast with Reveal and Send to Claude",
                size: CGSize(width: 520, height: 120),
                prepare: { context in
                    context.toasts.show(ShellCopy.Report.saved, actions: [
                        ToastButton(ShellCopy.Report.reveal) {}, ToastButton(ShellCopy.Report.sendToClaude) {},
                    ])
                }
            ) { _ in ToastOverlay().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing) },
        ]
    }

    // MARK: Menu bar

    private static var menuBarSnapshots: [SnapshotEntry] {
        let size = CGSize(width: 360, height: 520)
        return [
            SnapshotEntry(
                name: "menu-bar", summary: "The menu bar extra's content, work view, in a block", size: size,
                makeContext: { try AppContext.fixtures(now: midBlock) },
                prepare: { await $0.store.load([.currentWeek, .tasks]) }
            ) { _ in framed(MenuBarContentView()) },
            SnapshotEntry(
                name: "menu-bar/actions", summary: "The menu bar content inside a placement: confirm, complete, skip, snooze", size: size,
                makeContext: { try AppContext.fixtures(now: midPlacement) },
                prepare: { await $0.store.load([.currentWeek, .tasks]) }
            ) { _ in framed(MenuBarContentView()) },
            SnapshotEntry(
                name: "menu-bar/all", summary: "The menu bar content with personal blocks showing", size: size,
                makeContext: { try AppContext.fixtures(now: midBlock) },
                prepare: {
                    $0.store.categoryView = .all
                    await $0.store.load([.currentWeek, .tasks])
                }
            ) { _ in framed(MenuBarContentView()) },
            SnapshotEntry(
                name: "menu-bar/free", summary: "The menu bar content between blocks (Friday 08:45)", size: size,
                prepare: { await $0.store.load([.currentWeek, .tasks]) }
            ) { _ in framed(MenuBarContentView()) },
            SnapshotEntry(
                name: "menu-bar/label", summary: "The status item: icon, block, countdown",
                size: CGSize(width: 360, height: 60),
                makeContext: { try AppContext.fixtures(now: midBlock) },
                prepare: { await $0.store.load([.currentWeek]) }
            ) { _ in MenuBarLabelView().font(.system(size: 13)).padding() },
        ]
    }

    // MARK: Settings

    private static var settingsSnapshots: [SnapshotEntry] {
        var entries = [
            SnapshotEntry(name: "settings", summary: "The Settings scene", size: CGSize(width: 560, height: 460)) { _ in
                SettingsView()
            },
        ]
        for tab in SettingsTab.allCases {
            entries.append(SnapshotEntry(
                name: "settings/\(tab.rawValue)", summary: "Settings: \(tab.title)", size: CGSize(width: 560, height: 520),
                prepare: { context in
                    let services = ShellServices.of(context)
                    services.settingsTab = tab
                    if tab == .server {
                        services.supervisor.preview(.spawned(pid: 4242, db: "/Users/sam/calendrome/calendrome.db"), node: "/opt/homebrew/bin/node")
                        context.endpoint.repoDirectory = URL(fileURLWithPath: "/Users/sam/dev/calendrome")
                    }
                    if tab == .claude { services.claude.preview(Self.connectedClaude) }
                    if tab == .shortcuts {
                        services.hotKeys.set(HotKeyAction.summon.suggestion, for: .summon)
                    }
                    if tab == .notifications {
                        await context.store.load([.currentWeek])
                        await services.notifications.sync()
                    }
                }
            ) { _ in SettingsPane(tab: tab).frame(width: 560).frame(maxHeight: .infinity, alignment: .top) })
        }
        return entries
    }

    // MARK: Onboarding

    private static var onboardingSnapshots: [SnapshotEntry] {
        let size = CGSize(width: 640, height: 560)
        func entry(
            _ name: String, _ summary: String, step: OnboardingStep, fixtureSet: String? = nil,
            prepare: (@MainActor (AppContext, ShellServices) async -> Void)? = nil
        ) -> SnapshotEntry {
            SnapshotEntry(
                name: name, summary: summary, size: size, fixtureSet: fixtureSet,
                prepare: { context in
                    let services = ShellServices.of(context)
                    services.onboarding.step = step
                    services.onboarding.claude = .found("/opt/homebrew/bin/claude")
                    services.onboarding.claudeDirectory = URL(fileURLWithPath: NSHomeDirectory()).appending(path: "planning")
                    services.claude.preview(Self.connectedClaude)
                    await context.store.load([.projects, .categories, .envelopes])
                    await prepare?(context, services)
                }
            ) { _ in OnboardingView() }
        }
        return [
            entry("onboarding", "Onboarding: welcome", step: .welcome),
            entry("onboarding/server-starting", "Onboarding: the server is being started", step: .server) { _, services in
                services.supervisor.preview(.starting)
            },
            entry("onboarding/server-started", "Onboarding: the server came up", step: .server) { _, services in
                services.supervisor.preview(.spawned(pid: 4242, db: "/Users/sam/dev/calendrome/calendrome.db"))
            },
            entry("onboarding/server-not-built", "Onboarding: dist/ is missing", step: .server) { _, services in
                services.supervisor.preview(.failed(.notBuilt(script: "/Users/sam/dev/calendrome/dist/src/gui/server.js")))
            },
            entry("onboarding/server-no-repo", "Onboarding: no checkout known", step: .server) { _, services in
                services.supervisor.preview(.failed(.noRepository))
            },
            entry("onboarding/setup", "Onboarding: what is already configured", step: .setup),
            entry("onboarding/setup-empty", "Onboarding: an empty database", step: .setup, fixtureSet: "empty"),
            entry("onboarding/notifications", "Onboarding: the notification ask", step: .notifications),
            entry("onboarding/database", "Onboarding: start fresh, or use a database you already have", step: .database) { _, services in
                services.onboarding.previewFresh = "/Users/sam/Library/Application Support/Calendrome/calendrome.db"
            },
            entry("onboarding/database-existing", "Onboarding: an existing database picked", step: .database) { _, services in
                services.onboarding.previewFresh = "/Users/sam/Library/Application Support/Calendrome/calendrome.db"
                services.onboarding.databaseChoice = .existing(Bundle.main.executablePath ?? "/usr/bin/true")
            },
            entry("onboarding/database-running", "Onboarding: a server is already running", step: .database) { _, services in
                services.onboarding.databaseChoice = .running("/Users/sam/dev/calendrome/calendrome.db")
            },
            entry("onboarding/server-bundle-damaged", "Onboarding: the app's own server is incomplete", step: .server) { _, services in
                services.supervisor.preview(.failed(.bundleDamaged(missing: ["node", "node_modules"])))
            },
            entry("onboarding/claude", "Onboarding: Connect Claude Code, nothing set up yet", step: .claude) { _, services in
                services.claude.preview(ClaudeState(claudePath: "/Users/sam/.local/bin/claude"))
            },
            entry("onboarding/claude-connected", "Onboarding: Claude Code already connected", step: .claude),
            entry("onboarding/claude-done", "Onboarding: Connect just ran", step: .claude) { _, services in
                let before = ClaudeState(claudePath: "/Users/sam/.local/bin/claude")
                let steps = ClaudeConnectPlanner.connect(state: before, launcher: Self.previewLauncher, replaceExisting: false).steps
                services.claude.preview(
                    Self.connectedClaude, results: steps.map { .init(step: $0, ok: true, output: "") }, action: .connect
                )
            },
            entry("onboarding/claude-existing", "Onboarding: Claude already has a calendrome server elsewhere", step: .claude) { _, services in
                services.claude.preview(ClaudeState(
                    claudePath: "/Users/sam/.local/bin/claude",
                    registration: MCPRegistration(command: "node", args: ["/Users/sam/dev/calendrome/dist/src/mcp/server.js"])
                ))
            },
            entry("onboarding/claude-failed", "Onboarding: a Connect step failed", step: .claude) { _, services in
                let before = ClaudeState(claudePath: "/Users/sam/.local/bin/claude")
                let steps = ClaudeConnectPlanner.connect(state: before, launcher: Self.previewLauncher, replaceExisting: false).steps
                services.claude.preview(
                    ClaudeState(claudePath: "/Users/sam/.local/bin/claude", registration: MCPRegistration(command: Self.previewLauncher)),
                    results: steps.prefix(3).enumerated().map {
                        .init(step: $1, ok: $0 < 2, output: $0 < 2 ? "" : "fatal: unable to access 'https://github.com/': Could not resolve host")
                    },
                    action: .connect
                )
            },
            entry("onboarding/claude-missing", "Onboarding: Claude Code not installed", step: .claude) { _, services in
                services.onboarding.claude = .missing
                services.claude.preview(ClaudeState(claudePath: nil))
            },
            entry("onboarding/handoff-not-connected", "Onboarding: hand-off without Claude connected", step: .handoff, fixtureSet: "empty") { _, services in
                services.claude.preview(ClaudeState(claudePath: "/Users/sam/.local/bin/claude"))
            },
            entry("onboarding/handoff", "Onboarding: hand-off, database already set up", step: .handoff),
            entry("onboarding/handoff-empty", "Onboarding: hand-off to /calendrome:onboard", step: .handoff, fixtureSet: "empty"),
        ]
    }

    static let previewLauncher = "/Users/sam/Library/Application Support/Calendrome/bin/calendrome-mcp"
    static let connectedClaude = ClaudeState(
        claudePath: "/Users/sam/.local/bin/claude", registration: MCPRegistration(command: previewLauncher),
        pluginInstalled: true, marketplaceAdded: true
    )

    // MARK: Palette

    private static var paletteSnapshots: [SnapshotEntry] {
        let size = CGSize(width: 720, height: 520)
        func entry(_ name: String, _ summary: String, _ set: @escaping @MainActor (AppContext, PaletteState) -> Void) -> SnapshotEntry {
            SnapshotEntry(
                name: name, summary: summary, size: size,
                prepare: { context in
                    await context.store.load([.tasks, .categories, .currentWeek])
                    set(context, ShellServices.of(context).palette)
                }
            ) { _ in framed(CommandPaletteView().padding(.top, 30)) }
        }
        return [
            entry("command-palette", "The command palette, browsing") { _, _ in },
            entry("command-palette/query", "The palette ranking commands, weeks and tasks") { _, state in
                state.query = "pro"
                state.highlight = 1
            },
            entry("command-palette/week", "A typed date pins its week") { _, state in state.query = "oct 27" },
            entry("command-palette/slots", "Placing a task: free slots") { context, state in
                if let task = context.store.tasks.value?.first(where: { $0.status != .complete && $0.status != .archived }) {
                    state.stage = .slots(task)
                }
            },
            entry("command-palette/empty", "Nothing matches") { _, state in state.query = "zzzz" },
        ]
    }

    // MARK: Server states

    private static var serverSnapshots: [SnapshotEntry] {
        let size = CGSize(width: 980, height: 150)
        func entry(_ name: String, _ summary: String, _ state: SupervisorState) -> SnapshotEntry {
            SnapshotEntry(
                name: name, summary: summary, size: size,
                prepare: { ShellServices.of($0).supervisor.preview(state) }
            ) { _ in ServerStatusView().frame(maxHeight: .infinity, alignment: .top) }
        }
        return [
            entry("server-status/starting", "The server is being started", .starting),
            entry("server-status/not-built", "dist/ is missing", .failed(.notBuilt(script: "/Users/sam/dev/calendrome/dist/src/gui/server.js"))),
            entry("server-status/node", "node was not found", .failed(.nodeNotFound)),
            entry("server-status/port-busy", "Another program owns the port", .failed(.portBusy(port: 3737, detail: ShellCopy.Server.probeNotCalendrome(404)))),
            entry("server-status/outdated", "An old server build answers", .failed(.outdated(port: 3737, detail: ShellCopy.Server.probeMissingRoute("/api/week-plan")))),
            entry("server-status/outdated-own", "This app's own server is too old: one click restarts it", .failed(.outdatedOwn(port: 3737, detail: ShellCopy.Server.probeMissingRoute("/api/week-plan")))),
            entry("server-status/bundle-damaged", "The server inside the app is incomplete", .failed(.bundleDamaged(missing: ["node", "node_modules"]))),
            SnapshotEntry(
                name: "server-status/mismatch", summary: "The running server has another database open than the one chosen", size: size,
                prepare: {
                    ShellServices.of($0).supervisor.preview(
                        .attached(db: "/Users/sam/dev/calendrome/calendrome.db"),
                        mismatch: DatabaseMismatch(
                            running: "/Users/sam/dev/calendrome/calendrome.db",
                            configured: "/Users/sam/Library/Application Support/Calendrome/calendrome.db", chosen: true
                        )
                    )
                }
            ) { _ in ServerStatusView().frame(maxHeight: .infinity, alignment: .top) },
            SnapshotEntry(
                name: "server-status/updated", summary: "The app was updated; its server is still the old one", size: size,
                prepare: { ShellServices.of($0).supervisor.preview(.spawned(pid: 4242, db: "/Users/sam/calendrome.db"), updateAvailable: true) }
            ) { _ in ServerStatusView().frame(maxHeight: .infinity, alignment: .top) },
            entry("server-status/exited", "The spawned server died", .failed(.exited(log: "Error: Cannot find module 'better-sqlite3'\n    at node:internal/modules/cjs/loader:1145"))),
            SnapshotEntry(
                name: "sidebar-footer", summary: "The sidebar's server line", size: CGSize(width: 200, height: 40)
            ) { _ in SidebarFooterView() },
        ]
    }
}

/// The window background behind a floating surface, so its edge shows.
private struct FramedSnapshot<Content: View>: View {
    @Environment(\.theme) private var theme
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(theme.color(.bg))
    }
}
