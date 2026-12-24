// No React source: the Settings scene. STUB: the shell agent replaces
// this file. Edits `context.endpoint` and saves it with `save(to:)`.

import SwiftUI
import CalendromeKit

public struct SettingsView: View {
    @Environment(AppContext.self) private var context

    public init() {}

    public var body: some View {
        FeaturePlaceholder("SettingsView", owner: "Shell/") {
            Text("server \(context.endpoint.baseURL.absoluteString) (\(context.endpoint.portOrigin.rawValue))")
                .textStyle(TextStyles.empty)
            Text("claude dir \(context.endpoint.claudeDirectory.path)").textStyle(TextStyles.empty)
        }
        .frame(minWidth: 480, minHeight: 320)
        .accessibilityIdentifier("settings")
    }
}
