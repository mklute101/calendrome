// Port of the Work/All category view: the `categoryView` pref in
// src/gui/app/App.tsx, `filterWeekData` in lib/weekdays.ts, `visibleTasks`
// in components/TaskPanel.tsx and the `visible` predicate in InsightsView.tsx.
//
// The server returns everything; the client drops what should not show.
// "work" is the default so a casual screen-share never leaks personal items.

import Foundation

/// The active category view: `"all"`, or one category id (`"work"` by default).
public struct CategoryView: Sendable, Hashable, RawRepresentable {
    public var rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    /// The screen-share-safe default.
    public static let work = CategoryView(rawValue: "work")
    public static let all = CategoryView(rawValue: "all")
    public static let `default` = work

    /// The pref key, kept from the SPA's localStorage.
    public static let storageKey = "calendrome-category-view"

    /// `usePref`: an absent or empty stored value falls back to work.
    public init(stored: String?) {
        self = (stored ?? "").isEmpty ? .default : CategoryView(rawValue: stored!)
    }

    public var isAll: Bool { rawValue == "all" }

    /// The category id this view shows; meaningless for `all`.
    public var id: String { rawValue }

    /// The `category` query of /api/wrapped: nil for all.
    public var wrappedCategory: String? { isAll ? nil : rawValue }

    /// Rows that always belong to a project (tasks in the panel, envelopes,
    /// block projects): shown when the project's category matches.
    public func shows(projectID: String, meta: ProjectMeta) -> Bool {
        isAll || meta.category(of: projectID) == rawValue
    }

    /// Week-payload and insights rows: unassigned (no project) items always show.
    public func showsOptional(projectID: String?, meta: ProjectMeta) -> Bool {
        guard !isAll, let projectID, !projectID.isEmpty else { return true }
        return meta.category(of: projectID) == rawValue
    }

    /// `filterWeekData`: the /api/week payload cut down to this view.
    /// Envelopes, supply and availability pass through untouched, as in the SPA
    /// (the rail filters envelopes itself with `Envelopes.filter`).
    public func filter(_ data: WeekPayload, meta: ProjectMeta) -> WeekPayload {
        if isAll { return data }
        var out = data
        out.tasks = data.tasks.filter { showsOptional(projectID: $0.projectID, meta: meta) }
        out.habitInstances = data.habitInstances.filter { showsOptional(projectID: $0.projectID, meta: meta) }
        out.placements = data.placements.filter { showsOptional(projectID: $0.projectID, meta: meta) }
        out.timeLogs = data.timeLogs.filter { showsOptional(projectID: $0.projectID, meta: meta) }
        out.calendarEvents = data.calendarEvents.filter { showsOptional(projectID: $0.projectID, meta: meta) }
        out.budgets = data.budgets.filter { showsOptional(projectID: $0.projectID, meta: meta) }
        out.goals = data.goals.filter { showsOptional(projectID: $0.projectID, meta: meta) }
        out.habitScores = data.habitScores.filter { showsOptional(projectID: $0.projectID, meta: meta) }
        // `(data.agent_lane ?? []).filter(...)`: the SPA always yields an array.
        out.agentLane = (data.agentLane ?? []).filter { showsOptional(projectID: $0.projectID, meta: meta) }
        return out
    }

    /// The category filter of `visibleTasks` and TasksPage, without the sort.
    public func filter(_ tasks: [TaskItem], meta: ProjectMeta) -> [TaskItem] {
        isAll ? tasks : tasks.filter { meta.category(of: $0.projectID) == rawValue }
    }
}

/// The Work / All segment of the top bar and the Wrapped bar.
public struct CategorySegment: Sendable, Hashable, Identifiable {
    public var view: CategoryView
    public var label: String
    public var tooltip: String
    public var isActive: Bool
    public var id: String { view.rawValue }

    /// TopBar.tsx: Work, All.
    public static func topBar(active: CategoryView) -> [CategorySegment] {
        [
            CategorySegment(view: .work, label: Copy.TopBar.work, tooltip: Copy.TopBar.workTooltip, isActive: active == .work),
            CategorySegment(view: .all, label: Copy.TopBar.all, tooltip: Copy.TopBar.allTooltip, isActive: active == .all),
        ]
    }

    /// WrappedView.tsx: same segment, shorter tooltips.
    public static func wrapped(active: CategoryView) -> [CategorySegment] {
        [
            CategorySegment(view: .work, label: Copy.TopBar.work, tooltip: Copy.Wrapped.workTooltip, isActive: active == .work),
            CategorySegment(view: .all, label: Copy.TopBar.all, tooltip: Copy.Wrapped.allTooltip, isActive: active == .all),
        ]
    }
}

/// `ViewMode` of App.tsx. Timeline is the interactive default; compact is a
/// read-only overview with no placement affordances.
public enum WeekViewMode: String, Sendable, Hashable, CaseIterable {
    case timeline
    case compact

    public static let storageKey = "calendrome-view"

    /// `usePref('calendrome-view', 'timeline')`: a stored 'compact' is respected.
    public init(stored: String?) {
        self = stored.flatMap(WeekViewMode.init(rawValue:)) ?? .timeline
    }

    public var label: String {
        switch self {
        case .timeline: Copy.TopBar.timeline
        case .compact: Copy.TopBar.compact
        }
    }

    /// Drag-to-place and rail block drags exist in the timeline only.
    public var allowsPlacement: Bool { self == .timeline }
}

/// The envelope rail's collapsed pref (`RAIL_KEY` in WeekView.tsx).
public enum RailPref {
    public static let storageKey = "calendrome-rail"
    public static let collapsedValue = "collapsed"
    public static let openValue = "open"

    public static func isCollapsed(stored: String?) -> Bool {
        stored == collapsedValue
    }

    public static func storedValue(collapsed: Bool) -> String {
        collapsed ? collapsedValue : openValue
    }
}
