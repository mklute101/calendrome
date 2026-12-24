// Port of the geometry, spacing, radius and type values in
// src/gui/app/theme.css, styles.css, components/insights.css and
// components/wrapped.css. Points equal CSS px; rem values are resolved
// against the 16px root (the body's own 13px does not change rem).

import Foundation

public enum DesignTokens {
    /// CSS `1rem`.
    public static let rem: Double = 16

    /// `--sans` / `--mono`, in CSS order.
    public enum FontFamily {
        public static let sans = ["ui-sans-serif", "system-ui", "-apple-system", "Segoe UI", "Helvetica", "Arial", "sans-serif"]
        public static let mono = ["ui-monospace", "SF Mono", "SFMono-Regular", "Menlo", "Consolas", "monospace"]
    }

    /// theme.css `/* geometry */` and the fixed sizes styles.css hard-codes.
    public enum Geometry {
        /// `--hour-height`, mirrors HOUR_PX in lib/geometry.ts
        public static let hourHeight: Double = 60
        /// `--rail-w`
        public static let railWidth: Double = 232
        /// `.week-layout.rail-is-collapsed`
        public static let railCollapsedWidth: Double = 34
        /// `.rail-strip` min-height
        public static let railStripMinHeight: Double = 220
        /// `--gutter-w`
        public static let gutterWidth: Double = 44
        /// `--agent-lane-w`
        public static let agentLaneWidth: Double = 30
        /// `.timeline-day-header` height
        public static let dayHeaderHeight: Double = 34
        /// `.timeline-block` min-height
        public static let blockMinHeight: Double = 20
        /// `.timeline-block` left/right inset
        public static let blockInset: Double = 3
        /// State stripe: `border-left: 3px` (a meeting's double rule is 4px)
        public static let stripeWidth: Double = 3
        public static let meetingStripeWidth: Double = 4
        /// `.tasks-panel` width
        public static let tasksPanelWidth: Double = 340
        /// PlacePicker `W`, and its max height as a share of the window
        public static let pickerWidth: Double = 280
        public static let pickerMaxHeightFraction: Double = 0.5
        public static let pickerEdgeMargin: Double = 8
        /// `.tasks-main`, `.budget-view` max-width
        public static let pageMaxWidth: Double = 880
        /// `.insights` max-width
        public static let insightsMaxWidth: Double = 980
        /// `.day-col` min-height (compact grid)
        public static let compactDayMinHeight: Double = 300
        /// `.week-label` min-width
        public static let weekLabelMinWidth: Double = 130
        /// `.env-row` grid: name, then Assigned / Activity / Available columns
        public static let budgetColumns: [Double] = [110, 90, 110]
        /// `.assign-input` width
        public static let assignInputWidth: Double = 74
        /// `.env-bar` max-width
        public static let budgetBarMaxWidth: Double = 260
        /// `.toast` max-width
        public static let toastMaxWidth: Double = 480
        /// `.pdot`, `.task-proj::before`
        public static let projectDot: Double = 6
        /// `.rail-kind`, `.env-title::before`
        public static let kindGlyph: Double = 7
        /// `.theme-dot`
        public static let themeDot: Double = 10
        /// `.rail-bar`, `.goal-bar`
        public static let thinBarHeight: Double = 4
        /// `.ins-bar`, `.ins-cap`
        public static let insightsBarHeight: Double = 6
        /// `.now-line` thickness and its dot
        public static let nowLineHeight: Double = 1.5
        public static let nowDot: Double = 8
        /// `.resize-handle` hit height
        public static let resizeHandleHeight: Double = 8
        /// `.block-action`
        public static let blockActionSize: Double = 18
        /// `.rail-toggle`
        public static let railToggleSize: Double = 22
        /// `.ins-week-cell`
        public static let habitWeekCell = (width: 30.0, height: 20.0)
        /// `.ins-spark-col` width and `.ins-spark-track` height
        public static let sparkColumnWidth: Double = 46
        public static let sparkTrackHeight: Double = 28
        /// TrendCard: viewBox W x H and PAD
        public static let trendCard = (width: 220.0, height: 72.0, padding: 4.0)
        /// `.wr-card`: max width, 9:16, corner 20
        public static let wrappedCardMaxWidth: Double = 480
        public static let wrappedCardAspect: Double = 9.0 / 16.0
        /// `.wr-progress`, `.wr-bar` max-width
        public static let wrappedChromeMaxWidth: Double = 520
        /// The responsive breakpoint (`max-width: 900px`): rail stacks, compact grid goes two-up
        public static let narrowBreakpoint: Double = 900
    }

