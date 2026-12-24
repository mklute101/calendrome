// Replays every recorded POST exchange (Fixtures/exchanges): the client
// must send the recorded method, path and JSON body, and decode the
// recorded response without dropping a field. Error exchanges check the
// status + message mapping.

import Foundation
import Testing
@testable import CalendromeKit

/// One successful write: how to make the client send it. Arguments are
/// read back from the recorded request, so the test checks the path
/// template and body keys the client builds, not hand-copied ids.
struct WriteCase: Sendable, CustomTestStringConvertible {
    typealias Request = Exchange.Request
    var name: String
    var call: @Sendable (CalendromeAPI, Request) async throws -> any Codable & Sendable

    var testDescription: String { name }

    init(_ name: String, _ call: @escaping @Sendable (CalendromeAPI, Request) async throws -> any Codable & Sendable) {
        self.name = name
        self.call = call
    }

    static func each(_ names: [String], _ call: @escaping @Sendable (CalendromeAPI, Request) async throws -> any Codable & Sendable) -> [WriteCase] {
        names.map { WriteCase($0, call) }
    }

    static let all: [WriteCase] =
        each(["place-task", "place-task-outside-window"]) { api, r in
            try await api.placeTask(taskID: r.int("task_id"), start: r.string("start"), end: r.optionalString("end"))
        }
        + each(["place-goal-block"]) { api, r in
            try await api.placeGoalBlock(
                goalID: r.int("goal_id"), start: r.string("start"),
                durationMinutes: r.optionalInt("duration_minutes"), end: r.optionalString("end"))
        }
        + each(["move-placement"]) { api, r in
            try await api.movePlacement(id: r.id(), start: r.string("start"), end: r.optionalString("end"))
        }
        + each(["confirm-placement"]) { api, r in
            try await api.confirmPlacement(
                id: r.id(), actualMinutes: r.optionalInt("actual_minutes"), notes: r.optionalString("notes"))
        }
        + each(["skip-placement"]) { api, r in try await api.skipPlacement(id: r.id()) }
        + each(["unplace-task"]) { api, r in try await api.unplaceTask(id: r.id()) }
        + each(["complete-task"]) { api, r in try await api.completeTask(id: r.id()) }
        + each(["reopen-task"]) { api, r in
            try await api.reopenTask(id: r.id(), status: TaskStatus(rawValue: r.string("status")))
        }
        + each(["snooze-task", "snooze-task-clear"]) { api, r in
            try await api.snoozeTask(id: r.id(), until: r.optionalString("until"))
        }
        + each(["complete-habit-instance"]) { api, r in try await api.completeHabitInstance(id: r.id()) }
        + each(["skip-habit-instance"]) { api, r in try await api.skipHabitInstance(id: r.id()) }
        + each(["reopen-habit-instance", "reopen-habit-instance-skipped"]) { api, r in
            try await api.reopenHabitInstance(id: r.id())
        }
        + each(["place-habit-instance"]) { api, r in
            try await api.placeHabitInstance(habitID: r.int("habit_id"), start: r.string("start"))
        }
        + each(["unplace-habit-instance"]) { api, r in try await api.unplaceHabitInstance(id: r.id()) }
        + each(["move-habit-instance"]) { api, r in
            try await api.moveHabitInstance(id: r.id(), start: r.string("start"), end: r.optionalString("end"))
        }
        + each(["assign-envelope", "assign-envelope-null", "assign-envelope-restore"]) { api, r in
            try await api.assignEnvelope(
                envelopeType: r.envelopeType, envelopeID: r.string("envelope_id"), week: r.string("week"),
                minutes: r.optionalInt("minutes"), note: r.optionalString("note"))
        }
        + each(["pull-envelope", "pull-envelope-from-supply"]) { api, r in
            try await api.pullEnvelope(
                week: r.string("week"), from: r.ref("from"), to: r.ref("to"),
                minutes: r.int("minutes"), note: r.optionalString("note"))
        }
        + each([
            "week-mode", "week-mode-needs-confirmation", "week-mode-confirm-ceilings",
            "week-mode-back-to-normal", "week-mode-next-back-to-normal",
        ]) { api, r in
            try await api.setWeekMode(
                week: r.string("week"), mode: WeekMode(rawValue: r.string("mode")),
                confirmCeilings: r.body?["confirm_ceilings"]?.strings)
        }
        + each(["week-lock", "week-lock-again"]) { api, r in try await api.lockWeek(week: r.string("week")) }
        + each(["snooze-envelope"]) { api, r in
            try await api.snoozeEnvelope(
                envelopeType: r.envelopeType, envelopeID: r.string("envelope_id"), week: r.string("week"))
        }
        + each(["unsnooze-envelope"]) { api, r in
            try await api.unsnoozeEnvelope(
                envelopeType: r.envelopeType, envelopeID: r.string("envelope_id"), week: r.string("week"))
        }
        + each(["place-block-project", "place-block-goal"]) { api, r in
            try await api.placeBlock(
                envelopeType: r.envelopeType, envelopeID: r.string("envelope_id"), start: r.string("start"),
                durationMinutes: r.optionalInt("duration_minutes"), end: r.optionalString("end"))
        }
}

