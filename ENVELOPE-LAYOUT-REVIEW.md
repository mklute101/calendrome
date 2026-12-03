# Envelope layout: review notes

Branch `overnight/envelope-layout`, built on `overnight/unified-envelope`.
Local commits only. Spec section: "Task-less blocks and auto-layout" and
"Layout preferences" in `docs/unified-envelope.md`.

## What changed

- **Layout preferences** (`src/layout-prefs.ts`). An envelope (project
  or goal) can say where its blocks should land: weights per part of
  the day, hard never-windows, block length, a daily block limit, a
  minimum gap between blocks, preferred and allowed weekdays, an
  energy tag (deep, light, passive), daylight only, and whether the
  category window bounds it.
- **Day shape per category.** Which kind of work each part of the day
  suits. An envelope's energy tag is matched against it.
- **Layout config.** Named day parts with wall-clock bounds, a monthly
  sunrise and sunset table (a plain table, no network), and two
  scoring weights.
- **Scored placement** (`src/layout.ts`). `propose_week_layout` now
  scores every candidate slot instead of taking the first. Each block
  carries a `score` and a `reason`; need that has no acceptable slot
  comes back under `unplaced` with the reason.
- **Four tools**: `get_layout_preferences`, `set_layout_preferences`,
  `set_day_shape`, `set_layout_config`. `propose_week_layout` gains
  `ignore_preferences`.

Nothing is stored unless one of the set tools is called, and with
nothing stored the proposal is the same as before: every existing
layout test passes unchanged.

## Storage

All three layers are JSON rows in the existing `settings` key/value
table (`layout_config`, `layout_day_shape:<category>`,
`layout_prefs:<type>:<id>`). No schema change, no migration.

## Shared files touched

- `src/mcp/tools/index.ts`: one import block, four tools added after
  `propose_week_layout`, one option and a doc comment on that tool.
- `tests/mcp-tools.test.ts`: four names added to the surface list.
- `docs/unified-envelope.md`: the auto-layout bullets rewritten, a
  "Layout preferences" section and four rows in the tool table.

Not touched: `src/db/schema.sql`, `src/db/migrate.ts`, `src/gui/`,
`plugin/skills/`, `website/`.

## How to try it on demo data

```
npm ci && npm run build
cp demo/calendrome-demo.db /tmp/layout-demo.db
CALENDROME_DB=/tmp/layout-demo.db npm start     # MCP server on a copy
```

Then, through the MCP tools:

```
set_day_shape({ category_id: 'work',
  shape: { morning: { deep: 1 }, afternoon: { light: 1 } } })
set_layout_preferences({ envelope_type: 'project', envelope_id: '<id>',
  preferences: { energy: 'deep' } })
propose_week_layout({ week_start: '<a Monday>' })
propose_week_layout({ week_start: '<a Monday>', ignore_preferences: true })
```

## First things to look at

1. `tests/layout-preferences.test.ts`: the "matches energy to the day
   shape" and "over-full week" tests show the behaviour end to end.
2. The header comment of `src/layout.ts`: the scoring rule in one
   paragraph.
3. The December daylight regression test: the bug that prompted this
   (an outdoor activity proposed after dark).

## Limits

- Greedy per turn, not a global optimum. A tight week can leave short
  unusable gaps around meetings, and the unplaced reason then names
  the largest obstacle, not every one.
- The spread penalty and the daily block limit count proposed blocks
  only, not blocks already on the grid.
- Habits take no layout preferences: the proposer does not place
  habit instances, so "this habit around noon" still lives in the
  habit's own start time.
- The default daylight table is a generic mid-latitude approximation.
  Set real values with `set_layout_config`.
- No GUI or skill wiring: preferences are set through the MCP tools.

## Owner decisions

1. Should habits be laid out by the proposer (and take preferences),
   or keep their fixed start times? Recommended: keep fixed for now.
2. Should existing blocks count toward the spread penalty and the
   daily limit? Recommended: yes, as a follow-up.
3. Is "avoided time is never used" right, or should a negative weight
   only be a strong penalty? Recommended: keep it strict; unplaced
   need with a reason is easier to act on than a block in a bad slot.
4. Default day parts and their bounds. Recommended: keep, tune per
   user.

## Verification

See the final report for the exact numbers from this worktree
(`npx tsc --noEmit`, `npx vitest run`, `npm run build`).
