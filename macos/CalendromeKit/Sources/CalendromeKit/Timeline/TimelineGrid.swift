// The timeline's pixel constants (src/gui/app/styles.css and theme.css)
// and the frames WeekTimeline.tsx gets from CSS layout. Coordinates are
// "grid coordinates": origin at the top-left of the grid (the
// `.timeline-container` box), x right, y down. The hour gutter is the
// first column, the day header the first 34px of every day column.

import CoreGraphics
import Foundation

/// Every pixel constant, named for its CSS origin. See README.md. The ones
/// the panels share come from `DesignTokens`.
public enum TimelineMetrics {
    /// theme.css `--gutter-w`.
    public static let gutterWidth = CGFloat(DesignTokens.Geometry.gutterWidth)
    /// styles.css `.timeline-day-header { height }` and `.timeline-hours { padding-top }`.
    public static let dayHeaderHeight = CGFloat(DesignTokens.Geometry.dayHeaderHeight)
    /// theme.css `--agent-lane-w`.
    public static let agentLaneWidth = CGFloat(DesignTokens.Geometry.agentLaneWidth)
    /// styles.css `.timeline-block { left: 3px; right: 3px }`.
    public static let blockInsetX = CGFloat(DesignTokens.Geometry.blockInset)
    /// styles.css `.timeline-block { min-height }`.
    public static let blockMinHeight = CGFloat(DesignTokens.Geometry.blockMinHeight)
    /// styles.css `.timeline-block { border-left: 3px }`; a meeting's is 4px double.
    public static let stripeWidth = CGFloat(DesignTokens.Geometry.stripeWidth)
    public static let meetingStripeWidth = CGFloat(DesignTokens.Geometry.meetingStripeWidth)
    /// styles.css `.timeline-block { padding: 3px 6px 3px 7px }`.
    public static let blockPadding = (top: CGFloat(3), right: CGFloat(6), bottom: CGFloat(3), left: CGFloat(7))
    /// styles.css `.timeline-block { font-size: 11px; line-height: 14px }`.
    public static let blockFontSize = CGFloat(TextStyles.blockTitle.size)
    public static let blockLineHeight: CGFloat = 14
    /// styles.css `.timeline-block .meta { font-size: 9.5px; gap: 4px }`, `.pdot` 6px.
    public static let metaFontSize = CGFloat(TextStyles.blockMeta.size)
    public static let metaGap: CGFloat = 4
    public static let projectDotSize = CGFloat(DesignTokens.Geometry.projectDot)
    /// styles.css `.goal-chip { font-size: 9px; padding: 0 6px; margin-top: 2px; border-radius: 8px }`.
    public static let goalChipFontSize = CGFloat(TextStyles.goalChip.size)
    /// theme.css `--radius`, `--radius-lg` (the grid's own corners).
    public static let radius = CGFloat(DesignTokens.Radius.radius)
    public static let gridRadius = CGFloat(DesignTokens.Radius.radiusLarge)
    /// styles.css `.slot-highlight { left: 2px; right: 2px; border: 1.5px dashed }`.
    public static let slotInsetX: CGFloat = 2
    public static let slotBorderWidth: CGFloat = 1.5
    /// styles.css `.now-line { height: 1.5px }` and its 8px dot at left -4, top -3.
    public static let nowLineHeight: CGFloat = 1.5
    public static let nowDotSize: CGFloat = 8
    public static let nowDotOffset = CGPoint(x: -4, y: -3)
    /// styles.css `.resize-handle { height: 8px }`, grip 24 x 3, 2px from the bottom.
    public static let resizeHandleHeight: CGFloat = 8
    public static let resizeGripSize = CGSize(width: 24, height: 3)
    public static let resizeGripBottom: CGFloat = 2
    /// styles.css `.block-actions { top: 2px; right: 2px; gap: 2px }`, `.block-action` 18 x 18.
    public static let actionInset: CGFloat = 2
    public static let actionGap: CGFloat = 2
    public static let actionSize: CGFloat = 18
    /// styles.css `.agent-run { left: 3px; right: 3px; min-height: 18px; font-size: 10px; line-height: 12px }`.
    public static let agentRunInsetX: CGFloat = 3
    public static let agentRunMinHeight: CGFloat = 18
    /// styles.css `.timeline-hour-label { font-size: 10px; padding-right: 7px; translateY(-6px) }`.
    public static let hourLabelFontSize = CGFloat(TextStyles.hourLabel.size)
    public static let hourLabelPaddingRight: CGFloat = 7
    public static let hourLabelShiftY: CGFloat = -6
    /// styles.css `.timeline-day-header { padding: 0 8px; font-size: 10.5px }`.
    public static let dayHeaderPaddingX: CGFloat = 8
    public static let dayHeaderFontSize = CGFloat(TextStyles.timelineDayHeader.size)
    /// styles.css `.floating-tasks { margin-bottom: 8px; gap: 6px }`, `.block { max-width: 220px }`.
    public static let deadlineGap: CGFloat = 6
    public static let deadlineMaxWidth: CGFloat = 220
    public static let deadlineMarginBottom: CGFloat = 8
    /// styles.css opacities: `.drag-origin`, `.drag-ghost`, `.habit.complete`.
    public static let dragOriginOpacity = DesignTokens.Opacity.dragOrigin
    public static let ghostOpacity = DesignTokens.Opacity.dragGhost
    public static let completeHabitOpacity = DesignTokens.Opacity.completeHabit
    /// styles.css z-index: slot 1, lane 1, block 2, hovered block 4, now-line 10, ghost 15.
    public static let zSlot = 1.0, zLane = 1.0, zBlock = 2.0, zHoveredBlock = 4.0, zNowLine = 10.0, zGhost = 15.0
    /// useTimelineDrag.ts `THRESHOLD_PX`: movement under this stays a click.
    public static let dragThreshold: CGFloat = 4
    /// useTimelineDrag.ts: a pointer more than this far above the body is not a drop.
    public static let dropSlackAbove: CGFloat = 20
}

