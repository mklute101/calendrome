// Replaces the useState hooks of TaskPanel.tsx, TasksPage.tsx,
// WeekPlanBar.tsx, PlacePicker.tsx and BudgetView.tsx's editing / pullFor,
// plus the action callbacks WeekView.tsx hands its panels. One object per
// AppContext, so commands, snapshots and tests reach the same state the
// views draw.

import SwiftUI
import Observation
import CalendromeKit

@MainActor
@Observable
public final class PanelsState {
    // MARK: Task panel (TaskPanel.tsx)

    public var taskTab: TaskListTab = .priorities
    public var taskSearch = ""
    /// The keyboard selection, shared by the panel and the tasks page.
    public var selectedTaskID: Int?
    /// Bumped by "Find Tasks": the search field takes focus.
    public private(set) var searchFocusRequest = 0

    // MARK: Tasks page (TasksPage.tsx)

    public var pageTab: TaskListTab = .priorities
    public var pageSearch = ""
    public var pageProject = ""
    public var pageSort: TaskSortKey = .priority

    // MARK: Week plan bar (WeekPlanBar.tsx, WeekView.tsx applyMode)

    /// The ceilings the last mode change asked about, and the week it was for.
    private var pending: (week: String, mode: PendingMode)?
    public var pickedCeilings: Set<String> = []
    public private(set) var planBusy = false
    public var planDetailOpen = false
    /// The week whose overcommit hint was dismissed (persisted).
    public private(set) var hintDismissedWeek: String?

    // MARK: Envelope rail (BudgetView.tsx editing / pullFor, moved into the rail)

    /// The envelope whose assignment is being edited.
    public private(set) var assignKey: String?
    public var assignText = ""
    /// The envelope whose "Cover from" list is open.
    public private(set) var coverKey: String?
    /// What the assign field held when it opened: a blur that changed
    /// nothing posts nothing.
    private var assignOpeningText = ""
    /// The week the open editor or list belongs to. A write goes there,
    /// whatever week is selected by then (the SPA's closure does the same).
    private var editorWeek: String?
    /// Hover reveals a row's actions; snapshots set it.
    public var hoveredRailKey: String?

    // MARK: Place picker (PlacePicker.tsx)

    public var pickerQuery = ""
    public var pickerHighlight = 0
    /// The slot the query and highlight belong to: a new anchor resets them.
    private var pickerSlot: PlaceSlot?

    @ObservationIgnored public private(set) weak var context: AppContext?
    static let hintKey = "calendrome-overcommit-hint-dismissed"

    init(context: AppContext) {
        self.context = context
        hintDismissedWeek = context.prefs.string(Self.hintKey)
        // The rail's editors hold the freshness poll, so they must not
        // outlive the row they belong to.
        context.store.onSelectionChange { [weak self] in self?.reconcileEditors() }
    }

    // MARK: Lookup

    private static let states = NSMapTable<AppContext, PanelsState>.weakToStrongObjects()

    /// The context's panel state, made on first use.
    public static func of(_ context: AppContext) -> PanelsState {
        if let state = states.object(forKey: context) { return state }
        let state = PanelsState(context: context)
        states.setObject(state, forKey: context)
        return state
    }

    private var store: AppStore? { context?.store }

    // MARK: Models (built from Kit; the views draw them)

    public func taskPanelModel() -> TaskPanelModel? {
        guard let store else { return nil }
        let week = store.filteredWeek
        return TaskPanelModel(
            tasks: store.tasks.value ?? [], meta: store.meta, view: store.categoryView,
            tab: taskTab, search: taskSearch,
            goals: week?.goals ?? [], habitScores: week?.habitScores ?? [],
            viewMode: store.viewMode
        )
    }

    public func tasksPageModel() -> TasksPageModel? {
        guard let store else { return nil }
        return TasksPageModel(
            tasks: store.tasks.value ?? [], meta: store.meta, view: store.categoryView,
            tab: pageTab, search: pageSearch, projectFilter: pageProject, sort: pageSort,
            error: store.tasks.error
        )
    }

    public func planBarModel() -> WeekPlanBarModel? {
        guard let store, let plan = store.weekPlan.value else { return nil }
        return WeekPlanBarModel(
            plan: plan, pending: pendingMode, picked: pickedCeilings,
            busy: planBusy || store.isMutating, detailOpen: planDetailOpen
        )
    }

