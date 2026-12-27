// No React source: the words of the native-only surfaces (server states,
// menu bar, notifications, settings, palette, onboarding). Views read
// these; none writes its own sentences.

import Foundation

public enum ShellCopy {
    /// The docs page the GUI server itself serves (website/docs.html, copied by the build).
    public static let docsPath = "/docs.html"
    public static let repositoryURL = URL(string: "https://github.com/mklute101/calendrome")!

    public enum Server {
        public static let checking = "Looking for the calendrome server…"
        public static let starting = "Starting the calendrome server…"
        public static let checkingShort = "Looking for the server…"
        public static let startingShort = "Starting the server…"
        public static func connecting(_ url: String) -> String { "Connecting to \(url)…" }
        public static let connected = "Server connected"
        public static let offline = "Server offline"
        public static let startedHere = "Server started by Calendrome"
        public static let retry = "Try Again"
        public static let openSettings = "Open Settings…"
        public static let copyCommand = "Copy Command"
        public static let showLog = "Show Log"

        public static let noRepositoryTitle = "Calendrome does not know where its server lives"
        public static let noRepositoryDetail =
            "Nothing is answering, and no calendrome checkout is set to start one from. Pick the folder you cloned calendrome into."
        public static let notBuiltTitle = "The server has not been built yet"
        public static func notBuiltDetail(_ script: String) -> String {
            "\(script) is missing. Run npm run build in the calendrome folder, then try again."
        }
        public static let nodeNotFoundTitle = "Node.js was not found"
        public static let nodeNotFoundDetail =
            "The server runs on Node 20 or newer. Calendrome asked your login shell and looked in the usual places (Homebrew, nvm, Volta, mise, asdf) and found no node. Install it, or start the server yourself with npm run gui."
        public static func portBusyTitle(_ port: Int) -> String { "Port \(port) belongs to another program" }
        public static func portBusyDetail(_ port: Int, _ detail: String) -> String {
            "Something is listening on \(port), but it is not calendrome (\(detail)). Quit that program, or choose another port in Settings."
        }
        public static let outdatedTitle = "Restart the server"
        public static func outdatedDetail(_ port: Int, _ detail: String) -> String {
            "The calendrome server on port \(port) is an older build than this app needs (\(detail)). Calendrome did not start it, so it will not stop it. Quit whatever did (npm run gui, a Claude session, another copy of the app), then try again: Calendrome will start its own."
        }
        public static func outdatedOwnDetail(_ port: Int, _ detail: String) -> String {
            "The server Calendrome started on port \(port) is from an older build than this app needs (\(detail)). Restart it to run the current one. Open Claude sessions keep working."
        }
        public static let restart = "Restart Server"
        public static let restarting = "Restarting the server…"
        public static let wouldNotStopTitle = "The server would not stop"
        public static func wouldNotStopDetail(_ pid: Int32) -> String {
            "Calendrome asked its server (process \(pid)) to stop and it is still running. Nothing was forced. Try again, or end that process in Activity Monitor."
        }
        public static let bundleDamagedTitle = "This copy of Calendrome is incomplete"
        public static func bundleDamagedDetail(_ missing: [String]) -> String {
            let list = missing.isEmpty ? "its server folder" : missing.joined(separator: ", ")
            return "The server inside the app is missing \(list). Download Calendrome again and replace this copy. Your database is not in the app and is not affected."
        }
        public static let noDatabaseLocation =
            "No database is chosen and this launch has no Application Support folder to put a new one in. Choose a database file in Settings > Server."
        public static let waitingForSetup = "Waiting for setup to choose a database…"

        // Two databases
        public static let mismatchTitle = "This window is not showing the database Calendrome is set to use"
        public static func mismatchDetail(running: String, configured: String, port: Int) -> String {
            "A server was already running on port \(port) with \(running). Calendrome is set to use \(configured). What you see and change here is the first one."
        }
        public static let mismatchUnchosenTitle = "A server was already running, on its own database"
        public static func mismatchUnchosenDetail(running: String, configured: String, port: Int) -> String {
            "The server on port \(port) has \(running) open. No database has been chosen for Calendrome yet; on its own it would start a new one at \(configured). What you see here is the running one."
        }
        public static let mismatchForeign =
            "Calendrome did not start that server, so it will not stop it. To switch, quit whatever started it and choose Try Again."
        public static let mismatchAdopt = "Use This Database"
        public static let mismatchAdoptHelp = "Set Calendrome to the database the running server has open. Nothing is copied or moved."
        public static let mismatchRestart = "Restart on Mine"
        public static let mismatchRestartHelp = "Restart the server Calendrome started, on the database Calendrome is set to use."

        // An update
        public static let updatedTitle = "The server is from an earlier version of Calendrome"
        public static let updatedDetail =
            "It kept running while the app was updated. Restart it to run the version inside this app. Open Claude sessions keep working."
        public static let updatedLater = "Later"
        public static let notRunningTitle = "The server is not running"
        public static func notRunningDetail(_ port: Int) -> String {
            "Nothing answers on port \(port) and starting it automatically is off. Start it with npm run gui, or turn on auto-start in Settings."
        }
        public static let spawnFailedTitle = "The server would not start"
        public static func spawnError(_ node: String, _ error: String) -> String {
            "Running \(node) failed: \(error)."
        }
        public static let timedOutTitle = "The server did not answer"
        public static func timedOutDetail(_ port: Int, _ seconds: Int, _ log: String?) -> String {
            "It was started but did not answer on port \(port) within \(seconds) seconds." + logSuffix(log)
        }
        public static func exitedDetail(_ log: String?) -> String {
            "It was started and exited straight away." + logSuffix(log)
        }
        static func logSuffix(_ log: String?) -> String {
            guard let log, !log.isEmpty else { return "" }
            return " Its last words:\n\(log)"
        }
        public static let sandboxNeedsDatabase =
            "A sandboxed launch only starts a server when CALENDROME_DB names its database, or CALENDROME_APP_SUPPORT_DIR moves Application Support."
        public static let sandboxNeedsPort = "A sandboxed launch never starts a server on port 3737."

