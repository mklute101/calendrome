// No React source: the "Report a Problem" sheet and the developer's
// one-line capture prompt.

import SwiftUI
import CalendromeKit

/// One field, a preview of exactly what goes out, and three buttons.
public struct ReportProblemSheet: View {
    @Environment(AppContext.self) private var context
    @Environment(\.theme) private var theme
    @State private var note: String
    @State private var screenshot: Bool
    @FocusState private var focused: Bool

    public init(note: String = "", screenshot: Bool = false) {
        _note = State(initialValue: note)
        _screenshot = State(initialValue: screenshot)
    }

    private var reports: ReportCenter { ShellServices.of(context).reports }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(ShellCopy.Report.title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(theme.color(.text))
                .accessibilityAddTraits(.isHeader)
            Text(ShellCopy.Report.prompt)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(theme.color(.text2))
                .padding(.top, 14)
            TextField(ShellCopy.Report.placeholder, text: $note, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .lineLimit(3...6)
                .padding(9)
                .background(theme.color(.surface2), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(theme.color(.border)))
                .focused($focused)
                .padding(.top, 6)
                .accessibilityLabel(ShellCopy.Report.prompt)
                .accessibilityIdentifier("report.note")

            Text(ShellCopy.Report.included)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(theme.color(.text2))
                .padding(.top, 16)
            ScrollView {
                Text(reports.preview(note: note))
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(theme.color(.text))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .frame(height: 132)
            .background(theme.color(.surface2), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(theme.color(.borderSoft)))
            .padding(.top, 6)
            .accessibilityIdentifier("report.preview")

            Toggle(ShellCopy.Report.screenshot, isOn: $screenshot)
                .toggleStyle(.checkbox)
                .font(.system(size: 12.5))
                .padding(.top, 14)
                .accessibilityIdentifier("report.screenshot")
            if screenshot {
                Text(ShellCopy.Report.screenshotWarning)
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.color(.stUnderfunded))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
                    .padding(.leading, 20)
                    .accessibilityIdentifier("report.screenshot.warning")
            }

            HStack(spacing: 8) {
                Button(ShellCopy.Report.cancel) { reports.closeSheet() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("report.cancel")
                Spacer()
                Button(ShellCopy.Report.copy) { reports.copyReport(note: note, screenshot: screenshot) }
                    .accessibilityIdentifier("report.copy")
                Button(ShellCopy.Report.openIssue) { reports.openIssue(note: note, screenshot: screenshot) }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("report.open")
            }
            .padding(.top, 18)

            Divider().padding(.top, 14)
            Label(ShellCopy.privacyLine, systemImage: "lock")
                .font(.system(size: 11.5))
                .foregroundStyle(theme.color(.textMuted))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
                .accessibilityIdentifier("report.privacy")
        }
        .padding(22)
        .frame(width: 520)
        .background(theme.color(.surface))
        .onAppear { focused = true }
        .accessibilityIdentifier("report.sheet")
    }
}

/// Developer mode: one line, Return saves, Escape cancels.
public struct CaptureBugPrompt: View {
    @Environment(AppContext.self) private var context
    @Environment(\.theme) private var theme
    @State private var note: String
    @FocusState private var focused: Bool

    public init(note: String = "") {
        _note = State(initialValue: note)
    }

    private var reports: ReportCenter { ShellServices.of(context).reports }

    public var body: some View {
        ZStack(alignment: .top) {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { reports.cancelCapture() }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "ladybug")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(theme.color(.accent))
                        .accessibilityHidden(true)
                    TextField(ShellCopy.Report.capturePlaceholder, text: $note)
                        .textFieldStyle(.plain)
                        .font(.system(size: 17))
                        .foregroundStyle(theme.color(.text))
                        .focused($focused)
                        .onSubmit { reports.saveCapture(note: note) }
                        .onKeyPress(.escape) { reports.cancelCapture(); return .handled }
                        .accessibilityLabel(ShellCopy.Report.capture)
                        .accessibilityIdentifier("capture.note")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)
                Divider().overlay(theme.color(.borderSoft))
                HStack(spacing: 6) {
                    Text(ShellCopy.Report.capture)
                        .font(.system(size: 11.5, weight: .semibold))
                    Text(ShellCopy.Report.captureHint)
                        .font(.system(size: 11.5))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(theme.color(.textMuted))
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .frame(width: 600)
            .background(theme.color(.surface).opacity(0.94))
            .background(.regularMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(theme.color(.border), lineWidth: 1)
            )
            .themeShadow(theme.shadowPop)
            .onExitCommand { reports.cancelCapture() }
            .accessibilityIdentifier("capture.prompt")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear { focused = true }
    }
}
