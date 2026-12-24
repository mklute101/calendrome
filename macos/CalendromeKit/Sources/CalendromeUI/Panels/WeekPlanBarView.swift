// Replaces components/WeekPlanBar.tsx. STUB: the panels agent replaces
// this file. Renders nothing until the plan loads, as the SPA does.

import SwiftUI
import CalendromeKit

public struct WeekPlanBarView: View {
    @Environment(AppStore.self) private var store

    public init() {}

    public var body: some View {
        if let plan = store.weekPlan.value {
            FeaturePlaceholder("WeekPlanBarView", owner: "Panels/") {
                Text("mode \(plan.mode.rawValue) · locked \(plan.lockedAt ?? "no") · finished \(String(plan.finished))")
                    .textStyle(TextStyles.planBar)
            }
            .frame(height: 64)
            .accessibilityIdentifier("weekPlanBar")
        }
    }
}
