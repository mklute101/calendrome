// Replaces components/InsightsView.tsx (+ insights.css): read-only. How
// the week is working against projects, goals and habits, then what the
// rest of the week looks like. A thin renderer over InsightsViewModel.

import SwiftUI
import CalendromeKit

public struct InsightsView: View {
    @Environment(AppContext.self) private var context
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme

    public init() {}

    public var body: some View {
        let state = ViewsState.of(context)
        Group {
            if let data = store.insights.value {
                let model = InsightsViewModel(data: data, meta: store.meta, view: store.categoryView, zone: store.zone)
                ScrollViewReader { scroller in
                    ScrollView {
                        InsightsPage(model: model)
                            .frame(maxWidth: DesignTokens.Geometry.insightsMaxWidth)
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, DesignTokens.Spacing.pagePadding.leading)
                            .padding(.top, 12)
                            .padding(.bottom, DesignTokens.Spacing.pagePadding.bottom)
                            .hoverTipHost()
                    }
                    .onChange(of: state.scrollTarget) { _, target in
                        guard let target else { return }
                        withAnimation(.snappy) { scroller.scrollTo(target, anchor: .top) }
                        state.scrollTarget = nil
                    }
                }
            } else {
                PageStatus(error: store.insights.error)
            }
        }
        .background(theme.color(.bg))
        .onDisappear { state.hoveredTip = nil }
        .accessibilityIdentifier("view.InsightsView")
    }
}

/// `.insights`: the sections, 26pt apart.
private struct InsightsPage: View {
    let model: InsightsViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.insightsSectionGap) {
            TileGrid(tiles: model.tiles, columns: 6)
                .id(InsightsSection.week.rawValue)
                .accessibilityIdentifier("insights.tiles")

            InsightsSectionView(.projects, sub: Copy.Insights.projectsSub) {
                RowsCard(empty: model.noProjectsText) {
                    ForEach(Array(model.projects.enumerated()), id: \.element.id) { index, row in
                        if index > 0 { RowRule() }
                        ProjectRow(row: row)
                    }
                }
            }
            InsightsSectionView(.goals, sub: model.goalsSub) {
                RowsCard(empty: model.noGoalsText) {
                    ForEach(Array(model.goals.enumerated()), id: \.element.id) { index, row in
                        if index > 0 { RowRule() }
                        GoalRow(row: row)
                    }
                }
            }
            InsightsSectionView(.habits, sub: model.habitsSub) {
                RowsCard(empty: model.noHabitsText) {
                    ForEach(Array(model.habits.enumerated()), id: \.element.id) { index, row in
                        if index > 0 { RowRule() }
                        HabitRow(row: row)
                    }
                }
            }
            InsightsSectionView(.trend, sub: model.trendSub) {
                TrendLegend()
                if let none = model.noTrendText {
                    EmptyLine(text: none)
                } else {
                    AdaptiveRows(items: model.trend, minimum: 240) { card in
                        TrendCard(card: card)
                    }
                }
                if let totals = model.totals {
                    TotalsTable(rows: totals)
                }
            }
            InsightsSectionView(.lookahead, sub: nil) {
                LookaheadView(model: model.lookahead)
            }
        }
    }
}

/// `.ins-section`: heading, sub line, content, 10pt apart.
private struct InsightsSectionView<Content: View>: View {
    let section: InsightsSection
    let sub: String?
    @ViewBuilder let content: Content

    init(_ section: InsightsSection, sub: String?, @ViewBuilder content: () -> Content) {
        self.section = section
        self.sub = sub
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(section.title)
                    .textStyle(TextStyles.insightsHeading)
                    .accessibilityAddTraits(.isHeader)
                if let sub {
                    Text(sub).textStyle(TextStyles.insightsSub)
                }
            }
            content
        }
        .id(section.rawValue)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("insights.section.\(section.rawValue)")
    }
}

/// `.ins-rows`
private struct RowsCard<Content: View>: View {
    let empty: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            if let empty {
                EmptyLine(text: empty)
            } else {
                content
            }
        }
        .frame(maxWidth: .infinity)
        .cardSurface()
    }
}

// MARK: Tiles

/// `.ins-tiles`: six across, three under 900pt, two under 560pt.
struct TileGrid: View {
    let tiles: [InsightsTile]
    let columns: Int

    /// The page's width; the CSS breakpoints are the window's, less its padding.
    @State private var width: CGFloat = 1000

    var body: some View {
        grid(width < 530 ? 2 : (width < 860 ? min(columns, 3) : columns))
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func grid(_ count: Int) -> some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: DesignTokens.Spacing.insightsTileGap), count: count),
            spacing: DesignTokens.Spacing.insightsTileGap
        ) {
            ForEach(tiles) { tile in
                TileView(tile: tile)
            }
        }
    }
}

