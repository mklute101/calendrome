// No React source: what Claude Code has and the one button that
// connects it. Shown in onboarding and in Settings > Claude. Every
// command is on screen before it runs.

import SwiftUI
import CalendromeKit

public struct ClaudeConnectPanel: View {
    @Environment(AppContext.self) private var context
    @Environment(\.theme) private var theme
    /// Onboarding puts Connect in its footer and never offers Disconnect.
    var inOnboarding = false
    @State private var confirmingDisconnect = false

    public init(inOnboarding: Bool = false) {
        self.inOnboarding = inOnboarding
    }

    private var claude: ClaudeConnection { ShellServices.of(context).claude }

    public var body: some View {
        let claude = claude
        VStack(alignment: .leading, spacing: 9) {
            switch claude.phase {
            case .unavailable(let why):
                row(.off, why)
            case .idle where claude.state == nil, .looking where claude.state == nil:
                row(.working, ShellCopy.Claude.looking)
            default:
                if let state = claude.state { known(state, claude) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("claudeConnect")
    }

    @ViewBuilder
    private func known(_ state: ClaudeState, _ claude: ClaudeConnection) -> some View {
        if let path = state.claudePath {
            row(.good, ShellCopy.Claude.found(SettingsValidation.abbreviate(path)))
            registrationRow(state, claude)
            row(state.pluginInstalled ? .good : .off, state.pluginInstalled ? ShellCopy.Claude.pluginInstalled : ShellCopy.Claude.pluginNone)
            switch claude.databaseCheck {
            case .different(let theirs, let ours):
                warning(ShellCopy.Claude.splitBrain(
                    claude: SettingsValidation.abbreviate(theirs), app: SettingsValidation.abbreviate(ours)
                ))
                .accessibilityIdentifier("claudeConnect.splitBrain")
            case .unknown:
                warning(ShellCopy.Claude.splitBrainUnknown)
            case .same, .notRegistered:
                EmptyView()
            }
            if !claude.results.isEmpty { results(claude) }
            actions(state, claude)
        } else {
            row(.bad, ShellCopy.Claude.missing)
            note(ShellCopy.Claude.missingDetail)
            Button(ShellCopy.Claude.refresh) { Task { await claude.refresh() } }
                .accessibilityIdentifier("claudeConnect.refresh")
        }
    }

    @ViewBuilder
    private func registrationRow(_ state: ClaudeState, _ claude: ClaudeConnection) -> some View {
        if let registration = state.registration {
            if let launcher = claude.launcherPath, ClaudeConnectPlanner.isLauncher(registration, launcher: launcher) {
                row(.good, ShellCopy.Claude.serverOurs)
            } else {
                row(.good, ShellCopy.Claude.serverOther(SettingsValidation.abbreviate(registration.commandLine)))
            }
        } else {
            row(.off, ShellCopy.Claude.serverNone)
        }
    }

    // MARK: Connect, Disconnect

    @ViewBuilder
    private func actions(_ state: ClaudeState, _ claude: ClaudeConnection) -> some View {
        let busy = claude.phase == .running || claude.phase == .looking
        if confirmingDisconnect {
            let steps = claude.disconnectSteps
            if steps.isEmpty {
                note(ShellCopy.Claude.disconnectNothing)
            } else {
                commands(ShellCopy.Claude.undoWillRun, steps)
            }
            HStack(spacing: 8) {
                if !steps.isEmpty {
                    Button(ShellCopy.Claude.disconnectNow) {
                        confirmingDisconnect = false
                        Task { await claude.disconnect() }
                    }
                    .accessibilityIdentifier("claudeConnect.disconnect.confirm")
                }
                Button(ShellCopy.Onboarding.back) { confirmingDisconnect = false }
            }
        } else if let plan = claude.plan(replaceExisting: false) {
            let existing = plan.existing
            if !plan.isNoOp {
                commands(ShellCopy.Claude.willRun, plan.steps)
            }
            if let existing {
                // Asked, never assumed: the old target is named and both outcomes are shown.
                note(ShellCopy.Claude.existingQuestion(
                    SettingsValidation.abbreviate(existing.commandLine),
                    existing.database.map { SettingsValidation.abbreviate($0) }
                ))
                if let replacing = claude.plan(replaceExisting: true) {
                    commands(ShellCopy.Claude.replace, replacing.steps.filter { !plan.steps.contains($0) })
                }
            }
            HStack(spacing: 8) {
                if claude.phase == .running {
                    ProgressView().controlSize(.small)
                    Text(ShellCopy.Claude.connecting).font(.system(size: 12)).foregroundStyle(theme.color(.text2))
                } else {
                    if existing != nil {
                        if !plan.isNoOp {
                            Button(ShellCopy.Claude.keepExisting) { Task { await claude.connect(replaceExisting: false) } }
                                .accessibilityIdentifier("claudeConnect.keep")
                        }
                        Button(ShellCopy.Claude.replace) { Task { await claude.connect(replaceExisting: true) } }
                            .accessibilityIdentifier("claudeConnect.replace")
                    } else if !plan.isNoOp, !inOnboarding {
                        Button(claude.results.isEmpty ? ShellCopy.Claude.connect : ShellCopy.Claude.finish) {
                            Task { await claude.connect() }
                        }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("claudeConnect.connect")
                    }
                    if !inOnboarding {
                        Button(ShellCopy.Claude.refresh) { Task { await claude.refresh() } }
                            .accessibilityIdentifier("claudeConnect.refresh")
                        if state.registration != nil || state.pluginInstalled {
                            Button(ShellCopy.Claude.disconnect) { confirmingDisconnect = true }
                                .accessibilityIdentifier("claudeConnect.disconnect")
                        }
                    }
                }
            }
            .disabled(busy)
            .controlSize(.small)
            .padding(.top, 2)
        }
    }

    private func commands(_ heading: String, _ steps: [ConnectStep]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(heading)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(theme.color(.textMuted))
            VStack(alignment: .leading, spacing: 3) {
                ForEach(steps) { step in
                    Text(step.display)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(theme.color(.text))
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.color(.surface3), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("claudeConnect.commands")
    }

    private func results(_ claude: ClaudeConnection) -> some View {
        let failed = claude.results.first { !$0.ok }
        return VStack(alignment: .leading, spacing: 3) {
            ForEach(claude.results) { result in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: result.ok ? "checkmark" : "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(theme.color(result.ok ? .stOnTrack : .stOverspent))
                        .frame(width: 12)
                    Text(result.step.display)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(theme.color(.text2))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            if let failed {
                Text(failed.output.isEmpty ? ShellCopy.Claude.failed : "\(failed.output)\n\(ShellCopy.Claude.failed)")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.color(.stOverspent))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            } else if claude.lastAction == .disconnect {
                note(ShellCopy.Claude.disconnected)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("claudeConnect.results")
    }

    // MARK: Pieces

    private enum Mark { case working, good, bad, off }

    private func row(_ mark: Mark, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            switch mark {
            case .working: ProgressView().controlSize(.small).frame(width: 16)
            case .good: Image(systemName: "checkmark.circle.fill").foregroundStyle(theme.color(.stOnTrack)).frame(width: 16)
            case .bad: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(theme.color(.stUnderfunded)).frame(width: 16)
            case .off: Image(systemName: "circle").foregroundStyle(theme.color(.textMuted)).frame(width: 16)
            }
            Text(text)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(theme.color(.text))
                .lineLimit(2)
                .truncationMode(.middle)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("claudeConnect.status")
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(theme.color(.text2))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func warning(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(theme.color(.stUnderfunded))
                .frame(width: 16)
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(theme.color(.text))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
