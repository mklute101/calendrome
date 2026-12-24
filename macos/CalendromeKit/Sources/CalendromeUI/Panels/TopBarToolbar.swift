// Replaces components/TopBar.tsx and the per-view header controls. STUB:
// the panels agent replaces this file. The top bar is the window toolbar,
// so the slot is ToolbarContent, not a view.

import SwiftUI
import CalendromeKit

public struct TopBarToolbar: ToolbarContent {
    @Environment(AppStore.self) private var store
    @Environment(WindowLayout.self) private var layout

    public init() {}

    public var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { store.showPreviousWeek() } label: { Image(systemName: "chevron.left") }
                .help(Copy.TopBar.previousWeek)
                .accessibilityLabel(Copy.TopBar.previousWeek)
                .accessibilityIdentifier("topbar.previous")
            Button { store.showNextWeek() } label: { Image(systemName: "chevron.right") }
                .help(Copy.TopBar.nextWeek)
                .accessibilityLabel(Copy.TopBar.nextWeek)
                .accessibilityIdentifier("topbar.next")
            Button(Copy.TopBar.today) { store.showToday() }
                .accessibilityIdentifier("topbar.today")
        }
        ToolbarItem(placement: .principal) {
            Text(WeekNavigation.label(for: store.week.value))
                .monospacedDigit()
                .accessibilityIdentifier("topbar.week")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Picker(Copy.TopBar.categoryLabel, selection: Bindable(store).categoryView) {
                ForEach(CategorySegment.topBar(active: store.categoryView)) { segment in
                    Text(segment.label).tag(segment.view)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("topbar.category")
            Toggle(isOn: Bindable(layout).taskPanelOpen) {
                Label(Copy.TopBar.tasksButton, systemImage: "checklist")
            }
            .help(Copy.TopBar.tasksButtonTooltip)
            .accessibilityIdentifier("topbar.tasks")
            Toggle(isOn: Bindable(layout).terminalVisible) {
                Label("Terminal", systemImage: "terminal")
            }
            .help("Show or hide the terminal")
            .accessibilityIdentifier("topbar.terminal")
        }
    }
}
