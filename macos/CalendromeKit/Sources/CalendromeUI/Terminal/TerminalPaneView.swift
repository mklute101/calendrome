// No React source: the embedded Claude Code terminal (plan item 3).
// STUB: the terminal agent replaces this file with a SwiftTerm-backed
// pane that implements `TerminalBridge`.

import SwiftUI
import CalendromeKit

public struct TerminalPaneView: View {
    @Environment(AppContext.self) private var context

    public init() {}

    public var body: some View {
        FeaturePlaceholder("TerminalPaneView", owner: "Terminal/") {
            Text("\(context.endpoint.claudeCommand) in \(context.endpoint.claudeDirectory.path)")
                .textStyle(TextStyles.empty)
            if let pending = context.terminal as? PendingTerminalBridge {
                ForEach(Array(pending.requests.enumerated()), id: \.offset) { _, request in
                    Text(String(describing: request)).textStyle(TextStyles.blockMeta)
                }
            }
        }
        .accessibilityIdentifier("terminalPane")
    }
}
