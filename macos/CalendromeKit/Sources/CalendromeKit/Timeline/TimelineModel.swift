// Port of the non-view logic in src/gui/app/components/WeekTimeline.tsx
// (and the memos WeekView.tsx feeds it): which blocks render, where, in
// what order, with what text, state and affordances. A view renders this
// model; it decides nothing.

import CoreGraphics
import Foundation

/// The left stripe's line style (styles.css border-left-style).
public enum TimelineStripe: String, Sendable, Hashable {
    /// A task placement or a logged entry.
    case solid
    /// A goal block.
    case dashed
    /// A habit instance.
    case dotted
    /// A meeting: 4px wide.
    case double
}

/// The hover buttons a block carries.
public enum TimelineBlockAction: String, Sendable, Hashable {
    case confirm
    case skip
    case completeHabit
    case skipHabit

    public var glyph: String {
        switch self {
        case .confirm, .completeHabit: "✓"
        case .skip, .skipHabit: "✕"
        }
    }

    /// The button's tooltip in the SPA.
    public var help: String {
        switch self {
        case .confirm: "Confirm — this happened"
        case .skip: "Skip — this didn't happen"
        case .completeHabit: "Done — this habit happened"
        case .skipHabit: "Skip — this one didn't happen"
        }
    }
}

/// One block on the grid, ready to draw.
public struct TimelineBlock: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable, Hashable {
        case habit, meeting, placement, logged
    }

    public enum Source: Sendable, Hashable {
        case habit(HabitInstance)
        case meeting(CalendarEvent)
        case placement(Placement)
        case log(TimeLog)
    }

    /// The SPA's React key: `h-<id>`, `m-<id>`, `p-<time_entry_id>`, `l-<id>`.
    public var id: String
    public var kind: Kind
    public var source: Source
    public var dayIndex: Int
    /// px from the top of the timeline body.
    public var top: CGFloat
    /// Rendered height: the duration's px, at least `blockMinHeight`.
    public var height: CGFloat

    public var title: String
    /// `✓ ` on a completed habit.
    public var titlePrefix: String?
    public var meta: String
    /// The project dot in the meta line; nil for a meeting with no project.
    public var projectColor: String?
    /// The goal progress chip, drawn only when `content.chip` allows it.
    public var chip: String?
    /// What fits at this height.
    public var content: TimelineBlockContent

    public var state: TimelineBlockState
    public var stripe: TimelineStripe
    /// A goal block (dashed stripe).
    public var isGoal: Bool
    /// A completed habit: dimmed.
    public var isComplete: Bool
    /// Started but still unconfirmed: the "needs review" outline and `! ` prefix.
    public var needsReview: Bool
    /// Set when an agent run prepares this block; replaces the meta text.
    public var fed: TimelineAgentLane.FedTag?
    /// The block a drag in progress came from: dimmed.
    public var isDragOrigin: Bool

    public var actions: [TimelineBlockAction]
    /// The body starts a move drag.
    public var isDraggable: Bool
    /// The bottom edge starts a resize drag. Placements only.
    public var isResizable: Bool
    /// `data-time-entry-id`: placements and meetings.
    public var timeEntryID: Int?

    public var stripeWidth: CGFloat {
        stripe == .double ? TimelineMetrics.meetingStripeWidth : TimelineMetrics.stripeWidth
    }

    public var opacity: Double {
        if isDragOrigin { return TimelineMetrics.dragOriginOpacity }
        return isComplete ? TimelineMetrics.completeHabitOpacity : 1
    }

    /// Title as drawn: prefix, then the review mark the stylesheet adds.
    public var displayTitle: String {
        (needsReview ? "! " : "") + (titlePrefix ?? "") + title
    }
}

/// An unplaced task's due date, above the grid. Not a duration block (#79).
public struct TimelineDeadline: Sendable, Hashable, Identifiable {
    /// `fd-<task id>`.
    public var id: String
    public var task: TaskItem
    public var title: String
    public var meta: String
    public var projectColor: String
    public var state: TimelineBlockState
}

