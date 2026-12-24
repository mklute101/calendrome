// Replaces components/BudgetView.tsx: YNAB's category screen, hours
// edition. A thin renderer over Kit's BudgetViewModel; every write goes
// through BudgetActions.

import SwiftUI
import CalendromeKit

/// What the Budget view's controls do. The view, the commands and the
/// live test all call these, so there is one write path.
@MainActor
public struct BudgetActions {
    let store: AppStore
    let state: ViewsState

    public init(context: AppContext) {
        store = context.store
        state = ViewsState.of(context)
    }

    /// The view model for what the store holds now; nil until the envelopes load.
    public var model: BudgetViewModel? {
        store.envelopes.value.map {
            BudgetViewModel(
                weekStart: store.weekStart,
                envelopes: $0.envelopes,
                supply: store.supply.value,
                moves: store.moves.value?.moves ?? [],
                meta: store.meta,
                view: store.categoryView,
                editingKey: state.editingKey,
                pullOpenKey: state.pullOpenKey
            )
        }
    }

    public func beginAssign(_ row: BudgetRowModel) {
        state.pullOpenKey = nil
        state.editingKey = row.id
    }

    public func cancelAssign() {
        state.editingKey = nil
    }

    /// Enter in the Assigned field. The editor closes first, so the blur
    /// that follows cannot post a second time.
    public func commitAssign(_ row: BudgetRowModel, text: String) async {
        guard state.editingKey == row.id else { return }
        state.editingKey = nil
        guard case let .commit(minutes) = AssignInput.parse(text) else {
            if let message = AssignInput.rejection(text) { store.toasts.error(message) }
            return
        }
        // Optimistic: the new assignment shows while the POST flies.
        if var payload = store.envelopes.value {
            payload.envelopes = BudgetFlows.applyAssign(payload.envelopes, row: row.row, minutes: minutes)
            store.envelopes.value = payload
        }
        await store.run(BudgetFlows.assign(row.row, minutes: minutes, week: store.weekStart))
    }

    /// The field lost focus. Unlike the SPA, an untouched value posts
    /// nothing: clicking into "—" and away must not turn it into a 0h cap.
    public func blurAssign(_ row: BudgetRowModel, text: String) async {
        if text.trimmingCharacters(in: .whitespaces) == row.assignInitial {
            if state.editingKey == row.id { state.editingKey = nil }
        } else {
            await commitAssign(row, text: text)
        }
    }

    public func togglePull(_ row: BudgetRowModel) {
        guard row.isPullable else { return }
        state.editingKey = nil
        state.pullOpenKey = state.pullOpenKey == row.id ? nil : row.id
    }

    /// A donor picked in "Cover from…".
    public func cover(_ row: BudgetRowModel, from source: PullSourceModel) async {
        state.pullOpenKey = nil
        await store.run(BudgetFlows.cover(row, from: source, week: store.weekStart))
    }

    public func undo(_ move: MoveRowModel, in model: BudgetViewModel) async {
        await store.run(model.undo(move.move))
    }

    public func snooze(_ row: BudgetRowModel) async {
        await store.run(EnvelopeFlows.snooze(row.row, week: store.weekStart))
    }

    public func unsnooze(_ row: BudgetRowModel) async {
        await store.run(EnvelopeFlows.unsnooze(row.row, week: store.weekStart))
    }

    /// The first overspent envelope that hours can be moved into.
    public var firstPullable: BudgetRowModel? {
        model?.groups.lazy.flatMap(\.rows).first { $0.isPullable }
    }
}

public struct BudgetView: View {
    @Environment(AppContext.self) private var context
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme

    public init() {}

