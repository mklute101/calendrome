// The seams between features: router, commands, drag coordinator,
// terminal bridge, endpoint, toasts, launch options, fixtures.

import Foundation
import CoreGraphics
import Testing
import CalendromeKit
@testable import CalendromeUI

@MainActor
@Suite struct SeamTests {
    // MARK: Router

    @Test func deepLinksParse() throws {
        func link(_ string: String) -> DeepLink? { DeepLink(url: URL(string: string)!) }
        #expect(link("calendrome://timeline")?.destination == .timeline)
        #expect(link("calendrome://week?week=2026-10-14")?.week == "2026-10-12")
        #expect(link("calendrome://budget?week=2026-10-12")?.destination == .budget)
        #expect(link("calendrome://wrapped?year=2026")?.year == 2026)
        #expect(link("calendrome://#/insights?week=2026-10-05")?.destination == .insights)
        #expect(link("calendrome://#/insights?week=2026-10-05")?.week == "2026-10-05")
        #expect(link("calendrome://command/week.next")?.command == "week.next")
        #expect(link("calendrome://nowhere") == nil)
        #expect(link("https://example.com/budget") == nil)
        // The stored layout decides what "week" means.
        #expect(DeepLink(url: URL(string: "calendrome://week")!, viewMode: .compact)?.destination == .compact)
        let made = DeepLink(destination: .budget, week: "2026-10-12")
        #expect(DeepLink(url: made.url) == made)
    }

    @Test func theRouterKeepsHistoryAndCarriesTheWeek() throws {
        let h = try Harness()
        let router = AppRouter(store: h.store)
        #expect(router.destination == .timeline)
        #expect(!router.canGoBack)

        router.go(.budget)
        #expect(h.store.activeRoute == .budget)
        h.store.setWeek("2026-10-05") // replaceState: no history entry
        router.go(.insights)
        #expect(router.back.count == 2)

        router.goBack()
        #expect(router.destination == .budget)
        #expect(h.store.weekStart == "2026-10-05")
        router.goBack()
        #expect(router.destination == .timeline)
        #expect(h.store.weekStart == "2026-10-12")
        #expect(router.canGoForward)
        router.goForward()
        #expect(router.destination == .budget)

        // Going somewhere new drops the forward stack.
        router.go(.compact)
        #expect(!router.canGoForward)
        #expect(h.store.viewMode == .compact)
        #expect(h.store.activeRoute == .week)
        // Going where we already are adds nothing.
        let depth = router.back.count
        router.go(.compact)
        #expect(router.back.count == depth)
    }

    @Test func aDeepLinkNavigatesOrRunsACommand() throws {
        let context = try AppContext.fixtures(registersFeatures: false)
        #expect(context.router.open(URL(string: "calendrome://budget?week=2026-10-05")!))
        #expect(context.router.destination == .budget)
        #expect(context.store.weekStart == "2026-10-05")
        #expect(context.router.link.url.absoluteString == "calendrome://budget?week=2026-10-05")

        #expect(context.router.open(URL(string: "calendrome://command/week.next")!))
        #expect(context.store.weekStart == "2026-10-12")
        #expect(!context.router.open(URL(string: "mailto:someone@example.com")!))
    }

    // MARK: Commands

    @Test func commandsRegisterPerformAndSearch() {
        let registry = CommandRegistry()
        var ran: [String] = []
        let enabled = LockedBox(false)
        registry.register([
            AppCommand(id: "a.one", title: "Plan Week", subtitle: "with Claude", group: .week, order: 2) { ran.append("one") },
            AppCommand(id: "a.two", title: "Lock Week", group: .week, order: 1, isEnabled: { enabled.value }) { ran.append("two") },
            AppCommand(id: "a.three", title: "Hidden", showsInPalette: false) { ran.append("three") },
        ])
        #expect(registry.commands(in: .week).map(\.id) == ["a.two", "a.one"])
        #expect(registry.perform("a.one"))
        #expect(!registry.perform("a.two")) // disabled
        #expect(!registry.perform("nope"))
        #expect(ran == ["one"])

        #expect(registry.search("").map(\.id) == ["a.one"])
        enabled.value = true
        #expect(registry.search("week").map(\.id) == ["a.one", "a.two"])
        #expect(registry.search("claude").map(\.id) == ["a.one"])
        #expect(registry.search("lock we").map(\.id) == ["a.two"])
        #expect(registry.search("zzz").isEmpty)

        // Same id: replaced in place.
        registry.register(AppCommand(id: "a.one", title: "Replan") { ran.append("again") })
        #expect(registry.commands.count == 3)
        #expect(registry.command("a.one")?.title == "Replan")
    }

