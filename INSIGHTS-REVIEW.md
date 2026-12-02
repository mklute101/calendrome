# Insights view — overnight review

Branch `overnight/insights`, rebased onto `overnight/visual-direction`
(`1acf42b`, the theme.css token refactor, which stacks on
`overnight/bugs`). Three commits on top of it:

| Commit | What |
| --- | --- |
| `32c3ed1` | The restyle agent's first version (was `380c2e3`), rebased unchanged: `src/insights.ts` read model, `GET /api/insights`, `get_week_insights` MCP tool, `#/insights` view + `insights.css`, Insights tab in `TopBar`, `computeWeekSupply({from})`, `tests/insights.test.ts`. |
| `3b12f34` | Goal pace + per-goal history, per-day look-ahead, at-risk list, `computeSupplyWindow`, `tests/insights-lookahead.test.ts`, `e2e/insights.spec.ts`. |
| `00da27a` | Supply / To-assign tiles follow the Work/All view. |

The earlier `overnight/insights` tip (`380c2e3`, on `cfbd891`) is
still reachable as that commit; nothing was dropped.

## What was kept, changed, added

**Kept (sound as built):** the read model composed from the core the
budget surfaces already use (`getEnvelopes` through
`buildEnvelopesPayload`, `goalProgress`, `habitWeekScore`,
`computeWeekSupply`); one builder (`buildWeekInsights`) behind both
`GET /api/insights` and the `get_week_insights` MCP tool so the two
surfaces cannot drift; habit streaks (consecutive met weeks before this
one, the current week joining once met); the per-project trend with
week totals; stat tiles, state-colored bars, SVG small multiples;
`insights.css` as the view's own file drawing only on `theme.css`
tokens; 2s version-gated `usePolling` like the other views.

**Changed:**

- `src/supply.ts`: the supply math is now `computeSupplyWindow(db,
  week, {from?, day?})` (by_category + total, no envelope read) and
  `computeWeekSupply` is that plus the assignment total — identical
  output for the no-option call (parity and supply suites unchanged).
  `day` clips every category to one local civil date in its own
  timezone, so the look-ahead can price each remaining day without
  re-reading every envelope seven times.
- Look-ahead entries: a block running at `now` counts only its
  remainder (`in_progress: true`); a planned block that already ended
  unconfirmed moves out of "remaining" into `awaiting_review`.
- Removed a dead `attr(data-kind)` rule from `insights.css`; entries
  now carry a visible kind pill (goal / habit) instead.
- Tiles: Supply and To-assign are sliced to the active category view
  (work supply vs work envelopes); "all" equals `get_supply`.

**Added:**

- Goals: `pace` (`complete | funded | on_pace | behind`) judged at the
  server clock against the elapsed share of the week in the goal's
  timezone, with `expected_minutes` (the pace point) and `elapsed`;
  `recent` = each trend week's ask / confirmed / scheduled / status,
  rendered as a per-goal sparkline (the per-goal trend the brief asked
  for; habits already had week cells).
- Look-ahead per day (`lookahead.days`): for each remaining civil day,
  open capacity from `now` (total and per category), planned minutes,
  meeting minutes, headroom and `overbooked_minutes`, with the day's
  entries. Day cards show a capacity bar.
- At risk (`lookahead.at_risk`, `due_unplaced`, `asks`,
  `awaiting_review`): overbooked days; goal/habit asks still uncovered
  vs the free time left (`ask_shortfall_minutes` = what cannot fit);
  open tasks due by the week's end (or overdue) with no block ahead of
  them anywhere; the review backlog. Rendered as the "At risk" list and
  an "Asks to place" tile.
- `tests/insights-lookahead.test.ts` (10 tests), `e2e/insights.spec.ts`
  (2 tests, port 3926 — 3924 was already `clock.spec.ts`).
- MCP tool and route doc comments describe the new fields (docs.json
  regenerates on build).

