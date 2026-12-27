// No React source: the state and the side effects of both reporters.
// The public one opens the browser or fills the pasteboard; the
// developer one writes a folder. Neither talks to a network.

import SwiftUI
import AppKit
import CalendromeKit

/// What a report does to the machine, injectable so a test opens no
/// browser and touches no pasteboard.
@MainActor
public struct ReportIO {
    public var open: @MainActor (URL) -> Void
    public var copy: @MainActor (String) -> Void
    public var reveal: @MainActor ([URL]) -> Void

    public static let live = ReportIO(
        open: { NSWorkspace.shared.open($0) },
        copy: {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString($0, forType: .string)
        },
        reveal: { NSWorkspace.shared.activateFileViewerSelecting($0) }
    )

    /// Does nothing: sandboxed and scripted launches.
    public static let silent = ReportIO(open: { _ in }, copy: { _ in }, reveal: { _ in })
}

@MainActor
@Observable
public final class ReportCenter {
    /// The "Report a Problem" sheet.
    public var sheetPresented = false
    /// The developer's one-line prompt.
    public var capturePromptOpen = false
    public private(set) var developerMode: Bool
    /// True when `CALENDROME_DEVELOPER=1` switched it on for this launch.
    public let developerForced: Bool
    /// The folder of the last report saved in this launch.
    public private(set) var lastReport: URL?

    @ObservationIgnored private weak var context: AppContext?
    @ObservationIgnored private weak var services: ShellServices?
    @ObservationIgnored public var io: ReportIO
    /// Where developer reports go; nil when this launch has no support directory.
    @ObservationIgnored public var support: AppSupport?
    /// Where the optional public screenshot is saved (the Desktop).
    @ObservationIgnored public var screenshotDirectory: URL?
    /// The window as it was when a reporter was opened, before its own
    /// sheet or prompt covered it. Memory only until the user asks.
    @ObservationIgnored var windowImage: Data?
    @ObservationIgnored private var windowSize: CGSize?
    @ObservationIgnored public var onDeveloperModeChange: (@MainActor (Bool) -> Void)?

    init(context: AppContext, services: ShellServices, support: AppSupport?, isLive: Bool) {
        self.context = context
        self.services = services
        self.support = support
        developerForced = DeveloperMode.forced(by: context.options.environment)
        developerMode = developerForced || context.prefs.bool(DeveloperMode.prefKey)
        // A scripted or in-memory launch opens no browser and no Finder window.
        let automated = context.prefs.isEphemeral || context.options.scriptPath != nil || context.options.snapshotPath != nil
        io = automated ? .silent : .live
        screenshotDirectory = isLive
            ? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            : support?.directory.appending(path: "screenshots", directoryHint: .isDirectory)
    }

    public func setDeveloperMode(_ on: Bool) {
        guard !developerForced, on != developerMode else { return }
        context?.prefs.set(on, for: DeveloperMode.prefKey)
        developerMode = on
        if !on { capturePromptOpen = false }
        onDeveloperModeChange?(on)
    }

    // MARK: Facts

    /// The window a report is about: the key one, or the sheet's parent.
    private var frontWindow: NSWindow? {
        guard NSApp != nil else { return nil }
        let key = NSApp.keyWindow
        return key?.sheetParent ?? (key?.canBecomeMain == true ? key : nil) ?? services?.mainWindow
    }

    /// The public facts, for the screen and window showing now.
    public func facts(windowSize: CGSize? = nil) -> ReportFacts {
        let info = Bundle.main.infoDictionary ?? [:]
        let bundled = services?.supervisor.bundledVersion
        return ReportFacts(
            appVersion: info["CFBundleShortVersionString"] as? String,
            build: info["CFBundleVersion"] as? String,
            commit: ReportFacts.commit(inVersionFile: bundled) ?? info["CalendromeCommit"] as? String,
            macOS: ReportFacts.macOSVersion(),
            machine: ReportFacts.machineClass,
            screen: context?.router.destination ?? .timeline,
            windowSize: windowSize ?? self.windowSize ?? frontWindow?.frame.size
        )
    }

    private func photographWindow() {
        let window = frontWindow
        windowSize = window?.frame.size
        windowImage = window.flatMap(Self.png(of:))
    }

    /// The composited window; under a locked screen the window server
    /// composites nothing, so the views are drawn into a bitmap instead.
    static func png(of window: NSWindow) -> Data? {
        guard SnapshotRenderer.screenLocked, let content = window.contentView else { return SnapshotRenderer.png(of: window) }
        return SnapshotRenderer.png(of: content.superview ?? content, scale: window.backingScaleFactor)
    }

    // MARK: Report a Problem

