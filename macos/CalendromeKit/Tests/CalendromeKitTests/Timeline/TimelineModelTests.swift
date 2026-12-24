// The presentation model against the recorded demo week, viewed from
// America/Chicago on Fri 2026-10-16 07:45: which blocks
// src/gui/app/components/WeekTimeline.tsx would draw, where, and how.

import CoreGraphics
import Foundation
import Testing
@testable import CalendromeKit

@Suite("Timeline model")
struct TimelineModelTests {
    private func block(_ model: TimelineModel, _ id: String) throws -> TimelineBlock {
        try #require(model.days.flatMap(\.blocks).first { $0.id == id }, "no block \(id)")
    }

    @Test("blocks render in the SPA's paint order with its ids")
    func paintOrder() throws {
        let model = try TL.model()
        #expect(model.days.map(\.date) == (0..<7).map { TimelineZone.addDays(TL.week, $0) })
        // Fri: one meeting, then four placements. No habits or logs.
        #expect(model.days[4].blocks.map(\.id) == ["m-w3-pitch-final", "p-58", "p-59", "p-78", "p-73"])
        // Sat: habits first, then the goal block.
        #expect(model.days[5].blocks.map(\.id) == ["h-13", "h-14", "p-67"])
        // Tue: habit, meeting, log (habits, meetings, placements, logs).
        #expect(model.days[1].blocks.map(\.id) == ["h-15", "m-w3-luxe-sync", "l-55", "l-66"])
        let kinds = model.days.flatMap(\.blocks).map(\.kind)
        #expect(Set(kinds) == [.habit, .meeting, .placement, .logged])
    }

    @Test("a block outside the visible hours is not drawn, but still counts in the day's hours")
    func outsideHours() throws {
        let model = try TL.model()
        // The morning runs sit at 05:30 in Chicago: before 7 AM.
        #expect(model.days[0].bucket.habits.map(\.id) == [16])
        #expect(!model.days[0].blocks.contains { $0.id == "h-16" })
        #expect(model.days[0].header.hours == TimelineFormat.hours(model.days[0].bucket.totalMin))
        // In New York the same instance is 06:30: still out. In UTC it is 10:30: drawn.
        let utc = try TL.model(zone: TL.utc)
        #expect(utc.days[0].blocks.contains { $0.id == "h-16" })
        // Every drawn block starts inside the grid.
        for b in model.days.flatMap(\.blocks) {
            #expect(b.top >= 0 && b.top < TimelineGeometry.timelineHeight, "\(b.id)")
        }
    }

    @Test("placement: geometry, text, state, affordances")
    func placement() throws {
        let model = try TL.model()
        let b = try block(model, "p-59") // OPS: timesheets, Fri 13:30 CDT, 30 min
        #expect(b.dayIndex == 4)
        #expect(b.top == 390)
        #expect(b.height == 30)
        #expect(b.title == "OPS: timesheets")
        #expect(b.meta == "0.5h · ops")
        #expect(b.projectColor == (try TL.meta()).color(of: "ops"))
        #expect(b.state == .snoozed) // ops is snoozed this week
        #expect(b.stripe == .solid && !b.isGoal)
        #expect(b.actions == [.confirm, .skip])
        #expect(b.isDraggable && b.isResizable)
        #expect(b.timeEntryID == 59)
        #expect(b.content == TimelineBlockContent(lines: 1, titleLines: 1, meta: false, chip: false))
        #expect(!b.needsReview) // 13:30 has not started at 07:45
        #expect(try block(model, "p-78").state == .overspent) // pitch is over its cap
        #expect(try block(model, "p-58").state == .onTrack)
    }

    @Test("goal block: dashed stripe, goal state, chip only with four lines")
    func goalBlock() throws {
        let model = try TL.model()
        let chips = try #require(try Golden.zone("UTC")["goalChips"] as? [String])
        let hour = try block(model, "p-73") // 60 min: three lines
        #expect(hour.isGoal && hour.stripe == .dashed)
        #expect(hour.title == "Pumpkin patch season")
        #expect(hour.state == .onTrack)
        #expect(hour.chip == chips[0])
        #expect(!hour.content.chip)
        let festival = try block(model, "p-67") // 180 min
        #expect(festival.content.chip && festival.chip == chips[0])
        #expect(festival.height == 180)
        #expect(festival.meta == "3h · hollow")
    }

