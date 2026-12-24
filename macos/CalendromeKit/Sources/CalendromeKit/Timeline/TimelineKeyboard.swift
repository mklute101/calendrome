// No React source: the SPA has no keyboard or context-menu path on the
// timeline. These are the native equivalents, built on the same plans a
// drag makes: a nudge is a one-snap move or resize, Return is the block's
// first hover action, Delete takes the block off the calendar.

import CoreGraphics
import Foundation

/// One snap step (15 minutes) or one day, applied to a selected block.
public enum TimelineNudge: String, Sendable, Hashable, CaseIterable {
    case earlier, later, previousDay, nextDay, shorter, longer

    /// Menu title.
    public var title: String {
        switch self {
        case .earlier: "Move 15 Minutes Earlier"
        case .later: "Move 15 Minutes Later"
        case .previousDay: "Move to Previous Day"
        case .nextDay: "Move to Next Day"
        case .shorter: "Shorten by 15 Minutes"
        case .longer: "Lengthen by 15 Minutes"
        }
    }

    public var isResize: Bool { self == .shorter || self == .longer }
}

extension TimelineBlockAction {
    /// Menu title (the hover button shows `glyph`, its tooltip `help`).
    public var title: String {
        switch self {
        case .confirm: "Confirm"
        case .skip, .skipHabit: "Skip"
        case .completeHabit: "Done"
        }
    }
}

extension TimelineBlock {
    /// The `! ` the stylesheet puts before a title that needs review; it
    /// is drawn in its own colour.
    public var reviewMark: String? { needsReview ? Copy.Compact.overduePrefix : nil }

    /// The title without the review mark: prefix, then title.
    public var titleText: String { (titlePrefix ?? "") + title }

    /// Something the keyboard and the context menu can act on.
    public var isSelectable: Bool { isDraggable || !actions.isEmpty }

    /// Delete has something to do: placements and PLANNED habit instances.
    public var isRemovable: Bool {
        switch source {
        case .placement: true
        case .habit(let hi): hi.status == .planned
        case .meeting, .log: false
        }
    }

    /// Menu title of the remove action, nil when there is none. A task's
    /// placement goes back to the panel; anything else is deleted.
    public var removeTitle: String? {
        guard isRemovable else { return nil }
        if case .placement(let p) = source, (p.taskID ?? 0) == 0 { return "Remove Block" }
        return "Unplace"
    }
}

extension TimelinePlanner {
    /// The plan for one nudge of a block, nil when the block cannot take
    /// it: not draggable, not resizable, or the step would leave the
    /// week, the visible hours or the 15-minute minimum.
    public static func nudge(
        _ block: TimelineBlock, _ nudge: TimelineNudge, days: [DayBucket], zone: ViewerZone = .current
    ) -> TimelinePlan? {
        guard block.isDraggable, !nudge.isResize || block.isResizable,
              let source = TimelineDragSource.block(block, onResizeHandle: nudge.isResize, meta: ProjectMeta()),
              let startISO = source.originStartAt,
              let start = zone.minutesOfDay(startISO), let day = zone.dayIndex(startISO)
        else { return nil }
        let snap = TimelineGeometry.snapMinutes
        let dayStart = TimelineGeometry.hourStart * 60
        let dayEnd = TimelineGeometry.hourEnd * 60
        var target = TimelineDropTarget(dayIndex: day, startMinutes: start, durationMinutes: source.durationMinutes)
        switch nudge {
        case .earlier: target.startMinutes -= snap
        case .later: target.startMinutes += snap
        case .previousDay: target.dayIndex -= 1
        case .nextDay: target.dayIndex += 1
        case .shorter: target.durationMinutes -= snap
        case .longer: target.durationMinutes += snap
        }
        guard days.indices.contains(target.dayIndex),
              target.startMinutes >= dayStart, target.startMinutes <= dayEnd - snap,
              target.durationMinutes >= snap,
              !nudge.isResize || target.startMinutes + target.durationMinutes <= dayEnd
        else { return nil }
        return drop(source, at: target, days: days, zone: zone)
    }

    /// Return on a selected block: its first action (confirm, or habit done).
    public static func primary(_ block: TimelineBlock) -> TimelinePlan? {
        block.actions.first.flatMap { action($0, on: block) }
    }

    /// Delete on a selected block. A task's placement is unplaced (the
    /// task returns to the panel; undo re-places it at the same span); a
    /// goal or task-less block is skipped, which deletes it; a PLANNED
    /// habit instance is unplaced, the server deciding whether it may be.
    public static func remove(_ block: TimelineBlock) -> TimelinePlan? {
        switch block.source {
        case .placement(let p):
            guard let taskID = p.taskID, taskID != 0 else { return skip(p) }
            return TimelinePlan(
                request: .unplaceTask(id: taskID), optimistic: nil, warning: nil,
                message: Copy.Toast.unplaced(WeekDays.label(p)),
                undo: .request(.placeTask(taskID: taskID, start: p.startAt, end: p.endAt))
            )
        case .habit(let hi):
            guard hi.status == .planned else { return nil }
            return TimelinePlan(
                request: .unplaceHabitInstance(id: hi.id), optimistic: nil, warning: nil,
                message: Copy.Toast.unplaced(hi.habitTitle),
                undo: .request(.placeHabitInstance(habitID: hi.habitID, start: hi.startAt))
            )
        case .meeting, .log:
            return nil
        }
    }
}

extension TimelineModel {
    /// Every block the keyboard can select, in reading order: day, then
    /// start, then paint order.
    public var selectableBlocks: [TimelineBlock] {
        days.flatMap { day in
            day.blocks.enumerated()
                .filter { $0.element.isSelectable }
                .sorted { ($0.element.top, $0.offset) < ($1.element.top, $1.offset) }
                .map(\.element)
        }
    }

    public func block(id: String?) -> TimelineBlock? {
        guard let id else { return nil }
        for day in days {
            if let block = day.blocks.first(where: { $0.id == id }) { return block }
        }
        return nil
    }

    /// The block Tab moves the selection to, wrapping; the first (or
    /// last) one with nothing selected. Nil when nothing is selectable.
    public func selection(after id: String?, backwards: Bool = false) -> TimelineBlock? {
        let all = selectableBlocks
        guard !all.isEmpty else { return nil }
        guard let index = all.firstIndex(where: { $0.id == id }) else { return backwards ? all.last : all.first }
        return all[(index + (backwards ? all.count - 1 : 1)) % all.count]
    }
}

extension Copy {
    /// Strings only the native timeline has: accessibility labels, menu
    /// and command titles. The SPA's own are in `Copy.Compact`, `Copy.Toast`.
    public enum Timeline {
        public static let gridLabel = "Week timeline"
        public static let todaySuffix = "today"
        /// WeekTimeline.tsx: the lane's `aria-label`.
        public static func agentLaneLabel(_ day: String) -> String { "Agent lane, \(day)" }
        /// WeekTimeline.tsx: the resize handle's `title`.
        public static let resizeHelp = "Drag to resize"
        /// WeekTimeline.tsx: `<span class="feeds">`.
        public static let feedsArrow = "→"
        public static let deadlinesLabel = "Deadlines this week"
        public static let moveMenu = "Move"
        public static let selectNext = "Select Next Block"
        public static let selectPrevious = "Select Previous Block"
        public static let deselect = "Deselect Block"
        public static func selected(_ action: String) -> String { "\(action) Selected Block" }
        public static let selectedSubtitle = "Acts on the block selected in the timeline"
    }
}
