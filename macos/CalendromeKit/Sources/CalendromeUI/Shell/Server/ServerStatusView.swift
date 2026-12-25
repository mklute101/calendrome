// Replaces the `Error: …` line of WeekView.tsx for the one error a native
// app can do something about: the server is not there, is too old, or
// could not be started. Renders nothing while all is well.

import SwiftUI
import AppKit
import CalendromeKit

/// What the banner says, from the supervisor and the store. Pure.
public enum ServerBanner: Sendable, Hashable {
    case hidden
    /// A spinner and one line.
    case working(String)
    case problem(ServerProblem)
    /// The server went away and nothing else is known yet.
    case offline(String)
    /// The window shows a database the app is not set to.
    case mismatch(DatabaseMismatch)
    /// The app's own server predates the app.
    case updated

    public init(
        state: SupervisorState, reachability: ServerReachability, connecting: String,
        mismatch: DatabaseMismatch? = nil, updateAvailable: Bool = false
    ) {
        switch state {
        case .waitingForSetup:
            // Setup is on screen and is asking.
            self = .hidden
        case .attached where reachability.isUp && mismatch != nil, .spawned where reachability.isUp && mismatch != nil:
            self = mismatch.map(ServerBanner.mismatch) ?? .hidden
        case .spawned where reachability.isUp && updateAvailable:
            self = .updated
        case .failed(let problem):
            self = .problem(problem)
        case .checking:
            // A re-check while everything works is not worth a banner.
            self = reachability.isUp ? .hidden : .working(ShellCopy.Server.checking)
        case .starting:
            self = .working(ShellCopy.Server.starting)
        case .idle, .attached, .spawned:
            switch reachability {
            case .up: self = .hidden
            case .connecting: self = .working(connecting)
            case .down(let message): self = .offline(message)
            }
        }
    }
}

/// A banner above the route content.
public struct ServerStatusView: View {
    @Environment(AppContext.self) private var context
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    public init() {}

    private var services: ShellServices { ShellServices.of(context) }

    public var body: some View {
        let banner = ServerBanner(
            state: services.supervisor.state, reachability: store.reachability,
            connecting: ShellCopy.Server.connecting(context.endpoint.baseURL.absoluteString),
            mismatch: services.supervisor.mismatch,
            updateAvailable: services.supervisor.updateAvailable && !services.supervisor.updateDismissed
        )
        Group {
            switch banner {
            case .hidden:
                EmptyView()
            case .working(let line):
                working(line)
            case .problem(let problem):
                card(
                    title: problem.title, detail: problem.detail, command: problem.command,
                    settings: problem.pointsAtSettings, restart: problem.offersRestart
                )
            case .offline(let message):
                card(title: ShellCopy.Server.offline, detail: message, command: nil, settings: false)
            case .mismatch(let mismatch):
                mismatchCard(mismatch)
            case .updated:
                notice(title: ShellCopy.Server.updatedTitle, detail: ShellCopy.Server.updatedDetail) {
                    Button(ShellCopy.Server.updatedLater) { services.supervisor.updateDismissed = true }
                        .accessibilityIdentifier("serverStatus.later")
                    restartButton
                }
            }
        }
        .onAppear {
            // The window is alive: hand its scene actions to the shell.
            services.openWindow = openWindow
            services.openSettings = openSettings
        }
    }