    public var body: some View {
        let state = ViewsState.of(context)
        let actions = BudgetActions(context: context)
        let model = actions.model
        HStack(spacing: 0) {
            Group {
                if let model {
                    BudgetTable(model: model, actions: actions)
                } else {
                    PageStatus(error: store.envelopes.error)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if state.movesOpen, let model {
                theme.color(.border).frame(width: 1)
                MovesPanel(model: model, actions: actions)
                    .frame(width: DesignTokens.Geometry.tasksPanelWidth)
                    .transition(.move(edge: .trailing))
            }
        }
        .animation(.snappy(duration: 0.22), value: state.movesOpen)
        .background(theme.color(.bg))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Toggle(isOn: Binding(get: { state.movesOpen }, set: { state.movesOpen = $0 })) {
                    Label(Copy.Budget.recentMoves, systemImage: "arrow.left.arrow.right")
                }
                .help(Copy.Budget.recentMovesTooltip)
                .accessibilityIdentifier("budget.moves.toggle")
            }
        }
        // The freshness poll holds while a cell is edited or the menu is open.
        .onChange(of: model?.pausesPolling ?? false, initial: true) { _, paused in hold(paused) }
        .onDisappear {
            state.editingKey = nil
            state.pullOpenKey = nil
            hold(false)
        }
        .accessibilityIdentifier("view.BudgetView")
    }

    @State private var isHolding = false

    private func hold(_ on: Bool) {
        guard on != isHolding else { return }
        isHolding = on
        if on { store.beginEditing() } else { store.endEditing() }
    }
}

/// `.budget-view`: the supply strip, then one table per category.
private struct BudgetTable: View {
    @Environment(\.theme) private var theme
    let model: BudgetViewModel
    let actions: BudgetActions

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let supply = model.supply {
                    SupplyStrip(model: supply)
                }
                if let empty = model.emptyText {
                    BudgetEmpty(text: empty)
                } else {
                    ForEach(model.groups) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(group.category)
                                .textStyle(TextStyles.budgetGroupHead)
                                .accessibilityAddTraits(.isHeader)
                            VStack(spacing: 0) {
                                BudgetHeadRow(heads: model.columnHeads)
                                ForEach(group.rows) { row in
                                    RowRule(token: row.id == group.rows.first?.id ? .border : .borderSoft)
                                    BudgetRow(row: row, actions: actions)
                                }
                            }
                            .cardSurface()
                        }
                        .padding(.bottom, DesignTokens.Spacing.budgetGroupGap)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("budget.group.\(group.category)")
                    }
                }
            }
            .frame(maxWidth: DesignTokens.Geometry.pageMaxWidth)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, DesignTokens.Spacing.pagePadding.leading)
            .padding(.bottom, DesignTokens.Spacing.pagePadding.bottom)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

/// `.supply-strip`: "supply 40h | assigned 32h | To Be Assigned: 8h".
private struct SupplyStrip: View {
    @Environment(\.theme) private var theme
    let model: SupplyStripModel

    var body: some View {
        HStack(spacing: 10) {
            Text(model.supply).textStyle(TextStyles.supplyStrip)
            separator
            Text(model.assigned).textStyle(TextStyles.supplyStrip)
            separator
            HStack(spacing: 5) {
                if model.isOvercommitted {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.color(.stOverspent))
                        .accessibilityHidden(true)
                }
                Text(model.toBeAssigned)
                    .textStyle(TextStyles.supplyStrip, color: model.isOvercommitted ? .stOverspent : .text)
                    .fontWeight(.bold)
            }
            .accessibilityIdentifier("budget.supply.tba")
        }
        .numeric()
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
        .padding(.bottom, 14)
        .help(model.tooltip)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("budget.supply")
    }

    private var separator: some View {
        theme.color(.border).frame(width: 1, height: 16)
    }
}

/// The empty state, with `create_goal` set in code type as the SPA does.
private struct BudgetEmpty: View {
    @Environment(\.theme) private var theme
    let text: String

    var body: some View {
        var line = AttributedString(text)
        if let range = line.range(of: Copy.Budget.emptyCodeWord) {
            line[range].font = .system(size: TextStyles.empty.size, design: .monospaced)
            line[range].foregroundColor = theme.color(.text2)
        }
        return Text(line)
            .textStyle(TextStyles.empty)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
            .padding(.horizontal, 12)
            .accessibilityIdentifier("budget.empty")
    }
}