    public func openSheet() {
        services?.showMainWindow()
        photographWindow()
        sheetPresented = true
    }

    public func closeSheet() {
        sheetPresented = false
        windowImage = nil
    }

    /// What the sheet previews and what both buttons send.
    public func preview(note: String) -> String {
        ProblemReport.body(note: note, facts: facts())
    }

    /// Opens the prefilled issue in the browser. With `screenshot`, the
    /// window image is saved for the user to attach; it goes nowhere else.
    public func openIssue(note: String, screenshot: Bool) {
        io.open(ProblemReport.issueURL(note: note, facts: facts()))
        if screenshot { saveScreenshot() }
        closeSheet()
    }

    public func copyReport(note: String, screenshot: Bool = false) {
        io.copy("\(ProblemReport.title(note: note))\n\n\(preview(note: note))\n")
        context?.toasts.info(ShellCopy.Report.copied)
        if screenshot { saveScreenshot() }
        closeSheet()
    }

    @discardableResult
    func saveScreenshot(at date: Date = Date()) -> URL? {
        guard let directory = screenshotDirectory, let image = windowImage else {
            context?.toasts.error(ShellCopy.Report.screenshotFailed)
            return nil
        }
        let url = directory.appending(path: "Calendrome \(BugReportWriter.stamp(date)).png")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try image.write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            context?.toasts.error(ShellCopy.Report.screenshotFailed)
            return nil
        }
        io.reveal([url])
        return url
    }

    // MARK: Developer capture

    public var reportsDirectory: URL? { support.map(BugReportWriter.directory(in:)) }

    /// The keystroke: photograph the window, then ask for one line.
    public func beginCapture() {
        guard developerMode else { return }
        photographWindow()
        context?.layout.paletteOpen = false
        capturePromptOpen = true
    }

    public func cancelCapture() {
        capturePromptOpen = false
        windowImage = nil
    }

    /// Return in the prompt: writes the folder and says so.
    @discardableResult
    public func saveCapture(note: String, at date: Date = Date()) -> URL? {
        guard developerMode, let context else { return nil }
        capturePromptOpen = false
        defer { windowImage = nil; windowSize = nil }
        guard let support else {
            context.toasts.error(ShellCopy.Report.noSupport)
            return nil
        }
        let facts = facts()
        let input = BugReportWriter.Input(
            note: note, facts: facts, state: state(note: note, facts: facts, at: date),
            window: windowImage, log: AppLog.recent, at: date
        )
        do {
            let folder = try BugReportWriter.write(input, support: support)
            lastReport = folder
            AppLog.debug("report: saved \(folder.lastPathComponent)")
            context.toasts.show(ShellCopy.Report.saved, actions: [
                ToastButton(ShellCopy.Report.reveal) { [weak self] in self?.io.reveal([folder]) },
                ToastButton(ShellCopy.Report.sendToClaude) { [weak self] in self?.sendToClaude(folder) },
            ])
            return folder
        } catch {
            context.toasts.error(ShellCopy.Report.saveFailed(error.localizedDescription))
            return nil
        }
    }

    public func openReportsFolder() {
        guard developerMode, let directory = reportsDirectory else {
            context?.toasts.error(ShellCopy.Report.noSupport)
            return
        }
        try? FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        io.open(directory)
    }

    /// Puts the report's prompt in front of Claude in the terminal pane
    /// and leaves sending it to the user, with or without a session running.
    public func sendToClaude(_ folder: URL) {
        guard developerMode, let context else { return }
        let prompt = BugReportWriter.claudePrompt(folder: folder)
        if let pane = context.terminalPane {
            pane.pasteToClaude(prompt)
        } else {
            context.terminal.send(text: prompt)
        }
    }

    // MARK: state.json

    func state(note: String, facts: ReportFacts, at date: Date) -> DeveloperState {
        guard let context, let services else { preconditionFailure("report without a context") }
        let store = context.store
        let layout = context.layout
        let supervisor = services.supervisor
        let claude = services.claude

        func payload<Value>(_ loadable: Loadable<Value>, _ describe: (Value) -> (counts: [String: Int], ids: [String: [String]]) = { _ in ([:], [:]) }) -> DeveloperState.Payload {
            let described = loadable.value.map(describe)
            return DeveloperState.Payload(
                loaded: loadable.value != nil, loading: loadable.isLoading, error: loadable.error,
                counts: described?.counts ?? [:], ids: described?.ids ?? [:]
            )
        }
        func week(_ value: WeekPayload) -> (counts: [String: Int], ids: [String: [String]]) {
            (
                [
                    "tasks": value.tasks.count, "placements": value.placements.count,
                    "habitInstances": value.habitInstances.count, "timeLogs": value.timeLogs.count,
                    "calendarEvents": value.calendarEvents.count, "availability": value.availability.count,
                    "goals": value.goals.count, "envelopes": value.envelopes.count,
                ],
                [
                    "tasks": value.tasks.map { String($0.id) },
                    "placements": value.placements.map { String($0.timeEntryID) },
                    "habitInstances": value.habitInstances.map { String($0.id) },
                    "goals": value.goals.map { String($0.id) },
                    "envelopes": value.envelopes.map(\.id),
                ]
            )
        }
        let payloads: [String: DeveloperState.Payload] = [
            "week": payload(store.week, week),
            "currentWeek": payload(store.currentWeek, week),
            "tasks": payload(store.tasks) { (["tasks": $0.count], ["tasks": $0.map { String($0.id) }]) },
            "projects": payload(store.projects) { (["projects": $0.count], ["projects": $0.map(\.id)]) },
            "categories": payload(store.categories) { (["categories": $0.count], ["categories": $0.map(\.id)]) },
            "envelopes": payload(store.envelopes) { (["envelopes": $0.envelopes.count], ["envelopes": $0.envelopes.map(\.id)]) },
            "weekPlan": payload(store.weekPlan),
            "moves": payload(store.moves),
            "supply": payload(store.supply),
            "insights": payload(store.insights),
            "wrapped": payload(store.wrapped),
            "agentTasks": payload(store.agentTasks),
            "agentRuns": payload(store.agentRuns),
            "health": payload(store.health),
        ]

        let supervisorName: String
        var ownership = "none"
        switch supervisor.state {
        case .idle: supervisorName = "idle"
        case .checking: supervisorName = "checking"
        case .waitingForSetup: supervisorName = "waitingForSetup"
        case .attached: supervisorName = "attached"; ownership = "attached"
        case .starting: supervisorName = "starting"
        case .spawned: supervisorName = "spawned"; ownership = "spawned"
        case .failed(let problem): supervisorName = "failed: \(problem.title)"
        }
        let reachability: String
        switch store.reachability {
        case .connecting: reachability = "connecting"
        case .up: reachability = "up"
        case .down(let message): reachability = "down: \(message)"
        }
        let source: String
        switch supervisor.source {
        case .bundled(let server): source = "bundled: \(server.root.path)"
        case .checkout(let url, _): source = "checkout: \(url.path)"
        case nil: source = "none"
        }
        let mcp: String
        if let state = claude.state {
            mcp = state.registration.map {
                ClaudeConnectPlanner.isLauncher($0, launcher: claude.launcherPath ?? "") ? "launcher" : "other"
            } ?? "none"
        } else {
            mcp = "unknown"
        }
        let database: String
        switch claude.databaseCheck {
        case .notRegistered: database = "none"
        case .same: database = "same"
        case .different: database = "different"
        case .unknown: database = "unknown"
        }
        let dark = NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let history = context.toasts.history
        return DeveloperState(
            capturedAt: date.formatted(.iso8601),
            note: note.trimmingCharacters(in: .whitespacesAndNewlines),
            app: facts,
            route: context.router.destination.rawValue,
            week: store.weekStart,
            followsToday: store.followsToday,
            categoryView: store.categoryView.rawValue,
            viewMode: store.viewMode.rawValue,
            appearance: dark ? "dark" : "light",
            themePreference: store.themePref.rawValue,
            windowSize: facts.window,
            layout: .init(
                sidebarVisible: layout.sidebarVisible, railCollapsed: store.railCollapsed,
                taskPanelOpen: layout.taskPanelOpen, taskPanelWidth: layout.taskPanelWidth,
                terminalVisible: layout.terminalVisible, terminalWidth: layout.terminalWidth,
                paletteOpen: layout.paletteOpen, onboardingPresented: layout.onboardingPresented
            ),
            server: .init(
                endpoint: context.endpoint.baseURL.absoluteString, reachability: reachability,
                supervisor: supervisorName, ownership: ownership, pid: supervisor.ownedPID,
                runningDatabase: supervisor.state.database, configuredDatabase: supervisor.configuredDatabase,
                databaseMismatch: supervisor.mismatch != nil, source: source, bundledVersion: supervisor.bundledVersion
            ),
            claude: .init(
                command: claude.state?.claudePath, mcp: mcp, pluginInstalled: claude.state?.pluginInstalled, database: database
            ),
            payloads: payloads,
            lastError: history.last { $0.kind == .error }?.message,
            toasts: history.map { .init(at: $0.at.formatted(.iso8601), kind: $0.kind.rawValue, message: $0.message) }
        )
    }
}
