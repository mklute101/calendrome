# Unified envelope: review notes

Branch `overnight/unified-envelope`, built on `overnight/integrated`.
Local commits only. Spec: `docs/unified-envelope.md`.

## What changed

- **The week assignment is the ask (#188, option a).** A goal or habit
  with an explicit row for the week asks that many minutes. A snoozed
  envelope asks nothing. The habit frequency meter follows the
  assignment.
- **Floor and ceiling targets.** A project has `target_direction`
  (`ceiling` by default, or `floor`) and a `billable` flag. A floor
  project is an umbrella: it rolls up the time of its goals and habits
  and nags up, not down. Supply counts an umbrella and its activities
  once.
- **Task-less blocks.** `place_block` reserves time against a project
  with no task, or against a goal. The week view names the block from
  its notes.
- **Week layout proposal.** `propose_week_layout` proposes blocks from
  assignments alone, inside category windows, around existing entries
  and blocked time. Nothing is written unless `apply` is true.
- **Week modes.** `set_week_mode` (light, perfect, normal, ambitious)
  scales every floor in one call. Ceilings are reported under
  `needs_confirmation`, not scaled. Hand-set rows and snoozes are kept.
- **Snooze.** `snooze_envelope` / `unsnooze_envelope`: one envelope, one
  week, gone at the week boundary. Snoozing a floor project snoozes its
  activities for that week.
- **Standing targets with history.** `set_standing_target` and
  `list_target_history`; every change records the week it applies from.
- **Kept week.** `lock_week_intent`, `get_week_summary`,
  `get_kept_weeks`.

Files: `src/week-plan.ts`, `src/layout.ts` (new); `src/assignments.ts`,
`src/standing-assignments.ts`, `src/placement.ts`, `src/projects.ts`,
`src/supply.ts`, `src/db/schema.sql`, `src/db/migrate.ts`,
`src/mcp/tools/index.ts`, `src/gui/week-data.ts`,
`src/gui/app/lib/weekdays.ts`, `src/gui/app/types.ts`;
tests in `tests/unified-envelope.test.ts`.

## Where it stops

Built, in the spec's priority order: (1) #188 a and task-less project
blocks, (2) week modes and snooze, (3) kept week, (4) umbrellas, as
floor projects over the goals and habits that already point at them.

Not built:

- **(5) The single `envelopes` table.** Projects, goals and habits are
  still three tables behind one read model (`getEnvelopes`). The target
  schema and migration plan are in the spec. This is the first owner
  decision.
- Activities without a minimum (a goal still needs a positive target).
- GUI controls for modes, snooze and project blocks. Blocks render and
  can be moved, confirmed and skipped; they are placed through MCP.
- Planner skill updates (`/week`, `/today`) and website docs.
- `get_project_budget` / `get_all_budgets` still describe a floor
  project in cap terms; `get_envelopes` is the correct read for it.
- `list_goals` progress still reports the derived ask; `get_envelopes`
  carries the #188 behaviour.

## Migration

`migrateUnifiedEnvelope` runs inside `migrate()`. It adds columns and
tables, writes baseline history rows, and relabels week rows that were
already snoozes (`minutes NULL`) as `origin = 'snooze'`; it rewrites no
minutes. An
older build fails against a migrated database only if it selects columns
by position; restart every MCP server and the GUI after switching
branches, as with #173.

A proof run against a private copy of a real database is recorded
outside git: `.overnight-private/MIGRATION-PROOF.md`. A sample layout
for one week from the same copy: `.overnight-private/SAMPLE-WEEK.md`.

## Run it on the demo database

```bash
npm ci && npm run build
cp demo/calendrome-demo.db /tmp/unified-demo.db
CALENDROME_DB=/tmp/unified-demo.db CALENDROME_NOW=2026-10-16T12:45:00Z PORT=3941 npm run gui
# http://127.0.0.1:3941
```

To call the tools against the same file, point an MCP client at
`dist/src/mcp/server.js` with `CALENDROME_DB=/tmp/unified-demo.db`. Do
not point it at a real database until the branch is reviewed.

## Verification

After the second pass:

- `npx tsc --noEmit`: clean
- `npx vitest run`: 708 passed, 61 files (63 tests for this work: 26 in
  `tests/unified-envelope.test.ts`, 37 in
  `tests/unified-envelope-regressions.test.ts`)
- `npm run build`: clean
- `npm run test:e2e`: 19 passed

## Second pass

An independent review found ten defects in the first build. All ten are
fixed; each has a regression test that fails on the first build. The
list, with what changed, is in `docs/unified-envelope.md` under "Second
pass". In short:

| # | Defect | Fix |
|---|---|---|
| 1 | Unlocked past weeks judged against today's target | History keeps the replaced value; `update_goal` records; weeks before an envelope existed are left out; unknowable reads `no_record` |
| 2 | `normal` rounded targets to 15 minutes | Factor 1 is exact |
| 3 | Any mode or snooze re-snapshotted the whole lock; finished weeks could be re-locked | Re-lock scoped to what the call changed; finished weeks refused |
| 4 | Cleared habit target read "no target" in the summary | Falls back to the frequency ask |
| 5 | Unconfirmed ceiling kept the previous mode's row | Reverts to standing, reported under `needs_confirmation` |
| 6 | Snoozes from before the migration labelled manual | Migration labels them `snooze` |
| 7 | Layout proposed one hour to two categories | A block comes out of every category's free time |
| 8 | `set_standing_target` without `minutes` removed the target | Error; removal needs `minutes: null` or `clear: true` |
| 9 | `set_week_mode` saved factors before validating | One transaction |
| 10 | Snooze discarded the row it replaced | Remembered on the row, restored by unsnooze |

Reviewer concerns that turned out real and are fixed: surplus habit
sessions used the fixed slot time of a session that had been moved; a
future-dated standing change took effect immediately; a standing row
written outside the history (an older build) was never recorded. With
mixed category timezones, snooze now defaults to the envelope's own week.

Kept as intended: the layout fills a ceiling up to its cap; activities
of a snoozed umbrella take the week's mode.

New in the schema: `assignments.prior_minutes`, `prior_origin`,
`prior_note`. New behaviour to know about: a mode, lock or snooze on a
week that is already over is an error, and `set_standing_target` with a
future `effective_week` is an error.

Coverage added with categories on America/Chicago: Sunday evening and
Monday early morning, an evening entry whose UTC day is in the next
week, mixed category timezones, and the spring-forward and fall-back
weeks including the transition day (167 and 169 hour weeks, 11 and 13
hour mornings in the layout). The migration test starts from the schema
as it was before this work (`tests/fixtures/`).

Not addressed: the migration still takes a short write transaction on
every boot (covered by the 5s busy timeout). `get_project_budget` and
`get_envelopes` still disagree for a floor project (listed under "Where
it stops").

## Look at these first

1. `tests/unified-envelope.test.ts`: the behaviour in examples, start
   with the "week modes" and "kept week" blocks.
2. `src/week-plan.ts`: `applyWeekMode` and `getWeekSummary`.
3. `.overnight-private/SAMPLE-WEEK.md`: whether an auto-laid week from
   hours alone looks like a week worth starting from.

## Known limits

- The layout fills category windows greedily. It knows nothing about
  time of day preferences per envelope (deep work in the morning,
  outdoor time in daylight), and it ignores habit instances that have
  not been generated yet.
- `perfect` differs from `light` only by its factor.
- The lock is explicit; nothing locks a week automatically.
- Kept-week history recomputes each week on read; fine for a year, not
  tuned beyond that.
- A JSDoc example in `src/mcp/tools/index.ts` (`create_task`) predates
  this branch and uses non-fictional names; worth a separate cleanup.

## Owner decisions

1. Build the single `envelopes` table now, or live with the additive
   layer first? Recommended: live with it for a week, then build it
   before any hosted work.
2. Default factors (light 0.5, perfect 0.75, normal 1.0, ambitious
   1.25). Recommended: keep, tune from use.
3. Should `perfect` behave differently from `light` beyond the factor?
   Recommended: no.
4. Should an under-delivered billable ceiling count as not kept?
   Recommended: no.
5. When is the week locked: end of `/week`, or automatically?
   Recommended: end of `/week`, with an automatic lock on first read
   after Monday noon if the week was never planned.
6. Activities with no minimum under an umbrella. Recommended: yes, with
   decision 1.
7. GUI: a mode switch and snooze control on the envelope rail.
   Recommended: after decision 1.
8. May `propose_week_layout` ever apply without confirmation?
   Recommended: no.
9. Which projects are floors, and which are billable? The migration
   marks a project billable only when it carries an invoicing id, and
   leaves every project a ceiling.
