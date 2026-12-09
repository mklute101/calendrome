---
name: block
description: Quick calendar block — turn "I'm about to work on X for an hour" or "block Tuesday night off" into a single MCP call. Use when the user runs `/calendrome:block`, says "block 30 minutes for X", "block an hour", "I'm about to work on X", "next hour on Y", "start a timer for X", "track time on Y", "begin work on Z", or "block Tuesday night off". Distinguishes availability-block intent (`block_time`) from placement intent (`place_task` for a named piece of work, `place_block` for time held against a project or goal with no task). Applies the user's configured client prefixes automatically when the activity matches a project name.
argument-hint: "[duration] [title]  — duration like 30m, 1h, 1.5h. Title can include client prefix or be inferred from project_prefixes."
allowed-tools: Read, Bash
---

# Quick Calendar Block

Single-purpose: turn one sentence into the right calendrome MCP call.

## Three intents — pick the right tool

Calendrome separates things Reclaim conflates:

1. **"I'm unavailable" / "block this slot off"** → `block_time` (availability override).
   Examples: "block Tuesday night off", "I'm out Friday afternoon", "no work this evening".
   Carves an exception into the category's default scheduling window. No task, no time entry.

2. **"I'm working on X for 45 min"** → `place_task` (placement + paired UNCONFIRMED time entry).
   Examples: "block 45m for the hotfix", "next hour on PR review", "I'm about to work on X".
   Creates a placement on the calendar and a paired `time_entry` in UNCONFIRMED state — the
   confirmation flow in `/calendrome:today` (morning brief / EOD wrap-up) promotes it to a
   real, billable entry. Resolve the task first (Step 3: an existing open task almost always
   covers it); create one only when nothing resolves, then `place_task`.

3. **"Two hours of ACME" / "an hour of Spanish"** → `place_block` (task-less envelope block).
   Examples: "Friday morning is ACME, tickets TBD", "next hour on Spanish", "hold 2h for GLBX".
   The user named an envelope (a project or a goal), not a piece of work. Place the time
   against the envelope with no task — same UNCONFIRMED entry, same confirmation flow.
   **Never invent a placeholder task** just to have something to place.

Default to placement when the phrasing implies *work on something*. Default to availability
when the phrasing implies *absence / unavailability*. Between the two placement tools: a
named piece of work (a ticket key, "the hotfix", "PR review") is a task; a bare project or
goal name is an envelope block. Ask if genuinely ambiguous.

## Timer-shaped phrasing — steer to placement-first

If the user says "start a timer for X", "track time on Y until I'm done", "begin work on Z",
or otherwise reaches for a stopwatch metaphor, **don't reach for one** — calendrome has no
live stopwatch tool. Steer them with this line, then proceed with placement:

> *"Want me to set a 45-minute block for this and clear other commitments out of the way?
> Calendrome's model is placement-first — confirmation tomorrow morning."*

The placement-first model means: a UNCONFIRMED time entry is created up front (sized to the
block), and you confirm/adjust during the next `/calendrome:today` session. Retro `log_time`
is also first-class if the user wants to record finished work after the fact, but the default
flow is placement → confirm.

## Settings used

- `calendar_timezone` — default for events
- `calendar_id` — defaults to `primary` if absent
- `project_prefixes` — `{prefix, project_id, name}` for auto-prefix matching

If the settings file is missing, default to `America/Chicago` + `primary` and skip auto-prefix.

## Local time override

If the user specifies a non-default timezone ("8pm Rio", "7pm Berlin"), convert to
`calendar_timezone` for the API but confirm in both timezones. Aliases: Rio → America/Sao_Paulo,
Berlin → Europe/Berlin.

## Argument parsing

Parse `$ARGUMENTS`:

- **Duration**: first token matching a time pattern (`30m`, `45m`, `1h`, `1.5h`, `90m`). Default `30m`.
- **Title**: everything else after extracting duration. If empty, ask: "What are you working on? (and how long, default 30m)"

### Examples

| Input | Duration | Title | Intent |
|---|---|---|---|
| `(none)` | 30m (after asking) | (asked) | (asked) |
| `45m ACME: Deploy hotfix` | 45m | ACME: Deploy hotfix | placement |
| `1h GLBX: Code review PR #142` | 60m | GLBX: Code review PR #142 | placement |
| `PR review` | 30m | PR review | placement |
| `2h ACME` | 120m | (envelope: acme) | envelope block (`place_block`) |
| `1h Spanish` | 60m | (envelope: Spanish goal) | envelope block (`place_block`) |
| `Tuesday night off` | (range) | — | availability (`block_time`) |

## Workflow (placement intent)

### Step 1 — Parse input
Extract duration and title.

### Step 2 — Apply client prefix

If the title doesn't already start with a known prefix from `project_prefixes`, scan the title for case-insensitive substring matches against each entry's `name`. If a match is found, prepend the entry's `prefix:`. Otherwise leave the title alone — never guess.

Example with `project_prefixes`:
```
- prefix: ACME, name: Acme Corp
- prefix: GLBX, name: Globex
- prefix: INIT, name: Initech
```

