# Envelope GUI controls: review notes

Branch `overnight/envelope-gui`, on top of `overnight/unified-envelope`.
Adds week-view controls for the unified-envelope features that were
MCP-only: week modes, one-week snooze, task-less blocks and the
kept-week line. Design intent: `docs/unified-envelope.md`.

## What was added

### Week plan bar (above the grid)

`src/gui/app/components/WeekPlanBar.tsx`, wording helpers in
`src/gui/app/lib/week-plan.ts`.

- **Mode switch**: Light / Perfect / Normal / Ambitious for the viewed
  week. The active mode is the pressed button. One click calls the same
  core as `set_week_mode` (`applyWeekMode`).
- **Confirm step for ceilings**: a mode never scales a committed
  ceiling silently. When the server returns `needs_confirmation`, the
  bar lists those envelopes ("Name: 20h to 10h", billable ones marked)
  with a checkbox each. "Scale selected" sends a second call with the
  ticked ids in `confirm_ceilings`; "Leave them standing" closes the
  step and writes nothing.
- **Finished weeks**: the Lock button is not shown, and a click on the
  switch is refused by the server; its reason ("cannot change the week
  mode: the week of ... is over") appears in an error toast. The bar
  does not decide on the browser clock whether a week is over.
- **Lock**: "Lock the week" calls `lock_week_intent`'s core. The state
  reads "Not locked", "Locked", "Locked, revised N times" or, for a
  finished week nobody locked, "Never locked".
- **Kept-week line**: the server's summary sentence ("3 of 7 kept so
  far.", "Week kept: 6 of 6."), with a Detail toggle that lists one
  plain line per envelope ("Set out to do 3h, did 2h. 1h short.").
  Text only. Lines take the warning color only once the week is over;
  mid-week "short" is a status, not a verdict.

### Envelope rail

`src/gui/app/components/EnvelopeRail.tsx`.

- **Snooze / Unsnooze** on every row (shown on hover or focus; always
  shown on a snoozed row). Same cores as `snooze_envelope` and
  `unsnooze_envelope`. A snoozed row is struck through and dimmed and
  carries the note "asks 0 this week". The snooze toast has an Undo.
  Snoozing a floor umbrella reports how many activities went with it.
- **Drag a project or goal row onto the grid** (timeline view) to place
  a task-less block. Habit rows are not draggable here; a habit
  instance is placed from the picker or the tasks panel as before.
- No snooze controls on a finished week.

### Placement picker

`src/gui/app/components/PlacePicker.tsx`, `src/gui/app/lib/picker-rows.ts`.

- A "Project blocks" group after tasks, goals and habits: one row per
  project in the active category view. Picking one places a 60-minute
  block against the project with no task. Type-to-filter and keyboard
  navigation cover the new rows.

Blocks are named after their envelope (the grid already labels a
task-less block from its notes).

### Server

`src/gui/server.ts`, `src/gui/mutations.ts`. Thin wrappers over
`src/week-plan.ts` and `placeEnvelopeBlock`, so the GUI and MCP
surfaces share one code path.

| Route | Core |
|---|---|
| `GET /api/week-plan?week=` | `getWeekPlan`, `getWeekSummary`, `getModeFactors` |
| `POST /api/week-mode` | `applyWeekMode` |
| `POST /api/week-lock` | `lockWeekIntent` |
| `POST /api/envelope-snooze` | `snoozeEnvelope` |
| `POST /api/envelope-unsnooze` | `unsnoozeEnvelope` |
| `POST /api/blocks` | `placeEnvelopeBlock` |

All writes sit behind the existing Origin guard. Refusals from the core
come back as 409 with the core's message; an unknown envelope is 404.

No changes to `src/mcp/tools/index.ts`, the schema, `src/layout.ts` or
`plugin/skills`.

## How to see it on demo data

```bash
npm ci && npm run build
cp demo/calendrome-demo.db /tmp/envelope-demo.db
CALENDROME_DB=/tmp/envelope-demo.db CALENDROME_NOW=2026-10-16T12:45:00Z PORT=3939 npm run gui
```

- In-progress week: `http://127.0.0.1:3939/#/?week=2026-10-12` then
  the All view. Lock the week, open Detail, snooze a goal in the rail.
- Ceiling confirm step: `#/?week=2026-10-19`, click Light. The three
  capped projects are listed and nothing is written for them until
  ticked.
- Finished week: `#/?week=2026-10-05`, click a mode to see the refusal.
- Blocks: click an empty slot and pick under "Project blocks", or drag
  a project row from the rail onto the grid.

## Tests

- `tests/gui-week-plan-http.test.ts`: the six routes over HTTP (15
  tests): bodies, the ceiling confirm round trip, snooze and cascade,
  block placement into the week payload, lock idempotency, finished
  week refusals, the Origin guard.
- `tests/gui-week-plan-lib.test.ts`: bar wording and picker block rows
  (7 tests).
- `e2e/envelope-controls.spec.ts`: Playwright, on a copy of
  `demo/calendrome-demo.db` with `CALENDROME_NOW` fixed (6 tests): the
  mode switch and confirm step, the finished-week refusal, rail snooze
  and unsnooze, a block from the picker, a block from a rail drag, and
  the lock plus kept-week lines. The plan bar and the snoozed rail row
  are asserted in the light and the dark theme. Set `ENVELOPE_SHOTS` to
  a directory to save screenshots.

## Not done

- **Mode factors are not editable in the GUI.** The switch uses the
  configured factors; changing them is still `set_week_mode` with
  `factors`.
- **No `override_manual` control.** Rows set by hand this week are left
  alone by a mode change and counted in the toast; the route accepts
  `override_manual`, the bar does not offer it.
- **No `skip_surplus` control.** A lighter mode or a habit snooze does
  not offer to skip habit instances already on the grid.
- **Re-lock** (`relock: true`) is not offered; the bar locks once.
- **Compact view**: the plan bar and rail snooze work there, but
  compact has no placement, so no block drag or picker.
- **Budget view (`#/budget`)** is unchanged: no mode switch or snooze
  button there (its inline assign already snoozes with an empty value).
- **Kept-week history** (`get_kept_weeks`, "kept 9 of the last 12") has
  no GUI surface yet; the Insights tab is the natural home.
- **Block length** from the picker is fixed at 60 minutes (a goal uses
  its minimum chunk); resize the block on the grid afterwards.
- **Standing targets** (`set_standing_target`) have no GUI control.
- The theme toggle's "Light" label sits near the mode switch's "Light"
  button. They are in separate groups with separate labels, but the
  word repeats.
