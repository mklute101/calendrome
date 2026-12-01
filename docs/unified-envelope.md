# Unified envelope

Status: draft spec plus a working prototype on `overnight/unified-envelope`.
Supersedes the open question in #188 and extends the commitment taxonomy
(`docs/superpowers/specs/2026-07-17-commitment-taxonomy-design.md`, #106, #173).

## Why

Projects, goals and habits are already three views of one idea: a weekly
amount of hours, time placed against it, and progress toward the number.
`getEnvelopes` has treated them as "envelopes" since #106. What still
differs is accidental:

- a project can only be planned through tasks, a goal can be planned as
  bare time (`place_goal_block`);
- a project's number is a cap that nags down, a goal's is a floor that
  nags up, and nothing lets a project be a floor ("12h of fitness");
- funding a goal or habit for a week does not change what the week asks
  of it (#188);
- adjusting a whole week ("I'm sick, go light") is one edit per envelope.

Calendrome is single-user and pre-launch. A hosted version makes every
schema change a migration of other people's data, so the model should be
settled first.

## The model

### One envelope

An **envelope** is anything that claims weekly minutes. Every envelope has:

| Field | Meaning |
|---|---|
| `direction` | `ceiling` (do not exceed; nags down) or `floor` (reach at least; nags up) |
| `billable` | time goes to an invoicing system; never scaled silently |
| `category` | scheduling window and timezone (unchanged) |
| standing target | the long-run weekly minutes, or none (uncapped) |
| week assignment | this week's word; overrides the standing target for one week |

Tasks are optional inside an envelope. Work with an endpoint is a task;
work without one is a block of time placed directly against the envelope.

### Umbrellas and activities

An envelope may own child **activities**. The umbrella owns the weekly
total and the reporting; each activity keeps its own scheduling
preferences and may carry an optional **minimum** ("at least 3h of the
12h is riding").

- The umbrella's activity is the sum of everything inside it, including
  its activities' time (a rollup).
- An activity's time also counts toward its own minimum.
- Supply counts the umbrella once: `max(umbrella target, sum of activity
  minimums)`, never both.

### Where habits fit

A habit is an **activity with a recurrence**: its minimum is
`frequency x duration`, and its schedule is the recurrence. It needs no
separate concept. A goal is an activity (or a standalone floor envelope)
whose minimum is a number of minutes, optionally paced toward a date.

### Two layers only

1. **Standing target.** Changed by one sentence and changed back the same
   way. Every change is recorded with the week it took effect
   (`target_history`), so a past week is judged against the target in
   force then.
2. **This week's assignment.** One row per envelope and week. Decision
   #188 (a): **an explicit week assignment is the week's ask.** Fund a
   goal with 2h and the week asks 2h, not the derived 5h.

There is no "season" concept. A temporary situation lasting more than a
week is a standing change made now and reverted later; the history keeps
the reporting honest.

Resolution order for envelope E and week W (unchanged from #173, now
applied to the ask as well as the budget):

1. the `(E, W)` row: `minutes NULL` means snoozed;
2. else E's standing row;
3. else the derived ask (goal pacing, habit frequency), or no target for
   an uncapped project.

### Week modes

A week mode sets every flexible envelope in one call.

| Mode | Default factor | Intent |
|---|---|---|
| `light` | 0.5 | sick, travelling |
| `perfect` | 0.75 | smaller targets, all of them hit |
| `normal` | 1.0 | the standing targets |
| `ambitious` | 1.25 | stretch |

Factors are configurable (`settings.week_mode_factors`). Applying a mode:

- **Floors** (goals, habits, floor projects) get a week row of
  `standing ask x factor`, rounded to 15 minutes. A habit rounds to whole
  instances and keeps at least one unless the factor is 0.
- **Ceilings** are never scaled silently. The result lists each one with
  the minutes the mode would propose under `needs_confirmation`; the
  caller confirms per envelope (`confirm_ceilings`).
- Rows the user set by hand that week are left alone and reported
  (`kept_manual`), unless `override_manual` is passed.
- `normal` removes the rows a previous mode wrote, restoring standing.
- Snoozed envelopes stay snoozed.
- Uncapped projects have no target and are skipped.

Rows record who wrote them (`assignments.origin`: `manual`, `mode`,
`snooze`), which is what makes a second mode change safe.

### Snooze

Snooze is a **one-week skip of a single envelope or activity**.

- It is the `(E, W)` row with `minutes NULL` and `origin = 'snooze'`.
- A snoozed envelope asks zero and is not counted as missed.
- It expires at the week boundary by construction: next week has no row.
- Snoozing an activity does not reduce its umbrella's total.
- Snoozing a floor umbrella snoozes its activities for that week (read
  time cascade; no extra rows).

### Task-less blocks and auto-layout

`place_block` places an UNCONFIRMED block against any envelope: a
project (no task), or a goal. A habit block stays `place_habit_instance`,
because the instance carries the schedule. No calendar event is created,
matching `place_goal_block`.

`propose_week_layout` proposes blocks for a week from assignments alone:

- need per envelope = week target minus confirmed and scheduled time;
- free time = category window minus synced events, existing blocks and
  `block_time` reservations, from "now" when the week is in progress;
- greedy and deterministic: largest need first, spread across days
  (one block per envelope per day until every day has one), block
  length between a minimum chunk and a maximum (defaults 60 and 120
  minutes; a goal's `min_chunk_minutes` wins);
- habits are excluded (their instances already sit on the grid);
- it returns a proposal. `apply: true` places the blocks.

It is a proposal generator, not an optimiser: the user or the planner
skill still moves things.

### Kept week

- **Lock.** At week start the plan is locked as the week's intent
  (`lock_week_intent`): one snapshot row per envelope after any mode or
  snooze.
- **Close.** `get_week_summary` reports per envelope "set out to do X,
  did Y" and whether it was kept: a floor is kept when confirmed time
  reaches the intent; a ceiling is kept when confirmed time does not
  exceed it. Snoozed and untargeted envelopes are excluded.
- **Week.** The week is kept when every counted envelope is kept.
- **History.** `get_kept_weeks` answers "kept 9 of the last 12; 3 were
  light by choice".

No points, badges or streak pressure. The only measure is whether the
user did what they told themselves they would do that week.

## Schema

Prototype (additive, shipped on this branch):

```
projects.target_direction  TEXT NOT NULL DEFAULT 'ceiling'
projects.billable          INTEGER NOT NULL DEFAULT 0
assignments.origin         TEXT NOT NULL DEFAULT 'manual'
target_history(id, envelope_type, envelope_id, minutes, effective_week, note, created_at)
week_plans(week_start PK, mode, factor, note, locked_at, relocked_at, revisions)
week_intents(week_start, envelope_type, envelope_id, title, direction,
             original_minutes, intended_minutes, snoozed, PK(week_start, type, id))
settings(key PK, value)
```

In the prototype the umbrella is a `floor` project and its activities are
the goals and habits that already point at it through `project_id`. No
row moves.

Target schema (not built; see "Where the prototype stops"):

```
envelopes(id, parent_id, kind, title, direction, billable, category_id,
          recurrence, min_chunk_minutes, due, active, ...)
```

with `projects`, `goals` and `habits` folded into it, `tasks.envelope_id`
and `time_entry.envelope_id` replacing `project_id`/`goal_id`, and habit
instances keyed by envelope.

## Migration

Prototype migration (`migrateUnifiedEnvelope`, idempotent, additive):

1. add the columns and tables above;
2. set `billable = 1` for projects that already carry an invoicing id;
3. write one baseline `target_history` row per envelope that has a
   standing target.

No existing row is rewritten or deleted, so every confirmed-minute total
is unchanged by construction; the proof run compares them anyway.

Full unification, when chosen, is a table rebuild: back up the file
(same `VACUUM INTO` guard as #173), create `envelopes`, copy projects as
roots and goals/habits as children, repoint foreign keys, keep the old
tables as views for one release.

## MCP surface

New tools:

| Tool | Purpose |
|---|---|
| `place_block` | task-less block for a project or goal |
| `propose_week_layout` | proposed blocks from assignments; `apply` to place |
| `set_week_mode` | light / perfect / normal / ambitious in one call |
| `snooze_envelope`, `unsnooze_envelope` | one-week skip |
| `set_standing_target` | change the standing target, with history |
| `list_target_history` | dated standing changes |
| `lock_week_intent` | snapshot the week's intent |
| `get_week_summary` | set out / did / kept, per envelope and week |
| `get_kept_weeks` | kept-week history |

Kept as they are: `assign_hours`, `pull_hours`, `get_envelopes`,
`place_goal_block` (now a thin alias of the same core function),
`create_project`/`update_project` (accept `target_direction`,
`billable`). `get_envelopes` rows gain `direction`, `billable`,
`umbrella_id`, `assignment_origin`.

## Planner skills

- `/week` becomes hours first: pick the mode, confirm ceilings, adjust
  single envelopes, then `propose_week_layout`, then lock the intent.
  Tickets fill project blocks as they firm up.
- `/today` morning brief: snoozed envelopes are named once; a "go
  light" sentence is one `set_week_mode` call. On the last day of the
  week the wrap ends with `get_week_summary`.
- Skill files are not changed on this branch; the edits follow the
  owner decisions below.

## Where the prototype stops

Built: #188 (a), task-less blocks, week modes, snooze, standing target
history, kept week, floor projects as umbrellas with rollup, auto-layout.

Not built: the `envelopes` table and the foreign-key repoint; activities
without a minimum (a goal still needs a positive target); GUI controls
for modes, snooze and project blocks (blocks render; they are placed
through MCP); skill updates.

## Review notes

An adversarial pass over the first draft changed these points.

1. **Mid-week mode change.** First draft overwrote every week row.
   Changed: rows carry an origin, a mode only rewrites its own rows,
   manual rows are reported. A change after the lock re-locks, keeps
   the original intent beside the new one, and counts revisions so the
   summary can say the plan moved.
2. **Snooze versus umbrella minimum.** First draft reduced the umbrella
   by the snoozed activity's minimum. That contradicts "the umbrella
   owns the total" and makes two snoozes look like a light week.
   Changed: the umbrella total is untouched. If every activity is
   snoozed the umbrella still asks; the caller snoozes the umbrella or
   picks a mode. Snoozing the umbrella cascades down, never up.
3. **Billable ceilings.** A mode never writes a ceiling row without
   confirmation, including `perfect`. Kept-week treats a ceiling as kept
   when it is not exceeded; under-delivery on a billable envelope is a
   budget report concern, not a kept-week failure.
4. **Week boundaries.** `week_start` stays a Monday date resolved in
   each envelope's category timezone (#146). Mode, lock and summary all
   key on the date, so an envelope in another timezone still closes on
   its own local Monday. "Effective week" for a standing change is the
   local Monday of the week the change was made.
5. **Existing per-week overrides.** Pre-existing rows migrate as
   `origin = 'manual'` and are therefore never rewritten by a mode.
6. **Habits with generated instances.** A mode or snooze never deletes
   instances. The result names planned instances beyond the new target
   (`surplus_instances`); `skip_surplus` skips the latest not-yet-started
   ones. The weekly frequency meter follows the assignment.
7. **By-date goals.** Scaling a paced ask is safe: the remainder
   re-paces next week. `set_standing_target` refuses them, because their
   standing ask is derived from target and due date.
8. **Supply double counting.** An umbrella plus its activities would
   count twice in To-Be-Assigned. Supply counts the larger of the two.
9. **Unlocked past weeks.** `get_week_summary` on a week that was never
   locked uses the week row, else the standing target in force that
   week from `target_history`, and says `locked: false`.

## Owner decisions

1. **Build the `envelopes` table now, or keep the additive layer?**
   Recommend: build it before any hosted work, after a week of living
   with the prototype.
2. **Default factors** (0.5 / 0.75 / 1.0 / 1.25). Recommend: keep, tune
   from use.
3. **Does `perfect` differ from `light` beyond the factor?** Recommend:
   no; it is a named intent that reporting can count separately.
4. **Should a billable ceiling count as not kept when under-delivered?**
   Recommend: no; keep kept-week about self-set intent.
5. **Auto-lock on Monday, or lock only when planning finishes?**
   Recommend: lock at the end of `/week`; auto-lock on first read after
   Monday noon if the week was never planned.
6. **Activities without a minimum** (a label under an umbrella with no
   ask). Recommend: yes, as part of decision 1.
7. **GUI scope**: a mode switch and a snooze control on the envelope
   rail. Recommend: after decision 1.
8. **Should `propose_week_layout` ever apply without confirmation?**
   Recommend: no; `apply` stays an explicit argument.