public struct TimelineDayHeader: Sendable, Hashable {
    /// `Mon Oct 12`.
    public var label: String
    /// Human hours: `7.5h`.
    public var hours: String
    /// `Your hours` when the lane is showing.
    public var hoursHelp: String?
    /// Agent time above the lane; empty when the day has none. Nil with no lane.
    public var agentHours: String?
    public var agentHoursHelp: String?
}

public struct TimelineDay: Sendable, Hashable, Identifiable {
    public var index: Int
    public var date: String
    public var isToday: Bool
    public var header: TimelineDayHeader
    /// Paint order, back to front: habits, meetings, placements, logs.
    public var blocks: [TimelineBlock]
    /// Empty when the week has no agent work.
    public var lane: [TimelineAgentLane.Box]
    /// px from the top of the body; set on today inside the visible hours.
    public var nowLineTop: CGFloat?
    public var bucket: TimelineDayBucket

    public var id: String { date }
}

/// The drag ghost as a block: snapped, dashed, drawn above everything.
public struct TimelineGhostBlock: Sendable, Hashable {
    public var dayIndex: Int
    public var top: CGFloat
    public var height: CGFloat
    public var title: String
    /// `9:15a · 60m`.
    public var meta: String
    public var color: String
    /// Always `on_track` in the SPA.
    public var state: TimelineBlockState

    /// Nil when the ghost is not over a valid drop: nothing is drawn.
    public init?(_ ghost: TimelineDragGhost) {
        guard ghost.valid else { return nil }
        dayIndex = ghost.dayIndex
        top = TimelineGeometry.minutesToOffset(ghost.startMinutes)
        height = max(TimelineGeometry.durationToPx(ghost.durationMinutes), TimelineMetrics.blockMinHeight)
        title = ghost.label
        meta = "\(TimelineFormat.ghostTime(ghost.startMinutes)) · \(ghost.durationMinutes)m"
        color = ghost.color
        state = .onTrack
    }
}

/// The picker's target slot (#177), at the highlighted row's duration.
public struct TimelineSlotHighlight: Sendable, Hashable {
    public var dayIndex: Int
    public var startMinutes: Int
    public var durationMinutes: Int

    public init(dayIndex: Int, startMinutes: Int, durationMinutes: Int) {
        self.dayIndex = dayIndex
        self.startMinutes = startMinutes
        self.durationMinutes = durationMinutes
    }

    public var top: CGFloat { TimelineGeometry.minutesToOffset(startMinutes) }
    public var height: CGFloat { TimelineGeometry.durationToPx(durationMinutes) }
}

public struct TimelineHourLabel: Sendable, Hashable {
    public var hour: Int
    /// `7a`, `12p`.
    public var text: String
    /// px from the top of the body to the hour's line.
    public var top: CGFloat
}

/// What sits under a point of the grid.
public enum TimelineHit: Sendable, Hashable {
    /// Outside every day body (gutter, header, beyond the grid).
    case outside
    case agentLane(dayIndex: Int)
    case block(TimelineBlock, onResizeHandle: Bool)
    /// Empty space: a click here opens the picker at this snapped slot.
    case empty(dayIndex: Int, startMinutes: Int)
}

/// The whole week, ready to draw.
public struct TimelineModel: Sendable, Hashable {
    public var weekStart: String
    public var days: [TimelineDay]
    /// Unplaced tasks due this week, in day order.
    public var deadlines: [TimelineDeadline]
    /// Shown only when the week has agent work, so a human-only week
    /// keeps its full column width.
    public var showsAgentLane: Bool
    public var hourLabels: [TimelineHourLabel]
    /// The view's category filter applied to the payload.
    public var filtered: WeekPayload
    public var goalsByID: [Int: Goal]
    public var states: TimelineStateLookup
    public var meta: TimelineProjectMeta
    public var zone: TimelineZone

