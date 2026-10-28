# Calendrome as a shared human + AI-agent schedule — design

**Date:** 2026-10-27
**Status:** First draft, superseded by [`docs/ai-track.md`](../../ai-track.md), which keeps this model unchanged, adds the agent-run record and the hand-back loop, and carries the open decisions forward (same numbering, D1-D8). Nothing here is ratified.
**Tracking issues:** [#36](https://github.com/mklute101/calendrome/issues/36) (data model), [#43](https://github.com/mklute101/calendrome/issues/43) (runtime)
**Builds on:** the [commitment taxonomy](./2026-07-17-commitment-taxonomy-design.md) (#106) and the [time-entry unification](./2026-05-13-time-entry-unification-design.md)
**Prototype:** `tasks.actor`, `list_due_agent_tasks` (this branch; see "What is built")

---

## Premise

Calendrome is "the calendar for how time gets spent." Today every row
assumes a human spends it. If AI agents become collaborators rather
than tools you invoke, their work is also time being spent — against
the same projects, inside the same week, competing for the same
attention when results land. #36 asks whether calendrome should hold
that work on the same timeline; #43 asks what makes it fire.

The pitch, if both answers are yes: **calendrome is the schedule,
Claude Code is the runtime.** One week view, one budget, one planner
session, and the only difference between two blocks is who executes
them.

## What calendrome already is, and why it matters here

Three properties make this cheaper than it looks:

1. **The substrate is already actor-neutral.** Everything on the
   timeline is a `time_entry` (#79). Nothing in the schema says the
   minutes were human minutes. #36's explicit ask — "don't assume
   `time_log` is always human-generated" — was satisfied by the
   unification before the question was asked.
2. **Every write goes through core functions shared by the MCP
   tools and the GUI.** An agent placing, confirming or skipping its
   own work would use `placeTask`, `confirmTimeEntry`, `skipTimeEntry`
   unchanged. There is no second write path to build.
3. **Budgets are envelopes, not counters.** Whether agent hours sit
   inside a project cap or in their own envelope is an assignment
   question (`assign_hours`, `pull_hours`), not a schema question.

So the data-model change is small. The product questions are not.

## Proposed model (minimal)

### Actor on the task, not on the entry

A task gains `actor: 'human' | 'agent'` (default `human`). Entries
inherit it through `task_id`; a bare project-level entry or a goal
block is human by definition (goals and habits are commitments a
person makes; an agent has neither).

Why the task and not the entry: the question "who does this" is
answered once, at planning time, and the placements follow. Putting it
on `time_entry` would let one task be half agent, half human — a real
possibility ("agent drafts, I review") but one better modeled as two
tasks with `depends_on`, which already exists.

### Agent tasks are placed, not queued

An agent task lives on the grid like any other: `place_task` gives it
a slot, the slot is the trigger window, confirmation is the record
that it ran. This keeps the calendrome principle intact — if it's not
on the calendar, it's not real — and it keeps the planner honest about
when results arrive ("the test run is placed at 06:00, your review at
09:00").

The alternative, a queue of agent work with no time, is a different
product (a task runner). It is out of scope here; a task with no
placement simply does not fire.

### Firing is polling, by a skill, with the calendar as the queue

Per #43, Claude Code has hooks and `/loop` but no cron. The bridge is a
read: `list_due_agent_tasks({ since?, until? })` returns agent tasks
whose UNCONFIRMED placement starts in the window (default: everything
due up to now). A `/loop` tick or a `SessionStart` hook calls it,
executes the task body (the `notes` field, which is already free text
and already carries Jira links for human tasks), then confirms the
placement with the actual minutes — so agent hours roll up into the
project exactly like human hours.

Nothing in calendrome executes anything. The schedule says what is
due; the runtime decides whether to act. That line (calendrome never
calls external services, the AI does and pushes data in) is the same
one CLAUDE.md draws for calendar sync.

### Rendering

Agent blocks render on the same grid, visually distinct (a glyph in
the title and a dotted outline, not a new color channel — the Envelope
visual direction already spends color on budget state). The envelope
rail shows the split when a project has both: "ACME 12h · 3h agent".
The GUI is read-only for agent tasks in this iteration; an agent task
is created in conversation like every other task.

## What is built (prototype, this branch)

- `tasks.actor` column (`human` | `agent`, default `human`), added by
  `migrate()` for existing databases. `create_task` / `update_task`
  accept it, `list_tasks` filters on it. Invalid values are rejected
  in core, so neither surface can store a third actor.
- `listDueAgentTasks(db, { since?, until? })` in `src/agent-tasks.ts`
  and the `list_due_agent_tasks` MCP tool on top of it: agent tasks
  that are NEW / SCHEDULED / IN_PROGRESS with an UNCONFIRMED placement
  starting in the window, oldest first, each with its placement's
  `time_entry_id`, `start_at`, `end_at`. `until` defaults to now.
- `GET /api/agent-tasks?until=` on the GUI server, same core function.
- Nothing fires. No skill, no hook, no GUI rendering yet.

## Open decisions (not ratified here)

1. **Does agent time count against the project cap?** Options: (a)
   same envelope — "ACME: 15h, 10h you, 5h agents", the budget is the
   budget; (b) a per-project `agent` sub-envelope, like goals and
   habits, so the cap stays a cap on *your* attention; (c) agent time
   is not budgeted at all, only recorded. CLAUDE.md's "work expands to
   fill the time allotted" argues for (a) or (b); (c) hides a cost.
   Recommendation to discuss: (b), because it reuses the nested
   envelope shape and keeps `get_supply` honest (agent hours do not
   consume the human's supply).
2. **Does agent work map to hours at all?** #36's own doubt. A test
   run is 30 seconds; a research task is 40 minutes of wall clock and
   zero of the human's. The prototype records wall-clock minutes via
   `confirm_placement`'s `actual_minutes`, which answers "when" but
   maybe not "how much." If hours are the wrong unit, the alternative
   is a count ("3 agent tasks ran") — which the envelope model cannot
   express.
3. **Who confirms?** The runtime confirming its own work closes the
   loop automatically, but it removes the human review that
   `list_pending_review` exists for. Option: agent-confirmed entries
   land as CONFIRMED with `notes` carrying the result, and the morning
   brief lists them under "ran overnight" the way #174/#183 list
   auto-closed tasks. Decide whether that is enough review.
4. **Runtime bridge: A, B, or both?** #43's options. `/loop` only
   works with a session open; `SessionStart` backfill fires late.
   The prototype's `since`/`until` window serves both. A real
   scheduler (C) is out of scope but the read is designed so one
   could call it.
5. **What is the task body?** `notes` is free text today. An agent
   task needs an executable instruction. Reusing `notes` is the
   zero-schema option; a `prompt` column or a `plugin/skills/`
   reference is the explicit one. Deferred until a first real agent
   task exists.
6. **Safety: is `actor = agent` a permission?** Marking a task
   agent-runnable from a planner conversation is one sentence away
   from an agent doing it. Decide whether placing an agent task needs
   the same confirm step `take_time` has (#127: the tool never picks
   for you), or whether the placement *is* the consent.
7. **Timesheet export.** Some clients care whether hours were human.
   `export_timesheet` / Harvest push would need the actor column
   surfaced or agent entries excluded. Not touched here.
8. **Scope of "agent".** One actor value, or named agents (`actor =
   'agent:reviewer'`)? The column is TEXT so a later namespace fits;
   the prototype validates only the two values.

## Non-goals

- Long-running or multi-session agent work (assume single-shot).
- Cross-machine scheduling; one calendrome DB, one Claude Code.
- Any execution inside calendrome.
- GUI creation or editing of agent tasks (conversation remains the
  planning brain, #86).

## Acceptance for a first real iteration (after the decisions)

- An agent task placed at T shows on the grid as an agent block and in
  the envelope rail's agent split.
- `/loop` with the fire-due skill runs it within one tick of T,
  confirms the placement with actual minutes and a result note, and
  the morning brief lists it.
- `get_project_budget` reports the agent minutes per decision 1.
- Timesheet export behaves per decision 7.
