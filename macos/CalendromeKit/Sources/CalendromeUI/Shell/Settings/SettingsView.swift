// No React source: the Settings scene. Server, the Claude terminal,
// notifications, appearance, global shortcuts, launch at login.

import SwiftUI
import AppKit
import CalendromeKit

public struct SettingsView: View {
    @Environment(AppContext.self) private var context

    public init() {}

    public var body: some View {
        @Bindable var services = ShellServices.of(context)
        TabView(selection: $services.settingsTab) {
            ForEach(SettingsTab.allCases) { tab in
                Tab(tab.title, systemImage: tab.symbol, value: tab) {
                    SettingsPane(tab: tab)
                }
                .accessibilityIdentifier("settings.tab.\(tab.rawValue)")
            }
        }
        .frame(width: 560)
        .frame(minHeight: 380)
        .accessibilityIdentifier("settings")
    }
}

/// One tab's form. Public so a snapshot can render a pane without the tab bar.
public struct SettingsPane: View {
    @Environment(AppContext.self) private var context
    let tab: SettingsTab

    public init(tab: SettingsTab) {
        self.tab = tab
    }

    public var body: some View {
        Group {
            switch tab {
            case .general: GeneralSettings()
            case .server: ServerSettings()
            case .claude:
                // The terminal owns these: one form here and in the pane's popover.
                VStack(spacing: 0) {
                    Form {
                        Section(ShellCopy.Claude.section) {
                            ClaudeConnectPanel()
                            // Connect is here too: say where conversations go.
                            Note(ShellCopy.Claude.processedByAnthropic)
                                .accessibilityIdentifier("settings.claude.privacy")
                        }
                    }
                    .formStyle(.grouped)
                    .scrollDisabled(true)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, -18)
                    if context.terminalPane != nil {
                        TerminalSettingsView(width: nil)
                    } else {
                        ClaudeSettings()
                    }
                }
                .task { await ShellServices.of(context).claude.refresh() }
            case .notifications: NotificationSettingsPane()
            case .shortcuts: ShortcutSettings()
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
        .modifier(PaneScroll())
    }
}

/// A pane sizes the window to its content. A pane taller than the screen
/// (Server, once the database and restart rows are showing) scrolls
/// inside a capped height, so no row is ever out of reach.
private struct PaneScroll: ViewModifier {
    static var maxHeight: CGFloat {
        let screen = NSScreen.main?.visibleFrame.height ?? 800
        return max(380, min(screen - 140, 720))
    }

    func body(content: Content) -> some View {
        ScrollView(.vertical) { content }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: Self.maxHeight)
    }
}

/// A caption under a row; red when it reports a problem.
private struct Note: View {
    @Environment(\.theme) private var theme
    let text: String
    var isProblem = false