    public func railModel() -> EnvelopeRailModel? {
        guard let store, let week = store.week.value else { return nil }
        return EnvelopeRailModel(
            envelopes: week.envelopes, supply: week.supply, meta: store.meta, view: store.categoryView,
            weekStart: store.weekStart, collapsed: store.railCollapsed,
            readOnly: store.weekPlan.value?.finished ?? false, viewMode: store.viewMode
        )
    }

    public func supplySummary() -> SupplySummaryModel? {
        guard let store, let week = store.week.value else { return nil }
        return SupplySummaryModel(supply: week.supply, envelopes: week.envelopes, meta: store.meta, view: store.categoryView)
    }

    /// The budget row behind a rail row: its donors and the cover heading.
    public func budgetRow(for row: BudgetEnvelope) -> BudgetRowModel? {
        guard let store, let week = store.week.value else { return nil }
        let visible = Envelopes.filter(week.envelopes, view: store.categoryView, meta: store.meta)
        return BudgetRowModel(row: row, meta: store.meta, visible: visible)
    }

    public func pickerModel() -> PlacePickerModel? {
        guard let context, let anchor = context.picker.anchor else { return nil }
        let store = context.store
        let week = store.filteredWeek
        var model = PlacePickerModel(
            tasks: store.tasks.value ?? [], goals: week?.goals ?? [], habits: week?.habitScores ?? [],
            meta: store.meta, view: store.categoryView, slot: anchor.slot,
            query: pickerSlot == anchor.slot ? pickerQuery : "",
            highlight: pickerSlot == anchor.slot ? pickerHighlight : 0
        )
        if !model.rows.indices.contains(model.highlight) { model.highlight = model.rows.isEmpty ? -1 : 0 }
        return model
    }

    // MARK: Task actions (hooks/useTaskActions.ts)

    public func complete(_ task: TaskItem) async {
        await store?.run(TaskFlows.complete(task))
    }

    public func snooze(_ task: TaskItem, until: String?) async {
        await store?.run(TaskFlows.snooze(task, until: until))
    }

    public func unplace(_ task: TaskItem) async {
        await store?.run(TaskFlows.unplace(task))
    }

    public func snoozePresets() -> [SnoozePreset] {
        guard let context else { return [] }
        return SnoozePreset.presets(now: context.clock.now, zone: context.store.zone)
    }

    /// The tasks the keyboard walks, in the order the open list draws them.
    public func visibleTaskRows() -> [TaskRowModel] {
        guard let context else { return [] }
        let content = context.router.destination == .tasks ? tasksPageModel()?.content : taskPanelModel()?.content
        switch content {
        case .groups(let groups): return groups.flatMap(\.rows)
        case .rows(let rows): return rows
        default: return []
        }
    }

    public var selectedTask: TaskItem? {
        guard let id = selectedTaskID else { return nil }
        return visibleTaskRows().first { $0.id == id }?.task
    }

    /// Arrow keys: the next or previous row, wrapping; the first row from nothing.
    public func stepSelection(_ delta: Int) {
        let rows = visibleTaskRows()
        guard !rows.isEmpty else {
            selectedTaskID = nil
            return
        }
        let current = rows.firstIndex { $0.id == selectedTaskID } ?? -1
        let next = PickerRows.stepHighlight(current: current, delta: delta, length: rows.count)
        selectedTaskID = rows[next].id
    }

    /// "Find Tasks": the Tasks tab (the only one with a search field), focused.
    public func focusSearch() {
        guard let context else { return }
        if context.router.destination == .tasks {
            pageTab = .tasks
        } else {
            context.layout.taskPanelOpen = true
            taskTab = .tasks
        }
        searchFocusRequest += 1
    }

    // MARK: Habit instances

    public func openInstances(of habit: HabitScore) -> [HabitSessionRow] {
        guard let store, let week = store.week.value else { return [] }
        return HabitSessionRow.open(habitID: habit.habitID, in: week.habitInstances, zone: store.zone)
    }

    public func completeHabit(_ instance: HabitInstance) async {
        await store?.run(TimelinePlanner.completeHabit(instance))
    }

