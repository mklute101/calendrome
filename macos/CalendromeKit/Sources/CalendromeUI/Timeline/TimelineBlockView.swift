// Replaces the block markup of components/WeekTimeline.tsx (BlockBody,
// .timeline-block, .block-actions, .resize-handle) and its CSS.

import SwiftUI
import CalendromeKit

/// The left state stripe: `border-left` in solid, dashed, dotted or double.
struct BlockStripe: View {
    let style: StripeStyle
    let width: CGFloat
    let color: Color

    var body: some View {
        Canvas { context, size in
            let mid = width / 2
            var line = Path()
            line.move(to: CGPoint(x: mid, y: 0))
            line.addLine(to: CGPoint(x: mid, y: size.height))
            switch style {
            case .solid:
                context.fill(Path(CGRect(x: 0, y: 0, width: width, height: size.height)), with: .color(color))
            case .dashed:
                context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: width, dash: [width * 2, width]))
            case .dotted:
                var dots = Path()
                dots.move(to: CGPoint(x: mid, y: mid))
                dots.addLine(to: CGPoint(x: mid, y: size.height))
                context.stroke(
                    dots, with: .color(color),
                    style: StrokeStyle(lineWidth: width, lineCap: .round, dash: [0.01, width * 2])
                )
            case .double:
                let rule = width / 3
                for x in [rule / 2, width - rule / 2] {
                    var path = Path()
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: size.height))
                    context.stroke(path, with: .color(color), lineWidth: rule)
                }
            }
        }
        .frame(width: width)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Title, meta line and goal chip, budgeted by `TimelineBlockContent`.
struct BlockBodyView: View {
    @Environment(\.theme) private var theme
    let reviewMark: String?
    let title: String
    let titleColor: ColorToken?
    let meta: String
    let metaColor: ColorToken?
    let metaBold: Bool
    let projectColor: String?
    let chip: String?
    let content: TimelineBlockContent
    /// The block's drawn width; nil is "wide enough".
    var width: CGFloat?

    var body: some View {
        let titleLines = width.map(content.titleLines(forWidth:)) ?? content.titleLines
        VStack(alignment: .leading, spacing: 0) {
            titleText
                .lineLimit(titleLines)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: TimelineMetrics.blockLineHeight * CGFloat(titleLines), alignment: .topLeading)
            if content.meta {
                HStack(spacing: TimelineMetrics.metaGap) {
                    if let projectColor {
                        Circle()
                            .fill(theme.color(hex: projectColor))
                            .frame(width: TimelineMetrics.projectDotSize, height: TimelineMetrics.projectDotSize)
                    }
                    Text(meta)
                        .textStyle(TextStyles.blockMeta, color: metaColor)
                        .fontWeight(metaBold ? .semibold : nil)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(height: TimelineMetrics.blockLineHeight)
            }
            if content.chip, let chip {
                Text(chip)
                    .textStyle(TextStyles.goalChip)
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .frame(height: TimelineMetrics.blockLineHeight)
                    .background(theme.color(.surface3), in: RoundedRectangle(cornerRadius: DesignTokens.Radius.chip))
                    .overlay(
                        RoundedRectangle(cornerRadius: DesignTokens.Radius.chip).strokeBorder(theme.color(.border), lineWidth: 1)
                    )
                    .padding(.top, 2)
                    .help(Copy.Compact.goalChipTooltip)
            }
        }
    }

    private var titleText: some View {
        let mark = Text(reviewMark ?? "")
            .font(.system(size: TextStyles.blockTitle.size, weight: .bold, design: .monospaced))
            .foregroundStyle(theme.color(.stUnderfunded))
        return Text("\(mark)\(Text(title))").textStyle(TextStyles.blockTitle, color: titleColor)
    }
}

/// One block of the grid: draws `TimelineBlock`, starts its drags, shows
/// its hover buttons and its context menu.
struct TimelineBlockView: View {
    @Environment(\.theme) private var theme
    @Environment(PlacementDragCoordinator.self) private var drag
    @Environment(AppStore.self) private var store

