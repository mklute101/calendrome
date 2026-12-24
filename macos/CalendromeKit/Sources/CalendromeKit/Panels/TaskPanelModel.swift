// Port of src/gui/app/components/TaskPanel.tsx, TaskRow.tsx, TasksPage.tsx
// and hooks/useTaskActions.ts: the pending-tasks drawer, the full-page
// tasks view, one task row, and the row's actions.

import Foundation

public enum TaskSorting {
    /// `PRIORITY_ORDER`
    public static let priorityOrder: [Priority] = [.critical, .high, .medium, .low]

    /// `PRIORITY_RANK`. An unknown priority has no rank in the SPA (NaN,
    /// which compares as a tie); it sorts as a tie here too.
    static func rank(_ priority: Priority) -> Int? {
        priorityOrder.firstIndex(of: priority)
    }

    /// `compareTasks`: priority, then due date (undated last), then id.
    public static func compare(_ a: TaskItem, _ b: TaskItem) -> ComparisonResult {
        guard let ra = rank(a.priority), let rb = rank(b.priority) else { return .orderedSame }
        if ra != rb { return ra < rb ? .orderedAscending : .orderedDescending }
        return compareDue(a, b)
    }

    /// The `due` sort of TasksPage: due date (undated last), then id.
    public static func compareDue(_ a: TaskItem, _ b: TaskItem) -> ComparisonResult {
        let da = a.due ?? "", db = b.due ?? ""
        if da != db {
            if da.isEmpty { return .orderedDescending }
            if db.isEmpty { return .orderedAscending }
            return da < db ? .orderedAscending : .orderedDescending
        }
        if a.id == b.id { return .orderedSame }
        return a.id < b.id ? .orderedAscending : .orderedDescending
    }

    static func sorted(_ tasks: [TaskItem], by compare: (TaskItem, TaskItem) -> ComparisonResult) -> [TaskItem] {
        // Array.prototype.sort is stable; keep input order on ties.
        tasks.enumerated().sorted { a, b in
            let c = compare(a.element, b.element)
            return c == .orderedSame ? a.offset < b.offset : c == .orderedAscending
        }.map(\.element)
    }

    /// `visibleTasks`: the category filter plus the panel sort. Shared with
    /// the placement picker so both offer the same task set.
    public static func visibleTasks(_ tasks: [TaskItem], meta: ProjectMeta, view: CategoryView) -> [TaskItem] {
        sorted(view.filter(tasks, meta: meta), by: compare)
    }

    /// The search of both task lists: case-insensitive substring over title and notes.
    public static func search(_ tasks: [TaskItem], query: String) -> [TaskItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return tasks }
        return tasks.filter { "\($0.title) \($0.notes ?? "")".lowercased().contains(q) }
    }
}

/// What a task row can do. Each maps to one `TaskFlows` mutation.
public enum TaskRowAction: Sendable, Hashable {
    case complete
    /// Opens the snooze menu; each preset is a `snooze(until:)`.
    case snooze
    /// SCHEDULED rows only.
    case unplace
    /// NEW / IN_PROGRESS rows, in the timeline view: drag onto the grid.
    case place
}

/// One pending-task row, shared by the drawer and the tasks page.
public struct TaskRowModel: Sendable, Hashable, Identifiable {
    public var task: TaskItem
    public var id: Int { task.id }
    public var title: String
    /// "45m", "1h 30m"
    public var duration: String
    public var projectName: String
    /// The row's stripe and project dot.
    public var color: String
    public var statusLabel: String
    /// IN_PROGRESS draws in the accent colour.
    public var statusIsInProgress: Bool
    /// "due 2026-10-16", nil when undated.
    public var due: String?
    /// "zzz 2026-10-19", nil when not snoozed.
    public var snoozed: String?
    /// NEW or IN_PROGRESS: SCHEDULED already has a block (unplace it first).
    public var isPlaceable: Bool
    /// Placeable and the host offers dragging: the whole row is the handle and the grip shows.
    public var isDraggable: Bool
    /// The buttons to draw, in order: complete, snooze, then unplace when scheduled.
    public var actions: [TaskRowAction]

    public init(task: TaskItem, meta: ProjectMeta, hasActions: Bool = true, canDrag: Bool = false) {
        self.task = task
        title = task.title
        duration = PanelFormat.duration(task.durationMinutes)
        projectName = meta.name(of: task.projectID)
        color = meta.rowColor(of: task.projectID)
        statusLabel = Copy.Tasks.status(task.status)
        statusIsInProgress = task.status == .inProgress
        due = task.due.flatMap { $0.isEmpty ? nil : Copy.Tasks.due(String($0.prefix(10))) }
        snoozed = task.snoozeUntil.flatMap { $0.isEmpty ? nil : Copy.Tasks.snoozedUntil(String($0.prefix(10))) }
        isPlaceable = task.status == .new || task.status == .inProgress
        isDraggable = canDrag && isPlaceable
        var actions: [TaskRowAction] = []
        if hasActions {
            actions = [.complete, .snooze]
            if task.status == .scheduled { actions.append(.unplace) }
        }
        if isDraggable { actions.append(.place) }
        self.actions = actions
    }
}

