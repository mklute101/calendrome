// No React source: the embedded Claude Code terminal (plan item 3,
// superseding the xterm.js prototype of issue #38). A tab strip over the
// active session's SwiftTerm view; draws `SwiftTermBridge`, nothing more.

import SwiftUI
import CalendromeKit

public struct TerminalPaneView: View {
    @Environment(AppContext.self) private var context
    private let detached: Bool

    public init() {
        detached = false
    }

    /// The pane as the content of its own window.
    init(detached: Bool) {
        self.detached = detached
    }

    public var body: some View {
        if let bridge = context.terminalPane, bridge.isDetached, !detached {
            TerminalDetachedPlaceholder(bridge: bridge)
        } else if let bridge = context.terminalPane {
            TerminalPaneContent(bridge: bridge, detached: detached)
        } else {
            // Features not registered (a bare test context): nothing to host.
            Text(TerminalCopy.paneLabel)
                .textStyle(TextStyles.empty)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("terminalPane")
        }
    }
}

struct TerminalPaneContent: View {
    @Bindable var bridge: SwiftTermBridge
    let detached: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            TerminalTabStrip(bridge: bridge, detached: detached)
            theme.color(.border).frame(height: 1)
            if bridge.composer != nil {
                TerminalComposerBar(bridge: bridge)
                theme.color(.borderSoft).frame(height: 1)
            }
            ZStack(alignment: .bottom) {
                Color(bridge.palette.background)
                if let session = bridge.activeSession {
                    Group {
                        // No process will ever write here (a snapshot's canned tab, a
                        // Claude tab of a sandboxed launch): a still picture is enough.
                        if session.isPreview || !session.spawns {
                            TerminalPreviewView(session: session, palette: bridge.palette)
                        } else {
                            TerminalHostView(session: session, background: bridge.palette.background.nsColor)
                        }
                    }
                    .padding(EdgeInsets(top: 6, leading: 10, bottom: 4, trailing: 2))
                    .accessibilityLabel(session.title)
                    TerminalStatusBanner(bridge: bridge, session: session)
                } else {
                    TerminalEmptyState(bridge: bridge)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(theme.color(.surface2))
        .onAppear {
            bridge.setScheme(theme.scheme)
            bridge.startActiveIfWaiting()
        }
        .onChange(of: theme.scheme) { _, scheme in bridge.setScheme(scheme) }
        .task { await bridge.checkCommand() }
        .alert(
            closeTitle,
            isPresented: Binding(
                get: { bridge.closeConfirmationID != nil },
                set: { if !$0 { bridge.closeConfirmationID = nil } }
            )
        ) {
            Button(TerminalCopy.closeTab, role: .destructive) {
                if let id = bridge.closeConfirmationID { bridge.close(id) }
            }
            .accessibilityIdentifier("terminal.close.confirm")
            Button(TerminalCopy.cancel, role: .cancel) { bridge.closeConfirmationID = nil }
                .accessibilityIdentifier("terminal.close.cancel")
        } message: {
            Text(TerminalCopy.closeMessage)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(TerminalCopy.paneLabel)
        .accessibilityIdentifier("terminalPane")
    }

    private var closeTitle: String {
        TerminalCopy.closeTitle(bridge.closeConfirmationID.flatMap(bridge.session)?.title ?? "")
    }
}

/// The docked slot while the pane lives in its own window.
struct TerminalDetachedPlaceholder: View {
    let bridge: SwiftTermBridge
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "macwindow.on.rectangle")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(theme.color(.textMuted))
                .accessibilityHidden(true)
            VStack(spacing: 4) {
                Text(TerminalCopy.detachedTitle).textStyle(TextStyles.insightsRowTitle)
                Text(TerminalCopy.detachedBody).textStyle(TextStyles.empty)
            }
            HStack(spacing: 8) {
                Button(TerminalCopy.dock) { bridge.attach() }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("terminal.detached.dock")
                Button(TerminalCopy.showWindow) { bridge.reveal() }
                    .accessibilityIdentifier("terminal.detached.show")
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.color(.surface2))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("terminalPane")
    }
}

