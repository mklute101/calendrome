# AI track: calendrome as a shared human + agent schedule

**Status:** design draft plus a working prototype. D1 is decided
(option a, see section 4). D2-D15 were decided 2026-12-08 by
accepting the prototype's interim behaviour (section 9); the
"Decision needed" notes below record the options that were weighed.
**Issues:** #36 (data model), #43 (runtime). Touches #127 (consent
shape), #137 (planner coverage), #13 (forecast).
**Supersedes:** `docs/superpowers/specs/2026-10-27-agent-schedule-design.md`,
the first draft on this branch. Its proposed model (actor on the task,
agent tasks are placed not queued, firing is a polled read) is kept
unchanged and restated here; its eight open decisions are folded into
the list below with the same numbering where they survive.
**Prototype:** `src/agent-tasks.ts`, `src/agent-runs.ts`, the
`list_due_agent_tasks` / `record_agent_run` / `finish_agent_run` /
`hand_back_agent_run` / `list_agent_runs` tools, `GET /api/agent-tasks`,
`GET /api/agent-runs`. Tests: `tests/agent-tasks.test.ts`,
`tests/agent-runs.test.ts`.

---

## 1. The problem, concretely

The owner already runs background agents overnight against calendrome
itself: several worktrees, one agent each, each with a brief. In the
morning the results exist as branches, review files and summaries in
chat transcripts. Getting them into the schedule happens by hand:
create a task, paste the summary into its notes, place a review block.

Three things are wrong with that, and they are the same three things
CLAUDE.md's principles are about:

- **If it's not on the calendar, it's not real.** Agent work that
  lives in a chat transcript is not on the calendar. The review it
  creates is not on the calendar either until someone places it.
- **Work expands to fill the time allotted.** Reviewing agent output
  is real human time, and nothing budgets it. Four agents produce
  four reviews; the week does not know.
- **One sentence, never a click path.** "The bugs agent finished;
  review it at nine" should be one call, not a paste-and-place
  session.

So the ask is not "let agents use calendrome" (they can already: the
MCP tools are actor-neutral). The ask is that **agent work and its
results are first-class rows that the human's week reacts to**: the
run is recorded against the task, the results land in the task notes
and on the placed block, and a review placement appears in the human's
week, inside the human's budget.

## 2. What already holds

The first draft's reading stands and is worth repeating because it is
what keeps this small:

1. The timeline substrate (`time_entry`) is actor-neutral. Nothing in
   it says the minutes were human minutes.
2. Every write goes through core functions shared by the MCP tools and
   the GUI. There is no second write path to build for agents.
3. Budgets are envelopes over `time_entry`. Whether agent time is
   budgeted is a question of *whether it is written as a time_entry at
   all*, not a schema question.

Point 3 is the hinge of this design: the prototype answers "does agent
time consume the human's hours" by **never writing agent wall-clock as
a time_entry**. It is recorded on the run row. The budget system
cannot see it, so it cannot spend it.

The one time_entry an agent task does get is its *placement* (the
block that says when the agent is scheduled to work). Since D1 was
decided, that row carries its own source, `agent_placement`, and every
reader of the human's hours leaves it out (section 4).

## 3. Data model

### 3.1 Who executes a task: `tasks.actor`

Kept from the first draft: `actor TEXT NOT NULL DEFAULT 'human'`,
values `human | agent`, validated in core (`assertActor`), accepted by
`create_task` / `update_task`, filterable in `list_tasks`. An agent
task is placed on the grid like any other task; its UNCONFIRMED
placement is the trigger window.

Why the task and not the entry: "who does this" is decided once, at
planning time, and the placements follow. A task that is "agent
drafts, human reviews" is two tasks linked by `depends_on`, which is
exactly what the hand-back creates.

**Decision needed (D8, from the first draft): one actor value, or
named agents?** The prototype validates two values. The column is
TEXT, so `agent:reviewer` fits later. The run record carries a free
`agent` label (`'overnight/bugs'`, `'claude-code'`) which covers the
reporting need without namespacing the task. Recommendation to
discuss: keep `actor` binary, name the runtime on the run.

