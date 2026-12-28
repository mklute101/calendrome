---
name: week
description: Weekly planning session for calendrome — pulls Google Calendar, Jira, and calendrome envelopes/tasks into one unified view, then plans hours first: assign hours per envelope, pick the week mode (light / perfect / normal / ambitious), snooze what is off this week, cap a week's hours ("10 hours max that week"), propose a layout, and lock the week's intent. Use when the user runs `/calendrome:week`, says "plan the week", "let's do weekly planning", "what's on this week", or asks for a budget overview. Also handles the end-of-week kept-week summary and timesheet export on Friday sessions.
argument-hint: "(no args)"
allowed-tools: Read, Bash
---

# Weekly Planning Session

Start-of-week planning that unifies calendar + Jira + calendrome budgets, then helps the user commit time. Read settings from `~/.claude/calendrome.local.md` before doing anything.

**The order is fixed: hours, then calendar, then tickets.** Settle how
many hours each envelope gets (Step 2.5) and get the user's yes
before proposing a single block (Step 4). Tickets fill project blocks
as they firm up; a week is plannable before any ticket is chosen.

Projects, goals and habits are all **envelopes**: a weekly amount of
hours with a target that is a **ceiling** (a cap not to exceed —
client projects by default) or a **floor** (an amount to reach —
goals, habits, and projects created with `target_direction: "floor"`).
Each has a **standing** target and, optionally, **this week's**
assignment, which is the week's ask whenever it exists.

## Settings used

- `atlassian_cloud_id`, `atlassian_account_id` — Jira queries
- `calendar_timezone`, `calendar_id` — calendar queries
- `calendar_ids` — optional list of every calendar to read; falls back to `[calendar_id]`
- `jira_project_keys` — list of project keys to scan
- `project_prefixes` — `{prefix, project_id, name}` mapping (Jira key prefix → calendrome project)
- `project_repos` — optional `{prefix: filesystem_path}` for code readiness checks

If settings are missing, point the user to `/calendrome:onboard` and stop.

## Workflow

### Step 0 — Gather step: reconcile last week's drift

