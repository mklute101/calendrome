// Drop -> plan (src/gui/app/components/WeekView.tsx onDrop and friends):
// the exact request per block kind, the optimistic patch, the warning,
// the toast and its undo, and the runner's order (runMutation).

import CoreGraphics
import Foundation
import Testing
@testable import CalendromeKit

/// Records what the runner did, in order, and plays the store's part.
actor StoreLog {
    private(set) var events: [String] = []
    private(set) var toasts: [ToastSpec] = []
    private(set) var payload: WeekPayload
    private let server: WeekPayload

    init(payload: WeekPayload) {
        self.payload = payload
        server = payload
    }

    func patch(_ p: TimelineOptimisticPatch) {
        events.append("applyLocal")
        payload = p.apply(to: payload)
    }

    func show(_ t: ToastSpec) {
        events.append("toast:\(t.kind.rawValue)")
        toasts.append(t)
    }

    func mutating(_ on: Bool) { events.append("mutating:\(on)") }

    /// The stub server never changes: a refetch brings its payload back.
    func refetch() {
        events.append("refetch")
        payload = server
    }

    nonisolated var hooks: TimelineMutationHooks {
        TimelineMutationHooks(
            applyLocal: { await self.patch($0) },
            show: { await self.show($0) },
            setMutating: { await self.mutating($0) },
            refetch: { await self.refetch() }
        )
    }
}

@Suite("Timeline plans")
struct TimelinePlanTests {
    let zone = TL.chicago

    private func buckets() throws -> [DayBucket] { try TL.model().buckets }

    private func placement(_ id: Int) throws -> Placement {
        try #require(try TL.payload().placements.first { $0.timeEntryID == id })
    }

    /// What `request` puts on the wire.
    private func wire(_ request: APICall, answering fixture: String) async throws -> (path: String, body: JSON?) {
        let exchange = try Fixtures.exchange(fixture)
        let transport = try StubTransport(json: exchange.response.body)
        _ = try await request.send(with: makeAPI(transport))
        let sent = try #require(await transport.last)
        #expect(sent.httpMethod == "POST")
        #expect(sent.value(forHTTPHeaderField: "Origin") == nil)
        return (sent.pathAndQuery, try sent.httpBody.map { try JSON(data: $0) })
    }

    // MARK: One request per kind

