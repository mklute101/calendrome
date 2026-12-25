// No React source: the words of Settings, onboarding, the Dock menu and
// the shell's own commands.

import Foundation

extension ShellCopy {
    public enum Settings {
        public static let general = "General"
        public static let server = "Server"
        public static let claude = "Claude"
        public static let notifications = "Notifications"
        public static let shortcuts = "Shortcuts"

        // General
        public static let appearance = "Appearance"
        public static let theme = "Theme"
        public static let defaultView = "Show"
        public static let defaultViewNote =
            "Work hides personal projects everywhere, the menu bar and notifications included, so a shared screen never names them."
        public static let startup = "Startup"
        public static let launchAtLogin = "Open Calendrome at login"
        public static let launchAtLoginNote = "The menu bar item and block notifications are there from the moment you sit down."
        public static let launchAtLoginSandboxed = "A test launch never registers a login item."
        public static func loginItemFailed(_ reason: String) -> String { "macOS would not change the login item: \(reason)" }
        public static let replayOnboarding = "Replay Onboarding…"

        // Server
        public static let connection = "Connection"
        public static let port = "Port"
        public static let portInvalid = "A port is a number from 1 to 65535."
        public static func portFromEnvironment(_ name: String) -> String { "Set by \(name) for this launch." }
        public static let portRestart = "Saved. Calendrome connects to the new port the next time it opens."
        public static let repository = "Calendrome folder"
        public static let repositoryNone = "Not set"
        public static let repositoryNote = "The checkout the server is started from (the folder holding package.json and dist/)."
        public static func repositoryGuessed(_ path: String) -> String { "Found on its own: \(path)" }
        public static let repositoryMissing = "That folder does not exist."
        public static let repositoryNotCalendrome = "That folder is not a calendrome checkout: it has no package.json with src/gui/server.ts."
        public static let repositoryNotBuilt = "Not built yet. Run npm run build there before Calendrome can start the server."
        public static let repositoryOK = "Built and ready."
        public static let choose = "Choose…"
        public static let clear = "Clear"
        public static let autoStart = "Start the server when it is not running"
        public static let autoStartNote =
            "The server keeps running after you quit: Claude sessions and browser tabs share it. Calendrome only ever restarts one it started itself."
        public static let status = "Status"
        public static let node = "Node"
        public static let nodeUnknown = "Looked up when the server is started"
        public static let database = "Database"
        public static let reconnect = "Check Again"

        // Claude
        public static let claudeDirectory = "Working folder"
        public static let claudeDirectoryNote =
            "Where the terminal pane starts Claude Code. Pick the folder you plan from: its CLAUDE.md and memory come along."
        public static let claudeDirectoryMissing = "That folder does not exist."
        public static let claudeCommand = "Command"
        public static let claudeCommandNote = "What the terminal runs. Add flags here, for example claude --model opus."
        public static let claudeCommandEmpty = "The command cannot be empty."
        public static let terminalVisible = "Show the terminal pane beside the week"

        // Notifications
        public static let notifyEnabled = "Notify me about my blocks"
        public static let notifyStart = "When a block starts"
        public static let notifyEnd = "When a block ends, to confirm or skip it"
        public static let notifyLead = "Heads-up"
        public static func lead(_ minutes: Int) -> String { minutes == 0 ? "At the start" : "\(minutes) min before" }
        public static let notifyWhat = "Include"
        public static let notifyHabits = "Habits"
        public static let notifyMeetings = "Calendar events"
        public static let notifyMeetingsNote = "Off by default: your calendar already reminds you about meetings."
        public static let permission = "Permission"
        public static let permissionGranted = "Allowed in System Settings"
        public static let permissionDenied = "Turned off in System Settings. Calendrome cannot ask again: allow it under Notifications there."
        public static let permissionUnknown = "Not asked yet"
        public static let permissionAsk = "Allow Notifications…"
        public static let permissionOpenSystem = "Open System Settings…"
        public static let permissionSandboxed = "A test launch records notifications instead of posting them."
        public static func upcoming(_ count: Int) -> String {
            count == 0 ? "Nothing scheduled right now." : "\(count) scheduled from this week's blocks."
        }
        public static let workOnly = "In the work view, personal blocks are never announced."
    }

    public enum Onboarding {
        public static let back = "Back"
        public static let next = "Continue"
        public static let skip = "Skip Setup"
        public static func progress(_ index: Int, _ count: Int) -> String { "Step \(index) of \(count)" }

