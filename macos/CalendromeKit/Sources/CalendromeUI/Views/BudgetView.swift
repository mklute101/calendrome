// Replaces components/BudgetView.tsx. STUB: the views agent replaces this file.

import SwiftUI
import CalendromeKit

public struct BudgetView: View {
    @Environment(AppStore.self) private var store

    public init() {}

    public var body: some View {
        FeaturePlaceholder("BudgetView", owner: "Views/") {
            Text("envelopes: \(String(describing: store.envelopes.value?.envelopes.count))").textStyle(TextStyles.empty)
        }
        .accessibilityIdentifier("view.BudgetView")
    }
}
