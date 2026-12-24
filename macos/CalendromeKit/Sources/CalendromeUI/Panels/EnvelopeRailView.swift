// Replaces components/EnvelopeRail.tsx. STUB: the panels agent replaces
// this file. The rail owns its width: 232pt open, a 34pt strip collapsed.

import SwiftUI
import CalendromeKit

public struct EnvelopeRailView: View {
    @Environment(AppStore.self) private var store

    public init() {}

    public var body: some View {
        let envelopes = store.week.value?.envelopes ?? []
        FeaturePlaceholder(store.railCollapsed ? "Rail" : "EnvelopeRailView", owner: store.railCollapsed ? "" : "Panels/") {
            if !store.railCollapsed {
                Text("\(envelopes.count) envelopes").textStyle(TextStyles.rail)
            }
        }
        .frame(width: store.railCollapsed ? DesignTokens.Geometry.railCollapsedWidth : DesignTokens.Geometry.railWidth)
        .accessibilityIdentifier("envelopeRail")
    }
}
