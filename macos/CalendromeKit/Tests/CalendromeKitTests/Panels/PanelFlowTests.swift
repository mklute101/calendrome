// The write flows: what each view-model action sends and which toasts it
// shows. Requests are checked against the recorded exchanges (the server
// accepted exactly these); toasts are driven by the recorded responses.

import Foundation
import Testing
@testable import CalendromeKit

/// Captures what an APICall puts on the wire when sent through the typed client.
enum Wire {
    struct Sent: Equatable {
        var method: String
        var path: String
        var body: JSON?
        var hasOrigin: Bool
        var contentType: String?
    }

    static func describe(_ request: URLRequest) throws -> Sent {
        Sent(
            method: request.httpMethod ?? "",
            path: request.pathAndQuery,
            body: try request.httpBody.map { try JSON(data: $0) },
            hasOrigin: request.value(forHTTPHeaderField: "Origin") != nil,
            contentType: request.value(forHTTPHeaderField: "content-type")
        )
    }

    /// Sends `call` against a stub that answers with `response`, returning the request and the result.
    static func send(_ call: APICall, response: JSON) async throws -> (Sent, APICallResult) {
        let transport = try StubTransport(json: response)
        let result = try await call.send(with: makeAPI(transport))
        let request = try #require(await transport.last)
        return (try describe(request), result)
    }
}

@Suite("Panel flows against the recorded exchanges")
struct PanelFlowTests {
    let meta: ProjectMeta
    let week: WeekPayload
    let tasks: [TaskItem]
    let weekStart = "2026-10-12"

    init() throws {
        meta = ProjectMeta(projects: try Fixtures.decode([Project].self, get: "projects"))
        week = try Fixtures.decode(WeekPayload.self, get: "week")
        tasks = try Fixtures.decode(TasksPayload.self, get: "tasks").tasks
    }

    func envelope(_ type: EnvelopeType, _ id: String) throws -> BudgetEnvelope {
        try #require(week.envelopes.first { $0.envelopeType == type && $0.envelopeID == id })
    }

    func task(_ id: Int) throws -> TaskItem {
        try #require(tasks.first { $0.id == id })
    }

    /// The mutation's call is exactly the recorded request, both as described
    /// (`method` / `path` / `body()`) and as sent; returns the toasts the
    /// recorded response produces.
    func replay(_ mutation: Mutation, _ exchangeName: String, sourceLocation: SourceLocation = #_sourceLocation) async throws -> [ToastSpec] {
        let exchange = try Fixtures.exchange(exchangeName)
        let (sent, result) = try await Wire.send(mutation.call, response: exchange.response.body)
        #expect(sent.method == exchange.request.method, sourceLocation: sourceLocation)
        #expect(sent.path == exchange.request.path, sourceLocation: sourceLocation)
        #expect(sent.body == exchange.request.body, "\(exchangeName): sent \(sent.body?.description ?? "no body"), recorded \(exchange.request.body?.description ?? "no body")", sourceLocation: sourceLocation)
        #expect(!sent.hasOrigin, sourceLocation: sourceLocation)
        #expect(sent.contentType == "application/json", sourceLocation: sourceLocation)
        // The description and the wire agree.
        let described = try Wire.describe(try mutation.call.urlRequest(using: makeAPI(try StubTransport(json: .null))))
        #expect(described == sent, sourceLocation: sourceLocation)
        return mutation.toasts(result)
    }

    // MARK: tasks

    @Test("complete a task: the toast offers undo back to the prior status")
    func completeTask() async throws {
        let t = try task(11)
        #expect(t.status == .scheduled)
        let toasts = try await replay(TaskFlows.complete(t), "complete-task")
        #expect(toasts == [.info("Completed “LUXE: brand guidelines draft”", undo: .reopenTask(id: 11, status: .scheduled))])
        // The undo is the recorded reopen.
        let undo = try #require(toasts[0].undo)
        _ = try await replay(Mutation(call: undo, toast: nil), "reopen-task")
    }

    @Test("complete: a NEW task reopens to NEW, an IN_PROGRESS one to IN_PROGRESS")
    func reopenTarget() {
        #expect(TaskFlows.complete(Make.task(1, "a", .new)).toasts(.weekLock(WeekLockResult(alreadyLocked: true))).first?.undo == .reopenTask(id: 1, status: .new))
        #expect(TaskFlows.complete(Make.task(1, "a", .inProgress)).toasts(.weekLock(WeekLockResult(alreadyLocked: true))).first?.undo == .reopenTask(id: 1, status: .inProgress))
        #expect(TaskFlows.complete(Make.task(1, "a", .unknown("BLOCKED"))).toasts(.weekLock(WeekLockResult(alreadyLocked: true))).first?.undo == .reopenTask(id: 1, status: .new))
    }

