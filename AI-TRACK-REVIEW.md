# AI track: overnight review

Branch `overnight/ai-track`, worktree
`.claude/worktrees/agent-a25473e5660affbe2`. Not pushed; no GitHub
state changed. The live `calendrome.db` was never opened.

## What was on the branch already, and what I did with it

An earlier agent had committed `021c807` (`docs+proto(agents): ...`):
the first-draft design spec with eight open decisions, `tasks.actor`
(`human | agent`, added by `migrate()`), `list_due_agent_tasks`, and
`GET /api/agent-tasks`. I kept all of it unchanged. Specifically kept:

- `tasks.actor` as the agent-runnable flag (no separate column).
- Agent tasks are placed, not queued; the UNCONFIRMED placement is the
  trigger window.
- `listDueAgentTasks` / `list_due_agent_tasks` / `/api/agent-tasks` as
  the runtime poll, untouched.
- The first draft's decisions D1-D8, restated under the same numbers.

What I changed: the spec file now carries a one-line "superseded by
`docs/ai-track.md`" status; everything else in it is as it was.

## What I built (commit `42d8241` plus the docs commit)

1. **`agent_runs` table** (`src/db/schema.sql`): additive `CREATE
   TABLE IF NOT EXISTS`, no column changes to any existing table.
   FK to the triggering placement is `ON DELETE SET NULL` so
   skipping or completing away a placement never fails. Registered
   in `migrate()`'s bookkeeping-stamp normalization list only.
2. **`src/agent-runs.ts`**: `recordAgentRun` (live or after the fact),
   `finishAgentRun`, `handBackAgentRun`, `listAgentRuns`,
   `buildAgentRunsPayload`, `renderRunBlock`. Two invariants:
   agent wall-clock never becomes a `time_entry` (so budgets, supply,
   timesheets and Harvest cannot see it); the hand-back is an ordinary
   human task in the same project (`depends_on` the agent task, notes
   carry the run block), optionally placed via `placeTask` so review
   time lands in the human's week and budget. A terminal run appends
   its block to the agent task's notes and to the UNCONFIRMED
   placement that triggered it (confirmed history untouched).
3. **MCP tools** (`src/mcp/tools/index.ts`, new `agent runs` section
   after `list_due_agent_tasks`): `record_agent_run`,
   `finish_agent_run`, `hand_back_agent_run`, `list_agent_runs`.
   Marking a task agent-runnable is the existing
   `update_task { actor: 'agent' }`.
4. **GUI read endpoint**: `GET /api/agent-runs?review_open=1&task_id=&status=&limit=`
   returning runs joined with task/project/review state plus
   `counts: { running, review_open }`. No rendering (the
   visual-direction track owns the week view right now).
5. **Design doc** `docs/ai-track.md`: data model, capacity rule,
   hand-back loop, triggering (routines / `/loop` / hooks), surfaces,
   tonight's flow with the prototype, and fifteen "Decision needed"
   items. Nothing ratified.
6. **CLAUDE.md**: one pointer sentence under "Calendars for your AI".
   No other wording changed.

## Tests, as actually run

`npx vitest run` at the final commit:

- **48 files passed, 2 skipped; 581 tests passed, 6 skipped, 0 failed.**
- Baseline before my changes (branch at `021c807`): 567 passed, 6 skipped.
- New file `tests/agent-runs.test.ts`: 14 tests covering migration
  idempotency on a fresh DB and on a temp copy of
  `demo/calendrome-demo.db` (migrated twice, row counts unchanged),
  record/finish lifecycle and task status moves, notes and placement
  block writes, validation (status, timestamps, outputs, FK), budget
  isolation (`confirmed_minutes` / `scheduled_minutes` unaffected by
  runs; review placement adds exactly its duration), FK SET NULL on
  skip, hand-back happy path and refusals, `review_open` derivation,
  list filters and counts, the four tool handlers end to end, and the
  HTTP route over a listening server.
- `tests/mcp-tools.test.ts` surface list updated with the four tools.
- `npx tsc -p tsconfig.json --noEmit`: clean.
- Not run: `npm run build` (Vite + docs extraction) and the Playwright
  e2e suite; nothing in this slice touches the SPA.

Merge check: see the last section.

## Decisions needed (full text in `docs/ai-track.md`, section 9)

