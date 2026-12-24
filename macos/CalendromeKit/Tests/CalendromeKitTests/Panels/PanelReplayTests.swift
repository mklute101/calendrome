// Opt-in replay of the panel flows against a SANDBOX server, through the
// real URLSession transport:
//   CALENDROME_LIVE_URL=http://127.0.0.1:3844 CALENDROME_LIVE_PANELS=1 swift test --filter PanelReplayTests
// Every request is the one a view model produced from live reads; after
// each write the state is read back and, where the SPA offers one, the
// toast's undo is sent too. Port 3737 (the real server) is refused by
// `Live.api()`. The sandbox clock should be pinned into the demo week.
//
// It has its own switch, and is run on its own, because it writes while it
// reads: the contract's "Live sandbox" suite asserts a quiet server (stable
// stamp, two routes agreeing) and fails if this runs beside it.

import Foundation
import Testing
@testable import CalendromeKit

enum PanelReplay {
    static let enabled = Live.enabled && Live.env["CALENDROME_LIVE_PANELS"] == "1"
}

@Suite("Panel flows, live", .enabled(if: PanelReplay.enabled), .serialized)
struct PanelReplayTests {
    struct World {
        var api: CalendromeAPI
        var meta: ProjectMeta
        var week: WeekPayload
        var tasks: [TaskItem]
    }

    func world() async throws -> World {
        let api = try Live.api()
        return World(
            api: api,
            meta: ProjectMeta(projects: try await api.fetchProjects()),
            week: try await api.fetchWeek(start: Live.week),
            tasks: try await api.fetchTasks().tasks
        )
    }

    /// Runs a mutation the way a store would: send, then return its toasts. Fails on an error toast.
    @discardableResult
    func run(_ mutation: PanelMutation, _ api: CalendromeAPI, _ label: String, sourceLocation: SourceLocation = #_sourceLocation) async -> [ToastSpec] {
        let toasts = await mutation.run(with: api)
        for toast in toasts where toast.kind == .error {
            Issue.record("\(label): the server refused \(mutation.call): \(toast.message)", sourceLocation: sourceLocation)
        }
        return toasts
    }

    func undo(_ toasts: [ToastSpec], _ api: CalendromeAPI, _ label: String, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let call = try #require(toasts.first?.undo, "\(label): no undo offered", sourceLocation: sourceLocation)
        await run(PanelMutation(call: call, toast: nil), api, "\(label) undo", sourceLocation: sourceLocation)
    }

    @Test("rail: snooze an envelope for the week, see it asks 0, bring it back; then undo a snooze")
    func snoozeAndUnsnooze() async throws {
        let w = try await world()
        func rail() async throws -> [RailRowModel] {
            let week = try await w.api.fetchWeek(start: Live.week)
            return EnvelopeRailModel(envelopes: week.envelopes, supply: week.supply, meta: w.meta, view: .all, weekStart: Live.week).groups.flatMap(\.rows)
        }
        let found1 = try await rail().first { $0.action == .snooze && $0.row.envelopeType == .habit }
        let before = try #require(found1)
        await run(EnvelopeFlows.mutation(for: .snooze, row: before.row, week: Live.week), w.api, "snooze")

        let found2 = try await rail().first { $0.id == before.id }
        let snoozed = try #require(found2)
        #expect(snoozed.isSnoozed)
        #expect(snoozed.state == .snoozed)
        #expect(snoozed.note == "asks 0 this week")
        #expect(snoozed.action == .unsnooze)
        await run(EnvelopeFlows.mutation(for: .unsnooze, row: snoozed.row, week: Live.week), w.api, "unsnooze")
        let found3 = try await rail().first { $0.id == before.id }
        let back = try #require(found3)
        #expect(!back.isSnoozed)
        #expect(back.row.assigned == before.row.assigned)

        // Snooze again and take the toast's Undo.
        let toasts = await run(EnvelopeFlows.snooze(back.row, week: Live.week), w.api, "snooze again")
        let found4 = try await rail().first { $0.id == before.id }?.isSnoozed
        #expect(found4 == true)
        try await undo(toasts, w.api, "snooze")
        let found5 = try await rail().first { $0.id == before.id }?.isSnoozed
        #expect(found5 == false)
    }

