// No React source: the "Now & Next" widget. Draws a `NowNextWidgetModel`.

import SwiftUI
import CalendromeKit

public struct NowNextWidgetView: View {
    let model: NowNextWidgetModel
    let size: WidgetSize

    public init(model: NowNextWidgetModel, size: WidgetSize) {
        self.model = model
        self.size = size
    }

    public var body: some View {
        Themed { theme in
            HStack(alignment: .top, spacing: 14) {
                headline(theme)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                if size != .small {
                    Rectangle().fill(theme.color(.borderSoft)).frame(width: 1)
                    following(theme)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("widget.nowNext")
    }

    // MARK: The block in the headline

    @ViewBuilder private func headline(_ theme: WidgetTheme) -> some View {
        let tint = model.color.map { theme.color(hex: $0) } ?? theme.color(.textMuted)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                if model.state == .current {
                    Circle().fill(theme.color(.now)).frame(width: 7, height: 7)
                } else if model.color != nil {
                    RoundedRectangle(cornerRadius: 2).fill(tint).frame(width: 7, height: 7)
                }
                Eyebrow(text: model.eyebrow, color: model.state == .current ? theme.color(.now) : theme.color(.textMuted))
            }
            Text(model.title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(theme.color(model.state == .free || model.state == .noData ? .text2 : .text))
                .lineLimit(3)
                .minimumScaleFactor(0.85)
                .padding(.top, 6)
            Spacer(minLength: 4)
            if let detail = model.detail {
                Text(detail)
                    .font(.system(size: model.state == .noData ? 12 : 20, weight: model.state == .noData ? .regular : .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(theme.color(model.state == .noData ? .textMuted : .text))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            if let footnote = model.footnote {
                Text(footnote)
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(theme.color(.textMuted))
                    .lineLimit(1)
            }
            if size == .small, model.state == .free, let line = model.followingLine {
                Text(line)
                    .font(.system(size: 11))
                    .foregroundStyle(theme.color(.textMuted))
                    .lineLimit(2)
            }
            if let progress = model.progress {
                ProgressBar(fraction: progress, tint: tint, track: theme.color(.surface3))
                    .padding(.top, 8)
            }
        }
    }

    // MARK: The block after it (medium and up)

    @ViewBuilder private func following(_ theme: WidgetTheme) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Eyebrow(text: model.state == .current ? Copy.Widget.upNext : Copy.Widget.upNext, color: theme.color(.textMuted))
                .opacity(model.following == nil ? 0 : 1)
            if let next = model.following {
                HStack(alignment: .top, spacing: 8) {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(theme.color(hex: next.color))
                        .frame(width: 3)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(next.title)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(theme.color(.text))
                            .lineLimit(2)
                        Text(next.timeRange)
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(theme.color(.text2))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Text(dayAndDuration(next))
                            .font(.system(size: 11))
                            .foregroundStyle(theme.color(.textMuted))
                            .lineLimit(1)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            } else {
                Spacer(minLength: 0)
                Text(model.state == .noData ? "" : Copy.Widget.nothingElseToday)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.color(.textMuted))
                Spacer(minLength: 0)
            }
        }
    }

    /// "1h 30m", or "Sat · 1h 30m" when the block is on another day:
    /// the model's own line carries the day, so read it from there.
    private func dayAndDuration(_ row: WidgetBlockRow) -> String {
        guard let line = model.followingLine, !line.hasPrefix("Then "),
              let day = line.split(separator: ",").last?.split(separator: " ").first
        else { return row.duration }
        return "\(day) · \(row.duration)"
    }
}

/// A thin rounded progress track.
struct ProgressBar: View {
    let fraction: Double
    var tint: Color
    var track: Color
    var height: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(tint).frame(width: max(height, geo.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}
