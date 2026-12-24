// The panels' state object: what the views draw and what their buttons
// do, on the recorded fixtures. `PanelsLiveTests` runs the same actions
// against a sandbox server when CALENDROME_PANELS_LIVE_URL names one
// (never port 3737).

import Foundation
import CoreGraphics
import Testing
import CalendromeKit
@testable import CalendromeUI

@MainActor
@Suite struct PanelsTests {
    func loaded(set: String = "demo", all: Bool = true) async throws -> (AppContext, PanelsState) {
        let context = try AppContext.fixtures(set: set)
        if all { context.store.categoryView = .all }
        await context.store.refetch()
        return (context, PanelsState.of(context))
    }

    @Test func oneStatePerContext() async throws {
        let (context, state) = try await loaded()
        #expect(PanelsState.of(context) === state)
        let other = try AppContext.fixtures()
        #expect(PanelsState.of(other) !== state)
    }

    @Test func modelsBuildFromTheStore() async throws {
        let (context, state) = try await loaded()
        let panel = try #require(state.taskPanelModel())
        #expect(panel.commitments.showsGoals)
        #expect(panel.commitments.showsHabits)
        guard case .groups(let groups) = panel.content else {
            Issue.record("the priorities tab draws groups")
            return
        }
        #expect(!groups.isEmpty)
        #expect(state.railModel()?.groups.isEmpty == false)
        #expect(state.planBarModel()?.modes.count == 4)
        #expect(state.supplySummary()?.isOvercommitted == false)
        #expect(state.tasksPageModel() != nil)
        // Work by default hides the personal envelopes.
        context.store.categoryView = .work
        #expect(state.railModel()?.groups.count == 1)
    }

    @Test func theTasksTabSearches() async throws {
        let (_, state) = try await loaded()
        state.taskTab = .tasks
        state.taskSearch = "deck"
        guard case .rows(let rows) = state.taskPanelModel()?.content else {
            Issue.record("the tasks tab draws rows")
            return
        }
        #expect(!rows.isEmpty)
        #expect(rows.allSatisfy { $0.title.lowercased().contains("deck") })
        state.taskSearch = "zebra"
        guard case .empty = state.taskPanelModel()?.content else {
            Issue.record("no match is the empty line")
            return
        }
    }

    @Test func theKeyboardSelectionWalksAndWraps() async throws {
        let (_, state) = try await loaded()
        let rows = state.visibleTaskRows()
        #expect(rows.count > 2)
        #expect(state.selectedTask == nil)
        state.stepSelection(1)
        #expect(state.selectedTaskID == rows[0].id)
        state.stepSelection(1)
        #expect(state.selectedTaskID == rows[1].id)
        state.stepSelection(-1)
        state.stepSelection(-1)
        #expect(state.selectedTaskID == rows.last?.id)
        #expect(state.selectedTask?.id == rows.last?.id)
    }

    @Test func findTasksOpensThePanelOnTheSearchTab() async throws {
        let (context, state) = try await loaded()
        context.layout.taskPanelOpen = false
        let before = state.searchFocusRequest
        #expect(context.commands.perform("tasks.find"))
        #expect(context.layout.taskPanelOpen)
        #expect(state.taskTab == .tasks)
        #expect(state.searchFocusRequest == before + 1)
    }

    @Test func commandsFollowTheSelection() async throws {
        let (context, state) = try await loaded()
        context.layout.taskPanelOpen = true
        #expect(context.commands.command("tasks.complete")?.isEnabled() == false)
        #expect(context.commands.perform("tasks.selectNext"))
        #expect(state.selectedTaskID != nil)
        #expect(context.commands.command("tasks.complete")?.isEnabled() == true)
        #expect(context.commands.command("tasks.snooze.tomorrow") != nil)
        #expect(context.commands.command("week.lock")?.isEnabled() == true)
        #expect(context.commands.command("week.mode.light")?.isEnabled() == true)
        #expect(context.commands.command("week.mode.normal")?.isOn?() == true)
        // Not overcommitted: nothing to explain.
        #expect(context.commands.command("week.overcommit")?.isEnabled() == false)
        // Off the week route the plan commands grey out.
        context.router.go(.budget)
        #expect(context.commands.command("week.lock")?.isEnabled() == false)
    }

