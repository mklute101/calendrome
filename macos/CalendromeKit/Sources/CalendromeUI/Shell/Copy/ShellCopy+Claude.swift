// No React source: the words of the database choice and of connecting
// Claude Code. Onboarding and Settings share them.

import Foundation

extension ShellCopy {
    public enum Database {
        // Onboarding
        public static let title = "Where your plan lives"
        public static let why =
            "Everything Calendrome knows is one file on this Mac: no account, nothing in the cloud. Pick the file now so the window, Claude and your browser all open the same one."
        public static let fresh = "Start fresh"
        public static func freshDetail(_ path: String) -> String { "A new, empty database at \(path)" }
        public static func freshExistsDetail(_ path: String) -> String { "There is already one at \(path) from an earlier run. Calendrome will open it as it is." }
        public static let existing = "Use a database I already have"
        public static let existingDetail = "For example the calendrome.db in a checkout you have been planning in."
        public static let existingMissing = "That file does not exist."
        public static let chooseFile = "Choose File…"
        public static let runningTitle = "A calendrome server is already running"
        public static func runningDetail(_ port: Int) -> String {
            "It is on port \(port) with the database below, and Calendrome will use it. To use another file, quit that server first, then change it in Settings > Server."
        }
        public static let promise = "Calendrome never copies, moves or deletes a database. It only tells its server which file to open."
        public static let noLocation = "This launch has no Application Support folder, so there is no place for a new database. Choose a file instead."

        // Settings
        public static let label = "Database"
        public static let notChosen = "Not chosen"
        public static func defaultNote(_ path: String) -> String { "Nothing chosen: the server starts on \(path)." }
        public static let reveal = "Reveal in Finder"
        public static let change = "Change…"
        public static let useDefault = "Use Default"
        public static let fromEnvironment = "Set by CALENDROME_DB for this launch."
        public static let changeOwnNote = "Changing it restarts the server Calendrome started. Nothing is copied: the other file stays where it is."
        public static let changeForeignNote =
            "Calendrome did not start the running server, so changing this does not restart it. The new file is used the next time Calendrome starts the server."
        public static let changeIdleNote = "Used the next time the server starts. Nothing is copied or moved."
        public static let source = "Server"
        public static func sourceBundled(_ version: String?) -> String { version.map { "Inside the app · \($0)" } ?? "Inside the app" }
        public static func sourceCheckout(_ path: String) -> String { "Checkout at \(path)" }
        public static let sourceNone = "None found"
        public static let developer = "Developer"
        public static let developerRepository = "Run from a checkout"
        public static let developerNote =
            "For working on Calendrome itself: start the server from a checkout instead of the one inside the app. Leave it unset otherwise."
        public static let developerNoteDev = "This build has no server inside it, so it runs the one in a checkout (the folder holding package.json and dist/)."
    }

    public enum Claude {
        public static let title = "Connect Claude Code"
        public static let why =
            "Planning happens by talking to Claude, so Claude needs two things: a way to reach your database, and the planner skills. Connect sets up both. Here is exactly what it runs."
        public static let processedByAnthropic =
            "Planning conversations with Claude, including details of your schedule, are processed by Anthropic under your own Claude account."
        public static let looking = "Looking at what Claude Code has…"
        public static func found(_ path: String) -> String { "Claude Code is installed (\(path))." }
        public static let missing = "Claude Code is not installed, or not on your PATH."
        public static let missingDetail = "Install it from claude.com/claude-code, then come back: Settings > Claude has this same step."
        public static let serverNone = "Not connected to your database yet"
        public static let serverOurs = "Reaches your database through this app"
        public static func serverOther(_ target: String) -> String { "Already has a calendrome server of its own: \(target)" }
        public static let pluginNone = "Planner skills not installed"
        public static let pluginInstalled = "Planner skills installed"
        public static let willRun = "Connect will run"
        public static let undoWillRun = "Disconnect will run"
        public static func writeLauncher(_ path: String) -> String { "write \(path)" }
        public static let connect = "Connect"
        public static let connecting = "Connecting…"
        public static let connected = "Claude Code is connected."
        public static let finish = "Finish Connecting"
        public static let keepExisting = "Keep It, Add the Skills"
        public static let keepExistingOnly = "Keep It"
        public static let replace = "Replace with This App's"
        public static func existingQuestion(_ target: String, _ database: String?) -> String {
            "Claude already runs \(target)" + (database.map { " on \($0)" } ?? "")
                + ". Keep it, or point Claude at the server inside this app?"
        }
        public static let disconnect = "Disconnect…"
        public static let disconnectNow = "Disconnect"
        public static let disconnectNothing = "Calendrome set nothing up in Claude Code, so there is nothing to undo."
        public static let disconnected = "Disconnected. Claude Code is as it was before Connect."
        public static let refresh = "Check Again"
        public static let failed = "That step failed, so the ones after it did not run."
        public static func splitBrain(claude: String, app: String) -> String {
            "Claude plans in \(claude). This window shows \(app). They are two different databases: what Claude places will not appear here."
        }
        public static let splitBrainUnknown = "Calendrome cannot tell which database that server opens. If Claude's blocks do not show up here, it is on another file."
        public static let sandboxBlocked =
            "A test launch leaves Claude Code alone unless CLAUDE_CONFIG_DIR names a throwaway configuration."
        public static let launcherNoServer = "There is no server to point Claude at yet."
        public static func timedOut(_ seconds: Int) -> String { "No answer after \(seconds) seconds." }
        public static let notConnectedToast = "Claude Code is not connected to Calendrome yet. Connect it first."
        public static let notConnectedTitle = "Claude Code is not connected yet"
        public static let notConnectedBody = "The planner skills and your database are one step away."
        public static let openConnect = "Connect Claude Code…"
        public static let folder = "Claude starts in"
        public static let section = "Claude Code"
        public static let handoffNotConnected =
            "Claude Code is not connected, so the week opens without a session. Connect it any time in Settings > Claude."
    }
}
