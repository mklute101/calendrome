// The widgets' data path, models and timeline against the recorded demo
// week (Fri 2026-10-16, New York).

import Foundation
import Testing
@testable import CalendromeKit

/// Serves the recorded GET fixtures for the three routes a widget reads.
private struct DemoServer: HTTPTransport {
    var failing = false

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        if failing { throw URLError(.cannotConnectToHost) }
        let url = try #require(request.url)
        switch (url.path, url.query) {
        case ("/api/projects", _): return HTTPResponse(status: 200, body: try Fixtures.get("projects"))
        case ("/api/week", "start=2026-10-12"): return HTTPResponse(status: 200, body: try Fixtures.get("week"))
        default: return HTTPResponse(status: 404, body: Data(#"{"error":"no such week"}"#.utf8))
        }
    }
}

@Suite struct WidgetTests {
    private let zone = ViewerZone(TimeZone(identifier: "America/New_York")!)
    private let server = URL(string: "http://127.0.0.1:3999")!

    private func date(_ iso: String) throws -> Date {
        try #require(zone.date(iso))
    }

    private func data() async throws -> WidgetData {
        try await WidgetDataLoader.capture(baseURL: server, transport: DemoServer(), now: date("2026-10-16T12:45:00Z"), zone: zone).data
    }

    // MARK: Data path

    @Test func captureKeepsTheServersOwnBodies() async throws {
        let now = try date("2026-10-16T12:45:00Z")
        let (data, snapshot) = try await WidgetDataLoader.capture(baseURL: server, transport: DemoServer(), now: now, zone: zone)
        #expect(snapshot.weekStart == "2026-10-12")
        #expect(snapshot.server == "http://127.0.0.1:3999")
        #expect(Set(snapshot.responses.keys) == ["/api/projects", "/api/week?start=2026-10-12"])
        #expect(Data(snapshot.responses["/api/week?start=2026-10-12"]!.utf8) == (try Fixtures.get("week")))
        // Next week 404s in the fixtures: the load still succeeds.
        #expect(data.nextWeek == nil)
        #expect(data.weekStart == "2026-10-12")
    }

    @Test func aSnapshotRestoresToTheSameData() async throws {
        let now = try date("2026-10-16T12:45:00Z")
        let (data, snapshot) = try await WidgetDataLoader.capture(baseURL: server, transport: DemoServer(), now: now, zone: zone)
        #expect(try await WidgetDataLoader.restore(snapshot) == data)
    }

    @Test func theStoreRoundTripsAndRejectsAnotherSchema() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "calendrome-widget-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = WidgetSnapshotStore(directory: dir)
        #expect(store.read() == nil)
        let now = try date("2026-10-16T12:45:00Z")
        var snapshot = try await WidgetDataLoader.capture(baseURL: server, transport: DemoServer(), now: now, zone: zone).snapshot
        try store.write(snapshot)
        #expect(store.read() == snapshot)
        // The whole week is in there, personal items included: nobody
        // else on the machine reads it, wherever the directory is.
        let files = FileManager.default
        #expect(try files.attributesOfItem(atPath: store.fileURL.path)[.posixPermissions] as? Int == 0o600)
        #expect(try files.attributesOfItem(atPath: dir.path)[.posixPermissions] as? Int == 0o700)
        snapshot.schema = 99
        try store.write(snapshot)
        #expect(store.read() == nil)
        // A rewrite keeps the file private.
        #expect(try files.attributesOfItem(atPath: store.fileURL.path)[.posixPermissions] as? Int == 0o600)
        store.remove()
        #expect(!FileManager.default.fileExists(atPath: store.fileURL.path))
    }

