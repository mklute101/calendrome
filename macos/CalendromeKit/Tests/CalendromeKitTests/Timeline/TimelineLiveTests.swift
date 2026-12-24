// Opt-in end-to-end: fixture week -> layout -> simulated drag -> request,
// replayed against a SANDBOX server, then the refetched week is laid out
// again and compared with the preview. Runs only when
// CALENDROME_TIMELINE_LIVE_URL names a sandbox on the demo database with
// its clock pinned into the demo week, e.g.
//
//   CALENDROME_TIMELINE_LIVE_URL=http://127.0.0.1:3843 swift test --filter TimelineLiveTests
//
// Port 3737 (the real server) is always refused. Every test undoes its
// own writes through the toast's undo request.

import CoreGraphics
import Foundation
import Testing
@testable import CalendromeKit

enum TimelineLive {
    static let url = ProcessInfo.processInfo.environment["CALENDROME_TIMELINE_LIVE_URL"].flatMap(URL.init(string:))
    static let enabled = url != nil

    static func api() throws -> CalendromeAPI {
        let url = try #require(url)
        try #require(url.port != CalendromeAPI.defaultPort, "refusing port 3737: point CALENDROME_TIMELINE_LIVE_URL at a sandbox")
        return CalendromeAPI(baseURL: url)
    }
}

/// The store's part against a live server: holds the week, refetches it.
actor LiveStore {
    let api: CalendromeAPI
    private(set) var payload: WeekPayload
    private(set) var toasts: [TimelineToast] = []
    private(set) var refetches = 0
    private(set) var duringFlight: WeekPayload?

    init(api: CalendromeAPI) async throws {
        self.api = api
        payload = try await api.fetchWeek(start: TL.week)
    }

    func refetch() async {
        refetches += 1
        if let fresh = try? await api.fetchWeek(start: TL.week) { payload = fresh }
    }

    func patch(_ p: TimelineOptimisticPatch) { payload = p.apply(to: payload) }
    func show(_ t: TimelineToast) { toasts.append(t) }
    func mutating(_ on: Bool) { if on { duringFlight = payload } }

    nonisolated var hooks: TimelineMutationHooks {
        TimelineMutationHooks(
            applyLocal: { await self.patch($0) },
            show: { await self.show($0) },
            setMutating: { await self.mutating($0) },
            refetch: { await self.refetch() }
        )
    }

    /// Runs a plan and returns its success toast (nil when refused).
    func run(_ plan: TimelinePlan) async -> TimelineToast? {
        let before = toasts.count
        let response = await TimelineMutation.run(plan, api: api, hooks: hooks)
        return response == nil ? nil : toasts[before...].first { $0.kind == .info }
    }

    func undo(_ toast: TimelineToast?) async throws {
        let request = try #require(toast?.undo, "the toast has no undo")
        try await TimelineMutation.undo(request, api: api) { await self.refetch() }
    }
}

@Suite("Timeline live sandbox", .enabled(if: TimelineLive.enabled), .serialized)
struct TimelineLiveTests {
    let zone = TL.chicago
    let grid = TimelineGrid(width: 744, showsAgentLane: false)

    private func model(_ payload: WeekPayload, meta: TimelineProjectMeta) -> TimelineModel {
        TimelineModel(payload: payload, meta: meta, weekStart: TL.week, categoryView: "all", now: TL.now, zone: zone)
    }

    private func block(_ model: TimelineModel, _ id: String) throws -> TimelineBlock {
        try #require(model.days.flatMap(\.blocks).first { $0.id == id }, "no block \(id)")
    }

    /// Presses on `block`, drags by (`days` columns, `dy` px), releases.
    private func drag(
        _ block: TimelineBlock, resize: Bool = false, days: Int = 0, dy: CGFloat, meta: TimelineProjectMeta
    ) throws -> (TimelineDragSource, TimelineDropTarget, TimelineGhostBlock) {
        let source = try #require(TimelineDragSource.block(block, onResizeHandle: resize, meta: meta))
        let f = grid.frame(of: block)
        let down = CGPoint(x: f.midX, y: resize ? f.maxY - 4 : f.minY + 8)
        var session = TimelineDragSession(source: source, at: down, grid: grid, zone: zone)
        let to = CGPoint(x: down.x + CGFloat(days) * grid.columnWidth, y: down.y + dy)
        session.move(to: CGPoint(x: (down.x + to.x) / 2, y: (down.y + to.y) / 2), grid: grid)
        session.move(to: to, grid: grid)
        guard case .drop(let src, let target) = session.end() else {
            throw CalendromeAPIError.invalidRequest("the drag did not end in a drop")
        }
        let ghost = try #require(session.ghost.flatMap(TimelineGhostBlock.init))
        return (src, target, ghost)
    }