    public func skipHabit(_ instance: HabitInstance) async {
        await store?.run(TimelinePlanner.skipHabit(instance))
    }

    // MARK: Week plan (WeekView.tsx applyMode, lockWeek)

    /// The confirm step, nil once the week changed (WeekView clears it).
    public var pendingMode: PendingMode? {
        guard let pending, pending.week == store?.weekStart else { return nil }
        return pending.mode
    }

    /// One click scales the flexible envelopes; committed ceilings come back to confirm.
    public func setMode(_ mode: WeekMode, confirmCeilings: [String]? = nil) async {
        guard let store else { return }
        let week = store.weekStart
        planBusy = true
        defer { planBusy = false }
        guard let result = await store.run(WeekPlanFlows.setMode(mode, week: week, confirmCeilings: confirmCeilings)) else { return }
        pending = WeekPlanFlows.pending(after: result, mode: mode).map { (week, $0) }
        pickedCeilings = []
    }

    /// "Scale selected".
    public func confirmCeilings() async {
        guard let confirm = planBarModel()?.confirm, !confirm.pickedIDs.isEmpty else { return }
        await setMode(confirm.mode, confirmCeilings: confirm.pickedIDs)
    }

    /// Puts the confirm step up without a server answer (snapshots, tests).
    func setPending(_ mode: PendingMode) {
        guard let store else { return }
        pending = (store.weekStart, mode)
        pickedCeilings = []
    }

    /// "Leave them standing".
    public func dismissPending() {
        pending = nil
        pickedCeilings = []
    }

    public func toggleCeiling(_ id: String) {
        if pickedCeilings.contains(id) { pickedCeilings.remove(id) } else { pickedCeilings.insert(id) }
    }

    public func lockWeek() async {
        guard let store else { return }
        planBusy = true
        defer { planBusy = false }
        await store.run(WeekPlanFlows.lock(week: store.weekStart))
    }

    // MARK: Overcommit hint (#126)

    /// Shown while overcommitted, until dismissed for that week.
    public var showsOvercommitHint: Bool {
        guard let store, supplySummary()?.hint != nil else { return false }
        return hintDismissedWeek != store.weekStart
    }

    public func dismissHint() {
        guard let context else { return }
        hintDismissedWeek = context.store.weekStart
        context.prefs.set(hintDismissedWeek, for: Self.hintKey)
    }

    public func showHint() {
        hintDismissedWeek = nil
        context?.prefs.set(nil as String?, for: Self.hintKey)
    }

    // MARK: Envelopes (WeekView.tsx snoozeEnvelope / unsnoozeEnvelope, BudgetView.tsx commitAssign / runPull)

    public func perform(_ action: RailRowAction, on row: BudgetEnvelope) async {
        guard let store else { return }
        await store.run(EnvelopeFlows.mutation(for: action, row: row, week: store.weekStart))
    }

    /// Opens the inline assign editor on a row; the poll holds while it is open.
    public func beginAssign(_ row: BudgetEnvelope) {
        guard let store, store.weekPlan.value?.finished != true else { return }
        if store.railCollapsed { store.railCollapsed = false }
        closeEditors()
        assignText = budgetRow(for: row)?.assignInitial ?? "0"
        assignOpeningText = assignText
        assignKey = Envelopes.key(row)
        editorWeek = store.weekStart
        store.beginEditing()
    }

    public func cancelAssign() {
        guard assignKey != nil else { return }
        assignKey = nil
        store?.endEditing()
    }

    /// Enter: a number assigns, anything else closes the editor (`AssignInput`).
    public func commitAssign(_ row: BudgetEnvelope) async {
        guard assignKey == Envelopes.key(row) else { return }
        let text = assignText
        let outcome = AssignInput.parse(text)
        let week = editorWeek
        cancelAssign()
        guard case .commit(let minutes) = outcome else {
            if let message = AssignInput.rejection(text) { context?.toasts.error(message) }
            return
        }
        await assign(row, minutes: minutes, week: week)
    }

    /// The field lost focus. As on the budget page, an untouched value
    /// posts nothing: clicking the fraction of an uncapped row and then
    /// away must not turn "no cap" into a 0h cap.
    public func blurAssign(_ row: BudgetEnvelope) async {
        guard assignKey == Envelopes.key(row) else { return }
        if assignText.trimmingCharacters(in: .whitespaces) == assignOpeningText {
            cancelAssign()
        } else {
            await commitAssign(row)
        }
    }

