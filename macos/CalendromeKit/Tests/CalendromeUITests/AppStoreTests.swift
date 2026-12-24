// AppStore against the recorded fixtures and a stub transport: load,
// version-gated refetch, optimistic apply and rollback, the polling
// pause, prefs.

import Foundation
import Testing
import CalendromeKit
@testable import CalendromeUI

@MainActor
@Suite struct AppStoreTests {
    // MARK: Loading

    @Test func loadsTheWeekRoutePayloadsForTheClocksWeek() async throws {
        let h = try Harness()
        #expect(h.store.weekStart == "2026-10-12")
        #expect(h.store.reachability == .connecting)
        await h.store.refetch()

        #expect(h.store.week.value?.start == "2026-10-12")
        #expect(h.store.tasks.value?.isEmpty == false)
        #expect(h.store.weekPlan.value?.week == "2026-10-12")
        #expect(h.store.projects.value?.isEmpty == false)
        #expect(!h.store.meta.entries.isEmpty)
        #expect(h.store.reachability == .up)
        // Lazy: nothing the week route does not show.
        #expect(h.store.envelopes.value == nil)
        #expect(h.store.insights.value == nil)
        #expect(h.store.wrapped.value == nil)
        #expect(await h.transport.count("GET /api/week?start=2026-10-12") == 1)
        #expect(await h.transport.count("GET /api/envelopes") == 0)
        // The selected week is the current one: no second week fetch.
        #expect(await h.transport.count("GET /api/week?") == 1)
    }

    @Test func eachRouteLoadsItsOwnPayloads() async throws {
        let h = try Harness()
        h.store.setRoute(.budget)
        await h.store.refetch()
        #expect(h.store.envelopes.value?.envelopes.isEmpty == false)
        #expect(h.store.moves.value != nil)
        #expect(h.store.supply.value != nil)
        #expect(h.store.tasks.value == nil)

        h.store.setRoute(.insights)
        await h.store.refetch()
        #expect(h.store.insights.value != nil)
        #expect(await h.transport.count("GET /api/insights?week=2026-10-12&weeks=6") == 1)

        h.store.setRoute(.wrapped, wrappedYear: 2026)
        await h.store.refetch()
        #expect(h.store.wrapped.value?.year == 2026)
        // Work by default: the wrapped request carries the category.
        #expect(await h.transport.count("GET /api/wrapped?year=2026&category=work") == 1)

        h.store.setRoute(.tasks)
        await h.store.refetch()
        #expect(h.store.tasks.value?.isEmpty == false)
    }

    @Test func offTheWeekRouteTheCurrentWeekStillFeedsNowPlaying() async throws {
        let h = try Harness()
        h.store.setRoute(.budget)
        await h.store.refetch()
        #expect(h.store.week.value == nil)
        #expect(h.store.currentWeek.value?.start == "2026-10-12")
        #expect(h.store.nowPlaying.next != nil)
    }

    @Test func aPinnedResourceLoadsOnEveryRoute() async throws {
        let h = try Harness()
        h.store.require(.agentRuns)
        await eventually { h.store.agentRuns.value != nil }
        h.store.setRoute(.tasks)
        #expect(h.store.activeResources.contains(.agentRuns))
    }

    @Test func aStaleResponseNeverOverwritesANewerOne() async throws {
        let h = try Harness()
        await h.transport.hold("GET /api/week?start=2026-10-12")
        let slow = Task { await h.store.load(.week) }
        await eventually { await h.transport.count("GET /api/week?start=2026-10-12") == 1 }

        // The user moves on before the first answer arrives.
        h.store.setWeek("2026-10-05")
        await eventually { h.store.week.value?.start == "2026-10-05" }
        await h.transport.open("GET /api/week?start=2026-10-12")
        await slow.value
        #expect(h.store.week.value?.start == "2026-10-05")
        #expect(h.store.weekStart == "2026-10-05")
    }

    @Test func aFailedRefetchKeepsTheLastGoodPayload() async throws {
        let h = try Harness()
        await h.store.refetch()
        await h.transport.fail("GET /api/week", status: 500)
        await h.store.refetch()
        #expect(h.store.week.value != nil)
        #expect(h.store.week.error == "refused by the test")
        // A 500 is an answer: the server is up.
        #expect(h.store.reachability == .up)
        // The plan bar hides instead of showing a stale plan.
        await h.transport.fail("GET /api/week-plan", status: 500)
        await h.store.refetch()
        #expect(h.store.weekPlan.value == nil)
    }