    @Test func theCoreCommandsDriveTheStoreAndLayout() throws {
        let context = try AppContext.fixtures(registersFeatures: false)
        #expect(context.commands.perform("go.budget"))
        #expect(context.router.destination == .budget)
        #expect(context.commands.perform("go.back"))
        #expect(context.router.destination == .timeline)
        #expect(context.commands.perform("week.next"))
        #expect(context.store.weekStart == "2026-10-19")
        #expect(context.commands.perform("week.today"))
        #expect(context.store.weekStart == "2026-10-12")
        #expect(context.commands.perform("view.terminal"))
        #expect(context.layout.terminalVisible)
        #expect(context.commands.perform("view.category.all"))
        #expect(context.store.categoryView == .all)
        // Every menu the app adds has something in it, and ids are unique.
        for group in [CommandMenuGroup.navigate, .week, .view, .terminal] {
            #expect(!context.commands.commands(in: group).isEmpty)
        }
        #expect(Set(context.commands.commands.map(\.id)).count == context.commands.commands.count)
    }

    // MARK: Terminal bridge

    @Test func theDefaultBridgeOpensThePaneAndRemembersTheRequest() throws {
        let context = try AppContext.fixtures(registersFeatures: false)
        #expect(!context.layout.terminalVisible)
        #expect(context.commands.perform("terminal.planWeek"))
        #expect(context.layout.terminalVisible)
        let pending = try #require(context.terminal as? PendingTerminalBridge)
        #expect(pending.requests == [.run("claude \"/calendrome:week\"")])
        context.terminal.send(text: "hello\n")
        #expect(pending.drain() == [.run("claude \"/calendrome:week\""), .send("hello\n")])
        #expect(pending.requests.isEmpty)
    }

    // MARK: Placement drag

    private func dragContext() async throws -> AppContext {
        let context = try AppContext.fixtures(registersFeatures: false)
        await context.store.refetch()
        // What the timeline does on layout: a 744pt grid at (300, 100).
        context.drag.registerGrid(frame: CGRect(x: 300, y: 100, width: 744, height: 934), grid: TimelineGrid(width: 744))
        return context
    }

    @Test func aRowDragShowsAGhostPausesThePollAndDrops() async throws {
        let context = try await dragContext()
        let task = try #require(context.store.tasks.value?.first)
        var dropped: (TimelineDragSource, TimelineDropTarget)?
        context.drag.onDrop = { dropped = ($0, $1) }

        let start = CGPoint(x: 1100, y: 300) // in the task panel, right of the grid
        #expect(context.drag.begin(.place(task, meta: context.store.meta), at: start))
        #expect(context.drag.source?.kind == .place)
        #expect(!context.drag.isDragging)

        // Under 4pt: still a click.
        context.drag.move(to: CGPoint(x: 1102, y: 301))
        #expect(context.drag.ghost == nil)
        #expect(!context.store.isDragging)

        // Wednesday 14:00, snapped.
        let target = try #require(context.drag.windowPoint(dayIndex: 2, minutes: 14 * 60 + 5))
        context.drag.move(to: target)
        let ghost = try #require(context.drag.ghost)
        #expect(ghost.valid)
        #expect(ghost.dayIndex == 2)
        #expect(ghost.startMinutes == 14 * 60)
        #expect(ghost.durationMinutes == task.durationMinutes)
        #expect(context.store.isDragging)
        #expect(context.store.isPollingPaused)

        let end = context.drag.end()
        #expect(end == .drop(.place(task, meta: context.store.meta), ghost.target))
        #expect(dropped?.1 == ghost.target)
        #expect(context.drag.session == nil)
        #expect(context.drag.ghost == nil)
        #expect(!context.store.isDragging)
    }

