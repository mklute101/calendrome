// The Panels directory's hook into the app: commands and snapshot entries.
// Core calls `register` once per AppContext.

import SwiftUI
import CalendromeKit

@MainActor
public enum PanelsFeature {
    /// The snooze presets' command ids, in `SnoozePreset.presets` order.
    static let snoozeIDs = ["tomorrow", "monday", "clear"]

    public static func register(in context: AppContext) {
        let state = PanelsState.of(context)
        let onWeek: @MainActor () -> Bool = { [weak context] in context?.router.destination.route == .week }
        let hasTasks: @MainActor () -> Bool = { [weak context] in
            guard let context else { return false }
            return context.router.destination == .tasks
                || (context.router.destination.route == .week && context.layout.taskPanelOpen)
        }

        // Week: the plan bar's controls.
        context.commands.register(AppCommand(
            id: "week.lock", title: Copy.Native.commandLock, subtitle: Copy.Plan.lockTooltip, symbol: "lock",
            group: .week, order: 200, shortcut: KeyboardShortcut("l", modifiers: [.command, .shift]),
            isEnabled: { [weak state] in
                guard onWeek(), let model = state?.planBarModel() else { return false }
                return model.showsLockButton && !model.lockDisabled
            },
            action: { [weak state] in act { await state?.lockWeek() } }
        ))
        for (index, mode) in WeekPlanText.modeOrder.enumerated() {
            context.commands.register(AppCommand(
                id: "week.mode.\(mode.rawValue)", title: Copy.Native.commandMode(Copy.Plan.mode(mode)),
                subtitle: Copy.Plan.modeHint(mode), symbol: "dial.medium",
                group: .week, order: 300 + index,
                shortcut: KeyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [.command, .control]),
                isEnabled: { [weak state] in
                    guard onWeek(), let model = state?.planBarModel() else { return false }
                    return !model.isFinished && !(model.modes.first?.isDisabled ?? true)
                },
                isOn: { [weak context] in context?.store.weekPlan.value?.mode == mode },
                action: { [weak state] in act { await state?.setMode(mode) } }
            ))
        }
        context.commands.register(AppCommand(
            id: "week.overcommit", title: Copy.Native.commandOvercommit, subtitle: Copy.Native.overcommitFix,
            symbol: "exclamationmark.triangle", group: .week, order: 400,
            isEnabled: { [weak state] in onWeek() && state?.supplySummary()?.hint != nil },
            action: { [weak state] in state?.showHint() }
        ))

