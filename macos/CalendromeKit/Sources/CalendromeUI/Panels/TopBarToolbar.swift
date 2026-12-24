// Replaces components/TopBar.tsx, SyncBadge.tsx and the header controls
// WeekView.tsx puts in it. The top bar is the window toolbar, so the slot
// is ToolbarContent; the route tabs are the sidebar.

import SwiftUI
import CalendromeKit

public struct TopBarToolbar: ToolbarContent {
    @Environment(AppStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(AppClock.self) private var clock
    @Environment(WindowLayout.self) private var layout

    public init() {}

    private var model: TopBarModel {
        TopBarModel(
            route: router.destination.route, week: store.weekStart, view: store.categoryView,
            theme: store.themePref, data: store.week.value, viewMode: store.viewMode,
            panelOpen: layout.taskPanelOpen, error: store.week.error, now: clock.now
        )
    }

    public var body: some ToolbarContent {
        let model = model
        ToolbarItemGroup(placement: .navigation) {
            if case .weekNavigation = model.center {
                Button { store.showPreviousWeek() } label: { Image(systemName: "chevron.left") }
                    .help(Copy.TopBar.previousWeek)
                    .accessibilityLabel(Copy.TopBar.previousWeek)
                    .accessibilityIdentifier("topbar.previous")
                Button { store.showNextWeek() } label: { Image(systemName: "chevron.right") }
                    .help(Copy.TopBar.nextWeek)
                    .accessibilityLabel(Copy.TopBar.nextWeek)
                    .accessibilityIdentifier("topbar.next")
                Button(Copy.TopBar.today) { store.showToday() }
                    .help(Copy.TopBar.today)
                    .accessibilityIdentifier("topbar.today")
            }
        }
        ToolbarItem(placement: .principal) {
            TopBarCenter(model: model)
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Picker(Copy.TopBar.categoryLabel, selection: Bindable(store).categoryView) {
                ForEach(model.categories) { segment in
                    Text(segment.label).tag(segment.view).help(segment.tooltip)
                }
            }
            .pickerStyle(.segmented)
            .help(model.categories.first { $0.isActive }?.tooltip ?? Copy.TopBar.categoryLabel)
            .accessibilityLabel(Copy.TopBar.categoryLabel)
            .accessibilityIdentifier("topbar.category")
        }
        // A toolbar that runs out of room drops its last items first.
        // The pane toggles are the window's layout controls, so they sit
        // before the layout picker and the theme menu, which go to the
        // overflow menu ahead of them in a narrow window.
        ToolbarItemGroup(placement: .primaryAction) {
            if let button = model.trailingButton, model.route == .week {
                Toggle(isOn: Bindable(layout).taskPanelOpen) {
                    Label(button.label, systemImage: "checklist")
                }
                .help(button.tooltip)
                .accessibilityIdentifier("topbar.tasks")
            }
            Toggle(isOn: Bindable(layout).terminalVisible) {
                Label(Copy.Native.terminal, systemImage: "terminal")
            }
            .help(Copy.Native.terminalTooltip)
            .accessibilityIdentifier("topbar.terminal")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            if !model.layouts.isEmpty {
                Picker(Copy.TopBar.layoutLabel, selection: layoutSelection) {
                    ForEach(model.layouts) { segment in
                        Image(systemName: segment.mode == .timeline ? "calendar.day.timeline.left" : "square.grid.3x1.below.line.grid.1x2")
                            .accessibilityLabel(segment.label)
                            .help(segment.label)
                            .tag(segment.mode)
                    }
                }
                .pickerStyle(.segmented)
                .help(Copy.TopBar.layoutLabel)
                .accessibilityLabel(Copy.TopBar.layoutLabel)
                .accessibilityIdentifier("topbar.layout")
            }

            Menu {
                Picker(Copy.Native.themeMenu, selection: Bindable(store).themePref) {
                    ForEach(ThemePref.order, id: \.self) { pref in
                        Text(pref.label).tag(pref)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Label(model.theme.accessibilityLabel, systemImage: symbol(model.theme.pref))
            }
            .help(model.theme.accessibilityLabel)
            .accessibilityLabel(model.theme.accessibilityLabel)
            .accessibilityIdentifier("topbar.theme")
        }
    }

    /// Timeline / Compact is the route itself, so history and deep links follow.
    private var layoutSelection: Binding<WeekViewMode> {
        Binding(
            get: { store.viewMode },
            set: { mode in router.go(mode == .compact ? .compact : .timeline) }
        )
    }

    private func symbol(_ pref: ThemePref) -> String {
        switch pref {
        case .auto: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .dark: "moon"
        }
    }
}

/// The middle of the bar: the week on show and the sync badge, or the page title.
struct TopBarCenter: View {
    let model: TopBarModel

    var body: some View {
        switch model.center {
        case .weekNavigation(let label, _, _):
            HStack(spacing: 8) {
                Text(label)
                    .textStyle(TextStyles.weekLabel)
                    .monospacedDigit()
                    .frame(minWidth: DesignTokens.Geometry.weekLabelMinWidth)
                    .accessibilityIdentifier("topbar.week")
                if let badge = model.syncBadge { SyncBadgeView(model: badge) }
            }
        case .title(let title):
            Text(title).textStyle(TextStyles.panelTitle).accessibilityIdentifier("topbar.title")
        case .none:
            EmptyView()
        }
    }
}

/// SyncBadge.tsx: when the calendar was last imported, amber when stale, red with warnings.
struct SyncBadgeView: View {
    @Environment(\.theme) private var theme
    let model: SyncBadgeModel

    var body: some View {
        Text(model.text)
            .textStyle(TextStyles.syncBadge, color: model.tone.color)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 9)
            .padding(.vertical, 2)
            .background(theme.color(.surface))
            .clipShape(Capsule())
            .overlay(Capsule().strokeBorder(model.tone.border.map { theme.color($0) } ?? theme.color(.border), lineWidth: 1))
            .help(model.tooltip)
            .accessibilityLabel(model.text)
            .accessibilityHint(model.tooltip)
            .accessibilityIdentifier("topbar.sync")
    }
}
