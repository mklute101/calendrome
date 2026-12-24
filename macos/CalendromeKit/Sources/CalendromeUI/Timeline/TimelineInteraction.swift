// Replaces the view-local state of components/WeekTimeline.tsx (CSS
// :hover) and adds what only the native timeline has: a selected block
// the keyboard, the context menu and the commands act on.

import SwiftUI
import AppKit
import Observation
import CalendromeKit

/// The timeline's own UI state, one per `AppContext`. Everything it does
/// to the data is a Kit plan run through the store.
@MainActor
@Observable
public final class TimelineInteraction {
    /// The block the keyboard acts on (`TimelineBlock.id`).
    public var selectedID: String?
    /// Draws a block as hovered without a pointer: snapshots and tests.
    public var forcedHoverID: String?
    /// The block a grid drag came from, set once the drag passes its
    /// threshold. The week layer reads this and never the coordinator's
    /// per-event state, so a pointer move redraws the ghost layer only.
    public private(set) var dragOrigin: TimelineDragSource?
    /// Bumped to ask the view to take keyboard focus.
    public private(set) var focusRequests = 0

    @ObservationIgnored private weak var context: AppContext?

    init(context: AppContext) {
        self.context = context
    }

    // MARK: One per context

    private static let table = NSMapTable<AppContext, TimelineInteraction>.weakToStrongObjects()

    /// The interaction state of a context's timeline.
    public static func of(_ context: AppContext) -> TimelineInteraction {
        if let existing = table.object(forKey: context) { return existing }
        let made = TimelineInteraction(context: context)
        table.setObject(made, forKey: context)
        return made
    }

    // MARK: Model

    private var store: AppStore? { context?.store }

    private var model: TimelineModel? { store?.timelineModel() }

    public var selectedBlock: TimelineBlock? {
        guard let selectedID else { return nil }
        return model?.block(id: selectedID)
    }

    // MARK: Selection

    public func select(_ block: TimelineBlock) {
        guard block.isSelectable else { return }
        if selectedID != block.id { selectedID = block.id }
        context?.picker.close()
        focusRequests += 1
    }

    public func deselect() {
        if selectedID != nil { selectedID = nil }
    }

    /// Tab and Shift-Tab. False when the week has nothing selectable.
    @discardableResult
    public func selectAdjacent(backwards: Bool = false) -> Bool {
        guard let next = model?.selection(after: selectedID, backwards: backwards) else { return false }
        select(next)
        return true
    }

    // MARK: Plans

    public func run(_ plan: TimelinePlan?) {
        guard let plan, let store else { return }
        Task { await store.run(plan) }
    }

    /// A hover button, a menu item, an accessibility action.
    public func perform(_ action: TimelineBlockAction, on block: TimelineBlock) {
        run(TimelinePlanner.action(action, on: block))
    }

    public func nudgePlan(_ nudge: TimelineNudge, for block: TimelineBlock? = nil) -> TimelinePlan? {
        guard let store, let block = block ?? selectedBlock, let days = store.dayBuckets else { return nil }
        return TimelinePlanner.nudge(block, nudge, days: days, zone: store.zone)
    }

    /// Arrow keys. False when the block cannot take the step.
    @discardableResult
    public func nudge(_ nudge: TimelineNudge, block: TimelineBlock? = nil) -> Bool {
        guard let plan = nudgePlan(nudge, for: block) else { return false }
        run(plan)
        return true
    }

    /// Return: confirm, or habit done.
    @discardableResult
    public func performPrimary() -> Bool {
        guard let plan = selectedBlock.flatMap(TimelinePlanner.primary) else { return false }
        run(plan)
        return true
    }

    /// Delete.
    @discardableResult
    public func remove(_ block: TimelineBlock? = nil) -> Bool {
        guard let target = block ?? selectedBlock, let plan = TimelinePlanner.remove(target) else { return false }
        if target.id == selectedID { selectedID = nil }
        run(plan)
        return true
    }

    // MARK: Empty-slot click

    /// A click on the grid at `point` (grid coordinates). Opens the place
    /// picker when it landed on empty space.
    @discardableResult
    public func emptyClick(at point: CGPoint, model: TimelineModel, grid: TimelineGrid) -> Bool {
        guard let context else { return false }
        deselect()
        focusRequests += 1
        guard let anchor = TimelinePicker.anchor(at: point, model: model, grid: grid, isDragging: context.drag.isDragging),
              let frame = context.drag.gridFrame
        else {
            context.picker.close()
            return false
        }
        context.picker.open(anchor, at: CGPoint(x: frame.minX + point.x, y: frame.minY + point.y))
        return true
    }

    // MARK: Drag origin

    /// The ghost layer reports the coordinator's `isDragging` edges.
    func draggingChanged(_ dragging: Bool) {
        let origin = dragging ? context?.drag.source : nil
        let next = origin?.isFromPanel == false ? origin : nil
        if dragOrigin != next { dragOrigin = next }
    }
}
