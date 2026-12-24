// No React source: the strings of the widgets and the App Intents
// (Shortcuts, Spotlight, Siri). Native-only surfaces, so the wording is
// ours; it follows the SPA's vocabulary (block, place, confirm, envelope).

import Foundation

extension Copy {
    public enum Widget {
        // Gallery
        public static let nowNextName = "Now & Next"
        public static let nowNextDescription = "The block you are in, how long is left, and what comes after."
        public static let todayName = "Today"
        public static let todayDescription = "Today's blocks, in order."
        public static let budgetsName = "Budgets"
        public static let budgetsDescription = "This week's envelopes against the hours assigned to them."

        // Now & Next
        public static let now = "Now"
        public static let upNext = "Up next"
        public static let then = "Then"
        public static let free = "Free"
        public static let nothingElseToday = "Nothing else today"
        public static let nothingScheduled = "Nothing scheduled"
        public static func left(_ duration: String) -> String { "\(duration) left" }
        public static func until(_ time: String) -> String { "until \(time)" }
        public static func at(_ time: String) -> String { "at \(time)" }
        public static func thenLine(_ title: String, _ time: String) -> String { "Then \(title) at \(time)" }
        public static func laterLine(_ title: String, _ day: String, _ time: String) -> String { "\(title), \(day) \(time)" }
        public static func dayAndDuration(_ day: String, _ duration: String) -> String { "\(day) · \(duration)" }
        public static func range(_ start: String, _ end: String) -> String { "\(start) – \(end)" }

        // Today
        public static func dayLabel(_ day: String, _ date: String) -> String { "\(day), \(date)" }
        public static func blockCount(_ n: Int, _ hours: String) -> String { "\(n) block\(Copy.plural(n)) · \(hours)" }
        public static func more(_ n: Int) -> String { "+\(n) more" }
        public static let nothingToday = "Nothing scheduled today"

        // Budgets
        public static let budgets = "Budgets"
        public static let snoozed = "snoozed"

        // Control Center
        public static let controlName = "Open Week"
        public static let controlDescription = "Opens this week in Calendrome."

        // No data
        public static let openTitle = "Open Calendrome"
        public static let openDetail = "to load this week"
    }

    public enum Intent {
        // Spoken results
        public static func nowOn(_ title: String, _ detail: String, until: String) -> String { "\(title), \(detail), until \(until)." }
        public static let nothingOn = "Nothing is on right now."
        public static func next(_ title: String, _ time: String) -> String { "Next is \(title) at \(time)." }
        public static func nextLater(_ title: String, _ day: String, _ time: String) -> String { "Next is \(title), \(day) at \(time)." }
        public static let nothingNext = "Nothing else is scheduled this week."
        public static let nothingToComplete = "Nothing is on right now, so there is nothing to complete."
        public static func meetingNotCompletable(_ title: String) -> String { "“\(title)” is a meeting: confirm it from the week." }
        public static func alreadyConfirmed(_ title: String) -> String { "“\(title)” is already confirmed." }
        public static func unreachable(_ url: String) -> String { "The Calendrome server at \(url) is not answering." }
        public static let notFound = "That is no longer on the list."
        public static func completed(_ title: String) -> String { "“\(title)” is done." }
        public static let planUnavailable = "The Calendrome terminal is not available."
        public static let planStarted = "Planning session started in the Calendrome terminal."
        public static func focusSet(_ view: String) -> String { "Calendrome shows \(view)." }
        public static let focusWork = "work only"
        public static let focusAll = "everything"
    }
}
