// Replaces the TrendCard, legend and look-ahead parts of
// components/InsightsView.tsx: the per-project trend as Swift Charts over
// TrendCardModel's geometry, and the rest-of-the-week cards.

import SwiftUI
import Charts
import CalendromeKit

/// `grid-template-columns: repeat(auto-fill, minmax(min, 1fr))`: as many
/// equal columns as fit, rows of equal height, empty tracks kept.
struct AdaptiveRows<Item: Identifiable, Cell: View>: View {
    let items: [Item]
    let minimum: CGFloat
    var spacing: CGFloat = DesignTokens.Spacing.insightsTileGap
    @ViewBuilder let cell: (Item) -> Cell
    @State private var width: CGFloat = 980

    var body: some View {
        let columns = max(1, Int((width + spacing) / (minimum + spacing)))
        VStack(spacing: spacing) {
            ForEach(Array(stride(from: 0, to: items.count, by: columns)), id: \.self) { start in
                HStack(alignment: .top, spacing: spacing) {
                    ForEach(0..<columns, id: \.self) { offset in
                        if start + offset < items.count {
                            cell(items[start + offset]).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        } else {
                            Color.clear.frame(maxWidth: .infinity).frame(height: 1)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

/// A 45 degree hatch as a fill for chart marks (`#ins-hatch`).
@MainActor
func hatchPaint(_ color: Color, gap: Color, stripe: CGFloat = 2) -> ImagePaint {
    let side = stripe * 4
    let image = Image(size: CGSize(width: side, height: side)) { context in
        context.fill(Path(CGRect(x: 0, y: 0, width: side, height: side)), with: .color(gap))
        var path = Path()
        // x + y in [0, side/2) and [side, 3 side/2): tiles seamlessly.
        path.move(to: .zero)
        path.addLine(to: CGPoint(x: side / 2, y: 0))
        path.addLine(to: CGPoint(x: 0, y: side / 2))
        path.closeSubpath()
        path.move(to: CGPoint(x: side, y: 0))
        path.addLine(to: CGPoint(x: side, y: side / 2))
        path.addLine(to: CGPoint(x: side / 2, y: side))
        path.addLine(to: CGPoint(x: 0, y: side))
        path.closeSubpath()
        context.fill(path, with: .color(color))
    }
    return ImagePaint(image: image, scale: 1)
}

/// `.ins-legend`
struct TrendLegend: View {
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 16) {
            item(Copy.Insights.legendConfirmed) {
                RoundedRectangle(cornerRadius: 2).fill(theme.color(.stOnTrack)).frame(width: 14, height: 8)
            }
            item(Copy.Insights.legendScheduled) {
                HatchFill(color: theme.color(.stOnTrack), gap: theme.color(DerivedColor.hatchGap(.stOnTrack, insights: true)), stripe: 2)
                    .frame(width: 14, height: 8)
                    .clipShape(RoundedRectangle(cornerRadius: 2))
            }
            item(Copy.Insights.legendAssigned) {
                theme.color(.text).frame(width: 14, height: 2)
            }
        }
        .accessibilityHidden(true)
    }

    private func item<Swatch: View>(_ label: String, @ViewBuilder swatch: () -> Swatch) -> some View {
        HStack(spacing: 6) {
            swatch()
            Text(label).font(.system(size: 11.2)).foregroundStyle(theme.color(.text2))
        }
    }
}

/// `.ins-trend-card`: one project's last weeks. The model carries the
/// SPA's 220 x 72 geometry; the chart plots it in that space.
struct TrendCard: View {
    @Environment(AppContext.self) private var context
    @Environment(\.theme) private var theme
    let card: TrendCardModel

    var body: some View {
        let hovered = ViewsState.of(context).hoveredTip
        let height = card.height
        let hatch = hatchPaint(theme.color(.stOnTrack), gap: theme.color(DerivedColor.hatchGap(.stOnTrack, insights: true)))
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                ProjectDot(hex: card.color)
                Text(card.title).textStyle(TextStyles.insightsRowTitle).lineLimit(1)
            }
            Chart {
                ForEach(card.bars) { bar in
                    if hovered == tipID(bar) {
                        RectangleMark(
                            xStart: .value("x0", bar.x - 4), xEnd: .value("x1", bar.x + bar.width + 4),
                            yStart: .value("y0", height - card.axisY), yEnd: .value("y1", height)
                        )
                        .foregroundStyle(theme.color(.surface3))
                    }
                }
                RuleMark(
                    xStart: .value("x0", card.padding), xEnd: .value("x1", card.width - card.padding),
                    y: .value("y", height - card.axisY)
                )
                .foregroundStyle(theme.color(.border))
                .lineStyle(StrokeStyle(lineWidth: 1))
                ForEach(card.bars) { bar in
                    if bar.confirmedHeight > 0 {
                        RectangleMark(
                            xStart: .value("x0", bar.x), xEnd: .value("x1", bar.x + bar.width),
                            yStart: .value("y0", height - bar.confirmedY - bar.confirmedHeight),
                            yEnd: .value("y1", height - bar.confirmedY)
                        )
                        .foregroundStyle(theme.color(solid(bar.state)))
                    }
                    if bar.scheduledHeight > 0 {
                        RectangleMark(
                            xStart: .value("x0", bar.x), xEnd: .value("x1", bar.x + bar.width),
                            yStart: .value("y0", height - bar.scheduledY - bar.scheduledHeight),
                            yEnd: .value("y1", height - bar.scheduledY)
                        )
                        .foregroundStyle(hatch)
                        .opacity(DesignTokens.Opacity.trendHatch)
                    }
                    if let tick = bar.assignedY {
                        RuleMark(
                            xStart: .value("x0", bar.x - 2), xEnd: .value("x1", bar.x + bar.width + 2),
                            y: .value("y", height - tick)
                        )
                        .foregroundStyle(theme.color(.text))
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                    }
                }
            }
            .chartXScale(domain: 0...card.width)
            .chartYScale(domain: 0...card.height)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartLegend(.hidden)
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    if let anchor = proxy.plotFrame {
                        let plot = geometry[anchor]
                        ForEach(card.bars) { bar in
                            let x0 = proxy.position(forX: bar.x - 4) ?? 0
                            let x1 = proxy.position(forX: bar.x + bar.width + 4) ?? 0
                            Color.clear
                                .contentShape(Rectangle())
                                .frame(width: max(1, x1 - x0), height: plot.height)
                                .hoverTip(tipID(bar), bar.tooltip)
                                .accessibilityElement()
                                .accessibilityLabel(bar.tooltip)
                                .offset(x: plot.minX + x0, y: plot.minY)
                        }
                    }
                }
            }
            .aspectRatio(card.width / card.height, contentMode: .fit)
            .padding(.top, 6)
            HStack(spacing: 0) {
                ForEach(Array(card.weekLabels.enumerated()), id: \.offset) { _, label in
                    Text(label)
                        .textStyle(TextStyles.trendLabel)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.top, 4)
            .accessibilityHidden(true)
        }
        .padding(EdgeInsets(top: 10, leading: 12, bottom: 8, trailing: 12))
        .cardSurface()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(card.accessibilityLabel)
        .accessibilityIdentifier("insights.trend.\(card.id)")
    }

    private func tipID(_ bar: TrendBar) -> String {
        "trend:\(card.id):\(bar.weekStart)"
    }

    /// `.ins-rect-solid`: on track unless the week was overspent or snoozed.
    private func solid(_ state: EnvState) -> ColorToken {
        switch state {
        case .overspent: .stOverspent
        case .snoozed: .stSnoozed
        default: .stOnTrack
        }
    }
}

// MARK: Rest of the week

struct LookaheadView: View {
    @Environment(\.theme) private var theme
    let model: LookaheadModel

    var body: some View {
        if let over = model.overText {
            EmptyLine(text: over)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                TileGrid(tiles: model.tiles, columns: 4)
                riskCard
                if let none = model.noDaysText {
                    EmptyLine(text: none)
                } else {
                    AdaptiveRows(items: model.days, minimum: 260) { day in
                        LookaheadDayCard(day: day)
                    }
                }
            }
        }
    }

    /// `.ins-risk`: at-risk days, uncovered asks, due-unplaced tasks, blocks awaiting review.
    private var riskCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(model.riskHeading)
                .textStyle(TextStyles.insightsCardHead)
                .tracking(0.1 * TextStyles.insightsCardHead.size)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.color(.surface2))
                .accessibilityAddTraits(.isHeader)
            RowRule(token: .border)
            if let nothing = model.nothingAtRisk {
                Text(nothing)
                    .textStyle(TextStyles.insightsItem, color: .stDone)
                    .padding(.leading, 14)
                    .padding(.trailing, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .leading) { theme.color(.stDone).frame(width: 3) }
                    .accessibilityIdentifier("insights.risk.none")
            }
            ForEach(Array(model.risks.enumerated()), id: \.element.id) { index, item in
                if index > 0 { RowRule() }
                RiskRow(item: item)
            }
        }
        .cardSurface()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("insights.risk")
    }
}

