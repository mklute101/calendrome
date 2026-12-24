// Replaces the shared classes of styles.css the panels draw with:
// .nav-btn, .seg, .task-action, .count-badge, .rail-bar, .pdot and the
// card with its state stripe.

import SwiftUI
import CalendromeKit

/// `.nav-btn`: the bordered text button of the plan bar and the panels.
struct PanelButtonStyle: ButtonStyle {
    var active = false
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        Chrome(configuration: configuration, active: active, compact: compact)
    }

    private struct Chrome: View {
        @Environment(\.theme) private var theme
        @Environment(\.isEnabled) private var isEnabled
        let configuration: ButtonStyleConfiguration
        let active: Bool
        let compact: Bool
        @State private var hovering = false

        var body: some View {
            let lit = active || hovering || configuration.isPressed
            configuration.label
                .font(theme.font(compact ? TextStyles.taskAction : TextStyles.button))
                .foregroundStyle(theme.color(lit ? .text : .text2))
                .padding(compact ? EdgeInsets(top: 2, leading: 6, bottom: 2, trailing: 6) : EdgeInsets(DesignTokens.Spacing.buttonPadding))
                .background(theme.color(active ? .accentSoft : (configuration.isPressed ? .surface3 : .surface)))
                .clipShape(RoundedRectangle(cornerRadius: compact ? DesignTokens.Radius.radius : DesignTokens.Radius.control))
                .overlay(
                    RoundedRectangle(cornerRadius: compact ? DesignTokens.Radius.radius : DesignTokens.Radius.control)
                        .strokeBorder(theme.color(active ? .accent : (hovering ? .textMuted : .border)), lineWidth: 1)
                )
                .opacity(isEnabled ? 1 : 0.5)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

/// One segment of a `.seg` group.
struct PillSegment<ID: Hashable>: Identifiable {
    var id: ID
    var label: String
    var tooltip: String?
    var isActive: Bool
    var isDisabled = false
}

/// `.seg`: joined buttons, the active one in the accent. Each segment
/// keeps its own tooltip, which a segmented Picker cannot.
struct SegmentedPills<ID: Hashable>: View {
    @Environment(\.theme) private var theme
    let label: String
    let name: String
    let segments: [PillSegment<ID>]
    /// A finished week's switch reads quieter.
    var muted = false
    let select: (ID) -> Void
    @State private var hovered: ID?

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(segments.enumerated()), id: \.element.id) { index, segment in
                Button { select(segment.id) } label: {
                    Text(segment.label)
                        .font(theme.font(TextStyles.button))
                        .foregroundStyle(theme.color(segment.isActive || hovered == segment.id ? .text : (muted ? .textMuted : .text2)))
                        .padding(EdgeInsets(DesignTokens.Spacing.buttonPadding))
                        .background(theme.color(segment.isActive ? .accentSoft : .surface))
                        .overlay {
                            // `.nav-btn.active`: the accent outline.
                            if segment.isActive { Rectangle().strokeBorder(theme.color(.accent), lineWidth: 1) }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(segment.isDisabled)
                .opacity(segment.isDisabled ? 0.5 : 1)
                .onHover { hovered = $0 ? segment.id : (hovered == segment.id ? nil : hovered) }
                .help(segment.tooltip ?? "")
                .accessibilityLabel(segment.label)
                .accessibilityAddTraits(segment.isActive ? [.isSelected] : [])
                .accessibilityIdentifier("\(name).\(segment.id)")
                if index < segments.count - 1 {
                    theme.color(.border).frame(width: 1)
                }
            }
        }
        .fixedSize()
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
        .overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.control).strokeBorder(theme.color(.border), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(name)
    }
}

/// `.count-badge`
struct CountBadge: View {
    @Environment(\.theme) private var theme
    let count: Int

    var body: some View {
        Text("\(count)")
            .textStyle(TextStyles.countBadge)
            .padding(.horizontal, 6)
            .background(theme.color(.surface))
            .clipShape(Capsule())
            .overlay(Capsule().strokeBorder(theme.color(.border), lineWidth: 1))
            .accessibilityHidden(true)
    }
}

/// `.task-group-head`: an uppercase heading and its count.
struct GroupHeading: View {
    let title: String
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            Text(title).textStyle(TextStyles.groupHead)
            CountBadge(count: count)
            Spacer(minLength: 0)
        }
        .padding(.bottom, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(count)")
        .accessibilityAddTraits(.isHeader)
    }
}

/// The 3pt stripe down a card's leading edge: solid for a task, dashed
/// for a goal, dotted for a habit (`::before` of the three row classes).
struct CardStripe: View {
    let color: Color
    let style: StripeStyle