/// A canned tab (snapshots): the terminal as a picture of itself.
struct TerminalPreviewView: View {
    let session: TerminalSession
    let palette: TerminalPalette

    var body: some View {
        GeometryReader { proxy in
            if let image = session.previewImage(size: proxy.size, background: palette.background.nsColor) {
                Image(nsImage: image)
            }
        }
    }
}

// MARK: Tab strip

struct TerminalTabStrip: View {
    @Bindable var bridge: SwiftTermBridge
    let detached: Bool
    @Environment(\.theme) private var theme
    @Environment(CommandRegistry.self) private var commands

    static let height: CGFloat = 38

    var body: some View {
        HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 3) {
                    ForEach(Array(bridge.tabs.enumerated()), id: \.element.id) { index, session in
                        TerminalTabView(bridge: bridge, session: session, index: index)
                    }
                }
                .padding(.horizontal, 6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Menu {
                Button(TerminalCopy.newClaude, systemImage: "sparkle") { bridge.newClaudeSession() }
                    .accessibilityIdentifier("terminal.new.claude")
                Button(TerminalCopy.newShell, systemImage: "terminal") { bridge.newShellSession() }
                    .accessibilityIdentifier("terminal.new.shell")
                Button(TerminalCopy.continueLast, systemImage: "arrow.uturn.backward") {
                    bridge.newClaudeSession(resume: .latest)
                }
                .accessibilityIdentifier("terminal.new.continue")
                Divider()
                ForEach(ClaudeQuickLaunch.allCases, id: \.self) { quick in
                    Button(quick.shortTitle, systemImage: quick.symbol) { bridge.launch(quick) }
                        .accessibilityIdentifier("terminal.quick.\(quick.rawValue)")
                }
            } label: {
                Image(systemName: "plus")
            } primaryAction: {
                bridge.newTab()
            }
            .terminalStripButton()
            .help(TerminalCopy.newTab)
            .accessibilityLabel(TerminalCopy.newTab)
            .accessibilityIdentifier("terminal.new")

            Menu {
                ForEach(["terminal.find", "terminal.clear", "terminal.restart"], id: \.self) { id in
                    if let command = commands.command(id) { CommandItem(command: command) }
                }
                Divider()
                ForEach(["terminal.bigger", "terminal.smaller", "terminal.actualSize"], id: \.self) { id in
                    if let command = commands.command(id) { CommandItem(command: command) }
                }
                Divider()
                Button(bridge.isDetached ? TerminalCopy.dock : TerminalCopy.popOut,
                       systemImage: bridge.isDetached ? "rectangle.righthalf.inset.filled" : "macwindow.on.rectangle") {
                    if bridge.isDetached { bridge.attach() } else { bridge.detach() }
                }
                .accessibilityIdentifier("terminal.detach")
                Button(TerminalCopy.hide, systemImage: "eye.slash") { bridge.toggleVisibility() }
                    .accessibilityIdentifier("terminal.hide")
                Divider()
                Button(TerminalCopy.settings, systemImage: "gearshape") { bridge.settingsPresented = true }
                    .accessibilityIdentifier("terminal.settings.open")
            } label: {
                Image(systemName: "ellipsis")
            }
            .terminalStripButton()
            .help(TerminalCopy.more)
            .accessibilityLabel(TerminalCopy.more)
            .accessibilityIdentifier("terminal.more")
            .popover(isPresented: $bridge.settingsPresented, arrowEdge: .bottom) {
                TerminalSettingsView(bridge: bridge)
            }
        }
        .padding(.trailing, 8)
        // Room for the window buttons when the strip is the title bar.
        .padding(.leading, detached ? 74 : 0)
        .frame(height: Self.height)
        .background(theme.color(.surface2))
    }
}

private extension View {
    func terminalStripButton() -> some View {
        self
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .frame(width: 26, height: 24)
            .contentShape(Rectangle())
    }
}

struct TerminalTabView: View {
    @Bindable var bridge: SwiftTermBridge
    let session: TerminalSession
    let index: Int
    @Environment(\.theme) private var theme
    @State private var draft = ""
    @FocusState private var renameFocused: Bool