**Decision needed (D6, from the first draft): is `actor = 'agent'` a
permission?** Marking a task agent-runnable in a planner conversation
is one sentence away from an agent doing it. The prototype treats the
flag as a plain attribute and the placement as the consent (the same
reading CLAUDE.md gives placement outside a window: "scheduling
outside the window *is* the override"). The alternative is a
`take_time`-style preview step (#127: the tool never picks for you).
Nothing in the prototype blocks either answer.

### 3.2 What happened: `agent_runs`

New table, additive (`CREATE TABLE IF NOT EXISTS`, no column changes
elsewhere), one row per execution:

| column | meaning |
|---|---|
| `task_id` | the agent task (must have `actor = 'agent'`) |
| `agent` | free label for the runtime that ran it |
| `status` | `running` / `succeeded` / `failed` / `cancelled` (CHECK) |
| `started_at`, `finished_at` | canonical UTC; `finished_at >= started_at` (CHECK) |
| `time_entry_id` | the placement that triggered it, `ON DELETE SET NULL` so skipping or completing away the placement never fails |
| `summary` | one paragraph for the human |
| `outputs` | JSON array of `{kind, ref, label?}`: branch, file, url, pr, worktree path |
| `notes` | longer free text: log excerpt, caveats, what was not done |
| `review_needed` | default 1; `0` for runs nobody needs to look at (lint, reports) |
| `review_task_id` | set by the hand-back |

`review_open` is **derived**, never stored: a finished run with
`review_needed = 1` whose review task is absent or not yet
COMPLETE/ARCHIVED. Completing the review task closes the loop through
the ordinary `complete_task`, so there is no second "acknowledge"
verb to learn.

**Decision needed (D2, from the first draft): do agent hours mean
anything?** The run row records wall-clock because it is free and
answers "when". Whether anything should *sum* it (a per-project
"agent minutes this week" readout, an envelope, a timesheet column)
is open. The prototype sums nothing.

**Decision needed (D9): where do artifacts live?** `outputs` holds
references, not content. A review file written by an agent in a
worktree is a path that may not exist next week. Options: (a)
references only, as now; (b) copy small text artifacts into
`agent_runs.notes` at finish time; (c) an `artifacts` blob table.
Recommendation: (a) for now, with the skill instructing agents to put
the durable summary in `summary` and keep `outputs` to things with a
stable address (branches, PRs, URLs).

### 3.3 Results land where the owner looks

A terminal run (recorded as finished, or finished later) appends a
plain-text block to the agent task's `notes`:

```
--- Agent run #7: succeeded (2026-07-15T02:00:00Z to 2026-07-15T03:10:00Z, agent: overnight/bugs) ---
Bisected to the timezone helper; fixed and green.
Outputs:
- branch: overnight/bugs
- file: REVIEW.md (what changed)
One test skipped pending a product call.
```

and mirrors the same block (prefixed with the task title) onto the
UNCONFIRMED placement that triggered the run, so the placed block on
the grid says what happened in it. Confirmed history is never
relabelled, same rule as `relabelTimeEntry`. Re-rendering a run's
block replaces its previous one rather than duplicating.

**Decision needed (D10): notes as the results channel.** Appending to
`tasks.notes` is the zero-schema way to make results show up
everywhere notes already show (task panel, `/docs`, the placed
block's description, Jira-shaped planner reads). The cost is that
notes become long and structured-by-convention. The alternative is to
leave notes alone and have surfaces read `agent_runs` directly. The
prototype does both (writes the block *and* keeps the structured row)
so either can be dropped later.

## 4. Capacity: agent time and human budgets

The rule the prototype enforces, and the one thing this track should
not drift on without a decision:

> **Agent time never consumes the human's hours. Human review time
> always does.**

Mechanically:

- An agent run writes **no** `time_entry`. Wall-clock lives on the run
  row.
- **An agent placement is scheduling intent, not human time (D1,
  decided: option a).** `place_task` on a task with `actor = 'agent'`
  writes the placement with source `agent_placement`
  (`src/time-entry-sources.ts`). `humanTimeSql` filters it out of every
  sum over the human's hours: project budgets and envelopes (so kept
  weeks too), supply (including `scheduled_outside_minutes`),
  `list_pending_review`, the timesheet summary and export, the Harvest
  push and its unconfirmed-entry guard, week insights, wrapped, and the
  free time `propose_week_layout` works from. Reads that ask "is this
  task placed" (unplace, skip, complete, `list_due_agent_tasks`, the
  health checks) accept both placement sources, so an agent placement
  still queues work for the runtime and still moves, skips and clears
  like any placement. Confirming one is allowed but changes nothing in
  the human's numbers; it is not offered in pending review.
- Changing a task's `actor` re-sources its pending placements;
  confirmed history keeps the source it was confirmed under (it may
  already be in a timesheet or Harvest).
- The hand-back's review is human time. Either it is the human block
  the run **feeds** (see below), which was already in the budget, or it
  is a review task placed through `placeTask` like any other block: it
  counts as `scheduled_minutes` against the project envelope, shows in
  `list_pending_review`, is confirmed in the morning brief, and pushes
  to Harvest. (Test: `scheduled_minutes` goes up by exactly the review
  duration, and not by the agent block.)
- Tests: `tests/agent-placement-hours.test.ts` adds pending and
  confirmed agent placements to a week and asserts every reader above
  returns exactly what it returned before.

**Migration.** SQLite cannot alter a CHECK in place, so the first boot
of this build rebuilds `time_entry` once (`rebuildTimeEntryForAgentPlacements`
in `src/db/migrate.ts`): new table from `schema.sql`, rows copied by
column name with ids preserved, old table dropped, renamed, indexes and
the view recreated, foreign keys checked for new violations before
commit. A file database is first copied to
`<db>.pre-agent-placement.bak`. Pending placements of agent tasks are
moved to the new source on every boot (an older build still writes
`placement`); confirmed ones are left alone.

**Decided (D1): option (a).** An agent placement never becomes human
time, whether it is skipped, left pending or confirmed. Agent minutes
are visible (the run row, the week view's agent lane and its per-day
agent total) but never summed into an envelope. Option (b), a
per-project agent sub-envelope, stays possible later because the
source makes agent rows trivially selectable; nothing reads them for
budgeting today (D2 remains open).

### 4.1 Feeds: the block a run prepares for

An agent placement can name the human block it prepares for:
`place_task { task_id, start, feeds_time_entry_id }` (agent tasks only;
the target must exist, be pending, and not be an agent placement).
The link lives on the placement because each placement of a split or
recurring agent task can prepare a different block; `record_agent_run`
copies it onto the run (`agent_runs.feeds_time_entry_id`) so it
survives the agent placement being skipped or cleared on completion.

`hand_back_agent_run` then:

- **feeds a live block, no `review_at`:** appends the run block to the
  fed block's notes ("Prepared by agent task: ..."), creates no review
  task, and returns `fed_block` plus a `note`. The fed block *is* the
  review: confirming it closes `review_open`. No new human time is
  placed.
- **feeds a block and `review_at` is given:** both: results on the fed
  block, and a review task placed at `review_at`.
- **feeds nothing (or the fed block is gone or already confirmed), no
  `review_at`:** the previous behaviour, a review task left unplaced,
  with a `note` saying it is unplaced and how to place it. Calendrome
  still never picks the slot (D12).

`agent_runs.handed_back_at` records the hand-back, since a fed run may
have no review task; one hand-back per run still holds.

**Decision needed (D11): does agent capacity need its own supply?**
The human has `get_supply` (window minus meetings minus blocks). An
agent's capacity is a concurrency and cost question, not a
window question: four worktrees at once, a token budget, a laptop
that must be open. Nothing here models it. The planner can still
over-schedule agents without warning. Out of scope until a real limit
bites.

## 5. The hand-back loop

```
[agent finishes]
   -> record_agent_run / finish_agent_run      (results on the run row,
                                                 block appended to task notes
                                                 and the placed block)
   -> hand_back_agent_run { review_at? }       (review task: human, same
                                                 project, depends_on agent
                                                 task, notes = results;
                                                 placed via placeTask;
                                                 agent task COMPLETE)
[morning brief]
   -> list_agent_runs { review_open: true }    ("ran overnight" section)
   -> list_pending_review                      (the review block is just
                                                 another pending entry)
[human reviews]
   -> confirm_placement + complete_task        (review_open -> false)
```

Properties:

- **One hand-back per run.** A second call throws; the first review
  task is the record.
- **Failure is a hand-back too.** A `failed` or `cancelled` run can be
  handed back with `complete_agent_task: false` so the agent task
  stays open and the review ("unblock the agent") still lands in the
  week.
- **No new review surface.** The review is a task; it behaves like
  every task in the GUI, the planner skills and the timesheet.

**Daytime orchestration uses the same loop (#219).** `/calendrome:today`
Phase 2 keeps the main thread conversational and delegates slow or
multi-step work to two plugin subagents (`plugin/agents/`):
`calendrome:calendrome-scout` reads and digests, `calendrome:calendrome-runner`
carries out decided writes. The hand-back is the same shape as the
overnight one, minus the run row: results land in calendrome (a dated
block appended to the task's notes, a placement on the existing task)
and the chat gets one line. No agent run is recorded for these
in-session delegations today; if daytime delegations should show in
the agent lane or in `list_agent_runs`, the runner's brief gains
`record_agent_run` / `finish_agent_run` with no change to the tools.

**Decision needed (D3, from the first draft): who confirms the agent
placement?** Settled by D1: an agent placement is not in pending
review, so the morning brief has nothing to ask about it. Whether the
hand-back should also clear it from the grid is open; today it stays
as the lane's record of when the agent was scheduled.

**Decision needed (D12): who places the review?** When the run feeds a
block, that block is the review (section 4.1) and nothing needs
placing. Otherwise the prototype accepts `review_at` and leaves the
review task unplaced without it (it appears in the task panel and the
week planner's gaps; the hand-back's `note` says so). Options: the
runtime proposes a slot (first free work-window slot after the run),
the morning brief proposes it, or it is always explicit. Auto-placing
is the "just place this for me" question CLAUDE.md leaves open.

**Decision needed (D13): what completes the loop for `review_needed =
0` runs?** They never show as `review_open`. Whether the morning
brief should still list them under "ran overnight, nothing to review"
(as #174/#183 list auto-closed tasks so nothing vanishes) is a skill
choice. Recommendation: list them, one line each, no question.

## 6. Triggering runs: routines, `/loop`, hooks

Calendrome never executes anything. The schedule says what is due;
the runtime decides whether to act. This is the same line CLAUDE.md
draws for calendar sync (calendrome never reaches out; the AI does
and pushes data in).

The read is `list_due_agent_tasks({ since?, until? })`: agent tasks
that are live (NEW/SCHEDULED/IN_PROGRESS) with an UNCONFIRMED
placement starting in the window, oldest first, each with its
placement id. Confirming or skipping the placement dequeues.

The three bridges from #43, as they map onto the prototype:

| bridge | what calls what | what it is good for |
|---|---|---|
| **A. `/loop`** | `/loop 5m /calendrome:agent-tick`: the tick calls `list_due_agent_tasks`, for each task `record_agent_run { status: 'running' }`, executes the task body, `finish_agent_run`, `hand_back_agent_run`. | in-session firing at a chosen cadence; a laptop that stays open |
| **B. `SessionStart` hook** | same tick, once, with `since` = last tick: backfill of everything that fell due while no session was open. Composes with A. | "when I open Claude Code in the morning, the standup-prep agent has run" |
| **C. routines / schedule** | a scheduled cloud or local routine runs the tick on a cron. The tick is identical; only the clock differs. The plugin already ships a `UserPromptSubmit` / `PreToolUse` hook (`plugin/hooks/gui-autostart.mjs`), so a second hook script is the established shape. | real overnight scheduling without a session; this is how tonight's agents actually ran |

The tick skill does not exist yet. Its shape is fixed by the tools:

1. `list_due_agent_tasks({})`; exit silently if empty.
2. For each: `record_agent_run({ task_id, agent, time_entry_id, status: 'running' })`.
3. Run the task body (see D5).
4. `finish_agent_run({ id, status, summary, outputs, notes })`.
5. `hand_back_agent_run({ run_id, review_at?, review_minutes? })`.
6. Loop in case more fell due during 3.

**Decision needed (D4, from the first draft): A, B, C or all?** The
read serves all three. The prototype commits to none. Tonight's
practice (C, by hand) suggests C is the one that matters and A/B are
conveniences.

**Decision needed (D5, from the first draft): what is the task
body?** `notes` is free text and already carries links for human
tasks; the prototype appends run blocks to it, which makes it a
poor place for an executable prompt (the prompt would be followed by
its own results). Options: a `prompt` column on tasks; a convention
("the first paragraph of notes is the brief"); a reference to a
skill or file in `outputs`-style form on the task. Recommendation:
a nullable `tasks.prompt` column, additive, in the next slice.

**Dry-run tick (built).** `node scripts/agent-tick.mjs --dry-run
[--since ISO] [--until ISO] [--json]` prints the plan a tick would act
on: each due agent task with "would launch", or "would skip" because a
run is in progress for it (the lease D14 asks about) or because its
placement already has a finished run (a failure is handed back, never
retried). It shows the fed block and the brief (the first paragraph of
the notes before any run block, pending D5). It opens the database
read-only, runs no migration and launches nothing; without `--dry-run`
it refuses. No scheduler (launchd, cron) is wired to it.

**Decision needed (D14): idempotency of the tick.** If a tick records
a run and crashes before finishing it, the next tick sees the same
due task (its placement is still UNCONFIRMED) and a `running` run.
The prototype has no lease. Options: the tick skips tasks with a
`running` run younger than N minutes; or `record_agent_run` refuses
when a running run exists for the task. Recommendation: the refusal,
with a `force` flag, once a tick skill exists.

## 7. Surfaces

### 7.1 MCP tools (built)

| tool | role |
|---|---|
| `create_task` / `update_task { actor: 'agent' }` | mark agent-runnable |
| `list_tasks { actor }` | who owns what |
| `list_due_agent_tasks { since?, until? }` | the runtime poll |
| `record_agent_run` | live (`running`) or after the fact (`finished_at`) |
| `finish_agent_run` | close a live run with results |
| `hand_back_agent_run` | review task + optional placement + complete agent task |
| `list_agent_runs { task_id?, status?, review_open?, limit? }` | the morning-brief / panel read |

All run tools live in the `// -------- agent runs (prototype) --------`
section of `src/mcp/tools/index.ts`, after `list_due_agent_tasks`.

### 7.2 GUI

- `GET /api/agent-tasks?since=&until=` (first draft): due agent tasks.
- `GET /api/agent-runs?review_open=1&task_id=&status=&limit=`: runs
  joined with task title, project, review task status and the review
  placement's span, the run's own placement span, and the fed block
  (`feeds_start_at`, `feeds_status`, `feeds_title`), plus
  `counts: { running, review_open }` for a badge.
- `GET /api/week` carries `agent_lane` (`src/gui/agent-lane.ts`): one
  item per agent placement or run in the range with a display state
  (`queued`, `running`, `review`, `reviewed`, `failed`), its span, and
  the fed block. Agent placements are no longer in `placements`.

**The agent lane (built, read-only).** When the week has any agent
work, each day in the timeline gets a narrow hatched lane on its
right. Items render by state: queued is a dashed outline, running is
accent-filled with a moving bottom edge, needs review carries an
underfunded stripe, reviewed is muted with a done glyph, failed
carries an overspent stripe. Form (dash, hatch, glyph) is spent before
hue, and the hues are the existing state tokens. Work outside the
visible hours (overnight runs) stacks as chips at the lane's top or
bottom edge. A run that feeds a block shows an arrow; the fed human
block or meeting shows "waiting on agent", "from agent" or "agent
failed" in its meta line. The tooltip names the state, the span, the
fed block and the agent. The day header keeps the human total where it
was and shows agent time above the lane; the two are never added. The
lane takes no clicks or drops (D15). Drawn links between a run and its
fed block (as in the design mockup) are not built yet.

The remaining intended shapes:

- An agent task's placement renders visually distinct (the first
  draft proposed a glyph plus a dotted outline, not a new color
  channel, because color is already spent on budget state).
- The task panel shows a small "Agent runs: N to review" row backed
  by `counts.review_open`, expanding to the list; each row links to
  its review task.
- The review task is an ordinary task row; no special casing.

**Decision needed (D15): can the GUI create or trigger agent work?**
Conversation is the planning brain (#86). The prototype keeps agent
task creation, run recording and hand-back MCP-only; the GUI reads.
The one GUI write that is tempting is "hand back now" on a finished
run. Deferred.

### 7.3 Skills

- **`/calendrome:today`, morning brief:** a step after yesterday's
  pending review calls `list_agent_runs { review_open: true }` and
  renders a "Ran overnight" list (task, status, one-line summary,
  review block if placed). The skill text is not changed in this
  slice; the proposed wording for that step is in
  `AI-TRACK-REVIEW.md` for the owner to accept or edit.
- **`/calendrome:week`:** should render agent tasks distinctly in
  the scheduled-blocks section and offer `place_task` for review
  tasks that are still unplaced. Not changed in this slice (#137
  already lists the week skill's coverage gaps; fold this in there).
- **A tick skill** (`/calendrome:agent-tick` or similar) per section
  6. Not built; its contract is the six steps above.
- **The agent's own brief:** an agent executing a calendrome task
  should be told, in its prompt, to `record_agent_run` at start and
  `finish_agent_run` + `hand_back_agent_run` at the end, with the
  review placed at the next work-window slot. That is one paragraph
  in whatever launches the agent (a routine's prompt, a worktree
  brief). The prototype's tools are the whole contract.

**Decision needed (D7, from the first draft): timesheet export and
Harvest.** Because agent runs never write `time_entry`, exports are
unchanged and contain only human hours, including review time. If a
client should see agent hours, that is D1(b)/(c) plus an export
column. Nothing to do until D1 is decided.

## 8. Tonight's manual flow, with the prototype

What happened by hand, generically: the owner wrote briefs for
several agents (restyle, insights, bugs, this track), launched them
against separate worktrees, and will in the morning read each
worktree's review file, decide what to merge, and place review time.
Nothing of that was in calendrome except, possibly, a hand-made task
per track.

With the prototype, the same evening looks like this. Every call is
an existing tool; no step is new ceremony, and no step touches Google
Calendar.

**Evening, planning (human + planner conversation):**

```
create_task { project_id: 'calendrome', title: 'Overnight: fix reported bugs',
              duration_minutes: 240, actor: 'agent', priority: 'HIGH',
              notes: '<the brief>' }
place_task  { task_id: 101, start: '<tonight 01:00 local as ISO>' }
```

Repeated per track. Four agent blocks now sit on the grid from 01:00
to 05:00, visibly agent work, consuming none of the human's supply.

**Launch (the routine or the owner, per agent brief):**

```
record_agent_run { task_id: 101, agent: 'overnight/bugs', status: 'running' }
```

The task moves to IN_PROGRESS. `list_agent_runs { status: 'running' }`
answers "what is running right now" from any session.

**Finish (the last thing each agent does):**

```
finish_agent_run {
  id: 7, status: 'succeeded',
  summary: 'Fixed 3 of 4 reported bugs; the 4th needs a product call (see notes).',
  outputs: [
    { kind: 'branch', ref: 'overnight/bugs' },
    { kind: 'file', ref: '<worktree>/BUGS-REVIEW.md', label: 'review file' }
  ],
  notes: 'Tests: 581 passed, 6 skipped. The 4th bug is a timezone decision, not a fix.'
}
hand_back_agent_run { run_id: 7, review_at: '<tomorrow 09:00 local as ISO>', review_minutes: 45 }
```

Now: the agent task's notes end with the run block; the 01:00 to
05:00 placed block carries the same block as its description; a human
task "Review: Overnight: fix reported bugs" exists in the same project,
`depends_on` the agent task, with the summary and the branch and file
references in its notes, placed 09:00 to 09:45 and counted against the
project's envelope; the agent task is COMPLETE.

**Morning (`/calendrome:today`):**

- Step 0 lists yesterday's pending entries. The four agent blocks are
  not among them: they are agent time (D1), so there is nothing to
  confirm or skip. They stay in the week view's agent lane with their
  run blocks as notes.
- Step 0.5 renders `list_agent_runs { review_open: true }`: four
  rows, each a one-line summary and "review 09:00 to 09:45".
- The review blocks are ordinary placements: the owner opens the
  review file from the task notes, merges or not, confirms the block
  with actual minutes, completes the review task. `review_open` goes
  false; nothing else to do.

What was done by hand tonight and is not by hand with the prototype:
creating the record of what ran, pasting results into notes, placing
the review, and knowing in the morning which runs still need a look.
What is still by hand: deciding the review slot when the run feeds no
block (D12).

## 9. Decisions needed (collected)

Numbering continues the first draft's; D1-D8 are its decisions,
restated with what the prototype did in the meantime. All are
decided: D1 as (a), D2-D15 as the interim behaviour below (accepted
2026-12-08, #36).

| # | decision | prototype's interim behaviour |
|---|---|---|
| D1 | What happens to the agent task's placement: skip, confirm into an agent sub-envelope, or confirm into the project cap | **Decided: (a).** Source `agent_placement`, excluded from every human-hours reader; confirm or skip changes no human number |
| D2 | Do agent hours mean anything (sum them, show them, budget them) | wall-clock recorded on the run row only; nothing sums it |
| D3 | Who confirms the agent placement; should hand-back auto-resolve it | nobody needs to: it is not in pending review; it stays on the grid as the lane's record |
| D4 | Runtime bridge: `/loop`, SessionStart hook, routines, all | none committed; one read serves all |
| D5 | Where the executable task body lives (`notes`, `prompt` column, skill ref) | `notes`, which run blocks now also append to |
| D6 | Is `actor = 'agent'` a permission needing a `take_time`-style preview | plain attribute; placement is the consent |
| D7 | Timesheet export and Harvest treatment of agent time | exports and the Harvest push see only human hours, including review time; agent placements are filtered out |
| D8 | Binary actor vs named agents | binary actor; runtime named on the run (`agent` label) |
| D9 | Where artifacts live (references vs copies vs blob table) | references in `outputs`, summary in `summary` |
| D10 | Task notes as the results channel vs reading `agent_runs` only | both written |
| D11 | Does agent capacity need its own supply or concurrency model | no |
| D12 | Who places the review and when (explicit, runtime proposes, brief proposes) | the fed block is the review when there is one; else explicit `review_at`, else unplaced with a note |
| D13 | Should `review_needed = 0` runs still be listed in the brief | not `review_open`; skill text says list them without a question |
| D14 | Tick idempotency: lease, refusal on an existing running run, or nothing | the dry-run tick skips a task with a running run and a placement that already ran; nothing enforces it in the tools |
| D15 | Any GUI writes for agent work ("hand back now") | GUI reads only; the agent lane is read-only |

## 10. Non-goals of this slice

- Executing anything inside calendrome.
- A tick that launches anything, a routine definition, a launchd job
  or a hook script (section 6 gives their contract; only the dry-run
  tick exists).
- GUI writes for agent work, and drawn links between a run and its fed
  block (section 7.2).
- Any envelope type for agent time (D2, D11). The D1 change removes
  agent placements from the human's numbers; it adds no agent budget.
- Long-running or multi-session agent work; cross-machine scheduling.
