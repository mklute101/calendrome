// No React source: first-run onboarding, presented as a sheet while
// `WindowLayout.onboardingPresented`. STUB: the shell agent replaces this
// file. Finish with `layout.completeOnboarding()`.

import SwiftUI
import CalendromeKit

public struct OnboardingView: View {
    @Environment(WindowLayout.self) private var layout

    public init() {}

    public var body: some View {
        FeaturePlaceholder("OnboardingView", owner: "Shell/") {
            Text("First run. Rehearse it with --reset-onboarding or a fresh --defaults-suite.")
                .textStyle(TextStyles.empty)
            Button("Done") { layout.completeOnboarding() }
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("onboarding.done")
        }
        .frame(minWidth: 520, minHeight: 360)
        .accessibilityIdentifier("onboarding")
    }
}