    @Test("move: sends only the new start; patches start and end; undo restores the old span")
    func move() async throws {
        let p = try placement(59) // OPS: timesheets, Fri 13:30 CDT, 30 min
        let target = TimelineDropTarget(dayIndex: 3, startMinutes: 15 * 60, durationMinutes: 30)
        let plan = try #require(TimelinePlanner.drop(.move(p, meta: try TL.meta()), at: target, days: try buckets(), zone: zone))
        #expect(plan.request == .movePlacement(id: 59, start: "2026-10-15T20:00:00.000Z"))
        #expect(plan.optimistic == .movePlacement(id: 59, start: "2026-10-15T20:00:00.000Z", end: "2026-10-15T20:30:00.000Z"))
        #expect(plan.message == "Moved “OPS: timesheets” to Oct 15 3:00 PM")
        // Thursday 15:00 collides with the agent lane only: no warning.
        #expect(plan.warning == nil)
        let sent = try await wire(plan.request, answering: "move-placement")
        #expect(sent.path == "/api/placements/59/move")
        #expect(sent.body == .object(["start": .string("2026-10-15T20:00:00.000Z")]))
        let response = APICallResult.movedPlacement(
            try JSONDecoder().decode(MovePlacementResult.self, from: try Fixtures.exchange("move-placement").response.body.data)
        )
        #expect(plan.toasts(for: response) == [ToastSpec(
            kind: .info, message: plan.message,
            undo: .movePlacement(id: 59, start: "2026-10-16T18:30:00Z", end: "2026-10-16T19:00:00Z")
        )])
    }

    @Test("resize: keeps the block's own start string and sends start plus the new end (#181)")
    func resize() async throws {
        // Mon 2026-07-13 20:30 CDT, stored 01:30Z on the 14th.
        let p = TL.placement(id: 3, start: "2026-07-14T01:30:00Z", minutes: 45, title: "Evening block")
        var payload = try TL.emptyPayload()
        payload.placements = [p]
        let days = WeekDays.buildDays(payload, weekStart: "2026-07-13", zone: zone)
        let target = TimelineDropTarget(dayIndex: 0, startMinutes: 20 * 60 + 30, durationMinutes: 60)
        let plan = try #require(TimelinePlanner.drop(
            .resize(p, meta: ProjectMeta()), at: target, days: days, zone: zone
        ))
        #expect(plan.request == .movePlacement(id: 3, start: "2026-07-14T01:30:00Z", end: "2026-07-14T02:30:00.000Z"))
        #expect(plan.optimistic == .resizePlacement(id: 3, end: "2026-07-14T02:30:00.000Z", durationMinutes: 60))
        #expect(plan.message == "Resized “Evening block” to 60 min")
        #expect(plan.warning == nil) // a resize never warns
        let sent = try await wire(plan.request, answering: "move-placement")
        #expect(sent.path == "/api/placements/3/move")
        #expect(sent.body == .object([
            "start": .string("2026-07-14T01:30:00Z"), "end": .string("2026-07-14T02:30:00.000Z"),
        ]))
        guard case .movePlacement(_, _, let undoEnd?)? = plan.undoRequest(for: .skippedPlacement(.init(deleted: .init(startAt: "", endAt: "")))) else {
            Issue.record("resize undo should restore the old end")
            return
        }
        #expect(undoEnd == p.endAt)
    }

    @Test("move-habit: sends the start; undo sends the old start only")
    func moveHabit() async throws {
        let payload = try TL.payload()
        let market = try #require(payload.habitInstances.first { $0.id == 13 }) // Sat 08:00, 90 min
        let source = try #require(TimelineDragSource.moveHabit(market, meta: try TL.meta()))
        let target = TimelineDropTarget(dayIndex: 6, startMinutes: 9 * 60, durationMinutes: 90)
        let plan = try #require(TimelinePlanner.drop(source, at: target, days: try buckets(), zone: zone))
        #expect(plan.request == .moveHabitInstance(id: 13, start: "2026-10-18T14:00:00.000Z"))
        #expect(plan.optimistic == .moveHabit(id: 13, start: "2026-10-18T14:00:00.000Z", end: "2026-10-18T15:30:00.000Z"))
        #expect(plan.message == "Moved “Saturday farmers market” to Oct 18 9:00 AM")
        #expect(plan.undo == .request(.moveHabitInstance(id: 13, start: "2026-10-17T13:00:00Z")))
        let sent = try await wire(plan.request, answering: "move-habit-instance")
        #expect(sent.path == "/api/habit-instances/13/move")
        #expect(sent.body == .object(["start": .string("2026-10-18T14:00:00.000Z")]))
        // Dropped on its own slot: it does not collide with itself.
        let same = TimelineDropTarget(dayIndex: 5, startMinutes: 8 * 60, durationMinutes: 30)
        #expect(TimelinePlanner.drop(source, at: same, days: try buckets(), zone: zone)?.warning == nil)
    }

    @Test("place a task: start only, no optimistic patch, undo unplaces it, the note is a second toast")
    func placeTask() async throws {
        let task = TL.task(id: 21, title: "OPS: timesheets", minutes: 30, project: "ops")
        let target = TimelineDropTarget(dayIndex: 2, startMinutes: 15 * 60 + 15, durationMinutes: 30)
        let plan = try #require(TimelinePlanner.drop(.place(task, meta: try TL.meta()), at: target, days: try buckets(), zone: zone))
        #expect(plan.request == .placeTask(taskID: 21, start: "2026-10-14T20:15:00.000Z"))
        #expect(plan.optimistic == nil)
        #expect(plan.message == "Placed “OPS: timesheets” on Oct 14 3:15 PM")
        let sent = try await wire(plan.request, answering: "place-task-outside-window")
        #expect(sent.path == "/api/placements")
        #expect(sent.body == .object(["task_id": .number(21), "start": .string("2026-10-14T20:15:00.000Z")]))
        let result = try JSONDecoder().decode(
            PlaceTaskResult.self, from: try Fixtures.exchange("place-task-outside-window").response.body.data
        )
        let toasts = plan.toasts(for: .placedTask(result))
        #expect(toasts.first == ToastSpec(kind: .info, message: plan.message, undo: .unplaceTask(id: 21)))
        let note = try #require(result.note)
        #expect(toasts.dropFirst() == [ToastSpec(kind: .info, message: note)])
    }

    @Test("place a goal block: sends the ghost's duration; undo skips the created entry")
    func placeGoal() async throws {
        let pie = try #require(try TL.payload().goals.first { $0.id == 2 })
        let target = TimelineDropTarget(dayIndex: 6, startMinutes: 15 * 60, durationMinutes: 45)
        let plan = try #require(TimelinePlanner.drop(.placeGoal(pie, meta: try TL.meta()), at: target, days: try buckets(), zone: zone))
        #expect(plan.request == .placeGoalBlock(goalID: 2, start: "2026-10-18T20:00:00.000Z", durationMinutes: 45))
        #expect(plan.message == "Placed “Learn the Hollow Inn pie” on Oct 18 3:00 PM")
        let sent = try await wire(plan.request, answering: "place-goal-block")
        #expect(sent.path == "/api/goal-blocks")
        #expect(sent.body == .object([
            "goal_id": .number(2), "start": .string("2026-10-18T20:00:00.000Z"), "duration_minutes": .number(45),
        ]))
        let result = try JSONDecoder().decode(
            PlaceBlockResult.self, from: try Fixtures.exchange("place-goal-block").response.body.data
        )
        #expect(plan.toasts(for: .placedBlock(result)).first?.undo == .skipPlacement(id: result.entry.id))
    }

    @Test("place a habit instance: undo unplaces the created instance")
    func placeHabit() async throws {
        let run = try #require(try TL.payload().habitScores.first { $0.habitID == 3 })
        let target = TimelineDropTarget(dayIndex: 6, startMinutes: 7 * 60, durationMinutes: 30)
        let plan = try #require(TimelinePlanner.drop(.placeHabit(run, meta: try TL.meta()), at: target, days: try buckets(), zone: zone))
        #expect(plan.request == .placeHabitInstance(habitID: 3, start: "2026-10-18T12:00:00.000Z"))
        #expect(plan.message == "Placed “Morning run” on Oct 18 7:00 AM")
        let sent = try await wire(plan.request, answering: "place-habit-instance")
        #expect(sent.path == "/api/habit-instances")
        #expect(sent.body == .object(["habit_id": .number(3), "start": .string("2026-10-18T12:00:00.000Z")]))
        let result = try JSONDecoder().decode(
            PlaceHabitInstanceResult.self, from: try Fixtures.exchange("place-habit-instance").response.body.data
        )
        #expect(plan.toasts(for: .placedHabit(result)).first?.undo == .unplaceHabitInstance(id: result.instance.id))
    }

    @Test("place a task-less block from a rail row: project and goal")
    func placeBlock() async throws {
        let payload = try TL.payload()
        var goals: [Int: Goal] = [:]
        for g in payload.goals { goals[g.id] = g }
        let luxe = try #require(payload.envelopes.first { $0.envelopeType == .project && $0.envelopeID == "luxe" })
        let source = try #require(TimelineDragSource.placeBlock(luxe, goalsByID: goals, meta: try TL.meta()))
        let target = TimelineDropTarget(dayIndex: 0, startMinutes: 16 * 60, durationMinutes: source.durationMinutes)
        let plan = try #require(TimelinePlanner.drop(source, at: target, days: try buckets(), zone: zone))
        #expect(plan.request == .placeBlock(
            envelopeType: .project, envelopeID: "luxe", start: "2026-10-12T21:00:00.000Z", durationMinutes: 60
        ))
        #expect(plan.message == "Placed a \(luxe.title) block on Oct 12 4:00 PM")
        let sent = try await wire(plan.request, answering: "place-block-project")
        #expect(sent.path == "/api/blocks")
        #expect(sent.body == .object([
            "envelope_type": .string("project"), "envelope_id": .string("luxe"),
            "start": .string("2026-10-12T21:00:00.000Z"), "duration_minutes": .number(60),
        ]))
        // The recorded exchange has the same keys the plan sends.
        let recorded = try #require(try Fixtures.exchange("place-block-project").request.body)
        if case .object(let want) = recorded, case .object(let got)? = sent.body {
            #expect(Set(want.keys) == Set(got.keys))
        } else {
            Issue.record("bodies should be objects")
        }
        let pumpkin = try #require(payload.envelopes.first { $0.envelopeType == .goal && $0.envelopeID == "1" })
        let goalSource = try #require(TimelineDragSource.placeBlock(pumpkin, goalsByID: goals, meta: try TL.meta()))
        let goalPlan = try #require(TimelinePlanner.drop(
            goalSource, at: TimelineDropTarget(dayIndex: 0, startMinutes: 420, durationMinutes: 180),
            days: try buckets(), zone: zone
        ))
        #expect(goalPlan.request == .placeBlock(
            envelopeType: .goal, envelopeID: "1", start: "2026-10-12T12:00:00.000Z", durationMinutes: 180
        ))
        #expect(goalPlan.undo == .skipCreatedEntry)
    }

    @Test("block actions: confirm, skip, habit done and skip")
    func actions() async throws {
        let model = try TL.model()
        func block(_ id: String) throws -> TimelineBlock {
            try #require(model.days.flatMap(\.blocks).first { $0.id == id })
        }
        let confirm = try #require(TimelinePlanner.action(.confirm, on: try block("p-59")))
        #expect(confirm.request == .confirmPlacement(id: 59))
        #expect(confirm.message == "Confirmed “OPS: timesheets”")
        #expect(confirm.undo == .none && confirm.optimistic == nil && confirm.warning == nil)
        let confirmSent = try await wire(confirm.request, answering: "confirm-placement")
        #expect(confirmSent.path == "/api/placements/59/confirm")
        #expect(confirmSent.body == .object([:]))

        let skip = try #require(TimelinePlanner.action(.skip, on: try block("p-59")))
        #expect(skip.request == .skipPlacement(id: 59))
        #expect(skip.message == "Skipped “OPS: timesheets”")
        let skipSent = try await wire(skip.request, answering: "skip-placement")
        #expect(skipSent.path == "/api/placements/59/skip" && skipSent.body == nil)
        // Undo re-places the task at the span the server deleted.
        let deleted = try JSONDecoder().decode(
            SkipPlacementResult.self, from: try Fixtures.exchange("skip-placement").response.body.data
        )
        #expect(skip.toasts(for: .skippedPlacement(deleted)).first?.undo == .placeTask(
            taskID: 21, start: "2026-10-16T19:30:00Z", end: "2026-10-16T20:15:00Z"
        ))
        // A goal block has no task to re-place: no undo.
        let goalSkip = try #require(TimelinePlanner.action(.skip, on: try block("p-73")))
        let noTask = SkipPlacementResult(deleted: DeletedPlacement(taskID: nil, startAt: "a", endAt: "b"))
        #expect(goalSkip.message == "Skipped “Pumpkin patch season”")
        #expect(goalSkip.toasts(for: .skippedPlacement(noTask)).first?.undo == nil)

        let done = try #require(TimelinePlanner.action(.completeHabit, on: try block("h-13")))
        #expect(done.request == .completeHabitInstance(id: 13))
        #expect(done.message == "Done “Saturday farmers market”")
        #expect(done.undo == .request(.reopenHabitInstance(id: 13)))
        #expect(try await wire(done.request, answering: "complete-habit-instance").path == "/api/habit-instances/13/complete")
        let skipHabit = try #require(TimelinePlanner.action(.skipHabit, on: try block("h-13")))
        #expect(skipHabit.request == .skipHabitInstance(id: 13))
        #expect(skipHabit.message == "Skipped “Saturday farmers market”")
        #expect(skipHabit.undo == .request(.reopenHabitInstance(id: 13)))
        #expect(try await wire(skipHabit.request, answering: "skip-habit-instance").path == "/api/habit-instances/13/skip")

        // Actions a block does not carry plan nothing.
        #expect(TimelinePlanner.action(.confirm, on: try block("h-13")) == nil)
        #expect(TimelinePlanner.action(.completeHabit, on: try block("p-59")) == nil)
        #expect(TimelinePlanner.action(.skip, on: try block("m-w3-pitch-final")) == nil)
        // Every action a block offers has a plan.
        for b in model.days.flatMap(\.blocks) {
            for a in b.actions { #expect(TimelinePlanner.action(a, on: b) != nil, "\(b.id) \(a)") }
        }
        // Undo routes.
        #expect(try await wire(.reopenHabitInstance(id: 13), answering: "reopen-habit-instance").path == "/api/habit-instances/13/reopen")
        #expect(try await wire(.unplaceTask(id: 21), answering: "unplace-task").path == "/api/tasks/21/unplace")
        #expect(try await wire(.unplaceHabitInstance(id: 37), answering: "unplace-habit-instance").path == "/api/habit-instances/37/unplace")
    }

    // MARK: Overlap warning

    @Test("an overlap is mentioned, never refused; the moving block ignores itself")
    func overlapWarning() throws {
        let p = try placement(59)
        let meta = try TL.meta()
        // Onto the 09:00 meeting.
        let clash = TimelineDropTarget(dayIndex: 4, startMinutes: 9 * 60 + 30, durationMinutes: 30)
        let plan = try #require(TimelinePlanner.drop(.move(p, meta: meta), at: clash, days: try buckets(), zone: zone))
        #expect(plan.warning == ToastSpec(kind: .warn, message: "Overlaps “Holiday pitch presentation” — placed anyway"))
        #expect(plan.request == .movePlacement(id: 59, start: "2026-10-16T14:30:00.000Z"))
        // 15 minutes later still overlaps its own old slot only: no warning.
        let nudge = TimelineDropTarget(dayIndex: 4, startMinutes: 13 * 60 + 45, durationMinutes: 15)
        #expect(TimelinePlanner.drop(.move(p, meta: meta), at: nudge, days: try buckets(), zone: zone)?.warning == nil)
        // A panel drop onto that slot does warn.
        let task = TL.task()
        let onto = TimelineDropTarget(dayIndex: 4, startMinutes: 13 * 60 + 30, durationMinutes: 60)
        #expect(TimelinePlanner.drop(.place(task, meta: meta), at: onto, days: try buckets(), zone: zone)?.warning?.message
            == "Overlaps “OPS: timesheets” — placed anyway")
        // The work view does not warn about a personal block it is not showing.
        let work = try TL.model(view: CategoryView(rawValue: "work")).buckets
        let evening = TimelineDropTarget(dayIndex: 4, startMinutes: 16 * 60 + 30, durationMinutes: 30)
        #expect(TimelinePlanner.drop(.place(task, meta: meta), at: evening, days: work, zone: zone)?.warning == nil)
        #expect(TimelinePlanner.drop(.place(task, meta: meta), at: evening, days: try buckets(), zone: zone)?.warning != nil)
    }

    @Test("a target day outside the rendered week plans nothing")
    func badTarget() throws {
        let p = try placement(59)
        let target = TimelineDropTarget(dayIndex: 7, startMinutes: 600, durationMinutes: 30)
        #expect(TimelinePlanner.drop(.move(p, meta: try TL.meta()), at: target, days: try buckets(), zone: zone) == nil)
    }

    // MARK: Picker (e2e/place.spec.ts, e2e/picker.spec.ts)

    @Test("clicking an empty slot anchors the picker at the snapped slot; a pick places there")
    func picker() throws {
        let model = try TL.model()
        let grid = TL.grid(lane: true)
        // 180px down in Thursday's column: 10:00.
        let click = TL.point(day: 3, y: 180, grid: grid)
        let anchor = try #require(TimelinePicker.anchor(at: click, model: model, grid: grid))
        #expect(anchor.dayIndex == 3 && anchor.startMinutes == 600)
        #expect(anchor.dayLabel == "Oct 15" && anchor.timeLabel == "10:00 AM")
        #expect(anchor.point == click)
        // 127px snaps to 09:00 (e2e/picker.spec.ts opens at 120).
        #expect(TimelinePicker.anchor(at: TL.point(day: 3, y: 127, grid: grid), model: model, grid: grid)?.startMinutes == 540)

        // No picker on a block, on the lane, off the body, or mid-drag.
        #expect(TimelinePicker.anchor(at: TL.point(day: 4, y: 395, grid: grid), model: model, grid: grid) == nil)
        #expect(TimelinePicker.anchor(at: TL.point(day: 3, y: 180, grid: grid, dx: 85), model: model, grid: grid) == nil)
        #expect(TimelinePicker.anchor(at: CGPoint(x: 10, y: 200), model: model, grid: grid) == nil)
        #expect(TimelinePicker.anchor(at: click, model: model, grid: grid, isDragging: true) == nil)

        // The slot preview follows the highlighted row's duration (#177).
        #expect(TimelinePicker.slotHighlight(anchor: anchor, highlightedDuration: nil) == nil)
        #expect(TimelinePicker.slotHighlight(anchor: nil, highlightedDuration: 90) == nil)
        let slot = try #require(TimelinePicker.slotHighlight(anchor: anchor, highlightedDuration: 90))
        #expect(slot.top == 180 && slot.height == 90)

        let task = TL.task(id: 21, title: "Zeta migration plan", minutes: 90)
        let pie = try #require(try TL.payload().goals.first { $0.id == 2 })
        let run = try #require(try TL.payload().habitScores.first { $0.habitID == 3 })
        #expect(PickerRow.Item.task(task).durationMinutes == 90)
        #expect(PickerRow.Item.goal(pie).durationMinutes == 45)
        #expect(PickerRow.Item.habit(run).durationMinutes == 30)
        #expect(PickerRow.Item.project(BlockProject(projectID: "luxe", name: "Aurelia Luxe")).durationMinutes == 60)

        let days = model.buckets
        #expect(TimelinePlanner.pick(.task(task), at: anchor, days: days, zone: zone)?.request
            == .placeTask(taskID: 21, start: "2026-10-15T15:00:00.000Z"))
        #expect(TimelinePlanner.pick(.goal(pie), at: anchor, days: days, zone: zone)?.request
            == .placeGoalBlock(goalID: 2, start: "2026-10-15T15:00:00.000Z", durationMinutes: 45))
        #expect(TimelinePlanner.pick(.habit(run), at: anchor, days: days, zone: zone)?.request
            == .placeHabitInstance(habitID: 3, start: "2026-10-15T15:00:00.000Z"))
        let block = try #require(TimelinePlanner.pick(.project(BlockProject(projectID: "luxe", name: "Aurelia Luxe")), at: anchor, days: days, zone: zone))
        #expect(block.request == .placeBlock(envelopeType: .project, envelopeID: "luxe", start: "2026-10-15T15:00:00.000Z", durationMinutes: 60))
        #expect(block.message == "Placed a Aurelia Luxe block on Oct 15 10:00 AM")
        // A pick and a drop at the same slot plan the same thing.
        let dropped = TimelinePlanner.drop(.place(task, meta: try TL.meta()), at: anchor.target(durationMinutes: 90), days: days, zone: zone)
        #expect(TimelinePlanner.pick(.task(task), at: anchor, days: days, zone: zone) == dropped)
    }

    // MARK: Optimistic overlay and the runner

    @Test("the optimistic patch touches one row and nothing else")
    func optimisticPatch() throws {
        let payload = try TL.payload()
        let moved = TimelineOptimisticPatch.movePlacement(id: 59, start: "S", end: "E").apply(to: payload)
        let i = try #require(payload.placements.firstIndex { $0.timeEntryID == 59 })
        #expect(moved.placements[i].startAt == "S" && moved.placements[i].endAt == "E")
        #expect(moved.placements[i].durationMinutes == payload.placements[i].durationMinutes)
        var back = moved
        back.placements[i] = payload.placements[i]
        #expect(back == payload)
        let resized = TimelineOptimisticPatch.resizePlacement(id: 59, end: "E", durationMinutes: 75).apply(to: payload)
        #expect(resized.placements[i].startAt == payload.placements[i].startAt)
        #expect(resized.placements[i].endAt == "E" && resized.placements[i].durationMinutes == 75)
        let habit = TimelineOptimisticPatch.moveHabit(id: 13, start: "S", end: "E").apply(to: payload)
        let h = try #require(payload.habitInstances.firstIndex { $0.id == 13 })
        #expect(habit.habitInstances[h].startAt == "S" && habit.habitInstances[h].endAt == "E")
        #expect(habit.habitInstances[h].scheduledStart == payload.habitInstances[h].scheduledStart) // the slot never moves
        #expect(habit.placements == payload.placements)
        #expect(TimelineOptimisticPatch.movePlacement(id: 999_999, start: "S", end: "E").apply(to: payload) == payload)
    }

    @Test("runner, success: patch, warn, mutating on, toast, mutating off, refetch")
    func runnerSuccess() async throws {
        let p = try placement(59)
        let clash = TimelineDropTarget(dayIndex: 4, startMinutes: 9 * 60 + 30, durationMinutes: 30)
        let plan = try #require(TimelinePlanner.drop(.move(p, meta: try TL.meta()), at: clash, days: try buckets(), zone: zone))
        let transport = try StubTransport(json: try Fixtures.exchange("move-placement").response.body)
        let store = StoreLog(payload: try TL.payload())
        let response = await TimelineMutation.run(plan, api: makeAPI(transport), hooks: store.hooks)
        #expect(response != nil)
        #expect(await store.events == ["applyLocal", "toast:warn", "mutating:true", "toast:info", "mutating:false", "refetch"])
        #expect(await store.toasts.last?.message == "Moved “OPS: timesheets” to Oct 16 9:30 AM")
        #expect(await store.toasts.last?.undo == .movePlacement(id: 59, start: p.startAt, end: p.endAt))
        #expect(await transport.requests.count == 1)
    }

    @Test("runner, refused: the error toast carries the server's message and the refetch rolls the patch back")
    func runnerRollback() async throws {
        let p = try placement(59)
        let target = TimelineDropTarget(dayIndex: 1, startMinutes: 480, durationMinutes: 30)
        let plan = try #require(TimelinePlanner.drop(.move(p, meta: try TL.meta()), at: target, days: try buckets(), zone: zone))
        let refused = try Fixtures.exchange("error-move-confirmed")
        let transport = try StubTransport(status: refused.response.status, json: refused.response.body)
        let original = try TL.payload()
        let store = StoreLog(payload: original)
        let response = await TimelineMutation.run(plan, api: makeAPI(transport), hooks: store.hooks)
        #expect(response == nil)
        #expect(await store.events == ["applyLocal", "mutating:true", "toast:error", "mutating:false", "refetch"])
        let message = try #require(refused.response.body["error"]?.string)
        #expect(await store.toasts == [ToastSpec(kind: .error, message: message)])
        // Server truth wins: the block is back where it was.
        #expect(await store.payload == original)
    }

    @Test("runner: the patch is visible while the request is in flight")
    func optimisticWhileInFlight() async throws {
        let p = try placement(59)
        let target = TimelineDropTarget(dayIndex: 1, startMinutes: 600, durationMinutes: 30)
        let plan = try #require(TimelinePlanner.drop(.move(p, meta: try TL.meta()), at: target, days: try buckets(), zone: zone))
        let store = StoreLog(payload: try TL.payload())
        let seen = Seen()
        let body = try Fixtures.exchange("move-placement").response.body.data
        let transport = StubTransport { _ in HTTPResponse(status: 200, body: body) }
        var hooks = store.hooks
        hooks.setMutating = { on in
            if on { await seen.set(await store.payload) }
            await store.mutating(on)
        }
        await TimelineMutation.run(plan, api: makeAPI(transport), hooks: hooks)
        let during = try #require(await seen.payload)
        let block = try #require(
            try TL.model(during).days.flatMap(\.blocks).first { $0.id == "p-59" }
        )
        #expect(block.dayIndex == 1 && block.top == 180)
    }

    @Test("undo: send, then refetch; a failed undo throws and does not refetch")
    func undo() async throws {
        let ok = try StubTransport(json: try Fixtures.exchange("unplace-task").response.body)
        let store = StoreLog(payload: try TL.payload())
        try await TimelineMutation.undo(.unplaceTask(id: 21), api: makeAPI(ok)) { await store.refetch() }
        #expect(await ok.last?.pathAndQuery == "/api/tasks/21/unplace")
        #expect(await store.events == ["refetch"])
        let refused = try Fixtures.exchange("error-skip-not-found")
        let bad = try StubTransport(status: refused.response.status, json: refused.response.body)
        await #expect(throws: CalendromeAPIError.self) {
            try await TimelineMutation.undo(.skipPlacement(id: 1), api: makeAPI(bad)) { await store.refetch() }
        }
        #expect(await store.events == ["refetch"])
    }

    // MARK: Property: the preview is what gets committed

    @Test("property: for any drag, the request and the optimistic block land exactly where the ghost showed", arguments: TimelineGolden.zones)
    func previewEqualsCommit(tz: String) throws {
        let zone = TL.zone(tz)
        var rng = SeededRNG(77)
        let payload = try TL.payload()
        let meta = try TL.meta()
        let model = try TL.model(zone: zone)
        let grid = TimelineGrid(width: 1100, showsAgentLane: model.showsAgentLane)
        let blocks = model.days.flatMap(\.blocks).filter(\.isDraggable)
        #expect(!blocks.isEmpty)
        var drops = 0
        for i in 0..<600 {
            let block = blocks[i % blocks.count]
            let resize = block.isResizable && i % 3 == 0
            let source = try #require(TimelineDragSource.block(block, onResizeHandle: resize, meta: meta))
            let frame = grid.frame(of: block)
            let down = CGPoint(x: frame.midX, y: resize ? frame.maxY - 3 : frame.minY + min(5, frame.height / 2))
            var session = TimelineDragSession(source: source, at: down, grid: grid, zone: zone)
            let to = CGPoint(
                x: .random(in: grid.gutterWidth...grid.width, using: &rng),
                y: .random(in: grid.bodyTop...(grid.bodyTop + 880), using: &rng)
            )
            session.move(to: to, grid: grid)
            guard case .drop(let src, let target) = session.end(), let ghost = session.ghost,
                  let ghostBlock = TimelineGhostBlock(ghost) else { continue }
            let plan = try #require(TimelinePlanner.drop(src, at: target, days: model.buckets, zone: zone))
            let patch = try #require(plan.optimistic)
            drops += 1

            // The request's start is the ghost's slot, as an instant.
            let date = model.days[ghost.dayIndex].date
            switch plan.request {
            case .movePlacement(let id, let start, let end):
                #expect("p-\(id)" == block.id)
                if resize {
                    #expect(end != nil)
                    let endISO = try #require(end)
                    let s = try #require(zone.date(start)), e = try #require(zone.date(endISO))
                    #expect(Int(e.timeIntervalSince(s) / 60) == ghost.durationMinutes)
                } else {
                    #expect(end == nil)
                    #expect(zone.localDay(start) == date && zone.minutesOfDay(start) == ghost.startMinutes)
                }
            case .moveHabitInstance(let id, let start):
                #expect("h-\(id)" == block.id)
                #expect(zone.localDay(start) == date && zone.minutesOfDay(start) == ghost.startMinutes)
            default:
                Issue.record("unexpected request \(plan.request)")
            }

            // The patched week draws the block in the ghost's frame.
            let after = TimelineModel(
                payload: patch.apply(to: payload), meta: meta, weekStart: TL.week, view: CategoryView(rawValue: "all"),
                now: TL.now, zone: zone
            )
            let moved = try #require(after.days.flatMap(\.blocks).first { $0.id == block.id }, "\(tz) \(block.id) vanished")
            #expect(grid.frame(of: moved) == grid.frame(of: ghostBlock), "\(tz) \(block.id) -> day \(ghost.dayIndex) \(ghost.startMinutes)+\(ghost.durationMinutes)")
            #expect(moved.dayIndex == ghost.dayIndex)
        }
        #expect(drops > 300)
    }
}

actor Seen {
    private(set) var payload: WeekPayload?
    func set(_ p: WeekPayload) { payload = p }
}