    let block: TimelineBlock
    /// In the scrolling body's coordinates.
    let frame: CGRect
    /// The block's top edge in grid coordinates, for the grab offset.
    let gridTop: CGFloat
    let interaction: TimelineInteraction

    @State private var pointerInside = false
    @State private var gestureActive = false

    private var isSelected: Bool { interaction.selectedID == block.id }
    private var isHovered: Bool {
        (pointerInside || interaction.forcedHoverID == block.id) && !block.isDragOrigin
    }
    private var isInteractive: Bool { block.isDraggable || !block.actions.isEmpty }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: TimelineMetrics.radius) }

    var body: some View {
        let stateColor = theme.color(block.state)
        BlockBodyView(
            reviewMark: block.reviewMark, title: block.titleText,
            titleColor: block.kind == .logged ? .text2 : nil,
            meta: block.meta, metaColor: metaColor, metaBold: block.fed != nil,
            projectColor: block.projectColor, chip: block.chip, content: block.content, width: frame.width
        )
        .padding(.top, TimelineMetrics.blockPadding.top)
        .padding(.leading, block.stripeWidth + TimelineMetrics.blockPadding.left)
        .padding(.trailing, TimelineMetrics.blockPadding.right)
        .frame(width: frame.width, height: frame.height, alignment: .topLeading)
        .background(fill)
        .overlay(alignment: .leading) {
            BlockStripe(style: block.stripe, width: block.stripeWidth, color: stateColor)
        }
        .clipShape(shape)
        .overlay { rings(stateColor) }
        .background {
            if block.kind != .meeting {
                shape.fill(fill).themeShadow(theme.shadowCard)
            }
        }
        .contentShape(shape)
        .gesture(bodyGesture)
        // A block removed mid-drag never gets `onEnded` (see
        // PlacementDragSourceModifier): end the session here.
        .onDisappear {
            guard gestureActive else { return }
            gestureActive = false
            drag.cancel()
        }
        .overlay(alignment: .bottom) { resizeHandle(stateColor) }
        .overlay(alignment: .topTrailing) { actionButtons }
        .opacity(block.opacity)
        .onHover { pointerInside = $0 }
        .pointerStyle(block.isDraggable ? (gestureActive ? .grabActive : .grabIdle) : .default)
        .contextMenu { fullMenu }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityActions { accessibilityActions }
        .accessibilityIdentifier("block.\(block.id)")
        .frame(width: frame.width, height: frame.height)
        .offset(x: frame.minX, y: frame.minY)
        .zIndex(isHovered || isSelected ? TimelineMetrics.zHoveredBlock : TimelineMetrics.zBlock)
    }

    // MARK: Drawing

    private var fill: Color {
        switch block.kind {
        case .meeting: theme.color(.surface2)
        case .logged: theme.color(DerivedColor.loggedFill)
        case .habit, .placement: theme.color(.surface)
        }
    }

    private var metaColor: ColorToken? {
        switch block.fed?.tone {
        case .done: .link
        case .waiting: .textMuted
        case .failed: .stOverspent
        case nil: nil
        }
    }

    @ViewBuilder private func rings(_ stateColor: Color) -> some View {
        if block.fed != nil {
            shape.strokeBorder(theme.color(ColorMix(.link, 0.45)), lineWidth: 1)
        }
        if block.needsReview {
            shape.strokeBorder(theme.color(DerivedColor.overdueRing), lineWidth: 1)
        }
        if isSelected {
            shape.inset(by: -1.5).stroke(theme.color(.accent), lineWidth: 2)
        } else if isHovered, isInteractive {
            shape.inset(by: -0.5).stroke(theme.color(DerivedColor.blockHoverRing(block.state.colorToken)), lineWidth: 1)
        }
    }

    @ViewBuilder private func resizeHandle(_ stateColor: Color) -> some View {
        if block.isResizable {
            let height = min(TimelineMetrics.resizeHandleHeight, frame.height)
            Color.clear
                .frame(height: height)
                .overlay(alignment: .bottom) {
                    Capsule()
                        .fill(stateColor.opacity(0.6))
                        .frame(width: TimelineMetrics.resizeGripSize.width, height: TimelineMetrics.resizeGripSize.height)
                        .padding(.bottom, TimelineMetrics.resizeGripBottom)
                        .opacity(isHovered ? 1 : 0)
                }
                .contentShape(Rectangle())
                .pointerStyle(.frameResize(position: .bottom))
                .gesture(dragGesture(onHandle: true))
                .help(Copy.Timeline.resizeHelp)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder private var actionButtons: some View {
        if isHovered, !block.actions.isEmpty, !gestureActive {
            HStack(spacing: TimelineMetrics.actionGap) {
                ForEach(block.actions, id: \.self) { action in
                    Button { interaction.perform(action, on: block) } label: { Text(action.glyph) }
                        .buttonStyle(BlockActionButtonStyle())
                        .help(action.help)
                        .accessibilityLabel(action.help)
                        .accessibilityIdentifier("block.\(block.id).\(action.rawValue)")
                }
            }
            .padding(TimelineMetrics.actionInset)
        }
    }

    // MARK: Gestures

    private var bodyGesture: some Gesture {
        dragGesture(onHandle: false)
    }

    /// The seam's block drag: positions in the window's coordinate space,
    /// one coordinator session per press. A press that stays under the
    /// threshold is a click, which selects the block.
    private func dragGesture(onHandle: Bool) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: PlacementDragCoordinator.coordinateSpace)
            .onChanged { value in
                if !gestureActive {
                    gestureActive = true
                    if let source = TimelineDragSource.block(block, onResizeHandle: onHandle, meta: store.meta) {
                        drag.begin(source, at: value.startLocation, blockTop: gridTop)
                    }
                }
                drag.move(to: value.location)
            }
            .onEnded { value in
                guard gestureActive else { return }
                gestureActive = false
                guard drag.session != nil else {
                    // Not draggable (a click still selects), or Escape ended it.
                    if !block.isDraggable { interaction.select(block) }
                    return
                }
                drag.move(to: value.location)
                if drag.end() == .click { interaction.select(block) }
            }
    }

    // MARK: Menu and accessibility

    @ViewBuilder private var menu: some View {
        ForEach(block.actions, id: \.self) { action in
            Button(action.title) { interaction.perform(action, on: block) }
                .help(action.help)
        }
        if let title = block.removeTitle {
            Button(title, role: .destructive) { interaction.remove(block) }
        }
        if block.isDraggable {
            Divider()
            ForEach(TimelineNudge.allCases, id: \.self) { nudge in
                let plan = interaction.nudgePlan(nudge, for: block)
                Button(nudge.title) { interaction.run(plan) }
                    .disabled(plan == nil)
            }
        }
    }

    /// Every block hands itself to Claude, read-only ones included.
    @ViewBuilder private var fullMenu: some View {
        if isInteractive {
            menu
            Divider()
        }
        AskClaudeButton(ClaudeSubject(block))
    }

    private var accessibilityLabel: String {
        [block.displayTitle, block.meta, block.chip].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    @ViewBuilder private var accessibilityActions: some View {
        ForEach(block.actions, id: \.self) { action in
            Button(action.title) { interaction.perform(action, on: block) }
        }
        if let title = block.removeTitle {
            Button(title) { interaction.remove(block) }
        }
        if block.isDraggable {
            ForEach(TimelineNudge.allCases, id: \.self) { nudge in
                Button(nudge.title) { interaction.nudge(nudge, block: block) }
            }
        }
    }
}

/// `.block-action`: an 18pt square button on the block's top-right corner.
struct BlockActionButtonStyle: ButtonStyle {
    @Environment(\.theme) private var theme
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Radius.radius)
        configuration.label
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(theme.color(hovered || configuration.isPressed ? .text : .text2))
            .frame(width: TimelineMetrics.actionSize, height: TimelineMetrics.actionSize)
            .background(theme.color(configuration.isPressed ? .surface3 : .surface), in: shape)
            .overlay(shape.strokeBorder(theme.color(hovered ? .textMuted : .border), lineWidth: 1))
            .themeShadow(theme.shadowCard)
            .contentShape(shape)
            .onHover { hovered = $0 }
    }
}