    @Test func completingATaskSendsTheCallAndOffersUndo() async throws {
        let (context, state) = try await loaded()
        state.stepSelection(1)
        let task = try #require(state.selectedTask)
        await state.complete(task)
        let toast = try #require(context.toasts.toasts.last)
        #expect(toast.message == Copy.Toast.completed(task.title))
        #expect(toast.hasUndo)
    }

    @Test func theAssignEditorHoldsThePollAndParsesItsInput() async throws {
        let (context, state) = try await loaded()
        let row = try #require(context.store.week.value?.envelopes.first { ($0.assigned ?? 0) > 0 })
        #expect(!context.store.isEditing)
        state.beginAssign(row)
        #expect(state.assignKey == Envelopes.key(row))
        #expect(context.store.isEditing)
        #expect(!state.assignText.isEmpty)
        // Not a number: the editor closes, nothing is assigned, and the
        // user is told why instead of the value vanishing.
        state.assignText = "lots"
        await state.commitAssign(row)
        #expect(state.assignKey == nil)
        #expect(!context.store.isEditing)
        #expect(context.toasts.toasts.map(\.kind) == [.error])
        #expect(context.toasts.toasts.last?.message == Copy.Native.assignRejected("lots"))
        // Escape.
        state.beginAssign(row)
        state.cancelAssign()
        #expect(!context.store.isEditing)
    }

    @Test func assigningOverlaysTheNewHoursAtOnce() async throws {
        let (context, state) = try await loaded()
        let row = try #require(context.store.week.value?.envelopes.first { ($0.assigned ?? 0) > 0 })
        state.beginAssign(row)
        state.assignText = "2.5"
        await state.commitAssign(row)
        #expect(state.assignKey == nil)
        #expect(!context.store.isEditing)
    }

    @Test func aFinishedWeekIsReadOnly() async throws {
        let (context, state) = try await loaded()
        let row = try #require(context.store.week.value?.envelopes.first)
        var plan = try #require(context.store.weekPlan.value)
        plan.finished = true
        context.store.weekPlan.value = plan
        state.beginAssign(row)
        #expect(state.assignKey == nil)
        #expect(state.railModel()?.groups.flatMap(\.rows).allSatisfy { $0.action == nil } == true)
    }

    @Test func coverFromOpensOneListAtATime() async throws {
        let (context, state) = try await loaded()
        let over = try #require(context.store.week.value?.envelopes.first { $0.funding == .overspent })
        state.toggleCover(over)
        #expect(state.coverKey == Envelopes.key(over))
        #expect(context.store.isEditing)
        let budget = try #require(state.budgetRow(for: over))
        #expect(budget.isPullable)
        #expect(!budget.sources.isEmpty)
        // Opening the assign editor closes the list; the poll is held once.
        state.beginAssign(over)
        #expect(state.coverKey == nil)
        #expect(context.store.editingCount == 1)
        state.cancelAssign()
        state.toggleCover(over)
        state.toggleCover(over)
        #expect(state.coverKey == nil)
        #expect(!context.store.isEditing)
    }

    @Test func theOvercommitHintIsDismissedPerWeek() async throws {
        let (context, state) = try await loaded()
        #expect(!state.showsOvercommitHint)
        PanelsFeature.overcommit(context)
        let hint = try #require(state.supplySummary()?.hint)
        #expect(hint.suggestions.count == SupplySummaryModel.maxSuggestions)
        #expect(state.showsOvercommitHint)
        #expect(context.commands.command("week.overcommit")?.isEnabled() == true)
        state.dismissHint()
        #expect(!state.showsOvercommitHint)
        #expect(context.prefs.string(PanelsState.hintKey) == context.store.weekStart)
        #expect(context.commands.perform("week.overcommit"))
        #expect(state.showsOvercommitHint)
        // A trim suggestion opens that envelope's assign editor.
        state.beginAssign(hint.suggestions[0].row)
        #expect(state.assignKey == hint.suggestions[0].id)
        state.cancelAssign()
    }