    /// Corner radii. `radius` and `radiusLarge` are theme.css tokens; the rest are literals in styles.css.
    public enum Radius {
        /// `--radius`: blocks, rail actions, plan confirm
        public static let radius: Double = 4
        /// `--radius-lg`: cards, rail, popovers, tables, toasts
        public static let radiusLarge: Double = 8
        /// Bars and stripes
        public static let hairline: Double = 2
        /// Insights bars and cells
        public static let bar: Double = 3
        /// `.env-assigned-btn`, `.assign-input`, `.toast-undo`
        public static let field: Double = 5
        /// `.nav-btn`, inputs, task rows, menus
        public static let control: Double = 6
        /// Chips and pills: `.sync-badge`, `.count-badge`, `.task-proj`, `.pill`
        public static let pill: Double = 10
        /// `.goal-chip`, `.env-type`, `.ins-kind`
        public static let chip: Double = 8
        /// `.wr-card`
        public static let wrappedCard: Double = 20
        public static let all: [Double] = [2, 3, 4, 5, 6, 8, 10, 20]
    }

    /// The gap and padding values in use, smallest first.
    public enum Spacing {
        public static let scale: [Double] = [2, 3, 4, 5, 6, 7, 8, 10, 12, 14, 16, 24, 26]
        /// `body` padding: 0 16px 24px
        public static let pagePadding = EdgeInsetsToken(top: 0, leading: 16, bottom: 24, trailing: 16)
        /// `.topbar` padding and margin-bottom
        public static let topBarVertical: Double = 12
        public static let topBarBottomMargin: Double = 14
        /// `.week-layout` gap
        public static let railGap: Double = 14
        /// `.week-grid` gap
        public static let compactGridGap: Double = 8
        /// `.day-body` padding / gap
        public static let compactDayPadding: Double = 6
        public static let compactDayGap: Double = 5
        /// `.block` padding: 4px 7px 4px 8px
        public static let blockPadding = EdgeInsetsToken(top: 4, leading: 8, bottom: 4, trailing: 7)
        /// `.timeline-block` padding: 3px 6px 3px 7px
        public static let timelineBlockPadding = EdgeInsetsToken(top: 3, leading: 7, bottom: 3, trailing: 6)
        /// `.nav-btn` padding: 5px 11px (icon: 5px 9px)
        public static let buttonPadding = EdgeInsetsToken(top: 5, leading: 11, bottom: 5, trailing: 11)
        public static let iconButtonPadding = EdgeInsetsToken(top: 5, leading: 9, bottom: 5, trailing: 9)
        /// `.rail-head`, `.rail-supply`, `.tasks-panel-head`
        public static let panelHeadPadding = EdgeInsetsToken(top: 10, leading: 12, bottom: 10, trailing: 12)
        /// `.rail-body` padding: 8px 12px 12px, gap 12
        public static let railBodyPadding = EdgeInsetsToken(top: 8, leading: 12, bottom: 12, trailing: 12)
        public static let railGroupGap: Double = 12
        /// `.rail-row` padding: 4px 0 6px; `.rail-sub` indent
        public static let railRowPadding = EdgeInsetsToken(top: 4, leading: 0, bottom: 6, trailing: 0)
        public static let railSubIndent: Double = 14
        /// `.tasks-panel-body` padding
        public static let panelBodyPadding: Double = 12
        /// `.task-row` padding: 8px 10px 8px 12px, margin-bottom 7
        public static let taskRowPadding = EdgeInsetsToken(top: 8, leading: 12, bottom: 8, trailing: 10)
        public static let taskRowGap: Double = 7
        /// `.task-group` margin-bottom
        public static let taskGroupGap: Double = 16
        /// `.plan-bar` padding: 8px 12px, margin-bottom 10
        public static let planBarPadding = EdgeInsetsToken(top: 8, leading: 12, bottom: 8, trailing: 12)
        /// `.env-row` padding: 10px 14px; `.env-sub` indent 30
        public static let budgetRowPadding = EdgeInsetsToken(top: 10, leading: 14, bottom: 10, trailing: 14)
        public static let budgetSubIndent: Double = 30
        public static let budgetGroupGap: Double = 24
        /// `.toast` padding: 8px 12px; stack gap 8
        public static let toastPadding = EdgeInsetsToken(top: 8, leading: 12, bottom: 8, trailing: 12)
        public static let toastGap: Double = 8
        /// `.insights` section gap, `.ins-tiles` gap
        public static let insightsSectionGap: Double = 26
        public static let insightsTileGap: Double = 10
        /// `.place-picker-row` padding: 6px 12px
        public static let pickerRowPadding = EdgeInsetsToken(top: 6, leading: 12, bottom: 6, trailing: 12)
    }