    private var isActive: Bool { bridge.activeSessionID == session.id }
    private var isHovered: Bool { bridge.hoveredTabID == session.id }
    private var isRenaming: Bool { bridge.renamingID == session.id }

    var body: some View {
        HStack(spacing: 6) {
            glyph
            if isRenaming {
                TextField(TerminalCopy.tabNamePlaceholder, text: $draft)
                    .textFieldStyle(.plain)
                    .font(theme.font(TextStyles.button))
                    .foregroundStyle(theme.color(.text))
                    .focused($renameFocused)
                    .onSubmit { bridge.rename(session.id, to: draft) }
                    .onExitCommand { bridge.renamingID = nil }
                    .onAppear {
                        draft = session.customTitle ?? session.title
                        renameFocused = true
                    }
                    .frame(minWidth: 80)
                    .accessibilityLabel(TerminalCopy.renameTab)
                    .accessibilityIdentifier("terminal.tab.\(index).name")
            } else {
                Text(session.title)
                    .textStyle(TextStyles.button, color: isActive ? .text : .text2)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Button {
                bridge.requestClose(session.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(theme.color(.textMuted))
                    .frame(width: 16, height: 16)
                    .background(
                        Circle().fill(theme.color(isHovered ? .surface3 : .surface2).opacity(isActive || isHovered ? 1 : 0))
                    )
            }
            .buttonStyle(.plain)
            .opacity(isActive || isHovered ? 1 : 0)
            .help(TerminalCopy.closeTab)
            .accessibilityLabel("\(TerminalCopy.closeTab): \(session.title)")
            .accessibilityIdentifier("terminal.tab.\(index).close")
        }
        .padding(.leading, 9)
        .padding(.trailing, 6)
        .frame(height: 26)
        .frame(minWidth: 84, maxWidth: 200)
        .background(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                .fill(isActive ? Color(bridge.palette.background) : theme.color(.surface3).opacity(isHovered ? 1 : 0))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                .strokeBorder(theme.color(.border).opacity(isActive ? 1 : 0), lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
        .onTapGesture(count: 2) { bridge.renamingID = session.id }
        .onTapGesture { bridge.select(session.id) }
        .onHover { inside in
            if inside { bridge.hoveredTabID = session.id } else if bridge.hoveredTabID == session.id { bridge.hoveredTabID = nil }
        }
        .onDrag {
            bridge.draggingTabID = session.id
            return NSItemProvider(object: session.id.uuidString as NSString)
        }
        .onDrop(of: [.plainText], delegate: TerminalTabDropDelegate(bridge: bridge, target: session.id))
        .contextMenu {
            Button(TerminalCopy.renameTab) { bridge.renamingID = session.id }
            Button(TerminalCopy.restart) { bridge.restart(session.id) }
            Divider()
            Button(TerminalCopy.moveLeft) { bridge.move(session.id, by: -1) }
                .disabled(!bridge.canMove(session.id, by: -1))
            Button(TerminalCopy.moveRight) { bridge.move(session.id, by: 1) }
                .disabled(!bridge.canMove(session.id, by: 1))
            Divider()
            Button(TerminalCopy.closeTab) { bridge.requestClose(session.id) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(session.title)
        .accessibilityValue(stateLabel)
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { bridge.select(session.id) }
        .accessibilityIdentifier("terminal.tab.\(index)")
    }

    private var stateLabel: String {
        switch session.state {
        case .idle: TerminalCopy.notStarted
        case .running: TerminalCopy.running
        case .exited(let code): TerminalCopy.exited(code)
        case .failed(let message): TerminalCopy.failed(message)
        }
    }

    /// The kind while it runs; a state dot once it has ended.
    @ViewBuilder private var glyph: some View {
        switch session.state {
        case .running:
            Image(systemName: session.launch.kind == .claude ? "sparkle" : "terminal")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(theme.color(session.launch.kind == .claude ? .accent : .textMuted))
                .frame(width: 12)
        case .idle:
            Circle().strokeBorder(theme.color(.stNeutral), lineWidth: 1.5).frame(width: 7, height: 7).frame(width: 12)
        case .exited(let code):
            Circle().fill(theme.color(code == 0 ? .stDone : .stOverspent)).frame(width: 7, height: 7).frame(width: 12)
        case .failed:
            Circle().fill(theme.color(.stOverspent)).frame(width: 7, height: 7).frame(width: 12)
        }
    }
}

/// Reorders live: the dragged tab takes the place of the one it enters.
struct TerminalTabDropDelegate: DropDelegate {
    let bridge: SwiftTermBridge
    let target: UUID

    func dropEntered(info: DropInfo) {
        guard let dragged = bridge.draggingTabID, dragged != target,
              let index = bridge.tabs.firstIndex(where: { $0.id == target })
        else { return }
        withAnimation(.snappy(duration: 0.18)) { bridge.move(dragged, to: index) }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        bridge.draggingTabID = nil
        return true
    }
}

// MARK: Empty state

struct TerminalEmptyState: View {
    @Bindable var bridge: SwiftTermBridge
    @Environment(\.theme) private var theme
    @Environment(AppContext.self) private var context

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "sparkle")
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(theme.color(.accent))
                .accessibilityHidden(true)
            VStack(spacing: 4) {
                Text(TerminalCopy.emptyTitle).textStyle(TextStyles.insightsRowTitle)
                Text(TerminalCopy.emptyBody).textStyle(TextStyles.empty)
                    .multilineTextAlignment(.center)
            }
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    quick(.planWeek)
                    quick(.today)
                }
                GridRow {
                    quick(.status)
                    quick(.blockTime)
                }
            }
            .frame(maxWidth: 340)
            if ShellServices.of(context).claude.blocksSkills {
                VStack(spacing: 6) {
                    Label(ShellCopy.Claude.notConnectedTitle, systemImage: "link.badge.plus")
                        .textStyle(TextStyles.railNote, color: .text2)
                    Button(ShellCopy.Claude.openConnect) { ShellServices.of(context).offerConnect() }
                        .controlSize(.small)
                        .accessibilityIdentifier("terminal.empty.connect")
                }
                .help(ShellCopy.Claude.notConnectedBody)
            }
            HStack(spacing: 8) {
                Button(TerminalCopy.newClaude) { bridge.newClaudeSession() }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("terminal.empty.claude")
                Button(TerminalCopy.newShell) { bridge.newShellSession() }
                    .accessibilityIdentifier("terminal.empty.shell")
            }
            .controlSize(.regular)
            Text(TerminalCopy.startsIn(abbreviated(bridge.claudeDirectory)))
                .textStyle(TextStyles.blockMeta)
                .lineLimit(1)
                .truncationMode(.middle)
            if bridge.commandStatus == .missing {
                Label(TerminalCopy.commandMissing(bridge.claudeCommand), systemImage: "exclamationmark.triangle")
                    .textStyle(TextStyles.railNote, color: .stOverspent)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("terminal.empty.missing")
            }
        }
        .padding(24)
        .frame(maxWidth: 420)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("terminal.empty")
    }

    private func quick(_ quick: ClaudeQuickLaunch) -> some View {
        Button {
            bridge.launch(quick)
        } label: {
            Label(quick.shortTitle, systemImage: quick.symbol)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .controlSize(.large)
        .help(quick.subtitle)
        .accessibilityIdentifier("terminal.empty.\(quick.rawValue)")
    }

    private func abbreviated(_ path: String) -> String {
        (path as NSString).abbreviatingWithTildeInPath
    }
}

// MARK: Status banner

/// What happened to the process, with the way forward: over the bottom
/// of the terminal once it has ended, failed, or not started.
struct TerminalStatusBanner: View {
    @Bindable var bridge: SwiftTermBridge
    let session: TerminalSession
    @Environment(\.theme) private var theme

    var body: some View {
        if let content {
            HStack(spacing: 10) {
                Image(systemName: content.symbol)
                    .foregroundStyle(theme.color(content.tint))
                    .accessibilityHidden(true)
                Text(content.message)
                    .textStyle(TextStyles.toast)
                    .lineLimit(2)
                Spacer(minLength: 8)
                if let action = content.action {
                    Button(action) { session.state == .idle ? session.start() : bridge.restart(session.id) }
                        .accessibilityIdentifier("terminal.banner.restart")
                }
                Button(TerminalCopy.closeTab) { bridge.close(session.id) }
                    .accessibilityIdentifier("terminal.banner.close")
            }
            .controlSize(.small)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(theme.color(.surface), in: RoundedRectangle(cornerRadius: DesignTokens.Radius.radiusLarge))
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.radiusLarge).strokeBorder(theme.color(.border), lineWidth: 1)
            )
            .themeShadow(theme.shadowPop)
            .padding(12)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("terminal.banner")
        }
    }