        public static let probeSilent = "it accepted the connection and said nothing"
        public static let probeNotHTTP = "it accepted the connection and did not answer in HTTP"
        public static func probeNotCalendrome(_ status: Int) -> String {
            "/api/version answered HTTP \(status) without a calendrome stamp"
        }
        public static func probeMissingRoute(_ route: String) -> String { "it has no \(route)" }
        public static func probeFailingRoute(_ route: String, _ message: String?) -> String {
            "\(route) fails" + (message.map { ": \($0)" } ?? "")
        }
    }
}

extension ShellCopy {
    public enum Notifications {
        public static let confirm = "Confirm"
        public static let done = "Done"
        public static let skip = "Skip"
        public static func snooze(_ minutes: Int) -> String { "Snooze \(minutes) min" }
        public static let open = "Open"

        public static func startBody(lead: Int, range: String, duration: String) -> String {
            let when = lead == 0 ? "Starts now" : "Starts in \(lead) min"
            return "\(when) · \(range) · \(duration)"
        }
        public static func endTitle(_ title: String) -> String { "\(title) is over" }
        public static let endBody = "Did it happen? Confirm the time, or skip it so the week stays honest."
        public static let habitEndBody = "Did you do it? Mark it done, or skip this one."
        public static let staleToast = "That block has changed since the notification"
    }

    public enum MenuBar {
        public static let confirm = "Confirm"
        public static let done = "Done"
        public static let complete = "Complete"
        public static let skip = "Skip"
        public static func snooze(_ preset: String) -> String { "Snooze: \(preset)" }
        public static let snoozeMenu = "Snooze"
        public static let now = "Now"
        public static let next = "Up next"
        public static let later = "Later today"
        public static let free = "Nothing on right now"
        public static let freeDetail = "The rest of today is open."
        public static func freeUntil(_ time: String) -> String { "Free until \(time)" }
        public static let nothingLeft = "Nothing else scheduled today"
        public static let loading = "Loading the week…"
        public static let openApp = "Open Calendrome"
        public static let planWithClaude = "Plan with Claude"
        public static let settings = "Settings…"
        public static let quit = "Quit"
        public static let workOnly = "Work view: personal blocks are hidden here"
        public static func left(_ duration: String) -> String { "\(duration) left" }
        public static func startsIn(_ duration: String) -> String { "in \(duration)" }
        public static let confirmed = "confirmed"
    }
}

extension ShellCopy {
    public enum HotKey {
        public static let summonTitle = "Show or hide Calendrome"
        public static let summonDetail = "From any app: brings the week forward, or tucks it away."
        public static let paletteTitle = "Quick place"
        public static let paletteDetail = "From any app: opens the command palette, ready to place a task."
        public static let needsModifier = "Add Control, Option or Command: a bare key would be swallowed in every app."
        public static func reserved(_ use: String) -> String { "macOS uses that for \(use)." }
        public static let duplicate = "The other shortcut already uses that."
        public static let taken = "Another app has claimed this shortcut."
        public static let record = "Record Shortcut"
        public static let recording = "Type a shortcut…"
        public static let clear = "Clear"
        public static let none = "None"
        public static func use(_ combo: String) -> String { "Use \(combo)" }
        public static let sandboxed = "Global shortcuts are saved but not registered on a test launch."
    }
}

extension ShellCopy {
    public enum Palette {
        public static let placeholder = "Search commands, tasks, weeks…"
        public static let slotPlaceholder = "Pick a slot, or type a day or time…"
        public static let sectionCommands = "Commands"
        public static let sectionWeeks = "Weeks"
        public static let sectionTasks = "Tasks"
        public static let sectionSlots = "Free slots"
        public static func noMatches(_ query: String) -> String { "Nothing matches “\(query)”" }
        public static let noSlots = "No free slot is left this week. Drag it onto the timeline, or plan it with Claude."
        public static func place(_ title: String) -> String { "Place \(title)" }
        public static func complete(_ title: String) -> String { "Complete \(title)" }
        public static func claude(_ title: String) -> String { "Ask Claude about \(title)" }
        public static func week(_ range: String) -> String { "Week of \(range)" }
        public static func slotHeading(_ title: String, _ duration: String) -> String { "Place “\(title)” · \(duration)" }
        public static let thisWeek = "This week"
        public static let nextWeek = "Next week"
        public static let lastWeek = "Last week"
        public static func inWeeks(_ n: Int) -> String { "In \(n) weeks" }
        public static func weeksAgo(_ n: Int) -> String { "\(n) weeks ago" }
        public static let today = "Today"
        public static let tomorrow = "Tomorrow"
        public static func outsideWindow(_ date: String) -> String { "\(date) · outside the usual hours" }
        public static let hintMove = "↑↓ to move"
        public static let hintRun = "↩ to run"
        public static let hintBack = "⎋ to go back"
        public static let hintClose = "⎋ to close"
        /// What the terminal is asked about a task.
        public static let claudeQuestion = "Let's work on this. Look it up, then tell me the first step."
    }
}