    @Test("fixture week -> layout -> drag -> request -> sandbox accepts -> refetched week matches the preview")
    func fixtureDragReplayed() async throws {
        let api = try TimelineLive.api()
        let meta = TimelineProjectMeta(projects: try await api.fetchProjects())
        // The recorded fixture is the input; the sandbox must hold the same block.
        let fixture = try TL.payload()
        let live = try await api.fetchWeek(start: TL.week)
        let recorded = try #require(fixture.placements.first { $0.timeEntryID == 59 })
        try #require(live.placements.first { $0.timeEntryID == 59 } == recorded, "the sandbox is not the demo week")

        let before = model(fixture, meta: try TL.meta())
        let origin = try block(before, "p-59") // OPS: timesheets, Fri 13:30 CDT, 30 min
        // 120px down: two hours later (e2e/drag.spec.ts).
        let (source, target, ghost) = try drag(origin, dy: 120, meta: try TL.meta())
        #expect(target == TimelineDropTarget(dayIndex: 4, startMinutes: 15 * 60 + 30, durationMinutes: 30))
        let plan = try #require(TimelinePlanner.drop(source, at: target, days: before.buckets, zone: zone))
        #expect(plan.request == .movePlacement(id: 59, start: "2026-10-16T20:30:00.000Z"))

        // The optimistic week already shows the block in the ghost's frame.
        let optimistic = model(try #require(plan.optimistic).apply(to: fixture), meta: try TL.meta())
        #expect(grid.frame(of: try block(optimistic, "p-59")) == grid.frame(of: ghost))

        // The server accepts the request and stores the canonical instant.
        let response = try await plan.request.send(api)
        guard case .movedPlacement(let result) = response else {
            Issue.record("unexpected response \(response)")
            return
        }
        #expect(result.placement.startAt == "2026-10-16T20:30:00Z")
        #expect(result.placement.endAt == "2026-10-16T21:00:00Z") // the duration was kept

        // Refetched and laid out again: same frame as the preview.
        let after = try await api.fetchWeek(start: TL.week)
        let moved = try block(model(after, meta: meta), "p-59")
        #expect(grid.frame(of: moved) == grid.frame(of: ghost))
        #expect(moved.dayIndex == ghost.dayIndex && moved.top == ghost.top && moved.height == ghost.height)

        // Undo through the toast's request puts it back.
        let undo = try #require(plan.toasts(for: response).first?.undo)
        #expect(undo == .movePlacement(id: 59, start: recorded.startAt, end: recorded.endAt))
        _ = try await undo.send(api)
        let restored = try await api.fetchWeek(start: TL.week)
        #expect(restored.placements.first { $0.timeEntryID == 59 } == recorded)
    }

    @Test("resize, habit move and cross-day move through the runner: refetch equals preview, undo restores")
    func runnerFlows() async throws {
        let api = try TimelineLive.api()
        let meta = TimelineProjectMeta(projects: try await api.fetchProjects())
        let store = try await LiveStore(api: api)
        let original = await store.payload
        // Task 20's placement: entry 58 on a fresh demo copy, a new id
        // once an earlier run skipped and re-placed it.
        let luxeID = try #require(original.placements.first { $0.taskID == 20 }).timeEntryID
        let luxe = "p-\(luxeID)"

        // Resize it (Fri 12:00, 90 min) by 30px: 120 min.
        var m = model(original, meta: meta)
        var (source, target, ghost) = try drag(try block(m, luxe), resize: true, dy: 30, meta: meta)
        #expect(target.durationMinutes == 120)
        var plan = try #require(TimelinePlanner.drop(source, at: target, days: m.buckets, zone: zone))
        var toast = await store.run(plan)
        #expect(toast?.message == "Resized “LUXE: handoff notes” to 120 min")
        // In flight, the store already showed the patched block.
        let during = try #require(await store.duringFlight)
        #expect(grid.frame(of: try block(model(during, meta: meta), luxe)) == grid.frame(of: ghost))
        m = model(await store.payload, meta: meta)
        #expect(grid.frame(of: try block(m, luxe)) == grid.frame(of: ghost))
        let resized = try #require(await store.payload.placements.first { $0.timeEntryID == luxeID })
        #expect(resized.startAt == "2026-10-16T17:00:00Z" && resized.endAt == "2026-10-16T19:00:00Z")
        #expect(resized.durationMinutes == 120)
        try await store.undo(toast)
        #expect(await store.payload.placements == original.placements)

        // Move it to Wednesday, 45px up (11:15).
        m = model(await store.payload, meta: meta)
        (source, target, ghost) = try drag(try block(m, luxe), days: -2, dy: -45, meta: meta)
        #expect(target == TimelineDropTarget(dayIndex: 2, startMinutes: 11 * 60 + 15, durationMinutes: 90))
        plan = try #require(TimelinePlanner.drop(source, at: target, days: m.buckets, zone: zone))
        toast = await store.run(plan)
        #expect(toast?.message == "Moved “LUXE: handoff notes” to Oct 14 11:15 AM")
        m = model(await store.payload, meta: meta)
        #expect(grid.frame(of: try block(m, luxe)) == grid.frame(of: ghost))
        #expect(m.days[2].blocks.contains { $0.id == luxe })
        try await store.undo(toast)
        #expect(await store.payload.placements == original.placements)

        // Slide the Saturday 17:30 call (habit instance 14) to Sunday 16:00.
        m = model(await store.payload, meta: meta)
        (source, target, ghost) = try drag(try block(m, "h-14"), days: 1, dy: -90, meta: meta)
        #expect(target == TimelineDropTarget(dayIndex: 6, startMinutes: 16 * 60, durationMinutes: 30))
        plan = try #require(TimelinePlanner.drop(source, at: target, days: m.buckets, zone: zone))
        #expect(plan.request == .moveHabitInstance(id: 14, start: "2026-10-18T21:00:00.000Z"))
        toast = await store.run(plan)
        #expect(toast?.message == "Moved “Call Aunt Dot” to Oct 18 4:00 PM")
        m = model(await store.payload, meta: meta)
        #expect(grid.frame(of: try block(m, "h-14")) == grid.frame(of: ghost))
        try await store.undo(toast)
        #expect(await store.payload.habitInstances == original.habitInstances)
        #expect(await store.toasts.allSatisfy { $0.kind != .error })
    }

    @Test("panel drags place a goal block, a project block and a task where the ghost showed; undo removes them")
    func panelFlows() async throws {
        let api = try TimelineLive.api()
        let meta = TimelineProjectMeta(projects: try await api.fetchProjects())
        let store = try await LiveStore(api: api)
        let original = await store.payload
        var m = model(original, meta: meta)

        func dragIn(_ source: TimelineDragSource, day: Int, y: CGFloat) throws -> (TimelineDropTarget, TimelineGhostBlock) {
            var session = TimelineDragSession(source: source, at: CGPoint(x: 900, y: 300), grid: grid, zone: zone)
            session.move(to: CGPoint(x: 700, y: 300), grid: grid)
            session.move(to: CGPoint(x: grid.dayX(day) + 50, y: grid.bodyTop + y), grid: grid)
            guard case .drop(_, let target) = session.end() else {
                throw CalendromeAPIError.invalidRequest("the panel drag did not drop")
            }
            return (target, try #require(session.ghost.flatMap(TimelineGhostBlock.init)))
        }
        /// The one placement the week gained.
        func added(_ payload: WeekPayload, since: WeekPayload) throws -> Placement {
            let old = Set(since.placements.map(\.timeEntryID))
            let new = payload.placements.filter { !old.contains($0.timeEntryID) }
            #expect(new.count == 1)
            return try #require(new.first)
        }

        // A goal row: the pie goal's 45 min chunk, Wed 15:10 -> 15:15.
        let pie = try #require(original.goals.first { $0.id == 2 })
        var (target, ghost) = try dragIn(.placeGoal(pie, meta: meta), day: 2, y: 490)
        #expect(target == TimelineDropTarget(dayIndex: 2, startMinutes: 15 * 60 + 15, durationMinutes: 45))
        var plan = try #require(TimelinePlanner.drop(.placeGoal(pie, meta: meta), at: target, days: m.buckets, zone: zone))
        var toast = await store.run(plan)
        #expect(toast?.message == "Placed “Learn the Hollow Inn pie” on Oct 14 3:15 PM")
        var created = try added(await store.payload, since: original)
        #expect(created.goalID == 2 && created.durationMinutes == 45)
        m = model(await store.payload, meta: meta)
        #expect(grid.frame(of: try block(m, "p-\(created.timeEntryID)")) == grid.frame(of: ghost))
        #expect(toast?.undo == .skipPlacement(id: created.timeEntryID))
        try await store.undo(toast)
        #expect(await store.payload.placements == original.placements)

        // A project rail row: a 60 min task-less block, Mon 16:00.
        let luxe = try #require(original.envelopes.first { $0.envelopeType == .project && $0.envelopeID == "luxe" })
        let rail = try #require(TimelineDragSource.placeBlock(luxe, goalsByID: m.goalsByID, meta: meta))
        (target, ghost) = try dragIn(rail, day: 0, y: 540)
        plan = try #require(TimelinePlanner.drop(rail, at: target, days: m.buckets, zone: zone))
        toast = await store.run(plan)
        created = try added(await store.payload, since: original)
        #expect(created.taskID == nil && created.goalID == nil && created.projectID == "luxe")
        m = model(await store.payload, meta: meta)
        let railBlock = try block(m, "p-\(created.timeEntryID)")
        #expect(grid.frame(of: railBlock) == grid.frame(of: ghost))
        try await store.undo(toast)
        #expect(await store.payload.placements == original.placements)

        // A habit row over its weekly target: the server refuses, the
        // runner toasts the server's message, the week is unchanged.
        let run = try #require(original.habitScores.first { $0.remaining == 0 })
        (target, _) = try dragIn(.placeHabit(run, meta: meta), day: 3, y: 400)
        plan = try #require(TimelinePlanner.drop(.placeHabit(run, meta: meta), at: target, days: m.buckets, zone: zone))
        let refused = await store.run(plan)
        #expect(refused == nil)
        let error = try #require(await store.toasts.last)
        #expect(error.kind == .error && !error.message.isEmpty)
        #expect(await store.payload.habitInstances == original.habitInstances)

        // Skip task 20's block, drag the task back in later that day, then restore.
        m = model(await store.payload, meta: meta)
        let handoff = try #require(original.placements.first { $0.taskID == 20 })
        let skip = try #require(TimelinePlanner.action(.skip, on: try block(m, "p-\(handoff.timeEntryID)")))
        let skipped = await store.run(skip)
        #expect(skipped?.message == "Skipped “LUXE: handoff notes”")
        #expect(skipped?.undo == .placeTask(taskID: 20, start: "2026-10-16T17:00:00Z", end: "2026-10-16T18:30:00Z"))
        #expect(await !store.payload.placements.contains { $0.taskID == 20 })
        let afterSkip = await store.payload
        let task = try #require(try await api.fetchTasks().tasks.first { $0.id == 20 })
        #expect(task.status == .new) // the skip left it unplaced
        m = model(afterSkip, meta: meta)
        (target, ghost) = try dragIn(.place(task, meta: meta), day: 4, y: 510)
        #expect(target == TimelineDropTarget(dayIndex: 4, startMinutes: 15 * 60 + 30, durationMinutes: 90))
        plan = try #require(TimelinePlanner.drop(.place(task, meta: meta), at: target, days: m.buckets, zone: zone))
        // 15:30-17:00 runs into the 16:30 goal block: mentioned, not refused.
        #expect(plan.warning?.message == "Overlaps “placement” — placed anyway")
        toast = await store.run(plan)
        #expect(toast?.message == "Placed “LUXE: handoff notes” on Oct 16 3:30 PM")
        created = try added(await store.payload, since: afterSkip)
        #expect(created.taskID == 20 && created.durationMinutes == 90)
        m = model(await store.payload, meta: meta)
        #expect(grid.frame(of: try block(m, "p-\(created.timeEntryID)")) == grid.frame(of: ghost))
        // Undo the place (unplace), then undo the skip (re-place at the old span).
        try await store.undo(toast)
        #expect(await store.payload.placements == afterSkip.placements)
        try await store.undo(skipped)
        let restored = try #require(await store.payload.placements.first { $0.taskID == 20 })
        #expect(restored.startAt == "2026-10-16T17:00:00Z" && restored.endAt == "2026-10-16T18:30:00Z")
    }
}