    @Test func withoutASnapshotNobodyIsAsked() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "calendrome-widget-\(UUID().uuidString)")
        let now = try date("2026-10-16T12:45:00Z")
        // A transport that would answer: it must not be reached.
        let data = await WidgetDataLoader.current(store: WidgetSnapshotStore(directory: dir), now: now, zone: zone, transport: DemoServer())
        #expect(data == nil)
    }

    @Test func aDeadServerFallsBackToTheSnapshot() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "calendrome-widget-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = WidgetSnapshotStore(directory: dir)
        let fetched = try date("2026-10-16T12:45:00Z")
        try store.write(try await WidgetDataLoader.capture(baseURL: server, transport: DemoServer(), now: fetched, zone: zone).snapshot)
        let later = try date("2026-10-16T15:00:00Z")
        let stale = await WidgetDataLoader.current(store: store, now: later, zone: zone, transport: DemoServer(failing: true))
        #expect(stale?.fetchedAt == fetched)
        let fresh = await WidgetDataLoader.current(store: store, now: later, zone: zone, transport: DemoServer())
        #expect(fresh?.fetchedAt == later)
    }

    @Test func theOverrideDirectoryComesFromTheEnvironment() {
        #expect(WidgetSnapshotStore.override(environment: [:]) == nil)
        #expect(WidgetSnapshotStore.override(environment: ["CALENDROME_WIDGET_DIR": "/tmp/w"])?.fileURL.path == "/tmp/w/snapshot.json")
        #expect(WidgetSnapshotStore.standard.directory.path.hasSuffix("/Library/Application Support/Calendrome/Widgets"))
        #expect(!WidgetSnapshotStore.standard.directory.path.contains("/Containers/"))
    }

    @Test func coverageFollowsTheWeek() async throws {
        let data = try await data()
        #expect(data.covers(try date("2026-10-18T20:00:00Z"), zone: zone))
        // Monday 00:30 New York: a new week, and next week was not fetched.
        #expect(!data.covers(try date("2026-10-19T04:30:00Z"), zone: zone))
        #expect(!data.isCurrentWeek(try date("2026-10-19T04:30:00Z"), zone: zone))
        var both = data
        both.nextWeek = data.week
        #expect(both.covers(try date("2026-10-19T04:30:00Z"), zone: zone))
        #expect(!both.isCurrentWeek(try date("2026-10-19T04:30:00Z"), zone: zone))
    }

    // MARK: Now & Next

    @Test func nowNextBeforeTheFirstBlock() async throws {
        let model = NowNextWidgetModel(data: try await data(), now: try date("2026-10-16T12:45:00Z"), zone: zone)
        #expect(model.state == .upNext)
        #expect(model.eyebrow == "Up next")
        #expect(model.title == "Holiday pitch presentation")
        #expect(model.detail == "at 10:00 AM")
        #expect(model.footnote == "1h 30m")
        #expect(model.progress == nil)
        #expect(model.color == "#b91c1c")
        #expect(model.followingLine == "Then LUXE: handoff notes at 1:00 PM")
        #expect(model.link == "calendrome://week")
    }

    @Test func nowNextInsideABlock() async throws {
        let model = NowNextWidgetModel(data: try await data(), now: try date("2026-10-16T14:30:00Z"), zone: zone)
        #expect(model.state == .current)
        #expect(model.eyebrow == "Now")
        #expect(model.title == "Holiday pitch presentation")
        #expect(model.detail == "1h left")
        #expect(model.footnote == "until 11:30 AM")
        #expect(abs((model.progress ?? 0) - 1.0 / 3.0) < 0.001)
        #expect(model.primary?.phase == .current)
        #expect(model.following?.title == "LUXE: handoff notes")
    }

    @Test func nowNextAfterTheLastWorkBlockIsFreeInTheWorkView() async throws {
        let data = try await data()
        // 4:00 PM Friday: work is done; the personal block at 5:30 only shows in "all".
        let now = try date("2026-10-16T20:00:00Z")
        let work = NowNextWidgetModel(data: data, view: .work, now: now, zone: zone)
        #expect(work.state == .free)
        #expect(work.title == "Nothing else today")
        #expect(work.following == nil)
        let all = NowNextWidgetModel(data: data, view: .all, now: now, zone: zone)
        #expect(all.state == .upNext)
        #expect(all.title == "Pumpkin patch season")
        #expect(all.followingLine == "Saturday farmers market, Sat 9:00 AM")
    }

    @Test func nowNextWithoutDataAsksForTheApp() async throws {
        let none = NowNextWidgetModel(data: nil, now: try date("2026-10-16T14:30:00Z"), zone: zone)
        #expect(none.state == .noData)
        #expect(none.title == "Open Calendrome")
        // A snapshot from a week that is over says nothing about now.
        let old = NowNextWidgetModel(data: try await data(), now: try date("2026-10-27T14:30:00Z"), zone: zone)
        #expect(old.state == .noData)
    }

    // MARK: Today

    @Test func todayListsTheDayInOrder() async throws {
        let model = TodayWidgetModel(data: try await data(), now: try date("2026-10-16T12:45:00Z"), zone: zone, size: .large)
        #expect(model.dayLabel == "Fri, Oct 16")
        #expect(model.summary == "4 blocks · 4h")
        #expect(model.rows.map(\.title) == [
            "Holiday pitch presentation", "LUXE: handoff notes", "OPS: timesheets", "Review: PITCH: proofread deck",
        ])
        #expect(model.rows[0].timeRange == "10:00 AM – 11:30 AM")
        #expect(model.rows.allSatisfy { $0.phase == .upcoming })
        #expect(model.moreText == nil)
        #expect(model.emptyText == nil)
    }

    @Test func todayKeepsTheRowsAheadWhenRoomIsShort() async throws {
        let data = try await data()
        let morning = TodayWidgetModel(data: data, now: try date("2026-10-16T12:45:00Z"), zone: zone, size: .small)
        #expect(morning.rows.count == 2)
        #expect(morning.rows.first?.title == "Holiday pitch presentation")
        #expect(morning.moreText == "+2 more")
        // The medium family holds the whole of this day.
        let medium = TodayWidgetModel(data: data, now: try date("2026-10-16T12:45:00Z"), zone: zone, size: .medium)
        #expect(medium.rows.count == 4)
        #expect(medium.moreText == nil)
        // 3:15 PM: three are over; the window slides but stays full.
        let afternoon = TodayWidgetModel(data: data, now: try date("2026-10-16T19:15:00Z"), zone: zone, size: .small)
        #expect(afternoon.rows.map(\.title) == ["OPS: timesheets", "Review: PITCH: proofread deck"])
        #expect(afternoon.rows.map(\.phase) == [.past, .current])
        #expect(afternoon.moreText == nil)
    }

    @Test func todayOnAnEmptyDaySaysSo() async throws {
        // Wednesday has no work blocks.
        let model = TodayWidgetModel(data: try await data(), now: try date("2026-10-14T14:00:00Z"), zone: zone)
        #expect(model.rows.isEmpty)
        #expect(model.emptyText == "Nothing scheduled today")
        #expect(model.summary == nil)
        #expect(model.hasData)
        let none = TodayWidgetModel(data: nil, now: try date("2026-10-14T14:00:00Z"), zone: zone)
        #expect(!none.hasData)
        #expect(none.emptyText == "Open Calendrome")
    }

    // MARK: Budgets

    @Test func budgetsShowWorkEnvelopesByDefault() async throws {
        let model = BudgetsWidgetModel(data: try await data(), now: try date("2026-10-16T12:45:00Z"), zone: zone)
        #expect(model.weekLabel == "Oct 12 – Oct 18")
        #expect(model.supplyText == "To assign 40.9h")
        #expect(model.rows.map(\.title) == ["Aurelia Luxe rebrand", "Agency ops", "Holiday campaign pitch"])
        #expect(model.rows.map(\.fraction) == ["4.5h/16h", "snoozed", "19h/12h"])
        #expect(model.rows.map(\.state) == [.onTrack, .snoozed, .overspent])
        #expect(model.moreText == nil)
        #expect(model.link == "calendrome://budget?week=2026-10-12")
    }

    @Test func budgetsDropGoalsAndHabitsFirstWhenRoomIsShort() async throws {
        let data = try await data()
        let medium = BudgetsWidgetModel(data: data, view: .all, now: try date("2026-10-16T12:45:00Z"), zone: zone, size: .medium)
        #expect(medium.rows.count == 4)
        #expect(medium.rows.allSatisfy { !$0.isSub })
        #expect(medium.moreText == "+6 more")
        let large = BudgetsWidgetModel(data: data, view: .all, now: try date("2026-10-16T12:45:00Z"), zone: zone, size: .large)
        #expect(large.rows.count == 10)
        #expect(large.moreText == nil)
        #expect(large.rows.contains { $0.isSub })
    }

    @Test func budgetsOfAnotherWeekAreNotShown() async throws {
        let model = BudgetsWidgetModel(data: try await data(), now: try date("2026-10-20T12:45:00Z"), zone: zone)
        #expect(!model.hasData)
        #expect(model.rows.isEmpty)
        #expect(model.weekLabel == "Oct 19 – Oct 25")
    }

    // MARK: Timeline

    @Test func nowNextTicksEveryMinuteInsideABlockAndAtEachBoundary() async throws {
        let blocks = try await data().blocks(view: .work, zone: zone)
        // 11:27:30, inside the presentation (ends 11:30); next block 1:00 PM.
        let now = try date("2026-10-16T15:27:30Z")
        let plan = WidgetTimelinePlan(kind: .nowNext, blocks: blocks, now: now, zone: zone, coverage: 2 * 3600)
        let iso = plan.entryDates.map(ViewerZone.isoString)
        #expect(Array(iso.prefix(5)) == [
            "2026-10-16T15:27:30.000Z", "2026-10-16T15:28:00.000Z", "2026-10-16T15:29:00.000Z",
            "2026-10-16T15:30:00.000Z", "2026-10-16T17:00:00.000Z",
        ])
        // Then every minute of the 1:00 PM block that falls inside the coverage.
        #expect(iso.contains("2026-10-16T17:01:00.000Z"))
        #expect(iso.last == "2026-10-16T17:27:00.000Z")
        #expect(plan.entryDates == plan.entryDates.sorted())
        #expect(Set(plan.entryDates).count == plan.entryDates.count)
        #expect(plan.reloadAfter == now.addingTimeInterval(30 * 60))
    }

    @Test func eachEntryRendersTheRightMinutesLeft() async throws {
        let blocks = try await data().blocks(view: .work, zone: zone)
        let plan = WidgetTimelinePlan(kind: .nowNext, blocks: blocks, now: try date("2026-10-16T15:27:30Z"), zone: zone, coverage: 3600)
        let details = plan.entryDates.prefix(4).map { NowNextWidgetModel(blocks: blocks, now: $0, zone: zone).detail }
        #expect(details == ["3m left", "2m left", "1m left", "at 1:00 PM"])
    }

    @Test func todayChangesOnlyAtBoundariesAndMidnight() async throws {
        let blocks = try await data().blocks(view: .work, zone: zone)
        // 9:30 PM Friday New York: nothing left today; midnight is inside the coverage.
        let now = try date("2026-10-17T01:30:00Z")
        let plan = WidgetTimelinePlan(kind: .today, blocks: blocks, now: now, zone: zone)
        #expect(plan.entryDates.map(ViewerZone.isoString) == ["2026-10-17T01:30:00.000Z", "2026-10-17T04:00:00.000Z"])
        let morning = WidgetTimelinePlan(kind: .today, blocks: blocks, now: try date("2026-10-16T12:45:00Z"), zone: zone)
        #expect(morning.entryDates.map(ViewerZone.isoString) == [
            "2026-10-16T12:45:00.000Z", "2026-10-16T14:00:00.000Z", "2026-10-16T15:30:00.000Z",
        ])
    }

    @Test func budgetsHaveOneEntry() async throws {
        let blocks = try await data().blocks(view: .work, zone: zone)
        let now = try date("2026-10-16T14:30:00Z")
        let plan = WidgetTimelinePlan(kind: .budgets, blocks: blocks, now: now, zone: zone)
        #expect(plan.entryDates == [now])
        #expect(plan.reloadAfter == now.addingTimeInterval(WidgetTimelinePlan.refresh))
    }

    @Test func aLongBlockIsCutAtTheEntryLimitAndReloadsThere() async throws {
        let now = try date("2026-10-16T12:00:00Z")
        let long = NowPlaying.Block(
            id: "placement-1", kind: .placement, title: "Deep work", projectID: nil, color: "#000000",
            start: now.addingTimeInterval(-60), end: now.addingTimeInterval(4 * 3600), isConfirmed: false
        )
        let plan = WidgetTimelinePlan(kind: .nowNext, blocks: [long], now: now, zone: zone, maxEntries: 10)
        #expect(plan.entryDates.count == 10)
        #expect(plan.reloadAfter == plan.entryDates[9].addingTimeInterval(60))
        #expect(plan.reloadAfter < now.addingTimeInterval(WidgetTimelinePlan.refresh))
    }
}
