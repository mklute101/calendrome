// No React source: the command palette, drawn over the window while
// `WindowLayout.paletteOpen`. STUB: the shell agent replaces this file.
// Rows are `commands.search(query)`; run one with `commands.perform(id)`.

import SwiftUI
import CalendromeKit

public struct CommandPaletteView: View {
    @Environment(CommandRegistry.self) private var commands
    @Environment(WindowLayout.self) private var layout

    public init() {}

    public var body: some View {
        FeaturePlaceholder("CommandPaletteView", owner: "Shell/") {
            ForEach(commands.search("").prefix(8)) { command in
                Button(command.title) {
                    layout.paletteOpen = false
                    commands.perform(command.id)
                }
                .buttonStyle(.plain)
                .textStyle(TextStyles.menuItem)
                .accessibilityIdentifier("palette.\(command.id)")
            }
        }
        .frame(width: 520, height: 300)
        .accessibilityIdentifier("commandPalette")
    }
}