/// The grid's measured size. Everything else follows from it.
public struct TimelineGrid: Sendable, Hashable {
    /// Full width: gutter plus seven equal day columns.
    public var width: CGFloat
    public var gutterWidth: CGFloat
    public var headerHeight: CGFloat
    /// True when the week has agent work: blocks give up the lane's width.
    public var showsAgentLane: Bool

    public init(
        width: CGFloat,
        showsAgentLane: Bool = false,
        gutterWidth: CGFloat = TimelineMetrics.gutterWidth,
        headerHeight: CGFloat = TimelineMetrics.dayHeaderHeight
    ) {
        self.width = width
        self.showsAgentLane = showsAgentLane
        self.gutterWidth = gutterWidth
        self.headerHeight = headerHeight
    }

    /// `(gridRect.width - gutter) / 7`, as useTimelineDrag.ts measures it.
    public var columnWidth: CGFloat { (width - gutterWidth) / 7 }
    /// y of the timeline body's top edge (hour 7:00).
    public var bodyTop: CGFloat { headerHeight }
    public var height: CGFloat { headerHeight + TimelineGeometry.timelineHeight }
    public var size: CGSize { CGSize(width: width, height: height) }

    // MARK: Frames

    public func dayX(_ dayIndex: Int) -> CGFloat { gutterWidth + CGFloat(dayIndex) * columnWidth }

    public func headerFrame(day dayIndex: Int) -> CGRect {
        CGRect(x: dayX(dayIndex), y: 0, width: columnWidth, height: headerHeight)
    }

    public func bodyFrame(day dayIndex: Int) -> CGRect {
        CGRect(x: dayX(dayIndex), y: bodyTop, width: columnWidth, height: TimelineGeometry.timelineHeight)
    }