/// One priority section of the Priorities tab.
public struct TaskGroupModel: Sendable, Hashable, Identifiable {
    public var priority: Priority
    public var label: String
    public var count: Int
    public var rows: [TaskRowModel]
    public var id: String { priority.rawValue }
}

public enum TaskListTab: String, Sendable, Hashable, CaseIterable {
    case priorities
    case tasks

    public var label: String {
        self == .priorities ? Copy.Tasks.tabPriorities : Copy.Tasks.tabTasks
    }
}

/// The body of either task list.
public enum TaskListContent: Sendable, Hashable {
    case groups([TaskGroupModel])
    case rows([TaskRowModel])
    /// "No pending tasks." or "No matching tasks."
    case empty(String)
}

public enum TaskGrouping {
    /// `PriorityGroups`: one section per priority that has tasks, in priority order.
    public static func groups(_ tasks: [TaskItem], meta: ProjectMeta, hasActions: Bool = true, canDrag: Bool = false) -> [TaskGroupModel] {
        TaskSorting.priorityOrder.compactMap { priority in
            let items = tasks.filter { $0.priority == priority }
            guard !items.isEmpty else { return nil }
            return TaskGroupModel(
                priority: priority,
                label: Copy.Tasks.priority(priority),
                count: items.count,
                rows: items.map { TaskRowModel(task: $0, meta: meta, hasActions: hasActions, canDrag: canDrag) }
            )
        }
    }
}

/// The pending-tasks drawer (TaskPanel.tsx).
public struct TaskPanelModel: Sendable, Hashable {
    public var tab: TaskListTab
    /// The search field shows on the Tasks tab only.
    public var showsSearch: Bool
    /// Goals and habits lead the body on both tabs.
    public var commitments: CommitmentSectionsModel
    public var content: TaskListContent

    /// - Parameters:
    ///   - tasks: /api/tasks, unfiltered.
    ///   - goals, habitScores: already cut to the category view (`CategoryView.filter` on the week payload).
    ///   - viewMode: dragging onto the grid is offered in the timeline only.
    public init(
        tasks: [TaskItem],
        meta: ProjectMeta,
        view: CategoryView,
        tab: TaskListTab = .priorities,
        search: String = "",
        goals: [Goal] = [],
        habitScores: [HabitScore] = [],
        viewMode: WeekViewMode = .timeline
    ) {
        let canDrag = viewMode.allowsPlacement
        let visible = TaskSorting.visibleTasks(tasks, meta: meta, view: view)
        self.tab = tab
        showsSearch = tab == .tasks
        commitments = CommitmentSectionsModel(goals: goals, habitScores: habitScores, meta: meta, canDrag: canDrag)
        switch tab {
        case .priorities:
            let groups = TaskGrouping.groups(visible, meta: meta, canDrag: canDrag)
            content = groups.isEmpty ? .empty(Copy.Tasks.noPending) : .groups(groups)
        case .tasks:
            let searched = TaskSorting.search(visible, query: search)
            content = searched.isEmpty
                ? .empty(Copy.Tasks.noMatching)
                : .rows(searched.map { TaskRowModel(task: $0, meta: meta, canDrag: canDrag) })
        }
    }
}

/// `SortKey` of TasksPage.tsx.
public enum TaskSortKey: String, Sendable, Hashable, CaseIterable {
    case priority
    case due
    case duration

    public var label: String {
        switch self {
        case .priority: Copy.Tasks.sortPriority
        case .due: Copy.Tasks.sortDue
        case .duration: Copy.Tasks.sortDuration
        }
    }
}

/// One entry of the page's project filter.
public struct TaskProjectOption: Sendable, Hashable, Identifiable {
    /// Empty for "All projects".
    public var id: String
    public var label: String
}

/// The full-page tasks view (TasksPage.tsx). No dragging: there is no grid to drop on.
public struct TasksPageModel: Sendable, Hashable {
    public var tab: TaskListTab
    /// Search, project filter and sort show on the Tasks tab only.
    public var showsControls: Bool
    /// "All projects", then every project with a visible task, by id.
    public var projectOptions: [TaskProjectOption]
    public var content: TaskListContent
    /// "Error: ..." above the list when the last fetch failed.
    public var errorLine: String?