    init(_ text: String, isProblem: Bool = false) {
        self.text = text
        self.isProblem = isProblem
    }

    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(isProblem ? theme.color(.stOverspent) : Color.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: General

private struct GeneralSettings: View {
    @Environment(AppContext.self) private var context
    @Environment(AppStore.self) private var store

    var body: some View {
        @Bindable var store = store
        let services = ShellServices.of(context)
        Form {
            Section(ShellCopy.Settings.appearance) {
                Picker(ShellCopy.Settings.theme, selection: $store.themePref) {
                    ForEach(ThemePref.order, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("settings.theme")
                VStack(alignment: .leading, spacing: 4) {
                    Picker(ShellCopy.Settings.defaultView, selection: $store.categoryView) {
                        Text(Copy.TopBar.work).tag(CategoryView.work)
                        Text(Copy.TopBar.all).tag(CategoryView.all)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("settings.categoryView")
                    Note(ShellCopy.Settings.defaultViewNote)
                }
            }
            Section(ShellCopy.Settings.startup) {
                VStack(alignment: .leading, spacing: 4) {
                    Toggle(ShellCopy.Settings.launchAtLogin, isOn: Binding(
                        get: { services.loginItem.isEnabled },
                        set: { services.loginItem.set($0) }
                    ))
                    .accessibilityIdentifier("settings.launchAtLogin")
                    if let error = services.loginItem.error {
                        Note(error, isProblem: true)
                    } else {
                        Note(services.loginItem.isLive ? ShellCopy.Settings.launchAtLoginNote : ShellCopy.Settings.launchAtLoginSandboxed)
                    }
                }
                Button(ShellCopy.Settings.replayOnboarding) { services.replayOnboarding() }
                    .accessibilityIdentifier("settings.replayOnboarding")
            }
        }
    }
}

// MARK: Server

private struct ServerSettings: View {
    @Environment(AppContext.self) private var context
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    @State private var portText = ""
    @State private var portSaved = false
    @State private var autoStart = true

    var body: some View {
        let services = ShellServices.of(context)
        let supervisor = services.supervisor
        let fromEnvironment = context.endpoint.portOrigin == .environment
        let portValid = SettingsValidation.port(portText) != nil
        let repository = context.endpoint.repoDirectory
        let guessed = repository == nil ? supervisor.resolvedRepository : nil
        let repositoryState = SettingsValidation.repository(repository ?? guessed) {
            FileManager.default.fileExists(atPath: $0)
        }
        Form {
            Section(ShellCopy.Settings.connection) {
                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent(ShellCopy.Settings.port) {
                        TextField(ShellCopy.Settings.port, text: $portText)
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 13, design: .monospaced))
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                            .disabled(fromEnvironment)
                            .onSubmit { savePort() }
                            .accessibilityIdentifier("settings.port")
                    }
                    if fromEnvironment {
                        Note(ShellCopy.Settings.portFromEnvironment("CALENDROME_GUI_PORT"))
                    } else if !portValid {
                        Note(ShellCopy.Settings.portInvalid, isProblem: true)
                    } else if portSaved {
                        Note(ShellCopy.Settings.portRestart)
                    }
                }
                databaseRow(supervisor)
                VStack(alignment: .leading, spacing: 4) {
                    Toggle(ShellCopy.Settings.autoStart, isOn: $autoStart)
                        .onChange(of: autoStart) { supervisor.autoStart = autoStart }
                        .accessibilityIdentifier("settings.autoStart")
                    Note(ShellCopy.Settings.autoStartNote)
                }
            }
            Section(ShellCopy.Database.developer) {
                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent(ShellCopy.Database.developerRepository) {
                        HStack(spacing: 6) {
                            Text(repository.map { SettingsValidation.abbreviate($0.path) } ?? ShellCopy.Settings.repositoryNone)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(repository == nil ? Color.secondary : theme.color(.text))
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .accessibilityIdentifier("settings.repository")
                            Button(ShellCopy.Settings.choose) { chooseRepository() }
                                .accessibilityIdentifier("settings.repository.choose")
                            if repository != nil {
                                Button(ShellCopy.Settings.clear) { setRepository(nil) }
                                    .accessibilityIdentifier("settings.repository.clear")
                            }
                        }
                    }
                    if let guessed {
                        Note(ShellCopy.Settings.repositoryGuessed(SettingsValidation.abbreviate(guessed.path)))
                    }
                    if let message = repositoryState.message {
                        Note(message, isProblem: repositoryState != .ready)
                    } else {
                        Note(supervisor.source?.isBundled == true ? ShellCopy.Database.developerNote : ShellCopy.Database.developerNoteDev)
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Toggle(ShellCopy.Report.developerMode, isOn: Binding(
                        get: { services.reports.developerMode },
                        set: { services.reports.setDeveloperMode($0) }
                    ))
                    .disabled(services.reports.developerForced)
                    .accessibilityIdentifier("settings.developerMode")
                    Note(services.reports.developerForced ? ShellCopy.Report.developerModeForced : ShellCopy.Report.developerModeNote)
                }
            }
            Section(ShellCopy.Settings.status) {
                LabeledContent(context.endpoint.baseURL.absoluteString) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(theme.color(supervisor.state.problem == nil && store.reachability.isUp ? .stOnTrack : .stUnderfunded))
                            .frame(width: 7, height: 7)
                        Text(Self.statusLine(supervisor.state, reachability: store.reachability))
                            .accessibilityIdentifier("settings.server.status")
                    }
                }
                if let problem = supervisor.state.problem {
                    Note(problem.detail, isProblem: true)
                }
                if let mismatch = supervisor.mismatch {
                    Note(
                        (mismatch.chosen ? ShellCopy.Server.mismatchDetail : ShellCopy.Server.mismatchUnchosenDetail)(
                            SettingsValidation.abbreviate(mismatch.running), SettingsValidation.abbreviate(mismatch.configured),
                            context.endpoint.port
                        ),
                        isProblem: true
                    )
                }
                LabeledContent(ShellCopy.Database.source) {
                    Text(Self.sourceLine(supervisor))
                        .font(.system(size: 12))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .accessibilityIdentifier("settings.server.source")
                }
                LabeledContent(ShellCopy.Settings.node) {
                    Text(supervisor.nodePath.map { SettingsValidation.abbreviate($0) } ?? ShellCopy.Settings.nodeUnknown)
                        .font(.system(size: 12, design: supervisor.nodePath == nil ? .default : .monospaced))
                        .foregroundStyle(supervisor.nodePath == nil ? Color.secondary : theme.color(.text))
                }
                HStack {
                    Button(ShellCopy.Settings.reconnect) {
                        Task {
                            await context.supervisor.ensureRunning()
                            await store.refetch()
                        }
                    }
                    .accessibilityIdentifier("settings.server.reconnect")
                    if supervisor.ownedPID != nil {
                        Button(supervisor.isRestarting ? ShellCopy.Server.restarting : ShellCopy.Server.restart) {
                            Task { await supervisor.restartOwnServer() }
                        }
                        .disabled(supervisor.isRestarting)
                        .accessibilityIdentifier("settings.server.restart")
                    }
                    if supervisor.didAttemptSpawn {
                        Button(ShellCopy.Server.showLog) { NSWorkspace.shared.open(supervisor.logURL) }
                            .accessibilityIdentifier("settings.server.log")
                    }
                }
            }
        }
        .onAppear {
            portText = String(context.endpoint.port)
            autoStart = supervisor.autoStart
        }
    }

