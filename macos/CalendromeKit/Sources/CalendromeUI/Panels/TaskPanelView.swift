// Replaces components/TaskPanel.tsx, TaskRow.tsx and CommitmentSections.tsx.
// STUB: the panels agent replaces this file. Its rows already start a
// placement drag, to prove the seam with the timeline.

import SwiftUI
import CalendromeKit

public struct TaskPanelView: View {
    @Environment(AppStore.self) private var store
    @Environment(PlacementDragCoordinator.self) private var drag
    @Environment(\.theme) private var theme

    public init() {}

    public var body: some View {
        let tasks = store.categoryView.filter(store.tasks.value ?? [], meta: store.meta)
        FeaturePlaceholder("TaskPanelView", owner: "Panels/") {
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(tasks) { task in
                        HStack(spacing: 6) {
                            Circle()
                                .fill(theme.color(hex: store.meta.color(of: task.projectID)))
                                .frame(width: DesignTokens.Geometry.projectDot, height: DesignTokens.Geometry.projectDot)
                            Text(task.title).textStyle(TextStyles.taskTitle).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(Format.duration(task.durationMinutes)).textStyle(TextStyles.taskDuration)
                        }
                        .padding(.vertical, 4)
                        .padding(.horizontal, 6)
                        .background(theme.color(.surface2))
                        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.radius))
                        .contentShape(Rectangle())
                        // The seam: a row drags onto the timeline.
                        .placementDragSource(drag) { .place(task, meta: store.meta) }
                        .accessibilityIdentifier("task.\(task.id)")
                    }
                }
            }
        }
        .accessibilityIdentifier("taskPanel")
    }
}