    /// Opacities with meaning.
    public enum Opacity {
        /// `.rail-row.st-snoozed`
        public static let snoozedRow: Double = 0.6
        /// `.block.habit.complete`
        public static let completeHabit: Double = 0.55
        /// `.timeline-block.drag-origin`
        public static let dragOrigin: Double = 0.35
        /// `.timeline-block.drag-ghost`
        public static let dragGhost: Double = 0.95
        /// `.ins-rect-hatch`
        public static let trendHatch: Double = 0.75
        /// `.ins-spark-sched`
        public static let sparkScheduled: Double = 0.8
    }

    /// Durations, seconds.
    public enum Motion {
        /// `.rail-seg`, `.goal-bar-fill` width transition
        public static let barWidth: Double = 0.3
        /// `agent-crawl`
        public static let agentCrawl: Double = 1.1
    }
}

/// Four-sided padding, in points.
public struct EdgeInsetsToken: Sendable, Hashable {
    public var top: Double
    public var leading: Double
    public var bottom: Double
    public var trailing: Double
}

/// One text treatment from the stylesheets.
public struct TextStyleToken: Sendable, Hashable {
    /// Points (CSS px).
    public var size: Double
    /// CSS font-weight, 400 when the rule sets none.
    public var weight: Int
    public var monospaced: Bool
    public var uppercase: Bool
    /// Letter spacing in em; multiply by `size` for points.
    public var tracking: Double
    /// Line height in points, when the rule pins one.
    public var lineHeight: Double?
    public var color: ColorToken

    public init(
        size: Double,
        weight: Int = 400,
        monospaced: Bool = false,
        uppercase: Bool = false,
        tracking: Double = 0,
        lineHeight: Double? = nil,
        color: ColorToken = .text
    ) {
        self.size = size
        self.weight = weight
        self.monospaced = monospaced
        self.uppercase = uppercase
        self.tracking = tracking
        self.lineHeight = lineHeight
        self.color = color
    }

    /// `n rem` resolved against the 16px root.
    static func rem(
        _ rem: Double,
        weight: Int = 400,
        monospaced: Bool = false,
        uppercase: Bool = false,
        tracking: Double = 0,
        color: ColorToken = .text
    ) -> TextStyleToken {
        TextStyleToken(
            size: (rem * DesignTokens.rem * 1000).rounded() / 1000,
            weight: weight,
            monospaced: monospaced,
            uppercase: uppercase,
            tracking: tracking,
            color: color
        )
    }
}

/// Every text style, named for the selector it comes from.
public enum TextStyles {
    // base
    /// `body`: 13px / 1.4
    public static let body = TextStyleToken(size: 13, lineHeight: 18.2)
    /// `.num`: mono, tabular, -0.01em. Combine with the host style's size.
    public static let numTracking: Double = -0.01
    /// `.empty`
    public static let empty = TextStyleToken.rem(0.8, color: .textMuted)