    @Test("habit: dotted stripe; PLANNED drags and has done/skip, COMPLETE is dimmed and static")
    func habit() throws {
        let model = try TL.model()
        let planned = try block(model, "h-13") // Saturday farmers market, 08:00, 90 min
        #expect(planned.stripe == .dotted)
        #expect(planned.top == 60 && planned.height == 90)
        #expect(planned.meta == "1.5h · habit")
        #expect(planned.actions == [.completeHabit, .skipHabit])
        #expect(planned.isDraggable && !planned.isResizable)
        #expect(planned.state == .onTrack)
        #expect(planned.opacity == 1)
        #expect(!planned.needsReview) // Saturday is tomorrow
        let done = try block(model, "h-15") // Call Aunt Dot, Tue 18:30, COMPLETE
        #expect(done.isComplete && done.titlePrefix == "✓ ")
        #expect(done.displayTitle == "✓ Call Aunt Dot")
        #expect(done.state == .done)
        #expect(done.actions.isEmpty && !done.isDraggable)
        #expect(done.opacity == TimelineMetrics.completeHabitOpacity)
        #expect(done.height == 30)
    }

    @Test("meeting: double stripe, time range meta, no handles; overdue once it has started")
    func meeting() throws {
        let model = try TL.model()
        let m = try block(model, "m-w3-pitch-final") // Fri 09:00 CDT, 90 min, UNCONFIRMED
        #expect(m.stripe == .double && m.stripeWidth == 4)
        #expect(m.meta == "9:00 AM – 10:30 AM")
        #expect(m.state == .neutral)
        #expect(m.actions.isEmpty && !m.isDraggable && !m.isResizable)
        #expect(m.timeEntryID == 53)
        #expect(!m.needsReview)
        let later = try TL.model(now: TL.now.addingTimeInterval(2 * 3600))
        let overdue = try block(later, "m-w3-pitch-final")
        #expect(overdue.needsReview && overdue.displayTitle == "! Holiday pitch presentation")
        // A meeting with no project has no dot.
        var payload = try TL.payload()
        payload.calendarEvents[2].projectID = nil
        #expect(try block(try TL.model(payload), "m-w3-pitch-final").projectColor == nil)
    }

    @Test("logged time: done state, static")
    func logged() throws {
        let model = try TL.model()
        let l = try block(model, "l-54") // PITCH: final deck, Mon 09:00, 6h
        #expect(l.state == .done && l.stripe == .solid)
        #expect(l.meta == "6h logged")
        #expect(l.top == 120 && l.height == 360)
        #expect(l.actions.isEmpty && !l.isDraggable)
        // A log with no task or goal is named by its notes.
        #expect(try block(model, "l-72").title == "Final deck rewrite after rehearsal")
    }

    @Test("a short block keeps the 20px minimum height")
    func minHeight() throws {
        var payload = try TL.emptyPayload()
        payload.placements = [TL.placement(id: 1, start: "2026-10-14T15:00:00Z", minutes: 10)]
        let b = try block(try TL.model(payload), "p-1")
        #expect(b.height == TimelineMetrics.blockMinHeight)
        #expect(b.content.lines == 1)
        // A habit with no duration falls back to 30 minutes.
        payload.habitInstances = [HabitInstance(
            id: 9, habitID: 1, origin: .generated, scheduledStart: "2026-10-14T16:00:00Z",
            scheduledEnd: "2026-10-14T16:00:00Z", status: .planned, startAt: "2026-10-14T16:00:00Z",
            endAt: "2026-10-14T16:00:00Z", habitTitle: "Stretch", projectID: "wellness", habitDuration: 0
        )]
        #expect(try block(try TL.model(payload), "h-9").height == 30)
    }

    @Test("a block fed by an agent run says so in its meta line")
    func fed() throws {
        let model = try TL.model()
        let fedBlock = try block(model, "p-58") // fed by p-74, state review
        #expect(fedBlock.fed == TimelineAgentLane.FedTag(text: "◆ from agent", tone: .done))
        #expect(fedBlock.meta == "◆ from agent")
        #expect(try block(model, "p-59").fed == nil)
        // The most urgent feeding state wins.
        var payload = try TL.payload()
        var failed = payload.agentLaneItems[1]
        failed.feedsTimeEntryID = 58
        payload.agentLane = payload.agentLaneItems + [failed]
        #expect(try block(try TL.model(payload), "p-58").meta == "▲ agent failed")
    }

