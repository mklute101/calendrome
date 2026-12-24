# Timeline

The week timeline's logic with no view code: Foundation and CoreGraphics
only. A SwiftUI view renders `TimelineModel`, feeds pointer positions to
`TimelineDragSession`, and hands the resulting `TimelinePlan` to
`TimelineMutation.run`. It decides nothing itself.

Ported from `src/gui/app/`: `components/WeekTimeline.tsx`,
`components/WeekView.tsx`, `hooks/useTimelineDrag.ts`, `hooks/useNow.ts`,
`lib/geometry.ts`, `lib/clock.ts`, `lib/block-content.ts`,
`lib/agent-lane.ts`. Each Swift file names its source in its header.

Shared with the panels, in `../Shared/` and `../Design/`: `ViewerZone` and
`Format` (`lib/dates.ts`, the JS `Date` rules), `WeekDays` and `DayBucket`
(`lib/weekdays.ts`), `EnvState` and `EnvelopeStateLookup`
(`lib/envelope-state.ts`), `ProjectMeta` (`lib/colors.ts`), `CategoryView`,
`APICall` / `APICallResult`, `Mutation`, `ToastSpec`, `Copy`.

## Coordinates

Grid coordinates: origin at the top-left of the grid (the SPA's
`.timeline-container`), x right, y down, in points. The hour gutter is
the first 44pt; each day column starts with a 34pt header; the timeline
body below it is 900pt tall (07:00 to 22:00 at 60pt an hour).
`TimelineGrid(width:showsAgentLane:)` turns the measured width into
every frame. Pass `model.showsAgentLane`.

## What a view calls

Render:

```swift
let meta = ProjectMeta(projects: projects)                  // /api/projects
let model = TimelineModel(payload: week, meta: meta, weekStart: monday,
                          view: .work, now: now, zone: .current,
                          dragOrigin: session?.isDragging == true ? session?.source : nil)
let grid = TimelineGrid(width: size.width, showsAgentLane: model.showsAgentLane)

model.hourLabels                     // gutter text and y
model.deadlines                      // markers above the grid
for day in model.days {
    day.header                       // "Mon Oct 12", "7.5h", agent hours
    day.isToday, day.nowLineTop      // grid.nowLineFrame(day:top:)
    for block in day.blocks {        // already in paint order, back to front
        grid.frame(of: block)
        block.displayTitle, block.meta, block.content, block.chip
        block.state, block.stripe, block.stripeWidth, block.opacity
        block.projectColor, block.fed, block.needsReview
        block.actions                // hover buttons, with glyph + help
    }
    for box in day.lane { grid.frame(of: box, day: day.index) }   // read-only
}
```

`payload` is the unfiltered `/api/week` response with any optimistic
patch applied. `now` comes from `TimelineClock` (a tick on each minute
boundary; call `wake()` when the window becomes active), not from a
render-time `Date()`.

Drag (primary button only):

```swift
// pointer down on a block
if case .block(let block, let onHandle) = model.hitTest(point, grid: grid),
   let source = TimelineDragSource.block(block, onResizeHandle: onHandle, meta: meta) {
    session = TimelineDragSession(source: source, at: point, grid: grid)
}
// pointer down on a panel or rail row
session = TimelineDragSession(source: .place(task, meta: meta), at: point, grid: grid)
//   .placeGoal(goal, meta:)  .placeHabit(score, meta:)  .placeBlock(row, goalsByID:, meta:)

// pointer moved
if let ghost = session.move(to: point, grid: grid), let g = TimelineGhostBlock(ghost) {
    draw(g, in: grid.frame(of: g))
}

// pointer up (or Escape: session.cancel())
switch session.end() {
case .click: break                    // under 4pt: treat as a click
case .cancelled: break                // off the grid
case .drop(let source, let target):
    if let plan = TimelinePlanner.drop(source, at: target, days: model.buckets) {
        await TimelineMutation.run(plan, api: api, hooks: hooks)
    }
}
```

Empty-slot click and picker:

```swift
if let anchor = TimelinePicker.anchor(at: point, model: model, grid: grid,
                                      isDragging: session?.isDragging ?? false) { open(anchor) }
let slot = TimelinePicker.slotHighlight(anchor: anchor, highlightedDuration: row?.durationMinutes)
// grid.frame(of: slot)
let plan = TimelinePlanner.pick(row.item, at: anchor, days: model.buckets)
//   a PickerRow.Item: .task(task)  .goal(goal)  .habit(score)  .project(BlockProject)
```

Block buttons: `TimelinePlanner.action(action, on: block)`.

The picker's rows, filter and keyboard handling are `PlacePickerModel`
(`../Panels/PickerRows.swift`), built from `anchor.slot`.