    // top bar
    /// `.topbar h1`
    public static let brand = TextStyleToken.rem(0.8, weight: 650, uppercase: true, tracking: 0.1, color: .text2)
    /// `.nav-btn` (active: `text`; tab active: weight 600)
    public static let button = TextStyleToken.rem(0.8, color: .text2)
    public static let iconButton = TextStyleToken.rem(0.95, color: .text2)
    /// `.week-label`
    public static let weekLabel = TextStyleToken.rem(0.8, monospaced: true)
    /// `.sync-badge` (stale: underfunded, warned: overspent)
    public static let syncBadge = TextStyleToken.rem(0.7, color: .textMuted)

    // envelope rail
    /// `.rail`
    public static let rail = TextStyleToken.rem(0.78)
    /// `.rail-strip span`
    public static let railStrip = TextStyleToken.rem(0.68, monospaced: true, uppercase: true, tracking: 0.14, color: .text2)
    /// `.rail-title`
    public static let railTitle = TextStyleToken.rem(0.68, weight: 650, uppercase: true, tracking: 0.12, color: .text2)
    /// `.rail-link`
    public static let railLink = TextStyleToken.rem(0.72, color: .accent)
    /// `.sup-row` and `.sup-row.big`
    public static let supplyRow = TextStyleToken.rem(0.74, color: .text2)
    public static let supplyRowBig = TextStyleToken.rem(0.86, weight: 700)
    /// `.rail-group-head`
    public static let railGroupHead = TextStyleToken.rem(0.62, weight: 700, uppercase: true, tracking: 0.13, color: .textMuted)
    /// `.rail-frac`
    public static let railFraction = TextStyleToken.rem(0.7, monospaced: true, color: .textMuted)
    /// `.rail-note`
    public static let railNote = TextStyleToken.rem(0.68, color: .textMuted)
    /// `.rail-action`
    public static let railAction = TextStyleToken.rem(0.66, color: .textMuted)

    // compact grid and blocks
    /// `.day-header`
    public static let dayHeader = TextStyleToken.rem(0.7, weight: 650, uppercase: true, tracking: 0.07, color: .text2)
    /// `.day-header .hours`
    public static let dayHeaderHours = TextStyleToken.rem(0.7, monospaced: true, color: .textMuted)
    /// `.timeline-day-header`
    public static let timelineDayHeader = TextStyleToken(size: 10.5, weight: 650, uppercase: true, tracking: 0.07, color: .text2)
    /// `.timeline-hour-label`
    public static let hourLabel = TextStyleToken(size: 10, monospaced: true, color: .textMuted)
    /// `.block .title`
    public static let blockTitle = TextStyleToken(size: 11, weight: 550, lineHeight: 14)
    /// `.block .meta`
    public static let blockMeta = TextStyleToken(size: 9.5, monospaced: true, lineHeight: 14, color: .textMuted)
    /// `.goal-chip`
    public static let goalChip = TextStyleToken(size: 9, monospaced: true, lineHeight: 14, color: .text2)
    /// `.block-action`
    public static let blockAction = TextStyleToken.rem(0.62, color: .text2)
    /// `.timeline-day-header .agent-hours`
    public static let agentHours = TextStyleToken(size: 9.5, monospaced: true, color: .textMuted)

    // task panel
    /// `.tasks-panel-head strong`
    public static let panelTitle = TextStyleToken.rem(0.8, weight: 700, tracking: 0.02)
    /// `.tp-search`, picker search, page controls
    public static let field = TextStyleToken.rem(0.8)
    /// `.task-group-head`
    public static let groupHead = TextStyleToken.rem(0.64, weight: 700, uppercase: true, tracking: 0.12, color: .textMuted)
    /// `.count-badge`
    public static let countBadge = TextStyleToken.rem(0.64, monospaced: true, color: .textMuted)
    /// `.task-title`
    public static let taskTitle = TextStyleToken.rem(0.8, weight: 550)
    /// `.task-dur`
    public static let taskDuration = TextStyleToken.rem(0.7, monospaced: true, color: .textMuted)
    /// `.task-proj`
    public static let taskProject = TextStyleToken.rem(0.66, color: .text2)
    /// `.task-status` (IN_PROGRESS: accent)
    public static let taskStatus = TextStyleToken.rem(0.6, uppercase: true, tracking: 0.06, color: .textMuted)
    /// `.task-due`
    public static let taskDue = TextStyleToken.rem(0.66, monospaced: true, color: .textMuted)
    /// `.task-action`
    public static let taskAction = TextStyleToken.rem(0.66, color: .text2)
    /// `.snooze-option`
    public static let menuItem = TextStyleToken.rem(0.74)
    /// `.goal-item-status` (behind: overspent)
    public static let goalStatus = TextStyleToken.rem(0.68, color: .textMuted)
    /// `.habit-dots`: 2px letter spacing, state coloured
    public static let habitDots = TextStyleToken(size: 9.6, tracking: 2 / 9.6, color: .stOnTrack)
    /// `.habit-frac`
    public static let habitFraction = TextStyleToken.rem(0.68, monospaced: true, color: .textMuted)