    @Test func theDefaultDropPlansAndSendsThePlacement() async throws {
        let transport = try ScriptedTransport()
        let context = AppContext(
            prefs: .ephemeral(), transport: transport, clockSource: .fixed(Harness.now), zone: Harness.zone,
            monitorsEscape: false, registersFeatures: false
        )
        await context.store.refetch()
        context.drag.registerGrid(frame: CGRect(x: 300, y: 100, width: 744, height: 934), grid: TimelineGrid(width: 744))
        let task = try #require(context.store.tasks.value?.first { $0.id == 21 })

        context.drag.begin(.place(task, meta: context.store.meta), at: CGPoint(x: 1100, y: 300))
        context.drag.move(to: try #require(context.drag.windowPoint(dayIndex: 4, minutes: 14 * 60 + 30)))
        guard case .drop = context.drag.end() else {
            Issue.record("expected a drop")
            return
        }
        await eventually { await transport.count("POST /api/placements") == 1 }
        await eventually { !context.store.isMutating }
        // The toast is Kit's, undo included.
        await eventually { context.toasts.toasts.contains { $0.hasUndo } }
    }

    @Test func cancelAndOffGridReleasesDropNothing() async throws {
        let context = try await dragContext()
        let task = try #require(context.store.tasks.value?.first)
        var drops = 0
        context.drag.onDrop = { _, _ in drops += 1 }
        let source = TimelineDragSource.place(task, meta: context.store.meta)

        // Escape mid-drag.
        context.drag.begin(source, at: CGPoint(x: 1100, y: 300))
        context.drag.move(to: try #require(context.drag.windowPoint(dayIndex: 1, minutes: 600)))
        #expect(context.store.isDragging)
        context.drag.cancel()
        #expect(context.drag.lastEnd == .cancelled)
        #expect(!context.store.isDragging)

        // Released over the panel: not on the grid.
        context.drag.begin(source, at: CGPoint(x: 1100, y: 300))
        context.drag.move(to: CGPoint(x: 1150, y: 500))
        #expect(context.drag.ghost?.valid == false)
        #expect(context.drag.end() == .cancelled)

        // Released without moving: a click.
        context.drag.begin(source, at: CGPoint(x: 1100, y: 300))
        #expect(context.drag.end() == .click)
        #expect(drops == 0)
    }

    @Test func noRegisteredGridMeansNoDrag() throws {
        let context = try AppContext.fixtures(registersFeatures: false)
        let source = TimelineDragSource(
            .placeBlock(envelopeType: .project, envelopeID: "ops", title: "Ops", durationMinutes: 60), color: "#888888"
        )
        #expect(!context.drag.acceptsDrags)
        #expect(!context.drag.begin(source, at: .zero))
        #expect(context.drag.session == nil)

        // The timeline leaving the screen ends a live drag.
        context.drag.registerGrid(frame: CGRect(x: 0, y: 0, width: 744, height: 934), grid: TimelineGrid(width: 744))
        #expect(context.drag.begin(source, at: CGPoint(x: 800, y: 50)))
        context.drag.unregisterGrid()
        #expect(context.drag.session == nil)
    }

    @Test func aBlockDragKeepsItsGrabOffset() async throws {
        let context = try await dragContext()
        let placement = try #require(context.store.week.value?.placements.first { $0.status == .unconfirmed })
        let zone = context.store.zone
        let day = try #require(zone.dayIndex(placement.startAt))
        let minutes = try #require(zone.minutesOfDay(placement.startAt))
        let top = try #require(context.drag.windowPoint(dayIndex: day, minutes: minutes))

        // Grabbed 20pt below its top edge, moved one hour down.
        context.drag.begin(.move(placement, meta: context.store.meta), at: CGPoint(x: top.x, y: top.y + 20))
        context.drag.move(to: CGPoint(x: top.x, y: top.y + 20 + 60))
        #expect(context.drag.ghost?.startMinutes == minutes + 60)
        #expect(context.drag.ghost?.dayIndex == day)
        context.drag.cancel()
    }

    @Test func thePickerPresentationCarriesAnchorAndHighlight() async throws {
        let context = try await dragContext()
        let model = try #require(context.store.timelineModel())
        let grid = try #require(context.drag.grid)
        let point = CGPoint(x: grid.dayX(5) + 10, y: grid.bodyTop + TimelineGeometry.minutesToOffset(9 * 60))
        let anchor = try #require(TimelinePicker.anchor(at: point, model: model, grid: grid))
        context.picker.open(anchor, at: CGPoint(x: 400, y: 300))
        #expect(context.picker.isOpen)
        #expect(context.picker.slotHighlight == nil)
        context.picker.highlightedDuration = 90
        #expect(context.picker.slotHighlight?.durationMinutes == 90)
        context.picker.close()
        #expect(!context.picker.isOpen)
        #expect(context.picker.highlightedDuration == nil)
    }

    // MARK: Endpoint

    @Test func theEndpointResolvesEnvironmentThenSettingsThenDefault() {
        let prefs = Prefs.ephemeral()
        var endpoint = ServerEndpoint.resolve(environment: [:], prefs: prefs)
        #expect(endpoint.port == 3737)
        #expect(endpoint.portOrigin == .fallback)
        #expect(endpoint.isProductionPort)
        #expect(endpoint.repoDirectory == nil)
        #expect(endpoint.claudeCommand == "claude")

        endpoint.port = 3900
        endpoint.repoDirectory = URL(fileURLWithPath: "/tmp/repo", isDirectory: true)
        endpoint.claudeDirectory = URL(fileURLWithPath: "/tmp/work", isDirectory: true)
        endpoint.save(to: prefs)
        let saved = ServerEndpoint.resolve(environment: [:], prefs: prefs)
        #expect(saved.port == 3900)
        #expect(saved.portOrigin == .settings)
        #expect(saved.serverScript?.path == "/tmp/repo/dist/src/gui/server.js")
        #expect(saved.claudeDirectory.path == "/tmp/work")

        let env = ServerEndpoint.resolve(
            environment: ["CALENDROME_GUI_PORT": "3851", "PORT": "9", "CALENDROME_CLAUDE_DIR": "/tmp/elsewhere"], prefs: prefs
        )
        #expect(env.port == 3851)
        #expect(env.portOrigin == .environment)
        #expect(env.baseURL.absoluteString == "http://127.0.0.1:3851")
        #expect(env.claudeDirectory.path == "/tmp/elsewhere")
        #expect(ServerEndpoint.resolve(environment: ["PORT": "4000"], prefs: prefs).port == 4000)
        #expect(ServerEndpoint.resolve(environment: ["CALENDROME_GUI_PORT": "junk"], prefs: prefs).port == 3900)
    }

    // MARK: Toasts

    @Test func toastsExpireOnTheirOwn() async {
        let center = ToastCenter(sleep: { _ in try await Task.sleep(for: .milliseconds(20)) })
        center.info("one")
        #expect(center.toasts.count == 1)
        // The queue's lifetime is six seconds; the injected sleeper is
        // short and the injected clock is real, so expiry is forced here.
        center.dismiss(center.toasts[0].id)
        #expect(center.toasts.isEmpty)

        let start = Date()
        let offset = LockedBox(0.0)
        let fast = ToastCenter(
            now: { start.addingTimeInterval(offset.value) },
            sleep: { _ in offset.value = 7; try await Task.sleep(for: .milliseconds(5)) }
        )
        fast.info("gone soon")
        fast.show(ToastSpec(kind: .error, message: "also"))
        await eventually { fast.toasts.isEmpty }
    }

    @Test func atMostFourToastsShow() {
        let center = ToastCenter()
        for index in 0..<6 { center.info("toast \(index)") }
        #expect(center.toasts.map(\.message) == ["toast 2", "toast 3", "toast 4", "toast 5"])
    }

    // MARK: Launch options and fixtures

    @Test func launchOptionsParse() {
        let options = LaunchOptions(
            arguments: [
                "--defaults-suite", "dev.calendrome.test", "--route", "budget", "--week", "2026-10-12",
                "--snapshot", "/tmp/x.png", "--after", "1.5", "--reset-onboarding", "--size", "1200x800",
                "--appearance", "dark", "--script", "/tmp/s.txt", "--unknown",
            ],
            environment: ["CALENDROME_GUI_PORT": "3851"]
        )
        #expect(options.defaultsSuite == "dev.calendrome.test")
        #expect(options.destination == .budget)
        #expect(options.week == "2026-10-12")
        #expect(options.snapshotPath == "/tmp/x.png")
        #expect(options.snapshotDelay == 1.5)
        #expect(options.resetOnboarding)
        #expect(options.windowSize == CGSize(width: 1200, height: 800))
        #expect(options.appearance == .dark)
        #expect(options.scriptPath == "/tmp/s.txt")
        #expect(options.isSandboxed)
        #expect(!LaunchOptions(arguments: [], environment: [:]).isSandboxed)
        #expect(LaunchOptions(arguments: ["--fixtures"], environment: [:]).fixtureSet == "demo")
        #expect(LaunchOptions(arguments: ["--fixtures", "rare", "--route", "week"], environment: [:]).fixtureSet == "rare")
        #expect(LaunchOptions(arguments: ["--route", "week"], environment: [:]).destination == .timeline)
    }

    @Test func launchOptionsReachTheContext() throws {
        var options = LaunchOptions(environment: [:])
        options.week = "2026-10-07"
        options.destination = .insights
        let prefs = Prefs.ephemeral()
        prefs.onboarded = true
        options.resetOnboarding = true
        let context = AppContext(
            options: options, prefs: prefs, transport: try FixtureTransport(), clockSource: .fixed(Harness.now),
            zone: Harness.zone, monitorsEscape: false
        )
        #expect(context.store.weekStart == "2026-10-05")
        #expect(context.router.destination == .insights)
        #expect(context.store.activeRoute == .insights)
        // First run again.
        #expect(context.layout.onboardingPresented)
        #expect(!prefs.onboarded)
        // The features registered without touching anything.
        #expect(context.terminalPane?.tabs.isEmpty == true)
        // The Shell installs its supervisor; nothing runs until `ensureRunning`.
        #expect(context.supervisor is ServerSupervisor)
        #expect(context.supervisor.statusLine == nil)
    }

    @Test func fixtureSetsAnswerAndNeverUsePort3737() async throws {
        #expect(FixtureTransport.baseURL.port != 3737)
        let demo = CalendromeAPI(baseURL: FixtureTransport.baseURL, transport: try FixtureTransport())
        #expect(try await demo.fetchWeek(start: "2026-10-12").start == "2026-10-12")
        // A week nobody recorded still answers (with the demo week).
        #expect(try await demo.fetchWeek(start: "2030-01-07").start == "2026-10-12")
        #expect(try await demo.fetchVersion().stamp.isEmpty == false)
        // A recorded write answers its route.
        _ = try await demo.completeTask(id: 21)

        let empty = CalendromeAPI(baseURL: FixtureTransport.baseURL, transport: try FixtureTransport(set: "empty"))
        #expect(try await empty.fetchWeek(start: "2026-10-12").placements.isEmpty)
        #expect(throws: FixtureTransport.FixtureError.self) { try FixtureTransport(set: "no-such-set") }
    }
}

/// A value two closures share in a test.
final class LockedBox<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