    // MARK: Week selection

    @Test func weekNavigationRefetchesAndClearsThePlan() async throws {
        let h = try Harness()
        await h.store.refetch()
        h.store.showPreviousWeek()
        #expect(h.store.weekStart == "2026-10-05")
        #expect(h.store.weekPlan.value == nil)
        #expect(!h.store.followsToday)
        await eventually { h.store.week.value?.start == "2026-10-05" }

        h.store.setWeek("2026-10-15") // any day of the week
        #expect(h.store.weekStart == "2026-10-12")
        h.store.setWeek("not a date")
        #expect(h.store.weekStart == "2026-10-12")

        h.store.showNextWeek()
        #expect(h.store.weekStart == "2026-10-19")
        h.store.showToday()
        #expect(h.store.weekStart == "2026-10-12")
        #expect(h.store.followsToday)
    }

    // MARK: Freshness

    @Test func refetchesOnlyWhenTheVersionStampChanges() async throws {
        let h = try Harness()
        h.store.start()
        defer { h.store.stop() }
        await eventually { h.store.week.value != nil }
        await eventually { await h.poller.stamp == "v1" }
        // The first answer also flips reachability to up, which may
        // refetch once more: let that land before counting.
        await eventually { h.store.reachability.isUp }
        var before = await h.transport.count("GET /api/week?")
        for _ in 0..<20 {
            try await Task.sleep(for: .milliseconds(60))
            let now = await h.transport.count("GET /api/week?")
            if now == before, !h.store.week.isLoading { break }
            before = now
        }

        // Same stamp: nothing happens.
        await h.store.checkFreshness()
        try await Task.sleep(for: .milliseconds(50))
        #expect(await h.transport.count("GET /api/week?") == before)

        // A write elsewhere (the MCP server, the web GUI) moves the stamp.
        await h.transport.setStamp("v2")
        await h.store.checkFreshness()
        await eventually { await h.transport.count("GET /api/week?") == before + 1 }
        #expect(await h.transport.count("GET /api/tasks") >= 2)
    }

    @Test func pollingPausesDuringADragAnEditAndAWrite() async throws {
        let h = try Harness()
        h.store.start()
        defer { h.store.stop() }
        await eventually { h.store.week.value != nil }
        await eventually { await h.poller.stamp == "v1" }
        // The first answer also flips reachability to up, which may
        // refetch once more: let that land before counting.
        await eventually { h.store.reachability.isUp }
        var before = await h.transport.count("GET /api/week?")
        for _ in 0..<20 {
            try await Task.sleep(for: .milliseconds(60))
            let now = await h.transport.count("GET /api/week?")
            if now == before, !h.store.week.isLoading { break }
            before = now
        }

        h.store.setDragging(true)
        await h.store.settlePause()
        #expect(h.store.isPollingPaused)
        #expect(await h.poller.isPaused)
        // The data changes mid-drag: the check is skipped, nothing moves.
        await h.transport.setStamp("v2")
        await h.store.checkFreshness()
        try await Task.sleep(for: .milliseconds(50))
        #expect(await h.transport.count("GET /api/week?") == before)

        // Still held while a field is being edited.
        h.store.beginEditing()
        h.store.setDragging(false)
        await h.store.settlePause()
        #expect(await h.poller.isPaused)

        // Released: the next check catches up.
        h.store.endEditing()
        await h.store.settlePause()
        #expect(await !h.poller.isPaused)
        await h.store.checkFreshness()
        await eventually { await h.transport.count("GET /api/week?") == before + 1 }
    }

    @Test func aWriteInFlightHoldsThePoll() async throws {
        let h = try Harness()
        await h.store.refetch()
        await h.transport.hold("POST /api/tasks/21/complete")
        let write = Task { await h.store.run(Mutation(call: .completeTask(id: 21), toast: .info("done"))) }
        await eventually { h.store.isMutating }
        await h.store.settlePause()
        #expect(await h.poller.isPaused)

        await h.transport.open("POST /api/tasks/21/complete")
        let result = await write.value
        #expect(result != nil)
        await h.store.settlePause()
        #expect(!h.store.isMutating)
        #expect(await !h.poller.isPaused)
        #expect(h.store.toasts.toasts.map(\.message) == ["done"])
        // Server truth: the write is followed by a refetch.
        #expect(await h.transport.count("GET /api/week?") == 2)
    }