    // place picker
    /// `.place-picker-head`
    public static let pickerHead = TextStyleToken.rem(0.8, weight: 600)
    /// `.place-picker-group`
    public static let pickerGroup = TextStyleToken.rem(0.62, weight: 700, uppercase: true, tracking: 0.12, color: .textMuted)
    /// `.place-picker-row`
    public static let pickerRow = TextStyleToken.rem(0.8)

    // budget view
    /// `.supply-strip` (`.supply-tba`: weight 700, text)
    public static let supplyStrip = TextStyleToken.rem(0.8, monospaced: true, color: .text2)
    /// `.env-group-head`
    public static let budgetGroupHead = TextStyleToken.rem(0.64, weight: 700, uppercase: true, tracking: 0.13, color: .textMuted)
    /// `.env-head-row`
    public static let budgetColumnHead = TextStyleToken.rem(0.62, uppercase: true, tracking: 0.1, color: .textMuted)
    /// `.env-title`
    public static let budgetTitle = TextStyleToken.rem(0.82, weight: 550)
    /// `.env-type`
    public static let budgetType = TextStyleToken.rem(0.58, uppercase: true, tracking: 0.08, color: .textMuted)
    /// `.env-status`
    public static let budgetStatus = TextStyleToken.rem(0.68, color: .textMuted)
    /// `.env-assigned-btn`, `.assign-input`
    public static let budgetAssigned = TextStyleToken.rem(0.8, monospaced: true)
    /// `.pill`
    public static let pill = TextStyleToken.rem(0.74, weight: 600, monospaced: true)
    /// `.pull-menu-head`
    public static let pullMenuHead = TextStyleToken.rem(0.62, uppercase: true, tracking: 0.1, color: .textMuted)
    /// `.pull-surplus`
    public static let pullSurplus = TextStyleToken.rem(0.68, monospaced: true, color: .stDone)
    /// `.move-note`
    public static let moveNote = TextStyleToken.rem(0.68, color: .textMuted)

    // toasts
    /// `.toast`
    public static let toast = TextStyleToken.rem(0.8)
    /// `.toast-undo`
    public static let toastUndo = TextStyleToken.rem(0.72, color: .accent)
    /// `.toast-close`
    public static let toastClose = TextStyleToken.rem(0.7, color: .textMuted)

    // week plan bar
    /// `.plan-bar`
    public static let planBar = TextStyleToken.rem(0.78)
    /// `.plan-label`
    public static let planLabel = TextStyleToken.rem(0.68, uppercase: true, tracking: 0.06, color: .textMuted)
    /// `.plan-line-title`
    public static let planLineTitle = TextStyleToken.rem(0.78, weight: 600)

