// The timeline's interaction layer: selection, keyboard plans through the
// store, the empty-slot click, the drag origin, commands and the swipe.

import Foundation
import CoreGraphics
import Testing
import CalendromeKit
@testable import CalendromeUI

@MainActor
@Suite struct TimelineTests {
    /// A loaded fixture context with a 744pt grid registered at (300, 100).
    private func loaded(features: Bool = false) async throws -> (AppContext, TimelineInteraction, TimelineGrid) {
        let context = try AppContext.fixtures(registersFeatures: features)
        await context.store.refetch()
        let model = try #require(context.store.timelineModel())
        let grid = TimelineGrid(width: 744, showsAgentLane: model.showsAgentLane)
        context.drag.registerGrid(frame: CGRect(x: 300, y: 100, width: 744, height: grid.height), grid: grid)
        return (context, TimelineInteraction.of(context), grid)
    }

    private func movable(_ context: AppContext) throws -> TimelineBlock {
        let model = try #require(context.store.timelineModel())
        return try #require(model.days.flatMap(\.blocks).first { $0.kind == .placement && $0.isDraggable })
    }

    @Test func oneInteractionPerContext() async throws {
        let (context, interaction, _) = try await loaded()
        #expect(TimelineInteraction.of(context) === interaction)
        let other = try AppContext.fixtures(registersFeatures: false)
        #expect(TimelineInteraction.of(other) !== interaction)
    }

    @Test func tabWalksTheBlocksAndSelectionClosesThePicker() async throws {
        let (context, interaction, _) = try await loaded()
        #expect(interaction.selectedBlock == nil)
        #expect(interaction.selectAdjacent())
        let first = try #require(interaction.selectedID)
        #expect(interaction.selectAdjacent())
        #expect(interaction.selectedID != first)
        #expect(interaction.selectAdjacent(backwards: true))
        #expect(interaction.selectedID == first)
        #expect(interaction.focusRequests == 3)
        interaction.deselect()
        #expect(interaction.selectedBlock == nil)
        _ = context
    }

    @Test func aNudgeRunsItsPlanThroughTheStore() async throws {
        let (context, interaction, _) = try await loaded()
        let block = try movable(context)
        interaction.select(block)
        let plan = try #require(interaction.nudgePlan(.later))
        // The same plan a drag to that slot makes: patch, request, undo.
        #expect(plan.optimistic != nil)
        #expect(interaction.nudge(.later))
        // The write went out and was toasted (the optimistic overlay
        // mid-request is covered in AppStoreTests).
        await eventually("the nudge was never toasted") { !context.toasts.toasts.isEmpty }
        // The selection follows the block: its id does not change with its time.
        #expect(interaction.selectedBlock?.id == block.id)
    }

    @Test func returnAndDeleteNeedABlockThatTakesThem() async throws {
        let (context, interaction, _) = try await loaded()
        #expect(!interaction.performPrimary())
        #expect(!interaction.remove())
        #expect(!interaction.nudge(.later))

        let model = try #require(context.store.timelineModel())
        let meeting = try #require(model.days.flatMap(\.blocks).first { $0.kind == .meeting })
        #expect(interaction.nudgePlan(.later, for: meeting) == nil)
        #expect(!interaction.remove(meeting))

        let block = try movable(context)
        interaction.select(block)
        #expect(interaction.remove())
        #expect(interaction.selectedID == nil)
    }

    @Test func anEmptyClickOpensThePickerAndABlockClickDoesNot() async throws {
        let (context, interaction, grid) = try await loaded()
        let model = try #require(context.store.timelineModel())
        // Sunday 20:00 is empty in the demo's work view.
        let empty = CGPoint(
            x: grid.dayX(6) + 20, y: grid.bodyTop + TimelineGeometry.minutesToOffset(20 * 60) + 2
        )
        interaction.select(try movable(context))
        #expect(interaction.emptyClick(at: empty, model: model, grid: grid))
        #expect(interaction.selectedID == nil)
        let anchor = try #require(context.picker.anchor)
        #expect(anchor.dayIndex == 6)
        #expect(anchor.startMinutes == 20 * 60)
        #expect(context.picker.windowPoint == CGPoint(x: 300 + empty.x, y: 100 + empty.y))

        // A click that lands on a block closes it instead.
        let block = try movable(context)
        let frame = grid.frame(of: block)
        #expect(!interaction.emptyClick(at: CGPoint(x: frame.midX, y: frame.midY), model: model, grid: grid))
        #expect(!context.picker.isOpen)
    }

    @Test func theDragOriginIsABlockOfTheGridNeverAPanelRow() async throws {
        let (context, interaction, _) = try await loaded()
        let placement = try #require(context.store.filteredWeek?.placements.first)
        let source = TimelineDragSource.move(placement, meta: context.store.meta)
        #expect(context.drag.begin(source, at: CGPoint(x: 400, y: 300)))
        context.drag.move(to: CGPoint(x: 420, y: 360))
        #expect(context.drag.isDragging)
        interaction.draggingChanged(true)
        #expect(interaction.dragOrigin == source)
        context.drag.cancel()
        interaction.draggingChanged(false)
        #expect(interaction.dragOrigin == nil)

        let task = try #require(context.store.tasks.value?.first)
        #expect(context.drag.begin(.place(task, meta: context.store.meta), at: CGPoint(x: 1100, y: 200)))
        context.drag.move(to: CGPoint(x: 500, y: 400))
        interaction.draggingChanged(true)
        #expect(interaction.dragOrigin == nil)
        context.drag.cancel()
    }

    @Test func theCommandsActOnTheSelection() async throws {
        let (context, interaction, _) = try await loaded(features: true)
        #expect(!context.commands.perform("timeline.nudge.later"))
        #expect(!context.commands.perform("timeline.remove"))
        #expect(context.commands.perform("timeline.selectNext"))
        #expect(interaction.selectedID != nil)
        interaction.select(try movable(context))
        #expect(context.commands.perform("timeline.nudge.nextDay") || context.commands.perform("timeline.nudge.previousDay"))
        #expect(context.commands.perform("timeline.deselect"))
        #expect(interaction.selectedID == nil)
        context.router.go(.budget)
        #expect(!context.commands.perform("timeline.selectNext"))
    }

    @Test func theBodyGeometryRoundTrips() {
        let geometry = TimelineBodyGeometry(grid: TimelineGrid(width: 744))
        let point = CGPoint(x: 120, y: 333)
        let rect = geometry.rect(CGRect(origin: geometry.gridPoint(point), size: .zero))
        #expect(rect.origin == point)
        // The body starts `topInset` above 07:00, the grid frame a header higher.
        let frame = geometry.gridFrame(bodyFrame: CGRect(x: 50, y: 200, width: 744, height: geometry.size.height))
        #expect(frame.minY + geometry.grid.bodyTop == 200 + TimelineBodyGeometry.topInset)
        #expect(frame.height == geometry.grid.height)
    }

    @Test func aSwipeFiresOncePerGestureAndOnlyWhenHorizontal() {
        var tracker = SwipeTracker()
        tracker.begin()
        #expect(tracker.add(dx: -40, dy: 2) == nil)
        #expect(tracker.add(dx: -40, dy: 2) == 1) // fingers left: next week
        #expect(tracker.add(dx: -200, dy: 0) == nil)
        tracker.begin()
        #expect(tracker.add(dx: 90, dy: 5) == -1)
        tracker.begin()
        #expect(tracker.add(dx: 80, dy: 60) == nil) // a diagonal scroll
        tracker.end()
        #expect(tracker.add(dx: 300, dy: 0) == nil)
    }
}