## How to run and see it

```bash
cd /Users/matthausklute/dev/tools/calendrome/.claude/worktrees/agent-acf0c3a1590b59dc5
npm ci && npm run build

# demo data on a non-default port, clock pinned to the dataset's "today"
cp demo/calendrome-demo.db /tmp/insights-demo.db
CALENDROME_DB=/tmp/insights-demo.db CALENDROME_NOW=2026-10-16T12:45:00Z PORT=3939 npm run gui
```

Open <http://127.0.0.1:3939/#/insights?week=2026-10-12> (the demo's
current week; the "Today" button follows the browser's real date, so
it lands on an empty week in the demo). Toggle Work / All and the
theme in the header. The raw payload:
`curl 'http://127.0.0.1:3939/api/insights?week=2026-10-12&weeks=6'`.
Over MCP: `get_week_insights({ week_start: '2026-10-12' })`.

Expected on the demo, week of Oct 12, All view: pitch overspent by
6.5h, agency ops snoozed; pumpkin patch "funded — placed blocks cover
the ask", pie "behind pace · 0.8h still to place"; Call Aunt Dot on a
2-week streak; At risk lists the pie ask and one block awaiting
review; Fri/Sat/Sun cards with free time.

## Tests, as run

- `npx vitest run`: **616 passed, 0 failed** (56 files; was 606 on the
  rebased starting point).
- `npx playwright test`: **16 passed, 0 failed** (was 14).
- `npm run build` clean (tsc, app typecheck, vite, docs.json).

## Decisions to confirm

1. **Trend length is 6 weeks** in the GUI (`TREND_WEEKS`); the API
   accepts `weeks` up to 26. The brief said 6-8; 6 fits the demo
   dataset's three weeks of history without five empty columns.
2. **Goal pace** = confirmed vs `weekly_ask × elapsed share of the
   week`, judged in the goal's category timezone. "funded" (confirmed +
   scheduled covers the ask) beats pace; "behind" is confirmed under
   the pace point *and* ask left unplaced. Before the week starts the
   pace point is 0, so everything reads on pace / funded.
3. **Habit streak** counts a week met when `done >= target` in that
   week; the current week joins the streak only once met, so a streak
   is alive mid-week, never broken by Monday.
4. **"Awaiting review"** = UNCONFIRMED non-meeting blocks in the week
   that ended before `now`. They still count as scheduled everywhere
   else (budgets, envelopes), which is why the list names them.
5. **Due-but-unplaced** considers a task placed if it has any
   UNCONFIRMED block ending after `now`, even in a later week. Snoozed
   tasks are not excluded.
6. **Per-day open capacity** is the supply formula clipped to the local
   day: in-window placements are inside the supply, out-of-window ones
   self-supply, so a day only reads overbooked when blocks overlap each
   other, a meeting, or a `block_time` reservation.
7. The `get_week_insights` MCP tool (restyle agent's addition) stays:
   it is the only way a planner session reads the same numbers the
   page shows. It changes the MCP surface list in
   `tests/mcp-tools.test.ts`.
8. In the work view, weekend day cards show `0h / 0h` (no work window)
   rather than being hidden.

## Gaps / unfinished

- Habit per-week history is the count-cells row, not minutes; a habit
  "sparkline" of minutes would be the same `habitActivity` query per
  week and was not added.
- No `getTimesheetSummary` / `get_week_layout` reuse: budgets, goals,
  habits and supply already cover the numbers; the look-ahead reads
  `time_entry` directly (same pattern as `week-data.ts`).
- The trend recomputes `getEnvelopes` + `computeWeekSupply` per week
  (6 by default) per request; fine on local SQLite, not cached.
- `#/insights` is not on the website docs page beyond the generated
  docs.json route/tool entries.
- The rebase onto `overnight/visual-direction` means this branch
  carries the bugs + restyle commits; merge order is bugs → visual
  direction → insights.
