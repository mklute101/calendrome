// Port of src/gui/app/hooks/useTimelineDrag.ts (#24): the pointer drag
// state machine. A 4px threshold (clicks stay clicks), a 15-minute snap
// grid, Escape cancels, a drop outside the grid cancels. Pure: the view
// feeds pointer positions in grid coordinates and draws the ghost.
//
//   move        grab a placement's body, drop at a new day + time
//   resize      grab a placement's bottom edge, adjust the end (min 15 min)
//   place       a task row dragged in from the panel
//   place-goal  a goal row from the panel (a goal block)
//   place-habit a habit row from the panel (one more instance this week)
//   place-block a project or goal row from the envelope rail (task-less)
//   move-habit  slide a PLANNED habit instance anywhere in its week; the
//               server owns the week edge and 409s a crossing. No resize.

import CoreGraphics
import Foundation

public struct TimelineDragSource: Sendable, Hashable {
    public enum Kind: String, Sendable, Hashable {
        case move, resize, place
        case placeGoal = "place-goal"
        case placeHabit = "place-habit"
        case placeBlock = "place-block"
        case moveHabit = "move-habit"
    }

    public enum Payload: Sendable, Hashable {
        case move(Placement)
        case resize(Placement)
        case place(TaskItem)
        case placeGoal(Goal)
        case placeHabit(HabitScore)
        /// `envelopeType` is `.project` or `.goal`.
        case placeBlock(envelopeType: EnvelopeType, envelopeID: String, title: String, durationMinutes: Int)
        case moveHabit(HabitInstance)
    }

    public var payload: Payload
    /// The ghost's colour (hex).
    public var color: String

    public init(_ payload: Payload, color: String) {
        self.payload = payload
        self.color = color
    }

    public var kind: Kind {
        switch payload {
        case .move: .move
        case .resize: .resize
        case .place: .place
        case .placeGoal: .placeGoal
        case .placeHabit: .placeHabit
        case .placeBlock: .placeBlock
        case .moveHabit: .moveHabit
        }
    }

    /// The ghost's title: the same name the block or row shows.
    public var label: String {
        switch payload {
        case .move(let p), .resize(let p): WeekDays.label(p)
        case .place(let t): t.title
        case .placeGoal(let g): g.title
        case .placeHabit(let h): h.title
        case .placeBlock(_, _, let title, _): title
        case .moveHabit(let hi): hi.habitTitle
        }
    }

    /// The length the ghost starts with.
    public var durationMinutes: Int {
        switch payload {
        case .move(let p), .resize(let p): p.durationMinutes
        case .place(let t): t.durationMinutes
        case .placeGoal(let g): g.minChunkMinutes ?? 60
        case .placeHabit(let h): h.durationMinutes
        case .placeBlock(_, _, _, let minutes): minutes
        case .moveHabit(let hi): hi.habitDuration
        }
    }

    /// Panel and rail drags have no origin block on the grid.
    public var isFromPanel: Bool {
        switch payload {
        case .place, .placeGoal, .placeHabit, .placeBlock: true
        case .move, .resize, .moveHabit: false
        }
    }

    /// The origin block's start, for grid-origin drags.
    var originStartAt: String? {
        switch payload {
        case .move(let p), .resize(let p): p.startAt
        case .moveHabit(let hi): hi.startAt
        default: nil
        }
    }

    // MARK: What may be dragged (WeekTimeline.tsx, WeekView.tsx)

    /// A placement's body. Every placement in the payload is movable.
    public static func move(_ p: Placement, meta: ProjectMeta) -> TimelineDragSource {
        TimelineDragSource(.move(p), color: meta.color(of: p.projectID))
    }

    /// A placement's bottom edge.
    public static func resize(_ p: Placement, meta: ProjectMeta) -> TimelineDragSource {
        TimelineDragSource(.resize(p), color: meta.color(of: p.projectID))
    }

    /// A habit instance's body: PLANNED only. Nil otherwise.
    public static func moveHabit(_ hi: HabitInstance, meta: ProjectMeta) -> TimelineDragSource? {
        guard hi.status == .planned else { return nil }
        return TimelineDragSource(.moveHabit(hi), color: meta.color(of: hi.projectID))
    }