/// `.env-row`: the name column, then Assigned / Activity / Available.
private struct BudgetRowLayout<Name: View, Assigned: View, Activity: View, Available: View>: View {
    var indent: CGFloat = 0
    var vertical: CGFloat = DesignTokens.Spacing.budgetRowPadding.top
    @ViewBuilder let name: Name
    @ViewBuilder let assigned: Assigned
    @ViewBuilder let activity: Activity
    @ViewBuilder let available: Available

    var body: some View {
        let columns = DesignTokens.Geometry.budgetColumns
        HStack(alignment: .center, spacing: 10) {
            name.frame(maxWidth: .infinity, alignment: .leading)
            assigned.frame(width: columns[0], alignment: .trailing)
            activity.frame(width: columns[1], alignment: .trailing)
            available.frame(width: columns[2], alignment: .trailing)
        }
        .padding(.leading, DesignTokens.Spacing.budgetRowPadding.leading + indent)
        .padding(.trailing, DesignTokens.Spacing.budgetRowPadding.trailing)
        .padding(.vertical, vertical)
    }
}

private struct BudgetHeadRow: View {
    let heads: [String]

    var body: some View {
        BudgetRowLayout(vertical: 8) {
            Color.clear.frame(height: 1)
        } assigned: {
            Text(heads[0]).textStyle(TextStyles.budgetColumnHead)
        } activity: {
            Text(heads[1]).textStyle(TextStyles.budgetColumnHead)
        } available: {
            Text(heads[2]).textStyle(TextStyles.budgetColumnHead)
        }
        .accessibilityHidden(true)
    }
}

private struct BudgetRow: View {
    @Environment(AppContext.self) private var context
    @Environment(\.theme) private var theme
    let row: BudgetRowModel
    let actions: BudgetActions

    var body: some View {
        let state = ViewsState.of(context)
        BudgetRowLayout(indent: row.isSub ? DesignTokens.Spacing.budgetSubIndent - DesignTokens.Spacing.budgetRowPadding.leading : 0) {
            name
        } assigned: {
            if state.editingKey == row.id {
                AssignField(row: row, actions: actions)
            } else {
                AssignButton(row: row) { actions.beginAssign(row) }
            }
        } activity: {
            Text(row.activity)
                .textStyle(TextStyles.budgetAssigned)
                .numeric()
                .accessibilityLabel("\(Copy.Budget.columnActivity) \(row.activity)")
        } available: {
            AvailablePill(row: row, actions: actions)
        }
        .opacity(row.state == .snoozed ? 0.75 : 1)
        .contentShape(Rectangle())
        .contextMenu { menu }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("budget.row.\(row.id)")
    }

    private var name: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                HStack(spacing: 7) {
                    glyph
                    Text(row.title)
                        .textStyle(TextStyles.budgetTitle)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                if let type = row.typeLabel {
                    KindChip(text: type, style: TextStyles.budgetType)
                }
                if let score = row.weekScore {
                    Text(score)
                        .textStyle(TextStyles.habitFraction)
                        .numeric()
                        .accessibilityLabel("week score \(score)")
                        .accessibilityIdentifier("budget.score.\(row.id)")
                }
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    theme.color(.surface3)
                    theme.color(row.state).frame(width: proxy.size.width * row.fraction)
                }
            }
            .frame(height: DesignTokens.Geometry.thinBarHeight)
            .frame(maxWidth: DesignTokens.Geometry.budgetBarMaxWidth)
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.hairline))
            .animation(.easeOut(duration: DesignTokens.Motion.barWidth), value: row.fraction)
            .accessibilityHidden(true)
            Text(row.statusLine)
                .textStyle(TextStyles.budgetStatus, color: statusColor)
                .lineLimit(1)
        }
    }

    /// `.env-title::before`: a filled square, dashed for a goal or habit.
    private var glyph: some View {
        let size = DesignTokens.Geometry.kindGlyph
        let color = theme.color(hex: row.color)
        return RoundedRectangle(cornerRadius: 2)
            .fill(row.isSub ? Color.clear : color)
            .overlay {
                if row.isSub {
                    RoundedRectangle(cornerRadius: 2)
                        .strokeBorder(color, style: StrokeStyle(lineWidth: 1.5, dash: [2.5, 1.5]))
                }
            }
            .frame(width: row.isSub ? size + 3 : size, height: row.isSub ? size + 3 : size)
            .accessibilityHidden(true)
    }

    private var statusColor: ColorToken {
        switch row.funding {
        case .overspent: .stOverspent
        case .underfunded: .stUnderfunded
        default: .textMuted
        }
    }

    @ViewBuilder private var menu: some View {
        Button("Assign Hours…", systemImage: "pencil") { actions.beginAssign(row) }
        if row.isPullable {
            Button(row.pullHeading, systemImage: "arrow.left.arrow.right") { actions.togglePull(row) }
        }
        Divider()
        if row.funding == .snoozed {
            Button(Copy.Rail.unsnoozeLabel(row.title), systemImage: "bell") { Task { await actions.unsnooze(row) } }
        } else {
            Button(Copy.Rail.snoozeLabel(row.title), systemImage: "moon.zzz") { Task { await actions.snooze(row) } }
        }
        Divider()
        AskClaudeButton(.envelope(row.row))
    }
}

