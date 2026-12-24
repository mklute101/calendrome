// Replaces the static and transient layers of components/WeekTimeline.tsx:
// the hour grid and lane hatch, the agent lane's boxes, the now-line, the
// slot highlight and the drag ghost. The ghost and the slot highlight are
// views of their own, so a pointer move redraws only them.

import SwiftUI
import CalendromeKit

extension View {
    /// Absolute placement inside a top-leading ZStack.
    func placed(_ rect: CGRect) -> some View {
        frame(width: rect.width, height: rect.height).offset(x: rect.minX, y: rect.minY)
    }
}

/// Where the scrolling body sits relative to Kit's grid coordinates: the
/// sticky header is above it, and a few points of air above 07:00 keep
/// the first hour label whole.
struct TimelineBodyGeometry: Hashable {
    static let topInset: CGFloat = 7

    let grid: TimelineGrid

    var size: CGSize {
        CGSize(width: grid.width, height: Self.topInset + TimelineGeometry.timelineHeight)
    }

    /// Kit's grid rect in the body's coordinates.
    func rect(_ gridRect: CGRect) -> CGRect {
        gridRect.offsetBy(dx: 0, dy: Self.topInset - grid.bodyTop)
    }

    /// A body point in grid coordinates.
    func gridPoint(_ bodyPoint: CGPoint) -> CGPoint {
        CGPoint(x: bodyPoint.x, y: bodyPoint.y - Self.topInset + grid.bodyTop)
    }

    /// The grid's frame (origin at the gutter's top-left, header
    /// included) given the body's frame in some space.
    func gridFrame(bodyFrame: CGRect) -> CGRect {
        CGRect(
            x: bodyFrame.minX, y: bodyFrame.minY + Self.topInset - grid.bodyTop,
            width: grid.width, height: grid.height
        )
    }
}

/// `.timeline-hours`, `.timeline-body`, `.timeline-hour-line`: everything
/// that does not change with the data.
struct TimelineBackdrop: View {
    @Environment(\.theme) private var theme
    let geometry: TimelineBodyGeometry
    let todayIndex: Int?
    let hourLabels: [TimelineHourLabel]

    var body: some View {
        let grid = geometry.grid
        let theme = theme
        Canvas { context, size in
            let top = TimelineBodyGeometry.topInset
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(theme.color(.surface2)))
            if let todayIndex {
                let column = CGRect(x: grid.dayX(todayIndex), y: 0, width: grid.columnWidth, height: size.height)
                context.fill(Path(column), with: .color(theme.color(DerivedColor.todayBody)))
            }
            // Hour lines.
            for label in hourLabels {
                let line = CGRect(x: grid.gutterWidth, y: top + label.top, width: size.width - grid.gutterWidth, height: 1)
                context.fill(Path(line), with: .color(theme.color(.borderSoft)))
            }
            // Column edges.
            for day in 0..<6 {
                let edge = CGRect(x: grid.dayX(day + 1) - 1, y: 0, width: 1, height: size.height)
                context.fill(Path(edge), with: .color(theme.color(.borderSoft)))
            }
            // The gutter and its labels.
            context.fill(
                Path(CGRect(x: 0, y: 0, width: grid.gutterWidth, height: size.height)), with: .color(theme.color(.surface))
            )
            context.fill(
                Path(CGRect(x: grid.gutterWidth - 1, y: 0, width: 1, height: size.height)), with: .color(theme.color(.border))
            )
            for label in hourLabels {
                let text = Text(label.text)
                    .font(theme.font(TextStyles.hourLabel))
                    .foregroundStyle(theme.color(TextStyles.hourLabel.color))
                context.draw(
                    text,
                    at: CGPoint(
                        x: grid.gutterWidth - TimelineMetrics.hourLabelPaddingRight,
                        y: top + label.top + TimelineMetrics.hourLabelShiftY
                    ),
                    anchor: .topTrailing
                )
            }
        }
        .frame(width: geometry.size.width, height: geometry.size.height)
        .accessibilityHidden(true)
    }
}

/// `.agent-run`: one read-only box of the agent lane.
struct AgentRunView: View {
    @Environment(\.theme) private var theme
    @Environment(AppStore.self) private var store
    let box: TimelineAgentLane.Box
    let frame: CGRect

    var body: some View {
        let label = TimelineAgentLane.label(box.item, zone: store.zone)
        let shape = RoundedRectangle(cornerRadius: TimelineMetrics.radius)
        let style = Style(box.item.state)
        VStack(spacing: 2) {
            Text(box.glyph)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(theme.color(style.glyph))
            if box.showsFeedsArrow {
                Text(Copy.Timeline.feedsArrow)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(theme.color(.link))
            }
        }
        .frame(height: box.chip == nil ? nil : frame.height)
        .padding(.top, box.chip == nil ? 2 : 0)
        .frame(width: frame.width, height: frame.height, alignment: .top)
        .background(style.fill.map { theme.color($0) } ?? .clear)
        .overlay(alignment: .bottom) {
            if box.item.state == .running { AgentCrawl().frame(height: 3) }
        }
        .overlay(alignment: .leading) {
            if style.heavyEdge { theme.color(style.border).frame(width: 3) }
        }
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(
                theme.color(style.border), style: StrokeStyle(lineWidth: 1, dash: style.dashed ? [3, 2] : [])
            )
        )
        .help(label)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isImage)
        .accessibilityIdentifier("agent.\(box.item.key)")
        .placed(frame)
    }

    /// styles.css `.agent-run.<state>`.
    struct Style {
        var border: ColorToken = .stNeutral
        var fill: ColorToken? = .surface
        var glyph: ColorToken = .text
        var dashed = false
        var heavyEdge = false

        init(_ state: AgentLaneState) {
            switch state {
            case .queued:
                fill = nil
                glyph = .textMuted
                dashed = true
            case .running:
                border = .accent
                fill = .accentSoft
                glyph = .accent
            case .review:
                border = .stUnderfunded
                glyph = .stUnderfunded
                heavyEdge = true
            case .reviewed:
                border = .border
                fill = .surface2
                glyph = .stDone
            case .failed:
                border = .stOverspent
                glyph = .stOverspent
                heavyEdge = true
            case .unknown:
                break
            }
        }
    }
}

