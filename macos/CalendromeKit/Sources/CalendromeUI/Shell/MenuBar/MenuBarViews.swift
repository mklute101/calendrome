// No React source: the menu bar extra. Thin renderers over `MenuBarModel`
// and `ShellBlockActions`.

import SwiftUI
import AppKit
import CalendromeKit

/// The menu bar item itself: an icon, plus the current block and its countdown.
public struct MenuBarLabelView: View {
    @Environment(AppContext.self) private var context
    @Environment(AppStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    public init() {}

    public var body: some View {
        let model = MenuBarModel(playing: store.nowPlaying)
        HStack(spacing: 4) {
            Image(systemName: "calendar.day.timeline.left")
            if let label = model.label {
                Text(label).monospacedDigit()
            }
        }
        .accessibilityLabel(model.label ?? Copy.TopBar.brand)
        .onAppear {
            // The label lives as long as the app: the shell reopens the
            // main window and Settings through its scene actions.
            let services = ShellServices.of(context)
            services.openWindow = openWindow
            services.openSettings = openSettings
            // Today's blocks, whatever the window shows (or with no window).
            store.require(.currentWeek)
        }
    }
}

/// What opens under it.
public struct MenuBarContentView: View {
    @Environment(AppContext.self) private var context
    @Environment(AppStore.self) private var store
    @Environment(AppClock.self) private var clock
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    public init() {}

    private var services: ShellServices { ShellServices.of(context) }