    @Test("budget: assign hours inline, read them back, restore")
    func assign() async throws {
        let w = try await world()
        func rows() async throws -> [BudgetRowModel] {
            let envelopes = try await w.api.fetchEnvelopes(week: Live.week).envelopes
            let supply = try await w.api.fetchSupply(week: Live.week)
            return BudgetViewModel(weekStart: Live.week, envelopes: envelopes, supply: supply, meta: w.meta, view: .all).groups.flatMap(\.rows)
        }
        let found6 = try await rows().first { $0.row.envelopeType == .project && $0.row.assigned != nil && $0.row.funding == .onTrack }
        let before = try #require(found6)
        let prior = try #require(before.row.assigned)
        let typed = JSNumber.trimmed(Double(prior) / 60 + 1.25, 2) // one and a quarter hours more
        guard case let .commit(minutes) = AssignInput.parse(typed) else { Issue.record("\(typed) did not parse"); return }
        #expect(minutes == prior + 75)

        let toasts = await run(BudgetFlows.assign(before.row, minutes: minutes, week: Live.week), w.api, "assign")
        #expect(toasts.map(\.message) == ["Assigned \(PanelFormat.hours(minutes)) to \(before.title)"])
        let found7 = try await rows().first { $0.id == before.id }
        let after = try #require(found7)
        #expect(after.row.assigned == minutes)
        // The optimistic overlay predicted what the server now reports.
        let predicted = try #require(BudgetFlows.applyAssign([before.row], row: before.row, minutes: minutes).first)
        #expect(after.row.available == predicted.available)

        await run(BudgetFlows.assign(after.row, minutes: prior, week: Live.week), w.api, "restore assignment")
        let found8 = try await rows().first { $0.id == before.id }?.row.assigned
        #expect(found8 == prior)
    }

    @Test("budget: cover an overspent cap from a donor, see the move, undo it by the reverse pull")
    func pull() async throws {
        let w = try await world()
        func model() async throws -> BudgetViewModel {
            BudgetViewModel(
                weekStart: Live.week,
                envelopes: try await w.api.fetchEnvelopes(week: Live.week).envelopes,
                supply: try await w.api.fetchSupply(week: Live.week),
                moves: try await w.api.fetchMoves(week: Live.week).moves,
                meta: w.meta,
                view: .all
            )
        }
        let before = try await model()
        let target = try #require(before.groups.flatMap(\.rows).first { $0.isPullable && !$0.sources.isEmpty }, "the demo week has an overspent project with donors")
        let source = try #require(target.sources.first)
        let toasts = await run(BudgetFlows.cover(target, from: source, week: Live.week), w.api, "pull")
        #expect(toasts.first?.message == "Covered \(PanelFormat.hours(source.minutes)): \(source.title) → \(target.title)")

        let after = try await model()
        #expect(after.moves.count == before.moves.count + 1)
        let move = try #require(after.moves.first { $0.move.note == "cover \(target.title)" })
        #expect(move.path == "\(source.title) → \(target.title)")
        let raised = try #require(after.groups.flatMap(\.rows).first { $0.id == target.id })
        #expect(raised.row.assigned == (target.row.assigned ?? 0) + source.minutes)

        // Undo from Recent Moves: the reverse pull.
        await run(after.undo(move.move), w.api, "undo move")
        let restored = try await model()
        #expect(restored.groups.flatMap(\.rows).first { $0.id == target.id }?.row.assigned == target.row.assigned)
        #expect(restored.moves.count == before.moves.count + 2)
    }