Before any new-week planning happens, surface anything from the prior
week that's still sitting unconfirmed — work *and* personal: goal
progress and habit scores only count CONFIRMED minutes, so a Spanish
block left unconfirmed reads as hours never done (#148). The user gets
one sentence to reconcile it all; then we move on.

Call:

```
mcp__calendrome__list_pending_review {
  from: "<last Monday ISO date>",
  to:   "<last Sunday ISO date>",
  category: "all"
}
```

(The range is the previous Mon–Sun. Both bounds are day-granular and
inclusive — passing this Monday as `to` would pull today's placements
into last week's review. `category: "all"` spans every category so
personal and goal blocks enter the same sweep as work.)

**If the result is empty:** brief acknowledgement and continue —

> "Last week is fully reconciled — moving on."

**If non-empty:** render the entries grouped by day — each row carries
`task_title` / `goal_title` (null when unlinked); use those as the
label, falling back to `notes` — then ask for one sentence:

```
### Unconfirmed from last week
**Tue 2026-05-06**
- 09:00–11:00 (120m) — ACME-42 Fix login bug [pending]
- 14:00–15:00 (60m)  — GLBX-7 Oak help [pending]
- 19:00–20:00 (60m)  — Spanish [pending]

**Fri 2026-05-09**
- 10:00–12:00 (120m) — ACME-51 Refactor auth [pending]
- 13:00–14:00 (60m)  — GLBX-9 Standup notes [pending]
```

> "Any of last week need reconciling before we plan this week?"

Accept one freeform sentence and fan it out to the appropriate calls.
Typical phrasings:

- *"All good as-placed."* → `confirm_placement` for every entry, no
  amendments.
- *"Friday was a wash, skip everything."* → `skip_placement` for each
  Friday entry.
- *"Tuesday was actually all Oak help, log 8h on that."* → confirm or
  skip the Tuesday entries as appropriate, then
  `log_time { project_id: "glbx", started_at, stopped_at, notes }` for
  the 8h Oak block.
- *"ACME-42 was actually 90 minutes."* →
  `confirm_placement(<id>, { actual_minutes: 90 })`.
- *"Spanish happened, skipped the workout."* → `confirm_placement` for
  the goal block, `skip_placement` for the habit entry — personal
  blocks reconcile with the same verbs as work.
- *"Stretched every day."* → `confirm_placement` for each habit entry
  **and** `complete_habit_instance({ id: <row.habit_instance_id> })`
  for each — confirming alone does not mark the instance complete, and
  the weekly meter reads the instance.

Set `actual_minutes` on the first confirm: `confirm_placement` is a
no-op on an entry that is already CONFIRMED, so a second call cannot
change the duration (delete the entry and `log_time` the right span
instead).

Tools you'll reach for here:

- `mcp__calendrome__confirm_placement(time_entry_id, { actual_minutes?, project_id?, notes? })`
- `mcp__calendrome__skip_placement(time_entry_id)`
- `mcp__calendrome__log_time({ task_id?, project_id?, started_at, stopped_at, notes? })`
- `mcp__calendrome__move_placement(time_entry_id, new_start_at, { new_end_at? })`
- `mcp__calendrome__complete_habit_instance({ id })` / `mcp__calendrome__skip_habit_instance({ id })`

After the fan-out, confirm what was done in one line.

**Then close last week** (skip silently if there is nothing to keep):

```
mcp__calendrome__get_week_summary { week_start: "<last Monday ISO date>" }
```

Show `summary.line` and, for envelopes that were not kept, their
`line`. Plain statement, no praise or scolding: "You set out to do 6h
of Fitness on a light week and did 6.5h. Week kept." If
`summary.locked` is false, say the week was never locked and is judged
against the targets in force then; an envelope with status
`no_record` has no recorded intent and is not judged. Then proceed to
Step 1.

### Step 1 — Fetch data (parallel)

**Google Calendar** — the full week, Mon–Sun:
`mcp__claude_ai_Google_Calendar__list_events` with:
- `calendarId`: `<calendar_id>`
- `timeMin`: this Monday 00:00:00 in `<calendar_timezone>`
- `timeMax`: this Sunday 23:59:59 in `<calendar_timezone>`
- `timeZone`: `<calendar_timezone>`

When settings carry `calendar_ids`, run the same fetch against every
id in the list and treat the union as the fetch (drop documented
mirror copies so a meeting is not counted twice).

### Step 1.5 — Sync the week's calendar into calendrome

Calendrome does **not** auto-sync Google Calendar — the week view and
budgets only see what's imported, so push the whole fetched week
before presenting anything (otherwise meetings on days without a
morning brief are silently missing, #93).

Call `mcp__calendrome__sync_calendar_events` with **every** event
from Step 1 (all pages, if the calendar MCP paginates — never a
slice, and the union of every calendar in **one** call, never a call
per calendar), plus a `window` that is the **`timeMin`/`timeMax` of
the fetch, written with their UTC offset**:

- `window: { from: "<timeMin with offset>", to: "<timeMax with
  offset>" }` (`2026-07-13T00:00:00-05:00`; a bound with no offset is
  read as UTC and shifts the prune window) — prunes
  synced-but-since-cancelled meetings.
  Timestamp bounds prune exactly the fetched range, so prune scope
  equals fetch scope; a payload that is a subset of the fetch deletes
  everything else in the window, which is why the payload must be the
  whole fetch. It only ever removes UNCONFIRMED gcal-sync rows, so
  placements, confirmed time, and habits are safe.
- Skip an event **only** when its `transparency` is `"transparent"` /
  `AVAILABILITY_FREE`, or you yourself declined it. Nothing else is
  ever skipped — no judgment calls about relevance; a skipped event
  is invisible in calendrome.
- `is_meeting: true` for anything multi-attendee or
  sync/standup/review-like; `false` otherwise.
- `project_id`: match the event title against `project_prefixes`
  (case-insensitive substring vs `name`); else omit. When omitted,
  calendrome's `meeting_project_mappings` rules apply server-side —
  for recurring meetings, prefer creating a durable rule once
  (`add_meeting_project_mapping { pattern, project_id }`).
- Pass each event's Google `id` and `calendar_id` verbatim — the
  import upserts by id, so re-running is idempotent.

Run it silently **unless** the result reports `deleted > 0`,
`prune_refused`, or `inserted + updated < received` — then name the
pruned/refused/collapsed events in one line (a deletion is never
silent, #133). Because synced meetings with a
`project_id` count toward budgets, run Step 1's calendrome calls
(`get_all_budgets`, `list_tasks`) **after** this sync, not in the
parallel fan-out with the calendar fetch.

**Jira** — open assigned issues:
`mcp__plugin_atlassian_atlassian__searchJiraIssuesUsingJql`:
- `cloudId`: `<atlassian_cloud_id>`
- `jql`: `assignee = "<atlassian_account_id>" AND status NOT IN (Done, Closed) ORDER BY priority DESC, updated DESC`
- `fields`: `["summary", "status", "priority", "project", "assignee", "updated"]`

If `jira_project_keys` is set, scope the JQL: `... AND project IN (<keys>)`.

**Calendrome** — budgets + tasks + goals:
- `mcp__calendrome__get_all_budgets { week_start: "<Monday ISO date>" }`
- `mcp__calendrome__list_tasks {}` (filter to NEW and SCHEDULED client-side)
- `mcp__calendrome__list_goals { active: true, week_start: "<Monday ISO date>" }`

Goals are not habits: nothing auto-generates for them, and goal blocks
are hidden from `get_week_layout` placements. `list_goals` is the only
read that shows whether a goal has any time this week, so it is a
required fetch, not an optional one.

### Step 2 — Present unified view

Categorize calendar events into:
- **Meetings** — multi-person, standups, syncs, reviews
- **Task blocks** — solo focus time, prefix-tagged work
- **Personal** — workout, lunch, blocked personal time

Output:

```
## Week of [date range]

### Budget Status (calendrome)
| Project | Allocated | Spent | Scheduled | Remaining | Status |
|---------|----------:|------:|----------:|----------:|--------|
| ACME    | 20h       | 3h    | 8h        | 9h        | OK     |
| GLBX    | 10h       | 0h    | 12h       | -2h       | OVER   |

### Meeting Load
| Day | Meetings | Hours |

### Scheduled Task Blocks (calendar events with calendrome task link)
| Day | Task | Hours | Calendrome task id |

### Open JIRA Tickets
#### [Project Key] — [Project Name]
| Key | Summary | Status | Priority | In calendrome? |

### Gaps: Unplanned JIRA Tickets
- [TICKET-XX] Summary (Priority)

### Goals (from list_goals)
| Goal | Weekly ask | Scheduled | Confirmed | Status |
|---------|-----------:|----------:|----------:|--------|
| Spanish | 3h         | 0h        | 0h        | nothing placed |
```

Render every active goal from `list_goals` using its `progress`
(`weekly_ask`, `week_scheduled`, `week_confirmed`, `status`). A goal
with zero scheduled minutes is a gap exactly like an unplanned ticket.

### Step 2.4 — Limits on a week

A limit is a cap on a whole week's work hours ("I'm away that week, 10
hours max"). Call:

```
mcp__calendrome__check_week_plan { week_start: "<this Monday ISO date>" }
```

- `limit` set → this week is capped. Show `limit.lines` as they are and
  plan the hours in Step 2.5 to fit.
- `light_weeks` → show each `line` as it is, once: "Light week ahead:
  week of Nov 2 (10h limit). Worth doing this week: Guidelines v2
  (8.5h)." If the user wants it, place it. No other questions.
- Neither → say nothing and move on.

Calendrome only knows the light weeks it was told about, so glance at
the calendar too: the Step 1 fetch again for the **next four weeks**,
reading only all-day or multi-day events that say the user is away
(vacation, travel, out of office, a public holiday). Do not sync this
fetch. If one covers two or more workdays and is not already in
`light_weeks`, add one line: "Looks like you're away the week of Nov 2.
Block it off?" On a yes, `block_time` those days with the event's title
as `reason`. On a no, drop it.

Do not ask the user to plan those weeks now. This is a mention, not a
planning step.

**The user names a limit, for any week, at any point in the session** →
one call, then show the returned `lines` as they are:

```
mcp__calendrome__set_week_limit { week_start: "<that Monday>", minutes: 600 }
```

- It saves the number and changes nothing else. Act on the answer only
  after a yes: `place_task` for what goes first, `snooze_envelope` for
  goals and habits that can wait, `skip_placement` for blocks that can.
- The limit covers work. Pass `category` only if the user says
  otherwise. `minutes: null` removes it.
- **Keep it light.** The lines hold at most one question; do not add
  more, and never ask for estimates.
- **Deadlines are hard.** Never suggest moving one.

### Step 2.5 — Budget meeting (envelopes)

The envelope half of the budget conversation — reconcile what each
commitment *asks* against what the week got *assigned*, YNAB-style.
Right after the unified view, call:

```
mcp__calendrome__get_envelopes { week_start: "<this Monday ISO date>" }
```

(Envelope weeks are always Monday ISO dates.) If it returns no rows —
no projects, goals, habits, or assignments yet — skip this step
silently.

**This step is the heart of the session, and it comes before any
calendar work.** Run its four parts in order — hours, mode, snoozes,
standing changes — and get an explicit yes on the hours before moving
to Step 3.

#### 2.5a — Hours per envelope

Render the rows alongside the Step 2 budget table:

```
### Envelopes (week of <Monday>)
| Envelope | Target | Standing | This week | Activity | Status |
|---------------------|---------|---------:|----------:|---------:|--------|
| ACME (project) | ceiling | 20h | 12h | 5h | On track |
| Fitness (project) | floor | 6h | 6h | 2h | 4h more needed this week |
| · Workout (habit) | floor | 3h | 3h | 1h | 1/3 |
| Spanish (goal) | floor | 3h | 3h | 2h | 1h more needed this week |
| Hobby (project) | ceiling | 5h | snoozed | 0h | Snoozed |
```

- `direction` gives the Target column; `standing_minutes` the
  Standing column; `assigned` is This week (null with
  `funding: "snoozed"` renders as "snoozed", null otherwise as "no
  target").
- A row with `umbrella_id` is an activity of that floor project:
  indent it under the umbrella. The umbrella's activity already
  includes its activities' time — never add the two together.
- Mark `billable` projects as client time when it matters to a
  decision.
- `assignment_origin` says who wrote this week's number: `manual`
  (the user set it), `mode` (a week mode scaled it), `snooze`, or
  null (the standing target applies).
- Include each row's `status_line` verbatim — that's the funding story.

**An explicit assignment is the week's ask.** A goal or habit given
2h this week asks for 2h, not its standing 5h: do 2h and it is on
track. Never describe an envelope as behind against its standing
target when this week's row says otherwise.

Reconcile in one-sentence moves, same friction floor as `block_time`:

- *"ACME gets 12 hours this week."* →
  `mcp__calendrome__assign_hours { envelope_type: "project", envelope_id: "acme", week_start, minutes: 720 }`
- *"Only 2 hours of Spanish this week."* →
  `mcp__calendrome__assign_hours { envelope_type: "goal", envelope_id: "<goal id>", week_start, minutes: 120 }`
- *"Take 2h from hobby for ACME."* →
  `mcp__calendrome__pull_hours { week_start, from: { type: "project", id: "hobby" }, to: { type: "project", id: "acme" }, minutes: 120 }`
  — zero-sum and logged; `mcp__calendrome__list_envelope_moves`
  shows the week's Recent Moves if the user asks what changed.

Lead the table with the supply header from
`mcp__calendrome__get_supply { week_start }`
(`supply Nh · assigned Nh · free Nh`). A negative to-be-assigned means
the week is overcommitted: say so and let the user decide what gives.
Buffer is unassigned supply — never an envelope or a task.

#### 2.5b — Week mode

Ask what kind of week this is whenever the user has signalled one
(sick, travelling, a deadline, "let's make this one count"), or
supply is far from normal. Otherwise assume `normal` and do not ask.

```
mcp__calendrome__set_week_mode { week_start, mode: "light" | "perfect" | "normal" | "ambitious", note: "<reason>" }
```

- `light` (default factor 0.5) — sick, travelling, low energy.
- `perfect` (0.75) — deliberately smaller targets the user will
  actually hit.
- `normal` (1.0) — the standing targets; removes any earlier mode
  rows for the week.
- `ambitious` (1.25) — more of the flexible work.

The mode scales every **floor** envelope (goals, habits, floor
projects) for this week only. Read the result back in a few lines:

- `changed` — what moved (`standing_minutes` → `minutes`).
- `kept_manual` — rows the user set by hand this week, left alone
  (pass `override_manual: true` only if the user asks for the mode to
  win).
- `kept_snoozed` — snoozes left alone.
- `surplus_instances` — habit sessions still on the grid beyond the
  new target; offer to skip the not-yet-started ones
  (`skip_surplus: true` on a re-run).
- `skipped_no_target` — envelopes with nothing to scale.

**Ceilings are confirmed explicitly, every time.** A capped project
is never scaled silently: it comes back under `needs_confirmation`
with the minutes the mode would propose and whether it is
`billable`. Ask one question covering them together —

> "Light week: ACME (client, capped 20h) would go to 10h and Hobby
> (capped 5h) to 2.5h. Change either, or leave the caps as they are?"

— and apply only what the user agrees to, by calling `set_week_mode`
again with the same `mode` and
`confirm_ceilings: ["<project id>", ...]`. A ceiling the user does not
confirm stays at its standing cap. Do not pass `factor` or `factors`
unless the user asks for a different strength ("light, but more like
a third") or wants the default changed for good.

#### 2.5c — One-week snoozes

For anything that is simply off this week:

```
mcp__calendrome__snooze_envelope { envelope_type, envelope_id, week_start, note: "<reason>" }
```

- The envelope asks zero for the week and is **not** counted as
  missed. The snooze ends at the week boundary on its own — nothing
  to undo next Monday.
- Snoozing an activity leaves its umbrella's total alone (the other
  activities fill it). Snoozing a floor project snoozes its goals and
  habits too — the result lists them in `cascades_to`.
- `surplus_instances` lists habit sessions already on the grid; offer
  to clear them (`skip_surplus: true`).
- Changed their mind: `mcp__calendrome__unsnooze_envelope`, which
  restores what the snooze replaced.

Snooze is a one-week tool. "No bike for the next two months" is not a
snooze — that is a standing change (2.5d).

#### 2.5d — Standing target changes

When the user changes what a normal week looks like, it is one
instruction and one call, and the same call puts it back later:

```
mcp__calendrome__set_standing_target { envelope_type, envelope_id, minutes: <n>, note: "<reason>" }
```

- Always pass `minutes`. Removing a target takes an explicit
  `minutes: null` (for a habit, null restores its frequency ask); a
  call without `minutes` is an error by design.
- The change applies from this week (`effective_week` may backdate
  it, never post-date it) and is recorded, so earlier weeks are still
  judged against the target in force then.
  `mcp__calendrome__list_target_history` shows the trail.
- A by-date goal is refused here — change its target or date with
  `update_goal`.
- "Swap bike hours into workouts" is two calls: one down, one up.

Never edit a standing target to express a one-week situation; that is
what the week row, the mode and the snooze are for.

#### 2.5e — Confirm the hours

Re-read `get_envelopes` after the moves, show the final table, and ask
for a yes before any calendar work: "That is the week in hours —
good to lay it out?"

### Step 3 — Readiness check

For each major task this week, assess preparedness:
- **Code tasks** (prefix has `project_repos` entry) — `gh pr list`, read Jira description/comments, note working branch.
- **Personal tasks** — search Gmail or notes for context.
- **Blocked / unclear** — flag missing acceptance criteria, unresolved deps.

```
### Readiness
- **ACME-42** — PR open, requirements clear. Ready
- **ACME-73** — No branch yet, AC thin. Needs clarification
- **M: File taxes** — FreeTaxUSA prepped. Ready
```

### Step 4 — Interactive planning

After the view:

> "What would you like to prioritize this week? I can:
> - Propose a layout for the whole week from the hours we just set
> - Block calendar time for unplanned Jira tickets (creates both the event and a calendrome task so it counts toward budget)
> - Hold time for a project or goal before the work is chosen (a block with no task)
> - Adjust or move existing blocks (and keep calendrome in sync)
> - Flag tickets to defer or delegate
> - Dig deeper into any task that needs more context"

#### Propose the layout, then apply only what is approved

Once the hours are confirmed, ask calendrome for a proposal:

```
mcp__calendrome__propose_week_layout { week_start: "<Monday ISO date>" }
```

It returns task-less blocks for every targeted project and goal with
hours still unplaced, fitted around existing entries and `block_time`
(habits are excluded; an in-progress week starts from now). **It is a
proposal: nothing is written.** Present it by day using each block's
`local_day`, `local_start`, `local_end`, and name anything in
`unplaced` (need that found no free slot).

```
### Proposed layout
**Mon** 09:00–11:00 ACME · 13:00–15:00 ACME
**Tue** 09:00–11:00 GLBX · 18:00–19:00 Spanish
Unplaced: Hobby 1h
```

The proposal is greedy and knows category windows, not personal
rhythm. Before showing it, sanity-check it against what you know of
the user's day (deep work early, exercise at its usual hour, nothing
outdoors after dark) and say which blocks you would move. Then ask.

- **Approved as shown** → re-run with `apply: true` (same arguments).
  The result's blocks carry `time_entry_id`.
- **Approved with changes** → do not apply the whole proposal. Place
  the agreed blocks one by one with `place_block` (below), or apply
  a subset with `only: ["project:acme", "goal:3"]` and place the rest
  by hand.
- **Not wanted** → skip it; place by hand.

Never pass `apply: true` on the first call, and never apply without
the user's yes in this session. `min_block_minutes` /
`max_block_minutes` shape the blocks ("nothing under 90 minutes");
`from` limits it to later in the week.

#### Task-less blocks: hold time before the work is chosen

When an envelope has hours but its tasks are not picked yet ("Friday
morning is ACME, tickets to be decided"), place the block against the
envelope. Do not create a placeholder task.

```
mcp__calendrome__place_block {
  envelope_type: "project" | "goal",
  envelope_id: "<project id, or goal id as a string>",
  start: "<ISO datetime with calendar_timezone offset>",
  duration_minutes: <n>,
  notes: "<optional label, e.g. 'ACME: tickets TBD'>"
}
```

- It is an UNCONFIRMED entry like any placement: confirmed, moved or
  skipped with the same verbs. No calendar event is created for it.
- For a goal this is the same as `place_goal_block { goal_id, start,
  duration_minutes }`; either works. Respect the goal's
  `min_chunk_minutes` — skip small gaps rather than confetti the
  bucket.
- A habit session is placed with `place_habit_instance`, not here.
- When a ticket firms up later, place the task in that slot with
  `place_task` and `skip_placement` the task-less block it replaces,
  so the hours are not counted twice.

#### Every floor is settled before the session ends

Do not close the planning session while any active goal or floor
project still has zero scheduled minutes against a non-zero ask. Ask
once, with a concrete proposal ("Spanish has nothing placed — 30 min
Tue/Thu at 8am?"), and either place it or snooze it for the week
(`snooze_envelope`). Silence on a floor is a planning bug, not a user
choice.

#### When the user blocks time, place through calendrome

Calendrome owns placement — **never** call `mcp__claude_ai_Google_Calendar__create_event` directly. The calendar event is synced from calendrome's placement.

Given: "block 2 hours for ACME-42 on Tuesday 9am"

1. **Resolve the calendrome task before creating one.** Look in this
   order and stop at the first hit:
   1. this week's placements (`get_week_layout`) — the work may already
      be on the grid under other words;
   2. open tasks with the same Jira key —
      `mcp__calendrome__search_tasks { query: "ACME-42" }`, status
      NEW / SCHEDULED / IN_PROGRESS;
   3. open tasks in the project —
      `mcp__calendrome__list_tasks { project_id, status: "NEW" }` (then
      SCHEDULED, IN_PROGRESS), read for the same work under other words;
   4. habits and goals (`list_habits`, `list_goals { active: true }`) —
      a routine is a habit session, goal hours are a goal block, not a
      task.

   Only when nothing resolves, say so ("New task: ACME-42: Fix login
   bug — ok?") and create it, Jira key in the title:
```
mcp__calendrome__create_task {
  project_id: "<resolved from project_prefixes>",
  title: "ACME-42: Fix login bug",
  duration_minutes: 120
}
```
   Add `due` or `priority` only when the user gave one. Both are taken
   as hard: a date or priority nobody meant makes the real ones
   worthless.
   Capture the returned `task.id`. The server refuses the call when an
   open task in the project already carries the same Jira key (the
   error names that task: place it instead) and returns
   `similar_open_tasks` on every create; if that list is not empty,
   show it and ask before placing. `allow_duplicate: true` is for
   genuinely separate work only.

   **When a new task is justified** — only for (a) a different Jira
   key, (b) a genuinely new errand, or (c) a one-off client ask.
   Continuing work, reviews, sub-steps and follow-ups on the same
   ticket are more placements of the existing task; a recurring step
   of a ticket is more placements, never a habit. Something the user
   is thinking out loud about is not a task. Habits are for personal
   routines, and only when the user asks for one.

2. **Place it** at the requested start time:
```
mcp__calendrome__place_task {
  task_id: <task_id>,
  start: "<Tuesday 09:00 ISO with calendar_timezone offset>"
}
```
This creates the calendar placement and a paired UNCONFIRMED `time_entry` sized to the task's duration. The GCal event is synced from calendrome.

After each placement, recompute the budget and show the updated remaining hours so the user sees the impact immediately.

#### Removing a block

`mcp__calendrome__unplace_task { task_id }` — calendrome owns the lifecycle, including removing the synced GCal event. Do not call `mcp__claude_ai_Google_Calendar__delete_event` directly. A task-less block is removed with `mcp__calendrome__skip_placement { time_entry_id }`.

### Step 4.4 — How big is this week?

Once the week is laid out, call `check_week_plan` again and say
`ambition.message` in one line, plus any `ambition.envelopes` lines.
With a limit set, `ambition` is null: say `limit.lines[0]` instead.

It is information, not a gate: no advice, no follow-up question beyond
the one in the message, and never a comment on a light week. If the
user has already heard "Ready for that?" in this session, do not repeat
it after small changes.

### Step 4.5 — Lock the week's intent

The last act of planning. Once hours, mode, snoozes and layout are
settled:

```
mcp__calendrome__lock_week_intent { week_start: "<Monday ISO date>" }
```

This snapshots what each envelope set out to do this week — after the
mode and any snoozes — and is what the end-of-week summary is judged
against. Say it in one line: "Locked: light week, 6 envelopes."

- Already locked (`already_locked: true`) is a no-op; that is fine on
  a re-run of the session.
- Later changes do not need a re-lock: a mode change or snooze revises
  the intent of the envelopes it touches on its own. Use
  `relock: true` only when the user explicitly re-plans the whole week
  ("scrap that, new plan") — it re-snapshots every envelope and counts
  as a revision.
- A finished week cannot be locked. Do not lock a week the user has
  not actually planned in this session.

### Step 5 — End of week: kept-week summary and timesheet (Friday or on request)

If the session is Friday (or the last working day), or the user asks
how the week went, lead with the kept-week summary:

```
mcp__calendrome__get_week_summary { week_start: "<Monday ISO date>" }
mcp__calendrome__get_kept_weeks { weeks: 12 }
```

```
### This week (light)
You set out to do 6h of Fitness and did 6.5h. Kept.
You set out to do 3h of Spanish and did 2h. Missed by 1h.
ACME: capped at 10h, did 9.5h. Kept.
Snoozed: Hobby.

Kept 9 of the last 12 weeks; 3 were light by choice.
```

- Use each envelope's `line` and the week's `summary.line`; use
  `get_kept_weeks`'s `line` for the history sentence.
- While `summary.in_progress` is true the week is not over: present
  it as "so far" and name what is still reachable, not a verdict.
- A floor is kept when confirmed time reaches the intent; a ceiling
  when it is not exceeded. Snoozed and untargeted envelopes are left
  out of the verdict, not counted as misses.
- `original_minutes` differing from `intended_minutes` means the plan
  was revised mid-week; mention it once ("revised down from 5h on
  Wednesday") rather than hiding it.
- Tone: a plain statement of what was set out and what was done. No
  points, badges, streak pressure, or commentary on character. A
  light week that met its light intent is a kept week.

Only confirmed time counts, so run the Step 0 style review for this
week's unconfirmed entries first if any remain.

Then the timesheet:

> "Want me to export the timesheet for this week? Markdown for pasting, CSV for upload."

Then:
```
mcp__calendrome__export_timesheet {
  from: "<Monday ISO>",
  to: "<Friday ISO>",
  format: "markdown" | "csv",
  include_totals: true
}
```

Present inline.

### Step 6 — Weekly Slack preview (start-of-week "here's my week" post)

Triggered on a Monday session, or any time the user asks ("slack preview", "week preview", "post for the team"). Produces a **copy-paste-ready Slack message** summarizing the week's plan in **outline form with ticket links** — useful as a recurring "here's where my hours are going" post, especially on a part-time schedule.

Build entirely from data already gathered in Steps 1–2 (budgets, scheduled task blocks, Jira issues, OOO blocks) — no new fetches needed if the planning view just ran.

**Hours per project:**
- If settings define hour targets (`weekly_hours_target` total, or a `weekly_hours` field per entry in `project_prefixes`), use those.
- Otherwise fall back to each project's budget `allocated_minutes` (or `scheduled_minutes` for planned-only).
- Round to whole/half hours and prefix with `~`.

**Tickets per project (the outline body):**
- List the Jira keys scheduled/planned for each project this week (from the calendrome task blocks' `notes` plus the Step 2 Jira pull).
- Render each as a Slack link: `<<browse-url>|<KEY>> — <short summary>`. Derive `<browse-url>` from the full `browse/` URL in the task `notes` when present; otherwise build `https://<site>/browse/<KEY>` from the project's configured Atlassian site.
- If a project has budgeted hours but no ticket, write `— no ticket assigned yet` instead of a sub-list.

**Out-days (OOO):**
- Scan the week's availability overrides / blocks for full-day `available: 0` entries (holidays, PTO) and any all-day OOO calendar events. List them on an `Out:` line; omit the line entirely if there are none.

**Output format** (Slack mrkdwn — `*bold*`, `<url|label>` links, `•`/`◦` bullets), inside a fenced block so it copies cleanly:

```
*Week of <Mon Mon D>* — my plan

• *<Project / client>* — ~<X>h
   ◦ <https://<site>/browse/ACME-42|ACME-42> — <short summary>
   ◦ <https://<site>/browse/ACME-51|ACME-51> — <short summary>
• *<Project / client>* — ~<X>h — no ticket assigned yet
• *<Internal project>* — ~<X>h — standups, internal, admin

Out: <day(s)>

<one-line focus / priority note>
```

Offer to adjust tone (more/less casual) and to plug in real hour targets if `weekly_hours_target` is not set in settings.

## Detection helpers

### Gap detection

To find unplanned Jira tickets, compare Jira keys/summaries against calendar event titles for the week. A ticket is "unplanned" if no event title contains the key (e.g., `ACME-42`) or a recognizable substring of the summary.

To find calendrome tasks with no calendar event: `mcp__calendrome__list_tasks { status: "NEW" }` and filter where `calendar_event_id` is null.

### Project auto-creation

If a Jira project appears in the week's issues but has no matching calendrome project, offer:

```
mcp__calendrome__create_project {
  id: "<lowercase prefix>",
  name: "<project name>",
  prefix: "<UPPERCASE prefix>",
  weekly_budget_minutes: <ask user>,
  category_id: "work",
  target_direction: "ceiling",   // "floor" for an amount to reach (e.g. an umbrella like Fitness)
  billable: <true for invoiced client work>
}
```

Then append a row to `project_prefixes` in the settings file.

Projects are the unit of budget tracking — no project means no budget visibility for that work. A **floor** project is an umbrella: goals and habits created under it are its activities, and their time rolls up into its total.
