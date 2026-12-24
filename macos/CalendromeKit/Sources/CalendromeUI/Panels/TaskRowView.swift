// Replaces components/TaskRow.tsx: one pending-task card, shared by the
// drawer and the tasks page, with its Complete / Snooze / Unplace actions.

import SwiftUI
import CalendromeKit

struct TaskRowView: View {
    @Environment(AppContext.self) private var context
    @Environment(AppStore.self) private var store
    @Environment(AppClock.self) private var clock
    @Environment(PlacementDragCoordinator.self) private var drag
    @Environment(\.theme) private var theme

    let row: TaskRowModel
    /// The flat Tasks tab shows the priority the groups would otherwise carry.
    var showsPriority = false

    var body: some View {
        let state = PanelsState.of(context)
        let color = theme.color(hex: row.color)
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if row.isDraggable { GripGlyph(tooltip: Copy.Tasks.gripTooltip) }
                Text(row.title)
                    .textStyle(TextStyles.taskTitle)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Text(row.duration).textStyle(TextStyles.taskDuration).monospacedDigit()
            }
            // `.task-meta` wraps: the actions drop to their own line when the row is narrow.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    meta(color)
                    Spacer(minLength: 4)
                    actions(state)
                }
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        meta(color)
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: 0) {
                        Spacer(minLength: 0)
                        actions(state)
                    }
                }
            }
        }
        .panelCard(color: color, selected: state.selectedTaskID == row.id)
        .contentShape(Rectangle())
        // The whole row is the drag handle (#138); the buttons keep their clicks.
        .placementDragSource(drag, onClick: { state.selectedTaskID = row.id }) {
            row.isDraggable ? .place(row.task, meta: store.meta) : nil
        }
        .contextMenu { menu(state) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(row.accessibilityLabel)
        .accessibilityAddTraits(state.selectedTaskID == row.id ? [.isSelected] : [])
        .accessibilityIdentifier("task.\(row.id)")
        .id(row.id)
    }

    @ViewBuilder private func meta(_ color: Color) -> some View {
        projectChip(color)
        statusChip
        if showsPriority {
            Text(row.priorityLabel).textStyle(TextStyles.taskStatus, color: row.priorityColor).fixedSize()
        }
        if let due = row.due {
            Text(due)
                .textStyle(TextStyles.taskDue, color: row.isOverdue(today: clock.today) ? .stOverspent : nil)
                .fixedSize()
        }
        if let snoozed = row.snoozed {
            Text(snoozed).textStyle(TextStyles.taskDue).fixedSize()
        }
    }

    private func projectChip(_ color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: DesignTokens.Geometry.projectDot, height: DesignTokens.Geometry.projectDot)
            Text(row.projectName).textStyle(TextStyles.taskProject).lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 1)
        .overlay(Capsule().strokeBorder(theme.color(.border), lineWidth: 1))
    }

    private var statusChip: some View {
        Text(row.statusLabel)
            .textStyle(TextStyles.taskStatus, color: row.statusIsInProgress ? .accent : nil)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 7)
            .padding(.vertical, 1)
            .overlay(
                Capsule().strokeBorder(
                    row.statusIsInProgress ? theme.color(DerivedColor.inProgressBorder) : theme.color(.border), lineWidth: 1
                )
            )
    }

    @ViewBuilder private func actions(_ state: PanelsState) -> some View {
        HStack(spacing: 4) {
            ForEach(row.actions, id: \.self) { action in
                switch action {
                case .complete:
                    Button { act { await state.complete(row.task) } } label: {
                        Image(systemName: "checkmark")
                    }
                    .buttonStyle(PanelButtonStyle(compact: true))
                    .help(Copy.Tasks.completeTooltip)
                    .accessibilityLabel(Copy.Tasks.completeTooltip)
                    .accessibilityIdentifier("task.\(row.id).complete")
                case .snooze:
                    Menu {
                        snoozeItems(state)
                    } label: {
                        Image(systemName: "moon.zzz")
                    }
                    .menuStyle(.button)
                    .buttonStyle(PanelButtonStyle(compact: true))
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help(Copy.Tasks.snoozeTooltip)
                    .accessibilityLabel(Copy.Tasks.snoozeTooltip)
                    .accessibilityIdentifier("task.\(row.id).snooze")
                case .unplace:
                    Button { act { await state.unplace(row.task) } } label: {
                        Image(systemName: "eject")
                    }
                    .buttonStyle(PanelButtonStyle(compact: true))
                    .help(Copy.Tasks.unplaceTooltip)
                    .accessibilityLabel(Copy.Tasks.unplaceTooltip)
                    .accessibilityIdentifier("task.\(row.id).unplace")
                case .place:
                    EmptyView()
                }
            }
        }
    }

    @ViewBuilder private func snoozeItems(_ state: PanelsState) -> some View {
        ForEach(state.snoozePresets()) { preset in
            Button(preset.label) { act { await state.snooze(row.task, until: preset.until) } }
                .accessibilityIdentifier("task.\(row.id).snooze.\(preset.id)")
        }
    }

    @ViewBuilder private func menu(_ state: PanelsState) -> some View {
        if row.actions.contains(.complete) {
            Button { act { await state.complete(row.task) } } label: {
                Label(Copy.Native.complete, systemImage: "checkmark")
            }
        }
        if row.actions.contains(.snooze) {
            Menu {
                snoozeItems(state)
            } label: {
                Label(Copy.Native.snoozeMenu, systemImage: "moon.zzz")
            }
        }
        if row.actions.contains(.unplace) {
            Button { act { await state.unplace(row.task) } } label: {
                Label(Copy.Native.unplace, systemImage: "eject")
            }
        }
        Divider()
        AskClaudeButton(.task(row.task))
    }
}

/// The body both task lists share: priority groups, flat rows, or the empty line.
struct TaskListContentView: View {
    let content: TaskListContent

    var body: some View {
        switch content {
        case .groups(let groups):
            ForEach(groups) { group in
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.taskRowGap) {
                    GroupHeading(title: group.label, count: group.count)
                        .padding(.bottom, -DesignTokens.Spacing.taskRowGap + 0)
                    ForEach(group.rows) { TaskRowView(row: $0) }
                }
                .padding(.bottom, DesignTokens.Spacing.taskGroupGap)
                .accessibilityIdentifier("taskGroup.\(group.id)")
            }
        case .rows(let rows):
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.taskRowGap) {
                ForEach(rows) { TaskRowView(row: $0, showsPriority: true) }
            }
        case .empty(let text):
            EmptyLine(text: text).accessibilityIdentifier("tasks.empty")
        }
    }
}

/// `.tp-search`: the filter field of both task lists.
struct SearchField: View {
    @Environment(\.theme) private var theme
    let placeholder: String
    let label: String
    let name: String
    @Binding var text: String
    var focus: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(theme.color(.textMuted))
                .accessibilityHidden(true)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(theme.font(TextStyles.field))
                .foregroundStyle(theme.color(.text))
                .focused(focus)
                .accessibilityLabel(label)
                .accessibilityIdentifier(name)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(theme.color(.textMuted))
                    .accessibilityLabel(Copy.Native.clearSearch)
                    .accessibilityIdentifier("\(name).clear")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(theme.color(.surface3))
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                .strokeBorder(theme.color(focus.wrappedValue ? .accent : .border), lineWidth: 1)
        )
    }
}