    public var buckets: [TimelineDayBucket] { days.map(\.bucket) }

    /// - Parameters:
    ///   - payload: `/api/week`, unfiltered (with any optimistic patch applied).
    ///   - categoryView: `work` (the default view), `personal`, ..., or `all`.
    ///   - now: the wall clock (`TimelineClock`), not a render-time read.
    ///   - dragOrigin: the source of a drag whose ghost is showing, to dim its block.
    public init(
        payload: WeekPayload,
        meta: TimelineProjectMeta,
        weekStart: String,
        categoryView: String = "work",
        now: Date,
        zone: TimelineZone = .current,
        dragOrigin: TimelineDragSource? = nil
    ) {
        let filtered = TimelineWeekDays.filter(payload, categoryView: categoryView, meta: meta)
        let buckets = TimelineWeekDays.buildDays(filtered, weekStart: weekStart, zone: zone)
        // Goal lookup and envelope state come from the unfiltered payload.
        var goals: [Int: Goal] = [:]
        for g in payload.goals { goals[g.id] = g }
        let states = TimelineStateLookup(envelopes: payload.envelopes)
        let agentItems = buckets.flatMap(\.agent)
        let showLane = !agentItems.isEmpty
        let fed = TimelineAgentLane.fedStates(agentItems)
        let todayStr = zone.localISODate(now)
        let nowHours = zone.hoursOfDay(now)

        self.weekStart = weekStart
        self.filtered = filtered
        self.goalsByID = goals
        self.states = states
        self.meta = meta
        self.zone = zone
        self.showsAgentLane = showLane
        self.hourLabels = (0..<TimelineGeometry.hourCount).map { i in
            TimelineHourLabel(
                hour: TimelineGeometry.hourStart + i,
                text: TimelineFormat.hourLabel(TimelineGeometry.hourStart + i),
                top: CGFloat(i) * TimelineGeometry.hourPx
            )
        }
        self.deadlines = buckets.flatMap(\.deadlines).map { t in
            TimelineDeadline(
                id: "fd-\(t.id)",
                task: t,
                title: t.title,
                meta: "due \(TimelineFormat.date(String((t.due ?? "").prefix(10)))) · \(t.projectID)",
                projectColor: meta.color(of: t.projectID),
                state: states.state(.project, t.projectID)
            )
        }
        self.days = buckets.enumerated().map { i, d in
            let isToday = d.date == todayStr
            var blocks: [TimelineBlock] = []
            for hi in d.habits {
                if let b = Self.habitBlock(hi, day: i, meta: meta, states: states, now: now, zone: zone, dragOrigin: dragOrigin) {
                    blocks.append(b)
                }
            }
            for ce in d.meetings {
                if let b = Self.meetingBlock(ce, day: i, meta: meta, fed: fed, now: now, zone: zone) { blocks.append(b) }
            }
            for p in d.placed {
                if let b = Self.placementBlock(
                    p, day: i, meta: meta, states: states, goals: goals, fed: fed, now: now, zone: zone, dragOrigin: dragOrigin
                ) {
                    blocks.append(b)
                }
            }
            for log in d.logs {
                if let b = Self.logBlock(log, day: i, meta: meta, zone: zone) { blocks.append(b) }
            }
            let inHours = nowHours >= Double(TimelineGeometry.hourStart) && nowHours < Double(TimelineGeometry.hourEnd)
            return TimelineDay(
                index: i,
                date: d.date,
                isToday: isToday,
                header: TimelineDayHeader(
                    label: "\(TimelineFormat.days[i]) \(TimelineFormat.date(d.date))",
                    hours: TimelineFormat.hours(d.totalMin),
                    hoursHelp: showLane ? "Your hours" : nil,
                    agentHours: showLane ? (d.agentMin > 0 ? TimelineFormat.hours(d.agentMin) : "") : nil,
                    agentHoursHelp: showLane
                        ? "Agent time \(TimelineFormat.hours(d.agentMin)): never counted as your hours" : nil
                ),
                blocks: blocks,
                lane: showLane ? TimelineAgentLane.layout(d.agent, zone: zone) : [],
                nowLineTop: isToday && inHours
                    ? CGFloat(nowHours - Double(TimelineGeometry.hourStart)) * TimelineGeometry.hourPx : nil,
                bucket: d
            )
        }
    }