    /// The drag a block starts: nil for meetings, logs, and habits that
    /// are not PLANNED. `onResizeHandle` picks resize on a placement.
    public static func block(
        _ block: TimelineBlock, onResizeHandle: Bool, meta: ProjectMeta
    ) -> TimelineDragSource? {
        switch block.source {
        case .placement(let p): onResizeHandle ? resize(p, meta: meta) : move(p, meta: meta)
        case .habit(let hi): moveHabit(hi, meta: meta)
        case .meeting, .log: nil
        }
    }

    /// A task row from the panel.
    public static func place(_ task: TaskItem, meta: ProjectMeta) -> TimelineDragSource {
        TimelineDragSource(.place(task), color: meta.rowColor(of: task.projectID))
    }

    /// A goal row from the panel: a `min_chunk_minutes` block, 60 by default.
    public static func placeGoal(_ goal: Goal, meta: ProjectMeta) -> TimelineDragSource {
        TimelineDragSource(.placeGoal(goal), color: meta.rowColor(of: goal.projectID))
    }

    /// A habit row from the panel. The panel offers it only while the
    /// habit is under its weekly target; the server 409s otherwise.
    public static func placeHabit(_ habit: HabitScore, meta: ProjectMeta) -> TimelineDragSource {
        TimelineDragSource(.placeHabit(habit), color: meta.rowColor(of: habit.projectID))
    }

    /// A project or goal row from the envelope rail: a task-less block.
    /// Nil for a habit row. A goal uses its minimum chunk, a project 60.
    public static func placeBlock(
        _ row: BudgetEnvelope, goalsByID: [Int: Goal], meta: ProjectMeta
    ) -> TimelineDragSource? {
        guard row.envelopeType == .project || row.envelopeType == .goal else { return nil }
        let goal = row.envelopeType == .goal ? Int(row.envelopeID).flatMap { goalsByID[$0] } : nil
        return TimelineDragSource(
            .placeBlock(
                envelopeType: row.envelopeType,
                envelopeID: row.envelopeID,
                title: row.title,
                durationMinutes: goal?.minChunkMinutes ?? PickerRows.projectBlockMinutes
            ),
            color: meta.rowColor(of: row.projectID)
        )
    }
}

/// The snapped preview of where a drag would land.
public struct TimelineDragGhost: Sendable, Hashable {
    public var kind: TimelineDragSource.Kind
    public var dayIndex: Int
    /// Minutes since local midnight, snapped.
    public var startMinutes: Int
    public var durationMinutes: Int
    public var label: String
    public var color: String
    /// False while the pointer is off the grid: nothing draws, a drop cancels.
    public var valid: Bool

    public var target: TimelineDropTarget {
        TimelineDropTarget(dayIndex: dayIndex, startMinutes: startMinutes, durationMinutes: durationMinutes)
    }
}

public struct TimelineDropTarget: Sendable, Hashable {
    public var dayIndex: Int
    public var startMinutes: Int
    public var durationMinutes: Int

    public init(dayIndex: Int, startMinutes: Int, durationMinutes: Int) {
        self.dayIndex = dayIndex
        self.startMinutes = startMinutes
        self.durationMinutes = durationMinutes
    }
}

/// How a drag ended.
public enum TimelineDragEnd: Sendable, Hashable {
    /// The pointer never left the threshold: this was a click.
    case click
    /// Escape, or released off the grid: nothing happens.
    case cancelled
    case drop(TimelineDragSource, TimelineDropTarget)

    /// A real drag ended: the release must not also count as a click on
    /// the day under it (the SPA swallows that one click, or every drop
    /// would open the picker).
    public var swallowsClick: Bool {
        if case .click = self { return false }
        return true
    }
}

/// One drag from pointer-down to release. Create on a primary-button
/// press, feed `move(to:grid:)`, then `end()` on release or `cancel()`
/// on Escape. Discard it afterwards.
public struct TimelineDragSession: Sendable, Hashable {
    public let source: TimelineDragSource
    public let zone: ViewerZone
    public let startPoint: CGPoint
    /// Pointer's distance below the origin block's top at pointer-down;
    /// 0 for a panel drag.
    public let grabOffsetY: CGFloat
    public private(set) var passedThreshold = false
    public private(set) var ghost: TimelineDragGhost?

