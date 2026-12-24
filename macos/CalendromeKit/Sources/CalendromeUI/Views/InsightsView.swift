// Replaces components/InsightsView.tsx. STUB: the views agent replaces this file.

import SwiftUI
import CalendromeKit

public struct InsightsView: View {
    @Environment(AppStore.self) private var store

    public init() {}

    public var body: some View {
        FeaturePlaceholder("InsightsView", owner: "Views/") {
            Text("week: \(String(describing: store.insights.value?.weekStart))").textStyle(TextStyles.empty)
        }
        .accessibilityIdentifier("view.InsightsView")
    }
}
