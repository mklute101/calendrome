// Intent parameter resolution against the recorded demo week.

import Foundation
import Testing
@testable import CalendromeKit

@Suite struct IntentPlannerTests {
    private let zone = ViewerZone(TimeZone(identifier: "America/New_York")!)

    private func date(_ iso: String) throws -> Date {
        try #require(zone.date(iso))
    }

    private func load() throws -> (WeekPayload, ProjectMeta, [TaskItem]) {
        let week = try JSONDecoder().decode(WeekPayload.self, from: Fixtures.get("week"))
        let meta = ProjectMeta(projects: try JSONDecoder().decode([Project].self, from: Fixtures.get("projects")))
        let tasks = try JSONDecoder().decode(TasksPayload.self, from: Fixtures.get("tasks")).tasks
        return (week, meta, tasks)
    }

    // MARK: Start and duration

    @Test func noStartIsTheNextQuarterHour() throws {
        let now = try date("2026-10-16T12:47:10Z")
        #expect(ViewerZone.isoString(IntentPlanner.start(nil, now: now)) == "2026-10-16T13:00:00.000Z")
        // Already on a boundary: now.
        let sharp = try date("2026-10-16T12:45:00Z")
        #expect(IntentPlanner.start(nil, now: sharp) == sharp)
    }

    @Test func anAskedStartSnapsToTheGrid() throws {
        let now = try date("2026-10-16T12:47:10Z")
        #expect(ViewerZone.isoString(IntentPlanner.start(try date("2026-10-16T18:07:00Z"), now: now)) == "2026-10-16T18:00:00.000Z")
        #expect(ViewerZone.isoString(IntentPlanner.start(try date("2026-10-16T18:08:00Z"), now: now)) == "2026-10-16T18:15:00.000Z")
    }

    @Test func theSlotIsTheLocalDayAndTheInstant() throws {
        // 11:30 PM Friday in New York is already Saturday in UTC.
        let slot = IntentPlanner.slot(try date("2026-10-17T03:30:00Z"), zone: zone)
        #expect(slot.day == "2026-10-16")
        #expect(slot.startISO == "2026-10-17T03:30:00.000Z")
        #expect(slot.dayLabel == "Oct 16")
        #expect(slot.timeLabel == "11:30 PM")
    }

    @Test func durationsSnapAndStayInRange() {
        #expect(IntentPlanner.duration(nil, fallback: 60) == 60)
        #expect(IntentPlanner.duration(0, fallback: 45) == 45)
        #expect(IntentPlanner.duration(-.infinity, fallback: 45) == 45)
        #expect(IntentPlanner.duration(50, fallback: 60) == 45)
        #expect(IntentPlanner.duration(5, fallback: 60) == 15)
        #expect(IntentPlanner.duration(100_000, fallback: 60) == 720)
    }

    // MARK: Entities

    @Test func taskRowsAreTheOpenTasksOfTheView() throws {
        let (_, meta, tasks) = try load()
        let rows = IntentPlanner.taskRows(tasks: tasks, meta: meta)
        #expect(rows.map(\.key) == ["t-22", "t-24", "t-25"])
        #expect(IntentPlanner.taskRows(tasks: tasks, meta: meta, query: "competitor").map(\.title) == ["PITCH: competitor scan"])
        // The work view never offers a personal task.
        let all = IntentPlanner.taskRows(tasks: tasks, meta: meta, view: .all)
        #expect(all.count >= rows.count)
        #expect(rows.allSatisfy { meta.category(of: $0.projectID) == "work" })
    }

    @Test func blockRowsAreGoalsThenProjects() throws {
        let (week, meta, _) = try load()
        #expect(IntentPlanner.blockRows(week: week, meta: meta).map(\.key) == ["p-ops", "p-luxe", "p-pitch"])
        let all = IntentPlanner.blockRows(week: week, meta: meta, view: .all)
        #expect(all.first?.key.hasPrefix("g-") == true)
        #expect(IntentPlanner.blockRows(week: week, meta: meta, query: "luxe").map(\.key) == ["p-luxe"])
        #expect(IntentPlanner.rows(withKeys: ["p-pitch", "nope", "p-ops"], in: all).map(\.key) == ["p-pitch", "p-ops"])
    }

    // MARK: Writes

    @Test func placingATaskSendsThePickersRequest() throws {
        let (_, meta, tasks) = try load()
        let row = try #require(IntentPlanner.taskRows(tasks: tasks, meta: meta).first)
        let mutation = IntentPlanner.place(row, start: try date("2026-10-16T19:00:00Z"), now: try date("2026-10-16T12:45:00Z"), zone: zone)
        #expect(mutation.call == .placeTask(taskID: 22, start: "2026-10-16T19:00:00.000Z"))
    }