    // MARK: Block builders (WeekTimeline.tsx, in paint order)

    private static func rendered(_ px: CGFloat) -> CGFloat { max(px, TimelineMetrics.blockMinHeight) }

    static func habitBlock(
        _ hi: HabitInstance, day: Int, meta: TimelineProjectMeta, states: TimelineStateLookup,
        now: Date, zone: TimelineZone, dragOrigin: TimelineDragSource?
    ) -> TimelineBlock? {
        // Position from start_at (the linked entry), not the immutable slot (#118).
        guard let top = TimelineGeometry.timeToOffset(hi.startAt, zone: zone), TimelineGeometry.inRange(top) else {
            return nil
        }
        let px = TimelineGeometry.durationToPx(hi.habitDuration != 0 ? hi.habitDuration : 30)
        let color = meta.color(of: hi.projectID)
        let planned = hi.status == .planned
        let complete = hi.status == .complete
        var origin = false
        if case .moveHabit(let dragged)? = dragOrigin?.payload { origin = dragged.id == hi.id }
        return TimelineBlock(
            id: "h-\(hi.id)", kind: .habit, source: .habit(hi), dayIndex: day, top: top, height: rendered(px),
            title: hi.habitTitle, titlePrefix: complete ? "✓ " : nil,
            meta: "\(TimelineFormat.hours(hi.habitDuration)) · habit",
            projectColor: color, chip: nil,
            content: TimelineBlockContent(height: rendered(px), title: hi.habitTitle),
            state: states.habitState(habitID: hi.habitID, complete: complete),
            stripe: .dotted, isGoal: false, isComplete: complete,
            needsReview: TimelineWeekDays.isOverdue(hi, now: now, zone: zone),
            fed: nil, isDragOrigin: origin,
            // Done/skip for PLANNED only; no resize: a habit's chunk size
            // is its instance duration.
            actions: planned ? [.completeHabit, .skipHabit] : [],
            isDraggable: planned, isResizable: false, timeEntryID: nil
        )
    }

    static func meetingBlock(
        _ ce: CalendarEvent, day: Int, meta: TimelineProjectMeta, fed: [Int: AgentLaneState],
        now: Date, zone: TimelineZone
    ) -> TimelineBlock? {
        guard let top = TimelineGeometry.timeToOffset(ce.start, zone: zone), TimelineGeometry.inRange(top) else {
            return nil
        }
        let px = TimelineGeometry.durationToPx(ce.durationMinutes)
        let hasProject = ce.projectID?.isEmpty == false
        let tag = ce.timeEntryID.flatMap { fed[$0] }.map(TimelineAgentLane.fedTag)
        return TimelineBlock(
            id: "m-\(ce.id)", kind: .meeting, source: .meeting(ce), dayIndex: day, top: top, height: rendered(px),
            title: ce.summary, titlePrefix: nil,
            meta: tag?.text ?? "\(TimelineFormat.time(ce.start, zone: zone)) – \(TimelineFormat.time(ce.end, zone: zone))",
            projectColor: hasProject ? meta.color(of: ce.projectID) : nil, chip: nil,
            content: TimelineBlockContent(height: rendered(px), title: ce.summary),
            state: .neutral, stripe: .double, isGoal: false, isComplete: false,
            needsReview: TimelineWeekDays.isOverdue(ce, now: now, zone: zone),
            fed: tag, isDragOrigin: false,
            // No handles: the server guards are the backstop, the missing
            // affordance is the UX.
            actions: [], isDraggable: false, isResizable: false, timeEntryID: ce.timeEntryID
        )
    }