    @Test("the agent lane shows only when the week has agent work")
    func lane() throws {
        let model = try TL.model()
        #expect(model.showsAgentLane)
        #expect(model.days[4].lane.map(\.id) == ["p-74", "p-75", "r-2"])
        #expect(model.days[4].lane.map(\.glyph) == ["◆", "○", "▶"])
        #expect(model.days[4].lane[0].top == 0) // 07:00
        #expect(model.days[0].lane.isEmpty)
        #expect(model.days[4].header.hoursHelp == "Your hours")
        #expect(model.days[0].header.agentHours == "")
        let agentMin = model.days[4].bucket.agentMin
        #expect(model.days[4].header.agentHours == TimelineFormat.hours(agentMin))
        #expect(model.days[4].header.agentHoursHelp == "Agent time \(TimelineFormat.hours(agentMin)): never counted as your hours")
        // A feeding run shows its arrow only when 40px tall.
        #expect(!model.days[4].lane[0].showsFeedsArrow) // 30 min
        var payload = try TL.payload()
        payload.agentLane = []
        let human = try TL.model(payload)
        #expect(!human.showsAgentLane)
        #expect(human.days.allSatisfy { $0.lane.isEmpty && $0.header.agentHours == nil && $0.header.hoursHelp == nil })
    }

