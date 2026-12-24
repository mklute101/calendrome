// No React source: the terminal's settings (directory, command, extra
// arguments, font, scrollback, restore). Shown from the pane's menu; the
// Settings scene can embed it too: `TerminalSettingsView()`.

import SwiftUI
import AppKit
import CalendromeKit

public struct TerminalSettingsView: View {
    @Environment(AppContext.self) private var context
    private let given: SwiftTermBridge?
    private let width: CGFloat?

    /// Reads the bridge from the Environment. `width` nil fills the
    /// container (the Settings window's Claude tab); the pane's popover
    /// keeps its own 440pt.
    public init(width: CGFloat? = 440) {
        given = nil
        self.width = width
    }

    init(bridge: SwiftTermBridge) {
        given = bridge
        width = 440
    }

    public var body: some View {
        if let bridge = given ?? context.terminalPane {
            TerminalSettingsForm(bridge: bridge, width: width)
        }
    }
}

struct TerminalSettingsForm: View {
    @Bindable var bridge: SwiftTermBridge
    var width: CGFloat? = 440
    @Environment(\.theme) private var theme
    @State private var directory = ""
    @State private var command = ""
    @State private var extra = ""

    var body: some View {
        Form {
            Section(TerminalCopy.settingsClaude) {
                LabeledContent(TerminalCopy.settingsDirectory) {
                    HStack(spacing: 6) {
                        TextField(TerminalCopy.settingsDirectory, text: $directory)
                            .labelsHidden()
                            .onSubmit(commit)
                            .accessibilityIdentifier("terminal.settings.directory")
                        Button(TerminalCopy.settingsChoose, action: chooseDirectory)
                            .accessibilityIdentifier("terminal.settings.choose")
                    }
                }
                TextField(TerminalCopy.settingsCommand, text: $command)
                    .onSubmit(commit)
                    .accessibilityIdentifier("terminal.settings.command")
                TextField(TerminalCopy.settingsExtra, text: $extra, prompt: Text("--model opus"))
                    .onSubmit(commit)
                    .help(TerminalCopy.settingsExtraHint)
                    .accessibilityIdentifier("terminal.settings.extra")
                status
            }
            Section(TerminalCopy.settingsSessions) {
                Picker(TerminalCopy.settingsNewTab, selection: $bridge.settings.newTabKind) {
                    Text(TerminalCopy.kindClaude).tag(TerminalSession.Kind.claude)
                    Text(TerminalCopy.kindShell).tag(TerminalSession.Kind.shell)
                }
                .accessibilityIdentifier("terminal.settings.newTab")
                Toggle(TerminalCopy.settingsRestore, isOn: $bridge.settings.restoreSessions)
                    .help(TerminalCopy.settingsRestoreHint)
                    .accessibilityIdentifier("terminal.settings.restore")
            }
            Section(TerminalCopy.settingsAppearance) {
                Picker(TerminalCopy.settingsFont, selection: fontBinding) {
                    Text(TerminalCopy.settingsSystemFont).tag("")
                    ForEach(families, id: \.self) { Text($0).tag($0) }
                }
                .accessibilityIdentifier("terminal.settings.font")
                Stepper(value: $bridge.settings.fontSize, in: TerminalSettings.fontSizeRange, step: 1) {
                    LabeledContent(TerminalCopy.settingsSize, value: "\(Int(bridge.settings.fontSize)) pt")
                }
                .accessibilityIdentifier("terminal.settings.size")
                Stepper(value: $bridge.settings.scrollback, in: TerminalSettings.scrollbackRange, step: 1000) {
                    LabeledContent(TerminalCopy.settingsScrollback, value: TerminalCopy.scrollbackLines(bridge.settings.scrollback))
                }
                .accessibilityIdentifier("terminal.settings.scrollback")
            }
        }
        .formStyle(.grouped)
        .frame(width: width)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            directory = (bridge.claudeDirectory as NSString).abbreviatingWithTildeInPath
            command = bridge.claudeCommand
            extra = bridge.settings.extraArguments
        }
        .onDisappear(perform: commit)
        .task(id: bridge.claudeCommand) { await bridge.checkCommand() }
        .accessibilityIdentifier("terminal.settings")
    }

    private var families: [String] { TerminalSettings.fixedPitchFamilies }

    private var fontBinding: Binding<String> {
        Binding(
            get: { bridge.settings.fontName ?? "" },
            set: { bridge.settings.fontName = $0.isEmpty ? nil : $0 }
        )
    }

    @ViewBuilder private var status: some View {
        switch bridge.commandStatus {
        case .unknown:
            EmptyView()
        case .checking:
            Label(TerminalCopy.checking, systemImage: "hourglass").textStyle(TextStyles.railNote)
        case .found(let path):
            Label(TerminalCopy.found(path), systemImage: "checkmark.circle")
                .textStyle(TextStyles.railNote, color: .stDone)
                .accessibilityIdentifier("terminal.settings.found")
        case .missing:
            Label(TerminalCopy.commandMissing(bridge.claudeCommand), systemImage: "exclamationmark.triangle")
                .textStyle(TextStyles.railNote, color: .stOverspent)
                .accessibilityIdentifier("terminal.settings.missing")
        }
    }

    private func commit() {
        bridge.setClaude(directory: directory, command: command)
        if bridge.settings.extraArguments != extra { bridge.settings.extraArguments = extra }
    }

    private func chooseDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: bridge.claudeDirectory, isDirectory: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        directory = (url.path as NSString).abbreviatingWithTildeInPath
        commit()
    }
}
