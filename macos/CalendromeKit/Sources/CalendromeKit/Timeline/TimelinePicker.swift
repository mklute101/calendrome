// Port of the click-an-empty-slot path in src/gui/app/components/
// WeekTimeline.tsx (onEmptyClick) and WeekView.tsx (picker state, slot
// highlight, the four onPick handlers). The picker's rows and filter
// (lib/picker-rows.ts) are in Panels/PickerRows.swift; this is the
// timeline's half: where the picker anchors. `TimelinePlanner.pick`
// turns a picked row into its plan.

import CoreGraphics
import Foundation

/// Where a click on empty space opened the picker.
public struct TimelinePickerAnchor: Sendable, Hashable {
    public var dayIndex: Int
    /// Snapped minutes since local midnight.
    public var startMinutes: Int
    /// The click position, for placing the popover.
    public var point: CGPoint
    /// The slot a pick places at: day, start instant and the picker's heading labels.
    public var slot: PlaceSlot

    public init(dayIndex: Int, startMinutes: Int, point: CGPoint, slot: PlaceSlot) {
        self.dayIndex = dayIndex
        self.startMinutes = startMinutes
        self.point = point
        self.slot = slot
    }

    /// `Oct 14`.
    public var dayLabel: String { slot.dayLabel }
    /// `9:00 AM`.
    public var timeLabel: String { slot.timeLabel }

    public func target(durationMinutes: Int) -> TimelineDropTarget {
        TimelineDropTarget(dayIndex: dayIndex, startMinutes: startMinutes, durationMinutes: durationMinutes)
    }
}

public enum TimelinePicker {
    /// A click at `point` (grid coordinates). Nil unless it landed on
    /// genuinely empty space: blocks handle their own clicks, the agent
    /// lane takes none, and a drag in progress opens nothing.
    public static func anchor(
        at point: CGPoint, model: TimelineModel, grid: TimelineGrid, isDragging: Bool = false
    ) -> TimelinePickerAnchor? {
        guard !isDragging, case .empty(let dayIndex, let startMinutes) = model.hitTest(point, grid: grid) else {
            return nil
        }
        guard let slot = PlaceSlot(day: model.days[dayIndex].date, startMinutes: startMinutes, zone: model.zone) else {
            return nil
        }
        return TimelinePickerAnchor(dayIndex: dayIndex, startMinutes: startMinutes, point: point, slot: slot)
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
