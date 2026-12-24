// Port of src/gui/app/lib/picker-rows.ts and components/PlacePicker.tsx,
// plus the four place flows of components/WeekView.tsx (placeTaskAt,
// placeGoalAt, placeHabitAt, placeBlockAt) that a pick or a panel drag ends in.

import Foundation

/// A project offered as a task-less block.
public struct BlockProject: Sendable, Hashable, Identifiable {
    public var projectID: String
    public var name: String
    public var id: String { projectID }

    public init(projectID: String, name: String) {
        self.projectID = projectID
        self.name = name
    }
}

/// `PickerRow`: one placeable thing.
public struct PickerRow: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable, Hashable {
        case task, goal, habit, project

        /// `GROUP_LABEL`
        public var groupLabel: String {
            switch self {
            case .task: Copy.Picker.groupTasks
            case .goal: Copy.Picker.groupGoals
            case .habit: Copy.Picker.groupHabits
            case .project: Copy.Picker.groupProjects
            }
        }
    }

    public enum Item: Sendable, Hashable {
        case task(TaskItem)
        case goal(Goal)
        case habit(HabitScore)
        /// A task-less block against a project.
        case project(BlockProject)

        /// The length it places at; also the slot preview while highlighted.
        public var durationMinutes: Int {
            switch self {
            case let .task(task): task.durationMinutes
            case let .goal(goal): goal.minChunkMinutes ?? PickerRows.defaultGoalBlockMinutes
            case let .habit(habit): habit.durationMinutes
            case .project: PickerRows.projectBlockMinutes
            }
        }
    }

    /// "t-1", "g-7", "h-3", "p-acme"
    public var key: String
    public var title: String
    public var projectID: String
    /// The length placed, and the slot preview drawn while highlighted.
    public var durationMinutes: Int
    public var item: Item
    public var id: String { key }

    public var kind: Kind {
        switch item {
        case .task: .task
        case .goal: .goal
        case .habit: .habit
        case .project: .project
        }
    }

    /// The right-hand text: "2 left" for a habit, the duration otherwise.
    public var detail: String {
        if case let .habit(score) = item { return Copy.Commitments.left(score.remaining) }
        return Format.duration(durationMinutes)
    }
}

public enum PickerRows {
    /// `PROJECT_BLOCK_MINUTES`: default length of a task-less project block.
    public static let projectBlockMinutes = 60
    /// `g.min_chunk_minutes ?? 60`
    public static let defaultGoalBlockMinutes = 60

    /// `pickerRows`: one flat, ordered list: NEW / IN_PROGRESS tasks, the
    /// week's goals, habits still under target, then one block row per
    /// project; narrowed by a case-insensitive substring over the title, the
    /// project name and the project id.
    /// - Parameters:
    ///   - tasks: already filtered to the category view and sorted (`TaskSorting.visibleTasks`).
    ///   - goals, habits: already filtered to the view.
    ///   - projects: `blockProjects`, or empty to offer no block rows.
    public static func rows(
        tasks: [TaskItem],
        goals: [Goal],
        habits: [HabitScore],
        meta: ProjectMeta,
        query: String,
        projects: [BlockProject] = []
    ) -> [PickerRow] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        func matches(_ title: String, _ projectID: String) -> Bool {
            if q.isEmpty { return true }
            let project = meta[projectID]?.name ?? ""
            return "\(title) \(project) \(projectID)".lowercased().contains(q)
        }
        var rows: [PickerRow] = []
        for t in tasks where (t.status == .new || t.status == .inProgress) && matches(t.title, t.projectID) {
            rows.append(PickerRow(key: "t-\(t.id)", title: t.title, projectID: t.projectID, durationMinutes: PickerRow.Item.task(t).durationMinutes, item: .task(t)))
        }
        for g in goals where matches(g.title, g.projectID) {
            rows.append(PickerRow(key: "g-\(g.id)", title: g.title, projectID: g.projectID, durationMinutes: g.minChunkMinutes ?? defaultGoalBlockMinutes, item: .goal(g)))
        }
        for h in habits where h.remaining > 0 && matches(h.title, h.projectID) {
            rows.append(PickerRow(key: "h-\(h.habitID)", title: h.title, projectID: h.projectID, durationMinutes: h.durationMinutes, item: .habit(h)))
        }
        for p in projects where matches(p.name, p.projectID) {
            rows.append(PickerRow(key: "p-\(p.projectID)", title: p.name, projectID: p.projectID, durationMinutes: projectBlockMinutes, item: .project(p)))
        }
        return rows
    }

    /// `blockProjects`: projects under the category view, by name.
    public static func blockProjects(meta: ProjectMeta, view: CategoryView) -> [BlockProject] {
        meta.entries
            .filter { view.isAll || $0.value.categoryID == view.id }
            .map { BlockProject(projectID: $0.key, name: $0.value.name) }
            .sorted { a, b in
                let c = Envelopes.localeCompare(a.name, b.name)
                return c == .orderedSame ? a.projectID < b.projectID : c == .orderedAscending
            }
    }

    /// `stepHighlight`: a wrapping step through the list; -1 when empty.
    public static func stepHighlight(current: Int, delta: Int, length: Int) -> Int {
        if length == 0 { return -1 }
        let base = current < 0 ? (delta > 0 ? -1 : 0) : current
        return (((base + delta) % length) + length) % length
    }
}