    public var body: some View {
        let model = MenuBarModel(playing: store.nowPlaying)
        VStack(alignment: .leading, spacing: 0) {
            header(model)
            if store.todayWeek == nil {
                unavailable
            } else {
                now(model)
                if let focus = model.focus { actions(for: focus) }
                agenda(model)
            }
            Divider().overlay(theme.color(.borderSoft)).padding(.top, 6)
            footer
        }
        .frame(width: 320)
        .background(theme.color(.surface))
        // A quick action's result and its Undo, where it was pressed:
        // the main window may be closed or on another Space.
        .overlay(alignment: .bottom) { ToastOverlay() }
        .onAppear {
            store.require(.currentWeek)
            if store.tasks.value == nil { Task { await store.load(.tasks) } }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("menuBar")
    }

    // MARK: Header

    private func header(_ model: MenuBarModel) -> some View {
        @Bindable var store = store
        return HStack(spacing: 8) {
            Text(model.dayLine)
                .textStyle(TextStyles.panelTitle)
            Spacer(minLength: 0)
            Picker(Copy.TopBar.categoryLabel, selection: $store.categoryView) {
                Text(Copy.TopBar.work).tag(CategoryView.work)
                Text(Copy.TopBar.all).tag(CategoryView.all)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
            .help(store.categoryView.isAll ? Copy.TopBar.allTooltip : Copy.TopBar.workTooltip)
            .accessibilityIdentifier("menuBar.category")
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    private var unavailable: some View {
        VStack(alignment: .leading, spacing: 4) {
            if store.reachability.isUp {
                Text(ShellCopy.MenuBar.loading).textStyle(TextStyles.empty)
            } else {
                Text(services.supervisor.state.problem?.title ?? ShellCopy.Server.offline)
                    .textStyle(TextStyles.taskTitle)
                Button(ShellCopy.Server.retry) { Task { await context.supervisor.ensureRunning() } }
                    .controlSize(.small)
                    .accessibilityIdentifier("menuBar.retry")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .accessibilityIdentifier("menuBar.unavailable")
    }

    // MARK: Now

    @ViewBuilder
    private func now(_ model: MenuBarModel) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(ShellCopy.MenuBar.now).textStyle(TextStyles.groupHead)
            if let current = model.current {
                HStack(alignment: .top, spacing: 10) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(theme.color(hex: current.color))
                        .frame(width: 4, height: 38)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(current.title)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(theme.color(.text))
                            .lineLimit(2)
                        Text(current.time).textStyle(TextStyles.taskDuration)
                    }
                    Spacer(minLength: 6)
                    Text(current.detail)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(theme.color(.accent))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(theme.color(.accentSoft), in: Capsule())
                }
                if let progress = model.progress {
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                        .tint(theme.color(hex: current.color))
                        .accessibilityLabel(current.detail)
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.freeTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(theme.color(.text))
                    if !model.freeDetail.isEmpty {
                        Text(model.freeDetail).textStyle(TextStyles.empty)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("menuBar.now")
    }

    // MARK: Quick actions

    private func actions(for block: NowPlaying.Block) -> some View {
        let all = ShellBlockActions.actions(
            for: block, week: store.todayWeek, tasks: store.tasks.value, now: clock.now, zone: store.zone
        )
        let buttons = all.filter { $0.kind != .snooze }
        let snoozes = all.filter { $0.kind == .snooze }
        return HStack(spacing: 6) {
            ForEach(buttons) { action in
                Button {
                    Task { await store.run(action) }
                } label: {
                    Label(action.title, systemImage: action.symbol)
                        .labelStyle(.titleAndIcon)
                        .lineLimit(1)
                }
                .help(action.title)
                .accessibilityIdentifier("menuBar.action.\(action.id)")
            }
            if !snoozes.isEmpty {
                Menu {
                    ForEach(snoozes) { action in
                        Button(action.detail ?? action.title) { Task { await store.run(action) } }
                            .accessibilityIdentifier("menuBar.action.\(action.id)")
                    }
                } label: {
                    Label(ShellCopy.MenuBar.snoozeMenu, systemImage: "moon.zzz")
                        .labelStyle(.iconOnly)
                }
                .menuIndicator(.hidden)
                .fixedSize()
                .help(ShellCopy.MenuBar.snoozeMenu)
                .accessibilityLabel(ShellCopy.MenuBar.snoozeMenu)
                .accessibilityIdentifier("menuBar.snooze")
            }
            Spacer(minLength: 0)
        }
        .controlSize(.small)
        .padding(.horizontal, 14)
        .padding(.top, 2)
        .padding(.bottom, 6)
        .opacity(all.isEmpty ? 0 : 1)
        .frame(height: all.isEmpty ? 0 : nil)
    }

    // MARK: Agenda

    @ViewBuilder
    private func agenda(_ model: MenuBarModel) -> some View {
        if let next = model.next {
            section(ShellCopy.MenuBar.next) { MenuBarRow(row: next) }
        }
        if !model.later.isEmpty {
            section(ShellCopy.MenuBar.later) {
                ForEach(model.later) { MenuBarRow(row: $0) }
            }
        } else if model.next == nil {
            Text(ShellCopy.MenuBar.nothingLeft)
                .textStyle(TextStyles.empty)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
        }
        if !store.categoryView.isAll {
            Label(ShellCopy.MenuBar.workOnly, systemImage: "briefcase")
                .textStyle(TextStyles.railNote)
                .padding(.horizontal, 14)
                .padding(.top, 6)
                .accessibilityIdentifier("menuBar.workOnly")
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).textStyle(TextStyles.groupHead).padding(.bottom, 1)
            content()
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
    }

    // MARK: Footer

    private var footer: some View {
        VStack(spacing: 0) {
            MenuBarCommand(title: ShellCopy.MenuBar.openApp, symbol: "macwindow", id: "open") {
                close()
                services.showMainWindow()
            }
            MenuBarCommand(title: ShellCopy.MenuBar.planWithClaude, symbol: "sparkles", id: "claude") {
                close()
                services.openClaude(prompt: ShellCopy.Onboarding.weekPrompt)
            }
            MenuBarCommand(title: ShellCopy.MenuBar.settings, symbol: "gearshape", id: "settings") {
                close()
                services.showSettings()
            }
            MenuBarCommand(title: ShellCopy.MenuBar.quit, symbol: "power", id: "quit") {
                NSApp.terminate(nil)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
    }

    private func close() {
        dismiss()
    }
}

struct MenuBarRow: View {
    @Environment(\.theme) private var theme
    let row: MenuBarModel.Row

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(theme.color(hex: row.color))
                .frame(width: 7, height: 7)
            Text(row.title)
                .textStyle(TextStyles.taskTitle)
                .lineLimit(1)
            if row.kind != .placement {
                Image(systemName: row.symbol)
                    .font(.system(size: 9))
                    .foregroundStyle(theme.color(.textMuted))
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 6)
            Text(row.startTime).textStyle(TextStyles.taskDuration).lineLimit(1).fixedSize()
        }
        .frame(height: 20)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(row.title), \(row.time), \(row.detail)")
        .accessibilityIdentifier("menuBar.row.\(row.id)")
    }
}

/// A menu-like row: full width, highlighted under the pointer.
struct MenuBarCommand: View {
    @Environment(\.theme) private var theme
    let title: String
    let symbol: String
    let id: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .frame(width: 16)
                    .foregroundStyle(theme.color(hovered ? .accent : .text2))
                Text(title).textStyle(TextStyles.menuItem)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(
                hovered ? theme.color(.accentSoft) : .clear,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel(title)
        .accessibilityIdentifier("menuBar.\(id)")
    }
}
