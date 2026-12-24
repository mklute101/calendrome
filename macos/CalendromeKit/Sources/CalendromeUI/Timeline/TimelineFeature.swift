// The Timeline directory's hook into the app: commands and snapshot entries.
// Owner: the timeline agent. Core calls `register` once per AppContext.

import SwiftUI
import CalendromeKit

@MainActor
public enum TimelineFeature {
    /// Commands on the selected block, for the Week menu, the palette,
    /// deep links and scripts. Plain keys (arrows, Return, Delete, Tab, T)
    /// are handled by the focused timeline, not by menu shortcuts, so they
    /// never steal typing from a field or the terminal.
    public static func register(in context: AppContext) {
        let interaction = TimelineInteraction.of(context)
        let onTimeline: @MainActor () -> Bool = { [weak context] in
            context?.router.destination == .timeline
        }
        let subtitle = Copy.Timeline.selectedSubtitle

        context.commands.register([
            AppCommand(
                id: "timeline.selectNext", title: Copy.Timeline.selectNext, symbol: "arrow.right.square",
                group: .week, order: 200, isEnabled: onTimeline,
                action: { interaction.selectAdjacent() }
            ),
            AppCommand(
                id: "timeline.selectPrevious", title: Copy.Timeline.selectPrevious, symbol: "arrow.left.square",
                group: .week, order: 201, isEnabled: onTimeline,
                action: { interaction.selectAdjacent(backwards: true) }
            ),
            AppCommand(
                id: "timeline.deselect", title: Copy.Timeline.deselect,
                group: .none, isEnabled: { onTimeline() && interaction.selectedID != nil },
                action: { interaction.deselect() }
            ),
            AppCommand(
                id: "timeline.primary", title: Copy.Timeline.selected(TimelineBlockAction.confirm.title),
                subtitle: subtitle, symbol: "checkmark.circle",
                group: .week, order: 210, shortcut: KeyboardShortcut(.return, modifiers: .command),
                isEnabled: { onTimeline() && interaction.selectedBlock?.actions.isEmpty == false },
                action: { interaction.performPrimary() }
            ),
            AppCommand(
                id: "timeline.skip", title: Copy.Timeline.selected(TimelineBlockAction.skip.title),
                subtitle: subtitle, symbol: "xmark.circle",
                group: .week, order: 211,
                isEnabled: { onTimeline() && (interaction.selectedBlock?.actions.count ?? 0) > 1 },
                action: {
                    guard let block = interaction.selectedBlock, block.actions.count > 1 else { return }
                    interaction.perform(block.actions[1], on: block)
                }
            ),
            AppCommand(
                id: "timeline.remove", title: Copy.Timeline.selected("Unplace"),
                subtitle: subtitle, symbol: "eject",
                group: .week, order: 212, shortcut: KeyboardShortcut(.delete, modifiers: .command),
                isEnabled: { onTimeline() && interaction.selectedBlock?.isRemovable == true },
                action: { interaction.remove() }
            ),
        ])
        for (index, nudge) in TimelineNudge.allCases.enumerated() {
            context.commands.register(AppCommand(
                id: "timeline.nudge.\(nudge.rawValue)", title: nudge.title, subtitle: subtitle,
                group: .week, order: 300 + index,
                isEnabled: { onTimeline() && interaction.nudgePlan(nudge) != nil },
                action: { interaction.nudge(nudge) }
            ))
        }
    }