    static func placementBlock(
        _ p: Placement, day: Int, meta: TimelineProjectMeta, states: TimelineStateLookup, goals: [Int: Goal],
        fed: [Int: AgentLaneState], now: Date, zone: TimelineZone, dragOrigin: TimelineDragSource?
    ) -> TimelineBlock? {
        guard let top = TimelineGeometry.timeToOffset(p.startAt, zone: zone), TimelineGeometry.inRange(top) else {
            return nil
        }
        let px = TimelineGeometry.durationToPx(p.durationMinutes)
        let title = TimelineWeekDays.label(p)
        let goal = p.goalID.flatMap { goals[$0] }
        let tag = fed[p.timeEntryID].map(TimelineAgentLane.fedTag)
        var origin = false
        switch dragOrigin?.payload {
        case .move(let dragged)?, .resize(let dragged)?: origin = dragged.timeEntryID == p.timeEntryID
        default: break
        }
        return TimelineBlock(
            id: "p-\(p.timeEntryID)", kind: .placement, source: .placement(p), dayIndex: day, top: top,
            height: rendered(px),
            title: title, titlePrefix: nil,
            meta: tag?.text ?? "\(TimelineFormat.hours(p.durationMinutes)) · \(p.projectID ?? "")",
            projectColor: meta.color(of: p.projectID),
            chip: goal.map { TimelineWeekDays.goalChip($0.progress) },
            content: TimelineBlockContent(height: rendered(px), title: title),
            state: states.placementState(projectID: p.projectID, goalID: p.goalID),
            stripe: p.goalID != nil ? .dashed : .solid, isGoal: p.goalID != nil, isComplete: false,
            needsReview: TimelineWeekDays.isOverdue(p, now: now, zone: zone),
            fed: tag, isDragOrigin: origin,
            actions: [.confirm, .skip], isDraggable: true, isResizable: true, timeEntryID: p.timeEntryID
        )
    }

    static func logBlock(_ log: TimeLog, day: Int, meta: TimelineProjectMeta, zone: TimelineZone) -> TimelineBlock? {
        guard let top = TimelineGeometry.timeToOffset(log.startedAt, zone: zone), TimelineGeometry.inRange(top) else {
            return nil
        }
        let px = TimelineGeometry.durationToPx(log.durationMinutes)
        let title = TimelineWeekDays.label(log)
        return TimelineBlock(
            id: "l-\(log.id)", kind: .logged, source: .log(log), dayIndex: day, top: top, height: rendered(px),
            title: title, titlePrefix: nil,
            meta: "\(TimelineFormat.hours(log.durationMinutes)) logged",
            projectColor: meta.color(of: log.projectID), chip: nil,
            content: TimelineBlockContent(height: rendered(px), title: title),
            state: .done, stripe: .solid, isGoal: false, isComplete: false, needsReview: false,
            fed: nil, isDragOrigin: false,
            actions: [], isDraggable: false, isResizable: false, timeEntryID: nil
        )
    }

    // MARK: Hit testing

    /// What a pointer at `point` (grid coordinates) is over. Blocks are
    /// tested front to back; the lane sits under them but swallows clicks.
    public func hitTest(_ point: CGPoint, grid: TimelineGrid) -> TimelineHit {
        let pointer = grid.pointer(at: point)
        guard pointer.inGridX, pointer.y >= 0, pointer.y < TimelineGeometry.timelineHeight,
              days.indices.contains(pointer.dayIndex) else { return .outside }
        let day = days[pointer.dayIndex]
        for block in day.blocks.reversed() where grid.frame(of: block).contains(point) {
            let onHandle = block.isResizable && grid.resizeHandleFrame(of: block).contains(point)
            return .block(block, onResizeHandle: onHandle)
        }
        if showsAgentLane, grid.laneFrame(day: day.index).contains(point) {
            return .agentLane(dayIndex: day.index)
        }
        return .empty(dayIndex: day.index, startMinutes: TimelineGeometry.offsetToMinutes(pointer.y))
    }
}
