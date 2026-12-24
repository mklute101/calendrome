// Replaces components/TaskPanel.tsx: the pending-tasks drawer beside the
// week. Goals and habits lead; then the priority groups or the searchable
// flat list. Rows drag onto the timeline (TaskRowView, CommitmentSectionsView).

import SwiftUI
import CalendromeKit

public struct TaskPanelView: View {
    @Environment(AppContext.self) private var context
    @Environment(AppStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(WindowLayout.self) private var layout
    @Environment(\.theme) private var theme
    @FocusState private var searchFocused: Bool
    @FocusState private var listFocused: Bool

    public init() {}

    public var body: some View {
        let state = PanelsState.of(context)
        @Bindable var bindable = state
        VStack(spacing: 0) {
            head
            theme.color(.border).frame(height: 1)
            tabs(state)
            theme.color(.border).frame(height: 1)
            if let model = state.taskPanelModel() {
                if model.showsSearch {
                    SearchField(
                        placeholder: Copy.Tasks.searchPlaceholder, label: Copy.Native.filterLabel,
                        name: "taskPanel.search", text: $bindable.taskSearch, focus: $searchFocused
                    )
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(theme.color(.surface2))
                }
                list(model, state)
            } else {
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.color(.surface))
        .onChange(of: state.searchFocusRequest) { searchFocused = true }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Copy.Tasks.panelTitle)
        .accessibilityIdentifier("taskPanel")
    }

    private var head: some View {
        HStack(spacing: 6) {
            Text(Copy.Tasks.panelTitle).textStyle(TextStyles.panelTitle)
            Spacer(minLength: 0)
            Button { router.go(.tasks) } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
            }
            .buttonStyle(PanelButtonStyle(compact: true))
            .help(Copy.Tasks.openFullPageTooltip)
            .accessibilityLabel(Copy.Tasks.openFullPageTooltip)
            .accessibilityIdentifier("taskPanel.expand")
            Button { layout.taskPanelOpen = false } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(PanelButtonStyle(compact: true))
            .help(Copy.Native.closePanel)
            .accessibilityLabel(Copy.Tasks.closeLabel)
            .accessibilityIdentifier("taskPanel.close")
        }
        .padding(EdgeInsets(DesignTokens.Spacing.panelHeadPadding))
    }

    private func tabs(_ state: PanelsState) -> some View {
        HStack(spacing: 6) {
            TaskTabPicker(tab: Bindable(state).taskTab, name: "taskPanel.tabs")
            Spacer(minLength: 0)
        }
        .padding(EdgeInsets(DesignTokens.Spacing.panelHeadPadding))
    }

    private func list(_ model: TaskPanelModel, _ state: PanelsState) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    CommitmentSectionsView(model: model.commitments)
                    TaskListContentView(content: model.content)
                }
                .padding(DesignTokens.Spacing.panelBodyPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(theme.color(.surface2))
            .taskListKeys(state, focus: $listFocused)
            .onChange(of: state.selectedTaskID) { _, id in
                if let id { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id, anchor: .center) } }
            }
        }
    }
}

/// Priorities / Tasks, as `.nav-btn` tabs.
struct TaskTabPicker: View {
    @Binding var tab: TaskListTab
    let name: String

    var body: some View {
        HStack(spacing: 6) {
            ForEach(TaskListTab.allCases, id: \.self) { item in
                Button(item.label) { tab = item }
                    .buttonStyle(PanelButtonStyle(active: tab == item))
                    .accessibilityAddTraits(tab == item ? [.isSelected] : [])
                    .accessibilityIdentifier("\(name).\(item.rawValue)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Copy.Native.tabsLabel)
    }
}

extension View {
    /// Keyboard for a task list: arrows walk the rows, Return completes,
    /// Delete unplaces. A click on the list takes the focus.
    func taskListKeys(_ state: PanelsState, focus: FocusState<Bool>.Binding) -> some View {
        self
            .focusable()
            .focused(focus)
            .focusEffectDisabled()
            .onKeyPress(.downArrow) {
                state.stepSelection(1)
                return .handled
            }
            .onKeyPress(.upArrow) {
                state.stepSelection(-1)
                return .handled
            }
            .onKeyPress(.return) {
                guard let task = state.selectedTask else { return .ignored }
                act { await state.complete(task) }
                return .handled
            }
            .onKeyPress(.delete) {
                guard let task = state.selectedTask, task.status == .scheduled else { return .ignored }
                act { await state.unplace(task) }
                return .handled
            }
            .onKeyPress(.escape) {
                guard state.selectedTaskID != nil else { return .ignored }
                state.selectedTaskID = nil
                return .handled
            }
            .onChange(of: state.selectedTaskID) { _, id in
                if id != nil { focus.wrappedValue = true }
            }
    }
}