    public init(
        tasks: [TaskItem],
        meta: ProjectMeta,
        view: CategoryView,
        tab: TaskListTab = .priorities,
        search: String = "",
        projectFilter: String = "",
        sort: TaskSortKey = .priority,
        error: String? = nil
    ) {
        let visible = view.filter(tasks, meta: meta)
        self.tab = tab
        showsControls = tab == .tasks
        errorLine = error.map(Copy.TopBar.error)
        projectOptions = [TaskProjectOption(id: "", label: Copy.Tasks.allProjects)]
            + Set(visible.map(\.projectID)).sorted().map { TaskProjectOption(id: $0, label: meta[$0]?.name ?? $0) }
        switch tab {
        case .priorities:
            let groups = TaskGrouping.groups(TaskSorting.sorted(visible, by: TaskSorting.compare), meta: meta)
            content = groups.isEmpty ? .empty(Copy.Tasks.noPending) : .groups(groups)
        case .tasks:
            var list = TaskSorting.search(visible, query: search)
            if !projectFilter.isEmpty { list = list.filter { $0.projectID == projectFilter } }
            switch sort {
            case .duration:
                list = TaskSorting.sorted(list) { a, b in
                    a.durationMinutes == b.durationMinutes ? .orderedSame
                        : (a.durationMinutes > b.durationMinutes ? .orderedAscending : .orderedDescending)
                }
            case .due:
                list = TaskSorting.sorted(list, by: TaskSorting.compareDue)
            case .priority:
                list = TaskSorting.sorted(list, by: TaskSorting.compare)
            }
            content = list.isEmpty ? .empty(Copy.Tasks.noMatching) : .rows(list.map { TaskRowModel(task: $0, meta: meta) })
        }
    }
}

/// One entry of a row's snooze menu.
public struct SnoozePreset: Sendable, Hashable, Identifiable {
    public var label: String
    /// A `YYYY-MM-DD` day, or nil to clear the snooze.
    public var until: String?
    public var id: String { label }

    /// `snoozePresets`: tomorrow, the next Monday (never today), and clear.
    public static func presets(now: Date = Date(), timeZone: TimeZone = .current) -> [SnoozePreset] {
        let today = PanelFormat.localISODate(now, timeZone: timeZone)
        // getDay(): 0 = Sunday. ((8 - day) % 7) || 7
        let day = (PanelFormat.weekdayIndex(today) + 1) % 7
        let toMonday = (8 - day) % 7 == 0 ? 7 : (8 - day) % 7
        return [
            SnoozePreset(label: Copy.Tasks.snoozePlusOneDay, until: PanelFormat.addDays(today, 1)),
            SnoozePreset(label: Copy.Tasks.snoozeNextMonday, until: PanelFormat.addDays(today, toMonday)),
            SnoozePreset(label: Copy.Tasks.snoozeClear, until: nil),
        ]
    }
}

/// `useTaskActions`: every action offers undo through the inverse mutation.
public enum TaskFlows {
    /// Complete; undo reopens to the task's prior status (NEW unless it was
    /// SCHEDULED or IN_PROGRESS).
    public static func complete(_ task: TaskItem) -> PanelMutation {
        let reopenTo: TaskStatus = task.status == .scheduled || task.status == .inProgress ? task.status : .new
        return PanelMutation(
            call: .completeTask(id: task.id),
            toast: .info(Copy.Toast.completed(task.title), undo: .reopenTask(id: task.id, status: reopenTo))
        )
    }

    /// Snooze until a day, or clear with nil; undo restores the previous date.
    public static func snooze(_ task: TaskItem, until: String?) -> PanelMutation {
        let message = (until ?? "").isEmpty
            ? Copy.Toast.clearedSnooze(task.title)
            : Copy.Toast.snoozed(task.title, until: until!)
        return PanelMutation(
            call: .snoozeTask(id: task.id, until: until),
            toast: .info(message, undo: .snoozeTask(id: task.id, until: task.snoozeUntil))
        )
    }

    /// Unplace; undo re-places at the old slot when the server reports one.
    public static func unplace(_ task: TaskItem) -> PanelMutation {
        PanelMutation(call: .unplaceTask(id: task.id)) { result in
            var undo: APICall?
            if case let .unplacedTask(unplaced) = result, let was = unplaced.was {
                undo = .placeTask(taskID: task.id, start: was.startAt, end: was.endAt)
            }
            return [.info(Copy.Toast.unplaced(task.title), undo: undo)]
        }
    }

    /// The mutation behind a row action. `.snooze` and `.place` need a
    /// choice first (a preset, a slot) and have their own entry points.
    public static func mutation(for action: TaskRowAction, task: TaskItem) -> PanelMutation? {
        switch action {
        case .complete: complete(task)
        case .unplace: unplace(task)
        case .snooze, .place: nil
        }
    }
}
