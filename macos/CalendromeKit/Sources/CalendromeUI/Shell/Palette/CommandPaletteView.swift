// No React source: the command palette (⌘K), drawn over the window while
// `WindowLayout.paletteOpen`. A thin renderer over `PaletteModel`.

import SwiftUI
import CalendromeKit

/// What the palette remembers between keystrokes. A snapshot or a
/// script sets it directly.
@MainActor
@Observable
public final class PaletteState {
    public var stage: PaletteStage = .root
    public var query = ""
    public var highlight = 0

    public init() {}

    public func reset() {
        stage = .root
        query = ""
        highlight = 0
    }
}

extension KeyboardShortcut {
    /// `⇧⌘P`
    var displayText: String {
        var out = ""
        if modifiers.contains(.control) { out += "⌃" }
        if modifiers.contains(.option) { out += "⌥" }
        if modifiers.contains(.shift) { out += "⇧" }
        if modifiers.contains(.command) { out += "⌘" }
        switch key {
        case .leftArrow: out += "←"
        case .rightArrow: out += "→"
        case .upArrow: out += "↑"
        case .downArrow: out += "↓"
        case .return: out += "↩"
        case .escape: out += "⎋"
        case .space: out += "Space"
        case .tab: out += "⇥"
        case .delete: out += "⌫"
        default: out += String(key.character).uppercased()
        }
        return out
    }
}

public struct CommandPaletteView: View {
    @Environment(AppContext.self) private var context
    @Environment(AppStore.self) private var store
    @Environment(AppClock.self) private var clock
    @Environment(AppRouter.self) private var router
    @Environment(CommandRegistry.self) private var commands
    @Environment(WindowLayout.self) private var layout
    @Environment(\.theme) private var theme
    @FocusState private var focused: Bool

    public init() {}

    private var state: PaletteState { ShellServices.of(context).palette }

    private var model: PaletteModel {
        let state = state
        var slots: [SlotSuggestion] = []
        if case .slots(let task) = state.stage, let week = slotWeek {
            let category = store.meta.category(of: task.projectID)
            slots = SlotSuggester.suggest(
                durationMinutes: task.durationMinutes, week: week,
                window: store.categories.value?.first { $0.id == category }?.defaultWindow,
                now: clock.now, zone: store.zone
            )
        }
        return PaletteModel(
            stage: state.stage, query: state.query,
            commands: commands.search("").map {
                PaletteCommand(
                    id: $0.id, title: $0.title, subtitle: $0.subtitle, symbol: $0.symbol,
                    shortcut: $0.shortcut?.displayText
                )
            },
            tasks: store.tasks.value ?? [], slots: slots,
            meta: store.meta, view: store.categoryView, today: clock.today, zone: store.zone
        )
    }

    /// The week a task is placed into: the one showing when it is not
    /// over, else the week holding today.
    private var slotWeek: WeekPayload? {
        if store.weekStart >= clock.currentMonday, let week = store.week.value { return week }
        return store.todayWeek
    }