    @Test("week plan: change the mode, confirm a committed ceiling, go back to normal")
    func weekMode() async throws {
        let api = try Live.api()
        let next = PanelFormat.addDays(Live.week, 7) // a week still ahead, as the fixtures use
        func bar(_ pending: PendingMode? = nil, picked: Set<String> = []) async throws -> WeekPlanBarModel {
            WeekPlanBarModel(plan: try await api.fetchWeekPlan(week: next), pending: pending, picked: picked)
        }
        let start = try await bar()
        #expect(!start.isFinished)
        let active = start.modes.first { $0.isActive }
        let startMode = try #require(active).mode

        let mutation = WeekPlanFlows.setMode(.ambitious, week: next)
        let result = try await mutation.call.send(with: api)
        #expect(mutation.toasts(result).first?.message.hasPrefix("Ambitious week: ") == true)
        let found9 = try await bar().modes.first { $0.isActive }?.mode
        #expect(found9 == .ambitious)

        if let pending = WeekPlanFlows.pending(after: result, mode: .ambitious) {
            let first = try #require(pending.ceilings.first)
            let found10 = try await bar(pending, picked: [first.envelopeID]).confirm
            let confirm = try #require(found10)
            #expect(confirm.pickedIDs == [first.envelopeID])
            #expect(!confirm.scaleDisabled)
            let confirmed = try await WeekPlanFlows.confirmCeilings(confirm, week: next).call.send(with: api)
            guard case let .weekMode(res) = confirmed else { Issue.record("not a week-mode result"); return }
            #expect(res.changed.contains { $0.envelopeID == first.envelopeID && $0.minutes == first.minutes })
            #expect(!res.needsConfirmation.contains { $0.envelopeID == first.envelopeID })
        }

        await run(WeekPlanFlows.setMode(startMode, week: next), api, "back to \(startMode)")
        let found11 = try await bar().modes.first { $0.isActive }?.mode
        #expect(found11 == startMode)
    }

    @Test("week plan: a finished week refuses a mode change with the server's reason")
    func finishedWeek() async throws {
        let api = try Live.api()
        let last = PanelFormat.addDays(Live.week, -7)
        let plan = try await api.fetchWeekPlan(week: last)
        try #require(plan.finished, "the sandbox clock should sit in the demo week, so the week before is over")
        let toasts = await WeekPlanFlows.setMode(.light, week: last).run(with: api)
        #expect(toasts.count == 1)
        #expect(toasts.first?.kind == .error)
        #expect(toasts.first?.message.isEmpty == false)
        let found12 = try await api.fetchWeekPlan(week: last).mode
        #expect(found12 == plan.mode)
    }