/// `.ins-tile`
private struct TileView: View {
    @Environment(\.theme) private var theme
    let tile: InsightsTile

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(tile.label).textStyle(TextStyles.tileLabel).lineLimit(1)
            Text(tile.value)
                .textStyle(TextStyles.tileValue, color: valueColor)
                .numeric()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            // Two lines: the note explains the number ("windows − meetings
            // − blocked"), and one line cut it at every window size.
            Text(tile.note)
                .textStyle(TextStyles.tileNote)
                .lineLimit(2, reservesSpace: true)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, 12 + 2)
        .padding(.trailing, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .leading) {
            (tile.state == .neutral ? theme.color(.border) : theme.color(tile.state)).frame(width: 3)
        }
        .cardSurface()
        .help(tile.note)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(tile.label): \(tile.value), \(tile.note)")
        .accessibilityIdentifier("insights.tile.\(tile.label)")
    }

    private var valueColor: ColorToken {
        switch tile.state {
        case .overspent: .stOverspent
        case .underfunded: .stUnderfunded
        default: .text
        }
    }
}

// MARK: Rows

/// `.ins-bar`: confirmed (solid) then scheduled (hatched) against a cap tick.
private struct BarView: View {
    @Environment(\.theme) private var theme
    let bar: InsightsBar
    let state: EnvState

    var body: some View {
        // `.ins-row.st-on_track .ins-seg, .st-neutral .ins-seg { --s: st-on_track }`
        let token: ColorToken = state == .neutral ? .stOnTrack : state.colorToken
        GeometryReader { proxy in
            let w = proxy.size.width
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: DesignTokens.Radius.bar).fill(theme.color(.surface3))
                HStack(spacing: 0) {
                    UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 3)
                        .fill(theme.color(token))
                        .frame(width: w * bar.confirmed)
                    if bar.scheduled > 0 {
                        HatchFill(color: theme.color(token), gap: theme.color(DerivedColor.hatchGap(token, insights: true)))
                            .frame(width: max(0, w * bar.scheduled - 1))
                            .padding(.leading, 1)
                    }
                }
                if let mark = bar.mark {
                    theme.color(.text)
                        .frame(width: 2, height: proxy.size.height + 6)
                        .offset(x: w * mark - 1)
                }
            }
        }
        .frame(height: DesignTokens.Geometry.insightsBarHeight)
        .padding(.top, 7)
        .padding(.bottom, 5)
        .accessibilityElement()
        .accessibilityLabel(bar.accessibilityLabel)
    }
}

/// `.ins-row-figs`
private struct Figures: View {
    let figures: [String]
    var strong: String?

    var body: some View {
        HStack(spacing: 16) {
            ForEach(figures.filter { !$0.isEmpty }, id: \.self) { figure in
                Text(figure).textStyle(TextStyles.insightsFigures).numeric().lineLimit(1)
            }
            if let strong {
                Text(strong)
                    .textStyle(TextStyles.insightsFigures, color: .stOverspent)
                    .fontWeight(.semibold)
                    .numeric()
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }
}

/// `.ins-state`: muted when on track or neutral, else the state's hue.
private func stateInk(_ state: EnvState) -> ColorToken {
    state == .onTrack || state == .neutral ? .textMuted : state.colorToken
}

/// The outlined square before a goal (dashed) or habit (dotted) title.
private struct KindGlyph: View {
    @Environment(\.theme) private var theme
    let hex: String
    let dotted: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 2)
            .strokeBorder(
                theme.color(hex: hex),
                style: StrokeStyle(lineWidth: 1.5, lineCap: dotted ? .round : .butt, dash: dotted ? [0.1, 2.6] : [2.5, 1.5])
            )
            .frame(width: 9, height: 9)
            .accessibilityHidden(true)
    }
}

private struct ProjectRow: View {
    let row: ProjectInsightRow

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                ProjectDot(hex: row.color)
                Text(row.title).textStyle(TextStyles.insightsRowTitle).lineLimit(1)
                Spacer(minLength: 8)
                Text(row.stateLabel).textStyle(TextStyles.insightsState, color: stateInk(row.state)).lineLimit(1)
            }
            BarView(bar: row.bar, state: row.state)
            Figures(figures: row.figures, strong: row.overBy)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("insights.project.\(row.id)")
    }
}

private struct GoalRow: View {
    let row: GoalInsightRow

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                KindGlyph(hex: row.color, dotted: false)
                Text(row.title).textStyle(TextStyles.insightsRowTitle).lineLimit(1)
                Spacer(minLength: 8)
                KindChip(text: row.kind)
                Text(row.paceText).textStyle(TextStyles.insightsState, color: stateInk(row.state)).lineLimit(1)
            }
            BarView(bar: row.bar, state: row.state)
            Figures(figures: row.figures)
            Text(row.paceLine)
                .textStyle(TextStyles.insightsFigures)
                .numeric()
                .padding(.top, 2)
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(row.spark) { column in
                    SparkColumn(column: column, goalID: row.id)
                }
            }
            .padding(.top, 8)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(row.sparkLabel)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("insights.goal.\(row.id)")
    }
}