Week navigation: `WeekNavigation(weekStart:).previous`, `.next`,
`WeekNavigation.today(now:zone:)`, `.label(for: payload)`
(`../Panels/PanelRoute.swift`).

## Mutations

A `TimelinePlan` is everything one gesture does. Its `request` is an
`APICall`, its toasts are `ToastSpec`s (feed them to a `ToastQueue`), and
`plan.mutation` is the same write as the `Mutation` the panels run:

| Gesture | Request | Optimistic patch | Undo |
| --- | --- | --- | --- |
| move a placement | `movePlacement(id, start)` | start, end | `movePlacement(id, oldStart, oldEnd)` |
| resize a placement | `movePlacement(id, start: its own start_at, end)` | end, duration | same |
| move a habit instance | `moveHabitInstance(id, start)` | start, end | `moveHabitInstance(id, oldStart)` |
| drop or pick a task | `placeTask(taskID, start)` | none | `unplaceTask(id)` |
| drop or pick a goal | `placeGoalBlock(goalID, start, durationMinutes)` | none | `skipPlacement(created entry)` |
| drop or pick a habit | `placeHabitInstance(habitID, start)` | none | `unplaceHabitInstance(created instance)` |
| drop a rail row, pick a project | `placeBlock(type, id, start, durationMinutes)` | none | `skipPlacement(created entry)` |
| confirm | `confirmPlacement(id)` | none | none |
| skip | `skipPlacement(id)` | none | `placeTask(taskID, deleted span)` when it had a task |
| habit done / skip | `completeHabitInstance(id)` / `skipHabitInstance(id)` | none | `reopenHabitInstance(id)` |

`TimelineMutation.run` keeps the SPA's order: apply the patch, show the
overlap warning, set mutating, send, toast the result (or the server's
error message), clear mutating, refetch. The refetch is the rollback:
server truth always replaces the overlay. Pause the `FreshnessPoller`
while `session.passedThreshold` or mutating is true, as the SPA does.
A toast's Undo is `TimelineMutation.undo(call, api:refetch:)`.

