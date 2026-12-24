# Panels

The non-view logic of every panel and secondary view of the web GUI, ported
from `src/gui/app/` so the SwiftUI views are thin renderers. Foundation only.
Design tokens are next door in `../Design/`; what the timeline also uses
(dates, formats, day buckets, envelope state, the category view, `APICall`,
`Mutation`, toasts, `Copy`) is in `../Shared/`.

Rules that hold everywhere:

- A view model is a value built from CalendromeKit models. Build it again
  when the inputs change; nothing here fetches or stores.
- Time is injected (`now:`, `zone:` as a `ViewerZone`), defaulting to the system's.
- A write is data. A flow returns a `Mutation`: the `APICall` to send
  and the toasts to show for its result. The caller sends it, shows the
  toasts, then refetches (server truth wins). A toast's `undo` is another
  `APICall`, followed by a refetch.
- Every label comes from `Copy` (`../Shared/Copy/`), verbatim from the React source.
- The category view is `CategoryView`, **work by default**, so a
  screen-share never shows personal items. Every model takes it.

## View models

| Swift | Replaces | Build from |
| --- | --- | --- |
| `TopBarModel`, `RouteTab`, `CategorySegment`, `ThemeButtonModel`, `WeekNavigation` | `TopBar.tsx`, the headers in `WeekView` / `BudgetView` / `InsightsView`, `App.tsx` routes | route, week, `CategoryView`, `ThemePref`, the week payload |
| `SyncBadgeModel` | `SyncBadge.tsx` | `WeekPayload.lastSync`, `now` |
| `TaskPanelModel` (`TaskGroupModel`, `TaskRowModel`, `CommitmentSectionsModel`) | `TaskPanel.tsx`, `TaskRow.tsx`, `CommitmentSections.tsx` | `/api/tasks`, `ProjectMeta`, the view, tab, search, the filtered week's goals and habit scores |
| `TasksPageModel` | `TasksPage.tsx` | `/api/tasks`, tab, search, project filter, `TaskSortKey` |
| `PlacePickerModel`, `PickerRow`, `PlaceSlot` | `PlacePicker.tsx`, `lib/picker-rows.ts` | tasks, filtered goals and habit scores, the clicked slot, the query |
| `EnvelopeRailModel` (`RailSupplyModel`, `RailGroupModel`, `RailRowModel`) | `EnvelopeRail.tsx` | the week's envelopes and supply, collapsed, read-only (`plan.finished`), view mode |
| `WeekPlanBarModel` (`ModeButtonModel`, `PlanConfirmModel`, `PlanLineModel`), `PendingMode` | `WeekPlanBar.tsx`, `lib/week-plan.ts` | `/api/week-plan`, the pending ceilings, the ticked ids, busy, detail open |
| `BudgetViewModel` (`SupplyStripModel`, `BudgetRowModel`, `PullSourceModel`, `MoveRowModel`), `AssignInput` | `BudgetView.tsx` | `/api/envelopes`, `/api/supply`, `/api/moves` |
| `BudgetCardModel` | `lib/budget-card.ts` | assigned / confirmed / scheduled minutes, snoozed |
| `InsightsViewModel` (`InsightsTile`, `ProjectInsightRow`, `GoalInsightRow`, `HabitInsightRow`, `TrendCardModel`, `TrendTotalsRow`, `LookaheadModel`, `RiskItem`) | `InsightsView.tsx` | `/api/insights` (ask for `InsightsViewModel.trendWeeks`) |
| `WrappedViewModel`, `WrappedDeck`, `WrappedCard`, `WrappedVisual`, `WrappedShare` | `WrappedView.tsx`, `lib/wrapped-deck.ts`, `lib/wrapped-copy.ts`, `lib/wrapped-share-spec.ts` | `/api/wrapped` (`CategoryView.wrappedCategory`) |
| `CompactGrid.days` (`CompactDayModel`, `CompactBlock`) | `CompactGrid.tsx`, over `WeekDays.buildDays` | the filtered week payload, the week start |
| `ToastQueue`, `ToastItem`, `ToastSpec` | `Toasts.tsx` | `show` / `dismiss` / `undo` / `expire(now:)` |

