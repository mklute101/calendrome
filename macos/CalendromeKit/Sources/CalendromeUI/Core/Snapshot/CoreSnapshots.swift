// No React source: the foundation's own snapshot entries: the whole
// window in each route and pane arrangement, the seams in action, and
// the theme tokens on one sheet.

import SwiftUI
import CalendromeKit

@MainActor
enum CoreSnapshots {
    static let windowSize = WindowLayout.defaultWindowSize

    static var entries: [SnapshotEntry] {
        var list: [SnapshotEntry] = [
            SnapshotEntry(name: "window", summary: "The main window, week timeline", size: windowSize, chrome: true) { _ in
                MainWindowView()
            },
        ]
        for destination in AppDestination.allCases where destination != .timeline {
            list.append(SnapshotEntry(
                name: "window/\(destination.rawValue)", summary: "The main window on \(destination.title)",
                size: windowSize, route: destination, chrome: true
            ) { _ in MainWindowView() })
        }
        list += [
            SnapshotEntry(
                name: "window/panes", summary: "Task panel and terminal pane open", size: windowSize, chrome: true,
                prepare: { context in
                    context.layout.taskPanelOpen = true
                    context.layout.terminalVisible = true
                }
            ) { _ in MainWindowView() },
            SnapshotEntry(
                name: "window/drag", summary: "A task row mid-drag over the timeline (ghost showing)",
                size: windowSize, chrome: true,
                prepare: { context in context.layout.taskPanelOpen = true },
                afterLayout: { context in
                    guard let task = context.store.categoryView
                        .filter(context.store.tasks.value ?? [], meta: context.store.meta).first,
                        let target = context.drag.windowPoint(dayIndex: 2, minutes: 14 * 60),
                        let frame = context.drag.gridFrame
                    else { return }
                    let start = CGPoint(x: frame.maxX + 60, y: frame.minY + 120)
                    context.drag.begin(.place(task, meta: context.store.meta), at: start)
                    context.drag.move(to: target)
                }
            ) { _ in MainWindowView() },
            SnapshotEntry(
                name: "window/toasts", summary: "The toast overlay: info with undo, warning, error",
                size: windowSize, chrome: true,
                afterLayout: { context in
                    context.toasts.show(ToastSpec.info(Copy.Toast.completed("OPS: timesheets"), undo: .reopenTask(id: 21, status: .new)))
                    context.toasts.show(ToastSpec(kind: .warn, message: Copy.Toast.overlaps("Standup")))
                    context.toasts.error("Cannot move a confirmed placement")
                }
            ) { _ in MainWindowView() },
            SnapshotEntry(
                name: "window/picker", summary: "The empty-slot picker open over the timeline",
                size: windowSize, chrome: true,
                afterLayout: { context in
                    guard let model = context.store.timelineModel(), let grid = context.drag.grid,
                          let frame = context.drag.gridFrame
                    else { return }
                    let point = CGPoint(x: grid.dayX(3) + 20, y: grid.bodyTop + TimelineGeometry.minutesToOffset(16 * 60))
                    guard let anchor = TimelinePicker.anchor(at: point, model: model, grid: grid) else { return }
                    context.picker.open(anchor, at: CGPoint(x: frame.minX + point.x, y: frame.minY + point.y))
                    context.picker.highlightedDuration = 60
                }
            ) { _ in MainWindowView() },
            SnapshotEntry(
                name: "window/server-down", summary: "No server answering", size: windowSize, chrome: true,
                makeContext: {
                    var options = LaunchOptions(environment: [:])
                    options.skipOnboarding = true
                    return AppContext(
                        options: options, prefs: .ephemeral(), transport: UnreachableTransport(),
                        clockSource: .fixed(AppContext.demoNow), zone: AppContext.demoZone, monitorsEscape: false
                    )
                }
            ) { _ in MainWindowView() },
            SnapshotEntry(
                name: "window/onboarding", summary: "First run: the onboarding sheet's host window",
                size: windowSize, chrome: true,
                prepare: { context in context.layout.onboardingPresented = true }
            ) { _ in MainWindowView() },
            SnapshotEntry(name: "theme", summary: "Every colour token and text style", size: CGSize(width: 980, height: 900)) { _ in
                ThemeSheet()
            },
        ]
        return list
    }
}

/// A transport with no server behind it.
public struct UnreachableTransport: HTTPTransport {
    public init() {}

    public func send(_ request: URLRequest) async throws -> HTTPResponse {
        throw URLError(.cannotConnectToHost)
    }
}

/// The token sheet: what `Theme` resolves for the current scheme.
struct ThemeSheet: View {
    @Environment(\.theme) private var theme

    private static let styles: [(String, TextStyleToken)] = [
        ("body", TextStyles.body), ("brand", TextStyles.brand), ("weekLabel", TextStyles.weekLabel),
        ("railTitle", TextStyles.railTitle), ("timelineDayHeader", TextStyles.timelineDayHeader),
        ("blockTitle", TextStyles.blockTitle), ("blockMeta", TextStyles.blockMeta),
        ("panelTitle", TextStyles.panelTitle), ("taskTitle", TextStyles.taskTitle),
        ("taskDuration", TextStyles.taskDuration), ("groupHead", TextStyles.groupHead),
        ("pill", TextStyles.pill), ("toast", TextStyles.toast), ("tileValue", TextStyles.tileValue),
        ("insightsHeading", TextStyles.insightsHeading),
    ]

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Colour tokens (\(theme.scheme.rawValue))").textStyle(TextStyles.panelTitle)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], alignment: .leading, spacing: 8) {
                    ForEach(ColorToken.allCases, id: \.self) { token in
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: DesignTokens.Radius.radius)
                                .fill(theme.color(token))
                                .frame(width: 28, height: 20)
                                .overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.radius).strokeBorder(theme.color(.border)))
                            VStack(alignment: .leading, spacing: 0) {
                                Text(token.rawValue).textStyle(TextStyles.taskProject)
                                Text(theme.palette.hex(token)).textStyle(TextStyles.blockMeta)
                            }
                        }
                    }
                }
                Text("Project palette").textStyle(TextStyles.panelTitle).padding(.top, 10)
                HStack(spacing: 4) {
                    ForEach(ProjectPalette.colors, id: \.self) { hex in
                        RoundedRectangle(cornerRadius: DesignTokens.Radius.hairline).fill(theme.color(hex: hex)).frame(width: 22, height: 14)
                    }
                }
            }
            .frame(width: 520, alignment: .leading)
            VStack(alignment: .leading, spacing: 8) {
                Text("Text styles").textStyle(TextStyles.panelTitle)
                ForEach(Self.styles, id: \.0) { name, style in
                    HStack(alignment: .firstTextBaseline) {
                        Text(name).textStyle(TextStyles.blockMeta).frame(width: 130, alignment: .leading)
                        Text("Deep work 2.5h").textStyle(style)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