/// The clicked, snapped slot a pick places at.
public struct PlaceSlot: Sendable, Hashable {
    /// The local day, `YYYY-MM-DD`.
    public var day: String
    /// The start as the ISO string the request carries (`localDateTimeIso`).
    public var startISO: String
    /// "Oct 14"
    public var dayLabel: String
    /// "9:00 AM"
    public var timeLabel: String

    public init(day: String, startISO: String, zone: ViewerZone = .current) {
        self.day = day
        self.startISO = startISO
        dayLabel = Format.date(day)
        timeLabel = Format.time(startISO, zone: zone)
    }

    /// A slot from a local day and minutes past local midnight. The start
    /// is written as the SPA's `toISOString()` does (`...:00.000Z`).
    public init?(day: String, startMinutes: Int, zone: ViewerZone = .current) {
        guard let startISO = zone.localDateTimeISO(day, minutes: startMinutes) else { return nil }
        self.init(day: day, startISO: startISO, zone: zone)
    }
}

/// The empty-slot placement picker's state (PlacePicker.tsx).
public struct PlacePickerModel: Sendable, Hashable {
    public var query: String
    public var rows: [PickerRow]
    /// Index into `rows`; 0 after every keystroke.
    public var highlight: Int
    /// "Place at Oct 14 9:00 AM"
    public var heading: String

    public init(
        tasks: [TaskItem],
        goals: [Goal],
        habits: [HabitScore],
        meta: ProjectMeta,
        view: CategoryView,
        slot: PlaceSlot,
        query: String = "",
        highlight: Int = 0,
        offersProjectBlocks: Bool = true
    ) {
        self.query = query
        self.highlight = highlight
        heading = Copy.Picker.head(day: slot.dayLabel, time: slot.timeLabel)
        rows = PickerRows.rows(
            tasks: TaskSorting.visibleTasks(tasks, meta: meta, view: view),
            goals: goals,
            habits: habits,
            meta: meta,
            query: query,
            projects: offersProjectBlocks ? PickerRows.blockProjects(meta: meta, view: view) : []
        )
    }

    /// The highlighted row, nil when nothing matches.
    public var current: PickerRow? {
        rows.indices.contains(highlight) ? rows[highlight] : nil
    }

    /// The slot preview's length: the highlighted row's default duration.
    public var previewMinutes: Int? { current?.durationMinutes }

    /// "No match" while a query is typed, "Nothing to place." otherwise; nil when there are rows.
    public var emptyText: String? {
        guard rows.isEmpty else { return nil }
        return query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Copy.Picker.nothingToPlace : Copy.Picker.noMatch
    }

    /// A group heading shows above the first row of each kind.
    public func startsGroup(at index: Int) -> Bool {
        index == 0 || rows[index - 1].kind != rows[index].kind
    }

