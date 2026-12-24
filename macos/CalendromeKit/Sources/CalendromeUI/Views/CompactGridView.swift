// Replaces components/CompactGrid.tsx. STUB: the views agent replaces this file.

import SwiftUI
import CalendromeKit

public struct CompactGridView: View {
    @Environment(AppStore.self) private var store

    public init() {}

    public var body: some View {
        FeaturePlaceholder("CompactGridView", owner: "Views/") {
            Text("placements: \(String(describing: store.week.value?.placements.count))").textStyle(TextStyles.empty)
        }
        .accessibilityIdentifier("view.CompactGridView")
    }
}
