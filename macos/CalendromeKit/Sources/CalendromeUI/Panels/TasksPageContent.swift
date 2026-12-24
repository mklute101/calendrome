// Replaces components/TasksPage.tsx: the full-page tasks view. Same rows
// and actions as the drawer, plus the project filter and the sort; no
// dragging, since there is no grid to drop on. `TasksPageView` (Views/)
// is the route's root and draws this.

import SwiftUI
import CalendromeKit

public struct TasksPageContent: View {
    @Environment(AppContext.self) private var context
    @Environment(\.theme) private var theme
    @FocusState private var searchFocused: Bool
    @FocusState private var listFocused: Bool

    public init() {}

    public var body: some View {
        let state = PanelsState.of(context)
        ScrollViewReader { proxy in
            ScrollView {
                if let model = state.tasksPageModel() {
                    VStack(alignment: .leading, spacing: 16) {
                        if let error = model.errorLine {
                            EmptyLine(text: error).accessibilityIdentifier("tasksPage.error")
                        }
                        TaskTabPicker(tab: Bindable(state).pageTab, name: "tasksPage.tabs")
                        if model.showsControls { controls(model, state) }
                        VStack(alignment: .leading, spacing: 0) {
                            TaskListContentView(content: model.content)
                        }
                    }
                    .frame(maxWidth: DesignTokens.Geometry.pageMaxWidth, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .frame(maxWidth: .infinity)
                }
            }
            .taskListKeys(state, focus: $listFocused)
            .onChange(of: state.selectedTaskID) { _, id in
                if let id { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id, anchor: .center) } }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.color(.bg))
        .onChange(of: state.searchFocusRequest) { searchFocused = true }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Copy.TopBar.tasksPageTitle)
        .accessibilityIdentifier("tasksPage")
    }

    private func controls(_ model: TasksPageModel, _ state: PanelsState) -> some View {
        @Bindable var state = state
        return HStack(spacing: 8) {
            SearchField(
                placeholder: Copy.Tasks.searchPlaceholder, label: Copy.Native.filterLabel,
                name: "tasksPage.search", text: $state.pageSearch, focus: $searchFocused
            )
            .frame(minWidth: 180, maxWidth: .infinity)
            Picker(Copy.Native.projectFilterLabel, selection: $state.pageProject) {
                ForEach(model.projectOptions) { option in
                    Text(option.label).tag(option.id)
                }
            }
            .labelsHidden()
            .fixedSize()
            .accessibilityLabel(Copy.Native.projectFilterLabel)
            .accessibilityIdentifier("tasksPage.project")
            Picker(Copy.Native.sortLabel, selection: $state.pageSort) {
                ForEach(TaskSortKey.allCases, id: \.self) { key in
                    Text(key.label).tag(key)
                }
            }
            .labelsHidden()
            .fixedSize()
            .accessibilityLabel(Copy.Native.sortLabel)
            .accessibilityIdentifier("tasksPage.sort")
        }
    }
}