    @Test func reachabilityFollowsTheServer() async throws {
        let h = try Harness()
        await h.transport.setUnreachable(true)
        await h.store.refetch()
        guard case .down(let message) = h.store.reachability else {
            Issue.record("expected down, got \(h.store.reachability)")
            return
        }
        #expect(message.contains("127.0.0.1"))
        #expect(h.store.week.value == nil)

        await h.transport.setUnreachable(false)
        await h.store.handle(.reachability(true))
        #expect(h.store.reachability == .up)
        // Coming back refetches.
        #expect(h.store.week.value != nil)
    }

    // MARK: Optimistic writes

    /// A real plan from Kit: the first movable placement dragged to
    /// Saturday 11:00. Returns the start the optimistic patch writes.
    private func movePlan(_ h: Harness) throws -> (TimelinePlan, Placement, String) {
        let placement = try #require(h.store.week.value?.placements.first { $0.status == .unconfirmed })
        let days = try #require(h.store.dayBuckets)
        let target = TimelineDropTarget(dayIndex: 5, startMinutes: 11 * 60, durationMinutes: placement.durationMinutes)
        let plan = try #require(TimelinePlanner.drop(.move(placement, meta: h.store.meta), at: target, days: days, zone: h.store.zone))
        guard case .movePlacement(_, let start, _)? = plan.optimistic else {
            throw CancellationError()
        }
        return (plan, placement, start)
    }

    @Test func aPlanPatchesTheWeekBeforeTheServerAnswers() async throws {
        let h = try Harness()
        await h.store.refetch()
        let (plan, placement, patched) = try movePlan(h)
        let path = "POST /api/placements/\(placement.timeEntryID)/move"
        await h.transport.hold(path)
        let run = Task { await h.store.run(plan) }

        // The block is already where it was dropped while the POST is out.
        await eventually { await h.transport.count(path) == 1 }
        let moved = h.store.week.value?.placements.first { $0.timeEntryID == placement.timeEntryID }
        #expect(moved?.startAt == patched)
        #expect(patched != placement.startAt)
        #expect(h.store.isMutating)

        await h.transport.open(path)
        let result = await run.value
        #expect(result != nil)
        // The refetch replaced the overlay with what the server holds.
        let after = h.store.week.value?.placements.first { $0.timeEntryID == placement.timeEntryID }
        #expect(after?.startAt == placement.startAt)
        #expect(h.store.toasts.toasts.last?.kind == .info)
        #expect(!h.store.isMutating)
    }

    @Test func aRefusedWriteRollsBackThroughTheRefetch() async throws {
        let h = try Harness()
        await h.store.refetch()
        let (plan, placement, _) = try movePlan(h)
        await h.transport.fail("POST /api/placements/\(placement.timeEntryID)/move", status: 409)

        let result = await h.store.run(plan)
        #expect(result == nil)
        let after = h.store.week.value?.placements.first { $0.timeEntryID == placement.timeEntryID }
        #expect(after?.startAt == placement.startAt)
        #expect(h.store.toasts.toasts.last?.kind == .error)
        #expect(h.store.toasts.toasts.last?.message == "refused by the test")
    }

    @Test func aWriteThatCannotReachTheServerRestoresThePatchedWeek() async throws {
        let h = try Harness()
        await h.store.refetch()
        let original = try #require(h.store.week.value)
        let (plan, _, _) = try movePlan(h)
        // The POST and the refetch after it both find nobody home.
        await h.transport.setUnreachable(true)

        let result = await h.store.run(plan)
        #expect(result == nil)
        #expect(h.store.week.value == original)
        #expect(h.store.toasts.toasts.last?.kind == .error)
        #expect(!h.store.reachability.isUp)
    }

    @Test func undoSendsTheInverseCallAndRefetches() async throws {
        let h = try Harness()
        await h.store.refetch()
        let id = h.store.toasts.show(.info("Completed", undo: .reopenTask(id: 21, status: .new)))
        await h.store.undo(toast: id)
        #expect(h.store.toasts.toasts.isEmpty)
        #expect(await h.transport.count("POST /api/tasks/21/reopen") == 1)
        #expect(await h.transport.count("GET /api/week?") == 2)
    }

    // MARK: Prefs

