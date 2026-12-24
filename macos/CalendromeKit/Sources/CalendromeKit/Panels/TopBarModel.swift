// Port of src/gui/app/components/TopBar.tsx and the header each view puts
// in it (WeekView.tsx, BudgetView.tsx, InsightsView.tsx, App.tsx for tasks).

import Foundation

public struct ThemeButtonModel: Sendable, Hashable {
    public var pref: ThemePref
    /// "Auto", "Light", "Dark"
    public var label: String
    /// "Theme: Auto — click to change"
    public var tooltip: String
    /// "Theme: Auto"
    public var accessibilityLabel: String
    /// What a click switches to.
    public var next: ThemePref

    public init(_ pref: ThemePref) {
        self.pref = pref
        label = pref.label
        tooltip = Copy.TopBar.themeTooltip(pref)
        accessibilityLabel = Copy.TopBar.themeLabel(pref)
        next = pref.next
    }
}

/// The shared header: brand, view tabs, the view's centre, and the
/// right-hand cluster (Work/All, theme, view-specific buttons).
public struct TopBarModel: Sendable, Hashable {
    public var brand: String
    public var route: AppRoute
    public var tabs: [RouteTab]
    public var categories: [CategorySegment]
    public var theme: ThemeButtonModel

    /// The centre of the bar.
    public enum Center: Sendable, Hashable {
        /// Week, budget, insights: ‹ label › Today.
        case weekNavigation(label: String, previous: String, next: String)
        /// The tasks page: a fixed title.
        case title(String)
        /// Wrapped draws its own chrome.
        case none
    }
    public var center: Center

    /// Week view only: the calendar import badge beside Today.
    public var syncBadge: SyncBadgeModel?
    /// Week view only: Timeline / Compact.
    public var layouts: [LayoutSegment]
    /// Week view only: the Tasks drawer toggle. Budget: the Recent Moves toggle.
    public var trailingButton: TrailingButton?
    /// "Error: ..." under the bar when the view's last fetch failed.
    public var errorLine: String?

    public struct LayoutSegment: Sendable, Hashable, Identifiable {
        public var mode: WeekViewMode
        public var label: String
        public var isActive: Bool
        public var id: String { mode.rawValue }
    }

    public struct TrailingButton: Sendable, Hashable {
        public var label: String
        public var tooltip: String
        public var isActive: Bool
    }

    /// - Parameters:
    ///   - week: the Monday the cross-view links carry.
    ///   - data: the week payload, for the week view's label and sync badge.
    public init(
        route: AppRoute,
        week: String,
        view: CategoryView,
        theme: ThemePref,
        data: WeekPayload? = nil,
        viewMode: WeekViewMode = .timeline,
        panelOpen: Bool = false,
        error: String? = nil,
        now: Date = Date()
    ) {
        brand = Copy.TopBar.brand
        self.route = route
        tabs = RouteTab.tabs(active: route, week: week)
        categories = CategorySegment.topBar(active: view)
        self.theme = ThemeButtonModel(theme)
        errorLine = error.map(Copy.TopBar.error)
        syncBadge = nil
        layouts = []
        trailingButton = nil
        let nav = WeekNavigation(weekStart: week)
        switch route {
        case .week:
            center = .weekNavigation(label: WeekNavigation.label(for: data), previous: nav.previous, next: nav.next)
            syncBadge = data.map { SyncBadgeModel(lastSync: $0.lastSync, now: now) }
            layouts = [WeekViewMode.timeline, .compact].map { LayoutSegment(mode: $0, label: $0.label, isActive: $0 == viewMode) }
            trailingButton = TrailingButton(label: Copy.TopBar.tasksButton, tooltip: Copy.TopBar.tasksButtonTooltip, isActive: panelOpen)
        case .budget:
            center = .weekNavigation(label: nav.label, previous: nav.previous, next: nav.next)
            trailingButton = TrailingButton(label: Copy.Budget.recentMoves, tooltip: Copy.Budget.recentMovesTooltip, isActive: panelOpen)
        case .insights:
            center = .weekNavigation(label: nav.label, previous: nav.previous, next: nav.next)
        case .tasks:
            center = .title(Copy.TopBar.tasksPageTitle)
        case .wrapped:
            center = .none
        }
    }
}