    /// The assignment itself, with the optimistic overlay the SPA shows.
    /// - Parameter week: the week the editor opened on; nil is the selected one.
    public func assign(_ row: BudgetEnvelope, minutes: Int, week: String? = nil) async {
        guard let store else { return }
        let target = week ?? store.weekStart
        if target == store.weekStart, var week = store.week.value {
            week.envelopes = BudgetFlows.applyAssign(week.envelopes, row: row, minutes: minutes)
            store.week.value = week
        }
        await store.run(BudgetFlows.assign(row, minutes: minutes, week: target))
    }

    /// Opens or closes a row's "Cover from" list; the poll holds while it is open.
    public func toggleCover(_ row: BudgetEnvelope) {
        let key = Envelopes.key(row)
        let wasOpen = coverKey == key
        closeEditors()
        guard !wasOpen else { return }
        coverKey = key
        editorWeek = store?.weekStart
        store?.beginEditing()
    }

    public func closeCover() {
        guard coverKey != nil else { return }
        coverKey = nil
        store?.endEditing()
    }

    /// Closes the assign field and the cover list, releasing the poll.
    public func closeEditors() {
        cancelAssign()
        closeCover()
    }

    /// Closes an editor whose row is no longer on screen: the route left
    /// the week, the week changed, the rail collapsed, or the category
    /// view (or a refetch) took the row away. Nothing is posted.
    public func reconcileEditors() {
        guard assignKey != nil || coverKey != nil, let store else { return }
        let gone = store.activeRoute != .week || store.railCollapsed || editorWeek != store.weekStart
        let shown = gone ? [] : Set(railModel()?.groups.flatMap(\.rows).map(\.id) ?? [])
        if let key = assignKey, !shown.contains(key) { cancelAssign() }
        if let key = coverKey, !shown.contains(key) { closeCover() }
    }

    /// A click in "Cover from": the overage moves from the donor.
    public func cover(_ target: BudgetRowModel, from source: PullSourceModel) async {
        guard let store else { return }
        let week = editorWeek ?? store.weekStart
        closeCover()
        await store.run(BudgetFlows.cover(target, from: source, week: week))
    }

    // MARK: Picker (PlacePicker.tsx)

    /// The picker opened: an empty query, the first row highlighted.
    public func resetPicker() {
        pickerSlot = context?.picker.anchor?.slot
        pickerQuery = ""
        pickerHighlight = 0
        reportHighlight()
    }

    private func syncPicker() {
        guard let slot = context?.picker.anchor?.slot, slot != pickerSlot else { return }
        pickerSlot = slot
        pickerQuery = ""
        pickerHighlight = 0
    }

    /// Typing: the first match on every keystroke.
    public func setPickerQuery(_ query: String) {
        syncPicker()
        guard query != pickerQuery else { return }
        pickerQuery = query
        pickerHighlight = 0
        reportHighlight()
    }

    public func hoverPicker(_ index: Int) {
        syncPicker()
        guard index != pickerHighlight else { return }
        pickerHighlight = index
        reportHighlight()
    }

    /// The search field's keys. Enter places, Escape closes.
    public func pickerKey(_ key: PlacePickerModel.Key) {
        syncPicker()
        guard let context, var model = pickerModel() else { return }
        switch model.handle(key) {
        case .none:
            pickerHighlight = model.highlight
            reportHighlight()
        case .pick(let row):
            pick(row)
        case .close:
            context.picker.close()
        }
    }

    public func pick(_ row: PickerRow) {
        context?.pick(row.item)
    }

    /// The highlighted row's length, for the timeline's slot preview.
    public func reportHighlight() {
        guard let context, context.picker.isOpen else { return }
        let minutes = pickerModel()?.previewMinutes
        if context.picker.highlightedDuration != minutes { context.picker.highlightedDuration = minutes }
    }
}

/// Runs a panel action from a button: `Button { act { await state.complete(task) } }`.
@MainActor
func act(_ operation: @escaping @MainActor () async -> Void) {
    Task { @MainActor in await operation() }
}