    private func working(_ line: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(line).textStyle(TextStyles.toast, color: .text2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(theme.color(.surface2))
        .overlay(alignment: .bottom) { theme.color(.borderSoft).frame(height: 1) }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("serverStatus.working")
    }

    private var restartButton: some View {
        Button(services.supervisor.isRestarting ? ShellCopy.Server.restarting : ShellCopy.Server.restart) {
            Task { await services.supervisor.restartOwnServer() }
        }
        .buttonStyle(.borderedProminent)
        .disabled(services.supervisor.isRestarting)
        .accessibilityIdentifier("server.restart")
    }

    private func mismatchCard(_ mismatch: DatabaseMismatch) -> some View {
        let owned = services.supervisor.ownedPID != nil
        let detail = (mismatch.chosen ? ShellCopy.Server.mismatchDetail : ShellCopy.Server.mismatchUnchosenDetail)(
            SettingsValidation.abbreviate(mismatch.running), SettingsValidation.abbreviate(mismatch.configured),
            context.endpoint.port
        )
        return notice(
            title: mismatch.chosen ? ShellCopy.Server.mismatchTitle : ShellCopy.Server.mismatchUnchosenTitle,
            detail: owned ? detail : detail + " " + ShellCopy.Server.mismatchForeign
        ) {
            Button(ShellCopy.Server.mismatchAdopt) { Task { await services.supervisor.adoptRunningDatabase() } }
                .help(ShellCopy.Server.mismatchAdoptHelp)
                .accessibilityIdentifier("serverStatus.adopt")
            if owned {
                Button(ShellCopy.Server.mismatchRestart) { Task { await services.supervisor.restartOwnServer() } }
                    .buttonStyle(.borderedProminent)
                    .help(ShellCopy.Server.mismatchRestartHelp)
                    .accessibilityIdentifier("serverStatus.restartOnMine")
            } else {
                Button(ShellCopy.Server.retry) {
                    Task {
                        await context.supervisor.ensureRunning()
                        await store.refetch()
                    }
                }
                .accessibilityIdentifier("server.retry")
            }
        }
    }

    /// A card whose buttons are the caller's.
    private func notice<Buttons: View>(title: String, detail: String, @ViewBuilder buttons: () -> Buttons) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 18))
                .foregroundStyle(theme.color(.stUnderfunded))
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .textStyle(TextStyles.panelTitle)
                    .accessibilityIdentifier("serverStatus.title")
                Text(detail)
                    .textStyle(TextStyles.toast, color: .text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("serverStatus.detail")
            }
            Spacer(minLength: 12)
            HStack(spacing: 8) { buttons() }
                .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(theme.color(.surface))
        .overlay(alignment: .leading) { theme.color(.stUnderfunded).frame(width: 3) }
        .overlay(alignment: .bottom) { theme.color(.border).frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("serverStatus")
    }

    private func card(title: String, detail: String, command: String?, settings: Bool, restart: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 18))
                .foregroundStyle(theme.color(.stUnderfunded))
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .textStyle(TextStyles.panelTitle)
                    .accessibilityIdentifier("serverStatus.title")
                Text(detail)
                    .textStyle(TextStyles.toast, color: .text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("serverStatus.detail")
                if let command {
                    HStack(spacing: 6) {
                        Text(command)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(theme.color(.text))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(theme.color(.surface3), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                            .textSelection(.enabled)
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(command, forType: .string)
                        } label: {
                            Image(systemName: "doc.on.doc")
                        }
                        .buttonStyle(.borderless)
                        .help(ShellCopy.Server.copyCommand)
                        .accessibilityLabel(ShellCopy.Server.copyCommand)
                        .accessibilityIdentifier("serverStatus.copy")
                    }
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 12)
            HStack(spacing: 8) {
                if FileManager.default.fileExists(atPath: services.supervisor.logURL.path), services.supervisor.didAttemptSpawn {
                    Button(ShellCopy.Server.showLog) { NSWorkspace.shared.open(services.supervisor.logURL) }
                        .accessibilityIdentifier("serverStatus.log")
                }
                if settings {
                    Button(ShellCopy.Server.openSettings) { services.showSettings() }
                        .accessibilityIdentifier("serverStatus.settings")
                }
                if restart {
                    restartButton
                } else {
                    Button(ShellCopy.Server.retry) {
                        Task {
                            await context.supervisor.ensureRunning()
                            await store.refetch()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("server.retry")
                }
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(theme.color(.surface))
        .overlay(alignment: .leading) { theme.color(.stUnderfunded).frame(width: 3) }
        .overlay(alignment: .bottom) { theme.color(.border).frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("serverStatus")
    }
}

/// The bottom of the sidebar: a quiet place for server state. A click
/// opens the Server settings.
public struct SidebarFooterView: View {
    @Environment(AppContext.self) private var context
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme

    public init() {}

    public var body: some View {
        let services = ShellServices.of(context)
        let state = services.supervisor.state
        let line: String = switch state {
        case .checking where !store.reachability.isUp: ShellCopy.Server.checkingShort
        case .starting: ShellCopy.Server.startingShort
        case .failed(.outdated), .failed(.outdatedOwn): ShellCopy.Server.outdatedTitle
        default: store.reachability.isUp ? ShellCopy.Server.connected : ShellCopy.Server.offline
        }
        let healthy = store.reachability.isUp && state.problem == nil
        Button {
            services.settingsTab = .server
            services.showSettings()
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(theme.color(healthy ? .stOnTrack : .stUnderfunded))
                    .frame(width: 6, height: 6)
                Text(line).textStyle(TextStyles.syncBadge)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(Self.tooltip(state, base: context.endpoint.baseURL.absoluteString))
        .accessibilityLabel(line)
        .accessibilityIdentifier("sidebar.server")
    }

    static func tooltip(_ state: SupervisorState, base: String) -> String {
        switch state {
        case .attached(let db): "\(base)\n\(db)"
        case .spawned(_, let db): "\(base) · \(ShellCopy.Server.startedHere)\n\(db)"
        case .failed(let problem): problem.title
        default: base
        }
    }
}
