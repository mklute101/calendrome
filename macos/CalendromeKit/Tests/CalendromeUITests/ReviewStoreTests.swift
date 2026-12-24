// Regression tests for the store-level review findings: the work view
// fails closed without projects, reachability recovers, the week keeps
// following the clock, and an optimistic patch survives a GET in flight.

import Foundation
import Testing
import CalendromeKit
@testable import CalendromeUI

@MainActor
@Suite struct ReviewStoreTests {
    // MARK: Work view never filters through missing projects

    @Test func aWeekIsNotShownUntilTheProjectsAnswered() async throws {
        let h = try Harness()
        await h.transport.fail("GET /api/projects", status: 500)
        await h.store.refetch()
        // The SPA shows "Error: ..." and no week; so does the store.
        #expect(h.store.week.value == nil)
        #expect(h.store.filteredWeek == nil)
        #expect(h.store.timelineModel() == nil)
        #expect(h.store.tasks.value == nil)
        #expect(h.store.week.error != nil)
        #expect(h.store.nowPlaying.current == nil && h.store.nowPlaying.next == nil)
        #expect(await h.transport.count("GET /api/week") == 0)

        await h.transport.succeed("GET /api/projects")
        await h.store.refetch()
        #expect(h.store.week.error == nil)
        let all = try #require(h.store.week.value)
        let work = try #require(h.store.filteredWeek)
        #expect(work.placements.count < all.placements.count)
        #expect(work.placements.allSatisfy { h.store.meta.category(of: $0.projectID ?? "") == "work" || $0.projectID == nil })
    }

    @Test func aSlowProjectsAnswerHoldsTheWeekBack() async throws {
        let h = try Harness()
        await h.transport.hold("GET /api/projects")
        let load = Task { await h.store.refetch() }
        await eventually { await h.transport.count("GET /api/projects") == 1 }
        try? await Task.sleep(for: .milliseconds(100))
        #expect(h.store.week.value == nil)
        #expect(await h.transport.count("GET /api/week") == 0)
        await h.transport.open("GET /api/projects")
        await load.value
        #expect(h.store.week.value != nil)
        #expect(!h.store.meta.entries.isEmpty)
    }

    @Test func aFailedProjectsRefetchKeepsTheOldWeekAndSaysSo() async throws {
        let h = try Harness()
        await h.store.refetch()
        let before = try #require(h.store.week.value)
        await h.transport.fail("GET /api/projects", status: 500)
        let weeks = await h.transport.count("GET /api/week")
        await h.store.refetch()
        // Nothing newer is filtered through projects that may be stale.
        #expect(await h.transport.count("GET /api/week") == weeks)
        #expect(h.store.week.value == before)
        #expect(h.store.week.error != nil)
    }

    @Test func everyRouteLoadsTheProjects() {
        for route in AppRoute.allCases {
            #expect(AppStore.resources(for: route).contains(.projects), "\(route)")
        }
    }

    @Test func aSingleLoadFetchesTheProjectsFirst() async throws {
        let h = try Harness()
        await h.store.load(.currentWeek)
        #expect(h.store.projects.value != nil)
        #expect(h.store.currentWeek.value != nil)
    }

    // MARK: Reachability

    @Test func aFetchThatFoundTheServerDownRecoversWhenThePollerNeverSawIt() async throws {
        let h = try Harness()
        h.store.start()
        await eventually { h.store.reachability == .up && h.store.week.value != nil }
        await h.transport.setUnreachable(true)
        await h.store.load(.week)                 // a user action is first to notice
        #expect(h.store.reachability != .up)
        await h.transport.setUnreachable(false)   // restarted, same db, same stamp
        await h.store.checkFreshness()
        await eventually { h.store.reachability == .up && h.store.week.error == nil }
        h.store.stop()
    }

    // MARK: Following the clock