    static func statusLine(_ state: SupervisorState, reachability: ServerReachability) -> String {
        switch state {
        case .checking: ShellCopy.Server.checkingShort
        case .starting: ShellCopy.Server.startingShort
        case .waitingForSetup: ShellCopy.Server.waitingForSetup
        case .spawned: ShellCopy.Server.startedHere
        case .failed(let problem): problem.title
        case .idle, .attached: reachability.isUp ? ShellCopy.Server.connected : ShellCopy.Server.offline
        }
    }

    static func sourceLine(_ supervisor: ServerSupervisor) -> String {
        switch supervisor.source {
        case .bundled: ShellCopy.Database.sourceBundled(BundleVersion.summary(supervisor.bundledVersion))
        case .checkout(let url, _): ShellCopy.Database.sourceCheckout(SettingsValidation.abbreviate(url.path))
        case nil: ShellCopy.Database.sourceNone
        }
    }

    /// The database file: what is running, what is chosen, and the two
    /// things to do with it. The file itself is never touched.
    @ViewBuilder
    private func databaseRow(_ supervisor: ServerSupervisor) -> some View {
        let origin = context.endpoint.databaseOrigin
        let shown = supervisor.state.database ?? supervisor.configuredDatabase
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(ShellCopy.Database.label) {
                HStack(spacing: 6) {
                    Text(shown.map { SettingsValidation.abbreviate($0) } ?? ShellCopy.Database.notChosen)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(shown == nil ? Color.secondary : theme.color(.text))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("settings.database")
                    if let shown {
                        Button(ShellCopy.Database.reveal, systemImage: "magnifyingglass") {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: shown)])
                        }
                        .labelStyle(.iconOnly)
                        .help(ShellCopy.Database.reveal)
                        .accessibilityIdentifier("settings.database.reveal")
                    }
                    Button(ShellCopy.Database.change) { changeDatabase(supervisor) }
                        .disabled(origin == .environment || supervisor.isRestarting)
                        .accessibilityIdentifier("settings.database.change")
                }
            }
            if origin == .environment {
                Note(ShellCopy.Database.fromEnvironment)
            } else if supervisor.ownedPID != nil {
                Note(ShellCopy.Database.changeOwnNote)
            } else if supervisor.state.isUsable {
                Note(ShellCopy.Database.changeForeignNote)
            } else {
                Note(ShellCopy.Database.changeIdleNote)
            }
            if let mismatch = supervisor.mismatch {
                HStack(spacing: 6) {
                    Button(ShellCopy.Server.mismatchAdopt) { Task { await supervisor.adoptRunningDatabase() } }
                        .help(ShellCopy.Server.mismatchAdoptHelp)
                        .accessibilityIdentifier("settings.database.adopt")
                    if supervisor.ownedPID != nil {
                        Button(ShellCopy.Server.mismatchRestart) { Task { await supervisor.restartOwnServer() } }
                            .help(ShellCopy.Server.mismatchRestartHelp)
                            .accessibilityIdentifier("settings.database.restart")
                    }
                    Text(SettingsValidation.abbreviate(mismatch.configured))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .controlSize(.small)
            }
        }
    }

    private func changeDatabase(_ supervisor: ServerSupervisor) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.message = ShellCopy.Database.promise
        if let current = supervisor.configuredDatabase {
            panel.directoryURL = URL(fileURLWithPath: current).deletingLastPathComponent()
        }
        if panel.runModal() == .OK, let url = panel.url {
            Task { await supervisor.chooseDatabase(url.path) }
        }
    }

    private func savePort() {
        guard let port = SettingsValidation.port(portText), port != context.endpoint.port else { return }
        // The store keeps the port it launched with; the new one is for the next launch.
        var endpoint = context.endpoint
        endpoint.port = port
        endpoint.save(to: context.prefs)
        portSaved = true
    }

    private func chooseRepository() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = context.endpoint.repoDirectory ?? ShellServices.of(context).supervisor.resolvedRepository
        panel.prompt = ShellCopy.Settings.choose.replacingOccurrences(of: "…", with: "")
        if panel.runModal() == .OK, let url = panel.url { setRepository(url) }
    }

    private func setRepository(_ url: URL?) {
        context.endpoint.repoDirectory = url
        context.endpoint.save(to: context.prefs)
    }
}