    @Test("snooze a task until a day, and clear it: undo restores the previous date")
    func snoozeTask() async throws {
        let t = try task(11)
        let toasts = try await replay(TaskFlows.snooze(t, until: "2026-10-20"), "snooze-task")
        #expect(toasts == [.info("Snoozed “LUXE: brand guidelines draft” until 2026-10-20", undo: .snoozeTask(id: 11, until: nil))])
        var snoozed = t
        snoozed.snoozeUntil = "2026-10-20"
        let cleared = try await replay(TaskFlows.snooze(snoozed, until: nil), "snooze-task-clear")
        #expect(cleared == [.info("Cleared snooze on “LUXE: brand guidelines draft”", undo: .snoozeTask(id: 11, until: "2026-10-20"))])
    }

    @Test("unplace a task: undo re-places it at the slot the server reports")
    func unplaceTask() async throws {
        let t = try task(21)
        let exchange = try Fixtures.exchange("unplace-task")
        let was = try #require(try exchange.response.body.decode(UnplaceTaskResult.self).was)
        let toasts = try await replay(TaskFlows.unplace(t), "unplace-task")
        #expect(toasts == [.info("Unplaced “OPS: timesheets”", undo: .placeTask(taskID: 21, start: was.startAt, end: was.endAt))])
        // With no prior slot in the response there is nothing to undo.
        let bare = TaskFlows.unplace(t).toasts(.unplacedTask(UnplaceTaskResult(task: t, was: nil)))
        #expect(bare == [.info("Unplaced “OPS: timesheets”")])
    }

    @Test("row actions map to their mutations")
    func rowActions() throws {
        let scheduled = TaskRowModel(task: try task(11), meta: meta)
        #expect(scheduled.actions == [.complete, .snooze, .unplace])
        #expect(!scheduled.isPlaceable)
        #expect(TaskFlows.mutation(for: .complete, task: scheduled.task)?.call == .completeTask(id: 11))
        #expect(TaskFlows.mutation(for: .unplace, task: scheduled.task)?.call == .unplaceTask(id: 11))
        #expect(TaskFlows.mutation(for: .snooze, task: scheduled.task) == nil)
        let inProgress = TaskRowModel(task: try task(22), meta: meta, canDrag: true)
        #expect(inProgress.actions == [.complete, .snooze, .place])
        #expect(inProgress.isDraggable)
        #expect(TaskRowModel(task: try task(22), meta: meta, hasActions: false).actions.isEmpty)
    }

    // MARK: habit instances and placements

    func instance(_ id: Int) throws -> HabitInstance {
        try #require(week.habitInstances.first { $0.id == id })
    }