@Suite("POST exchanges")
struct ExchangeTests {
    static let errorNames: [String] = (try? Fixtures.exchangeNames().filter { $0.hasPrefix("error-") }) ?? []

    @Test("every recorded exchange is replayed")
    func allCovered() throws {
        let recorded = Set(try Fixtures.exchangeNames())
        let covered = Set(WriteCase.all.map(\.name)).union(Self.errorNames)
        #expect(recorded == covered)
        #expect(Self.errorNames.count >= 20)
    }

    @Test("client sends the recorded request and keeps the whole response", arguments: WriteCase.all)
    func replay(_ c: WriteCase) async throws {
        let exchange = try Fixtures.exchange(c.name)
        #expect(exchange.response.status == 200)
        let transport = try StubTransport(json: exchange.response.body)
        let result = try await c.call(makeAPI(transport), exchange.request)

        let sent = try #require(await transport.last)
        #expect(sent.httpMethod == exchange.request.method)
        #expect(sent.pathAndQuery == exchange.request.path)
        #expect(sent.value(forHTTPHeaderField: "content-type") == "application/json")
        #expect(sent.value(forHTTPHeaderField: "Origin") == nil)
        if let expected = exchange.request.body {
            let body = try JSON(data: try #require(sent.httpBody))
            // Exact: an explicit null in the recorded body must be sent as null.
            #expect(JSON.firstDifference(expected, body) == nil)
        } else {
            #expect(sent.httpBody == nil)
        }

        let kept = try JSON(encoding: result).strippingNulls
        #expect(JSON.firstDifference(exchange.response.body.strippingNulls, kept) == nil)
    }

    @Test("a failing route surfaces its status and the server's message", arguments: errorNames)
    func errors(_ name: String) async throws {
        let exchange = try Fixtures.exchange(name)
        let message = try #require(exchange.response.body["error"]?.string)
        let transport = try StubTransport(status: exchange.response.status, json: exchange.response.body)
        let api = makeAPI(transport)
        let expected = CalendromeAPIError.http(status: exchange.response.status, message: message)
        await #expect(throws: expected) {
            if exchange.request.method == "GET" {
                _ = try await api.get(exchange.request.path, as: JSON.self)
            } else if let body = exchange.request.body {
                _ = try await api.post(exchange.request.path, body: body, as: JSON.self)
            } else {
                _ = try await api.post(exchange.request.path, as: JSON.self)
            }
        }
    }

    // MARK: - Field values

    private func response<T: Codable>(_ type: T.Type, _ name: String) throws -> T {
        try Fixtures.roundTrip(type, from: try Fixtures.exchange(name).response.body.data, label: name)
    }

