// No React source: the "Budgets" widget. Draws a `BudgetsWidgetModel`,
// whose rows are the envelope rail's (EnvelopeRail.tsx).

import SwiftUI
import CalendromeKit

public struct BudgetsWidgetView: View {
    let model: BudgetsWidgetModel
    let size: WidgetSize

    public init(model: BudgetsWidgetModel, size: WidgetSize) {
        self.model = model
        self.size = size
    }

    public var body: some View {
        Themed { theme in
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(model.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.color(.text))
                    if size != .small {
                        Text(model.weekLabel)
                            .font(.system(size: 11))
                            .foregroundStyle(theme.color(.textMuted))
                    }
                    Spacer(minLength: 4)
                    if let supply = model.supplyText, size != .small {
                        Text(supply)
                            .font(.system(size: 11, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(theme.color(model.isOvercommitted ? .stOverspent : .text2))
                    }
                }
                .lineLimit(1)
                if let empty = model.emptyText {
                    Spacer(minLength: 0)
                    Text(empty)
                        .font(.system(size: 13))
                        .foregroundStyle(theme.color(.text2))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, alignment: .center)
                    Spacer(minLength: 0)
                } else {
                    VStack(alignment: .leading, spacing: size == .large ? 9 : 6) {
                        ForEach(model.rows) { row in
                            BudgetRow(row: row, theme: theme, compact: size == .small)
                        }
                    }
                    .padding(.top, size == .large ? 12 : 9)
                    Spacer(minLength: 0)
                    if let more = model.moreText {
                        Text(more)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(theme.color(.textMuted))
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("widget.budgets")
    }
}

private struct BudgetRow: View {
    let row: RailRowModel
    let theme: WidgetTheme
    let compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Circle()
                    .fill(theme.color(hex: row.color))
                    .frame(width: 6, height: 6)
                    .opacity(row.isSub ? 0.55 : 1)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                Text(row.title)
                    .font(.system(size: 11.5, weight: row.isSub ? .regular : .medium))
                    .foregroundStyle(theme.color(row.isSnoozed ? .textMuted : (row.isSub ? .text2 : .text)))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(row.meter?.fraction ?? row.fraction)
                    .font(.system(size: 10.5))
                    .monospacedDigit()
                    .foregroundStyle(theme.color(row.state == .overspent ? .stOverspent : .textMuted))
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            if let meter = row.meter {
                MeterDots(meter: meter, tint: theme.color(hex: row.color), empty: theme.color(.surface3))
            } else if let bar = row.bar {
                EnvelopeBar(bar: bar, theme: theme, tint: theme.color(hex: row.color))
            }
        }
        .padding(.leading, row.isSub && !compact ? 10 : 0)
    }
}

/// The rail's bar: confirmed solid, scheduled lighter, anything past the
/// assignment in the overspent colour.
struct EnvelopeBar: View {
    let bar: BudgetCardModel
    let theme: WidgetTheme
    var tint: Color
    var height: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            let unit = geo.size.width / 100
            ZStack(alignment: .leading) {
                Capsule().fill(theme.color(.surface3))
                HStack(spacing: 0) {
                    tint.frame(width: unit * bar.widths.confirmedIn)
                    theme.color(.stOverspent).frame(width: unit * bar.widths.confirmedOver)
                    tint.opacity(0.45).frame(width: unit * bar.widths.schedIn)
                    theme.color(.stOverspent).opacity(0.55).frame(width: unit * bar.widths.schedOver)
                }
                .opacity(bar.state == .snoozed ? 0.35 : 1)
                .clipShape(Capsule())
                if let mark = bar.markAt {
                    Rectangle()
                        .fill(theme.color(.text))
                        .frame(width: 1.5, height: height + 3)
                        .offset(x: unit * mark - 0.75)
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// A habit's week: one dot per target, filled as they are done.
struct MeterDots: View {
    let meter: HabitMeter
    var tint: Color
    var empty: Color

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<meter.dots, id: \.self) { index in
                Capsule()
                    .fill(index < meter.filled ? tint : empty)
                    .frame(maxWidth: 18)
                    .frame(height: 4)
            }
            Spacer(minLength: 0)
        }
        .accessibilityHidden(true)
    }
}