    @Test("complete and skip a habit instance: both undo through reopen")
    func habitInstances() async throws {
        let done = try await replay(TimelinePlanner.completeHabit(try instance(14)).mutation, "complete-habit-instance")
        #expect(done == [.info("Done “Call Aunt Dot”", undo: .reopenHabitInstance(id: 14))])
        _ = try await replay(Mutation(call: try #require(done[0].undo), toast: nil), "reopen-habit-instance")
        let skipped = try await replay(TimelinePlanner.skipHabit(try instance(17)).mutation, "skip-habit-instance")
        #expect(skipped == [.info("Skipped “Morning run”", undo: .reopenHabitInstance(id: 17))])
    }

    @Test("skip a placement: undo re-places the task at the deleted span; confirm has no undo")
    func placements() async throws {
        let p = Placement(timeEntryID: 79, taskID: 21, startAt: "2026-10-16T19:30:00Z", endAt: "2026-10-16T20:15:00Z", status: .unconfirmed, durationMinutes: 45, taskTitle: "OPS: timesheets", projectID: "ops")
        let skipped = try await replay(TimelinePlanner.skip(p).mutation, "skip-placement")
        #expect(skipped == [.info("Skipped “OPS: timesheets”", undo: .placeTask(taskID: 21, start: "2026-10-16T19:30:00Z", end: "2026-10-16T20:15:00Z"))])
        // A task-less block has nothing to re-place.
        let block = Placement(timeEntryID: 5, startAt: "2026-10-16T19:30:00Z", endAt: "2026-10-16T20:15:00Z", status: .unconfirmed, durationMinutes: 45, notes: "Deep work")
        let none = TimelinePlanner.skip(block).mutation.toasts(.skippedPlacement(SkipPlacementResult(deleted: DeletedPlacement(taskID: nil, startAt: "a", endAt: "b"))))
        #expect(none == [.info("Skipped “Deep work”")])
        // api.ts confirms with an empty object from the block action.
        let confirm = TimelinePlanner.confirm(p).mutation
        #expect(confirm.call == .confirmPlacement(id: 79))
        let confirmBody = try #require(try confirm.call.body())
        #expect(try JSON(data: confirmBody) == .object([:]))
        #expect(confirm.call.path == "/api/placements/79/confirm")
    }

    // MARK: placing

    @Test("place from the picker: a task, a goal block, a habit instance, a project block")
    func place() async throws {
        let zone = try #require(TimeZone(identifier: "America/New_York"))
        let slot = PlaceSlot(day: "2026-10-16", startISO: "2026-10-16T18:30:00Z", zone: ViewerZone(zone))
        #expect(slot.dayLabel == "Oct 16")
        #expect(slot.timeLabel == "2:30 PM")

        // The SPA lets the server derive the end from the task's duration.
        let placeTask = PlaceFlows.place(task: try task(21), at: slot)
        #expect(placeTask.call == .placeTask(taskID: 21, start: "2026-10-16T18:30:00Z", end: nil))
        let recorded = try Fixtures.exchange("place-task")
        let (sent, result) = try await Wire.send(placeTask.call, response: recorded.response.body)
        #expect(sent.path == recorded.request.path)
        #expect(sent.body == .object(["task_id": .number(21), "start": .string("2026-10-16T18:30:00Z")]))
        #expect(placeTask.toasts(result) == [.info("Placed “OPS: timesheets” on Oct 16 2:30 PM", undo: .unplaceTask(id: 21))])

        // Outside the category window the server adds a note: a second, informational toast.
        let outside = try Fixtures.exchange("place-task-outside-window")
        let note = try #require(try outside.response.body.decode(PlaceTaskResult.self).note)
        let (_, noted) = try await Wire.send(placeTask.call, response: outside.response.body)
        #expect(placeTask.toasts(noted).map(\.message) == ["Placed “OPS: timesheets” on Oct 16 2:30 PM", note])

        let goal = try #require(week.goals.first { $0.id == 2 })
        let goalSlot = PlaceSlot(day: "2026-10-18", startISO: "2026-10-18T20:00:00Z", zone: ViewerZone(zone))
        let placedGoal = try await replay(PlaceFlows.place(goal: goal, at: goalSlot), "place-goal-block")
        #expect(placedGoal.first == .info("Placed “Learn the Hollow Inn pie” on Oct 18 4:00 PM", undo: .skipPlacement(id: 83)))

        let habit = try #require(week.habitScores.first { $0.habitID == 3 })
        let habitSlot = PlaceSlot(day: "2026-10-17", startISO: "2026-10-17T11:00:00Z", zone: ViewerZone(zone))
        let placedHabit = try await replay(PlaceFlows.place(habit: habit, at: habitSlot), "place-habit-instance")
        #expect(placedHabit.first == .info("Placed “Morning run” on Oct 17 7:00 AM", undo: .unplaceHabitInstance(id: 37)))

        let blockSlot = PlaceSlot(day: "2026-10-16", startISO: "2026-10-16T15:30:00Z", zone: ViewerZone(zone))
        let row = PickerRow(key: "p-luxe", title: "Aurelia Luxe rebrand", projectID: "luxe", durationMinutes: 60, item: .project(BlockProject(projectID: "luxe", name: "Aurelia Luxe rebrand")))
        let placedBlock = try await replay(PlaceFlows.place(row: row, at: blockSlot), "place-block-project")
        #expect(placedBlock.first == .info("Placed a Aurelia Luxe rebrand block on Oct 16 11:30 AM", undo: .skipPlacement(id: 84)))
    }

    @Test("a slot from a local day and minutes sends the instant as toISOString() writes it")
    func slot() throws {
        let zone = try #require(TimeZone(identifier: "America/New_York"))
        let slot = try #require(PlaceSlot(day: "2026-10-14", startMinutes: 9 * 60, zone: ViewerZone(zone)))
        #expect(slot.startISO == "2026-10-14T13:00:00.000Z")
        #expect(slot.timeLabel == "9:00 AM")
        let winter = try #require(PlaceSlot(day: "2026-12-01", startMinutes: 9 * 60 + 15, zone: ViewerZone(zone)))
        #expect(winter.startISO == "2026-12-01T14:15:00.000Z")
    }

    @Test("a rail row dragged onto the grid: projects place an hour, goals their chunk, habits nothing")
    func railBlocks() throws {
        let project = try #require(PlaceFlows.railBlock(for: try envelope(.project, "luxe"), goals: week.goals))
        #expect(project.title == "Aurelia Luxe rebrand")
        #expect(project.durationMinutes == 60)
        let goal = try #require(PlaceFlows.railBlock(for: try envelope(.goal, "2"), goals: week.goals))
        #expect(goal.title == "Learn the Hollow Inn pie")
        #expect(goal.durationMinutes == 45)
        let habit = PlaceFlows.railBlock(for: try envelope(.habit, "3"), goals: week.goals)
        #expect(habit == nil)
    }

    // MARK: envelopes

    @Test("snooze an envelope from the rail and bring it back")
    func snoozeEnvelope() async throws {
        let row = try envelope(.habit, "3")
        let rail = RailRowModel(row: row, meta: meta)
        #expect(rail.action == .snooze)
        let snoozed = try await replay(EnvelopeFlows.mutation(for: try #require(rail.action), row: row, week: weekStart), "snooze-envelope")
        #expect(snoozed == [.info("Snoozed “Morning run” for this week", undo: .unsnoozeEnvelope(envelopeType: .habit, envelopeID: "3", week: weekStart))])
        let back = try await replay(EnvelopeFlows.unsnooze(row, week: weekStart), "unsnooze-envelope")
        #expect(back == [.info("“Morning run” is back for this week")])
        // The undo of a snooze is that same unsnooze.
        _ = try await replay(Mutation(call: try #require(snoozed[0].undo), toast: nil), "unsnooze-envelope")
    }

    @Test("a snooze that cascades names how many activities went with it")
    func snoozeCascade() {
        #expect(Copy.Toast.envelopeSnoozed("Ops", cascades: 0) == "Snoozed “Ops” for this week")
        #expect(Copy.Toast.envelopeSnoozed("Ops", cascades: 1) == "Snoozed “Ops” for this week (and 1 activity)")
        #expect(Copy.Toast.envelopeSnoozed("Ops", cascades: 3) == "Snoozed “Ops” for this week (and 3 activities)")
        let result = APICallResult.snoozedEnvelope(SnoozeEnvelopeResult(cascadesTo: [EnvelopeTitle(title: "a"), EnvelopeTitle(title: "b")]))
        let row = Make.row(.project, "ops", title: "Ops")
        #expect(EnvelopeFlows.snooze(row, week: weekStart).toasts(result).first?.message == "Snoozed “Ops” for this week (and 2 activities)")
    }

    @Test("a finished week's rail is read-only; the snoozed row offers Unsnooze")
    func railActions() throws {
        let ops = try envelope(.project, "ops")
        #expect(RailRowModel(row: ops, meta: meta).action == .unsnooze)
        #expect(!RailRowModel(row: ops, meta: meta).showsFraction)
        let finished = RailRowModel(row: ops, meta: meta, readOnly: true)
        #expect(finished.action == nil)
        #expect(finished.showsFraction)
        #expect(finished.fraction == "snoozed")
        #expect(finished.note == "asks 0 this week")
    }

    @Test("assign hours inline: parse, optimistic overlay, request")
    func assign() async throws {
        #expect(AssignInput.parse("15") == .commit(minutes: 900))
        #expect(AssignInput.parse("1.25") == .commit(minutes: 75))
        #expect(AssignInput.parse(" 0.33 ") == .commit(minutes: 20))
        #expect(AssignInput.parse("") == .commit(minutes: 0))
        #expect(AssignInput.parse("0") == .commit(minutes: 0))
        #expect(AssignInput.parse("-1") == .cancel)
        #expect(AssignInput.parse("abc") == .cancel)
        #expect(AssignInput.parse("inf") == .cancel)

        let row = try envelope(.project, "luxe")
        guard case let .commit(minutes) = AssignInput.parse("15") else { Issue.record("15 did not parse"); return }
        let mutation = BudgetFlows.assign(row, minutes: minutes, week: weekStart)
        #expect(mutation.call == .assignEnvelope(envelopeType: .project, envelopeID: "luxe", week: weekStart, minutes: 900))
        // The recorded exchange also carries a note; the SPA's inline assign sends none.
        let recorded = try Fixtures.exchange("assign-envelope")
        let (sent, result) = try await Wire.send(mutation.call, response: recorded.response.body)
        #expect(sent.path == recorded.request.path)
        var expected = try #require(recorded.request.body)
        if case .object(var dict) = expected { dict["note"] = nil; expected = .object(dict) }
        #expect(sent.body == expected)
        #expect(mutation.toasts(result) == [.info("Assigned 15h to Aurelia Luxe rebrand")])

        let overlay = BudgetFlows.applyAssign(week.envelopes, row: row, minutes: 900)
        let patched = try #require(overlay.first { Envelopes.key($0) == "project:luxe" })
        #expect(patched.assigned == 900)
        #expect(patched.available == 900 - 270)
        #expect(overlay.filter { Envelopes.key($0) != "project:luxe" } == week.envelopes.filter { Envelopes.key($0) != "project:luxe" })
    }

    @Test("an explicit null assignment is still sent as null")
    func assignNull() async throws {
        let call = APICall.assignEnvelope(envelopeType: .goal, envelopeID: "2", week: weekStart, minutes: nil)
        _ = try await replay(Mutation(call: call, toast: nil), "assign-envelope-null")
    }

    @Test("cover an overspent cap from a donor: request, toast, reverse-pull undo")
    func pull() async throws {
        let model = BudgetViewModel(weekStart: weekStart, envelopes: week.envelopes, supply: week.supply, meta: meta, view: .work)
        let pitch = try #require(model.groups.flatMap(\.rows).first { $0.id == "project:pitch" })
        #expect(pitch.isPullable)
        #expect(pitch.shortfallMinutes == 420)
        #expect(pitch.pullHeading == "Cover 7h from…")
        // The work view offers only work envelopes with hours to spare.
        #expect(pitch.sources.map(\.id) == ["project:luxe"])
        let luxe = try #require(pitch.sources.first)
        #expect(luxe.minutes == 420) // min(shortfall 420, luxe's 690 free)
        let mutation = BudgetFlows.cover(pitch, from: luxe, week: weekStart)
        let from = EnvelopeRef(type: .project, id: "luxe"), to = EnvelopeRef(type: .project, id: "pitch")
        #expect(mutation.call == .pullEnvelope(week: weekStart, from: from, to: to, minutes: 420, note: "cover Holiday campaign pitch"))

        // The recorded pull has the same shape with its own minutes and note.
        let recorded = try Fixtures.exchange("pull-envelope")
        let luxeRow = try envelope(.project, "luxe"), pitchRow = try envelope(.project, "pitch")
        let same = BudgetFlows.pull(from: luxeRow, to: pitchRow, minutes: try recorded.request.int("minutes"), note: try recorded.request.string("note"), week: weekStart)
        let toasts = try await replay(same, "pull-envelope")
        #expect(toasts == [.info(
            "Covered 1h: Aurelia Luxe rebrand → Holiday campaign pitch",
            undo: .pullEnvelope(week: weekStart, from: to, to: from, minutes: 60, note: "undo")
        )])
    }

    @Test("a pull from unassigned supply omits `from`; Recent Moves name both sides and undo by the reverse pull")
    func moves() async throws {
        let pitchRow = try envelope(.project, "pitch")
        let fromSupply = BudgetFlows.pull(from: nil, to: pitchRow, minutes: 30, note: "", week: weekStart)
        #expect(fromSupply.toasts(.weekLock(WeekLockResult(alreadyLocked: true))).first?.message == "Covered 0.5h: Unassigned → Holiday campaign pitch")
        let recorded = try Fixtures.exchange("pull-envelope-from-supply")
        #expect(try recorded.request.ref("from") == nil)
        let call = APICall.pullEnvelope(week: weekStart, from: nil, to: EnvelopeRef(type: .project, id: "pitch"), minutes: 30, note: nil)
        _ = try await replay(Mutation(call: call, toast: nil), "pull-envelope-from-supply")

        let moves = try Fixtures.decode(MovesPayload.self, get: "moves-after-writes").moves
        #expect(!moves.isEmpty)
        let model = BudgetViewModel(weekStart: weekStart, envelopes: week.envelopes, supply: week.supply, moves: moves, meta: meta, view: .work)
        #expect(model.noMovesText == nil)
        for (row, move) in zip(model.moves, moves) {
            #expect(row.minutes == Format.hours(move.minutes))
            let undo = model.undo(move)
            guard case let .pullEnvelope(week, from, to, minutes, note) = undo.call else { Issue.record("undo is not a pull"); continue }
            #expect(week == move.weekStart)
            #expect(minutes == move.minutes)
            #expect(note == "undo")
            #expect(from?.id == move.toID)
            #expect(to?.id == move.fromID)
            #expect(undo.toasts(.weekLock(WeekLockResult(alreadyLocked: true))).first?.message == "Undid \(row.minutes): \(row.path)")
        }
        let supplyMove = try #require(model.moves.first { $0.move.fromID == nil })
        #expect(supplyMove.path == "Unassigned → Holiday campaign pitch")
        #expect(model.sideName(.goal, "99") == "goal 99")
        let none = BudgetViewModel(weekStart: weekStart, envelopes: week.envelopes, supply: week.supply, meta: meta, view: .work)
        #expect(none.noMovesText == "No moves this week.")
    }

    @Test("the budget view pauses polling while a cell is edited or a pull menu is open")
    func budgetPolling() {
        func model(editing: String? = nil, pull: String? = nil) -> BudgetViewModel {
            BudgetViewModel(weekStart: weekStart, envelopes: week.envelopes, supply: week.supply, meta: meta, view: .work, editingKey: editing, pullOpenKey: pull)
        }
        #expect(!model().pausesPolling)
        #expect(model(editing: "project:luxe").pausesPolling)
        #expect(model(pull: "project:pitch").pausesPolling)
        #expect(model().weekLabel == "Oct 12 – Oct 18")
        #expect(model().supply?.toBeAssigned == "To Be Assigned: 40.9h")
        #expect(model().columnHeads == ["Assigned", "Activity", "Available"])
        let empty = BudgetViewModel(weekStart: weekStart, envelopes: [], supply: nil, meta: meta, view: .work)
        #expect(empty.emptyText?.hasPrefix("No envelopes yet — envelopes appear once you have projects, goals, or habits.") == true)
        let over = SupplyStripModel(SupplyPayload(weekStart: weekStart, totalSupplyMinutes: 600, assignedMinutes: 720, toBeAssignedMinutes: -120))
        #expect(over.toBeAssigned == "overcommitted by 2h")
        #expect(over.isOvercommitted)
    }

    // MARK: week plan

    @Test("set the week mode: floors scale at once, the toast counts what moved")
    func weekMode() async throws {
        let toasts = try await replay(WeekPlanFlows.setMode(.light, week: weekStart), "week-mode")
        let res = try Fixtures.exchange("week-mode").response.body.decode(WeekModeResult.self)
        let n = res.changed.count + res.restored.count
        let kept = res.keptManual.count + res.keptSnoozed.count
        var expected = "Light week: \(n) envelope\(n == 1 ? "" : "s") adjusted"
        if kept > 0 { expected += ", \(kept) left as you set \(kept == 1 ? "it" : "them")" }
        if !res.needsConfirmation.isEmpty { expected += ", \(res.needsConfirmation.count) committed waiting on you" }
        #expect(toasts == [.info(expected)])
        #expect(n > 0)
    }

    @Test("ceilings wait for an explicit confirm: pending, tick, Scale selected")
    func confirmCeilings() async throws {
        let nextWeek = "2026-10-19"
        let first = WeekPlanFlows.setMode(.ambitious, week: nextWeek)
        let exchange = try Fixtures.exchange("week-mode-needs-confirmation")
        let (_, result) = try await Wire.send(first.call, response: exchange.response.body)
        let toasts = try await replay(first, "week-mode-needs-confirmation")
        let message = try #require(toasts.first).message
        #expect(message.hasSuffix(", 3 committed waiting on you"))

        let pending = try #require(WeekPlanFlows.pending(after: result, mode: .ambitious))
        #expect(pending.ceilings.map(\.envelopeID) == ["luxe", "ops", "pitch"])
        let plan = try Fixtures.decode(WeekPlanPayload.self, get: "week-plan")
        let untouched = WeekPlanBarModel(plan: plan, pending: pending)
        let confirm = try #require(untouched.confirm)
        #expect(confirm.heading == "Ambitious would also change these committed hours. They are still at their standing target. Tick the ones to scale.")
        #expect(confirm.scaleDisabled) // nothing ticked yet
        #expect(!confirm.leaveDisabled)

        let ticked = try #require(WeekPlanBarModel(plan: plan, pending: pending, picked: ["luxe"]).confirm)
        #expect(!ticked.scaleDisabled)
        #expect(ticked.pickedIDs == ["luxe"])
        #expect(ticked.rows.map(\.isPicked) == [true, false, false])
        _ = try await replay(WeekPlanFlows.confirmCeilings(ticked, week: nextWeek), "week-mode-confirm-ceilings")

        // Back to normal leaves nothing to confirm.
        let back = try Fixtures.exchange("week-mode-next-back-to-normal")
        let (_, normal) = try await Wire.send(WeekPlanFlows.setMode(.normal, week: nextWeek).call, response: back.response.body)
        #expect(WeekPlanFlows.pending(after: normal, mode: .normal) == nil)
    }

    @Test("lock the week")
    func lock() async throws {
        let toasts = try await replay(WeekPlanFlows.lock(week: weekStart), "week-lock")
        #expect(toasts == [.info("Week locked: this is what you set out to do")])
        let before = WeekPlanBarModel(plan: try Fixtures.decode(WeekPlanPayload.self, get: "week-plan"))
        #expect(before.showsLockButton)
        #expect(before.lockLabel == "Not locked")
        let after = WeekPlanBarModel(plan: try Fixtures.decode(WeekPlanPayload.self, get: "week-plan-after-writes"))
        #expect(!after.showsLockButton)
        #expect(after.isLocked)
    }

    @Test("a finished week: no lock button, record tooltips, missed lines take the warning colour")
    func finishedWeek() throws {
        let prev = WeekPlanBarModel(plan: try Fixtures.decode(WeekPlanPayload.self, get: "week-plan-prev"), detailOpen: true)
        #expect(prev.isFinished)
        #expect(!prev.showsLockButton)
        #expect(prev.lockLabel == "Never locked")
        #expect(prev.modes.allSatisfy { $0.tooltip == "This week is over; its plan is a record" })
        #expect(prev.detailToggleLabel == "Hide detail")
        #expect(prev.isDetailOpen)
        for line in prev.detail {
            switch line.status {
            case .missed, .over: #expect(line.tone == .warning)
            case .snoozed: #expect(line.tone == .muted)
            default: #expect(line.tone == .normal)
            }
        }
        // Mid-week, "short" is where things stand, not a verdict.
        let now = WeekPlanBarModel(plan: try Fixtures.decode(WeekPlanPayload.self, get: "week-plan"))
        #expect(now.detail.filter { $0.status == .missed }.allSatisfy { $0.tone == .normal })
        #expect(now.detail.filter { $0.status == .over }.allSatisfy { $0.tone == .warning })
        #expect(now.detail.map(\.title).first == "Aurelia Luxe rebrand")
        #expect(now.detail.first?.line == "Set a limit of 16h, did 3h. Kept.")
        #expect(now.detailToggleLabel == "Detail")
        #expect(!now.isDetailOpen)
    }

    @Test("a refused write becomes an error toast carrying the server's reason")
    func refused() async throws {
        let exchange = try Fixtures.exchange("error-week-mode-finished-week")
        let transport = try StubTransport(status: exchange.response.status, json: exchange.response.body)
        let week = try exchange.request.string("week")
        let toasts = await WeekPlanFlows.setMode(.light, week: week).run(with: makeAPI(transport))
        let reason = try #require(exchange.response.body["error"]?.string)
        #expect(toasts == [ToastSpec(kind: .error, message: reason)])
        #expect(!reason.isEmpty)
    }

    @Test("every call describes the request it sends", arguments: [
        APICall.completeTask(id: 1), .reopenTask(id: 1, status: .new), .snoozeTask(id: 1, until: nil), .snoozeTask(id: 1, until: "2026-10-20"),
        .unplaceTask(id: 1), .placeTask(taskID: 1, start: "2026-10-16T18:30:00Z", end: nil), .placeTask(taskID: 1, start: "a", end: "b"),
        .placeGoalBlock(goalID: 2, start: "a", durationMinutes: 45), .placeHabitInstance(habitID: 3, start: "a"),
        .placeBlock(envelopeType: .goal, envelopeID: "2", start: "a", durationMinutes: 60), .confirmPlacement(id: 9), .skipPlacement(id: 9),
        .completeHabitInstance(id: 4), .skipHabitInstance(id: 4), .reopenHabitInstance(id: 4), .unplaceHabitInstance(id: 4),
        .assignEnvelope(envelopeType: .project, envelopeID: "luxe", week: "2026-10-12", minutes: 60),
        .assignEnvelope(envelopeType: .project, envelopeID: "luxe", week: "2026-10-12", minutes: nil),
        .pullEnvelope(week: "2026-10-12", from: nil, to: EnvelopeRef(type: .goal, id: "2"), minutes: 30, note: "undo"),
        .snoozeEnvelope(envelopeType: .habit, envelopeID: "3", week: "2026-10-12"), .unsnoozeEnvelope(envelopeType: .habit, envelopeID: "3", week: "2026-10-12"),
        .setWeekMode(week: "2026-10-12", mode: .perfect, confirmCeilings: nil), .setWeekMode(week: "2026-10-12", mode: .light, confirmCeilings: ["luxe"]),
        .lockWeek(week: "2026-10-12"),
        .movePlacement(id: 59, start: "2026-10-15T20:00:00.000Z"),
        .movePlacement(id: 59, start: "2026-10-15T20:00:00Z", end: "2026-10-15T21:00:00.000Z"),
        .moveHabitInstance(id: 13, start: "2026-10-18T14:00:00.000Z"),
    ])
    func describes(_ call: APICall) async throws {
        // The response does not decode; only the request matters here.
        let transport = try StubTransport(json: .object([:]))
        _ = try? await call.send(with: makeAPI(transport))
        let sent = try Wire.describe(try #require(await transport.last))
        let described = try Wire.describe(try call.urlRequest(using: makeAPI(transport)))
        #expect(described == sent)
        #expect(sent.method == "POST")
        #expect(!sent.hasOrigin)
    }
}

@Suite("Toast queue (Toasts.tsx)")
struct ToastQueueTests {
    let t0 = Date(timeIntervalSince1970: 1_000_000)

    @Test("at most four toasts show: the newest three survive a fourth arrival")
    func cap() {
        var queue = ToastQueue()
        for i in 1...6 { queue.show(.info("toast \(i)"), now: t0) }
        #expect(queue.toasts.map(\.message) == ["toast 3", "toast 4", "toast 5", "toast 6"])
        #expect(queue.toasts.map(\.id) == [3, 4, 5, 6])
    }

    @Test("a toast lives six seconds")
    func lifetime() {
        var queue = ToastQueue()
        queue.show(.info("first"), now: t0)
        queue.show(.info("second"), now: t0.addingTimeInterval(4))
        #expect(queue.nextExpiry == t0.addingTimeInterval(6))
        queue.expire(now: t0.addingTimeInterval(5.9))
        #expect(queue.toasts.count == 2)
        queue.expire(now: t0.addingTimeInterval(6))
        #expect(queue.toasts.map(\.message) == ["second"])
        queue.expire(now: t0.addingTimeInterval(10))
        #expect(queue.toasts.isEmpty)
        #expect(queue.nextExpiry == nil)
    }

    @Test("dismiss removes one; undo dismisses and hands back the inverse call")
    func undo() {
        var queue = ToastQueue()
        let plain = queue.show(ToastSpec(kind: .warn, message: "Overlaps “Standup” — placed anyway"), now: t0)
        let undoable = queue.show(.info("Completed “a”", undo: .reopenTask(id: 1, status: .new)), now: t0)
        #expect(queue.toasts.map(\.hasUndo) == [false, true])
        #expect(queue.undo(undoable) == .reopenTask(id: 1, status: .new))
        #expect(queue.toasts.map(\.id) == [plain])
        #expect(queue.undo(plain) == nil)
        #expect(queue.toasts.isEmpty)
        queue.dismiss(99) // unknown id: nothing happens
        #expect(ToastKind.info.stripe == .stOnTrack)
        #expect(ToastKind.error.stripe == .stOverspent)
        #expect(ToastKind.warn.stripe == .stUnderfunded)
    }

    @Test("a flow's toasts queue in order")
    func batch() {
        var queue = ToastQueue()
        queue.show([.info("Placed"), .info("Outside the work window")], now: t0)
        #expect(queue.toasts.map(\.message) == ["Placed", "Outside the work window"])
    }
}
