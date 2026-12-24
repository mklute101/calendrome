// The widget snapshot publisher and the App Intents' actions, against
// the recorded demo week. Nothing here opens a socket or touches the
// widget directory of the real app.

import Foundation
import Testing
import CalendromeKit
@testable import CalendromeUI

@MainActor
@Suite struct WidgetsTests {
    private func context(now: Date = AppContext.demoNow) throws -> (AppContext, ScriptedTransport) {
        let transport = try ScriptedTransport()
        let context = AppContext(
            prefs: .ephemeral(), transport: transport, clockSource: .fixed(now), zone: AppContext.demoZone,
            monitorsEscape: false, registersFeatures: false
        )
        return (context, transport)
    }

    private func at(_ iso: String) throws -> Date {
        try #require(AppContext.demoZone.date(iso))
    }

    private func temporaryStore() -> WidgetSnapshotStore {
        WidgetSnapshotStore(directory: FileManager.default.temporaryDirectory.appending(path: "calendrome-widgets-\(UUID().uuidString)"))
    }

    // MARK: Publisher

    @Test func publishingWritesTheSnapshotAndReloadsOnce() async throws {
        let (context, transport) = try context()
        let directory = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory.directory) }
        var reloads = 0
        let publisher = WidgetSnapshotPublisher(store: context.store, directory: directory, transport: transport) { reloads += 1 }

        #expect(await publisher.publish())
        let snapshot = try #require(directory.read())
        #expect(snapshot.weekStart == "2026-10-12")
        #expect(snapshot.server == context.store.api.baseURL.absoluteString)
        #expect(reloads == 1)
        // What the extension reads back is the week the app shows.
        let data = try await WidgetDataLoader.restore(snapshot)
        let model = NowNextWidgetModel(data: data, now: AppContext.demoNow, zone: AppContext.demoZone)
        #expect(model.state == .upNext)
        #expect(model.title == "Holiday pitch presentation")

        // The same answer again: no write, no reload.
        #expect(await publisher.publish())
        #expect(publisher.writeCount == 1)
        #expect(reloads == 1)
    }

    @Test func aDeadServerKeepsTheLastSnapshot() async throws {
        let (context, transport) = try context()
        let directory = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory.directory) }
        let publisher = WidgetSnapshotPublisher(store: context.store, directory: directory, transport: transport) {}
        #expect(await publisher.publish())
        await transport.setUnreachable(true)
        #expect(await !publisher.publish())
        #expect(directory.read() != nil)
        #expect(publisher.writeCount == 1)
    }

    @Test func aStoreChangePublishesAgain() async throws {
        let (context, transport) = try context()
        let directory = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory.directory) }
        var reloads = 0
        let publisher = WidgetSnapshotPublisher(
            store: context.store, directory: directory, transport: transport, debounce: .milliseconds(5)
        ) { reloads += 1 }
        publisher.start()
        await eventually { reloads == 1 }
        // The server's week changes and the store refetches it.
        let recorded = try await FixtureTransport().send(URLRequest(url: URL(string: "http://127.0.0.1:1/api/week?start=2026-10-12")!))
        var week = try #require(try JSONSerialization.jsonObject(with: recorded.body) as? [String: Any])
        week["placements"] = []
        await transport.answer("GET /api/week?start=2026-10-12", with: try JSONSerialization.data(withJSONObject: week))
        await context.store.refetch()
        await eventually { reloads == 2 }
        let data = try await WidgetDataLoader.restore(try #require(directory.read()))
        #expect(data.week.placements.isEmpty)
        publisher.stop()
    }

    @Test func onlyARealLaunchPublishesToTheStandardDirectory() {
        // A test process embeds no extension.
        #expect(WidgetSnapshotPublisher.directory(for: LaunchOptions(environment: [:])) == nil)
        // A sandboxed launch never does, whatever the bundle.
        var sandboxed = LaunchOptions(environment: [:])
        sandboxed.defaultsSuite = "dev.calendrome.mac.sandbox.1"
        #expect(WidgetSnapshotPublisher.directory(for: sandboxed) == nil)
        // The override wins, sandboxed or not.
        sandboxed.environment = [WidgetSnapshotStore.environmentKey: "/tmp/calendrome-widget-test"]
        #expect(WidgetSnapshotPublisher.directory(for: sandboxed)?.directory.path == "/tmp/calendrome-widget-test")
    }

    // MARK: Intents

    @Test func whatsOnAndWhatsNextReadTheWeekHoldingNow() async throws {
        let (context, _) = try context(now: try at("2026-10-16T14:40:00Z"))
        let actions = IntentActions(context: context)
        #expect(try await actions.nowSummary() == "Holiday pitch presentation, 50m left, until 11:30 AM.")
        #expect(try await actions.nextSummary() == "Next is LUXE: handoff notes at 1:00 PM.")
        let (early, _) = try self.context()
        #expect(try await IntentActions(context: early).nowSummary() == Copy.Intent.nothingOn)
    }

    @Test func aDeadServerIsSaidNotThrownAsNoise() async throws {
        let (context, transport) = try context()
        await transport.setUnreachable(true)
        await #expect(throws: IntentFailure.self) { try await IntentActions(context: context).nowSummary() }
        await #expect(throws: IntentFailure.self) { try await IntentActions(context: context).taskRows() }
    }

    @Test func placeTaskResolvesTheEntityAndSendsThePickersWrite() async throws {
        let (context, transport) = try context(now: try at("2026-10-16T12:47:00Z"))
        let actions = IntentActions(context: context)
        let rows = try await actions.taskRows()
        #expect(rows.map(\.key) == ["t-22", "t-24", "t-25"])
        #expect(try await actions.taskRows(query: "competitor").map(\.key).count == 1)

        let said = try await actions.placeTask(key: "t-22", start: nil)
        #expect(!said.isEmpty)
        #expect(await transport.count("POST /api/placements") == 1)
        // A key that is not on the list is refused before any write.
        await #expect(throws: IntentFailure(Copy.Intent.notFound)) { try await actions.placeTask(key: "t-999", start: nil) }
        #expect(await transport.count("POST /api/placements") == 1)
    }

    @Test func blockTimeHoldsTimeAgainstAProject() async throws {
        let (context, transport) = try context()
        let actions = IntentActions(context: context)
        #expect(try await actions.blockRows().map(\.key) == ["p-ops", "p-luxe", "p-pitch"])
        _ = try await actions.blockTime(key: "p-luxe", start: try at("2026-10-16T18:07:00Z"), minutes: 50)
        #expect(await transport.count("POST /api/blocks") == 1)
    }

    @Test func aRefusedWriteSaysWhatTheServerSaid() async throws {
        let (context, transport) = try context()
        await transport.fail("POST /api/blocks", status: 400)
        await #expect(throws: IntentFailure("refused by the test")) {
            try await IntentActions(context: context).blockTime(key: "p-luxe", start: nil, minutes: nil)
        }
    }

    @Test func completeCurrentConfirmsTheBlockTheClockIsIn() async throws {
        let (context, transport) = try context(now: try at("2026-10-16T17:30:00Z"))
        let said = try await IntentActions(context: context).completeCurrent()
        #expect(!said.isEmpty)
        #expect(await transport.count("POST /api/placements/") == 1)
        // A meeting has no confirm button on the timeline, so none here.
        let (meeting, meetingTransport) = try self.context(now: try at("2026-10-16T14:40:00Z"))
        #expect(try await IntentActions(context: meeting).completeCurrent() == Copy.Intent.meetingNotCompletable("Holiday pitch presentation"))
        #expect(await meetingTransport.count("POST") == 0)
        // Between blocks there is nothing to complete, and nothing is sent.
        let (idle, idleTransport) = try self.context()
        #expect(try await IntentActions(context: idle).completeCurrent() == Copy.Intent.nothingToComplete)
        #expect(await idleTransport.count("POST") == 0)
    }

    @Test func planWeekRunsTheTerminalCommand() throws {
        let (context, _) = try context()
        #expect(try IntentActions(context: context).planWeek() == Copy.Intent.planStarted)
        let pending = try #require(context.terminal as? PendingTerminalBridge)
        #expect(pending.requests.count == 1)
        #expect(context.layout.terminalVisible)
    }

    @Test func openWeekAndTheFocusFilterMoveTheApp() throws {
        let (context, _) = try context()
        let actions = IntentActions(context: context)
        context.router.go(.budget)
        actions.openWeek(try at("2026-10-07T15:00:00Z"))
        #expect(context.router.destination.route == .week)
        #expect(context.store.weekStart == "2026-10-05")
        actions.openWeek()
        #expect(context.store.weekStart == "2026-10-12")

        #expect(actions.setView(.all) == "Calendrome shows everything.")
        #expect(context.store.categoryView == .all)
        actions.setView(.work)
        #expect(context.store.categoryView == .work)
    }
}