    /// Right inset of a block: 3px, or the lane plus 3px.
    var blockRightInset: CGFloat {
        showsAgentLane ? TimelineMetrics.agentLaneWidth + TimelineMetrics.blockInsetX : TimelineMetrics.blockInsetX
    }

    /// A block's frame from its top and rendered height (body-relative px).
    /// The SPA does no column packing: concurrent blocks share the full
    /// width and stack in paint order.
    public func blockFrame(day dayIndex: Int, top: CGFloat, height: CGFloat) -> CGRect {
        CGRect(
            x: dayX(dayIndex) + TimelineMetrics.blockInsetX,
            y: bodyTop + top,
            width: max(0, columnWidth - TimelineMetrics.blockInsetX - blockRightInset),
            height: height
        )
    }

    public func frame(of block: TimelineBlock) -> CGRect {
        blockFrame(day: block.dayIndex, top: block.top, height: block.height)
    }

    public func frame(of ghost: TimelineGhostBlock) -> CGRect {
        blockFrame(day: ghost.dayIndex, top: ghost.top, height: ghost.height)
    }

    /// The picker's target slot: 2px insets, no minimum height.
    public func frame(of slot: TimelineSlotHighlight) -> CGRect {
        let right = showsAgentLane
            ? TimelineMetrics.agentLaneWidth + TimelineMetrics.blockInsetX
            : TimelineMetrics.slotInsetX
        return CGRect(
            x: dayX(slot.dayIndex) + TimelineMetrics.slotInsetX,
            y: bodyTop + slot.top,
            width: max(0, columnWidth - TimelineMetrics.slotInsetX - right),
            height: slot.height
        )
    }

    /// The agent lane: the right 30px of a day's body.
    public func laneFrame(day dayIndex: Int) -> CGRect {
        CGRect(
            x: dayX(dayIndex) + columnWidth - TimelineMetrics.agentLaneWidth,
            y: bodyTop,
            width: TimelineMetrics.agentLaneWidth,
            height: TimelineGeometry.timelineHeight
        )
    }

    public func frame(of box: TimelineAgentLane.Box, day dayIndex: Int) -> CGRect {
        let lane = laneFrame(day: dayIndex)
        return CGRect(
            x: lane.minX + TimelineMetrics.agentRunInsetX,
            y: bodyTop + box.top,
            width: lane.width - 2 * TimelineMetrics.agentRunInsetX,
            height: max(box.height, TimelineMetrics.agentRunMinHeight)
        )
    }

    public func nowLineFrame(day dayIndex: Int, top: CGFloat) -> CGRect {
        CGRect(x: dayX(dayIndex), y: bodyTop + top, width: columnWidth, height: TimelineMetrics.nowLineHeight)
    }

    /// y of the hour line `index` hours after the first visible hour.
    public func hourLineY(_ index: Int) -> CGFloat {
        bodyTop + CGFloat(index) * TimelineGeometry.hourPx
    }

    /// The resize handle: the bottom 8px of a resizable block.
    public func resizeHandleFrame(of block: TimelineBlock) -> CGRect {
        let f = frame(of: block)
        let h = min(TimelineMetrics.resizeHandleHeight, f.height)
        return CGRect(x: f.minX, y: f.maxY - h, width: f.width, height: h)
    }

    // MARK: Pointer mapping (useTimelineDrag.ts onMove)

    public struct Pointer: Sendable, Hashable {
        /// Clamped to 0...6.
        public var dayIndex: Int
        /// `x >= 0 && x <= colWidth * 7`, measured from the gutter's right edge.
        public var inGridX: Bool
        /// px below the top of the timeline body; negative above it.
        public var y: CGFloat
    }

    public func pointer(at point: CGPoint) -> Pointer {
        let x = point.x - gutterWidth
        let col = columnWidth
        let rawDay = col > 0 ? Int((x / col).rounded(.down)) : 0
        return Pointer(
            dayIndex: max(0, min(6, rawDay)),
            inGridX: x >= 0 && x <= col * 7,
            y: point.y - bodyTop
        )
    }
}
