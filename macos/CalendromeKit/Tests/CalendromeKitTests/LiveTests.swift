// Opt-in: runs only when CALENDROME_LIVE_URL names a SANDBOX server, e.g.
//   CALENDROME_LIVE_URL=http://127.0.0.1:3841 swift test --filter Live
// Hits every GET route through the real URLSession transport and decodes
// it. CALENDROME_LIVE_WEEK overrides the Monday (default: the demo week).
// CALENDROME_LIVE_WRITES=1 also runs a net-zero write (place a block, skip
// it), which proves a POST with no Origin header passes the write guard.
// Port 3737 (the real server) is always refused.

import Foundation
import Testing
@testable import CalendromeKit

enum Live {
    static let env = ProcessInfo.processInfo.environment
    static let url: URL? = env["CALENDROME_LIVE_URL"].flatMap(URL.init(string:))
    static let enabled = url != nil
    static let writesEnabled = enabled && env["CALENDROME_LIVE_WRITES"] == "1"
    static let week = env["CALENDROME_LIVE_WEEK"] ?? "2026-10-12"

    static func api() throws -> CalendromeAPI {
        let url = try #require(url)
        try #require(url.port != CalendromeAPI.defaultPort, "refusing port 3737: point CALENDROME_LIVE_URL at a sandbox")
        return CalendromeAPI(baseURL: url)
    }
}

@Suite("Live sandbox", .enabled(if: Live.enabled), .serialized)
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
        _ = try await api.fetchAgentTasks()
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

    @Test("server errors arrive typed")
    func liveErrors() async throws {
        let api = try Live.api()
        let error = await #expect(throws: CalendromeAPIError.self) {
            _ = try await api.fetchEnvelopes(week: "2026-10-13") // a Tuesday
        }
        #expect(error?.status == 400)
        #expect(error?.message.contains("must be a Monday") == true)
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
}
