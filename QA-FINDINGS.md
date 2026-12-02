# QA findings (overnight/qa, 2026-10-27)

Unfixed findings from the GUI sweep, written as ready-to-file issues.
None of these have been filed. Each was reproduced in a browser
(Chromium, timezone America/Chicago) against a temp copy of
`demo/calendrome-demo.db` on a non-default port, with the branch at
`overnight/visual-direction` + `overnight/picker` merged in. Fixed
bugs are not listed here; see QA-REVIEW.md for those commits.

---

## 1. Timeline hides blocks outside 07:00-22:00 with no indicator; late blocks cannot be extended and a block past 22:00 shrinks on resize

Labels: bug, needs-decision

### Repro

1. Place a task at 06:00, one at 23:00 (2h), one at 21:30 (1h), all
   on the same day. The demo's own `Morning run` habit sits at 06:30
   America/New_York (05:30 in a Central viewer).
2. Open the week in the Timeline view.

### Expected

Every block in the day is visible, or the day shows that something
is off-grid.

### Actual

- The 06:00, 23:00 and `Morning run` blocks are not rendered at all.
  The day header still counts them (Mon reads "1h" with one 30-min
  block visible). Compact view shows them, so the two views disagree
  about what is on the day.
- The 21:30 block renders but runs 30px past the grid bottom.
- Dragging the bottom edge of that 21:30-22:30 block further *down*
  shrinks it to 30 min (21:30-22:00): the resize clamp snaps the
  duration to the grid edge. Resizing any block past 22:00 is
  impossible from the GUI.
- A block cannot be dragged to start later than 21:45.

### Suspected cause

- `src/gui/app/lib/geometry.ts:7-8` fixes `HOUR_START = 7`,
  `HOUR_END = 22`.
- `src/gui/app/components/WeekTimeline.tsx:140,208,266,285,347`:
  `inRange(top)` returns null for any block whose start is before
  07:00 or at/after 22:00, so it is skipped silently.
- `src/gui/app/hooks/useTimelineDrag.ts:163-168`: the "keep the block
  inside the visible day" clamp rewrites the resize duration to
  `HOUR_END * 60 - startMinutes`.

### Decision needed

Whether the grid should cover 24h (scrollable, with 07:00 as the
initial scroll), expand on demand when the day has off-grid blocks,
or keep the fixed window and show an "N off-grid" chip in the day
header. #39 (per-user standard working hours) is the natural home for
the range itself. Not changed here because it is a layout/product
choice the restyle track owns.

---

## 2. Confirming a task's only placement leaves it SCHEDULED with a dead Unplace button (409)

Labels: bug, blocked-on #174

### Repro

1. Place a task once; hover the block and click the confirm check.
2. Open the Tasks panel. The task still shows `Scheduled` with an
   Unplace button.
3. Click Unplace.

### Expected