    // insights
    /// `.ins-h`
    public static let insightsHeading = TextStyleToken.rem(0.68, weight: 700, uppercase: true, tracking: 0.13, color: .textMuted)
    /// `.ins-sub`
    public static let insightsSub = TextStyleToken.rem(0.78, color: .text2)
    /// `.ins-tile-label`, `.ins-tile-value`, `.ins-tile-note`
    public static let tileLabel = TextStyleToken.rem(0.66, weight: 650, uppercase: true, tracking: 0.1, color: .textMuted)
    public static let tileValue = TextStyleToken.rem(1.35, weight: 650, monospaced: true)
    public static let tileNote = TextStyleToken.rem(0.68, color: .textMuted)
    /// `.ins-row-title`
    public static let insightsRowTitle = TextStyleToken.rem(0.84, weight: 550)
    /// `.ins-kind`
    public static let insightsKind = TextStyleToken.rem(0.64, color: .textMuted)
    /// `.ins-state`
    public static let insightsState = TextStyleToken.rem(0.72, color: .textMuted)
    /// `.ins-row-figs`
    public static let insightsFigures = TextStyleToken.rem(0.7, monospaced: true, color: .textMuted)
    /// `.ins-week-cell`
    public static let habitWeekCell = TextStyleToken.rem(0.66, monospaced: true, color: .textMuted)
    /// `.ins-trend-labels`
    public static let trendLabel = TextStyleToken.rem(0.6, monospaced: true, color: .textMuted)
    /// `.ins-table` th / td
    public static let tableHead = TextStyleToken.rem(0.62, uppercase: true, tracking: 0.1, color: .textMuted)
    public static let tableCell = TextStyleToken.rem(0.76, color: .text2)
    /// `.ins-day-head`, `.ins-risk-head`
    public static let insightsCardHead = TextStyleToken.rem(0.66, weight: 650, uppercase: true, tracking: 0.08, color: .text2)
    /// `.ins-risk-item`, `.ins-entry`
    public static let insightsItem = TextStyleToken.rem(0.78, color: .text2)
    /// `.ins-day-room`
    public static let insightsDayRoom = TextStyleToken.rem(0.68, monospaced: true, color: .textMuted)

    // wrapped
    /// `.wr-kicker`
    public static let wrappedKicker = TextStyleToken.rem(0.72, weight: 700, uppercase: true, tracking: 0.14, color: .accent)
    /// `.wr-headline`: clamp(1.7rem, 7vw, 2.6rem), line-height 1.05
    public static let wrappedHeadline = TextStyleToken.rem(2.6, weight: 800, tracking: -0.02)
    public static let wrappedHeadlineMin: Double = 27.2
    /// `.wr-body`: clamp(0.95rem, 3.6vw, 1.1rem), line-height 1.4
    public static let wrappedBody = TextStyleToken.rem(1.1)
    public static let wrappedBodyMin: Double = 15.2
    /// `.wr-footnote`
    public static let wrappedFootnote = TextStyleToken.rem(0.78, color: .textMuted)
    /// `.wr-row-title`, `.wr-row-val`, `.wr-rank`
    public static let wrappedRowTitle = TextStyleToken.rem(0.92, weight: 650)
    public static let wrappedRowValue = TextStyleToken.rem(0.8, monospaced: true, color: .text2)
    public static let wrappedRank = TextStyleToken.rem(0.75, monospaced: true, color: .textMuted)
    /// `.wr-letter-big`: clamp(1.8rem, 8vw, 2.6rem)
    public static let wrappedLetter = TextStyleToken.rem(2.6, weight: 800, color: .accent)
    public static let wrappedLetterName = TextStyleToken.rem(0.62, uppercase: true, tracking: 0.08, color: .textMuted)
    /// `.wr-stat-val`, `.wr-stat-label`
    public static let wrappedStatValue = TextStyleToken.rem(1.1, weight: 750)
    public static let wrappedStatLabel = TextStyleToken.rem(0.62, uppercase: true, tracking: 0.1, color: .textMuted)

    /// Every distinct font size the stylesheets use, in points.
    public static let sizes: [Double] = [
        9, 9.28, 9.5, 9.6, 9.92, 10, 10.24, 10.5, 10.56, 10.88, 11, 11.2, 11.52, 11.84,
        12, 12.16, 12.48, 12.8, 13, 13.12, 13.44, 13.76, 14.72, 15.2, 16, 17.6, 21.6, 27.2, 28.8, 41.6,
    ]
    /// Every distinct font weight.
    public static let weights: [Int] = [400, 500, 550, 600, 650, 700, 750, 800]
}