// MARK: Claude

private struct ClaudeSettings: View {
    @Environment(AppContext.self) private var context
    @Environment(WindowLayout.self) private var layout
    @Environment(\.theme) private var theme
    @State private var command = ""

    var body: some View {
        @Bindable var layout = layout
        let directory = context.endpoint.claudeDirectory
        let exists = SettingsValidation.directoryExists(directory)
        Form {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent(ShellCopy.Settings.claudeDirectory) {
                        HStack(spacing: 6) {
                            Text(SettingsValidation.abbreviate(directory.path))
                                .font(.system(size: 12, design: .monospaced))
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .accessibilityIdentifier("settings.claude.directory")
                            Button(ShellCopy.Settings.choose) { chooseDirectory() }
                                .accessibilityIdentifier("settings.claude.choose")
                        }
                    }
                    Note(exists ? ShellCopy.Settings.claudeDirectoryNote : ShellCopy.Settings.claudeDirectoryMissing, isProblem: !exists)
                }
                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent(ShellCopy.Settings.claudeCommand) {
                        TextField(ShellCopy.Settings.claudeCommand, text: $command)
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 13, design: .monospaced))
                            .frame(width: 260)
                            .onSubmit { saveCommand() }
                            .onChange(of: command) { saveCommand() }
                            .accessibilityIdentifier("settings.claude.command")
                    }
                    if SettingsValidation.command(command) == nil {
                        Note(ShellCopy.Settings.claudeCommandEmpty, isProblem: true)
                    } else {
                        Note(ShellCopy.Settings.claudeCommandNote)
                    }
                }
            }
            Section {
                Toggle(ShellCopy.Settings.terminalVisible, isOn: $layout.terminalVisible)
                    .accessibilityIdentifier("settings.claude.terminalVisible")
            }
        }
        .onAppear { command = context.endpoint.claudeCommand }
    }

    private func saveCommand() {
        guard let value = SettingsValidation.command(command), value != context.endpoint.claudeCommand else { return }
        context.endpoint.claudeCommand = value
        context.endpoint.save(to: context.prefs)
    }

    private func chooseDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = context.endpoint.claudeDirectory
        if panel.runModal() == .OK, let url = panel.url {
            context.endpoint.claudeDirectory = url
            context.endpoint.save(to: context.prefs)
        }
    }
}