| Input title | Prefixed title |
|---|---|
| "Deploy hotfix" | "Deploy hotfix" (no match) |
| "Acme bug fix" | "ACME: Acme bug fix" |
| "ACME: Deploy" | "ACME: Deploy" (already prefixed) |

### Step 3 — Resolve the task before creating one

Most "new" work is an existing task under other words. `search_tasks` is a literal
title/notes match, so "the theme review" misses a task titled "ACME-4: theme.json" and a
duplicate gets created. Resolve in this order and stop at the first hit:

1. **Today's placements and the in-progress block** — the morning brief's timeline, or
   `get_week_layout { from: <today>, to: <today> }`. If the user is continuing what is
   already on the grid, that is the task.
2. **Open tasks with the same Jira key** — when the title carries a key (`ACME-42`),
   `search_tasks { query: "ACME-42" }` and keep the rows with status NEW / SCHEDULED /
   IN_PROGRESS. Same key = same task, whatever the wording.
3. **Open tasks in the project** — `list_tasks { project_id, status: "NEW" }` (then
   `"SCHEDULED"`, `"IN_PROGRESS"`) and read the titles for the same work under other words.
4. **Habits and goals** — `list_habits { active: true }`, `list_goals { active: true }`. A
   personal routine is a habit session (`place_habit_instance`); hours toward a goal are a
   goal block (`place_block`). Neither becomes a task.

Only when nothing resolves, create — and say so before you do: "New task: ACME: Deploy
hotfix — ok?" then `create_task { project_id, title, duration_minutes }` with the parsed
duration. Put the Jira key in the title when there is one. The server refuses the call when
an open task in the project already carries the same key (the error names that task: place
it instead) and every create returns `similar_open_tasks`; if that list is not empty, show
it and ask before placing. `allow_duplicate: true` is for genuinely separate work only.

**When a new task is justified** — exactly one of: (a) the work has a different Jira key,
(b) it is a genuinely new errand, (c) it is a one-off client ask. Continuing work, reviews,
sub-steps and follow-ups on the same ticket are more placements of the existing task. A
recurring step of a ticket is more placements too, never a habit. Something the user is
thinking out loud about is not a task. Habits are for personal routines, and only when the
user asks for one.

If no project match, ask whether to attach to a project or create as a standalone block.

If the user named only the project or a goal and no piece of work, stop here and use the
envelope block workflow below instead of creating a task.

### Step 4 — Get current time

Compute "now" in `<calendar_timezone>`. Use Bash `date` if needed.

### Step 5 — Place the task

Call `mcp__calendrome__place_task { task_id, start }` with `start` = now in ISO 8601.
This creates the calendar placement and the paired UNCONFIRMED `time_entry`.

### Step 6 — Confirm

One-line confirmation, noting the confirmation step:

```
Placed: [title] [HH:MM]-[HH:MM] — confirm in tomorrow's /calendrome:today.
```

Example:
```
Placed: ACME: Deploy hotfix 14:30-15:15 — confirm in tomorrow's /calendrome:today.
```

## Workflow (envelope block, no task)

For "2h ACME" / "an hour of Spanish" / "hold Friday 9–12 for GLBX":

1. Resolve the envelope:
   - **Project** — match the name or prefix against `project_prefixes` (or
     `mcp__calendrome__list_projects`); `envelope_id` is the project id.
   - **Goal** — match the title against `mcp__calendrome__list_goals { active: true }`;
     `envelope_id` is the goal id as a string.
   - A habit session is not an envelope block: use `place_habit_instance`.
   - No match → ask; never guess, and never create a project for a passing mention.
2. Resolve the start (default: now in `<calendar_timezone>`) and duration. For a goal,
   respect its `min_chunk_minutes`.
3. Call:
   ```
   mcp__calendrome__place_block {
     envelope_type: "project" | "goal",
     envelope_id: "<id>",
     start: "<ISO 8601 with offset>",
     duration_minutes: <n>,
     notes: "<optional label>"
   }
   ```
   Pass `end` instead of `duration_minutes` when the user gave a range.
4. Confirm in one line. If the result carries a `note` (for example the slot is outside the
   category's usual hours), mention it in passing — it is information, not an error.
   ```
   Placed: ACME (no task yet) Fri 09:00-12:00 — confirm in /calendrome:today.
   ```

If the envelope is snoozed this week (`get_envelopes` row with `funding: "snoozed"`), say so
and ask whether to un-snooze it (`unsnooze_envelope`) before placing time against it.

When a specific task firms up later, place the task in that slot with `place_task` and
`skip_placement` the envelope block it replaces, so the hours are not counted twice.

## Workflow (availability intent)

For "block Tuesday night off" / "I'm out Friday afternoon":

1. Parse the start/end (resolve relative phrases like "tonight", "Tuesday evening" against
   `calendar_timezone`).
2. Call `mcp__calendrome__block_time { start, end, reason? }`.
3. Confirm: `Blocked off: Tue 19:00–22:00 (no work).`

That's the whole skill. No follow-up unless the user asks.
