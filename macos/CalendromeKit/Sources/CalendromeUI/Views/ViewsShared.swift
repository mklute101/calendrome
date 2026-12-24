// No React source: the pieces the secondary views share. Each mirrors a
// rule of styles.css / insights.css (named on the type).

import SwiftUI
import CalendromeKit

/// `repeating-linear-gradient(45deg, c 0 w, gap w 2w)`: the hatched
/// (scheduled) fill of `.ins-seg.sched`, `.lg-hatch`, `.ins-spark-sched`.
struct HatchFill: View {
    let color: Color
    let gap: Color
    var stripe: CGFloat = 3

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(gap))
            // Stripes run bottom-left to top-right, one period every 2 * stripe along x + y.
            let period = stripe * 2 * 2.0.squareRoot()
            var path = Path()
            var offset = -size.height
            while offset < size.width + size.height {
                path.move(to: CGPoint(x: offset, y: size.height))
                path.addLine(to: CGPoint(x: offset + size.height, y: 0))
                path.addLine(to: CGPoint(x: offset + size.height + period / 2, y: 0))
                path.addLine(to: CGPoint(x: offset + period / 2, y: size.height))
                path.closeSubpath()
                offset += period
            }
            context.fill(path, with: .color(color))
        }
        .accessibilityHidden(true)
    }
}

/// `.pdot`: the project dot.
struct ProjectDot: View {
    @Environment(\.theme) private var theme
    let hex: String?
    var size: CGFloat = DesignTokens.Geometry.projectDot

    var body: some View {
        Circle()
            .fill(theme.color(hex: hex))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// `.env-type`, `.ins-kind`: a small outlined label.
struct KindChip: View {
    @Environment(\.theme) private var theme
    let text: String
    var style: TextStyleToken = TextStyles.insightsKind

    var body: some View {
        Text(text)
            .textStyle(style)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6)
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.chip)
                    .strokeBorder(theme.color(.border), lineWidth: 1)
            )
    }
}

extension View {
    /// A card: `background: surface; border: 1px solid border; border-radius: radius-lg`.
    func cardSurface(border: Color? = nil, radius: CGFloat = DesignTokens.Radius.radiusLarge) -> some View {
        modifier(CardSurface(border: border, radius: radius))
    }

    /// `.num`: mono digits that do not jitter.
    func numeric() -> some View {
        monospacedDigit()
    }
}

private struct CardSurface: ViewModifier {
    @Environment(\.theme) private var theme
    let border: Color?
    let radius: CGFloat

    func body(content: Content) -> some View {
        content
            .background(theme.color(.surface))
            .clipShape(RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(border ?? theme.color(.border), lineWidth: 1))
    }
}

/// A hairline between rows: `border-bottom: 1px solid border-soft`.
struct RowRule: View {
    @Environment(\.theme) private var theme
    var token: ColorToken = .borderSoft

    var body: some View {
        theme.color(token).frame(height: 1)
    }
}

/// `.empty`
struct EmptyLine: View {
    let text: String
    var padding: CGFloat = 20

    var body: some View {
        Text(text)
            .textStyle(TextStyles.empty)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, padding)
            .padding(.horizontal, 12)
    }
}

/// What a page shows before its payload arrives, or when it cannot.
struct PageStatus: View {
    let error: String?

    var body: some View {
        Group {
            if let error {
                ContentUnavailableView {
                    Label("Could not load", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(Copy.TopBar.error(error))
                }
                .accessibilityIdentifier("page.error")
            } else {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Loading")
                    .accessibilityIdentifier("page.loading")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: Hover tips

/// A tooltip that is part of the view tree (so a snapshot can show it),
/// drawn once at the page root from the hovered mark's bounds.
struct HoverTip {
    var text: String
    var anchor: Anchor<CGRect>
}

struct HoverTipKey: PreferenceKey {
    static let defaultValue: HoverTip? = nil

    static func reduce(value: inout HoverTip?, nextValue: () -> HoverTip?) {
        value = value ?? nextValue()
    }
}

private struct HoverTipSource: ViewModifier {
    @Environment(AppContext.self) private var context
    let id: String
    let text: String

    func body(content: Content) -> some View {
        let state = ViewsState.of(context)
        content
            .onHover { inside in
                if inside {
                    state.hoveredTip = id
                } else if state.hoveredTip == id {
                    state.hoveredTip = nil
                }
            }
            .anchorPreference(key: HoverTipKey.self, value: .bounds) { anchor in
                state.hoveredTip == id ? HoverTip(text: text, anchor: anchor) : nil
            }
    }
}

private struct HoverTipHost: ViewModifier {
    @Environment(\.theme) private var theme
    /// The tip's own size, measured, so it can be clamped inside the page.
    @State private var size = CGSize.zero

    func body(content: Content) -> some View {
        content.overlayPreferenceValue(HoverTipKey.self) { tip in
            GeometryReader { proxy in
                if let tip {
                    let rect = proxy[tip.anchor]
                    let half = size.width / 2
                    let x = min(max(4 + half, rect.midX), max(4 + half, proxy.size.width - 4 - half))
                    // Above the mark; below it when there is no room.
                    let above = rect.minY - size.height - 6 >= 0
                    let y = above ? rect.minY - 6 - size.height / 2 : rect.maxY + 6 + size.height / 2
                    Text(tip.text)
                        .textStyle(TextStyles.insightsFigures, color: .text)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(theme.color(.surface), in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
                        .overlay(
                            RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                                .strokeBorder(theme.color(.border), lineWidth: 1)
                        )
                        .compositingGroup()
                        .themeShadow(theme.shadowPop)
                        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                        .position(x: x, y: y)
                        .opacity(size == .zero ? 0 : 1)
                        .accessibilityIdentifier("hovertip")
                }
            }
            .allowsHitTesting(false)
        }
    }
}

extension View {
    /// Shows `text` over this view while the pointer is on it.
    func hoverTip(_ id: String, _ text: String) -> some View {
        modifier(HoverTipSource(id: id, text: text))
    }

    /// Draws the hovered tip of anything below. Apply once, at the page root.
    func hoverTipHost() -> some View {
        modifier(HoverTipHost())
    }
}
