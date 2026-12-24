// Opt-in: runs only when CALENDROME_LIVE_URL names a SANDBOX server, e.g.
//   CALENDROME_LIVE_URL=http://127.0.0.1:3841 swift test --filter Live
// Hits every GET route through the real URLSession transport and decodes
// it. CALENDROME_LIVE_WEEK overrides the Monday (default: the demo week).
// CALENDROME_LIVE_WRITES=1 also runs a net-zero write (place a block, skip
// it), which proves a POST with no Origin header passes the write guard.
// The default port (the real server) is always refused.
//
// Three live suites share CALENDROME_LIVE_URL; CALENDROME_LIVE_SUITE picks
// the one that runs: `contract` (this file, the default), `panels`
// (Panels/PanelReplayTests.swift) or `timeline`
// (Timeline/TimelineLiveTests.swift). Only one runs per invocation: this
// suite asserts a quiet server, and the other two write while they read.

import Foundation
import Testing
@testable import CalendromeKit

enum Live {
    static let env = ProcessInfo.processInfo.environment
    static let url: URL? = env["CALENDROME_LIVE_URL"].flatMap(URL.init(string:))
    static let enabled = url != nil
    static let suite = env["CALENDROME_LIVE_SUITE"] ?? "contract"
    static func runs(_ name: String) -> Bool { enabled && suite == name }
    static let writesEnabled = runs("contract") && env["CALENDROME_LIVE_WRITES"] == "1"
    static let week = env["CALENDROME_LIVE_WEEK"] ?? "2026-10-12"
    /// Mondays swept by `everyWeek`: the demo week, a finished one, an
    /// empty future one, and one long before any data. Override with
    /// CALENDROME_LIVE_WEEKS=2026-10-12,2026-09-28.
    static let weeks: [String] = env["CALENDROME_LIVE_WEEKS"]?.split(separator: ",").map(String.init)
        ?? ["2026-10-12", "2026-09-28", "2026-11-09", "2019-01-07"]

    static func api() throws -> CalendromeAPI {
        let url = try #require(url)
        try #require(url.port != CalendromeAPI.defaultPort, "refusing the default port (the real server): point CALENDROME_LIVE_URL at a sandbox")
        return CalendromeAPI(baseURL: url)
    }
}

@Suite("Live sandbox", .enabled(if: Live.runs("contract")), .serialized)
struct LiveTests {
    @Test("every GET route decodes from a live server")
    func everyGetRoute() async throws {
        let api = try Live.api()
        let week = Live.week

        let version = try await api.fetchVersion()
        #expect(!version.stamp.isEmpty)
        let health = try await api.fetchHealth()
        #expect(health.db == version.db)
        let projects = try await api.fetchProjects()
        let categories = try await api.fetchCategories()
        #expect(!categories.isEmpty)

        let payload = try await api.fetchWeek(start: week)
        #expect(payload.start == week)
        _ = try await api.fetchTasks()
        let envelopes = try await api.fetchEnvelopes(week: week)
        #expect(envelopes.week == week)
        #expect(envelopes.envelopes == payload.envelopes) // one computation, two routes
        _ = try await api.fetchMoves(week: week)
        let supply = try await api.fetchSupply(week: week)
        #expect(supply == payload.supply)
        let insights = try await api.fetchInsights(week: week)
        #expect(insights.trend.weeks.count == 6)
        let plan = try await api.fetchWeekPlan(week: week)
        #expect(plan.week == week)

        let wrapped = try await api.fetchWrapped(year: nil, category: nil)
        _ = try await api.fetchWrapped(year: wrapped.year, category: nil)
        for category in categories {
            let slice = try await api.fetchWrapped(year: wrapped.year, category: category.id)
            #expect(slice.categoryID == category.id)
        }
        let due = try await api.fetchAgentTasks()
        // An offset-stamped bound survives the query string (a raw "+" would arrive as a space and 400).
        let bounded = try await api.fetchAgentTasks(since: "2000-01-01T00:00:00+02:00", until: "2100-01-01T00:00:00-04:00")
        #expect(bounded.tasks.count >= due.tasks.count)
        let runs = try await api.fetchAgentRuns()
        let open = try await api.fetchAgentRuns(reviewOpen: true)
        #expect(open.runs.count == runs.counts.reviewOpen)

        // No enum value the client does not know.
        #expect(!payload.tasks.contains { $0.status.isUnknown || $0.priority.isUnknown })
        #expect(!payload.envelopes.contains { $0.funding.isUnknown || $0.envelopeType.isUnknown })
        #expect(!payload.agentLaneItems.contains { $0.state.isUnknown })
        #expect(!wrapped.deck.contains { $0.isUnknown })
        #expect(projects.allSatisfy { !$0.id.isEmpty })
    }