/// `.ins-spark-col`: one recent week of a goal.
private struct SparkColumn: View {
    @Environment(\.theme) private var theme
    let column: GoalSparkColumn
    let goalID: Int

    var body: some View {
        let height = DesignTokens.Geometry.sparkTrackHeight
        VStack(spacing: 3) {
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: DesignTokens.Radius.bar).fill(theme.color(.surface3))
                HatchFill(
                    color: theme.color(.stOnTrack),
                    gap: theme.color(DerivedColor.hatchGap(.stOnTrack, insights: true)),
                    stripe: 2
                )
                .opacity(DesignTokens.Opacity.sparkScheduled)
                .frame(height: height * min(1, column.planned))
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 2, topTrailingRadius: 2))
                theme.color(column.met ? .stDone : .stOnTrack)
                    .frame(height: height * min(1, column.confirmed))
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 2, topTrailingRadius: 2))
            }
            .frame(height: height)
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.bar)
                    .strokeBorder(theme.color(.border), lineWidth: 1)
            )
            .overlay(alignment: .bottom) {
                if let ask = column.ask {
                    theme.color(.text)
                        .frame(height: 2)
                        .padding(.horizontal, -2)
                        .offset(y: -(height * min(1, ask)) + 1)
                }
            }
            .overlay {
                if column.isCurrent {
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.bar + 1.5)
                        .strokeBorder(theme.color(.accent), lineWidth: 1.5)
                        .padding(-1.5)
                }
            }
            .hoverTip("spark:\(goalID):\(column.weekStart)", column.tooltip)
            Text(column.label)
                .font(.system(size: 9.28))
                .foregroundStyle(theme.color(.textMuted))
                .lineLimit(1)
                .fixedSize()
        }
        .frame(width: DesignTokens.Geometry.sparkColumnWidth)
    }
}

private struct HabitRow: View {
    @Environment(\.theme) private var theme
    let row: HabitInsightRow

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                KindGlyph(hex: row.color, dotted: true)
                Text(row.title).textStyle(TextStyles.insightsRowTitle).lineLimit(1)
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    Text(row.meter.dotString).textStyle(TextStyles.habitDots, color: row.state.colorToken)
                    Text(row.meter.fraction).textStyle(TextStyles.habitFraction, color: .text).numeric()
                }
                .help(row.meter.tooltip)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(row.meter.tooltip)
                Text(row.streak).textStyle(TextStyles.insightsState).lineLimit(1)
            }
            HStack(spacing: 4) {
                ForEach(row.weeks) { cell in
                    HabitCell(cell: cell, habitID: row.id)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(row.weeksLabel)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("insights.habit.\(row.id)")
    }
}

/// `.ins-week-cell`
private struct HabitCell: View {
    @Environment(\.theme) private var theme
    let cell: HabitWeekCell
    let habitID: Int

    var body: some View {
        let size = DesignTokens.Geometry.habitWeekCell
        let radius = DesignTokens.Radius.bar
        Text(String(cell.done))
            .textStyle(TextStyles.habitWeekCell, color: cell.fill == .met ? .text : .textMuted)
            .numeric()
            .frame(width: size.width, height: size.height)
            .background(
                cell.fill == .met ? theme.color(DerivedColor.habitWeekMetFill) : theme.color(.surface3),
                in: RoundedRectangle(cornerRadius: radius)
            )
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(border, lineWidth: 1))
            .overlay {
                if cell.isCurrent {
                    RoundedRectangle(cornerRadius: radius + 1.5)
                        .strokeBorder(theme.color(.accent), lineWidth: 1.5)
                        .padding(-1.5)
                }
            }
            .hoverTip("habit:\(habitID):\(cell.weekStart)", cell.tooltip)
    }

    private var border: Color {
        switch cell.fill {
        case .met: theme.color(.stDone)
        case .partial: theme.color(.stOnTrack)
        case .empty: theme.color(.border)
        }
    }
}

// MARK: Totals

/// `.ins-table`: the week totals (All view only).
private struct TotalsTable: View {
    @Environment(\.theme) private var theme
    let rows: [TrendTotalsRow]

    var body: some View {
        let heads = Copy.Insights.totalsColumns
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Array(heads.enumerated()), id: \.offset) { index, head in
                    Text(head)
                        .textStyle(TextStyles.tableHead)
                        .frame(maxWidth: .infinity, alignment: index == 0 ? .leading : .trailing)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .accessibilityHidden(true)
            RowRule(token: .border)
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 { RowRule() }
                HStack(spacing: 0) {
                    ForEach(Array(row.cells.enumerated()), id: \.offset) { column, cell in
                        Text(cell)
                            .textStyle(
                                TextStyles.tableCell,
                                color: column == row.cells.count - 1 && row.isOvercommitted ? .stOverspent : .text2
                            )
                            .numeric()
                            .frame(maxWidth: .infinity, alignment: column == 0 ? .leading : .trailing)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(zip(heads, row.cells).map { "\($0) \($1)" }.joined(separator: ", "))
            }
        }
        .cardSurface()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("insights.totals")
    }
}