    @Test func blockingTimeHoldsItAgainstTheEnvelope() throws {
        let (week, meta, _) = try load()
        let now = try date("2026-10-16T12:47:00Z")
        let project = try #require(IntentPlanner.blockRows(week: week, meta: meta).first { $0.key == "p-luxe" })
        #expect(IntentPlanner.place(project, start: nil, durationMinutes: 90, now: now, zone: zone).call
            == .placeBlock(envelopeType: .project, envelopeID: "luxe", start: "2026-10-16T13:00:00.000Z", durationMinutes: 90))
        // No duration: the row's own default.
        #expect(IntentPlanner.place(project, start: nil, now: now, zone: zone).call
            == .placeBlock(envelopeType: .project, envelopeID: "luxe", start: "2026-10-16T13:00:00.000Z", durationMinutes: 60))
        let goal = try #require(IntentPlanner.blockRows(week: week, meta: meta, view: .all).first { $0.key == "g-1" })
        guard case let .placeGoalBlock(goalID, start, _) = IntentPlanner.place(goal, start: nil, durationMinutes: 30, now: now, zone: zone).call else {
            Issue.record("a goal row places a goal block")
            return
        }
        #expect(goalID == 1)
        #expect(start == "2026-10-16T13:00:00.000Z")
    }

    @Test func completingConfirmsThePlacementTheClockIsIn() throws {
        let (week, meta, _) = try load()
        // 1:30 PM: inside "LUXE: handoff notes" (placement 58).
        guard case let .run(mutation, title) = IntentPlanner.completeCurrent(week: week, meta: meta, now: try date("2026-10-16T17:30:00Z"), zone: zone) else {
            Issue.record("a placement is completable")
            return
        }
        #expect(mutation.call == .confirmPlacement(id: 58))
        #expect(title == "LUXE: handoff notes")
    }

    @Test func completingAHabitMarksItDone() throws {
        let (week, meta, _) = try load()
        // Saturday 9:15 AM, all view: the farmers market habit (instance 13).
        guard case let .run(mutation, _) = IntentPlanner.completeCurrent(week: week, meta: meta, view: .all, now: try date("2026-10-17T13:15:00Z"), zone: zone) else {
            Issue.record("a habit is completable")
            return
        }
        #expect(mutation.call == .completeHabitInstance(id: 13))
    }

    @Test func nothingOnAndMeetingsAreExplained() throws {
        let (week, meta, _) = try load()
        guard case let .unavailable(nothing) = IntentPlanner.completeCurrent(week: week, meta: meta, now: try date("2026-10-16T12:45:00Z"), zone: zone) else {
            Issue.record("nothing is on at 8:45")
            return
        }
        #expect(nothing == "Nothing is on right now, so there is nothing to complete.")
        guard case let .unavailable(meeting) = IntentPlanner.completeCurrent(week: week, meta: meta, now: try date("2026-10-16T14:30:00Z"), zone: zone) else {
            Issue.record("a meeting is not completable")
            return
        }
        #expect(meeting == "“Holiday pitch presentation” is a meeting: confirm it from the week.")
    }

    // MARK: Spoken results

    @Test func summariesReadLikeSentences() throws {
        let (week, meta, _) = try load()
        let inside = NowPlaying(week: week, meta: meta, now: try date("2026-10-16T14:30:00Z"), zone: zone)
        #expect(IntentPlanner.nowSummary(inside) == "Holiday pitch presentation, 1h left, until 11:30 AM.")
        #expect(IntentPlanner.nextSummary(inside) == "Next is LUXE: handoff notes at 1:00 PM.")
        let before = NowPlaying(week: week, meta: meta, now: try date("2026-10-16T12:45:00Z"), zone: zone)
        #expect(IntentPlanner.nowSummary(before) == "Nothing is on right now.")
        let evening = NowPlaying(week: week, meta: meta, view: .all, now: try date("2026-10-16T23:00:00Z"), zone: zone)
        #expect(IntentPlanner.nextSummary(evening) == "Next is Saturday farmers market, Sat at 9:00 AM.")
        let done = NowPlaying(week: week, meta: meta, now: try date("2026-10-16T23:00:00Z"), zone: zone)
        #expect(IntentPlanner.nextSummary(done) == "Nothing else is scheduled this week.")
        #expect(IntentPlanner.spoken([.info("Placed"), .info("Outside the window")]) == "Placed Outside the window")
    }
}
