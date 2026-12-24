// No React source: every string the terminal pane shows, in one place,
// so the views only draw.

import Foundation

enum TerminalCopy {
    static let windowTitle = "Claude Code"
    static let paneLabel = "Terminal"
    static let pastedIntoClaude = "Pasted into Claude. Press Return there to send it."
    static let claudeNotReady = "Claude is not taking input right now. Nothing was sent."

    // Tabs
    static let newTab = "New Tab"
    static let newClaude = "New Claude Session"
    static let newShell = "New Shell"
    static let continueLast = "Continue Last Conversation"
    static let closeTab = "Close Tab"
    static let renameTab = "Rename Tab…"
    static let moveLeft = "Move Tab Left"
    static let moveRight = "Move Tab Right"
    static let restart = "Restart"
    static let more = "Terminal Actions"
    static let tabNamePlaceholder = "Tab name"

    // Actions
    static let find = "Find…"
    static let clear = "Clear"
    static let bigger = "Bigger Text"
    static let smaller = "Smaller Text"
    static let actualSize = "Actual Size"
    static let popOut = "Move to Its Own Window"
    static let dock = "Dock Beside the Week"
    static let hide = "Hide Terminal"
    static let settings = "Terminal Settings…"
    static let nextTab = "Show Next Tab"
    static let previousTab = "Show Previous Tab"
    static let askWeek = "Ask Claude About This Week…"
    static let askToday = "Ask Claude About Today…"
    static let detachedTitle = "The terminal is in its own window"
    static let detachedBody = "Sessions keep running there."
    static let showWindow = "Show Window"
    static let running = "Running"
    static let askPlaceholder = "What should Claude do? Return sends; empty asks where it stands."
    static let askClaude = "Ask Claude About This…"

    // Empty state
    static let emptyTitle = "Claude Code, beside your week"
    static let emptyBody = "Plan with Claude here and watch the week update as it works."
    static func startsIn(_ directory: String) -> String { "Sessions start in \(directory)" }
    static func commandMissing(_ command: String) -> String {
        "\(command) was not found on your login shell's PATH. Set the command in Terminal Settings."
    }

    // Status banner
    static func exited(_ status: Int32?) -> String {
        switch status {
        case 0?: "Process finished"
        case let code?: "Process exited with status \(code)"
        case nil: "Process ended by a signal"
        }
    }
    static func failed(_ message: String) -> String { "Could not start: \(message)" }
    static let notStarted = "Not started yet"
    static let resume = "Continue the last conversation"
    static let start = "Start"

    // Close confirmation
    static func closeTitle(_ title: String) -> String { "Close \"\(title)\"?" }
    static let closeMessage = "A process is still running in this tab. Closing it ends the process."
    static let cancel = "Cancel"

    // Composer
    static let send = "Send to Claude"
    static let composerCancel = "Cancel"

    // Settings
    static let settingsClaude = "Claude"
    static let settingsDirectory = "Working directory"
    static let settingsChoose = "Choose…"
    static let settingsCommand = "Command"
    static let settingsExtra = "Extra arguments"
    static let settingsExtraHint = "Added to every Claude session, for example --model opus"
    static let settingsSessions = "Sessions"
    static let settingsNewTab = "New tab opens"
    static let settingsRestore = "Reopen tabs at launch"
    static let settingsRestoreHint = "Claude tabs continue their last conversation (claude --continue)."
    static let settingsAppearance = "Appearance"
    static let settingsFont = "Font"
    static let settingsSystemFont = "System Monospaced"
    static let settingsSize = "Size"
    static let settingsScrollback = "Scrollback"
    static func scrollbackLines(_ lines: Int) -> String { "\(lines.formatted()) lines" }
    static let checking = "Looking for the command in your login shell…"
    static func found(_ path: String) -> String { "Found at \(path)" }
    static let kindClaude = "Claude"
    static let kindShell = "Shell"
}