/// `.agent-run.running::after`: the crawling dashes under a running box.
/// Still under Reduce Motion, as the stylesheet's media query has it.
struct AgentCrawl: View {
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: CGFloat = 0

    var body: some View {
        let color = theme.color(.accent)
        Canvas { context, size in
            var x = phase - 10
            while x < size.width {
                context.fill(Path(CGRect(x: x, y: 0, width: 6, height: size.height)), with: .color(color))
                x += 10
            }
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 0.55).repeatForever(autoreverses: false)) { phase = 10 }
        }
        .accessibilityHidden(true)
    }
}

/// `.now-line` and its dot.
struct NowLineView: View {
    @Environment(\.theme) private var theme
    let frame: CGRect

    var body: some View {
        theme.color(.now)
            .overlay(alignment: .topLeading) {
                Circle()
                    .fill(theme.color(.now))
                    .frame(width: TimelineMetrics.nowDotSize, height: TimelineMetrics.nowDotSize)
                    .offset(x: TimelineMetrics.nowDotOffset.x, y: TimelineMetrics.nowDotOffset.y)
            }
            .placed(frame)
            .zIndex(TimelineMetrics.zNowLine)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// `.slot-highlight` (#177): the picker's target slot, at the highlighted
/// row's length; one snap cell until a row is highlighted.
struct SlotHighlightLayer: View {
    @Environment(\.theme) private var theme
    @Environment(PlacePickerPresentation.self) private var picker
    let geometry: TimelineBodyGeometry

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let slot = slot {
                let shape = RoundedRectangle(cornerRadius: TimelineMetrics.radius)
                shape
                    .fill(theme.color(DerivedColor.slotHighlightFill))
                    .overlay(
                        shape.strokeBorder(
                            theme.color(.accent),
                            style: StrokeStyle(lineWidth: TimelineMetrics.slotBorderWidth, dash: [4, 3])
                        )
                    )
                    .placed(geometry.rect(geometry.grid.frame(of: slot)))
                    .accessibilityIdentifier("timeline.slotHighlight")
            }
        }
        .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var slot: TimelineSlotHighlight? {
        if let preview = picker.slotHighlight { return preview }
        return picker.anchor.map {
            TimelineSlotHighlight(
                dayIndex: $0.dayIndex, startMinutes: $0.startMinutes, durationMinutes: TimelineGeometry.snapMinutes
            )
        }
    }
}

/// `.drag-ghost`: the snapped preview of a drag. The only layer that
/// reads the coordinator's ghost.
struct DragGhostLayer: View {
    @Environment(\.theme) private var theme
    @Environment(PlacementDragCoordinator.self) private var drag
    let geometry: TimelineBodyGeometry
    let interaction: TimelineInteraction

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let ghost = drag.ghost.flatMap(TimelineGhostBlock.init) {
                let frame = geometry.rect(geometry.grid.frame(of: ghost))
                let shape = RoundedRectangle(cornerRadius: TimelineMetrics.radius)
                BlockBodyView(
                    reviewMark: nil, title: ghost.title, titleColor: nil,
                    meta: ghost.meta, metaColor: nil, metaBold: false, projectColor: nil, chip: nil,
                    // Kit's height budget, title on one line: the time readout is the point.
                    content: TimelineBlockContent(height: frame.height, title: "")
                )
                .padding(.top, TimelineMetrics.blockPadding.top)
                .padding(.leading, TimelineMetrics.stripeWidth + TimelineMetrics.blockPadding.left)
                .padding(.trailing, TimelineMetrics.blockPadding.right)
                .frame(width: frame.width, height: frame.height, alignment: .topLeading)
                .background(theme.color(DerivedColor.dragGhostFill))
                .overlay(alignment: .leading) { theme.color(.accent).frame(width: TimelineMetrics.stripeWidth) }
                .clipShape(shape)
                .overlay(shape.strokeBorder(theme.color(.accent), style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
                .background { shape.fill(theme.color(.surface)).themeShadow(theme.shadowPop) }
                .opacity(TimelineMetrics.ghostOpacity)
                .placed(frame)
                .accessibilityIdentifier("drag.ghost")
            }
        }
        .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
        .allowsHitTesting(false)
        .onChange(of: drag.isDragging) { _, dragging in interaction.draggingChanged(dragging) }
    }
}