    @Test("every week-scoped route decodes for each week", arguments: Live.weeks)
    func everyWeek(_ week: String) async throws {
        let api = try Live.api()
        let payload = try await api.fetchWeek(start: week)
        #expect(payload.start == week)
        #expect(try await api.fetchEnvelopes(week: week).envelopes == payload.envelopes)
        #expect(try await api.fetchSupply(week: week) == payload.supply)
        #expect(try await api.fetchMoves(week: week).week == week)
        let plan = try await api.fetchWeekPlan(week: week)
        #expect(plan.week == week)
        #expect(plan.factor(for: plan.mode) != nil)
        for length in [1, 6, 12] {
            let insights = try await api.fetchInsights(week: week, weeks: length)
            #expect(insights.weekStart == week)
            #expect(insights.trend.weeks.count == length)
            #expect(insights.trend.weeks.last == week)
        }
        // Nothing this build does not know, in any week.
        #expect(!payload.placements.contains { $0.status.isUnknown })
        #expect(!payload.habitInstances.contains { $0.status.isUnknown || $0.origin.isUnknown })
        #expect(!payload.goals.contains { $0.progress.status.isUnknown || $0.progress.flavor.isUnknown })
        #expect(!payload.envelopes.contains { $0.funding.isUnknown || $0.direction?.isUnknown == true })
        #expect(!plan.summary.envelopes.contains { $0.status.isUnknown })
        #expect(!plan.mode.isUnknown)
        // Every timeline timestamp is an instant the client can place.
        #expect(payload.placements.allSatisfy { $0.startAtDate != nil && $0.endAtDate != nil })
        #expect(payload.habitInstances.allSatisfy { $0.startAtDate != nil && $0.endAtDate != nil })
        #expect(payload.timeLogs.allSatisfy { $0.startedAtDate != nil && $0.stoppedAtDate != nil })
        #expect(payload.calendarEvents.allSatisfy { $0.startDate != nil && $0.endDate != nil })
        #expect(payload.availability.allSatisfy { $0.startDate != nil && $0.endDate != nil })
        #expect(payload.agentLaneItems.allSatisfy { $0.startAtDate != nil && $0.endAtDate != nil })
    }

    @Test("wrapped decodes for every year with data and every category view")
    func wrappedYearsAndViews() async throws {
        let api = try Live.api()
        let categories = try await api.fetchCategories()
        for year in 2023...2026 {
            // "All" (no category) plus one slice per category, as the SPA's view toggle sends.
            for category in [nil] + categories.map({ Optional($0.id) }) {
                let wrapped = try await api.fetchWrapped(year: year, category: category)
                #expect(wrapped.year == year)
                #expect(wrapped.categoryID == category)
                #expect(!wrapped.deck.contains { $0.isUnknown })
                #expect(wrapped.roast?.kind.isUnknown != true)
            }
        }
    }