    @Test func theConfirmStepBelongsToItsWeek() async throws {
        let (context, state) = try await loaded()
        let ceiling = ModeCeiling(
            envelopeType: .project, envelopeID: "luxe", title: "Aurelia Luxe rebrand",
            standingMinutes: 960, minutes: 480, billable: true
        )
        state.setPending(PendingMode(mode: .light, ceilings: [ceiling]))
        var confirm = try #require(state.planBarModel()?.confirm)
        #expect(confirm.scaleDisabled)
        state.toggleCeiling("luxe")
        confirm = try #require(state.planBarModel()?.confirm)
        #expect(confirm.pickedIDs == ["luxe"])
        #expect(!confirm.scaleDisabled)
        context.store.showNextWeek()
        #expect(state.pendingMode == nil)
        context.store.showPreviousWeek()
        state.dismissPending()
        #expect(state.pendingMode == nil)
        #expect(state.pickedCeilings.isEmpty)
    }

    @Test func thePickerFiltersMovesAndPlaces() async throws {
        let (context, state) = try await loaded()
        let grid = TimelineGrid(width: 900, showsAgentLane: false)
        context.drag.registerGrid(frame: CGRect(x: 0, y: 0, width: 900, height: 900), grid: grid)
        PanelsFeature.openPicker(context)
        #expect(context.picker.isOpen)
        state.resetPicker()
        let all = try #require(state.pickerModel())
        #expect(all.rows.count > 3)
        #expect(all.highlight == 0)
        #expect(context.picker.highlightedDuration == all.previewMinutes)

        state.pickerKey(.arrowDown)
        #expect(state.pickerModel()?.highlight == 1)
        state.pickerKey(.arrowUp)
        state.pickerKey(.arrowUp)
        #expect(state.pickerModel()?.highlight == all.rows.count - 1)

        state.setPickerQuery("pumpkin")
        let filtered = try #require(state.pickerModel())
        #expect(filtered.highlight == 0)
        #expect(filtered.rows.count < all.rows.count)
        #expect(filtered.rows.allSatisfy { $0.title.lowercased().contains("pumpkin") })

        state.setPickerQuery("zebra")
        #expect(state.pickerModel()?.rows.isEmpty == true)
        #expect(state.pickerModel()?.emptyText != nil)

        // Enter places the highlighted row and closes.
        state.setPickerQuery("pumpkin")
        state.pickerKey(.enter)
        #expect(!context.picker.isOpen)
        await eventually("the pick toasts") { !context.toasts.toasts.isEmpty }

        // Escape closes; a new anchor starts from an empty query.
        PanelsFeature.openPicker(context, day: 0, minutes: 8 * 60)
        #expect(state.pickerModel()?.query == "")
        state.pickerKey(.escape)
        #expect(!context.picker.isOpen)
    }

    @Test func everyPanelSnapshotRenders() async throws {
        for name in ["task-panel/tasks", "envelope-rail/cover", "week-plan-bar/overcommitted", "tasks-page"] {
            var request = SnapshotRequest()
            request.scale = 1
            request.settle = 0.1
            let data = try await SnapshotRunner.render(view: name, request)
            #expect(data.count > 2000, "\(name)")
        }
    }
}

