// The app target's only source: everything lives in the CalendromeUI
// package (macos/CalendromeKit). Replaces src-tauri/src/main.rs.

import SwiftUI
import CalendromeUI

@main
struct CalendromeApp: App {
    @NSApplicationDelegateAdaptor(CalendromeAppDelegate.self) private var delegate

    var body: some Scene {
        CalendromeScenes(context: delegate.context)
    }
}
