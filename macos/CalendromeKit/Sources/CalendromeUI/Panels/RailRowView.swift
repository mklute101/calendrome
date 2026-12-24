// Replaces RailRow of components/EnvelopeRail.tsx, plus what the SPA
// keeps on the budget page and the rail now does in place: the inline
// assign editor (AssignInput) and "Cover from" (BudgetView.tsx).

import SwiftUI
import CalendromeKit

struct RailRowView: View {
    @Environment(AppContext.self) private var context
    @Environment(AppStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(PlacementDragCoordinator.self) private var drag
    @Environment(\.theme) private var theme
    @FocusState private var fieldFocused: Bool

    let model: RailRowModel

    var body: some View {
        let state = PanelsState.of(context)
        let editing = state.assignKey == model.id
        let hovered = state.hoveredRailKey == model.id
        let readOnly = model.action == nil
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                glyph
                Text(model.title)
                    .textStyle(TextStyles.rail, color: model.isSub ? .text2 : .text)
                    .strikethrough(model.isSnoozed, color: theme.color(.stSnoozed))
                    .opacity(model.isSnoozed ? 0.55 : 1)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let meter = model.meter {
                    HabitMeterView(meter: meter, color: theme.color(model.state == .neutral ? EnvState.onTrack : model.state))
                } else if editing {
                    assignField(state)
                } else if model.showsFraction {
                    fraction(state, readOnly: readOnly)
                }
                // Laid out only while it shows, so the title keeps the room
                // (the context menu carries the action at rest).
                if let action = model.action, !editing, hovered || model.isSnoozed {
                    Button(action.label) { act { await state.perform(action, on: model.row) } }
                        .buttonStyle(RailActionStyle())
                        .help(action.tooltip)
                        .accessibilityLabel(model.actionLabel ?? action.label)
                        .accessibilityIdentifier("rail.\(model.id).\(action == .snooze ? "snooze" : "unsnooze")")
                }
            }
            if let bar = model.bar {
                BudgetBar(card: bar, state: model.state)
                    .padding(.top, 5)
                    .opacity(model.isSnoozed ? 0.55 : 1)
            }
            if let note = model.note { noteLine(note, state, readOnly: readOnly) }
            if state.coverKey == model.id, let budget = state.budgetRow(for: model.row) {
                CoverListView(row: budget, state: state)
                    .padding(.top, 6)
            }
        }
        .padding(EdgeInsets(DesignTokens.Spacing.railRowPadding))
        .padding(.leading, model.isSub ? DesignTokens.Spacing.railSubIndent : 0)
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { state.hoveredRailKey = model.id } else if state.hoveredRailKey == model.id { state.hoveredRailKey = nil }
        }
        // A project or goal row drags onto the grid as a task-less block.
        .placementDragSource(drag) {
            guard model.isDraggable, !editing else { return nil }
            let goals = Dictionary((store.week.value?.goals ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            return .placeBlock(model.row, goalsByID: goals, meta: store.meta)
        }
        .contextMenu { menu(state, readOnly: readOnly) }
        .help(model.tooltip)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(model.tooltip)
        .accessibilityIdentifier("rail.\(model.id)")
    }

    @ViewBuilder private var glyph: some View {
        let color = theme.color(hex: model.color)
        let size = DesignTokens.Geometry.kindGlyph
        switch model.glyph {
        case .projectDot:
            Circle().fill(color).frame(width: DesignTokens.Geometry.projectDot, height: DesignTokens.Geometry.projectDot)
        case .goal:
            RoundedRectangle(cornerRadius: DesignTokens.Radius.hairline)
                .strokeBorder(color, style: StrokeStyle(lineWidth: 1.5, dash: [2.5, 1.5]))
                .frame(width: size + 1, height: size + 1)
        case .habit:
            Circle()
                .strokeBorder(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [0.5, 2.6]))
                .frame(width: size + 1, height: size + 1)
        case .other:
            RoundedRectangle(cornerRadius: DesignTokens.Radius.hairline)
                .strokeBorder(color, lineWidth: 1.5)
                .frame(width: size + 1, height: size + 1)
        }
    }

    /// The state's colour, quiet when on track or uncapped (`.rail-frac`).
    private var stateTone: ColorToken {
        model.state == .onTrack || model.state == .neutral ? .textMuted : model.state.colorToken
    }

    /// "6h/10h": a click opens the assign editor, as the budget page's Assigned cell does.
    @ViewBuilder private func fraction(_ state: PanelsState, readOnly: Bool) -> some View {
        let text = Text(model.fraction)
            .textStyle(TextStyles.railFraction, color: stateTone)
            .monospacedDigit()
            .opacity(model.isSnoozed ? 0.55 : 1)
            .fixedSize()
        if readOnly || model.isSnoozed {
            text.accessibilityIdentifier("rail.\(model.id).fraction")
        } else {
            Button { state.beginAssign(model.row) } label: { text.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .help(Copy.Budget.assignTooltip)
                .accessibilityLabel("\(model.fraction). \(Copy.Budget.assignTooltip)")
                .accessibilityIdentifier("rail.\(model.id).fraction")
        }
    }

    private func assignField(_ state: PanelsState) -> some View {
        @Bindable var state = state
        return HStack(spacing: 3) {
            TextField("", text: $state.assignText)
                .textFieldStyle(.plain)
                .font(theme.font(TextStyles.budgetAssigned))
                .foregroundStyle(theme.color(.text))
                .multilineTextAlignment(.trailing)
                .focused($fieldFocused)
                .onSubmit { act { await state.commitAssign(model.row) } }
                .onExitCommand { state.cancelAssign() }
                .accessibilityLabel(Copy.Native.assignLabel(model.title))
                .accessibilityHint(Copy.Native.assignFieldHint)
                .accessibilityIdentifier("rail.\(model.id).assign")
            Text(Copy.Native.hoursUnit).textStyle(TextStyles.railFraction)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .frame(width: DesignTokens.Geometry.assignInputWidth)
        .background(theme.color(.surface3))
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.field))
        .overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.field).strokeBorder(theme.color(.accent), lineWidth: 1))
        .help(Copy.Native.assignFieldHint)
        .onAppear { fieldFocused = true }
        // Blur commits a changed value, as the budget page's field does.
        .onChange(of: fieldFocused) { _, focused in
            if !focused, state.assignKey == model.id { act { await state.blurAssign(model.row) } }
        }
    }

    /// "over by 2h" opens the donors; "3h more needed" explains itself (#119).
    @ViewBuilder private func noteLine(_ note: String, _ state: PanelsState, readOnly: Bool) -> some View {
        let pullable = !readOnly && model.row.funding == .overspent
        let label = Text(note)
            .textStyle(TextStyles.railNote, color: model.isSnoozed ? .textMuted : stateTone)
            .italic(model.isSnoozed)
        Group {
            if pullable {
                Button { state.toggleCover(model.row) } label: {
                    HStack(spacing: 3) {
                        label
                        Image(systemName: state.coverKey == model.id ? "chevron.up" : "chevron.down")
                            .font(.system(size: 7, weight: .bold))
                            .foregroundStyle(theme.color(stateTone))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(Copy.Native.coverTooltip)
                .accessibilityLabel("\(note). \(Copy.Native.coverTooltip)")
                .accessibilityIdentifier("rail.\(model.id).cover")
            } else {
                label
                    .help(model.row.funding == .underfunded ? Copy.Native.underfundedTooltip : "")
                    .accessibilityIdentifier("rail.\(model.id).note")
            }
        }
        .padding(.top, 3)
    }

    @ViewBuilder private func menu(_ state: PanelsState, readOnly: Bool) -> some View {
        if !readOnly {
            if !model.isSnoozed {
                Button { state.beginAssign(model.row) } label: {
                    Label(Copy.Native.assignHours, systemImage: "clock.badge")
                }
            }
            if let budget = state.budgetRow(for: model.row), budget.isPullable {
                Menu {
                    if let none = budget.noSourcesText { Text(none) }
                    ForEach(budget.sources) { source in
                        Button(Copy.Native.coverSource(source.title, free: source.free)) {
                            act { await state.cover(budget, from: source) }
                        }
                    }
                } label: {
                    Label(Copy.Native.coverMenu(Format.hours(budget.shortfallMinutes)), systemImage: "arrow.left.arrow.right")
                }
            }
            if let action = model.action {
                Button { act { await state.perform(action, on: model.row) } } label: {
                    Label(model.actionLabel ?? action.label, systemImage: action == .snooze ? "moon.zzz" : "sun.max")
                }
            }
            Divider()
        }
        Button { router.go(.budget) } label: {
            Label(Copy.Native.openBudget, systemImage: "chart.bar.doc.horizontal")
        }
        AskClaudeButton(.envelope(model.row))
    }
}

/// `.rail-action`: a quiet text button that shows on hover.
struct RailActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Chrome(configuration: configuration)
    }

    private struct Chrome: View {
        @Environment(\.theme) private var theme
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(theme.font(TextStyles.railAction))
                .foregroundStyle(theme.color(hovering ? .text : .textMuted))
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.radius)
                        .strokeBorder(theme.color(.border).opacity(hovering ? 1 : 0), lineWidth: 1)
                )
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