    var body: some View {
        switch style {
        case .dashed:
            Line().stroke(color, style: StrokeStyle(lineWidth: 3, dash: [5, 3])).frame(width: 3)
        case .dotted:
            Line().stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [0.1, 5.5])).frame(width: 3)
        default:
            RoundedRectangle(cornerRadius: DesignTokens.Radius.hairline).fill(color).frame(width: 3)
        }
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.midX, y: rect.minY + 1.5))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - 1.5))
            return path
        }
    }
}

/// `.task-row` / `.goal-item` / `.habit-item`: the bordered card with its stripe.
struct PanelCard: ViewModifier {
    @Environment(\.theme) private var theme
    let color: Color
    var stripe: StripeStyle = .solid
    var border: Color?
    var selected = false
    var padding = EdgeInsets(DesignTokens.Spacing.taskRowPadding)

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.color(.surface))
            .overlay(alignment: .leading) {
                CardStripe(color: color, style: stripe)
                    .padding(.vertical, 10)
                    .padding(.leading, 5)
            }
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                    .strokeBorder(selected ? theme.color(.accent) : (border ?? theme.color(.border)), lineWidth: selected ? 1.5 : 1)
            )
            .themeShadow(theme.shadowCard)
    }
}

extension View {
    func panelCard(color: Color, stripe: StripeStyle = .solid, border: Color? = nil, selected: Bool = false) -> some View {
        modifier(PanelCard(color: color, stripe: stripe, border: border, selected: selected))
    }
}

/// `.rail-bar`: confirmed solid, scheduled hatched, overage in red, a
/// notch at the cap line. Widths are `BudgetCardModel`'s percentages.
struct BudgetBar: View {
    @Environment(\.theme) private var theme
    let card: BudgetCardModel
    let state: EnvState

    var body: some View {
        // `.rail-seg` falls back to on-track when the row has no state colour.
        let base = theme.color(state == .neutral ? EnvState.onTrack : state)
        let over = theme.color(.stOverspent)
        Canvas { context, size in
            var x = 0.0
            func segment(_ percent: Double, _ color: Color, hatched: Bool) {
                let width = size.width * percent / 100
                guard width > 0 else { return }
                let rect = CGRect(x: x, y: 0, width: width, height: size.height)
                if hatched {
                    context.fill(Path(rect), with: .color(color.opacity(0.3)))
                    var stripes = context
                    stripes.clip(to: Path(rect))
                    var offset = x - size.height
                    while offset < x + width + size.height {
                        var line = Path()
                        line.move(to: CGPoint(x: offset, y: size.height))
                        line.addLine(to: CGPoint(x: offset + size.height, y: 0))
                        stripes.stroke(line, with: .color(color), lineWidth: 2.2)
                        offset += 6
                    }
                } else {
                    context.fill(Path(rect), with: .color(color))
                }
                x += width
            }
            segment(card.widths.confirmedIn, base, hatched: false)
            segment(card.widths.confirmedOver, over, hatched: false)
            segment(card.widths.schedIn, base, hatched: true)
            segment(card.widths.schedOver, over, hatched: true)
            if let mark = card.markAt {
                let rect = CGRect(x: size.width * mark / 100 - 1, y: 0, width: 2, height: size.height)
                context.fill(Path(rect), with: .color(theme.color(.surface)))
            }
        }
        .frame(height: DesignTokens.Geometry.thinBarHeight)
        .background(theme.color(.surface3))
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.hairline))
        .animation(.easeOut(duration: DesignTokens.Motion.barWidth), value: card)
        .accessibilityElement()
        .accessibilityLabel(card.label)
    }
}

/// `.goal-bar`: one fill, 0...1.
struct ProgressBar: View {
    @Environment(\.theme) private var theme
    let fraction: Double
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            color.frame(width: proxy.size.width * max(0, min(1, fraction)))
        }
        .frame(height: DesignTokens.Geometry.thinBarHeight)
        .background(theme.color(.surface3))
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.hairline))
        .animation(.easeOut(duration: DesignTokens.Motion.barWidth), value: fraction)
        .accessibilityHidden(true)
    }
}

/// `.habit-meter`: the dots and the exact fraction.
struct HabitMeterView: View {
    @Environment(\.theme) private var theme
    let meter: HabitMeter
    var color: Color?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(meter.dotString)
                .font(theme.font(TextStyles.habitDots))
                .tracking(2)
                .foregroundStyle(color ?? theme.color(TextStyles.habitDots.color))
            Text(meter.fraction).textStyle(TextStyles.habitFraction).monospacedDigit()
        }
        .fixedSize()
        .help(meter.tooltip)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(meter.tooltip)
    }
}

/// `.empty`
struct EmptyLine: View {
    let text: String
    var body: some View {
        Text(text)
            .textStyle(TextStyles.empty)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
            .padding(.horizontal, 12)
    }
}

/// `.task-grip`: the cue that a row drags onto the timeline.
struct GripGlyph: View {
    let tooltip: String
    var body: some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 9, weight: .semibold))
            .textStyle(TextStyles.taskDuration)
            .help(tooltip)
            .accessibilityHidden(true)
    }
}