    @Test func comingBackToTheCurrentWeekStillFollowsTheClock() async throws {
        let h = try Harness()
        h.store.showPreviousWeek()
        #expect(!h.store.followsToday)
        h.store.showNextWeek()
        #expect(h.store.followsToday)
        h.clock.tick(try #require(Harness.zone.date("2026-10-19T04:01:00Z")))   // Monday 00:01 New York
        #expect(h.store.weekStart == "2026-10-19")
    }

    @Test func routerBackKeepsFollowingTheClock() async throws {
        let context = try AppContext.fixtures(registersFeatures: false)
        context.router.go(.budget)
        context.router.goBack()
        context.clock.tick(try #require(AppContext.demoZone.date("2026-10-19T04:01:00Z")))
        #expect(context.store.weekStart == "2026-10-19")
    }

    @Test func openingOnTheCurrentWeekByNameFollowsTheClock() throws {
        let current = try Harness(week: "2026-10-14")
        #expect(current.store.followsToday)
        let other = try Harness(week: "2026-10-05")
        #expect(!other.store.followsToday)
    }

    @Test func theWeekDoesNotRollOverUnderAnOpenEditor() async throws {
        let h = try Harness()
        h.store.beginEditing()
        h.clock.tick(try #require(Harness.zone.date("2026-10-19T04:01:00Z")))
        #expect(h.store.weekStart == "2026-10-12")
        h.store.endEditing()
        #expect(h.store.weekStart == "2026-10-19")
    }

    // MARK: Optimistic patch

    @Test func aFetchAlreadyOutDoesNotUndoTheOptimisticPatch() async throws {
        let h = try Harness()
        h.store.categoryView = .all
        await h.store.refetch()
        let placement = try #require(h.store.week.value?.placements.first { $0.status == .unconfirmed })
        let days = try #require(h.store.dayBuckets)
        let target = TimelineDropTarget(dayIndex: 5, startMinutes: 11 * 60, durationMinutes: placement.durationMinutes)
        let plan = try #require(TimelinePlanner.drop(.move(placement, meta: h.store.meta), at: target, days: days, zone: h.store.zone))
        guard case .movePlacement(_, let patched, _)? = plan.optimistic else {
            Issue.record("a move patches the placement")
            return
        }
        let get = "GET /api/week?start=2026-10-12"
        let before = await h.transport.count(get)
        await h.transport.hold(get)
        let poll = Task { await h.store.load(.week) }
        await eventually { await h.transport.count(get) == before + 1 }
        let post = "POST /api/placements/\(placement.timeEntryID)/move"
        await h.transport.hold(post)
        let run = Task { await h.store.run(plan) }
        await eventually { await h.transport.count(post) == 1 }
        await h.transport.open(get)
        await poll.value
        let during = h.store.week.value?.placements.first { $0.timeEntryID == placement.timeEntryID }
        #expect(during?.startAt == patched)
        await h.transport.open(post)
        _ = await run.value
    }
}

@MainActor
@Suite struct ReviewZoneTests {
    /// Sunday 2026-10-18 23:30 in New York is already Monday in Berlin.
    @Test func aSystemZoneChangeMovesTheDayTheWeekAndTheDrag() async throws {
        let now = try #require(AppContext.demoZone.date("2026-10-19T03:30:00Z"))
        let context = AppContext(
            prefs: .ephemeral(), transport: try FixtureTransport(set: "demo"),
            clockSource: .fixed(now), zone: AppContext.demoZone, monitorsEscape: false, registersFeatures: false
        )
        #expect(context.clock.today == "2026-10-18")
        #expect(context.store.weekStart == "2026-10-12")
        var seen: [ViewerZone] = []
        context.clock.onZoneChange { seen.append($0) }

        let berlin = ViewerZone(try #require(TimeZone(identifier: "Europe/Berlin")))
        context.clock.setZone(berlin)
        #expect(context.clock.zone == berlin)
        #expect(context.store.zone == berlin)
        #expect(context.drag.zone == berlin)
        #expect(context.clock.today == "2026-10-19")
        #expect(context.clock.currentMonday == "2026-10-19")
        // The selection was following the clock: it follows it into the new week.
        #expect(context.store.weekStart == "2026-10-19")
        #expect(seen == [berlin])
        // The same zone again is not a change.
        context.clock.setZone(berlin)
        #expect(seen.count == 1)
    }

    @Test func onlyAContextWithoutAGivenZoneFollowsTheSystem() throws {
        let pinned = try AppContext.fixtures(registersFeatures: false)
        #expect(!pinned.clock.followsSystemZone)
        let live = AppContext(
            prefs: .ephemeral(), transport: try FixtureTransport(set: "demo"),
            clockSource: .fixed(AppContext.demoNow), monitorsEscape: false, registersFeatures: false
        )
        #expect(live.clock.followsSystemZone)
        #expect(live.clock.zone == ViewerZone(.current))
    }
}