    /// Snapshot entries for `calendrome-snap`.
    public static var snapshots: [SnapshotEntry] {
        let size = CGSize(width: 1100, height: 980)
        return [
            SnapshotEntry(
                name: "timeline", summary: "The week timeline alone, demo week, work view", size: size
            ) { _ in WeekTimelineView() },
            SnapshotEntry(
                name: "timeline/all", summary: "Every category: habits, personal goals, the agent lane", size: size,
                prepare: { $0.store.categoryView = .all }
            ) { _ in WeekTimelineView() },
            SnapshotEntry(
                name: "timeline/drag-ghost", summary: "A placement dragged to Wednesday 2pm: ghost, dimmed origin",
                size: size,
                afterLayout: { context in
                    guard let placement = context.store.filteredWeek?.placements.first,
                          let from = blockPoint(placement.startAt, in: context),
                          let to = context.drag.windowPoint(dayIndex: 2, minutes: 14 * 60)
                    else { return }
                    context.drag.begin(.move(placement, meta: context.store.meta), at: from)
                    context.drag.move(to: CGPoint(x: to.x, y: to.y + 7))
                }
            ) { _ in WeekTimelineView() },
            SnapshotEntry(
                name: "timeline/panel-drag", summary: "A task row from the panel over Thursday 10:30", size: size,
                afterLayout: { context in
                    guard let task = context.store.tasks.value?.first(where: { $0.status != .scheduled })
                            ?? context.store.tasks.value?.first,
                          let to = context.drag.windowPoint(dayIndex: 3, minutes: 10 * 60 + 30),
                          let frame = context.drag.gridFrame
                    else { return }
                    context.drag.begin(.place(task, meta: context.store.meta), at: CGPoint(x: frame.maxX + 40, y: 120))
                    context.drag.move(to: CGPoint(x: to.x, y: to.y + 1))
                }
            ) { _ in WeekTimelineView() },
            SnapshotEntry(
                name: "timeline/resize-ghost", summary: "A placement's bottom edge dragged an hour later", size: size,
                afterLayout: { context in
                    guard let placement = context.store.filteredWeek?.placements.first,
                          let from = blockPoint(placement.startAt, in: context, minutes: placement.durationMinutes, dy: -3)
                    else { return }
                    context.drag.begin(.resize(placement, meta: context.store.meta), at: from)
                    context.drag.move(to: CGPoint(x: from.x, y: from.y + 63))
                }
            ) { _ in WeekTimelineView() },
            SnapshotEntry(
                name: "timeline/picker-anchor", summary: "An empty-slot click on Wednesday 4pm: the slot highlight at 90 minutes",
                size: size,
                afterLayout: { context in
                    guard let model = context.store.timelineModel(), let grid = context.drag.grid else { return }
                    let point = CGPoint(
                        x: grid.dayX(2) + grid.columnWidth / 2,
                        y: grid.bodyTop + TimelineGeometry.minutesToOffset(16 * 60) + 2
                    )
                    TimelineInteraction.of(context).emptyClick(at: point, model: model, grid: grid)
                    context.picker.highlightedDuration = 90
                }
            ) { _ in WeekTimelineView() },
            SnapshotEntry(
                name: "timeline/hover", summary: "Hover actions and the resize grip on a placement", size: size,
                afterLayout: { context in
                    let model = context.store.timelineModel()
                    let block = model?.days.flatMap(\.blocks).last { $0.kind == .placement && $0.height >= 40 }
                    TimelineInteraction.of(context).forcedHoverID = block?.id
                }
            ) { _ in WeekTimelineView() },
            SnapshotEntry(
                name: "timeline/hover-habit", summary: "Hover actions on a planned habit instance", size: size,
                prepare: { $0.store.categoryView = .all },
                afterLayout: { context in
                    let model = context.store.timelineModel()
                    let block = model?.days.flatMap(\.blocks).first { $0.kind == .habit && !$0.actions.isEmpty }
                    TimelineInteraction.of(context).forcedHoverID = block?.id
                }
            ) { _ in WeekTimelineView() },
            SnapshotEntry(
                name: "timeline/selected", summary: "A block selected for the keyboard", size: size,
                afterLayout: { context in TimelineInteraction.of(context).selectAdjacent() }
            ) { _ in WeekTimelineView() },
            SnapshotEntry(
                name: "timeline/agent-lane", summary: "The read-only agent lane, close up",
                size: CGSize(width: 900, height: 700),
                prepare: { $0.store.categoryView = .all }
            ) { _ in WeekTimelineView() },
            SnapshotEntry(
                name: "timeline/narrow", summary: "Narrow columns: short day labels, truncated titles",
                size: CGSize(width: 620, height: 700)
            ) { _ in WeekTimelineView() },
            SnapshotEntry(
                name: "timeline/empty", summary: "A week with nothing in it", size: CGSize(width: 1100, height: 700),
                fixtureSet: "empty"
            ) { _ in WeekTimelineView() },
            SnapshotEntry(
                name: "timeline/evening", summary: "Opened at 6:40pm: scrolled so the now-line is in view",
                size: CGSize(width: 1100, height: 620),
                makeContext: {
                    // Fri 2026-10-16 18:40 New York.
                    try AppContext.fixtures(now: Date(timeIntervalSince1970: 1_792_190_400))
                }
            ) { _ in WeekTimelineView() },
        ]
    }

    /// The window point a script or snapshot grabs a block at.
    private static func blockPoint(
        _ iso: String, in context: AppContext, minutes extra: Int = 0, dy: CGFloat = 6
    ) -> CGPoint? {
        let zone = context.store.zone
        guard let day = zone.dayIndex(iso), let minutes = zone.minutesOfDay(iso),
              let point = context.drag.windowPoint(dayIndex: day, minutes: minutes + extra)
        else { return nil }
        return CGPoint(x: point.x, y: point.y + dy)
    }
}
