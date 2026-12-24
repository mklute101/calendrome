// The native keyboard and context-menu plans (TimelineKeyboard.swift):
// a nudge is the plan a one-snap drag would make.

import CoreGraphics
import Foundation
import Testing
@testable import CalendromeKit

@Suite("Timeline keyboard plans")
struct TimelineKeyboardTests {
    let zone = TL.chicago

    private func model() throws -> TimelineModel { try TL.model() }

    private func block(_ id: String) throws -> TimelineBlock {
        try #require(try model().block(id: id), "no block \(id)")
    }

    @Test("a nudge later is the move a one-snap drag makes")
    func later() throws {
        let m = try model()
        let b = try block("p-59") // OPS: timesheets, Fri 13:30 CDT, 30 min
        let plan = try #require(TimelinePlanner.nudge(b, .later, days: m.buckets, zone: zone))
        #expect(plan.request == .movePlacement(id: 59, start: "2026-10-16T18:45:00.000Z"))
        #expect(plan.optimistic == .movePlacement(id: 59, start: "2026-10-16T18:45:00.000Z", end: "2026-10-16T19:15:00.000Z"))
        let earlier = try #require(TimelinePlanner.nudge(b, .earlier, days: m.buckets, zone: zone))
        #expect(earlier.request == .movePlacement(id: 59, start: "2026-10-16T18:15:00.000Z"))
    }

    @Test("a day nudge keeps the time of day and stops at the week's edges")
    func days() throws {
        let m = try model()
        let b = try block("p-59")
        let plan = try #require(TimelinePlanner.nudge(b, .previousDay, days: m.buckets, zone: zone))
        #expect(plan.request == .movePlacement(id: 59, start: "2026-10-15T18:30:00.000Z"))
        let sunday = try block("p-68") // Sun
        #expect(TimelinePlanner.nudge(sunday, .nextDay, days: m.buckets, zone: zone) == nil)
    }

    @Test("resize nudges keep the start and stop at 15 minutes")
    func resize() throws {
        let m = try model()
        let b = try block("p-59")
        let longer = try #require(TimelinePlanner.nudge(b, .longer, days: m.buckets, zone: zone))
        #expect(longer.request == .movePlacement(id: 59, start: "2026-10-16T18:30:00Z", end: "2026-10-16T19:15:00.000Z"))
        #expect(longer.optimistic == .resizePlacement(id: 59, end: "2026-10-16T19:15:00.000Z", durationMinutes: 45))
        let shorter = try #require(TimelinePlanner.nudge(b, .shorter, days: m.buckets, zone: zone))
        #expect(shorter.optimistic == .resizePlacement(id: 59, end: "2026-10-16T18:45:00.000Z", durationMinutes: 15))

        var payload = try TL.emptyPayload()
        payload.placements = [TL.placement(id: 1, start: "2026-10-14T15:00:00Z", minutes: 15)]
        let small = try TL.model(payload)
        let tiny = try #require(small.block(id: "p-1"))
        #expect(TimelinePlanner.nudge(tiny, .shorter, days: small.buckets, zone: zone) == nil)
    }

    @Test("nudges stay inside the visible hours")
    func hours() throws {
        var payload = try TL.emptyPayload()
        payload.placements = [
            TL.placement(id: 1, start: "2026-10-14T12:00:00Z", minutes: 60), // 07:00 CDT
            TL.placement(id: 2, start: "2026-10-15T02:00:00Z", minutes: 60), // Wed 21:00 CDT
        ]
        let m = try TL.model(payload)
        let first = try #require(m.block(id: "p-1"))
        let last = try #require(m.block(id: "p-2"))
        #expect(TimelinePlanner.nudge(first, .earlier, days: m.buckets, zone: zone) == nil)
        #expect(TimelinePlanner.nudge(last, .longer, days: m.buckets, zone: zone) == nil)
        #expect(TimelinePlanner.nudge(last, .later, days: m.buckets, zone: zone) != nil)
    }

    @Test("habits move but never resize; meetings and logs do neither")
    func kinds() throws {
        let m = try model()
        let planned = try block("h-13")
        let plan = try #require(TimelinePlanner.nudge(planned, .later, days: m.buckets, zone: zone))
        #expect(plan.request == .moveHabitInstance(id: 13, start: "2026-10-17T13:15:00.000Z"))
        #expect(TimelinePlanner.nudge(planned, .longer, days: m.buckets, zone: zone) == nil)
        let complete = try block("h-15")
        #expect(TimelinePlanner.nudge(complete, .later, days: m.buckets, zone: zone) == nil)
        #expect(!complete.isSelectable)
        for b in m.days.flatMap(\.blocks) where b.kind == .meeting || b.kind == .logged {
            #expect(TimelinePlanner.nudge(b, .later, days: m.buckets, zone: zone) == nil)
            #expect(TimelinePlanner.remove(b) == nil)
            #expect(TimelinePlanner.primary(b) == nil)
            #expect(b.removeTitle == nil)
        }
    }

    @Test("Return is the first hover action")
    func primary() throws {
        #expect(TimelinePlanner.primary(try block("p-59"))?.request == .confirmPlacement(id: 59))
        #expect(TimelinePlanner.primary(try block("h-13"))?.request == .completeHabitInstance(id: 13))
    }

    @Test("Delete unplaces a task, skips a task-less block, unplaces a planned habit")
    func remove() throws {
        let task = try block("p-59")
        let plan = try #require(TimelinePlanner.remove(task))
        #expect(plan.request == .unplaceTask(id: 21))
        #expect(plan.message == "Unplaced “OPS: timesheets”")
        #expect(plan.undo == .request(.placeTask(taskID: 21, start: "2026-10-16T18:30:00Z", end: "2026-10-16T19:00:00Z")))
        #expect(task.removeTitle == "Unplace")

        let goal = try block("p-67")
        #expect(TimelinePlanner.remove(goal)?.request == .skipPlacement(id: 67))
        #expect(goal.removeTitle == "Remove Block")

        let habit = try block("h-13")
        #expect(TimelinePlanner.remove(habit)?.request == .unplaceHabitInstance(id: 13))
        #expect(TimelinePlanner.remove(try block("h-15")) == nil)
    }

    @Test("Tab walks the selectable blocks in reading order and wraps")
    func selection() throws {
        let m = try model()
        let all = m.selectableBlocks
        #expect(!all.isEmpty)
        #expect(all.allSatisfy { $0.isSelectable })
        // Day order, then top.
        for (a, b) in zip(all, all.dropFirst()) {
            #expect(a.dayIndex < b.dayIndex || (a.dayIndex == b.dayIndex && a.top <= b.top))
        }
        #expect(m.selection(after: nil)?.id == all.first?.id)
        #expect(m.selection(after: nil, backwards: true)?.id == all.last?.id)
        #expect(m.selection(after: all.last?.id)?.id == all.first?.id)
        #expect(m.selection(after: all.first?.id, backwards: true)?.id == all.last?.id)
        #expect(m.selection(after: all[0].id)?.id == all[1].id)
    }

    @Test("the review mark is separate from the title text")
    func titleParts() throws {
        for b in try model().days.flatMap(\.blocks) {
            #expect((b.reviewMark ?? "") + b.titleText == b.displayTitle)
        }
    }
}
