// The drag state machine (src/gui/app/hooks/useTimelineDrag.ts), with the
// gestures from e2e/drag.spec.ts, e2e/resize.spec.ts and e2e/place.spec.ts
// replayed as pointer positions.

import CoreGraphics
import Foundation
import Testing
@testable import CalendromeKit

@Suite("Timeline drag")
struct TimelineDragTests {
    let grid = TL.grid()
    let meta = TimelineProjectMeta(projects: [Project(id: "acme", name: "Acme", prefix: "ACME", color: "#58a6ff")])

    /// Wed 2026-10-14 09:00 Chicago, 60 min: the block e2e/drag.spec.ts seeds.
    private var wedNine: Placement {
        TL.placement(id: 7, start: "2026-10-14T14:00:00Z", minutes: 60, title: "Drag me")
    }

    /// Moves the pointer and requires a ghost. (`#require` cannot wrap a mutating call.)
    private func go(_ s: inout TimelineDragSession, _ point: CGPoint) throws -> TimelineDragGhost {
        let ghost = s.move(to: point, grid: grid)
        return try #require(ghost)
    }

    private func session(_ source: TimelineDragSource, at point: CGPoint) -> TimelineDragSession {
        TimelineDragSession(source: source, at: point, grid: grid, zone: TL.chicago)
    }

    // MARK: e2e/drag.spec.ts