/// `.pull-menu` of BudgetView.tsx, inline under the overspent row: every
/// envelope with hours to spare, and what a click would move.
struct CoverListView: View {
    @Environment(\.theme) private var theme
    let row: BudgetRowModel
    let state: PanelsState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(row.pullHeading).textStyle(TextStyles.pullMenuHead)
                Spacer(minLength: 0)
                Button { state.closeCover() } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }
                    .buttonStyle(.plain)
                    .foregroundStyle(theme.color(.textMuted))
                    .accessibilityLabel(Copy.Tasks.closeLabel)
                    .accessibilityIdentifier("rail.\(row.id).cover.close")
            }
            .padding(.horizontal, 8)
            .padding(.top, 6)
            .padding(.bottom, 4)
            if let none = row.noSourcesText {
                Text(none).textStyle(TextStyles.railNote).padding(.horizontal, 8).padding(.bottom, 6)
            }
            ForEach(row.sources) { source in
                CoverSourceButton(source: source) { act { await state.cover(row, from: source) } }
                    .accessibilityIdentifier("rail.\(row.id).cover.\(source.id)")
            }
        }
        .padding(.bottom, row.sources.isEmpty ? 0 : 3)
        .background(theme.color(.surface2))
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
        .overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.control).strokeBorder(theme.color(.border), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(row.pullHeading)
    }
}

private struct CoverSourceButton: View {
    @Environment(\.theme) private var theme
    let source: PullSourceModel
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(source.title).textStyle(TextStyles.menuItem).lineLimit(1)
                Spacer(minLength: 4)
                Text(source.free).textStyle(TextStyles.pullSurplus).monospacedDigit().fixedSize()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(hovering ? theme.color(.surface3) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(Copy.Native.coverSource(source.title, free: source.free))
    }
}