// MARK: Notifications

private struct NotificationSettingsPane: View {
    @Environment(AppContext.self) private var context
    @Environment(AppStore.self) private var store

    var body: some View {
        @Bindable var scheduler = ShellServices.of(context).notifications
        Form {
            Section {
                Toggle(ShellCopy.Settings.notifyEnabled, isOn: $scheduler.settings.enabled)
                    .accessibilityIdentifier("settings.notify.enabled")
            }
            Section {
                Toggle(ShellCopy.Settings.notifyStart, isOn: $scheduler.settings.atStart)
                    .accessibilityIdentifier("settings.notify.start")
                Picker(ShellCopy.Settings.notifyLead, selection: $scheduler.settings.leadMinutes) {
                    ForEach(NotificationSettings.leadChoices, id: \.self) { Text(ShellCopy.Settings.lead($0)).tag($0) }
                }
                .disabled(!scheduler.settings.atStart)
                .accessibilityIdentifier("settings.notify.lead")
                Toggle(ShellCopy.Settings.notifyEnd, isOn: $scheduler.settings.atEnd)
                    .accessibilityIdentifier("settings.notify.end")
            }
            .disabled(!scheduler.settings.enabled)
            Section(ShellCopy.Settings.notifyWhat) {
                Toggle(ShellCopy.Settings.notifyHabits, isOn: $scheduler.settings.includeHabits)
                    .accessibilityIdentifier("settings.notify.habits")
                VStack(alignment: .leading, spacing: 4) {
                    Toggle(ShellCopy.Settings.notifyMeetings, isOn: $scheduler.settings.includeMeetings)
                        .accessibilityIdentifier("settings.notify.meetings")
                    Note(ShellCopy.Settings.notifyMeetingsNote)
                }
            }
            .disabled(!scheduler.settings.enabled)
            Section(ShellCopy.Settings.permission) {
                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent(Self.permissionLine(scheduler.authorization)) {
                        switch scheduler.authorization {
                        case .notDetermined:
                            Button(ShellCopy.Settings.permissionAsk) { Task { await scheduler.requestPermission() } }
                                .accessibilityIdentifier("settings.notify.ask")
                        case .denied:
                            Button(ShellCopy.Settings.permissionOpenSystem) {
                                NSWorkspace.shared.open(ShellCopy.notificationSettingsURL)
                            }
                            .accessibilityIdentifier("settings.notify.system")
                        case .authorized:
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        }
                    }
                    Note(
                        scheduler.isLive
                            ? ShellCopy.Settings.upcoming(scheduler.planned.count)
                                + (store.categoryView.isAll ? "" : " " + ShellCopy.Settings.workOnly)
                            : ShellCopy.Settings.permissionSandboxed
                    )
                }
            }
        }
        .task { await scheduler.refreshAuthorization() }
    }

    static func permissionLine(_ state: NotificationAuthorization) -> String {
        switch state {
        case .authorized: ShellCopy.Settings.permissionGranted
        case .denied: ShellCopy.Settings.permissionDenied
        case .notDetermined: ShellCopy.Settings.permissionUnknown
        }
    }
}

// MARK: Shortcuts

private struct ShortcutSettings: View {
    @Environment(AppContext.self) private var context

    var body: some View {
        let center = ShellServices.of(context).hotKeys
        Form {
            Section {
                ForEach(HotKeyAction.allCases) { action in
                    LabeledContent {
                        HotKeyRecorder(action: action, center: center)
                    } label: {
                        Text(action.title)
                        Text(action.detail)
                    }
                }
            } footer: {
                if !center.registersGlobally {
                    Note(ShellCopy.HotKey.sandboxed)
                }
            }
        }
    }
}