        // Welcome
        public static let welcomeTitle = "If it is not on the calendar, it is not real"
        public static let welcomeBody =
            "Calendrome gives every hour of your week a job: client work, goals, habits, and the evening you want to keep free. You talk the plan through with Claude, and it lands here as blocks you can drag."
        public static let welcomePoints: [(symbol: String, title: String, detail: String)] = [
            ("calendar.day.timeline.left", "A week you can see", "Blocks, meetings and budgets side by side, updating as you plan."),
            ("sparkles", "Claude beside it", "A terminal in the window, so planning is one sentence and the calendar fills in while you talk."),
            ("bell.badge", "A nudge at the right moment", "The menu bar shows what you are on, and a block can be confirmed from its notification."),
        ]
        public static let welcomeAction = "Get Started"
        public static let welcomeFootnote = "Takes about a minute. Nothing is changed until you say so."
        public static let welcomeBackTitle = "Welcome back"
        public static let welcomeBackFootnote =
            "A quick look at what is set up. Steps that are already done are skipped, nothing is changed until you say so, and Escape leaves at any point."
        public static let skipHelp = "Close setup and go to the week. What you chose so far is kept."

        // Server
        public static let serverTitle = "One plan, everywhere you look"
        public static let serverWhy =
            "This window, Claude and any browser tab all see the same week, so a block Claude places shows up here as you talk. It lives in a small server on this Mac; Calendrome finds it, and starts it when it is not running."
        public static let serverChecking = "Looking for it…"
        public static let serverStarting = "Starting it…"
        public static func serverAttached(_ port: Int) -> String { "Already running on port \(port)." }
        public static func serverSpawned(_ port: Int) -> String { "Started on port \(port). It keeps running after you quit, so Claude can reach it." }
        public static func serverDatabase(_ path: String) -> String { "Database: \(path)" }
        public static let serverChooseFolder = "Choose the Calendrome Folder…"

        // What is set up
        public static let setupTitleConfigured = "Here is what you already have"
        public static let setupTitleEmpty = "A blank calendar"
        public static let setupLoading = "Reading your setup…"
        public static let setupWhyConfigured =
            "Nothing to redo. Claude will pick up from this and only ask about what is missing."
        public static let setupWhyEmpty =
            "No projects yet. Work and Personal are ready with their usual hours. That is the fun part: in a moment Claude will ask what you work on and how many hours each thing deserves, and the week will fill in as you answer."
        public static let setupUnavailable = "The server is not answering yet, so this step cannot look. You can carry on and come back."
        public static let categories = "Categories"
        public static let projects = "Projects"
        public static let envelopes = "Weekly budgets"
        public static func more(_ count: Int) -> String { "and \(count) more" }
        public static func envelopeSummary(projects: Int, goals: Int, habits: Int) -> String {
            var parts: [String] = []
            if projects > 0 { parts.append(count(projects, "project cap")) }
            if goals > 0 { parts.append(count(goals, "goal")) }
            if habits > 0 { parts.append(count(habits, "habit")) }
            return parts.isEmpty ? "None yet" : parts.joined(separator: ", ")
        }
        public static func count(_ n: Int, _ noun: String) -> String { "\(n) \(noun)\(n == 1 ? "" : "s")" }
        public static func window(_ days: String, _ start: String, _ end: String) -> String { "\(days), \(start) to \(end)" }
        public static let windowNone = "Any time"

        // Notifications
        public static let notifyTitle = "A tap on the shoulder, not a nag"
        public static let notifyWhy =
            "A plan only works if you notice when a block begins and say whether it happened. Calendrome tells you at the start, and asks at the end, with Confirm and Skip right on the banner."
        public static let notifyPoints = [
            "Only your own blocks. Meetings stay with your calendar.",
            "In the work view, personal blocks are never announced.",
            "Change the timing, or turn it off, in Settings.",
        ]
        public static let notifyAllow = "Turn On Notifications"
        public static let notifyLater = "Not Now"
        public static let notifyGranted = "Notifications are on."
        public static let notifyDenied = "Notifications are off for Calendrome. You can allow them in System Settings later."
        public static let notifyPreviewTitle = "Draft the proposal"
        public static let notifyPreviewBody = "Starts now · 2:00 PM – 3:30 PM · 1h 30m"

        // Claude
        public static let claudeTitle = "Where should Claude work?"
        public static let claudeWhy =
            "The terminal beside your week runs Claude Code in one folder. Pick the one you plan from, so its notes and memory are there every time."
        public static let claudeFolder = "Folder"
        public static let claudeLooking = "Looking for Claude Code…"
        public static func claudeFound(_ path: String) -> String { "Claude Code found at \(path)." }
        public static let claudeMissing =
            "Claude Code was not found on your PATH. Install it from claude.com/claude-code and this pane will work; everything else in Calendrome works without it."

