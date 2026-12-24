// No React source: the "Today" widget. Draws a `TodayWidgetModel`.

import SwiftUI
import CalendromeKit

public struct TodayWidgetView: View {
    let model: TodayWidgetModel
    let size: WidgetSize

    public init(model: TodayWidgetModel, size: WidgetSize) {
        self.model = model
        self.size = size
    }

    public var body: some View {
        Themed { theme in
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(model.dayLabel)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.color(.text))
                    Spacer(minLength: 4)
                    if let summary = model.summary {
                        Text(summary)
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(theme.color(.textMuted))
                    }
                }
                .lineLimit(1)
                if let empty = model.emptyText {
                    Spacer(minLength: 0)
                    Text(empty)
                        .font(.system(size: 13))
                        .foregroundStyle(theme.color(.text2))
                        .frame(maxWidth: .infinity, alignment: .center)
                    Spacer(minLength: 0)
                } else {
                    VStack(alignment: .leading, spacing: size == .large ? 7 : 4) {
                        ForEach(model.rows) { row in
                            TodayRow(row: row, theme: theme, roomy: size == .large)
                        }
                    }
                    .padding(.top, size == .large ? 12 : 8)
                    Spacer(minLength: 0)
                    if size == .large, let more = model.moreText {
                        Text(more)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(theme.color(.textMuted))
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("widget.today")
    }
}

private struct TodayRow: View {
    let row: WidgetBlockRow
    let theme: WidgetTheme
    let roomy: Bool

    var body: some View {
        let past = row.phase == .past
        HStack(alignment: .center, spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(theme.color(hex: row.color))
                .frame(width: 3)
                .opacity(past ? 0.45 : 1)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.title)
                    .font(.system(size: 12, weight: row.phase == .current ? .semibold : .medium))
                    .foregroundStyle(theme.color(past ? .textMuted : .text))
                    .strikethrough(past && row.isConfirmed, color: theme.color(.textMuted))
                    .lineLimit(1)
                if roomy {
                    Text(row.timeRange)
                        .font(.system(size: 10))
                        .monospacedDigit()
                        .foregroundStyle(theme.color(.textMuted))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if row.phase == .current {
                Circle().fill(theme.color(.now)).frame(width: 6, height: 6)
            }
            Text(roomy ? row.duration : row.startLabel)
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(theme.color(row.phase == .current ? .now : (past ? .textMuted : .text2)))
                .lineLimit(1)
        }
        .padding(.vertical, roomy ? 4 : 2)
        .padding(.trailing, 6)
        .background(
            RoundedRectangle(cornerRadius: 5)
                .fill(theme.color(.surface2))
                .opacity(row.phase == .current ? 1 : 0)
                .padding(.leading, 3)
        )
        .fixedSize(horizontal: false, vertical: true)
    }
}
