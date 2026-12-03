# QA review (overnight/qa, 2026-10-27)

Branch `overnight/qa`, worktree
`.claude/worktrees/agent-a2a136eae2a1346a6`. Per the coordinator's
heads-up the branch was reset onto `overnight/visual-direction`
(1acf42b, which carries `overnight/bugs` 6907213: #199, #181, #178)
and `overnight/picker` (2df6a1e, stacked on `overnight/insights`) was
merged in (5657e59, clean), so the GUI tested is the one that will
ship: restyled grid, theme toggle, EnvelopeRail, the new picker and
the Insights view.

## Test counts, as actually run

| Suite | main at f0a6ee6 (original baseline) | merged head 5657e59 | final 586cb1f + docs |
|---|---|---|---|
| `npm test` (vitest) | 48 files, 569 tests, all pass | 56 files, 609 tests, all pass | 56 files, 617 tests, all pass |
| `npm run test:e2e` (Playwright) | 10 pass | 17 pass | 17 pass |

The eight new unit tests are the regression tests for the four
fixes below; no e2e specs were added (each fix was verified in the
browser with throwaway Playwright scripts against the sandbox).

## Sandbox

A copy of `demo/calendrome-demo.db` in the session scratchpad, served
by the built GUI on port 3999 with `TZ=America/Chicago`, browser
context pinned to `America/Chicago`. Seeded on top of the demo: task
placements on Sat Oct 31 (CDT) and Sun Nov 1 (CST) around the DST
end, 01:30 Sunday, 06:00, 21:30, 23:00 and 20:00 blocks, two
deadline-only tasks (`due: 2026-10-30` and `2026-10-30T00:00:00Z`),
and confirmed entries on Tue and Sun evening. The live
`calendrome.db` on :3737 was never opened. The sandbox server was
shut down at the end.

## Bugs fixed (one commit each, failing test first)

| Commit | Bug |
|---|---|
| b9ac0cf | Deadline markers bucketed one day early west of UTC: `buildDays` parsed `task.due` (a plain date or UTC-midnight stamp) through `new Date()` and took the local day, so a `due 2026-10-30` task sat in the Oct 29 column while its label read "due Oct 30". Now buckets on the date as written. |
| 00f0262 | Skipping a task's last placement left the task `SCHEDULED` with nothing on the grid: not draggable from the panel, not offered by the picker (both want NEW/IN_PROGRESS). `skipTimeEntry` now returns the task to NEW when no placement row remains, as `unplaceTask` already did; split tasks stay SCHEDULED, IN_PROGRESS is untouched. Applies to `skip_placement` and the GUI alike. |
| fbabb3d | Undo of Complete reopened to `SCHEDULED` after `completeTask` had already deleted the upcoming placements (#105), producing the same stuck state. `reopenTask` grants SCHEDULED only while a placement row remains, else NEW. |
| 586cb1f | A non-Monday `?week=` (hand-edited or stale URL) rendered a Wednesday-first grid under Mon..Sun headers and a raw `week_start must be a Monday` 400 on Budget and Insights; editing `?week=` on the same route was ignored entirely. `routeWeek()` normalizes to the Monday and the views are keyed on the hash week (arrow navigation still uses replaceState and never remounts). |

## Verified working (no bug found)

- Week navigation across the DST end (Oct 26 week, Nov 2 week, back,
  Today); Sunday Nov 1 blocks at 10:00 CST render at the 10:00 row;
  a Sat 10:00 CDT block dragged to Sun lands at 10:00 CST (16:00Z)
  and back; a habit instance dragged Sat to Sun keeps its wall-clock.
- Drag move with overlap warning, drag resize (+30 min, undo),
  place via panel drag (task, goal), place via picker (type-to-filter,
  Enter, slot preview), confirm, skip + undo, habit done / skip /
  undo / place-one-more via picker / unplace via undo, task panel
  complete / unplace / snooze with undo.
- Budget view: inline assign via Enter, via blur, Escape cancels;
  cover-pull on an overspent row; Recent Moves undo (reverse pull).
- Polling freshness: an external process write (place + assign_hours
  via the built modules) appeared in the grid and the rail within
  ~330 ms with no reload; idle polling issued zero `/api/week`
  refetches over 8.5 s (version-gated, #132 intact).
- Theme toggle cycles auto/light/dark, persists in localStorage,
  flips `data-theme` and the body background; rail collapse persists.
- Insights route renders for current and past weeks; no console
  errors anywhere except the expected 4xx logs from guarded writes.
- The #199/#181/#178 fixes from `overnight/bugs` hold: the now-line
  e2e passes and an evening resize keeps its day.

## Unfixed findings

See `QA-FINDINGS.md` (eight items, ready to file, none filed). The
two that matter most:

1. The timeline silently drops any block before 07:00 or after
   22:00 (the demo's own 06:30 `Morning run` habit is invisible in
   the Timeline view), counts it in the day header anyway, and the
   resize clamp *shrinks* a block that runs past 22:00. Needs a
   grid-range decision (24h scroll vs. on-demand expansion vs. an
   off-grid chip), so not changed.
2. Confirming a task's only placement leaves it `SCHEDULED` with an
   Unplace button that 409s. That is the unimplemented #174
   auto-complete; the spec is product-owned.

Also: availability overrides (`block_time` / `open_time`) are in the
week payload but never rendered; overlapping blocks paint over each
other; no GUI snooze for envelopes; stacked undo toasts.

## Risky / worth a second look

- 00f0262 changes core behaviour shared with the MCP tool
  `skip_placement`: a skipped last placement now flips the task to
  NEW. This matches `unplaceTask` and the SCHEDULED-means-has-a-block
  reading in `placement.ts`, and the weekly-review skill text does
  not assert otherwise, but a planner conversation that skips a
  block and then expects `list_tasks` to still show it as SCHEDULED
  would see NEW. Reverting is one commit.
- `time-entry.ts` now imports `tasks.ts` (no cycle: tasks.ts imports
  only db/clock).
- 586cb1f keys `WeekView`, `BudgetView` and `InsightsView` on the
  hash's week. Only a real `hashchange` (URL edit, bookmark, the tab
  links) remounts; the views' own arrow/Today navigation writes
  through `replaceState` and was checked to keep the Tasks drawer
  open across a week change.
- The merge of `overnight/picker` brings `overnight/insights`
  (380c2e3) along. If insights is not meant to ship with this
  branch, the merge commit 5657e59 is the thing to drop before
  rebasing the four fix commits.
- Not covered: Tauri shell, Google calendar client, narrow viewports,
  `#/tasks` controls, `/docs`, cross-week habit move from the GUI.