/// `.ins-risk-item`
private struct RiskRow: View {
    @Environment(\.theme) private var theme
    let item: RiskItem

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let dot = item.dotColor {
                ProjectDot(hex: dot).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
            }
            Text(attributed)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, 14)
        .padding(.trailing, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .leading) { theme.color(item.state).frame(width: 3) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.state.label): \(item.plain)")
        .accessibilityIdentifier("insights.risk.\(item.id)")
    }

    private var attributed: AttributedString {
        var out = AttributedString()
        let style = TextStyles.insightsItem
        for run in item.text {
            var piece = AttributedString(run.text)
            piece.font = .system(size: style.size, weight: run.strong ? .semibold : .regular)
            piece.foregroundColor = theme.color(run.strong ? .text : .text2)
            out += piece
        }
        return out
    }
}

/// `.ins-day`: one remaining day, its capacity and what is placed on it.
private struct LookaheadDayCard: View {
    @Environment(\.theme) private var theme
    let day: LookaheadDayModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(day.heading)
                    .textStyle(TextStyles.insightsCardHead, color: day.isToday ? .text : .text2)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Text(day.totals)
                    .font(.system(size: TextStyles.insightsCardHead.size, design: .monospaced))
                    .foregroundStyle(theme.color(.textMuted))
                    .numeric()
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(theme.color(.surface2))
            RowRule(token: .border)
            capacity
            Text(day.room)
                .textStyle(TextStyles.insightsDayRoom, color: day.isOverbooked ? .stOverspent : .textMuted)
                .numeric()
                .padding(.horizontal, 12)
                .padding(.bottom, 6)
            ForEach(Array(day.entries.enumerated()), id: \.element.id) { index, entry in
                if index > 0 { RowRule() }
                EntryRow(entry: entry)
            }
            if let empty = day.emptyText {
                Text(empty)
                    .textStyle(TextStyles.insightsItem, color: .textMuted)
                    .italic()
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardSurface(border: day.isOverbooked ? theme.color(.stOverspent) : nil)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(day.heading), \(day.capLabel)")
        .accessibilityIdentifier("insights.day.\(day.date)")
    }