/// `.env-assigned-btn`: the Assigned cell at rest.
private struct AssignButton: View {
    @Environment(\.theme) private var theme
    let row: BudgetRowModel
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(row.assigned)
                .textStyle(TextStyles.budgetAssigned, color: hovering ? .accent : .text)
                .numeric()
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.field)
                        .strokeBorder(
                            hovering ? theme.color(.accent) : Color.clear,
                            style: StrokeStyle(lineWidth: 1, dash: [3, 2])
                        )
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(Copy.Budget.assignTooltip)
        .accessibilityLabel("\(Copy.Budget.columnAssigned) \(row.assigned), \(row.title)")
        .accessibilityHint(Copy.Budget.assignTooltip)
        .accessibilityIdentifier("budget.assign.\(row.id)")
    }
}

/// `AssignInput`: hours in, decimals fine. Return commits, Escape cancels,
/// the arrows step by a quarter hour.
private struct AssignField: View {
    @Environment(\.theme) private var theme
    let row: BudgetRowModel
    let actions: BudgetActions
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(Copy.Budget.columnAssigned, text: $text)
            .textFieldStyle(.plain)
            .font(theme.font(TextStyles.budgetAssigned))
            .foregroundStyle(theme.color(.text))
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .frame(width: DesignTokens.Geometry.assignInputWidth)
            .background(theme.color(.surface3), in: RoundedRectangle(cornerRadius: DesignTokens.Radius.field))
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.field)
                    .strokeBorder(theme.color(.accent), lineWidth: 1)
            )
            .focused($focused)
            .onAppear {
                text = row.assignInitial
                focused = true
            }
            .onSubmit { Task { await actions.commitAssign(row, text: text) } }
            .onExitCommand { actions.cancelAssign() }
            .onKeyPress(.upArrow) { step(AssignInput.step) }
            .onKeyPress(.downArrow) { step(-AssignInput.step) }
            .onChange(of: focused) { _, isFocused in
                if !isFocused { Task { await actions.blurAssign(row, text: text) } }
            }
            .accessibilityLabel("Hours assigned to \(row.title)")
            .accessibilityIdentifier("budget.assign.field.\(row.id)")
    }

    private func step(_ delta: Double) -> KeyPress.Result {
        guard let hours = AssignInput.number(text) else { return .ignored }
        text = JSNumber.trimmed(max(AssignInput.minimum, hours + delta), 2)
        return .handled
    }
}

/// `.pill`: the Available figure. An overspent one opens "Cover from…".
private struct AvailablePill: View {
    @Environment(AppContext.self) private var context
    @Environment(\.theme) private var theme
    let row: BudgetRowModel
    let actions: BudgetActions
    @State private var hovering = false

