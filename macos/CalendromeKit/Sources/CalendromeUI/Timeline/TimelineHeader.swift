// Replaces `.timeline-day-header` and `.floating-tasks` of
// components/WeekTimeline.tsx: the day headers (pinned above the
// scrolling hours) and the deadline markers above the grid.

import SwiftUI
import CalendromeKit

/// The seven day headers and the gutter's corner.
struct TimelineHeaderRow: View {
    @Environment(\.theme) private var theme
    let days: [TimelineDay]
    let grid: TimelineGrid

    var body: some View {
        ZStack(alignment: .topLeading) {
            theme.color(.surface)
            theme.color(.border)
                .frame(width: 1, height: grid.headerHeight)
                .offset(x: grid.gutterWidth - 1)
            ForEach(days) { day in
                DayHeaderCell(day: day, showsLane: grid.showsAgentLane, isLast: day.index == days.count - 1)
                    .placed(grid.headerFrame(day: day.index))
            }
        }
        .frame(width: grid.width, height: grid.headerHeight, alignment: .topLeading)
    }
}

struct DayHeaderCell: View {
    @Environment(\.theme) private var theme
    let day: TimelineDay
    let showsLane: Bool
    let isLast: Bool

    var body: some View {
        HStack(spacing: showsLane ? 6 : 4) {
            // "Wed 14 · 1.5h", then "WED · 1.5h", then the weekday alone:
            // in a narrow column the hours move to the tooltip instead of
            // running into the next day's label.
            ViewThatFits(in: .horizontal) {
                labelAndHours(day.header.label)
                labelAndHours(Format.days[day.index])
                label(Format.days[day.index])
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help([day.header.hours, day.header.hoursHelp].compactMap { $0 }.joined(separator: " · "))
            }
            if showsLane, let agentHours = day.header.agentHours {
                Text(agentHours)
                    .textStyle(TextStyles.agentHours)
                    .lineLimit(1)
                    .frame(width: TimelineMetrics.agentLaneWidth)
                    .frame(maxHeight: .infinity)
                    .background { LaneHatch() }
                    .help(day.header.agentHoursHelp ?? "")
            }
        }
        .padding(.leading, TimelineMetrics.dayHeaderPaddingX)
        .padding(.trailing, showsLane ? 0 : TimelineMetrics.dayHeaderPaddingX)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Whatever still does not fit stays inside its own column.
        .clipped()
        .overlay(alignment: .bottom) {
            // `border-bottom`, and today's `inset 0 -2px 0 var(--accent)`.
            (day.isToday ? theme.color(.accent) : theme.color(.border)).frame(height: day.isToday ? 2 : 1)
        }
        .overlay(alignment: .trailing) {
            if !isLast { theme.color(.borderSoft).frame(width: 1) }
        }
        .contentShape(Rectangle())
        .contextMenu { AskClaudeButton(.day(day.date)) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("timeline.day.\(day.date)")
    }

    private func labelAndHours(_ text: String) -> some View {
        HStack(spacing: showsLane ? 6 : 4) {
            label(text).frame(maxWidth: .infinity, alignment: .leading)
            Text(day.header.hours)
                // `.timeline-day-header .hours`: the header's size, mono, muted.
                .textStyle(TextStyleToken(size: TimelineMetrics.dayHeaderFontSize, monospaced: true, color: .textMuted))
                .fixedSize()
                .help(day.header.hoursHelp ?? "")
        }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .textStyle(TextStyles.timelineDayHeader, color: day.isToday ? .accent : nil)
            .lineLimit(1)
            .fixedSize()
    }

    private var accessibilityLabel: String {
        var parts = [day.header.label]
        if day.isToday { parts.append(Copy.Timeline.todaySuffix) }
        parts.append(day.header.hours)
        if let help = day.header.agentHoursHelp, day.header.agentHours?.isEmpty == false { parts.append(help) }
        return parts.joined(separator: ", ")
    }
}

/// The agent lane's hatch (`--lane` under 135deg `--lane-hatch` bands)
/// with its dashed leading edge.
struct LaneHatch: View {
    @Environment(\.theme) private var theme

    var body: some View {
        let theme = theme
        Canvas { context, size in
            let full = CGRect(origin: .zero, size: size)
            context.fill(Path(full), with: .color(theme.color(.lane)))
            var hatch = Path()
            let period = 10 * 2.0.squareRoot()
            var offset = -size.width
            while offset < size.height + size.width {
                hatch.move(to: CGPoint(x: 0, y: offset + size.width))
                hatch.addLine(to: CGPoint(x: size.width, y: offset))
                offset += period
            }
            context.stroke(hatch, with: .color(theme.color(.laneHatch)), lineWidth: 5)
            var edge = Path()
            edge.move(to: CGPoint(x: 0.5, y: 0))
            edge.addLine(to: CGPoint(x: 0.5, y: size.height))
            context.stroke(edge, with: .color(theme.color(.border)), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

/// `.floating-tasks`: unplaced tasks due this week (#79). Markers, not
/// duration blocks: nothing here drags or clicks.
struct DeadlineRow: View {
    let deadlines: [TimelineDeadline]

    var body: some View {
        FlowLayout(spacing: TimelineMetrics.deadlineGap) {
            ForEach(deadlines) { deadline in
                DeadlineChip(deadline: deadline)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Copy.Timeline.deadlinesLabel)
        .accessibilityIdentifier("timeline.deadlines")
    }
}

struct DeadlineChip: View {
    @Environment(\.theme) private var theme
    let deadline: TimelineDeadline

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: TimelineMetrics.radius)
        VStack(alignment: .leading, spacing: 0) {
            Text(deadline.title)
                .textStyle(TextStyles.blockTitle)
                .lineLimit(1)
                .frame(height: TimelineMetrics.blockLineHeight)
            HStack(spacing: TimelineMetrics.metaGap) {
                Circle()
                    .fill(theme.color(hex: deadline.projectColor))
                    .frame(width: TimelineMetrics.projectDotSize, height: TimelineMetrics.projectDotSize)
                Text(deadline.meta).textStyle(TextStyles.blockMeta).lineLimit(1)
            }
            .frame(height: TimelineMetrics.blockLineHeight)
        }
        // `.block { padding: 4px 7px 4px 8px }` after the 3px stripe.
        .padding(EdgeInsets(top: 4, leading: TimelineMetrics.stripeWidth + 8, bottom: 4, trailing: 7))
        .overlay(alignment: .leading) {
            BlockStripe(style: .dashed, width: TimelineMetrics.stripeWidth, color: theme.color(deadline.state))
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(theme.color(.border), style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
        .frame(maxWidth: TimelineMetrics.deadlineMaxWidth, alignment: .leading)
        .fixedSize(horizontal: true, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(deadline.title), \(deadline.meta)")
        .accessibilityIdentifier("deadline.\(deadline.task.id)")
    }
}

/// `display: flex; flex-wrap: wrap; gap`.
struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: rows.width, height: rows.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = arrange(subviews, width: bounds.width)
        for (subview, origin) in zip(subviews, rows.origins) {
            subview.place(
                at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), anchor: .topLeading,
                proposal: .unspecified
            )
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (origins: [CGPoint], width: CGFloat, height: CGFloat) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return (origins, widest, y + rowHeight)
    }
}
