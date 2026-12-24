// Replaces components/TasksPage.tsx. STUB: the views agent replaces this file.

import SwiftUI
import CalendromeKit

public struct TasksPageView: View {
    @Environment(AppStore.self) private var store

    public init() {}

    public var body: some View {
        FeaturePlaceholder("TasksPageView", owner: "Views/") {
            Text("tasks: \(String(describing: store.tasks.value?.count))").textStyle(TextStyles.empty)
        }
        .accessibilityIdentifier("view.TasksPageView")
    }
}