Shared pieces: `EnvState`, `EnvelopeStateLookup`, `Envelopes.group` /
`.filter` (`lib/envelope-state.ts`); `CategoryView.filter(_:meta:)`
(`filterWeekData`); `TaskSorting` (`compareTasks`, `visibleTasks`);
`RouteHash`, `AppRoute` (`lib/route.ts`); `Format`, `JSNumber`,
`ViewerZone` (`lib/dates.ts`, `new Date(string)` and the JS number rules its
labels rely on); `WeekDays` (`lib/weekdays.ts`); `WeekViewMode`, `RailPref`
(the stored prefs).

## Actions and the call each one sends

| Action | Flow | `APICall` | Undo |
| --- | --- | --- | --- |
| Complete a task | `TaskFlows.complete` | `completeTask` | `reopenTask` to the prior status |
| Snooze / clear a task | `TaskFlows.snooze(_:until:)`, presets from `SnoozePreset.presets` | `snoozeTask` | `snoozeTask` with the previous date |
| Unplace a task | `TaskFlows.unplace` | `unplaceTask` | `placeTask` at the slot the server reports |
| Place at a slot, no grid at hand | `PlaceFlows.place(row:at:)`, `.place(task:)`, `.place(goal:)`, `.place(habit:)`, `.placeBlock` (the plans of `TimelinePlanner`, without the overlap warning) | `placeTask`, `placeGoalBlock`, `placeHabitInstance`, `placeBlock` | `unplaceTask`, `skipPlacement`, `unplaceHabitInstance`, `skipPlacement` |
| Confirm / skip a block | `TimelinePlanner.confirm`, `.skip` (`.mutation` for a `Mutation`) | `confirmPlacement`, `skipPlacement` | none; `placeTask` at the deleted span |
| Habit done / skipped | `TimelinePlanner.completeHabit`, `.skipHabit` | `completeHabitInstance`, `skipHabitInstance` | `reopenHabitInstance` |
| Snooze / unsnooze an envelope | `EnvelopeFlows.snooze`, `.unsnooze` | `snoozeEnvelope`, `unsnoozeEnvelope` | `unsnoozeEnvelope`; none |
| Assign hours | `AssignInput.parse`, `BudgetFlows.assign`, overlay `BudgetFlows.applyAssign` | `assignEnvelope` | none |
| Cover an overage | `BudgetFlows.cover`, `.pull` | `pullEnvelope` | the reverse `pullEnvelope`, noted "undo" |
| Undo a recorded move | `BudgetViewModel.undo(_:)` | the reverse `pullEnvelope` | none |
| Week mode | `WeekPlanFlows.setMode`, then `.pending(after:mode:)`; `.confirmCeilings` | `setWeekMode` | none |
| Lock the week | `WeekPlanFlows.lock` | `lockWeek` | none |

`Mutation.run(with:)` sends the call and turns a failure into the
error toast the SPA shows (the server's message).

## Not ported here

- The timeline, its drag hook and the overlap warning (`WeekTimeline.tsx`,
  `useTimelineDrag.ts`, `findOverlap`): see `../Timeline/`.
- Rendering the Wrapped share image (`lib/wrapped-share.ts`): `ShareSpec`
  and `WrappedShare.splitNumbers` are its input; the renderer is
  `WrappedShareImage` in `CalendromeUI/Views/` (it needs SwiftUI).

## Tests

`Tests/CalendromeKitTests/Panels/`. The vitest cases are ported one for one.
`PanelParityTests` and `PanelParityViewsTests` compare the view models with
what the React SPA itself computes and renders for the recorded fixtures
(`Fixtures/panels/ts-parity.json`, regenerated by
`macos/scripts/record-panel-parity.sh`). `PanelFlowTests` checks every
request against the recorded exchanges. `PanelReplayTests` replays the flows
against a sandbox server when `CALENDROME_LIVE_URL` is set and
`CALENDROME_LIVE_SUITE=panels`; it is its own live suite, since it writes
while the contract's live suite expects a quiet server.