    /// Arrow keys: +1 down, -1 up, wrapping.
    public mutating func step(_ delta: Int) {
        highlight = PickerRows.stepHighlight(current: highlight, delta: delta, length: rows.count)
    }

    /// Hover highlights too.
    public mutating func hover(_ index: Int) {
        highlight = index
    }

    /// Keyboard handling of the search field. Escape closes; Enter places the highlighted row.
    public enum Key: Sendable, Hashable { case arrowDown, arrowUp, enter, escape }
    public enum KeyOutcome: Sendable, Hashable {
        case none
        case pick(PickerRow)
        case close
    }

    public mutating func handle(_ key: Key) -> KeyOutcome {
        switch key {
        case .arrowDown: step(1); return .none
        case .arrowUp: step(-1); return .none
        case .enter: return current.map(KeyOutcome.pick) ?? .none
        case .escape: return .close
        }
    }

    /// Where the popover goes: the click point, clamped so it stays on screen.
    public static func origin(anchor: (x: Double, y: Double), window: (width: Double, height: Double)) -> (x: Double, y: Double, width: Double, maxHeight: Double) {
        let width = DesignTokens.Geometry.pickerWidth
        let margin = DesignTokens.Geometry.pickerEdgeMargin
        let maxHeight = JSNumber.round(window.height * DesignTokens.Geometry.pickerMaxHeightFraction)
        return (
            max(margin, min(anchor.x, window.width - width - margin)),
            max(margin, min(anchor.y, window.height - maxHeight - margin)),
            width,
            maxHeight
        )
    }
}

/// Placing at a slot with no grid at hand: the request and the toasts of
/// `TimelinePlanner`'s placement plans, without the overlap warning
/// (`warnOverlap` needs the rendered day; `TimelinePlanner.pick` and
/// `.drop` add it).
public enum PlaceFlows {
    /// `placeTaskAt`: undo unplaces the task.
    public static func place(task: TaskItem, at slot: PlaceSlot) -> Mutation {
        TimelinePlanner.place(.task(task), at: slot).mutation
    }

    /// `placeGoalAt`: undo skips the new entry.
    public static func place(goal: Goal, at slot: PlaceSlot, durationMinutes: Int? = nil) -> Mutation {
        TimelinePlanner.place(.goal(goal), at: slot, durationMinutes: durationMinutes).mutation
    }

    /// `placeHabitAt`: undo unplaces the new instance.
    public static func place(habit: HabitScore, at slot: PlaceSlot) -> Mutation {
        TimelinePlanner.place(.habit(habit), at: slot).mutation
    }

    /// `placeBlockAt`: a task-less block against a project or goal; undo skips it.
    public static func placeBlock(
        envelopeType: EnvelopeType,
        envelopeID: String,
        title: String,
        at slot: PlaceSlot,
        durationMinutes: Int = PickerRows.projectBlockMinutes
    ) -> Mutation {
        TimelinePlanner.placeBlock(
            envelopeType: envelopeType, envelopeID: envelopeID, title: title, startISO: slot.startISO,
            when: "\(slot.dayLabel) \(slot.timeLabel)", durationMinutes: durationMinutes, warning: nil
        ).mutation
    }

    /// What picking a row does (`pick` in PlacePicker + the onPick handlers in WeekView).
    public static func place(row: PickerRow, at slot: PlaceSlot) -> Mutation {
        TimelinePlanner.place(row.item, at: slot).mutation
    }

    /// A project or goal row dragged off the envelope rail (`startBlockDrag`):
    /// the block's title and default length. Habits are not draggable from the rail.
    public static func railBlock(for row: BudgetEnvelope, goals: [Goal]) -> (title: String, durationMinutes: Int)? {
        guard row.envelopeType != .habit else { return nil }
        let goal = row.envelopeType == .goal ? goals.first { String($0.id) == row.envelopeID } : nil
        return (row.title, goal?.minChunkMinutes ?? PickerRows.projectBlockMinutes)
    }
}