    @Test func placeTask() throws {
        let r = try response(PlaceTaskResult.self, "place-task")
        #expect(r.task.title == "OPS: timesheets")
        #expect(r.task.status == .scheduled)
        #expect(r.event.id.hasPrefix("local-"))
        #expect(r.timeEntryID == 79)
        #expect(r.note == nil) // key absent inside the window
        let outside = try response(PlaceTaskResult.self, "place-task-outside-window")
        #expect(outside.note?.contains("outside the usual Work hours") == true)
    }

    @Test func moveAndConfirmReturnRawRows() throws {
        // api.ts types move as a Placement; the server sends the time_entry row.
        let moved = try response(MovePlacementResult.self, "move-placement").placement
        #expect(moved.id == 79)
        #expect(moved.startAt == "2026-10-16T19:30:00Z")
        #expect(moved.endAt == "2026-10-16T20:15:00Z")
        #expect(moved.status == .unconfirmed)
        #expect(moved.source == .placement)
        #expect(moved.actualMinutes == nil)
        let confirmed = try response(ConfirmPlacementResult.self, "confirm-placement").timeEntry
        #expect(confirmed.status == .confirmed)
        #expect(confirmed.actualMinutes == 25)
        #expect(confirmed.notes == "Timesheets done early")
        #expect(confirmed.confirmedAtDate != nil)
    }

    @Test func skipAndUnplaceCarryTheUndoSpan() throws {
        let skipped = try response(SkipPlacementResult.self, "skip-placement").deleted
        #expect(skipped == DeletedPlacement(taskID: 21, startAt: "2026-10-16T19:30:00Z", endAt: "2026-10-16T20:15:00Z"))
        let unplaced = try response(UnplaceTaskResult.self, "unplace-task")
        #expect(unplaced.task.status == .new)
        #expect(unplaced.was == PlacementSpan(startAt: "2026-10-16T18:30:00Z", endAt: "2026-10-16T19:00:00Z"))
    }

    @Test func taskStatusWrites() throws {
        #expect(try response(TaskResult.self, "complete-task").task.status == .complete)
        #expect(try response(TaskResult.self, "reopen-task").task.status == .scheduled)
        #expect(try response(TaskResult.self, "snooze-task").task.snoozeUntil == "2026-10-20")
        #expect(try response(TaskResult.self, "snooze-task-clear").task.snoozeUntil == nil)
    }

    @Test func habitInstanceWritesReturnRawRows() throws {
        let done = try response(HabitInstanceResult.self, "complete-habit-instance").instance
        #expect(done.status == .complete)
        #expect(done.completedAt == "2026-10-16T12:45:00Z")
        let skipped = try response(HabitInstanceResult.self, "skip-habit-instance").instance
        #expect(skipped.status == .skipped)
        #expect(skipped.timeEntryID == nil) // the skip deleted the entry
        let reopened = try response(HabitInstanceResult.self, "reopen-habit-instance-skipped").instance
        #expect(reopened.status == .planned)
        #expect(reopened.timeEntryID != nil) // re-inserted at the scheduled slot

        let placed = try response(PlaceHabitInstanceResult.self, "place-habit-instance")
        #expect(placed.instance.origin == .placed)
        #expect(placed.entry.source == .habit)
        #expect(placed.entry.id == placed.instance.timeEntryID)
        #expect(placed.note?.contains("outside the usual Personal hours") == true)
        let moved = try response(MoveHabitInstanceResult.self, "move-habit-instance")
        #expect(moved.instance.scheduledStart == "2026-10-17T11:00:00Z") // slot identity never moves
        #expect(moved.entry.startAt == "2026-10-18T11:30:00Z")
        #expect(try response(UnplaceHabitInstanceResult.self, "unplace-habit-instance").deleted.id == placed.instance.id)
    }