    private struct Content {
        var symbol: String
        var tint: ColorToken
        var message: String
        var action: String?
    }

    private var content: Content? {
        switch session.state {
        case .running:
            nil
        case .exited(let code):
            Content(
                symbol: code == 0 ? "checkmark.circle.fill" : "exclamationmark.octagon.fill",
                tint: code == 0 ? .stDone : .stOverspent,
                message: TerminalCopy.exited(code), action: session.spawns || session.isPreview ? TerminalCopy.restart : nil
            )
        case .failed(let message):
            Content(symbol: "exclamationmark.octagon.fill", tint: .stOverspent, message: TerminalCopy.failed(message),
                    action: session.spawns || session.isPreview ? TerminalCopy.restart : nil)
        case .idle:
            if let note = session.idleNote {
                Content(symbol: "pause.circle", tint: .stNeutral, message: note, action: nil)
            } else {
                Content(
                    symbol: "play.circle", tint: .accent,
                    message: session.launch.kind == .claude && session.startsWhenShown ? TerminalCopy.resume : TerminalCopy.notStarted,
                    action: TerminalCopy.start
                )
            }
        }
    }
}

// MARK: Composer

/// One sentence for Claude, about the chip on its left.
struct TerminalComposerBar: View {
    @Bindable var bridge: SwiftTermBridge
    @Environment(\.theme) private var theme
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Text(bridge.composer?.chip ?? "")
                .textStyle(TextStyles.pill, color: .accent)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(theme.color(.accentSoft), in: RoundedRectangle(cornerRadius: DesignTokens.Radius.chip))
                .frame(maxWidth: 220, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityIdentifier("terminal.composer.chip")
            TextField(
                bridge.composer?.placeholder ?? "",
                text: Binding(get: { bridge.composer?.text ?? "" }, set: { bridge.composer?.text = $0 })
            )
            .textFieldStyle(.plain)
            .font(theme.font(TextStyles.field))
            .foregroundStyle(theme.color(.text))
            .focused($focused)
            .onSubmit { bridge.submitComposer() }
            .onExitCommand { bridge.cancelComposer() }
            .accessibilityLabel(TerminalCopy.send)
            .accessibilityIdentifier("terminal.composer.field")
            Button {
                bridge.submitComposer()
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(theme.color(.accent))
            }
            .buttonStyle(.plain)
            .help(TerminalCopy.send)
            .accessibilityLabel(TerminalCopy.send)
            .accessibilityIdentifier("terminal.composer.send")
            Button {
                bridge.cancelComposer()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(theme.color(.textMuted))
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .help(TerminalCopy.composerCancel)
            .accessibilityLabel(TerminalCopy.composerCancel)
            .accessibilityIdentifier("terminal.composer.cancel")
        }
        .padding(.horizontal, 10)
        .frame(height: 40)
        .background(theme.color(.surface))
        .onAppear { focused = true }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("terminal.composer")
    }
}

/// "Ask Claude About This…" for a context menu: any feature drops it in.
public struct AskClaudeButton: View {
    @Environment(AppContext.self) private var context
    let subject: ClaudeSubject

    public init(_ subject: ClaudeSubject) {
        self.subject = subject
    }

    public var body: some View {
        Button(TerminalCopy.askClaude, systemImage: "sparkle") { context.askClaude(about: subject) }
            .accessibilityIdentifier("askClaude")
    }
}