    @Test("server errors arrive typed: 400, 404 and 409 through the real transport")
    func liveErrors() async throws {
        let api = try Live.api()
        let badQuery = await #expect(throws: CalendromeAPIError.self) {
            _ = try await api.fetchEnvelopes(week: "2026-10-13") // a Tuesday
        }
        #expect(badQuery?.status == 400)
        #expect(badQuery?.message.contains("must be a Monday") == true)

        let badBody = await #expect(throws: CalendromeAPIError.self) {
            _ = try await api.post("/api/week-lock", body: [String: String](), as: WeekLockResult.self)
        }
        #expect(badBody == .http(status: 400, message: "body requires week (string)"))

        let missing = await #expect(throws: CalendromeAPIError.self) {
            _ = try await api.completeTask(id: 99_999_999)
        }
        #expect(missing?.isNotFound == true)
        #expect(missing?.message.contains("not found") == true)

        // A week long over refuses the lock: a domain guard, 409, and nothing is written.
        let guarded = await #expect(throws: CalendromeAPIError.self) {
            _ = try await api.lockWeek(week: "2019-01-07")
        }
        #expect(guarded?.isConflict == true)
        #expect(guarded?.message.contains("is over") == true)
        #expect(guarded?.isServerUnreachable == false)
    }

    @Test("freshness: the stamp is stable across reads")
    func stampStableAcrossReads() async throws {
        let api = try Live.api()
        // The first read of a week may materialize habit instances; do it before the baseline.
        _ = try await api.fetchWeek(start: Live.week)
        let before = try await api.fetchVersion().stamp
        _ = try await api.fetchWeek(start: Live.week)
        _ = try await api.fetchTasks()
        #expect(try await api.fetchVersion().stamp == before)
    }

    @Test("a write with no Origin header passes the guard and moves the stamp", .enabled(if: Live.writesEnabled))
    func netZeroWrite() async throws {
        let api = try Live.api()
        let project = try #require(try await api.fetchProjects().first)
        let poller = FreshnessPoller(api: api)
        await poller.checkNow()
        let before = try #require(await poller.stamp)

        let start = "\(Live.week)T03:00:00Z"
        let placed = try await api.placeBlock(
            envelopeType: .project, envelopeID: project.id, start: start, durationMinutes: 15)
        #expect(placed.entry.projectID == project.id)
        #expect(placed.entry.startAt == start)
        let skipped = try await api.skipPlacement(id: placed.entry.id)
        #expect(skipped.deleted.startAt == start)

        await poller.checkNow()
        #expect(await poller.stamp != before)

        // The same id again is gone: a typed 404.
        let error = await #expect(throws: CalendromeAPIError.self) {
            _ = try await api.skipPlacement(id: placed.entry.id)
        }
        #expect(error?.isNotFound == true)
    }

    @Test("a running poller hears a write, then goes quiet after stop()", .enabled(if: Live.writesEnabled))
    func livePoller() async throws {
        let api = try Live.api()
        let project = try #require(try await api.fetchProjects().first)
        _ = try await api.fetchWeek(start: Live.week) // materialize habits before the baseline
        let poller = FreshnessPoller(api: api, interval: .milliseconds(50))
        let stream = await poller.events()
        let log = EventLog()
        let drain = Task { for await event in stream { await log.append(event) } }
        await poller.start()
        try await Task.sleep(for: .milliseconds(200))
        #expect(await log.events == [.reachability(true)]) // baseline only: reads do not signal

        let start = "\(Live.week)T04:00:00Z"
        let placed = try await api.placeBlock(
            envelopeType: .project, envelopeID: project.id, start: start, durationMinutes: 15)
        try await Task.sleep(for: .milliseconds(300))
        #expect(await log.changes.count == 1)

        await poller.stop()
        _ = try await api.skipPlacement(id: placed.entry.id) // a write nobody is polling for
        try await Task.sleep(for: .milliseconds(300))
        #expect(await log.changes.count == 1)
        #expect(await poller.isReachable == true)
        drain.cancel()
    }
}