    @Test func blocks() throws {
        let goal = try response(PlaceBlockResult.self, "place-goal-block").entry
        #expect(goal.goalID == 2)
        #expect(goal.taskID == nil)
        #expect(goal.notes == "Learn the Hollow Inn pie")
        let project = try response(PlaceBlockResult.self, "place-block-project").entry
        #expect(project.projectID == "luxe")
        #expect(project.goalID == nil)
        #expect(project.endAt == "2026-10-16T16:30:00Z")
        #expect(project.isMeetingEntry == false)
    }

    @Test func budgetWrites() throws {
        let assigned = try response(AssignEnvelopeResult.self, "assign-envelope").assignment
        #expect(assigned.minutes == 900)
        #expect(assigned.origin == .manual)
        #expect(assigned.note == "Trim the rebrand")
        let snoozed = try response(AssignEnvelopeResult.self, "assign-envelope-null").assignment
        #expect(snoozed.minutes == nil)
        #expect(snoozed.origin == .snooze)
        let move = try response(PullEnvelopeResult.self, "pull-envelope").move
        #expect(move.fromID == "luxe")
        #expect(move.toType == .project)
        #expect(move.minutes == 60)
        let fromSupply = try response(PullEnvelopeResult.self, "pull-envelope-from-supply").move
        #expect(fromSupply.fromType == nil)
    }

    @Test func weekMode() throws {
        let asked = try response(WeekModeResult.self, "week-mode-needs-confirmation")
        #expect(asked.mode == .ambitious)
        #expect(asked.factor == 1.25)
        #expect(asked.needsConfirmation.map(\.envelopeID) == ["luxe", "ops", "pitch"])
        #expect(asked.needsConfirmation[0] == ModeCeiling(
            envelopeType: .project, envelopeID: "luxe", title: "Aurelia Luxe rebrand",
            standingMinutes: 1200, minutes: 1500, billable: false))
        #expect(asked.changed.map(\.title).contains("Morning run"))
        #expect(asked.changed.first?.standingMinutes == 120)
        #expect(asked.skippedNoTarget?.map(\.title) == ["Maple Hollow", "Wellness"])
        #expect(asked.relocked == false)

        let confirmed = try response(WeekModeResult.self, "week-mode-confirm-ceilings")
        #expect(confirmed.needsConfirmation.map(\.envelopeID) == ["ops", "pitch"])
        #expect(confirmed.changed.first?.envelopeID == "luxe")

        let light = try response(WeekModeResult.self, "week-mode")
        #expect(light.factor == 0.5)
        #expect(light.keptManual.map(\.title) == ["Aurelia Luxe rebrand", "Holiday campaign pitch", "Learn the Hollow Inn pie"])
        #expect(light.keptSnoozed.map(\.title) == ["Agency ops"])
        #expect(light.surplusInstances?.isEmpty == false)

        let back = try response(WeekModeResult.self, "week-mode-back-to-normal")
        #expect(back.restored.map(\.title) == ["Pumpkin patch season", "Call Aunt Dot", "Morning run"])
        #expect(back.restored.first?.envelopeType == .goal)
    }

    @Test func lockAndSnooze() throws {
        let first = try response(WeekLockResult.self, "week-lock")
        #expect(first.alreadyLocked == false)
        #expect(first.plan?.lockedAt == "2026-10-16T12:45:00Z")
        #expect(first.plan?.mode == .normal)
        #expect(first.intents?.isEmpty == false)
        #expect(first.intents?.first?.isSnoozed == false)
        #expect(try response(WeekLockResult.self, "week-lock-again").alreadyLocked)

        let snoozed = try response(SnoozeEnvelopeResult.self, "snooze-envelope")
        #expect(snoozed.cascadesTo.isEmpty)
        #expect(snoozed.envelopeType == .habit)
        #expect(snoozed.surplusInstances?.first?.skipped == false)
        let cleared = try response(UnsnoozeEnvelopeResult.self, "unsnooze-envelope")
        #expect(cleared.cleared)
        #expect(cleared.restoredMinutes == nil)
    }
}
