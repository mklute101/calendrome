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
   force then. The first recorded change also writes the value it
   replaced as a baseline, so earlier weeks keep the old number. A
   change takes effect in the current week or is backdated; it cannot
   be dated in the future, because the standing row itself changes now.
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
  instances and keeps at least one unless the factor is 0. A factor of
  exactly 1 is the standing target itself, unrounded.
- A finished week is refused: its plan is a record.
- **Ceilings** are never scaled silently. The result lists each one with
  the minutes the mode would propose under `needs_confirmation`; the
  caller confirms per envelope (`confirm_ceilings`). An unconfirmed
  ceiling that still carries an earlier mode's row goes back to its
  standing target, so the cap never disagrees with the mode in force.
- Rows the user set by hand that week are left alone and reported
  (`kept_manual`), unless `override_manual` is passed.
- `normal` removes the rows a previous mode wrote, restoring standing.
- Snoozed envelopes stay snoozed; what the snooze remembers (below) is
  updated so an unsnooze lands on the current mode's number.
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
- The row a snooze replaces (a hand-set or mode number) is remembered
  on the snooze row (`prior_minutes`, `prior_origin`, `prior_note`) and
  restored by unsnooze. With nothing remembered the standing target
  applies again.
- "This week" defaults to the envelope's own clock, and a week that has
  already ended for the envelope is refused.

### Task-less blocks and auto-layout

`place_block` places an UNCONFIRMED block against any envelope: a
project (no task), or a goal. A habit block stays `place_habit_instance`,
because the instance carries the schedule. No calendar event is created,
matching `place_goal_block`.

`propose_week_layout` proposes blocks for a week from assignments alone:

- need per envelope = week target minus confirmed and scheduled time;
- free time = category window minus synced events, existing blocks and
  `block_time` reservations, from "now" when the week is in progress;
- scored and deterministic: each turn an envelope takes the free slot
  with the best score, where score = time-of-day fit + preferred-day
  bonus - minutes it already has on that day / spread scale. Ties go
  to the earlier day, then the earlier start;
- block length between a minimum chunk and a maximum (defaults 60 and
  120 minutes; a layout preference, then a goal's `min_chunk_minutes`,
  wins);
- envelopes with preferences are laid out first, most constrained
  first; neutral envelopes then fill what is left, largest need first,
  one block per envelope per pass;
- every proposed block carries a `score` and a one-line `reason`;
- need with no acceptable slot is returned under `unplaced` with the
  reason, never forced into a bad slot;
- habits are excluded (their instances already sit on the grid);
- it returns a proposal. `apply: true` places the blocks.

With no preferences stored every fit is zero and the order collapses
to "lightest day, earliest free slot", which is the greedy fill the
first build shipped. `ignore_preferences: true` asks for that layout
explicitly.

It is a proposal generator, not an optimiser: the user or the planner
skill still moves things.

### Layout preferences

Where in the day and week blocks should land. Three layers, all
optional, all JSON rows in the `settings` table (no schema change):

- **Layout config** (`set_layout_config`): the named day parts and
  their wall-clock bounds (default early_morning 05-08, morning 08-12,
  midday 12-14, afternoon 14-17, evening 17-22), a monthly sunrise and
  sunset table for daylight-only envelopes (generic mid-latitude
  defaults; no network calls), `spread_scale_minutes` and
  `preferred_day_bonus`.
- **Day shape** per category (`set_day_shape`): which kind of work each
  day part suits, as a weight per energy tag (`deep`, `light`,
  `passive`). "Deep work in the morning, light work late in the day"
  is `{ morning: { deep: 1 }, afternoon: { light: 1 } }`.
- **Envelope preferences** (`set_layout_preferences`, for a project or
  a goal; a goal under a floor project is an activity and carries its
  own):

| Key | Kind | Meaning |
|---|---|---|
| `day_parts` | soft | weight -1..1 per day part; negative = avoid |
| `energy` | soft | matched against the category day shape |
| `preferred_days` | soft | weekday numbers that earn the bonus |
| `never` | hard | wall-clock windows, optionally per weekday |
| `only_days` | hard | weekdays it may land on |
| `daylight_only` | hard | between the month's sunrise and sunset |
| `max_blocks_per_day` | hard | proposed blocks per day |
| `min_gap_minutes` | hard | space between two of its blocks |
| `min_block_minutes`, `max_block_minutes` | size | block length; an explicit maximum is never stretched |
| `window` | scope | `category` (default) or `any` free hour of the week |

Rules the proposer holds to:

- A hard constraint is never broken, including in an over-full week.
- A block is never proposed where its fit is negative and never
  extends into such time. "Avoid" means unplaced, with the reason,
  when nothing else is left.
