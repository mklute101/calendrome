// Replaces components/TasksPage.tsx: the route's root. The page itself is
// Panels/TasksPageContent.swift, which shares the task rows and their
// actions with the drawer.

import SwiftUI
import CalendromeKit

public struct TasksPageView: View {
    public init() {}

    public var body: some View {
        TasksPageContent()
            .accessibilityIdentifier("view.TasksPageView")
    }
}