        // Hand-off
        public static let handoffTitleEmpty = "Now tell Claude about your week"
        public static let handoffTitleConfigured = "You are set"
        public static let handoffWhyEmpty =
            "Calendrome will open the terminal beside the week and start the setup conversation. Answer in your own words; watch the calendar fill in."
        public static let handoffWhyConfigured =
            "Your projects are already here. Plan this week with Claude, or go straight to the calendar."
        public static let handoffPrompts = [
            "“I have two clients, about 20 hours each, and I want Friday afternoons free.”",
            "“Three hours of Spanish a week, mornings.”",
            "“Pull my Jira tickets and my Google Calendar in.”",
        ]
        public static let handoffOnboard = "Start Setup with Claude"
        public static let handoffPlan = "Plan This Week with Claude"
        public static let handoffJustShow = "Just Show Me the Week"
        public static let onboardPrompt = "/calendrome:onboard"
        public static let weekPrompt = "/calendrome:week"
    }

    public enum Commands {
        public static let help = "Calendrome Help"
        public static let helpSubtitle = "Open the documentation"
        public static let repository = "Calendrome on GitHub"
        public static let onboarding = "Replay Onboarding…"
        public static let onboardingSubtitle = "Walk through first-run setup again"
        public static let settings = "Settings…"
        public static let reconnect = "Reconnect to Server"
        public static let reconnectSubtitle = "Look for the server again, and start it when it is not running"
        public static let serverLog = "Show Server Log"
        public static let confirmCurrent = "Confirm Current Block"
        public static let completeCurrent = "Complete Current Task"
        public static let skipCurrent = "Skip Current Block"
        public static let currentSubtitle = "The block the clock is in, or the next one"
        public static let setup = "Set Up with Claude"
        public static let setupSubtitle = "Run /calendrome:onboard in the terminal pane"
        public static let mainWindow = "Calendrome"
        public static let copyLink = "Copy Link to This View"
        public static let linkCopied = "Link copied"
    }

    public enum Dock {
        public static func now(_ line: String) -> String { "Now: \(line)" }
        public static let free = "Nothing on right now"
        public static let palette = "Command Palette…"
        public static let plan = "Plan with Claude"
    }

    public static let claudeInstallURL = URL(string: "https://claude.com/claude-code")!
    public static let notificationSettingsURL =
        URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!
}

extension ShellCopy {
    /// The one sentence the app says about what it collects.
    public static let privacyLine = "Calendrome keeps your schedule on this Mac and sends nothing to its developer."

    public enum Report {
        public static let command = "Report a Problem…"
        public static let commandSubtitle = "Write up a bug for GitHub, or copy it. The app sends nothing itself."
        public static let title = "Report a Problem"
        public static let prompt = "What went wrong?"
        public static let placeholder = "What you did, what you expected, what happened instead"
        public static let included = "This is everything the report includes"
        public static let screenshot = "Also save a screenshot for me to attach"
        public static let screenshotWarning =
            "The screenshot shows your schedule. Attach it only if you are comfortable sharing that."
        public static let openIssue = "Open GitHub Issue"
        public static let copy = "Copy Report"
        public static let cancel = "Cancel"
        public static let copied = "Report copied"
        public static let screenshotFailed = "The screenshot could not be saved."

        // Developer mode
        public static let developerMode = "Developer mode"
        public static let developerModeNote =
            "Adds Capture Bug Report to the Help menu: one keystroke saves a note, a picture of the window and the app's state to a folder on this Mac. The app sends it nowhere; Send to Claude hands that folder, your schedule in it, to Claude."
        public static let developerModeForced = "On for this launch (CALENDROME_DEVELOPER=1)."
        public static let capture = "Capture Bug Report"
        public static let captureSubtitle = "Save a note, the window and the app's state to the reports folder"
        public static let reportsFolder = "Open Reports Folder"
        public static let capturePlaceholder = "What is wrong? Return saves, Escape cancels"
        public static let captureHint = "Saves the window, the app's state and the log to the reports folder"
        public static let saved = "Saved bug report"
        public static let reveal = "Reveal"
        public static let sendToClaude = "Send to Claude"
        public static func saveFailed(_ reason: String) -> String { "The bug report could not be saved: \(reason)" }
        public static let noSupport = "This launch has no Application Support folder, so there is nowhere to save a report."
    }

    public enum About {
        public static let command = "About Calendrome"
    }
}