Local-day rule (#181, #82): a block's day and time of day always come
from its instant read in the viewer's zone (`ViewerZone`), never from
the first ten characters of its UTC string. A resize sends the block's
own `start_at` and that instant plus the new duration.

## What may be dragged

| Block | Move | Resize | Buttons |
| --- | --- | --- | --- |
| placement (task, goal or task-less) | yes | bottom edge | confirm, skip |
| habit instance, PLANNED | yes, any day of the week | no | done, skip |
| habit instance, COMPLETE | no | no | none |
| meeting (calendar event) | no | no | none |
| logged time | no | no | none |
| agent lane item | no | no | none; clicks open nothing |

Task complete, snooze, unplace and reopen are task panel actions
(`TaskRow.tsx`); on the timeline, unplace and reopen exist only as undo
requests.

## What the SPA does not do, so this does not either

- No column packing. Concurrent blocks share the full column width and
  overlap; the later one in paint order (habits, meetings, placements,
  logs) is on top. A drop onto an occupied slot is warned about, never
  refused.
- No all-day row. Every entry is an instant with a duration.
- A block whose start is before 07:00 or at or after 22:00 local is not
  drawn at all, though it still counts in the day's hours. Agent lane
  items outside the hours become 20pt chips at the top or bottom edge.
- A block that starts in range and runs past 22:00 keeps its full
  height; the grid clips it (`overflow: hidden`), so clip the grid.
- A block that crosses midnight belongs to the day it starts on.
- Scheduling outside a category window has no visual treatment. The
  server's note comes back as a second info toast.

## Differences from the TypeScript

- The viewer's timezone is a parameter (`ViewerZone`), default
  `.current`, so tests can pin it.
- The dragged block is dimmed by identity. The SPA matches the ghost's
  label, which dims every block with the same title.
- `Format.time` writes a plain space before AM/PM where the
  browser writes U+202F.
- Timestamps this builds are `toISOString()` form
  (`2026-10-16T20:30:00.000Z`), as the SPA sends; the server stores them
  without the milliseconds.
- A timestamp that does not parse makes its block not render (JS: NaN
  position, filtered the same way).

## Pixel constants

All in `TimelineMetrics` and `TimelineGeometry`. Sources are
`src/gui/app/styles.css` and `src/gui/app/theme.css`.

| Constant | Value | CSS / TS origin |
| --- | --- | --- |
| `TimelineGeometry.hourStart`, `hourEnd` | 7, 22 | `geometry.ts` `HOUR_START`, `HOUR_END` |
| `TimelineGeometry.hourPx` | 60 | `geometry.ts` `HOUR_PX`; `theme.css` `--hour-height` |
| `TimelineGeometry.timelineHeight` | 900 | `geometry.ts` `TIMELINE_HEIGHT` |
| `TimelineGeometry.snapMinutes` | 15 | `geometry.ts` `SNAP_MINUTES` |
| `gutterWidth` | 44 | `theme.css` `--gutter-w` |
| `dayHeaderHeight` | 34 | `.timeline-day-header { height }`, `.timeline-hours { padding-top }` |
| `dayHeaderPaddingX`, `dayHeaderFontSize` | 8, 10.5 | `.timeline-day-header { padding; font-size }` |
| `hourLabelFontSize`, `hourLabelPaddingRight`, `hourLabelShiftY` | 10, 7, -6 | `.timeline-hour-label` |
| `blockInsetX` | 3 | `.timeline-block { left; right }` |
| `blockMinHeight` | 20 | `.timeline-block { min-height }` |
| `blockPadding` | 3, 6, 3, 7 | `.timeline-block { padding: 3px 6px 3px 7px }` |
| `blockFontSize`, `blockLineHeight` | 11, 14 | `.timeline-block { font-size; line-height }` |
| `stripeWidth` | 3 | `.timeline-block { border-left }` |
| `meetingStripeWidth` | 4 | `.timeline-block.meeting { border-left-width }` (double) |
| `metaFontSize`, `metaGap` | 9.5, 4 | `.timeline-block .meta` |
| `projectDotSize` | 6 | `.pdot` |
| `goalChipFontSize` | 9 | `.goal-chip` |
| `radius`, `gridRadius` | 4, 8 | `theme.css` `--radius`, `--radius-lg` |
| `agentLaneWidth` | 30 | `theme.css` `--agent-lane-w` |
| `agentRunInsetX`, `agentRunMinHeight` | 3, 18 | `.agent-run { left; right; min-height }` |
| `TimelineAgentLane.chipPx`, gap | 20, 2 | `agent-lane.ts` `CHIP_PX`, `CHIP_GAP` |
| `slotInsetX`, `slotBorderWidth` | 2, 1.5 | `.slot-highlight` |
| `nowLineHeight`, `nowDotSize`, `nowDotOffset` | 1.5, 8, (-4, -3) | `.now-line`, `.now-line::before` |
| `resizeHandleHeight`, `resizeGripSize`, `resizeGripBottom` | 8, 24 x 3, 2 | `.resize-handle`, `.resize-handle::after` |
| `actionInset`, `actionGap`, `actionSize` | 2, 2, 18 | `.block-actions`, `.block-action` |
| `deadlineGap`, `deadlineMaxWidth`, `deadlineMarginBottom` | 6, 220, 8 | `.floating-tasks` |
| `dragOriginOpacity`, `ghostOpacity`, `completeHabitOpacity` | 0.35, 0.95, 0.55 | `.drag-origin`, `.drag-ghost`, `.habit.complete` |
| `zSlot`, `zLane`, `zBlock`, `zHoveredBlock`, `zNowLine`, `zGhost` | 1, 1, 2, 4, 10, 15 | the `z-index` of each |
| `dragThreshold` | 4 | `useTimelineDrag.ts` `THRESHOLD_PX` |
| `dropSlackAbove` | 20 | `useTimelineDrag.ts` `y > -20` |
| `TimelineBlockContent.padV`, `lineHeight`, `longTitle` | 6, 14, 22 | `block-content.ts` `BLOCK_PAD_V`, `BLOCK_LINE_H`, `LONG_TITLE` |
| `PickerRows.projectBlockMinutes` | 60 | `picker-rows.ts` `PROJECT_BLOCK_MINUTES` |

With the agent lane showing, a block's and the slot highlight's right
inset is `agentLaneWidth + 3` (`.has-agent-lane .timeline-body >
.timeline-block { right }`).

State colours: `EnvState.colorToken` names `--st-<state>`, and
`ThemePalette.light` / `.dark` (`../Design/ColorToken.swift`) hold its
values; project colours are the server's hex strings, with
`ProjectPalette.colors` as the fallback.

## Tests

`Tests/CalendromeKitTests/Timeline/`, plus `../Shared/ViewerZoneTests.swift`
and `WeekDaysTests.swift`. `TimelineGolden.swift` is generated
by `macos/scripts/timeline-golden.mjs`, which runs the TypeScript lib
under four timezones; rerun it after changing `src/gui/app/lib`.
`TimelineLiveTests` is opt-in and needs a sandbox server:
`CALENDROME_LIVE_URL=http://127.0.0.1:<port> CALENDROME_LIVE_SUITE=timeline swift test`.