- A block does not strand a short stretch the envelope itself likes
  in front of it (it starts where that stretch starts instead).
- All bounds are wall-clock in the category timezone, so a preference
  means the same local time on both sides of a daylight-saving change.
- `window: 'any'` exists because category windows are guidelines: an
  early-morning activity can live outside an evenings-and-weekends
  window without moving the window for everything else.

Limits, stated plainly: the search is greedy per turn, not a global
optimum; the daily block limit and the spread penalty count proposed
blocks only, not ones already on the grid; habits take no layout
preferences because the proposer does not place them.

### Kept week

- **Lock.** At week start the plan is locked as the week's intent
  (`lock_week_intent`): one snapshot row per envelope after any mode or
  snooze. A later mode or snooze revises the intent of the envelopes it
  changed (original kept beside it, one revision counted); every other
  envelope keeps what it was locked with, so a hand edit after the lock
  is still judged against the lock. A finished week cannot be locked,
  re-locked or re-moded.
- **Close.** `get_week_summary` reports per envelope "set out to do X,
  did Y" and whether it was kept: a floor is kept when confirmed time
  reaches the intent; a ceiling is kept when confirmed time does not
  exceed it. Snoozed and untargeted envelopes are excluded. For a past
  week that was never locked: an envelope that did not exist yet is
  left out, and one whose target at the time was never recorded reads
  "no recorded intent" rather than kept or missed.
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
assignments.prior_minutes, prior_origin, prior_note   -- what a snooze replaced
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
   standing target;
4. label week rows that were already snoozes (`minutes NULL`) with
   `origin = 'snooze'`;
5. on every boot, append a `reconciled` history row for a standing row
   that no longer matches its latest history (an older build wrote it).

No minutes are rewritten or deleted, so every confirmed-minute total is
unchanged by construction; the proof run compares them anyway.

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
| `get_layout_preferences` | one envelope's layout preferences, or everything stored |
| `set_layout_preferences` | where an envelope's blocks should land |
| `set_day_shape` | which kind of work each day part suits, per category |
| `set_layout_config` | day part bounds, daylight table, scoring weights |
| `set_week_mode` | light / perfect / normal / ambitious in one call |
| `set_week_limit` | cap one whole week's hours; answers with what to do first and what can wait |
| `check_week_plan` | the plan against the user's own recent weeks, or the week's limit |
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
- `/block` places a task-less block when the user names only an
  envelope; `/status` shows mode, snoozes and the kept-week line.
- The skill files carry these edits on `overnight/envelope-skills`
  (plugin 0.3.0), a branch on top of this one; see
  `ENVELOPE-SKILLS-REVIEW.md` there. The owner decisions below may
  still change details (when the week locks, mode factors).

## Where the prototype stops

Built: #188 (a), task-less blocks, week modes, snooze, standing target
history, kept week, floor projects as umbrellas with rollup, auto-layout.

Not built: the `envelopes` table and the foreign-key repoint; activities
without a minimum (a goal still needs a positive target); GUI controls
for modes, snooze and project blocks (blocks render; they are placed
through MCP). Skill updates are on `overnight/envelope-skills`.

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

## Second pass

An independent review of the first build found ten defects; all are
fixed, each with a regression test in
`tests/unified-envelope-regressions.test.ts`.

1. Unlocked past weeks were judged against today's target. History now
   keeps the replaced value; `update_goal` records changes; weeks before
   an envelope existed are left out; an unknowable target reads
   `no_record`.
2. `normal` rounded targets to 15 minutes. Factor 1 is now exact.
3. Any mode or snooze after the lock re-snapshotted every envelope, and
   a finished week could be re-locked. Re-locks are scoped to what the
   call changed; finished weeks are refused.
4. A habit whose standing target was cleared read "no target" in the
   summary. It falls back to the frequency ask, as `get_envelopes` does.
5. An unconfirmed ceiling kept the previous mode's row. It reverts to
   standing and is reported.
6. Snoozes that predate the `origin` column were labelled manual. The
   migration labels them.
7. The layout could propose one hour to two categories. A proposed
   block now comes out of every category's free time.
8. `set_standing_target` without `minutes` removed the target. It is an
   error; removal needs `minutes: null` or `clear: true`.
9. `set_week_mode` saved `factors` before validating. The call is one
   transaction.
10. Snooze discarded the row it replaced. It is remembered and restored.

Also from the review: surplus habit sessions now follow where a moved
session actually is; a standing change cannot be dated in the future;
standing rows written outside the history are reconciled on boot. Two
concerns were kept as intended behaviour: the layout fills a ceiling up
to its cap, and activities of a snoozed umbrella take the week's mode
and show it once the umbrella is unsnoozed.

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