    public var body: some View {
        let model = model
        let highlight = min(max(0, state.highlight), max(0, model.items.count - 1))
        ZStack(alignment: .top) {
            // A click anywhere else closes it.
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { close() }
                .accessibilityHidden(true)
            panel(model, highlight: highlight)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func panel(_ model: PaletteModel, highlight: Int) -> some View {
        VStack(spacing: 0) {
            field(model)
            Divider().overlay(theme.color(.borderSoft))
            results(model, highlight: highlight)
            Divider().overlay(theme.color(.borderSoft))
            footer(model)
        }
        .frame(width: 600)
        .background(theme.color(.surface).opacity(0.94))
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(theme.color(.border), lineWidth: 1)
        )
        .themeShadow(theme.shadowPop)
        .onAppear {
            focused = true
            store.require(.categories)
            store.beginEditing()
            if store.tasks.value == nil { Task { await store.load(.tasks) } }
        }
        .onDisappear { store.endEditing() }
        .onExitCommand { back() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Command palette")
        .accessibilityIdentifier("commandPalette")
    }

    // MARK: Pieces

    private func field(_ model: PaletteModel) -> some View {
        @Bindable var state = state
        return VStack(alignment: .leading, spacing: 6) {
            if let heading = model.heading {
                Text(heading)
                    .textStyle(TextStyles.pickerGroup)
                    .accessibilityIdentifier("palette.heading")
            }
            HStack(spacing: 10) {
                Image(systemName: model.stage == .root ? "magnifyingglass" : "calendar.badge.plus")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(theme.color(.textMuted))
                    .accessibilityHidden(true)
                TextField(model.placeholder, text: $state.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 17))
                    .foregroundStyle(theme.color(.text))
                    .focused($focused)
                    .onSubmit { run(model, at: state.highlight) }
                    .onKeyPress(.downArrow) { move(1, model); return .handled }
                    .onKeyPress(.upArrow) { move(-1, model); return .handled }
                    .onKeyPress(.escape) { back(); return .handled }
                    .onChange(of: state.query) { state.highlight = 0 }
                    .accessibilityLabel(model.placeholder)
                    .accessibilityIdentifier("palette.query")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }

    private func results(_ model: PaletteModel, highlight: Int) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    if let empty = model.emptyText {
                        Text(empty)
                            .textStyle(TextStyles.empty)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 28)
                            .padding(.horizontal, 24)
                            .multilineTextAlignment(.center)
                            .accessibilityIdentifier("palette.empty")
                    }
                    ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                        if showsSectionHead(model, at: index) {
                            Text(item.section.title)
                                .textStyle(TextStyles.pickerGroup)
                                .padding(.horizontal, 10)
                                .padding(.top, index == 0 ? 2 : 8)
                                .padding(.bottom, 2)
                        }
                        PaletteRow(item: item, highlighted: index == highlight)
                            .id(item.id)
                            .contentShape(Rectangle())
                            .onTapGesture { run(model, at: index) }
                            .onHover { if $0 { state.highlight = index } }
                            .accessibilityAddTraits(.isButton)
                            .accessibilityLabel([item.title, item.subtitle].compactMap { $0 }.joined(separator: ", "))
                            .accessibilityIdentifier("palette.\(item.id)")
                    }
                }
                .padding(6)
            }
            .frame(maxHeight: 368)
            .fixedSize(horizontal: false, vertical: true)
            .onChange(of: highlight) {
                if model.items.indices.contains(highlight) { proxy.scrollTo(model.items[highlight].id) }
            }
        }
    }

    /// Browsing (no query) and the slot list are grouped; ranked results are not.
    private func showsSectionHead(_ model: PaletteModel, at index: Int) -> Bool {
        guard model.query.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        return index == 0 || model.items[index].section != model.items[index - 1].section
    }

    private func footer(_ model: PaletteModel) -> some View {
        HStack(spacing: 14) {
            Text(ShellCopy.Palette.hintMove)
            Text(ShellCopy.Palette.hintRun)
            Text(model.stage == .root ? ShellCopy.Palette.hintClose : ShellCopy.Palette.hintBack)
            Spacer(minLength: 0)
            if !store.categoryView.isAll {
                Label(Copy.TopBar.work, systemImage: "briefcase")
                    .labelStyle(.titleAndIcon)
                    .help(Copy.TopBar.workTooltip)
            }
        }
        .textStyle(TextStyles.countBadge)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .accessibilityHidden(true)
    }

    // MARK: Keys and actions

    private func move(_ delta: Int, _ model: PaletteModel) {
        state.highlight = PaletteModel.step(state.highlight, by: delta, count: model.items.count)
    }

    /// Escape: out of the slot stage first, then out of the palette.
    private func back() {
        if state.stage != .root {
            state.reset()
        } else {
            close()
        }
    }

    private func close() {
        layout.paletteOpen = false
        state.reset()
    }

    private func run(_ model: PaletteModel, at index: Int) {
        guard model.items.indices.contains(index) else { return }
        let item = model.items[index]
        if !item.keepsOpen { close() }
        switch item.action {
        case .command(let id):
            commands.perform(id)
        case .week(let week):
            store.setWeek(week)
            if !router.destination.usesWeek { router.go(.timeline) }
        case .chooseSlot(let task):
            state.stage = .slots(task)
            state.query = ""
            state.highlight = 0
        case .place(let task, let slot):
            Task { await store.run(TimelinePlanner.place(.task(task), at: slot)) }
        case .complete(let task):
            Task { await store.run(TaskFlows.complete(task)) }
        case .claude(let task):
            // The one hand-off every context menu uses: flattened, capped
            // title, ids for the lookup, the guard sentence.
            ShellServices.of(context).showMainWindow()
            context.askClaude(about: .task(task), question: ShellCopy.Palette.claudeQuestion)
        }
    }
}

struct PaletteRow: View {
    @Environment(\.theme) private var theme
    let item: PaletteItem
    let highlighted: Bool

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                if let color = item.color {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(theme.color(hex: color).opacity(0.18))
                }
                Image(systemName: item.symbol)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(item.color.map { theme.color(hex: $0) } ?? theme.color(highlighted ? .accent : .text2))
            }
            .frame(width: 24, height: 24)
            .accessibilityHidden(true)
            Text(item.title)
                .textStyle(TextStyles.pickerRow)
                .lineLimit(1)
            if let subtitle = item.subtitle {
                Text(subtitle)
                    .textStyle(TextStyles.taskProject, color: .textMuted)
                    .lineLimit(1)
                    .layoutPriority(-1)
            }
            Spacer(minLength: 8)
            if let trailing = item.trailing {
                Text(trailing)
                    .textStyle(TextStyles.countBadge)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(theme.color(.surface3), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
            if highlighted {
                Image(systemName: item.keepsOpen ? "chevron.right" : "return")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(theme.color(.textMuted))
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 34)
        .background(
            highlighted ? theme.color(.accentSoft) : .clear,
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
    }
}
