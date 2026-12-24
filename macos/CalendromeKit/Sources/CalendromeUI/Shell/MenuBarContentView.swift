// No React source: the menu bar extra. STUB: the shell agent replaces
// this file. Both views read `store.nowPlaying` and nothing else.

import SwiftUI
import CalendromeKit

/// The menu bar item itself: an icon, plus the current block when there is one.
public struct MenuBarLabelView: View {
    @Environment(AppStore.self) private var store

    public init() {}

    public var body: some View {
        if let title = store.nowPlaying.menuBarTitle {
            Label(title, systemImage: "calendar.day.timeline.left").labelStyle(.titleAndIcon)
        } else {
            Image(systemName: "calendar.day.timeline.left")
                .accessibilityLabel(Copy.TopBar.brand)
        }
    }
}

/// What opens under it.
public struct MenuBarContentView: View {
    @Environment(AppStore.self) private var store

    public init() {}

    public var body: some View {
        let playing = store.nowPlaying
        FeaturePlaceholder("MenuBarContentView", owner: "Shell/") {
            Text(playing.currentTitle.map { "\($0) · \(playing.currentDetail ?? "")" } ?? "No block right now")
                .textStyle(TextStyles.taskTitle)
            Text(playing.nextLine ?? "Nothing else scheduled").textStyle(TextStyles.empty)
        }
        .frame(width: 300, height: 110)
        .accessibilityIdentifier("menuBar")
    }
}
