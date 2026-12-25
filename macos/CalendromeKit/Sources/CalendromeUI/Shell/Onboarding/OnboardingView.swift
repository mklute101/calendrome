// No React source: first-run onboarding, presented as a sheet while
// `WindowLayout.onboardingPresented`. A thin renderer over
// `OnboardingModel`; it ends by handing the conversation to Claude in
// the terminal pane (plugin/skills/onboard/SKILL.md does the rest).

import SwiftUI
import AppKit
import CalendromeKit

public struct OnboardingView: View {
    @Environment(AppContext.self) private var context
    @Environment(\.theme) private var theme

    public init() {}

    private var model: OnboardingModel { ShellServices.of(context).onboarding }

    public var body: some View {
        let model = model
        VStack(spacing: 0) {
            ZStack {
                OnboardingStepView(step: model.step)
                    .id(model.step)
                    .transition(.asymmetric(
                        insertion: .move(edge: model.movedBack ? .leading : .trailing).combined(with: .opacity),
                        removal: .move(edge: model.movedBack ? .trailing : .leading).combined(with: .opacity)
                    ))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
            Divider().overlay(theme.color(.borderSoft))
            footer(model)
        }
        .animation(.smooth(duration: 0.32), value: model.step)
        .frame(width: 640, height: 560)
        .background(theme.color(.surface))
        .onAppear { if !Self.isSnapshot(context) { model.begin() } }
        .interactiveDismissDisabled()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding")
    }

    /// A snapshot sets the step itself; `begin` would rewind it.
    static func isSnapshot(_ context: AppContext) -> Bool {
        context.prefs.isEphemeral
    }

    // MARK: Footer

    private func footer(_ model: OnboardingModel) -> some View {
        HStack(spacing: 10) {
            if model.canGoBack {
                Button(ShellCopy.Onboarding.back) { model.back() }
                    .accessibilityIdentifier("onboarding.back")
            }
            // On every step, and on Escape: nobody is held in the sheet.
            // What was already chosen (the Claude folder) is kept.
            Button(ShellCopy.Onboarding.skip) { model.skip() }
                .buttonStyle(.link)
                .keyboardShortcut(.cancelAction)
                .help(ShellCopy.Onboarding.skipHelp)
                .accessibilityIdentifier("onboarding.skip")
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                ForEach(model.steps) { step in
                    Capsule()
                        .fill(theme.color(step == model.step ? .accent : .border))
                        .frame(width: step == model.step ? 18 : 6, height: 6)
                }
            }
            .animation(.smooth(duration: 0.25), value: model.step)
            .accessibilityElement()
            .accessibilityLabel(ShellCopy.Onboarding.progress(model.index + 1, model.steps.count))
            .accessibilityIdentifier("onboarding.progress")
            Spacer(minLength: 0)
            trailingButtons(model)
        }
        .controlSize(.large)
        .padding(.horizontal, 24)
        .frame(height: 64)
        .background(theme.color(.surface2))
    }

    @ViewBuilder
    private func trailingButtons(_ model: OnboardingModel) -> some View {
        switch model.step {
        case .welcome:
            primary(ShellCopy.Onboarding.welcomeAction) { model.advance() }
        case .notifications:
            Button(ShellCopy.Onboarding.notifyLater) { model.advance() }
                .accessibilityIdentifier("onboarding.later")
            if model.notificationAnswer == nil {
                primary(ShellCopy.Onboarding.notifyAllow) { model.requestNotifications() }
            } else {
                primary(ShellCopy.Onboarding.next) { model.advance() }
            }
        case .database:
            primary(ShellCopy.Onboarding.next) { model.advance() }
                .disabled(!model.canLeaveDatabase)
        case .claude:
            let claude = ShellServices.of(context).claude
            // Connect is the step's point; "Not Now" still moves on.
            if let plan = claude.plan(replaceExisting: false), !plan.isNoOp, plan.existing == nil, claude.results.isEmpty {
                Button(ShellCopy.Onboarding.notifyLater) { model.advance() }
                    .accessibilityIdentifier("onboarding.later")
                primary(claude.phase == .running ? ShellCopy.Claude.connecting : ShellCopy.Claude.connect) {
                    Task { await claude.connect() }
                }
                .disabled(claude.phase != .ready)
            } else {
                primary(ShellCopy.Onboarding.next) { model.advance() }
            }
        case .handoff:
            let configured = model.summary?.isEmpty == false
            if ShellServices.of(context).claude.blocksSkills {
                primary(ShellCopy.Onboarding.handoffJustShow) { model.finish(.show) }
            } else {
            Button(ShellCopy.Onboarding.handoffJustShow) { model.finish(.show) }
                .accessibilityIdentifier("onboarding.show")
            if configured {
                primary(ShellCopy.Onboarding.handoffPlan) { model.finish(.plan) }
            } else {
                primary(ShellCopy.Onboarding.handoffOnboard) { model.finish(.onboard) }
            }
            }
        default:
            primary(ShellCopy.Onboarding.next) { model.advance() }
        }
    }