    @Test("dragging a placement 120px down moves it two hours")
    func moveTwoHours() throws {
        // Grab 8px below the block's top edge.
        var s = session(.move(wedNine, meta: meta), at: TL.point(day: 2, y: 120 + 8))
        #expect(s.grabOffsetY == 8)
        // Two moves so the threshold trips and the ghost tracks.
        s.move(to: TL.point(day: 2, y: 120 + 68), grid: grid)
        let ghost = try go(&s, TL.point(day: 2, y: 120 + 128))
        #expect(ghost == TimelineDragGhost(
            kind: .move, dayIndex: 2, startMinutes: 660, durationMinutes: 60,
            label: "Drag me", color: "#58a6ff", valid: true
        ))
        #expect(s.end() == .drop(s.source, TimelineDropTarget(dayIndex: 2, startMinutes: 660, durationMinutes: 60)))
        #expect(s.end().swallowsClick)
    }

    @Test("the ghost snaps to 15 minutes and tracks the day under the pointer")
    func snapsAndChangesDay() throws {
        var s = session(.move(wedNine, meta: meta), at: TL.point(day: 2, y: 150))
        // Grabbed 30px into the block. 37px down is 09:37: snaps to 09:30.
        let a = try go(&s, TL.point(day: 4, y: 150 + 37))
        #expect(a.dayIndex == 4 && a.startMinutes == 9 * 60 + 30)
        let b = try go(&s, TL.point(day: 0, y: 150 - 53))
        #expect(b.dayIndex == 0 && b.startMinutes == 8 * 60) // 08:07 snaps to 08:00
        #expect(b.durationMinutes == 60)
    }

    // MARK: Threshold, cancel, off-grid

    @Test("under 4px on both axes stays a click")
    func threshold() {
        var s = session(.move(wedNine, meta: meta), at: TL.point(day: 2, y: 150))
        let under = s.move(to: TL.point(day: 2, y: 153, dx: 23), grid: grid)
        #expect(under == nil)
        #expect(!s.passedThreshold && !s.isDragging)
        #expect(s.end() == .click)
        #expect(!s.end().swallowsClick)
        #expect(s.cancel() == .click)
        // Exactly 4px trips it, on either axis.
        let tripped = s.move(to: TL.point(day: 2, y: 150, dx: 24), grid: grid)
        #expect(tripped != nil)
        #expect(s.passedThreshold && s.isDragging)
        // Once past, moving back inside the threshold still drags.
        let back = s.move(to: TL.point(day: 2, y: 150), grid: grid)
        #expect(back != nil)
    }

    @Test("Escape cancels a valid drag: no drop, and the click is swallowed")
    func escape() throws {
        var s = session(.move(wedNine, meta: meta), at: TL.point(day: 2, y: 150))
        let ghost = try go(&s, TL.point(day: 3, y: 300))
        #expect(ghost.valid)
        #expect(s.cancel() == .cancelled)
        #expect(s.cancel().swallowsClick)
    }

    @Test("released off the grid: the ghost is invalid and nothing drops")
    func offGrid() throws {
        var s = session(.move(wedNine, meta: meta), at: TL.point(day: 2, y: 150))
        // Over the hour gutter.
        let gutter = try go(&s, CGPoint(x: 20, y: grid.bodyTop + 300))
        #expect(!gutter.valid && gutter.dayIndex == 0)
        #expect(TimelineGhostBlock(gutter) == nil)
        #expect(s.end() == .cancelled)
        // Past the right edge.
        let right = try go(&s, CGPoint(x: 800, y: grid.bodyTop + 300))
        #expect(!right.valid && right.dayIndex == 6)
        // The right edge itself still counts (x <= colWidth * 7).
        #expect(try go(&s, CGPoint(x: 744, y: grid.bodyTop + 300)).valid)
        // More than 20px above the body is out; 19px above is in, at 07:00.
        #expect(try go(&s, TL.point(day: 2, y: -20)).valid == false)
        let above = try go(&s, TL.point(day: 2, y: -19))
        #expect(above.valid && above.startMinutes == 420)
        // Below the body there is no limit: the start pins to 21:45.
        let below = try go(&s, TL.point(day: 2, y: 5000))
        #expect(below.valid && below.startMinutes == 21 * 60 + 45)
    }

    @Test("a moved block keeps its length past 10 PM; its start stops at 21:45")
    func moveKeepsDuration() throws {
        var s = session(.move(wedNine, meta: meta), at: TL.point(day: 2, y: 120))
        let ghost = try go(&s, TL.point(day: 2, y: 899))
        #expect(ghost.startMinutes == 1305)
        #expect(ghost.durationMinutes == 60)
        #expect(TimelineGhostBlock(ghost)?.height == 60)
    }

    // MARK: e2e/resize.spec.ts

    @Test("resizing a 20:30 local block by 15px makes it 60 min, on the same day")
    func resizeEvening() throws {
        // Mon 2026-07-13 20:30 CDT is 01:30Z on Tue 2026-07-14.
        let p = TL.placement(id: 3, start: "2026-07-14T01:30:00Z", minutes: 45, title: "Evening block")
        let bottom: CGFloat = (20.5 - 7) * 60 + 45
        var s = session(.resize(p, meta: meta), at: TL.point(day: 0, y: bottom - 4))
        s.move(to: TL.point(day: 0, y: bottom - 4 + 8), grid: grid)
        let ghost = try go(&s, TL.point(day: 0, y: bottom - 4 + 15))
        #expect(ghost.kind == .resize)
        #expect(ghost.dayIndex == 0) // the block's own local day, not its UTC date's
        #expect(ghost.startMinutes == 20 * 60 + 30)
        #expect(ghost.durationMinutes == 60)
        #expect(ghost.valid)
    }

    @Test("resize: never under 15 minutes, cut at 10 PM, and the day never follows the pointer")
    func resizeLimits() throws {
        var s = session(.resize(wedNine, meta: meta), at: TL.point(day: 2, y: 176))
        let tiny = try go(&s, TL.point(day: 2, y: 0))
        #expect(tiny.durationMinutes == 15 && tiny.startMinutes == 540)
        let long = try go(&s, TL.point(day: 2, y: 2000))
        #expect(long.durationMinutes == 22 * 60 - 540) // cut at 22:00
        let other = try go(&s, TL.point(day: 5, y: 300))
        #expect(other.dayIndex == 2) // still Wednesday
        #expect(other.durationMinutes == 180) // 12:00 - 09:00
        #expect(other.startMinutes == 540)
    }

    // MARK: e2e/place.spec.ts

    @Test("a task row dragged in from the panel lands snapped, at the task's own length")
    func placeTask() throws {
        let task = TL.task(id: 21, title: "Place me", minutes: 60)
        // The pointer starts outside the grid: on the panel.
        var s = session(.place(task, meta: meta), at: CGPoint(x: 900, y: 400))
        #expect(s.grabOffsetY == 0)
        s.move(to: TL.point(day: 3, y: 100, dx: 50), grid: grid)
        let ghost = try go(&s, TL.point(day: 3, y: 150, dx: 50))
        #expect(ghost.kind == .place && ghost.dayIndex == 3)
        #expect(ghost.startMinutes == 570) // 09:30: the pointer's own y, no grab offset
        #expect(ghost.startMinutes % 15 == 0)
        #expect(ghost.durationMinutes == 60)
        #expect(ghost.label == "Place me")
        // Still over the panel: no drop.
        var over = session(.place(task, meta: meta), at: CGPoint(x: 900, y: 400))
        over.move(to: CGPoint(x: 880, y: 420), grid: grid)
        #expect(over.end() == .cancelled)
    }

    @Test("panel and rail sources: lengths, labels, colours, and what is refused")
    func sources() throws {
        let payload = try TL.payload()
        let meta = try TL.meta()
        let pie = try #require(payload.goals.first { $0.id == 2 }) // min chunk 45
        #expect(TimelineDragSource.placeGoal(pie, meta: meta).durationMinutes == 45)
        var open = pie
        open.minChunkMinutes = nil
        #expect(TimelineDragSource.placeGoal(open, meta: meta).durationMinutes == 60)
        let run = try #require(payload.habitScores.first { $0.habitID == 3 })
        let habit = TimelineDragSource.placeHabit(run, meta: meta)
        #expect(habit.kind == .placeHabit && habit.durationMinutes == 30 && habit.label == "Morning run")
        #expect(habit.color == meta.color(of: "wellness") && habit.isFromPanel)

        var goals: [Int: Goal] = [:]
        for g in payload.goals { goals[g.id] = g }
        func row(_ type: EnvelopeType, _ id: String) throws -> BudgetEnvelope {
            try #require(payload.envelopes.first { $0.envelopeType == type && $0.envelopeID == id })
        }
        let project = try #require(TimelineDragSource.placeBlock(try row(.project, "luxe"), goalsByID: goals, meta: meta))
        #expect(project.kind == .placeBlock && project.durationMinutes == 60)
        #expect(project.label == (try row(.project, "luxe")).title)
        let goal = try #require(TimelineDragSource.placeBlock(try row(.goal, "1"), goalsByID: goals, meta: meta))
        #expect(goal.durationMinutes == 180) // the goal's minimum chunk
        #expect(TimelineDragSource.placeBlock(try row(.habit, "1"), goalsByID: goals, meta: meta) == nil)

        // Unknown project: the panel's fallback blue; a block's is grey.
        let stray = TL.task(project: "zzz")
        #expect(TimelineDragSource.place(stray, meta: meta).color == "#58a6ff")
        #expect(TimelineDragSource.move(TL.placement(start: "2026-10-14T14:00:00Z", minutes: 30, project: "zzz"), meta: meta).color == "#8b949e")
    }

    @Test("what a block lets you drag: placements move and resize, PLANNED habits move, the rest nothing")
    func draggability() throws {
        let model = try TL.model()
        let meta = try TL.meta()
        for b in model.days.flatMap(\.blocks) {
            let body = TimelineDragSource.block(b, onResizeHandle: false, meta: meta)
            let edge = TimelineDragSource.block(b, onResizeHandle: true, meta: meta)
            #expect((body != nil) == b.isDraggable, "\(b.id) body")
            switch b.source {
            case .placement:
                #expect(body?.kind == .move && edge?.kind == .resize)
                #expect(body?.color == b.projectColor)
            case .habit(let hi):
                #expect(body?.kind == (hi.status == .planned ? .moveHabit : nil))
                #expect(edge?.kind != .resize) // no resize kind for habits
                #expect(!b.isResizable)
            case .meeting, .log:
                #expect(body == nil && edge == nil)
            }
        }
        #expect(model.days.flatMap(\.blocks).contains { $0.kind == .habit && !$0.isDraggable })
    }

    @Test("a habit instance slides to any day of its week, keeping its length")
    func moveHabit() throws {
        let payload = try TL.payload()
        let market = try #require(payload.habitInstances.first { $0.id == 13 }) // Sat 08:00, 90 min
        let source = try #require(TimelineDragSource.moveHabit(market, meta: try TL.meta()))
        var s = session(source, at: TL.point(day: 5, y: 60 + 10))
        let ghost = try go(&s, TL.point(day: 1, y: 300 + 10))
        #expect(ghost.kind == .moveHabit && ghost.dayIndex == 1)
        #expect(ghost.startMinutes == 12 * 60 && ghost.durationMinutes == 90)
        #expect(ghost.label == "Saturday farmers market")
        let done = try #require(payload.habitInstances.first { $0.status == .complete })
        #expect(TimelineDragSource.moveHabit(done, meta: try TL.meta()) == nil)
    }

    @Test("the dragged block dims once the ghost shows, and only that block")
    func dragOrigin() throws {
        let payload = try TL.payload()
        let p = try #require(payload.placements.first { $0.timeEntryID == 67 })
        let model = try TL.model(dragOrigin: .move(p, meta: try TL.meta()))
        let dimmed = model.days.flatMap(\.blocks).filter(\.isDragOrigin)
        // 67, 68 and 73 share a title; only the dragged one dims.
        #expect(dimmed.map(\.id) == ["p-67"])
        #expect(dimmed.first?.opacity == TimelineMetrics.dragOriginOpacity)
        let habit = try #require(payload.habitInstances.first { $0.id == 14 })
        let moving = try TL.model(dragOrigin: TimelineDragSource.moveHabit(habit, meta: try TL.meta()))
        #expect(moving.days.flatMap(\.blocks).filter(\.isDragOrigin).map(\.id) == ["h-14"])
        #expect(try TL.model().days.flatMap(\.blocks).allSatisfy { !$0.isDragOrigin })
    }

    @Test("the ghost block: position, minimum height, time label")
    func ghostBlock() throws {
        let ghost = TimelineDragGhost(
            kind: .place, dayIndex: 3, startMinutes: 555, durationMinutes: 10, label: "Quick", color: "#3fb950", valid: true
        )
        let block = try #require(TimelineGhostBlock(ghost))
        #expect(block.top == 135 && block.height == 20)
        #expect(block.meta == "9:15a · 10m")
        #expect(block.state == .onTrack)
        #expect(grid.frame(of: block) == CGRect(x: 347, y: 169, width: 94, height: 20))
    }

    // MARK: Properties

    @Test("property: every ghost is snapped, inside the visible day, and on a real column")
    func ghostInvariants() throws {
        var rng = SeededRNG(1024)
        let payload = try TL.payload()
        let meta = try TL.meta()
        let sources: [TimelineDragSource] = [
            .move(payload.placements[0], meta: meta),
            .resize(payload.placements[1], meta: meta),
            .place(payload.tasks[0], meta: meta),
            .placeGoal(payload.goals[0], meta: meta),
            .placeHabit(payload.habitScores[0], meta: meta),
            try #require(TimelineDragSource.moveHabit(payload.habitInstances[4], meta: meta)),
        ]
        for i in 0..<3000 {
            let source = sources[i % sources.count]
            let grid = TimelineGrid(width: CGFloat.random(in: 300...2400, using: &rng), showsAgentLane: i % 2 == 0)
            var s = TimelineDragSession(
                source: source,
                at: CGPoint(x: .random(in: -100...2500, using: &rng), y: .random(in: -100...1100, using: &rng)),
                grid: grid, zone: TL.chicago
            )
            let to = CGPoint(x: .random(in: -100...2500, using: &rng), y: .random(in: -100...1100, using: &rng))
            guard let g = s.move(to: to, grid: grid) else {
                #expect(s.end() == .click)
                continue
            }
            #expect((0...6).contains(g.dayIndex))
            #expect(g.durationMinutes >= 15)
            if source.kind == .resize {
                #expect(g.startMinutes == TL.chicago.minutesOfDay(payload.placements[1].startAt))
                #expect(g.durationMinutes % 15 == 0)
                #expect(g.startMinutes + g.durationMinutes <= 22 * 60)
            } else {
                #expect(g.startMinutes % 15 == 0)
                #expect((420...1305).contains(g.startMinutes))
                #expect(g.durationMinutes == source.durationMinutes)
                // The ghost's top is within half a snap step of where the
                // block would sit if it followed the pointer exactly.
                let wanted = to.y - grid.bodyTop - s.grabOffsetY
                if wanted >= 0, wanted <= 885 {
                    #expect(abs(TimelineGeometry.minutesToOffset(g.startMinutes) - wanted) <= 7.5)
                }
            }
            let inX = to.x >= grid.gutterWidth && to.x <= grid.width
            #expect(g.valid == (inX && to.y - grid.bodyTop > -20))
            switch s.end() {
            case .drop(let src, let target):
                #expect(g.valid && src == source && target == g.target)
            case .cancelled:
                #expect(!g.valid)
            case .click:
                Issue.record("a drag past the threshold ended as a click")
            }
        }
    }
}