        // Tasks: search, the keyboard selection and its actions.
        context.commands.register([
            AppCommand(
                id: "tasks.find", title: Copy.Native.commandFind, subtitle: Copy.Native.commandFindSubtitle,
                symbol: "magnifyingglass", group: .tasks, order: 0,
                shortcut: KeyboardShortcut("f", modifiers: .command),
                isEnabled: { [weak context] in
                    context.map { $0.router.destination == .tasks || $0.router.destination.route == .week } ?? false
                },
                action: { [weak state] in state?.focusSearch() }
            ),
            AppCommand(
                id: "tasks.selectNext", title: Copy.Native.commandSelectNext, symbol: "arrow.down",
                group: .tasks, order: 100, shortcut: KeyboardShortcut(.downArrow, modifiers: .command),
                isEnabled: hasTasks, action: { [weak state] in state?.stepSelection(1) }
            ),
            AppCommand(
                id: "tasks.selectPrevious", title: Copy.Native.commandSelectPrevious, symbol: "arrow.up",
                group: .tasks, order: 101, shortcut: KeyboardShortcut(.upArrow, modifiers: .command),
                isEnabled: hasTasks, action: { [weak state] in state?.stepSelection(-1) }
            ),
            AppCommand(
                id: "tasks.complete", title: Copy.Native.commandComplete, symbol: "checkmark",
                group: .tasks, order: 200, shortcut: KeyboardShortcut(.return, modifiers: [.command, .option]),
                isEnabled: { [weak state] in hasTasks() && state?.selectedTask != nil },
                action: { [weak state] in
                    guard let state, let task = state.selectedTask else { return }
                    act { await state.complete(task) }
                }
            ),
            AppCommand(
                id: "tasks.unplace", title: Copy.Native.commandUnplace, symbol: "eject",
                group: .tasks, order: 201, shortcut: KeyboardShortcut(.delete, modifiers: [.command, .option]),
                isEnabled: { [weak state] in hasTasks() && state?.selectedTask?.status == .scheduled },
                action: { [weak state] in
                    guard let state, let task = state.selectedTask else { return }
                    act { await state.unplace(task) }
                }
            ),
        ])
        for (index, id) in snoozeIDs.enumerated() {
            guard let preset = state.snoozePresets().dropFirst(index).first else { continue }
            context.commands.register(AppCommand(
                id: "tasks.snooze.\(id)", title: Copy.Native.commandSnooze(preset.label), symbol: "moon.zzz",
                group: .tasks, order: 300 + index,
                isEnabled: { [weak state] in hasTasks() && state?.selectedTask != nil },
                action: { [weak state] in
                    // The preset's day is read at the time of the command, not of registration.
                    guard let state, let task = state.selectedTask,
                          let preset = state.snoozePresets().dropFirst(index).first
                    else { return }
                    act { await state.snooze(task, until: preset.until) }
                }
            ))
        }
    }

    // MARK: Snapshots

    static let panelSize = CGSize(width: 340, height: 860)
    static let railSize = CGSize(width: 252, height: 760)
    static let barSize = CGSize(width: 980, height: 110)
    static let windowSize = WindowLayout.defaultWindowSize

    /// The week made overcommitted by `minutes`, as the server would report it.
    static func overcommit(_ context: AppContext, by minutes: Int = 468) {
        guard var week = context.store.week.value else { return }
        week.supply.assignedMinutes = week.supply.totalSupplyMinutes + minutes
        week.supply.toBeAssignedMinutes = -minutes
        context.store.week.value = week
    }

    static func overspentRow(_ context: AppContext) -> BudgetEnvelope? {
        context.store.week.value?.envelopes.first { $0.funding == .overspent }
    }

    /// Opens the picker on an empty slot of the registered grid.
    static func openPicker(_ context: AppContext, day: Int = 3, minutes: Int = 16 * 60) {
        guard let model = context.store.timelineModel(), let grid = context.drag.grid,
              let frame = context.drag.gridFrame
        else { return }
        let point = CGPoint(x: grid.dayX(day) + 20, y: grid.bodyTop + TimelineGeometry.minutesToOffset(minutes))
        guard let anchor = TimelinePicker.anchor(at: point, model: model, grid: grid) else { return }
        context.picker.open(anchor, at: CGPoint(x: frame.minX + point.x, y: frame.minY + point.y))
    }

    public static var snapshots: [SnapshotEntry] {
        [
            // Task panel
            SnapshotEntry(name: "task-panel", summary: "The task panel: goals, habits, priority groups", size: panelSize) { _ in
                TaskPanelView()
            },
            SnapshotEntry(
                name: "task-panel/all", summary: "The task panel in the All view", size: panelSize,
                prepare: { $0.store.categoryView = .all }
            ) { _ in TaskPanelView() },
            SnapshotEntry(
                name: "task-panel/tasks", summary: "The Tasks tab: search field, flat list, a selected row", size: panelSize,
                prepare: { context in
                    context.store.categoryView = .all
                    PanelsState.of(context).taskTab = .tasks
                },
                afterLayout: { context in PanelsState.of(context).stepSelection(1) }
            ) { _ in TaskPanelView() },
            SnapshotEntry(
                name: "task-panel/search", summary: "The Tasks tab filtered by a query", size: panelSize,
                prepare: { context in
                    context.store.categoryView = .all
                    PanelsState.of(context).taskTab = .tasks
                    PanelsState.of(context).taskSearch = "deck"
                }
            ) { _ in TaskPanelView() },
            SnapshotEntry(
                name: "task-panel/no-match", summary: "The Tasks tab with a query nothing matches", size: panelSize,
                prepare: { context in
                    PanelsState.of(context).taskTab = .tasks
                    PanelsState.of(context).taskSearch = "zebra"
                }
            ) { _ in TaskPanelView() },
            SnapshotEntry(
                name: "task-panel/empty", summary: "The task panel with nothing pending", size: panelSize, fixtureSet: "empty"
            ) { _ in TaskPanelView() },

            // Envelope rail
            SnapshotEntry(name: "envelope-rail", summary: "The envelope rail (work view)", size: railSize) { _ in
                EnvelopeRailView()
            },
            SnapshotEntry(
                name: "envelope-rail/all", summary: "The rail in the All view: over budget, snoozed, goals, habits",
                size: railSize, prepare: { $0.store.categoryView = .all }
            ) { _ in EnvelopeRailView() },
            SnapshotEntry(
                name: "envelope-rail/hover", summary: "A hovered row shows its Snooze action", size: railSize,
                prepare: { $0.store.categoryView = .all },
                afterLayout: { context in
                    guard let row = context.store.week.value?.envelopes.first else { return }
                    PanelsState.of(context).hoveredRailKey = Envelopes.key(row)
                }
            ) { _ in EnvelopeRailView() },
            SnapshotEntry(
                name: "envelope-rail/assign", summary: "The inline assign editor open on a row", size: railSize,
                prepare: { $0.store.categoryView = .all },
                afterLayout: { context in
                    guard let row = context.store.week.value?.envelopes.first(where: { ($0.assigned ?? 0) > 0 }) else { return }
                    PanelsState.of(context).beginAssign(row)
                }
            ) { _ in EnvelopeRailView() },
            SnapshotEntry(
                name: "envelope-rail/cover", summary: "Cover from: the donors under an over-budget row", size: railSize,
                prepare: { $0.store.categoryView = .all },
                afterLayout: { context in
                    guard let row = overspentRow(context) else { return }
                    PanelsState.of(context).toggleCover(row)
                }
            ) { _ in EnvelopeRailView() },
            SnapshotEntry(
                name: "envelope-rail/overcommitted", summary: "The supply block when the week is overcommitted", size: railSize,
                prepare: { $0.store.categoryView = .all },
                afterLayout: { overcommit($0) }
            ) { _ in EnvelopeRailView() },
            SnapshotEntry(
                name: "envelope-rail/collapsed", summary: "The collapsed strip", size: CGSize(width: 60, height: 400),
                prepare: { $0.store.railCollapsed = true }
            ) { _ in EnvelopeRailView() },
            SnapshotEntry(
                name: "envelope-rail/empty", summary: "The rail with no envelopes", size: railSize, fixtureSet: "empty"
            ) { _ in EnvelopeRailView() },

            // Week plan bar
            SnapshotEntry(name: "week-plan-bar", summary: "The week plan bar", size: barSize) { _ in
                WeekPlanBarView()
            },
            SnapshotEntry(
                name: "week-plan-bar/detail", summary: "The kept-week detail open", size: CGSize(width: 980, height: 320),
                afterLayout: { PanelsState.of($0).planDetailOpen = true }
            ) { _ in WeekPlanBarView() },
            SnapshotEntry(
                name: "week-plan-bar/narrow", summary: "The bar in a narrow column: two lines",
                size: CGSize(width: 620, height: 140)
            ) { _ in WeekPlanBarView() },
            SnapshotEntry(
                name: "week-plan-bar/overcommitted", summary: "Overcommitted: the chip and the how-to-fix hint (#126)",
                size: CGSize(width: 980, height: 200),
                afterLayout: { overcommit($0) }
            ) { _ in WeekPlanBarView() },
            SnapshotEntry(
                name: "week-plan-bar/confirm", summary: "The confirm step for committed ceilings",
                size: CGSize(width: 980, height: 260),
                afterLayout: { context in
                    let state = PanelsState.of(context)
                    state.setPending(PendingMode(mode: .light, ceilings: [
                        ModeCeiling(envelopeType: .project, envelopeID: "luxe", title: "Aurelia Luxe rebrand", standingMinutes: 960, minutes: 480, billable: true),
                        ModeCeiling(envelopeType: .project, envelopeID: "ops", title: "Agency ops", standingMinutes: 180, minutes: 90, billable: false),
                    ]))
                    state.toggleCeiling("luxe")
                }
            ) { _ in WeekPlanBarView() },
            SnapshotEntry(
                name: "week-plan-bar/after-writes", summary: "The bar after the recorded writes (mode set, week locked)",
                size: barSize, fixtureSet: "after-writes"
            ) { _ in WeekPlanBarView() },

            // Tasks page
            SnapshotEntry(
                name: "tasks-page", summary: "The full tasks page, priorities", size: CGSize(width: 1000, height: 820),
                route: .tasks, prepare: { $0.store.categoryView = .all }
            ) { _ in TasksPageContent() },
            SnapshotEntry(
                name: "tasks-page/tasks", summary: "The tasks page: search, project filter, sort", size: CGSize(width: 1000, height: 820),
                route: .tasks,
                prepare: { context in
                    context.store.categoryView = .all
                    PanelsState.of(context).pageTab = .tasks
                    PanelsState.of(context).pageSort = .due
                }
            ) { _ in TasksPageContent() },

            // The pieces together, in the window
            SnapshotEntry(
                name: "panels/week", summary: "The week route with the rail, plan bar and task panel (All view)",
                size: windowSize, chrome: true,
                prepare: { context in
                    context.store.categoryView = .all
                    context.layout.taskPanelOpen = true
                }
            ) { _ in MainWindowView() },
            SnapshotEntry(
                name: "panels/picker", summary: "The empty-slot picker open, first row highlighted",
                size: windowSize, chrome: true,
                prepare: { $0.store.categoryView = .all },
                afterLayout: { openPicker($0) }
            ) { _ in MainWindowView() },
            SnapshotEntry(
                name: "panels/picker-query", summary: "The picker filtered by a query, second row highlighted",
                size: windowSize, chrome: true,
                prepare: { $0.store.categoryView = .all },
                afterLayout: { context in
                    openPicker(context, day: 3, minutes: 11 * 60)
                    let state = PanelsState.of(context)
                    state.resetPicker()
                    state.setPickerQuery("lu")
                    state.pickerKey(.arrowDown)
                }
            ) { _ in MainWindowView() },
            SnapshotEntry(
                name: "panels/toast", summary: "A completed task's toast with Undo, over the panels",
                size: windowSize, chrome: true,
                prepare: { $0.layout.taskPanelOpen = true },
                afterLayout: { context in
                    context.toasts.show(ToastSpec.info(Copy.Toast.completed("LUXE: brand audit"), undo: .reopenTask(id: 1, status: .scheduled)))
                    context.toasts.error("Cannot pull more than the source has free")
                }
            ) { _ in MainWindowView() },
        ]
    }
}