Per CLAUDE.md ("Tasks close themselves when the evidence is in",
#174): confirming the last placement completes the task and it
leaves the pending panel (with an undo toast).

### Actual

The task stays `SCHEDULED`; Unplace produces an error toast
`cannot unplace task 30: its time_entry is already CONFIRMED` and a
409 in the console. There is no GUI way to close the task except
the Complete button, and the row is neither draggable nor offered
by the picker (both want NEW/IN_PROGRESS).

### Suspected cause

`src/gui/mutations.ts:104` (`guiConfirm`) and the `confirm_placement`
tool call `confirmTimeEntry` (`src/time-entry.ts:68`), which never
touches the task. `unplaceTask` (`src/placement.ts:198-202`) refuses a
CONFIRMED pairing by design. The Unplace button in
`src/gui/app/components/TaskRow.tsx:109-117` is shown for every
SCHEDULED task regardless of whether its placement is still
UNCONFIRMED.

### Fix

Implement #174 (1): auto-complete on full confirmation with
`keep_open`, `task_completed` in the response, and the undo toast.
Until then, the smaller GUI patch is to hide Unplace when the task's
remaining placements are all CONFIRMED (the week payload has the
information: no UNCONFIRMED `placements` row for the task).

---

## 3. Availability overrides (block_time / open_time) are never rendered in the GUI

Labels: enhancement, needs-decision

### Repro

1. The demo DB has an `open_time` for Friday 2026-10-16 afternoon
   ("Drive up to Maple Hollow after the pitch"). `/api/week` returns it
   under `availability`.
2. Open that week in either view.

### Expected

The carved-out or opened span is visible on the grid, since
`block_time` is one of the three founding principles in CLAUDE.md and
supply math depends on it.

### Actual

Nothing is drawn. `grep -rn availability src/gui/app` finds only the
type; no component reads `data.availability`.

### Suspected cause

`src/gui/week-data.ts:203-217` assembles `availability` into the
payload; `buildDays` (`src/gui/app/lib/weekdays.ts`) ignores it.
Also note the fetch bounds there are UTC (`start + 'T00:00:00Z'`)
with no local-day slack, unlike the other entity queries, so a
Sunday-evening block in a UTC-negative zone would be dropped even
once rendering exists.

### Decision needed

How a block/open should look (a hatched column span behind blocks is
the obvious reading) belongs to the visual-direction track.

---

## 4. Overlapping blocks stack on top of each other; the lower one is unreachable

Labels: bug, visual

### Repro

Demo week of 2026-10-12, Sat Oct 17: `Saturday farmers market`
(08:00-09:30 Central) and the `Pumpkin patch season` goal block
(09:00-12:00) overlap by 30 min. Any overlap reproduces it (the GUI
warns "Overlaps ... placed anyway" and allows it).

### Expected

Overlapping blocks share the column width (side by side) or at least
expose both titles and both sets of actions.

### Actual

The placement is painted over the habit's bottom 30 min; the covered
part of the habit (and its done/skip buttons, if that is where they
fall) cannot be hovered or clicked. Render order is fixed: habits,
meetings, placements, logs (`src/gui/app/components/WeekTimeline.tsx:204-365`).

### Suspected cause

Blocks are absolutely positioned by time only; there is no overlap
layout pass in `buildDays` or the timeline.

---

## 5. Day-header hour total counts hidden and scheduled blocks but not logged time (#130, plus off-grid blocks)

Labels: needs-decision (already tracked as #130)

Only noting the extra wrinkle: the total includes blocks the timeline
does not render (finding 1), so a day can read "1h" while showing one
30-min block. `src/gui/app/lib/weekdays.ts` adds placements, habits
and meetings to `totalMin` and pushes logs without counting them
(line 101).

---

## 6. Tasks drawer covers the Fri-Sun columns at 1400px with the rail open

Labels: visual, tracked by #160

At a 1400x900 viewport with the envelope rail expanded, opening the
Tasks drawer (`position: fixed`, `src/gui/app/styles.css:541`)
overlays Fri, Sat and Sun. Dropping a dragged row on those days still
works (the drag math uses the grid rect, not hit-testing), but the
drop target is invisible and the ghost is hidden under the drawer.
#160's collapsible drawers cover this; the restyle track owns the
layout.

---

## 7. No GUI path to snooze an envelope for a week

Labels: enhancement

`assign_hours({ minutes: null })` snoozes an envelope and the budget
view renders the snoozed state, but the inline editor
(`src/gui/app/components/BudgetView.tsx:491`, `AssignInput`) accepts
only a number; an empty value cancels. Snoozing is MCP-only. Low
priority; noting it because the view otherwise claims parity with
`assign_hours`.

---

## 8. Toast stack: Undo buttons on older toasts are easy to hit

Labels: ux, low

Up to four toasts stay for 6s each (`src/gui/app/components/Toasts.tsx:32`),
each with its own Undo. After a quick place-confirm-skip sequence the
oldest Undo is the one nearest the top and reverts a different action
than the one just taken (the QA probe itself hit this). Consider one
undoable action at a time, or clearing older undo toasts when a new
undoable action lands.

---

## Not covered in this sweep

- The Tauri desktop shell (webview wake/visibility paths) and the
  Google calendar client; only `LocalCalendarClient` was exercised.
- `#/tasks` full-page sorting/filter controls beyond rendering.
- Keyboard-only placement beyond what `e2e/picker.spec.ts` covers.
- Habit moves across the week boundary (not reachable from the grid;
  the server 409 is unit-tested).
- Viewports narrower than 1400px.
- `/docs` page.