    @Test func defaultsAreWorkTimelineOpenRailAuto() throws {
        let h = try Harness()
        #expect(h.store.categoryView == .work)
        #expect(h.store.viewMode == .timeline)
        #expect(!h.store.railCollapsed)
        #expect(h.store.themePref == .auto)
    }

    @Test func prefsRoundTripUnderTheSPAKeys() throws {
        let prefs = Prefs.ephemeral()
        let first = try Harness(prefs: prefs)
        first.store.categoryView = .all
        first.store.viewMode = .compact
        first.store.railCollapsed = true
        first.store.themePref = .dark

        #expect(prefs.string("calendrome-category-view") == "all")
        #expect(prefs.string("calendrome-view") == "compact")
        #expect(prefs.string("calendrome-rail") == "collapsed")
        #expect(prefs.string("calendrome-theme") == "dark")

        let second = try Harness(prefs: prefs)
        #expect(second.store.categoryView == .all)
        #expect(second.store.viewMode == .compact)
        #expect(second.store.railCollapsed)
        #expect(second.store.themePref == .dark)
    }

    @Test func layoutPrefsRoundTripAndClamp() {
        let prefs = Prefs.ephemeral()
        let layout = WindowLayout(prefs: prefs)
        #expect(!layout.terminalVisible)
        #expect(layout.onboardingPresented)
        layout.terminalVisible = true
        layout.setTerminalWidth(5000)
        layout.setTaskPanelWidth(10)
        layout.completeOnboarding()

        let again = WindowLayout(prefs: prefs)
        #expect(again.terminalVisible)
        #expect(again.terminalWidth == WindowLayout.terminalWidthRange.upperBound)
        #expect(again.taskPanelWidth == WindowLayout.taskPanelWidthRange.lowerBound)
        #expect(!again.onboardingPresented)

        // --reset-onboarding: first run again.
        prefs.onboarded = false
        #expect(WindowLayout(prefs: prefs).onboardingPresented)
    }

    // MARK: Clock (#199)

    @Test func theClockRollsTheDayOverAtLocalMidnight() async throws {
        // Sunday 2026-10-18 23:59 in New York.
        let sunday = try #require(Harness.zone.date("2026-10-19T03:59:00Z"))
        let h = try Harness(now: sunday)
        #expect(h.clock.today == "2026-10-18")
        #expect(h.store.weekStart == "2026-10-12")
        await h.store.refetch()

        // One minute later it is Monday: today moves, and so does a week
        // that was following the clock.
        h.clock.tick(sunday.addingTimeInterval(60))
        #expect(h.clock.today == "2026-10-19")
        #expect(h.clock.currentMonday == "2026-10-19")
        #expect(h.store.weekStart == "2026-10-19")
        await eventually { await h.transport.count("GET /api/week?start=2026-10-19") == 1 }
    }

    @Test func aWeekTheUserPickedStaysPutAcrossMidnight() async throws {
        let sunday = try #require(Harness.zone.date("2026-10-19T03:59:00Z"))
        let h = try Harness(now: sunday)
        h.store.setWeek("2026-10-05")
        h.clock.tick(sunday.addingTimeInterval(60))
        #expect(h.store.weekStart == "2026-10-05")
        #expect(h.clock.today == "2026-10-19")
    }

    @Test func aMinuteTickMovesNowButNotToday() throws {
        let h = try Harness()
        var days = 0
        h.clock.onDayChange { _ in days += 1 }
        h.clock.tick(Harness.now.addingTimeInterval(60))
        #expect(h.clock.now == Harness.now.addingTimeInterval(60))
        #expect(h.clock.today == "2026-10-16")
        #expect(days == 0)
    }

    @Test func theDebugClockOverrideParses() throws {
        let pinned = ClockSource.environment(["CALENDROME_APP_NOW": "2026-10-16T12:45:00Z"]).now()
        #expect(abs(pinned.timeIntervalSince(Harness.now)) < 5)
        let shifted = ClockSource.environment(["CALENDROME_APP_NOW": "-3d"]).now()
        #expect(abs(shifted.timeIntervalSince(Date()) + 3 * 86_400) < 5)
        #expect(ClockSource.parseOffset("+90m") == 5400)
        #expect(ClockSource.parse("junk") == nil)
        let system = ClockSource.environment([:]).now()
        #expect(abs(system.timeIntervalSinceNow) < 5)
    }
}