    var body: some View {
        let state = ViewsState.of(context)
        let ink = theme.color(DerivedColor.pillText(row.funding))
        Button { actions.togglePull(row) } label: {
            Text(row.pill)
                .textStyle(TextStyles.pill, color: DerivedColor.pillText(row.funding))
                .numeric()
                .padding(.horizontal, 10)
                .padding(.vertical, 2)
                .background(theme.color(DerivedColor.pillFill(row.funding)), in: RoundedRectangle(cornerRadius: DesignTokens.Radius.pill))
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.pill)
                        .strokeBorder(row.isPullable && (hovering || state.pullOpenKey == row.id) ? ink : Color.clear, lineWidth: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.pill))
        }
        .buttonStyle(.plain)
        .allowsHitTesting(row.isPullable)
        .onHover { hovering = $0 }
        .help(row.pillTooltip)
        .popover(
            isPresented: Binding(
                get: { state.pullOpenKey == row.id },
                set: { if !$0, state.pullOpenKey == row.id { state.pullOpenKey = nil } }
            ),
            arrowEdge: .bottom
        ) {
            PullMenu(row: row, actions: actions)
                .environment(\.theme, theme)
        }
        .accessibilityLabel("\(Copy.Budget.columnAvailable) \(row.pill), \(row.pillTooltip)")
        .accessibilityIdentifier("budget.pill.\(row.id)")
    }
}

/// `.pull-menu`: "Cover 2h from…" and every envelope with hours to spare.
struct PullMenu: View {
    @Environment(\.theme) private var theme
    let row: BudgetRowModel
    let actions: BudgetActions

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(row.pullHeading)
                .textStyle(TextStyles.pullMenuHead)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            RowRule(token: .border)
            if let none = row.noSourcesText {
                EmptyLine(text: none, padding: 10)
            } else {
                VStack(spacing: 0) {
                    ForEach(row.sources) { source in
                        PullSourceRow(source: source) { Task { await actions.cover(row, from: source) } }
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .frame(minWidth: 220)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("budget.pullmenu.\(row.id)")
    }
}

private struct PullSourceRow: View {
    @Environment(\.theme) private var theme
    let source: PullSourceModel
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text(source.title).textStyle(TextStyles.menuItem).lineLimit(1)
                Spacer(minLength: 0)
                Text(source.free).textStyle(TextStyles.pullSurplus).numeric()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                hovering ? theme.color(.accentSoft) : Color.clear,
                in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
            )
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("\(source.title), \(source.free)")
        .accessibilityIdentifier("budget.pull.source.\(source.id)")
    }
}

/// `.moves-panel`: Recent Moves, the pull audit trail.
private struct MovesPanel: View {
    @Environment(AppContext.self) private var context
    @Environment(\.theme) private var theme
    let model: BudgetViewModel
    let actions: BudgetActions

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(Copy.Budget.recentMoves)
                    .textStyle(TextStyles.panelTitle)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    ViewsState.of(context).movesOpen = false
                } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
                }
                .buttonStyle(.borderless)
                .help("Close")
                .accessibilityLabel("Close")
                .accessibilityIdentifier("budget.moves.close")
            }
            .padding(EdgeInsets(DesignTokens.Spacing.panelHeadPadding))
            RowRule(token: .border)
            ScrollView {
                VStack(spacing: 7) {
                    if let none = model.noMovesText {
                        EmptyLine(text: none)
                    }
                    ForEach(model.moves) { move in
                        MoveRow(move: move) { Task { await actions.undo(move, in: model) } }
                    }
                }
                .padding(DesignTokens.Spacing.panelBodyPadding)
            }
        }
        .background(theme.color(.surface2))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("budget.moves")
    }
}

private struct MoveRow: View {
    @Environment(\.theme) private var theme
    let move: MoveRowModel
    let undo: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(move.minutes)
                    .textStyle(TextStyles.budgetAssigned)
                    .fontWeight(.semibold)
                    .numeric()
                Text(move.path)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.color(.text))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(Copy.Budget.movesUndo, action: undo)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel("\(Copy.Budget.movesUndo) \(move.minutes) \(move.path)")
                    .accessibilityIdentifier("budget.move.undo.\(move.id)")
            }
            if let note = move.note {
                Text(note).textStyle(TextStyles.moveNote)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .cardSurface(radius: DesignTokens.Radius.control)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("budget.move.\(move.id)")
    }
}