| # | decision | prototype's interim behaviour |
|---|---|---|
| D1 | What happens to the agent task's own placement in the morning brief: skip, confirm into an agent sub-envelope, or confirm into the project cap | left UNCONFIRMED for the human; no new envelope type |
| D2 | Do agent hours mean anything (sum, show, budget) | recorded on the run row; nothing sums it |
| D3 | Who confirms the agent placement; should hand-back auto-resolve it | the human |
| D4 | Runtime bridge: `/loop`, SessionStart hook, routines, or all | none committed; one read serves all |
| D5 | Where the executable task body lives (`notes`, a `prompt` column, a skill ref) | `notes`, which run blocks now also append to |
| D6 | Is `actor = 'agent'` a permission needing a preview step (#127) | plain attribute; placement is the consent |
| D7 | Timesheet / Harvest treatment of agent time | unchanged; exports see only human hours incl. review time |
| D8 | Binary actor vs named agents | binary; runtime named on the run (`agent` label) |
| D9 | Where artifacts live (references, copies, blob table) | references in `outputs`, prose in `summary` |
| D10 | Task notes as the results channel vs reading `agent_runs` only | both |
| D11 | Agent capacity / concurrency model | none |
| D12 | Who places the review and when | explicit `review_at`, else unplaced |
| D13 | List `review_needed: false` runs in the brief | they are never `review_open`; proposed skill text lists nothing for them |
| D14 | Tick idempotency (lease, refusal on an existing running run) | nothing |
| D15 | Any GUI writes for agent work | reads only |

## Proposed skill wording (not applied)

The coordinator asked that plugin skills stay unchanged apart from
pointers. The morning-brief step the design calls for, as I would
insert it in `plugin/skills/today/SKILL.md` between Step 0 and Step 1
(and change Step 0's closing line to "Then proceed to Step 0.5."):

```
### Step 0.5 — Agent runs waiting for review

Agent-runnable tasks (`actor: 'agent'`) that ran since the last brief
leave their results on the task notes and on the placed block, and a
hand-back lands a review task in the week (prototype; see
`docs/ai-track.md`). Surface them so nothing an agent did vanishes:

    mcp__calendrome__list_agent_runs({ review_open: true })

If empty, skip to Step 1. Otherwise render one line per run — task
title, status, the summary's first sentence, and the review block if
one is placed (`review_start_at`), or "review unplaced" — and ask
nothing: the review placements are ordinary pending entries and get
confirmed in the usual EOD sweep. Example:

    Ran overnight — 2 runs waiting for your review:
      · Overnight: fix reported bugs   succeeded  "Fixed 3 of 4; the 4th needs a product call."  review 09:00–09:45
      · Overnight: insights view       failed     "Blocked on a missing fixture."                review unplaced

For a review that is unplaced, offer one sentence ("want the insights
review at 11?") and `place_task` the review task on a yes. Runs
recorded with `review_needed: false` do not appear here; do not go
looking for them.

Any agent task's own placement from last night shows up in Step 0's
pending list with the run block as its notes. How to resolve it
(skip, or confirm as agent time) is an open decision (`docs/ai-track.md`,
D1); until it is made, follow the user's sentence and do not
auto-confirm agent blocks.
```

For `/calendrome:week`: render agent tasks distinctly in "Scheduled
Task Blocks" and offer `place_task` for unplaced review tasks. I would
fold that into the #137 rework rather than edit the skill now.

For whatever launches overnight agents (routine prompt or worktree
brief), one paragraph: call `record_agent_run { task_id, agent,
status: 'running' }` first, and `finish_agent_run` then
`hand_back_agent_run { review_at }` last.

## Gaps and unfinished

- **No tick skill, hook or routine.** Section 6 of the doc fixes its
  six-step contract; nothing executes it. D4 and D14 should be decided
  first (the tick needs a lease or a refusal rule).
- **No GUI rendering.** `/api/agent-runs` exists with `counts` for a
  badge; the panel row and the agent-block styling are described in
  doc section 7.2 for the visual-direction track.
- **D1 is the one that bites first.** The morning brief will show the
  agent task's 01:00-05:00 placement as pending; confirming it as
  placed credits four machine hours to the project cap. Until D1 is
  decided the honest sentence is "skip the agent blocks".
- **Task body (D5).** `notes` now carries both the brief and the run
  blocks. A `tasks.prompt` column is the obvious next additive change;
  not done because it is a product choice.
- **`get_week_layout` / `list_pending_review` do not surface
  `actor`.** The rows carry `task_id`, so a caller can join, but the
  planner skills would want `task_actor` inline. Small additive
  change, not made to keep the diff off files other tracks touch.
- **Health check.** No invariant in `src/health/checks.ts` for
  agent_runs (e.g. a `running` run older than a day). Easy follow-up.
- **`npm run build` not exercised.** `scripts/extract-docs.mjs`
  reads the JSDoc blocks above the new tools; they follow the
  `create_task` shape but I did not regenerate `docs.json`.

## Merge check

`git merge-tree --write-tree` (no worktree touched) of this branch
onto `overnight/insights`, `overnight/visual-direction` and
`overnight/bugs` at 23:23 CDT: all three merge cleanly, no
conflicting paths. Files this branch touches that other tracks are likely
to touch too: `src/gui/server.ts` (one new route block before the
`/api/docs` comment), `src/mcp/tools/index.ts` (one new section
before `search_tasks`), `tests/mcp-tools.test.ts` (four names in the
surface list), `CLAUDE.md` (one sentence).
