// Replaces components/CompactGrid.tsx: seven columns of stacked lists.
// A read-only overview by design (#138): nothing here places, moves or
// confirms; that is the timeline's job.

import SwiftUI
import CalendromeKit

public struct CompactGridView: View {
    @Environment(AppStore.self) private var store
    @Environment(AppClock.self) private var clock
    @Environment(\.theme) private var theme

    public init() {}

    public var body: some View {
        Group {
            if let week = store.week.value, let filtered = store.filteredWeek {
                let days = CompactGrid.days(
                    data: filtered, weekStart: store.weekStart, meta: store.meta,
                    goals: week.goals, envelopes: week.envelopes,
                    now: clock.now, zone: store.zone
                )
                GeometryReader { proxy in
                    let perRow = proxy.size.width < DesignTokens.Geometry.narrowBreakpoint ? 2 : 7
                    ScrollView {
                        VStack(spacing: DesignTokens.Spacing.compactGridGap) {
                            ForEach(Array(stride(from: 0, to: days.count, by: perRow)), id: \.self) { start in
                                HStack(alignment: .top, spacing: DesignTokens.Spacing.compactGridGap) {
                                    ForEach(days[start..<min(start + perRow, days.count)]) { day in
                                        CompactDayColumn(day: day)
                                    }
                                }
                                .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.horizontal, DesignTokens.Spacing.pagePadding.leading)
                        .padding(.bottom, DesignTokens.Spacing.pagePadding.bottom)
                        .padding(.top, 2)
                        .frame(minHeight: proxy.size.height, alignment: .top)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            } else {
                PageStatus(error: store.week.error)
            }
        }
        .background(theme.color(.bg))
        .accessibilityIdentifier("view.CompactGridView")
    }
}

/// `.day-col`
private struct CompactDayColumn: View {
    @Environment(\.theme) private var theme
    let day: CompactDayModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(day.name)
                    .textStyle(TextStyles.dayHeader, color: day.isToday ? .accent : .text2)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(day.hours)
                    .textStyle(TextStyles.dayHeaderHours)
                    .numeric()
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(theme.color(.surface))
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            RowRule(token: .border)
            VStack(spacing: DesignTokens.Spacing.compactDayGap) {
                ForEach(day.blocks) { block in
                    CompactBlockView(block: block)
                }
                if let empty = day.emptyText {
                    EmptyLine(text: empty)
                }
            }
            .padding(DesignTokens.Spacing.compactDayPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(theme.color(.surface2))
        }
        .frame(maxWidth: .infinity, minHeight: DesignTokens.Geometry.compactDayMinHeight, maxHeight: .infinity, alignment: .top)
        .cardSurface(border: day.isToday ? theme.color(.accent) : nil)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(day.isToday ? "\(day.name), today, \(day.hours)" : "\(day.name), \(day.hours)")
        .accessibilityIdentifier("compact.day.\(day.date)")
    }
}

/// `.block`: one meeting, habit, placement, deadline or logged entry.
private struct CompactBlockView: View {
    @Environment(\.theme) private var theme
    let block: CompactBlock

    var body: some View {
        let stripeWidth = block.stripe == .double ? DesignTokens.Geometry.meetingStripeWidth : DesignTokens.Geometry.stripeWidth
        let radius = DesignTokens.Radius.radius
        VStack(alignment: .leading, spacing: 0) {
            title
            HStack(spacing: 4) {
                if block.dotColor != nil {
                    ProjectDot(hex: block.dotColor)
                }
                Text(block.meta)
                    .textStyle(TextStyles.blockMeta)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let chip = block.goalChip {
                    GoalChip(text: chip, hex: block.dotColor)
                }
            }
            .frame(height: 14)
        }
        .padding(EdgeInsets(
            top: DesignTokens.Spacing.blockPadding.top,
            leading: DesignTokens.Spacing.blockPadding.leading + stripeWidth - DesignTokens.Geometry.stripeWidth,
            bottom: DesignTokens.Spacing.blockPadding.bottom,
            trailing: DesignTokens.Spacing.blockPadding.trailing
        ))
        .padding(.leading, DesignTokens.Geometry.stripeWidth)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(fill)
        .overlay(alignment: .leading) {
            BlockStripe(style: block.stripe, color: theme.color(block.state)).frame(width: stripeWidth)
        }
        .clipShape(RoundedRectangle(cornerRadius: radius))
        .overlay {
            if block.kind == .deadline {
                RoundedRectangle(cornerRadius: radius)
                    .strokeBorder(theme.color(.border), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
            } else if block.needsReview {
                RoundedRectangle(cornerRadius: radius)
                    .strokeBorder(theme.color(DerivedColor.overdueRing), lineWidth: 1)
            }
        }
        .shadow(
            color: hasShadow ? Color(theme.shadowCard.color) : .clear,
            radius: theme.shadowCard.blur / 2, x: theme.shadowCard.x, y: theme.shadowCard.y
        )
        .opacity(block.isComplete ? DesignTokens.Opacity.completeHabit : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityIdentifier("compact.block.\(block.id)")
    }

    private var title: some View {
        HStack(spacing: 0) {
            if block.needsReview {
                Text(Copy.Compact.overduePrefix)
                    .font(.system(size: TextStyles.blockTitle.size, weight: .bold, design: .monospaced))
                    .foregroundStyle(theme.color(.stUnderfunded))
            }
            Text(block.title)
                .textStyle(TextStyles.blockTitle, color: block.kind == .logged ? .text2 : .text)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .frame(height: 14)
    }

    private var hasShadow: Bool {
        block.kind != .meeting && block.kind != .deadline
    }

    private var fill: Color {
        switch block.kind {
        case .meeting: theme.color(.surface2)
        case .deadline: .clear
        case .logged: theme.color(DerivedColor.loggedFill)
        default: theme.color(.surface)
        }
    }

    private var label: String {
        var parts = [block.title, block.meta]
        if let chip = block.goalChip { parts.append("\(Copy.Compact.goalChipTooltip) \(chip)") }
        if block.needsReview { parts.append("needs review") }
        parts.append(block.state.label)
        return parts.joined(separator: ", ")
    }
}

/// `border-left-style`: solid, double (meetings), dotted (habits), dashed (goals, deadlines).
struct BlockStripe: View {
    let style: StripeStyle
    let color: Color

    var body: some View {
        Canvas { context, size in
            let w = size.width
            switch style {
            case .solid:
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(color))
            case .double:
                let line = w / 3
                context.fill(Path(CGRect(x: 0, y: 0, width: line, height: size.height)), with: .color(color))
                context.fill(Path(CGRect(x: w - line, y: 0, width: line, height: size.height)), with: .color(color))
            case .dotted:
                var y: CGFloat = 1
                while y < size.height {
                    context.fill(Path(ellipseIn: CGRect(x: 0, y: y, width: w, height: w)), with: .color(color))
                    y += w * 2
                }
            case .dashed:
                var y: CGFloat = 0
                while y < size.height {
                    context.fill(Path(CGRect(x: 0, y: y, width: w, height: w * 2)), with: .color(color))
                    y += w * 3
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// `.goal-chip`: a goal block's bucket progress.
private struct GoalChip: View {
    @Environment(\.theme) private var theme
    let text: String
    let hex: String?

    var body: some View {
        Text(text)
            .textStyle(TextStyles.goalChip)
            .lineLimit(1)
            .fixedSize()
            .padding(.leading, 9)
            .padding(.trailing, 6)
            .background(theme.color(.surface3))
            .overlay(alignment: .leading) {
                BlockStripe(style: .dashed, color: theme.color(hex: hex)).frame(width: 3)
            }
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.hairline))
            .overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.hairline).strokeBorder(theme.color(.border), lineWidth: 1))
            .help(Copy.Compact.goalChipTooltip)
    }
}