    @Test("week plan: lock the week; the button goes away")
    func lock() async throws {
        let api = try Live.api()
        let next = PanelFormat.addDays(Live.week, 14)
        let before = WeekPlanBarModel(plan: try await api.fetchWeekPlan(week: next))
        let toasts = await run(WeekPlanFlows.lock(week: next), api, "lock")
        #expect(toasts.map(\.message) == ["Week locked: this is what you set out to do"])
        let after = WeekPlanBarModel(plan: try await api.fetchWeekPlan(week: next))
        #expect(after.isLocked)
        #expect(!after.showsLockButton)
        #expect(after.lockLabel.hasPrefix("Locked"))
        if !before.isLocked { #expect(before.showsLockButton) }
    }

    @Test("task panel: complete then undo, snooze with a preset then undo")
    func tasks() async throws {
        let w = try await world()
        func row(_ id: Int) async throws -> TaskItem? {
            try await w.api.fetchTasks().tasks.first { $0.id == id }
        }
        let panel = TaskPanelModel(tasks: w.tasks, meta: w.meta, view: .work)
        guard case let .groups(groups) = panel.content else { Issue.record("the demo has pending work tasks"); return }
        let target = try #require(groups.flatMap(\.rows).first { $0.task.status == .scheduled && $0.task.snoozeUntil == nil })
        #expect(target.actions == [.complete, .snooze, .unplace])

        let complete = try #require(TaskFlows.mutation(for: .complete, task: target.task))
        let completed = await run(complete, w.api, "complete")
        #expect(completed.first?.message == "Completed “\(target.title)”")
        let found13 = try await row(target.id)
        #expect(found13 == nil) // gone from the pending list
        try await undo(completed, w.api, "complete")
        let found14 = try await row(target.id)?.status
        #expect(found14 == .scheduled)

        // The server clock is pinned; take the preset relative to its day.
        let stamp = try await w.api.fetchInsights(week: Live.week).lookahead.now
        let serverNow = try #require(CanonicalUTC.date(from: stamp))
        let preset = try #require(SnoozePreset.presets(now: serverNow).first)
        let snoozed = await run(TaskFlows.snooze(target.task, until: preset.until), w.api, "snooze")
        #expect(snoozed.first?.message == "Snoozed “\(target.title)” until \(preset.until ?? "")")
        let found15 = try await row(target.id)
        let after = try #require(found15)
        #expect(after.snoozeUntil?.hasPrefix(preset.until ?? "?") == true)
        #expect(TaskRowModel(task: after, meta: w.meta).snoozed == "zzz \(preset.until ?? "")")
        try await undo(snoozed, w.api, "snooze")
        let found16 = try await row(target.id)?.snoozeUntil
        #expect(found16 == nil)
    }

    @Test("habit instances: mark one done and undo, skip one and undo")
    func habitInstances() async throws {
        let w = try await world()
        func instance(_ id: Int) async throws -> HabitInstance? {
            try await w.api.fetchWeek(start: Live.week).habitInstances.first { $0.id == id }
        }
        let planned = w.week.habitInstances.filter { $0.status == .planned }
        let first = try #require(planned.first, "the demo week has a planned habit instance")

        let done = await run(BlockFlows.complete(first), w.api, "complete habit")
        #expect(done.first?.message == "Done “\(first.habitTitle)”")
        let found17 = try await instance(first.id)?.status
        #expect(found17 == .complete)
        try await undo(done, w.api, "complete habit")
        let found18 = try await instance(first.id)?.status
        #expect(found18 == .planned)

        let other = planned.last ?? first
        let skipped = await run(BlockFlows.skip(other), w.api, "skip habit")
        #expect(skipped.first?.message == "Skipped “\(other.habitTitle)”")
        let found19 = try await instance(other.id)?.status
        #expect(found19 == .skipped)
        try await undo(skipped, w.api, "skip habit")
        let found20 = try await instance(other.id)?.status
        #expect(found20 == .planned)
    }

    @Test("picker: place a project block at a slot and undo it")
    func placeBlock() async throws {
        let w = try await world()
        let zone = try #require(TimeZone(identifier: "America/New_York"))
        let slot = try #require(PlaceSlot(day: PanelFormat.addDays(Live.week, 4), startMinutes: 17 * 60, timeZone: zone))
        let picker = PlacePickerModel(tasks: w.tasks, goals: w.week.goals, habits: w.week.habitScores, meta: w.meta, view: .work, slot: slot, query: "luxe")
        let row = try #require(picker.rows.first { $0.kind == .project })
        let before = try await w.api.fetchWeek(start: Live.week).placements.count
        let toasts = await run(PlaceFlows.place(row: row, at: slot), w.api, "place block")
        #expect(toasts.first?.message == "Placed a \(row.title) block on \(slot.dayLabel) \(slot.timeLabel)")
        let found21 = try await w.api.fetchWeek(start: Live.week).placements.count
        #expect(found21 == before + 1)
        try await undo(toasts, w.api, "place block")
        let found22 = try await w.api.fetchWeek(start: Live.week).placements.count
        #expect(found22 == before)
    }
}
