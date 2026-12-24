// Replaces components/WrappedView.tsx. STUB: the views agent replaces this file.

import SwiftUI
import CalendromeKit

public struct WrappedView: View {
    @Environment(AppStore.self) private var store

    public init() {}

    public var body: some View {
        FeaturePlaceholder("WrappedView", owner: "Views/") {
            Text("year: \(String(describing: store.wrapped.value?.year))").textStyle(TextStyles.empty)
        }
        .accessibilityIdentifier("view.WrappedView")
    }
}