    @Test("day headers, today and the now-line")
    func todayAndNowLine() throws {
        let model = try TL.model()
        #expect(model.days.map(\.header.label) == [
            "Mon Oct 12", "Tue Oct 13", "Wed Oct 14", "Thu Oct 15", "Fri Oct 16", "Sat Oct 17", "Sun Oct 18",
        ])
        #expect(model.days[4].header.hours == "5h")
        #expect(model.days.map(\.isToday) == [false, false, false, false, true, false, false])
        #expect(model.days[4].nowLineTop == 45) // 07:45
        #expect(model.days.filter { $0.nowLineTop != nil }.count == 1)
        #expect(model.hourLabels.count == 15)
        #expect(model.hourLabels.first == TimelineHourLabel(hour: 7, text: "7a", top: 0))
        #expect(model.hourLabels.last == TimelineHourLabel(hour: 21, text: "9p", top: 840))
    }

    @Test("the now-line shows only inside the visible hours, and only on today (e2e/clock.spec.ts)")
    func nowLineRange() throws {
        func top(_ iso: String) throws -> CGFloat? {
            try TL.model(now: try #require(TL.chicago.date(iso))).days.compactMap(\.nowLineTop).first
        }
        // Tue 2026-10-20 14:20 local is outside the demo week: no today, no line.
        #expect(try top("2026-10-20T19:20:00Z") == nil)
        #expect(try top("2026-10-13T19:20:00Z") == (14 + 20.0 / 60 - 7) * 60)
        #expect(try top("2026-10-13T19:21:00Z") == (14 + 21.0 / 60 - 7) * 60) // one minute later: 1px
        #expect(try top("2026-10-13T11:59:00Z") == nil) // 06:59
        #expect(try top("2026-10-13T12:00:00Z") == 0) // 07:00
        #expect(try top("2026-10-14T02:59:00Z") == 899) // 21:59
        #expect(try top("2026-10-14T03:00:00Z") == nil) // 22:00
        // The today column rolls over at local midnight.
        let before = try TL.model(now: try #require(TL.chicago.date("2026-10-14T04:59:30Z")))
        let after = try TL.model(now: try #require(TL.chicago.date("2026-10-14T05:00:00Z")))
        #expect(before.days.first(where: \.isToday)?.header.label == "Tue Oct 13")
        #expect(after.days.first(where: \.isToday)?.header.label == "Wed Oct 14")
    }

    @Test("deadline markers: unplaced tasks due this week, above the grid")
    func deadlines() throws {
        var payload = try TL.payload()
        payload.tasks[0].due = "2026-10-15" // task 1, luxe, not placed this week
        payload.tasks[19].due = "2026-10-15" // task 20 is placed (entry 58): no marker
        let model = try TL.model(payload)
        #expect(model.deadlines.map(\.id) == ["fd-1"])
        let d = try #require(model.deadlines.first)
        #expect(d.title == "LUXE: brand audit")
        #expect(d.meta == "due Oct 15 · luxe")
        #expect(d.state == .onTrack)
        #expect(d.projectColor == (try TL.meta()).color(of: "luxe"))
        #expect(try TL.model().deadlines.isEmpty)
    }

    @Test("the work view (the default) hides personal blocks; states still come from every envelope")
    func categoryView() throws {
        let work = TimelineModel(
            payload: try TL.payload(), meta: try TL.meta(), weekStart: TL.week, now: TL.now, zone: TL.chicago
        )
        let ids = Set(work.days.flatMap(\.blocks).map(\.id))
        #expect(ids.isSuperset(of: ["p-58", "p-59", "p-78", "m-w3-pitch-final", "l-54"]))
        #expect(ids.isDisjoint(with: ["p-73", "p-67", "p-68", "h-13", "h-14", "h-15"]))
        #expect(work.goalsByID.count == 2) // unfiltered
        let personal = try TL.model(categoryView: "personal")
        #expect(try block(personal, "p-73").state == .onTrack)
        #expect(!personal.days.flatMap(\.blocks).contains { $0.id == "p-58" })
    }

    @Test("stripe state rules: uncapped is neutral, snoozed, underfunded, unknown envelope")
    func states() throws {
        let payload = try TL.payload()
        let lookup = TimelineStateLookup(envelopes: payload.envelopes)
        #expect(lookup.state(.project, "hollow") == .neutral) // on_track with no assignment
        #expect(lookup.state(.project, "luxe") == .onTrack)
        #expect(lookup.state(.project, "ops") == .snoozed)
        #expect(lookup.state(.project, "pitch") == .overspent)
        #expect(lookup.state(.goal, 2) == .underfunded)
        #expect(lookup.state(.project, "nope") == .neutral)
        #expect(lookup.state(.project, String?.none) == .neutral)
        #expect(lookup.placementState(projectID: "pitch", goalID: 2) == .underfunded) // the goal wins
        #expect(lookup.habitState(habitID: 1, complete: true) == .done)
        #expect(lookup.habitState(habitID: 1, complete: false) == .onTrack)
        #expect(TimelineBlockState.allCases.map(\.cssToken) == [
            "--st-neutral", "--st-on_track", "--st-underfunded", "--st-overspent", "--st-snoozed", "--st-done",
        ])
        #expect(TimelineBlockState.onTrack.label == "on track")
    }

    @Test("project meta: palette fallback by position, grey for unknown")
    func projectMeta() throws {
        let meta = TimelineProjectMeta(projects: [
            Project(id: "a", name: "A", prefix: "A", color: "#123456", categoryID: "personal"),
            Project(id: "b", name: "B", prefix: "B", color: nil, categoryID: nil),
            Project(id: "c", name: "C", prefix: "C", color: "", categoryID: ""),
        ])
        #expect(meta.color(of: "a") == "#123456")
        #expect(meta.color(of: "b") == TimelineProjectMeta.palette[1])
        #expect(meta.color(of: "c") == TimelineProjectMeta.palette[2])
        #expect(meta["b"]?.categoryID == "work")
        #expect(meta.color(of: nil) == "#8b949e")
        #expect(meta.color(of: "zzz") == "#8b949e")
        #expect(meta.dragColor(of: "zzz") == "#58a6ff")
        #expect(meta.categoryID(of: "zzz") == "work")
    }

    // MARK: Frames

    @Test("frames: columns, insets, lane, slot, now-line")
    func frames() throws {
        let model = try TL.model()
        let grid = TL.grid(lane: model.showsAgentLane)
        #expect(grid.columnWidth == 100)
        #expect(grid.size == CGSize(width: 744, height: 934))
        #expect(grid.headerFrame(day: 0) == CGRect(x: 44, y: 0, width: 100, height: 34))
        #expect(grid.bodyFrame(day: 6) == CGRect(x: 644, y: 34, width: 100, height: 900))
        // With the lane, a block gives up 30 + 3px on the right.
        let b = try block(model, "p-59")
        #expect(grid.frame(of: b) == CGRect(x: 447, y: 34 + 390, width: 64, height: 30))
        #expect(TL.grid().frame(of: b) == CGRect(x: 447, y: 424, width: 94, height: 30))
        #expect(grid.resizeHandleFrame(of: b) == CGRect(x: 447, y: 446, width: 64, height: 8))
        #expect(grid.laneFrame(day: 4) == CGRect(x: 514, y: 34, width: 30, height: 900))
        #expect(grid.frame(of: model.days[4].lane[0], day: 4) == CGRect(x: 517, y: 34, width: 24, height: 30))
        let slot = TimelineSlotHighlight(dayIndex: 1, startMinutes: 540, durationMinutes: 90)
        #expect(TL.grid().frame(of: slot) == CGRect(x: 146, y: 154, width: 96, height: 90))
        #expect(grid.frame(of: slot) == CGRect(x: 146, y: 154, width: 65, height: 90))
        #expect(grid.nowLineFrame(day: 4, top: 45) == CGRect(x: 444, y: 79, width: 100, height: 1.5))
        #expect(grid.hourLineY(0) == 34 && grid.hourLineY(14) == 874)
    }

    @Test("concurrent blocks are not packed into columns: they share the width and stack in paint order")
    func noColumnPacking() throws {
        var payload = try TL.emptyPayload()
        payload.placements = [
            TL.placement(id: 1, start: "2026-10-14T15:00:00Z", minutes: 60),
            TL.placement(id: 2, start: "2026-10-14T15:30:00Z", minutes: 60),
        ]
        let model = try TL.model(payload)
        let grid = TL.grid()
        let frames = model.days[2].blocks.map { grid.frame(of: $0) }
        #expect(frames.count == 2)
        #expect(frames[0].minX == frames[1].minX && frames[0].width == frames[1].width)
        #expect(frames[0].intersects(frames[1]))
        // The later one in paint order is on top.
        let hit = model.hitTest(TL.point(day: 2, y: 220), grid: grid)
        guard case .block(let top, _) = hit else {
            Issue.record("expected a block, got \(hit)")
            return
        }
        #expect(top.id == "p-2")
    }

    @Test("property: every block frame sits inside its own day column, left of the lane")
    func framesStayInColumn() throws {
        for tz in TimelineGolden.zones {
            let model = try TL.model(zone: TL.zone(tz))
            for width in [400.0, 744.0, 1280.0, 2011.5] {
                let grid = TimelineGrid(width: width, showsAgentLane: model.showsAgentLane)
                for day in model.days {
                    let body = grid.bodyFrame(day: day.index)
                    let lane = grid.laneFrame(day: day.index)
                    for b in day.blocks {
                        let f = grid.frame(of: b)
                        #expect(f.minX >= body.minX && f.maxX <= lane.minX, "\(tz) \(b.id) @\(width)")
                        #expect(f.minY >= body.minY && f.minY < body.maxY)
                        #expect(f.height >= TimelineMetrics.blockMinHeight)
                    }
                    for box in day.lane {
                        let f = grid.frame(of: box, day: day.index)
                        #expect(lane.contains(f), "\(tz) \(box.id) @\(width)")
                    }
                }
            }
        }
    }

    @Test("hit testing: block, resize handle, lane, empty slot, outside")
    func hitTest() throws {
        let model = try TL.model()
        let grid = TL.grid(lane: true)
        guard case .block(let b, let onHandle) = model.hitTest(TL.point(day: 4, y: 395, grid: grid), grid: grid) else {
            Issue.record("expected the 13:30 block")
            return
        }
        #expect(b.id == "p-59" && !onHandle)
        guard case .block(let b2, let onHandle2) = model.hitTest(TL.point(day: 4, y: 417, grid: grid), grid: grid) else {
            Issue.record("expected the resize handle")
            return
        }
        #expect(b2.id == "p-59" && onHandle2)
        // A habit has no resize handle.
        guard case .block(let h, let habitHandle) = model.hitTest(TL.point(day: 5, y: 100, grid: grid), grid: grid) else {
            Issue.record("expected the habit")
            return
        }
        #expect(h.id == "h-13" && !habitHandle)
        #expect(model.hitTest(TL.point(day: 4, y: 500, grid: grid, dx: 85), grid: grid) == .agentLane(dayIndex: 4))
        #expect(model.hitTest(TL.point(day: 3, y: 180, grid: grid), grid: grid) == .empty(dayIndex: 3, startMinutes: 600))
        #expect(model.hitTest(CGPoint(x: 20, y: 300), grid: grid) == .outside) // hour gutter
        #expect(model.hitTest(CGPoint(x: 200, y: 10), grid: grid) == .outside) // day header
        #expect(model.hitTest(CGPoint(x: 200, y: 940), grid: grid) == .outside)
    }
}
