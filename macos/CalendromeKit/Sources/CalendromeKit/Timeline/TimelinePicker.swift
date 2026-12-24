// Port of the click-an-empty-slot path in src/gui/app/components/
// WeekTimeline.tsx (onEmptyClick) and WeekView.tsx (picker state, slot
// highlight, the four onPick handlers). The picker's rows and filter
// (lib/picker-rows.ts) belong to the panel; this is the timeline's half:
// where the picker anchors and what a pick places.

import CoreGraphics
import Foundation

/// Where a click on empty space opened the picker.
public struct TimelinePickerAnchor: Sendable, Hashable {
    public var dayIndex: Int
    /// Snapped minutes since local midnight.
    public var startMinutes: Int
    /// The click position, for placing the popover.
    public var point: CGPoint
    /// `Oct 14`.
    public var dayLabel: String
    /// `9:00 AM`.
    public var timeLabel: String

    public func target(durationMinutes: Int) -> TimelineDropTarget {
        TimelineDropTarget(dayIndex: dayIndex, startMinutes: startMinutes, durationMinutes: durationMinutes)
    }
}

/// A picked row.
public enum TimelinePickerChoice: Sendable, Hashable {
    case task(TaskItem)
    case goal(Goal)
    case habit(HabitScore)
    /// A task-less block against a project.
    case project(projectID: String, name: String)

    /// The length it places at; also the slot preview while highlighted.
    public var durationMinutes: Int {
        switch self {
        case .task(let t): t.durationMinutes
        case .goal(let g): g.minChunkMinutes ?? 60
        case .habit(let h): h.durationMinutes
        case .project: TimelinePicker.projectBlockMinutes
        }
    }
}

public enum TimelinePicker {
    /// picker-rows.ts `PROJECT_BLOCK_MINUTES`: a task-less project block.
    public static let projectBlockMinutes = 60

    /// A click at `point` (grid coordinates). Nil unless it landed on
    /// genuinely empty space: blocks handle their own clicks, the agent
    /// lane takes none, and a drag in progress opens nothing.
    public static func anchor(
        at point: CGPoint, model: TimelineModel, grid: TimelineGrid, isDragging: Bool = false
    ) -> TimelinePickerAnchor? {
        guard !isDragging, case .empty(let dayIndex, let startMinutes) = model.hitTest(point, grid: grid) else {
            return nil
        }
        let date = model.days[dayIndex].date
        let iso = model.zone.localDateTimeISO(date, minutes: startMinutes)
        return TimelinePickerAnchor(
            dayIndex: dayIndex,
            startMinutes: startMinutes,
            point: point,
            dayLabel: TimelineFormat.date(date),
            timeLabel: iso.map { TimelineFormat.time($0, zone: model.zone) } ?? ""
        )
    }

    /// The slot preview (#177): the clicked slot at the highlighted row's
    /// duration. Nil with no picker open or no row highlighted.
    public static func slotHighlight(
        anchor: TimelinePickerAnchor?, highlightedDuration: Int?
    ) -> TimelineSlotHighlight? {
        guard let anchor, let duration = highlightedDuration else { return nil }
        return TimelineSlotHighlight(dayIndex: anchor.dayIndex, startMinutes: anchor.startMinutes, durationMinutes: duration)
    }
}