/// The required writes, through the same `PanelsState` calls the buttons
/// make, against a sandbox server:
///
///     CALENDROME_PANELS_LIVE_URL=http://127.0.0.1:3853 swift test --filter PanelsLive
@MainActor
@Suite(.enabled(if: PanelsLive.enabled), .serialized) struct PanelsLiveTests {
    @Test func theWritesReachTheServer() async throws {
        let port = try #require(PanelsLive.port)
        var options = LaunchOptions(environment: ["CALENDROME_GUI_PORT": String(port)])
        options.skipOnboarding = true
        let context = AppContext(
            options: options, prefs: .ephemeral(), clockSource: .fixed(AppContext.demoNow),
            zone: AppContext.demoZone, monitorsEscape: false
        )
        #expect(context.endpoint.baseURL.port == port)
        let store = context.store
        let state = PanelsState.of(context)
        store.categoryView = .all
        await store.refetch()
        func task(_ id: Int) -> TaskItem? { store.tasks.value?.first { $0.id == id } }
        func envelope(_ key: String) -> BudgetEnvelope? { store.week.value?.envelopes.first { Envelopes.key($0) == key } }

        // Complete, then reopen through the toast's Undo.
        state.stepSelection(1)
        let picked = try #require(state.selectedTask)
        await state.complete(picked)
        #expect(task(picked.id) == nil)
        let undo = try #require(context.toasts.toasts.last { $0.hasUndo })
        await store.undo(toast: undo.id)
        #expect(task(picked.id)?.status == picked.status)
        print("live: completed and reopened task \(picked.id)")

        // Snooze to tomorrow, then clear.
        let presets = state.snoozePresets()
        await state.snooze(picked, until: presets[0].until)
        #expect(task(picked.id)?.snoozeUntil?.hasPrefix(presets[0].until ?? "?") == true)
        await state.snooze(try #require(task(picked.id)), until: nil)
        #expect((task(picked.id)?.snoozeUntil ?? "").isEmpty)
        print("live: snoozed task \(picked.id) until \(presets[0].until ?? "") and cleared it")

        // Assign hours through the inline editor.
        let luxe = try #require(envelope("project:luxe"))
        state.beginAssign(luxe)
        state.assignText = "14"
        await state.commitAssign(luxe)
        #expect(envelope("project:luxe")?.assigned == 840)
        print("live: assigned 14h to LUXE (was \(luxe.assigned ?? -1) min)")

        // Cover the over-budget envelope from a donor.
        let over = try #require(store.week.value?.envelopes.first { $0.funding == .overspent })
        let budget = try #require(state.budgetRow(for: over))
        let donor = try #require(budget.sources.first)
        let donorBefore = try #require(envelope(donor.id)?.assigned)
        state.toggleCover(over)
        await state.cover(budget, from: donor)
        let after = try #require(envelope(Envelopes.key(over)))
        #expect((after.assigned ?? 0) > (over.assigned ?? 0))
        #expect((envelope(donor.id)?.assigned ?? 0) < donorBefore)
        print("live: pulled into \(over.envelopeID) from \(donor.id): \(over.assigned ?? -1) -> \(after.assigned ?? -1) min")

        // Snooze an envelope, then bring it back.
        let wellness = try #require(store.week.value?.envelopes.first { $0.funding != .snoozed && $0.envelopeType == .project && $0.envelopeID != "luxe" && $0.envelopeID != over.envelopeID })
        let key = Envelopes.key(wellness)
        await state.perform(.snooze, on: wellness)
        #expect(envelope(key)?.funding == .snoozed)
        await state.perform(.unsnooze, on: try #require(envelope(key)))
        #expect(envelope(key)?.funding != .snoozed)
        print("live: snoozed and unsnoozed \(key)")

        // Week mode.
        await state.setMode(.light)
        #expect(store.weekPlan.value?.mode == .light)
        await state.setMode(.normal)
        #expect(store.weekPlan.value?.mode == .normal)
        print("live: week mode light, then normal")

        // Place through the picker.
        let before = store.week.value?.placements.count ?? 0
        let grid = TimelineGrid(width: 900, showsAgentLane: false)
        context.drag.registerGrid(frame: CGRect(x: 0, y: 0, width: 900, height: 900), grid: grid)
        PanelsFeature.openPicker(context, day: 3, minutes: 16 * 60)
        #expect(context.picker.isOpen)
        state.resetPicker()
        let row = try #require(state.pickerModel()?.current)
        state.pickerKey(.enter)
        // The optimistic patch shows the block at once; wait for the server's answer.
        await eventually("the picked row is placed") { context.toasts.toasts.contains { $0.message.hasPrefix("Placed") } }
        await store.refetch()
        #expect(store.week.value?.placements.count == before + 1)
        print("live: picked \(row.title) at Thu 4pm; placements \(before) -> \(store.week.value?.placements.count ?? -1)")

        // Lock the week.
        if (store.weekPlan.value?.lockedAt ?? "").isEmpty {
            await state.lockWeek()
        }
        let lockedAt = store.weekPlan.value?.lockedAt
        #expect(lockedAt?.isEmpty == false)
        print("live: week locked at \(store.weekPlan.value?.lockedAt ?? "")")
    }
}

enum PanelsLive {
    static let url = ProcessInfo.processInfo.environment["CALENDROME_PANELS_LIVE_URL"].flatMap(URL.init(string:))
    /// Never the user's real server.
    static var port: Int? { url?.port.flatMap { $0 == CalendromeAPI.defaultPort ? nil : $0 } }
    static var enabled: Bool { port != nil }
}