    private func primary(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("onboarding.primary")
    }
}

/// One step: icon, title, the why, then what the step shows.
struct OnboardingStepView: View {
    @Environment(AppContext.self) private var context
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    let step: OnboardingStep

    private var services: ShellServices { ShellServices.of(context) }
    private var model: OnboardingModel { services.onboarding }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(systemName: step.symbol)
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(theme.color(.accent))
                .frame(width: 56, height: 56)
                .background(theme.color(.accentSoft), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 25, weight: .bold))
                .foregroundStyle(theme.color(.text))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 18)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("onboarding.title")
            Text(why)
                .font(.system(size: 14))
                .lineSpacing(3)
                .foregroundStyle(theme.color(.text2))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            if step == .claude {
                // The command list can be long (an existing registration, a failure).
                ScrollView { detail.padding(.top, 14) }
                    .scrollBounceBehavior(.basedOnSize)
            } else {
                detail.padding(.top, 22)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 44)
        .padding(.top, 40)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityIdentifier("onboarding.step.\(step.rawValue)")
    }

    private var configured: Bool { model.summary?.isEmpty == false }

    private var title: String {
        switch step {
        case .welcome: model.isReplay ? ShellCopy.Onboarding.welcomeBackTitle : ShellCopy.Onboarding.welcomeTitle
        case .database: ShellCopy.Database.title
        case .server: ShellCopy.Onboarding.serverTitle
        case .setup: configured ? ShellCopy.Onboarding.setupTitleConfigured : ShellCopy.Onboarding.setupTitleEmpty
        case .notifications: ShellCopy.Onboarding.notifyTitle
        case .claude: ShellCopy.Claude.title
        case .handoff: configured ? ShellCopy.Onboarding.handoffTitleConfigured : ShellCopy.Onboarding.handoffTitleEmpty
        }
    }

    private var why: String {
        switch step {
        case .welcome: ShellCopy.Onboarding.welcomeBody
        case .database: ShellCopy.Database.why
        case .server: ShellCopy.Onboarding.serverWhy
        case .setup:
            model.summary == nil
                ? (model.summaryUnavailable ? ShellCopy.Onboarding.setupUnavailable : ShellCopy.Onboarding.setupLoading)
                : (configured ? ShellCopy.Onboarding.setupWhyConfigured : ShellCopy.Onboarding.setupWhyEmpty)
        case .notifications: ShellCopy.Onboarding.notifyWhy
        case .claude: ShellCopy.Claude.why
        case .handoff:
            services.claude.blocksSkills ? ShellCopy.Claude.handoffNotConnected : configured ? ShellCopy.Onboarding.handoffWhyConfigured : ShellCopy.Onboarding.handoffWhyEmpty
        }
    }

    @ViewBuilder private var detail: some View {
        switch step {
        case .welcome: welcome
        case .database: database
        case .server: server
        case .setup: setup
        case .notifications: notifications
        case .claude: claude
        case .handoff: handoff
        }
    }

    // MARK: Welcome

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(ShellCopy.Onboarding.welcomePoints, id: \.title) { point in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: point.symbol)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(theme.color(.accent))
                        .frame(width: 24, height: 20)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(point.title)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(theme.color(.text))
                        Text(point.detail)
                            .font(.system(size: 12.5))
                            .foregroundStyle(theme.color(.text2))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            Text(model.isReplay ? ShellCopy.Onboarding.welcomeBackFootnote : ShellCopy.Onboarding.welcomeFootnote)
                .font(.system(size: 11.5))
                .foregroundStyle(theme.color(.textMuted))
                .padding(.top, 6)
        }
    }

    // MARK: Server

    private var server: some View {
        let state = services.supervisor.state
        let port = context.endpoint.port
        return card {
            switch state {
            case .idle, .checking, .waitingForSetup:
                statusRow(.working, ShellCopy.Onboarding.serverChecking)
            case .starting:
                statusRow(.working, ShellCopy.Onboarding.serverStarting)
            case .attached(let db):
                statusRow(.good, ShellCopy.Onboarding.serverAttached(port))
                caption(ShellCopy.Onboarding.serverDatabase(SettingsValidation.abbreviate(db)))
            case .spawned(_, let db):
                statusRow(.good, ShellCopy.Onboarding.serverSpawned(port))
                caption(ShellCopy.Onboarding.serverDatabase(SettingsValidation.abbreviate(db)))
            case .failed(let problem):
                statusRow(.bad, problem.title)
                Text(problem.detail)
                    .font(.system(size: 12.5))
                    .foregroundStyle(theme.color(.text2))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("onboarding.server.detail")
                HStack(spacing: 8) {
                    if case .noRepository = problem {
                        Button(ShellCopy.Onboarding.serverChooseFolder) { chooseRepository() }
                            .accessibilityIdentifier("onboarding.server.choose")
                    }
                    if let command = problem.command {
                        Button("\(ShellCopy.Server.copyCommand): \(command)") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(command, forType: .string)
                        }
                        .accessibilityIdentifier("onboarding.server.copy")
                    }
                    Button(ShellCopy.Server.retry) { model.retryServer() }
                        .accessibilityIdentifier("onboarding.server.retry")
                }
                .padding(.top, 4)
            }
        }
    }

    private func chooseRepository() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK, let url = panel.url { model.setRepository(url) }
    }

    // MARK: Setup

    @ViewBuilder private var setup: some View {
        if let summary = model.summary {
            if summary.isEmpty {
                card {
                    summaryRow(ShellCopy.Onboarding.categories) {
                        Text(summary.categories.map(\.name).joined(separator: ", "))
                            .font(.system(size: 12.5))
                            .foregroundStyle(theme.color(.text))
                    }
                    // The same proportional rows as the populated summary.
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(summary.categories) { category in
                            Text("\(category.name): \(category.window)")
                                .font(.system(size: 11.5))
                                .foregroundStyle(theme.color(.textMuted))
                        }
                    }
                }
            } else {
                card {
                    summaryRow(ShellCopy.Onboarding.categories) {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(summary.categories) { category in
                                HStack(spacing: 6) {
                                    Text(category.name)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(theme.color(.text))
                                    Text(category.window)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(theme.color(.textMuted))
                                }
                            }
                        }
                    }
                    Divider().overlay(theme.color(.borderSoft))
                    summaryRow(ShellCopy.Onboarding.projects) {
                        FlowChips(chips: summary.projects, more: summary.moreProjects)
                    }
                    Divider().overlay(theme.color(.borderSoft))
                    summaryRow(ShellCopy.Onboarding.envelopes) {
                        Text(summary.envelopeLine)
                            .font(.system(size: 12.5))
                            .foregroundStyle(theme.color(.text))
                    }
                }
            }
        } else if !model.summaryUnavailable {
            ProgressView().controlSize(.small)
        }
    }

    private func summaryRow<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .textStyle(TextStyles.groupHead)
                .frame(width: 110, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Notifications

    private var notifications: some View {
        VStack(alignment: .leading, spacing: 16) {
            // What a banner looks like, so the request is not abstract.
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "calendar.day.timeline.left")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(theme.color(.accent), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(ShellCopy.Onboarding.notifyPreviewTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.color(.text))
                    Text(ShellCopy.Onboarding.notifyPreviewBody)
                        .font(.system(size: 12))
                        .foregroundStyle(theme.color(.text2))
                }
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    ForEach([ShellCopy.Notifications.confirm, ShellCopy.Notifications.skip], id: \.self) { title in
                        Text(title)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(theme.color(.text2))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(theme.color(.surface3), in: Capsule())
                    }
                }
            }
            .padding(12)
            .background(theme.color(.surface2), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(theme.color(.borderSoft)))
            .themeShadow(theme.shadowCard)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 7) {
                ForEach(ShellCopy.Onboarding.notifyPoints, id: \.self) { point in
                    Label(point, systemImage: "checkmark")
                        .font(.system(size: 12.5))
                        .foregroundStyle(theme.color(.text2))
                }
            }
            if let answer = model.notificationAnswer {
                statusRow(answer ? .good : .bad, answer ? ShellCopy.Onboarding.notifyGranted : ShellCopy.Onboarding.notifyDenied)
            }
        }
    }

    // MARK: Claude

    private var claude: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Above the card: the command list can push anything under it out of sight.
            Label(ShellCopy.Claude.processedByAnthropic, systemImage: "info.circle")
                .font(.system(size: 12))
                .foregroundStyle(theme.color(.text2))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
                .padding(.bottom, 2)
                .accessibilityIdentifier("onboarding.claude.privacy")
            card { ClaudeConnectPanel(inOnboarding: true) }
            HStack(spacing: 8) {
                Image(systemName: "folder")
                    .foregroundStyle(theme.color(.textMuted))
                    .accessibilityHidden(true)
                Text(ShellCopy.Claude.folder)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.color(.text2))
                Text(SettingsValidation.abbreviate(model.claudeDirectory.path))
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(theme.color(model.claudeDirectoryExists ? .text : .stOverspent))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .accessibilityIdentifier("onboarding.claude.directory")
                Spacer(minLength: 8)
                Button(ShellCopy.Settings.choose) { chooseClaudeDirectory() }
                    .controlSize(.small)
                    .accessibilityIdentifier("onboarding.claude.choose")
            }
            .padding(.horizontal, 4)
            .help(ShellCopy.Onboarding.claudeWhy)
        }
    }

    // MARK: Database

    @ViewBuilder private var database: some View {
        if case .running(let path) = model.databaseChoice {
            card {
                statusRow(.good, ShellCopy.Database.runningTitle)
                Text(ShellCopy.Database.runningDetail(context.endpoint.port))
                    .font(.system(size: 12.5))
                    .foregroundStyle(theme.color(.text2))
                    .fixedSize(horizontal: false, vertical: true)
                caption(SettingsValidation.abbreviate(path))
            }
        } else {
            let picked: String? = if case .existing(let path) = model.databaseChoice { path } else { nil }
            VStack(alignment: .leading, spacing: 10) {
                option(
                    selected: model.databaseChoice == .fresh, title: ShellCopy.Database.fresh,
                    detail: model.freshDatabase.map {
                        model.freshDatabaseExists
                            ? ShellCopy.Database.freshExistsDetail(SettingsValidation.abbreviate($0))
                            : ShellCopy.Database.freshDetail(SettingsValidation.abbreviate($0))
                    } ?? ShellCopy.Database.noLocation,
                    id: "fresh"
                ) { model.databaseChoice = .fresh }
                option(
                    selected: picked != nil, title: ShellCopy.Database.existing,
                    detail: picked.map { SettingsValidation.abbreviate($0) } ?? ShellCopy.Database.existingDetail,
                    monospaced: picked != nil, id: "existing"
                ) { chooseDatabaseFile() }
                if let picked, !FileManager.default.fileExists(atPath: picked) {
                    statusRow(.bad, ShellCopy.Database.existingMissing)
                }
                Label(ShellCopy.Database.promise, systemImage: "lock")
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.color(.textMuted))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
    }

    private func option(
        selected: Bool, title: String, detail: String, monospaced: Bool = false, id: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 15))
                    .foregroundStyle(theme.color(selected ? .accent : .textMuted))
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(theme.color(.text))
                    Text(detail)
                        .font(.system(size: 12, design: monospaced ? .monospaced : .default))
                        .foregroundStyle(theme.color(.text2))
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.color(.surface2), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(theme.color(selected ? .accent : .borderSoft), lineWidth: selected ? 1.5 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("onboarding.database.\(id)")
    }

    private func chooseDatabaseFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.message = ShellCopy.Database.promise
        if panel.runModal() == .OK, let url = panel.url { model.databaseChoice = .existing(url.path) }
    }

    private func chooseClaudeDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = model.claudeDirectory
        if panel.runModal() == .OK, let url = panel.url { model.claudeDirectory = url }
    }

    // MARK: Hand-off

    @ViewBuilder private var handoff: some View {
        if !configured {
            card {
                ForEach(ShellCopy.Onboarding.handoffPrompts, id: \.self) { prompt in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "text.bubble")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.color(.accent))
                            .padding(.top, 2)
                            .accessibilityHidden(true)
                        Text(prompt)
                            .font(.system(size: 13))
                            .italic()
                            .foregroundStyle(theme.color(.text))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        HStack(spacing: 6) {
            Image(systemName: "terminal")
                .accessibilityHidden(true)
            Text(ClaudeCommand.line(context.endpoint.claudeCommand, prompt: configured ? ShellCopy.Onboarding.weekPrompt : ShellCopy.Onboarding.onboardPrompt))
                .font(.system(size: 11.5, design: .monospaced))
            Text("·")
            Text(SettingsValidation.abbreviate(model.claudeDirectory.path))
                .font(.system(size: 11.5, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .foregroundStyle(theme.color(.textMuted))
        .padding(.top, configured ? 0 : 14)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("onboarding.handoff.command")
        Label(ShellCopy.privacyLine, systemImage: "lock")
            .font(.system(size: 11.5))
            .foregroundStyle(theme.color(.textMuted))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 14)
            .accessibilityIdentifier("onboarding.handoff.privacy")
    }

    // MARK: Pieces

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) { content() }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.color(.surface2), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(theme.color(.borderSoft)))
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5, design: .monospaced))
            .foregroundStyle(theme.color(.textMuted))
            .lineLimit(3)
            .truncationMode(.middle)
            .textSelection(.enabled)
    }

    private enum Mark { case working, good, bad }

    private func statusRow(_ mark: Mark, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            switch mark {
            case .working:
                ProgressView().controlSize(.small).frame(width: 16)
            case .good:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(theme.color(.stOnTrack)).frame(width: 16)
            case .bad:
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(theme.color(.stUnderfunded)).frame(width: 16)
            }
            Text(text)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(theme.color(.text))
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("onboarding.status")
    }
}

/// Project chips that wrap.
private struct FlowChips: View {
    @Environment(\.theme) private var theme
    let chips: [OnboardingSummary.ProjectChip]
    let more: Int

    var body: some View {
        WrapLayout(spacing: 6) {
            ForEach(chips) { chip in
                HStack(spacing: 5) {
                    Circle().fill(theme.color(hex: chip.color)).frame(width: 7, height: 7)
                    Text(chip.name)
                        .font(.system(size: 12))
                        .foregroundStyle(theme.color(.text))
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(theme.color(.surface3), in: Capsule())
            }
            if more > 0 {
                Text(ShellCopy.Onboarding.more(more))
                    .font(.system(size: 12))
                    .foregroundStyle(theme.color(.textMuted))
                    .padding(.vertical, 3)
            }
        }
    }
}

/// Left-to-right, wrapping to the next line.
struct WrapLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal.width ?? .infinity, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, point) in arrange(bounds.width, subviews).points.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }

    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (points: [CGPoint], size: CGSize) {
        var points: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return (points, CGSize(width: widest, height: y + rowHeight))
    }
}