    /// `.ins-cap`
    private var capacity: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: DesignTokens.Radius.bar).fill(theme.color(.surface3))
                RoundedRectangle(cornerRadius: DesignTokens.Radius.bar)
                    .fill(theme.color(day.isOverbooked ? .stOverspent : .stOnTrack))
                    .frame(width: proxy.size.width * day.fill)
                if let mark = day.mark {
                    theme.color(.text)
                        .frame(width: 2, height: proxy.size.height + 6)
                        .offset(x: proxy.size.width * mark - 1)
                }
            }
        }
        .frame(height: DesignTokens.Geometry.insightsBarHeight)
        .hoverTip("cap:\(day.date)", day.capTooltip)
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .accessibilityElement()
        .accessibilityLabel(day.capLabel)
    }
}

/// `.ins-entry`
private struct EntryRow: View {
    @Environment(\.theme) private var theme
    let entry: LookaheadEntryModel

    var body: some View {
        HStack(spacing: 8) {
            Text(entry.time)
                .font(.system(size: 11.2, design: .monospaced))
                .foregroundStyle(theme.color(.textMuted))
                .numeric()
                .lineLimit(1)
                .frame(width: 58, alignment: .leading)
            ProjectDot(hex: entry.color)
            Text(entry.title)
                .textStyle(TextStyles.insightsItem, color: .text)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let kind = entry.kindLabel {
                KindChip(text: kind)
            }
            Text(entry.minutes)
                .font(.system(size: 11.2, design: .monospaced))
                .foregroundStyle(theme.color(.textMuted))
                .numeric()
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("insights.entry.\(entry.id)")
    }
}