    /// - Parameters:
    ///   - point: pointer-down position, grid coordinates.
    ///   - blockTop: the origin block's top edge in grid coordinates when
    ///     the view measured it; by default it is derived from the block's
    ///     start time. Ignored for panel drags.
    public init(
        source: TimelineDragSource,
        at point: CGPoint,
        grid: TimelineGrid,
        zone: ViewerZone = .current,
        blockTop: CGFloat? = nil
    ) {
        self.source = source
        self.zone = zone
        startPoint = point
        if source.isFromPanel {
            grabOffsetY = 0
        } else {
            let top = blockTop
                ?? source.originStartAt.flatMap { TimelineGeometry.timeToOffset($0, zone: zone) }.map { grid.bodyTop + $0 }
            grabOffsetY = top.map { point.y - $0 } ?? 0
        }
    }

    /// `dragging` in the SPA: true once a ghost exists. While true the
    /// data poll pauses and an empty-slot click is ignored.
    public var isDragging: Bool { ghost != nil }

    /// Pointer moved. Returns the ghost, nil while under the threshold.
    /// - Parameter visibleY: the part of the grid on screen, as a range
    ///   of grid y. The native grid scrolls under a pinned header, so
    ///   without it a pointer over the header, the plan bar or the
    ///   toolbar maps to an hour scrolled out of sight; the SPA scrolls
    ///   the page, where anything above the body is a cancel. Nil is an
    ///   unscrolled grid.
    @discardableResult
    public mutating func move(
        to point: CGPoint, grid: TimelineGrid, visibleY: ClosedRange<CGFloat>? = nil
    ) -> TimelineDragGhost? {
        if !passedThreshold {
            if abs(point.x - startPoint.x) < TimelineMetrics.dragThreshold,
               abs(point.y - startPoint.y) < TimelineMetrics.dragThreshold {
                return nil
            }
            passedThreshold = true
        }
        let pointer = grid.pointer(at: point)
        let dayEnd = TimelineGeometry.hourEnd * 60
        let snap = TimelineGeometry.snapMinutes

        var startMinutes: Int
        var durationMinutes: Int
        var dayIndex = pointer.dayIndex
        if case .resize(let p) = source.payload {
            // Resize never changes the start or the day.
            guard let start = zone.minutesOfDay(p.startAt), let day = zone.dayIndex(p.startAt) else { return ghost }
            startMinutes = start
            durationMinutes = TimelineGeometry.resizeDuration(pointerY: pointer.y, startMinutes: start)
            dayIndex = day
        } else {
            startMinutes = TimelineGeometry.offsetToMinutes(pointer.y - grabOffsetY)
            durationMinutes = source.durationMinutes
        }
        // Keep the block inside the visible day. A moved block keeps its
        // length even when that runs past 10 PM; a resize is cut there.
        startMinutes = min(startMinutes, dayEnd - snap)
        if startMinutes + durationMinutes > dayEnd, source.kind == .resize {
            durationMinutes = dayEnd - startMinutes
        }
        let onScreen = visibleY.map {
            point.y > $0.lowerBound - TimelineMetrics.dropSlackAbove
                && point.y < $0.upperBound + TimelineMetrics.dropSlackAbove
        } ?? true
        let valid = pointer.inGridX && pointer.y > -TimelineMetrics.dropSlackAbove
            && startMinutes >= TimelineGeometry.hourStart * 60 && onScreen
        let g = TimelineDragGhost(
            kind: source.kind, dayIndex: dayIndex, startMinutes: startMinutes, durationMinutes: durationMinutes,
            label: source.label, color: source.color, valid: valid
        )
        ghost = g
        return g
    }

    /// Pointer released.
    public func end() -> TimelineDragEnd {
        guard passedThreshold else { return .click }
        guard let ghost, ghost.valid else { return .cancelled }
        return .drop(source, ghost.target)
    }

    /// Escape: the drag ends with no drop, whatever the ghost showed.
    public func cancel() -> TimelineDragEnd {
        passedThreshold ? .cancelled : .click
    }
}
