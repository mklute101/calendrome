---
name: today
description: Daily working session for calendrome — morning brief, orchestrator during the day (quick calls inline, slow work delegated to the calendrome-scout and calendrome-runner subagents in the background), and end-of-day wrap-up. Use when the user runs `/calendrome:today`, says "good morning", "what's on today", "let's start the day", "wrap up", "EOD", "done for today", or asks to plan or review the current day. Pulls from Google Calendar and Jira, posts time blocks, and transitions Jira issues as work completes.
argument-hint: "(no args — optional 'wrap' to skip morning and go straight to EOD)"
allowed-tools: Read, Bash, Agent
---

# Daily Working Session

Three phases: morning brief, orchestrator (the day), end-of-day wrap. Read settings from `~/.claude/calendrome.local.md` before doing anything.

Two plugin subagents do the slow work off the main thread (see Phase 2
and "Steps 1 to 2.8, delegated"). Invoke them with the Agent tool,
`subagent_type` set to the namespaced name:

- `calendrome:calendrome-scout`: read-only gather and digest.
- `calendrome:calendrome-runner`: carries out decided writes and
  reports what changed.

## Settings used

From `~/.claude/calendrome.local.md` frontmatter:

- `atlassian_cloud_id`, `atlassian_account_id` — for Jira queries
- `calendar_timezone`, `calendar_id` — for calendar queries
- `calendar_ids` — optional list of every calendar to read (see Step 1); falls back to `[calendar_id]`
- `project_prefixes` — list of `{prefix, project_id, name}` for client tagging
- `project_repos` — optional `{prefix: filesystem_path}` for code-task readiness
- `personal_email` — for Gmail context lookups (read-only)

If the settings file is missing, tell the user to run `/calendrome:onboard` and stop.

## Local time override

When the user mentions a non-default timezone ("8pm Rio", "7pm Berlin", "3pm local"), convert to `calendar_timezone` for the calendar API but confirm in both timezones. Common aliases: Rio → America/Sao_Paulo, Berlin → Europe/Berlin.

## Phase 1: Morning Brief

### Step 0 — Yesterday's pending review

Before today's plan, close out yesterday — every category, not just
work: goal progress and habit scores only count CONFIRMED minutes, so
an unconfirmed evening goal block reads as hours never done (#148).
Call:

```
mcp__calendrome__list_pending_review({
  from: <yesterday's date, YYYY-MM-DD>,
  to:   <today's date, YYYY-MM-DD>,
  category: 'all'
})
```

(Ranges are day-granular and inclusive — pass plain dates, not
timestamps; a timestamp is bucketed to its UTC day. `category: 'all'`
spans work and personal so goal blocks enter the same reconcile.)

**Query one extra day, then filter by local date.** Range reads bucket
by UTC day, so in a timezone behind UTC an evening entry from
yesterday is stored under today's UTC date and a yesterday-only query
misses it. Ask for yesterday through today, convert each row's
`start_at` to `calendar_timezone`, and keep only the rows whose
**local** date is yesterday. (East of UTC the spill runs the other
way: query the day before yesterday through yesterday.) Today's rows
that come back are not part of this review — leave them for the wrap.

If no row is left after filtering, skip to Step 1.

Otherwise render a compact bullet list (title, planned hours, time range) and ask **one** freeform question. Each row carries `task_title` / `goal_title` (null when unlinked, e.g. gcal-sync meetings) — use those as the title, falling back to `notes`. Example:

```
Yesterday has 5 entries waiting for review:
  · ACME-42 login hotfix       2.0h placed (09:00–11:00)
  · ACME Internal Meeting      0.5h placed (14:00–14:30)
  · Newsletter feed (ACME-41)  2.0h placed (11:00–13:00)
  · GLBX PR review             1.0h placed (15:00–16:00)
  · Spanish                    1.0h placed (19:00–20:00)

How'd yesterday actually go?
```

Then wait for the user's single sentence.

#### Resolving the sentence

Read the sentence, map each phrase to one of the listed entries (or a brand-new entry), and fire all MCP calls **in parallel in one turn**:

- **Amended duration** ("4h on the login thing") → `confirm_placement(id, { actual_minutes: 240 })`
- **As-placed / "as planned"** ("the rest as placed", "standup as scheduled") → `confirm_placement(id)` with no amendment
- **Skipped / didn't happen** ("skip the meeting", "we cancelled standup") → `skip_placement(id)`
- **New work not on the list** ("I also spent an hour on the dashboard bug") → `log_time(...)`. Round to 15-minute increments. **Before logging, always try to link a task**: if the notes contain a Jira key (e.g., `ACME-43`) or otherwise map to a known task, call `mcp__calendrome__search_tasks { query }` first and pass the matched `task_id` to `log_time`. Only log without `task_id` when the search rules out a match — that's a legitimate one-off (e.g., "subdomain SEO investigation" with no ticket). Don't ship an entry where the user's own conversation referenced a ticket but the entry isn't linked to it.
- **Reschedule** ("the PR review actually ran 16:00–17:00") → `move_placement(id, new_start_at, { new_end_at? })`, then `confirm_placement` if duration was also amended.

#### Habit rows and already-confirmed rows

Two rules the verbs above do not cover on their own:

- **A habit row needs two calls to count.** For a row with
  `source: "habit"`, `confirm_placement` records the time but does
  **not** mark the habit instance complete, so the weekly meter still
  reads it as not done. After confirming, also call
  `mcp__calendrome__complete_habit_instance({ id: <row.habit_instance_id> })`.
  A habit that did not happen: `skip_placement(id)` skips the instance
  (the response carries `habit_instance_id`); if the server refuses it,
  call `mcp__calendrome__skip_habit_instance({ id: <row.habit_instance_id> })`
  directly. Never leave a habit row confirmed-but-not-completed.
- **`actual_minutes` only applies on the first confirm.**
  `confirm_placement` is a no-op on an entry that is already
  CONFIRMED, so a later call cannot change its duration. Set
  `actual_minutes` when you first confirm. To correct a confirmed
  entry afterwards, `delete_time_entry` it and `log_time` the right
  span (linking the same task), then verify with
  `get_timesheet_summary` — do not report the change as made on the
  strength of the confirm call alone.

#### Edge cases (be explicit)

1. **"Everything was as planned"** / "all good" / "as placed" → call `confirm_placement(id)` for every UNCONFIRMED entry, no amendments.
2. **Partial coverage** — the sentence names some entries but not all. For the leftovers, ask **one** targeted question covering them together: "You didn't mention the standup or the PR review — confirm both as-placed, or skip either?" — NEVER walk through them one by one.
3. **New work mentioned** — fire `log_time` for the new entry in the same parallel batch alongside the confirms/skips. If the user didn't name a project, infer from prefix or ask in the leftover question.
4. **Unaccounted-for entry** — same as #2. One question, group the leftovers.

After all calls resolve, summarize back briefly:

```
Logged: 7.5h across 3 projects (ACME 5h, GLBX 1h, internal 1.5h skipped). Ready for today.
```

Then proceed to Step 1.

### Steps 1 to 2.8, delegated (optional)

Steps 1 through 2.8 are a read fan-out (calendar, sync, Jira context,
reconcile read, week plan, inbox, overnight runs) whose raw payloads the brief
never needs after it has a digest (#180). Prefer to hand them to the
scout in one call and keep the conversation free for Step 0's answer:

```
Agent({
  subagent_type: "calendrome:calendrome-scout",
  run_in_background: true,
  description: "Morning gather",
  prompt: "Morning gather for <today, calendar_timezone>. Settings: calendar_ids [...], calendar_timezone ..., atlassian_cloud_id ..., atlassian_account_id ..., project_prefixes [...]. Fetch Mon <date> 00:00 to Sun <date> 23:59:59 (next week's Sunday) on every calendar, sync the union into calendrome with that window (offsets included), then Jira context, the SCHEDULED reconcile read, get_week_summary and get_envelopes for week_start <Monday>, inbox_list (unprocessed items, with created_at and notes), and list_agent_runs review_open. Return the digest; complete nothing."
})
```

Fire it before asking the Step 0 question, so it runs while the user
answers. The scout **does** call `sync_calendar_events` with the window
(it is the one write it is allowed, because it mirrors what it just
fetched); its digest reports the sync counts, and you repeat any
pruned, refused or collapsed event in one line, as Step 1.5 requires.
Everything else in the digest is read-only input: stale tasks from the
reconcile read are **yours** to `complete_task` (Step 2.5 rule 3, same
one-line report), mixed tasks are reported to the user, and Step 3
onward renders from the digest. If the scout is unavailable or its
digest says a source was skipped, run the affected steps inline as
written below. The inline steps remain the specification; the scout
follows them.

### Step 1 — Fetch the week's calendar

Fetch the whole visible week, not just today (#93) — days whose brief
never ran, and meetings added after a brief, must still land in
calendrome. The brief *displays* today; it *syncs* the week.

Call Google Calendar `list_events`:
- `calendarId`: `<calendar_id>`
- `timeMin`: this week's Monday 00:00:00 in `<calendar_timezone>` (ISO 8601)
- `timeMax`: next week's Sunday 23:59:59 in `<calendar_timezone>`
- `timeZone`: `<calendar_timezone>`

**Several calendars.** When settings carry `calendar_ids`, run the
same fetch (same bounds) against **every** id in the list, in
parallel, and treat the union as the fetch. A calendar that returns
nothing is still part of the fetch. If the settings notes describe
mirror copies of one calendar on another, drop the copies and keep the
originals so a meeting is not counted twice.

### Step 1.5 — Sync calendar into calendrome

Calendrome does **not** auto-sync Google Calendar — events only land in it when imported. Right after fetching the calendar, push the fetched window into calendrome so its layout matches reality (otherwise blocks, the week view, and EOD review silently miss meetings).

Call `mcp__calendrome__sync_calendar_events` with **every** event fetched in Step 1 — the full two-week payload, all pages, never today's slice:

- `window: { from: "<timeMin with UTC offset>", to: "<timeMax with UTC offset>" }` — the bounds of the Step 1 fetch, written **with their UTC offset** (`2026-07-13T00:00:00-05:00`, not `2026-07-13T00:00:00`). A bound with no offset is read as UTC and shifts the prune window by the offset, pruning hours that were never fetched. Timestamp bounds prune exactly the fetched range, so prune scope equals fetch scope; syncing a subset of the fetch (e.g. only today) against that window deletes everything else in it — the "my Wednesday vanished" failure (#133). It only ever removes UNCONFIRMED gcal-sync rows, so placements, confirmed time, and habits are safe.
- **One call for all calendars.** With `calendar_ids`, send the union of every calendar's events in a **single** `sync_calendar_events` call with that one window. A call per calendar would prune each other's events, since each payload is a subset of what the window covers.
- Skip an event **only** when its `transparency` is `"transparent"` / `AVAILABILITY_FREE` (bill reminders, tentative holds), or you yourself declined it. Nothing else is ever skipped — no relevance judgment calls; a skipped event is invisible in calendrome. Skipping free events is safe with `window`: they were never synced, so there's nothing to prune.
- `is_meeting: true` for anything multi-attendee or sync/standup/review-like; `false` otherwise.
- `project_id`: match the event title against `project_prefixes` (case-insensitive substring vs `name`); use that prefix's `project_id`, else `personal` for clearly personal items, else omit. When omitted, calendrome's own `meeting_project_mappings` rules apply server-side — for recurring meetings, prefer creating a durable rule once (`add_meeting_project_mapping { pattern, project_id }`) over re-matching titles every brief.
- Pass each event's Google `id` and `calendar_id` verbatim — the import **upserts by id**, so re-running the brief is idempotent and won't create duplicates.

This runs every morning brief, silently **unless** the sync errors or the result reports `deleted > 0`, `prune_refused`, or `inserted + updated < received` — then name the pruned/refused/collapsed events in one line (a deletion is never silent, #133). For the rest of the brief (Step 2 onward), work from today's slice of the fetched events — the slice is for presentation only, never for the sync payload.

### Step 2 — Extract Jira context from calendar events

Scan event titles for:
- Explicit Jira keys (e.g., `ACME-30`, `GLBX-18`)
- Project/task references that map to known tickets (e.g., a calendar block titled "ACME: Newsletter" likely maps to a known ticket)

Build a focused JQL query combining what was found:
- Any keys extracted: `key IN (ACME-30, ACME-28, ...)`
- In-progress work: `status = "In Progress"`
- Scoped to user: `assignee = "<atlassian_account_id>"`

Example:
```
assignee = "<atlassian_account_id>" AND (key IN (ACME-30) OR status = "In Progress") ORDER BY priority DESC
```

Call `mcp__plugin_atlassian_atlassian__searchJiraIssuesUsingJql`:
- `cloudId`: `<atlassian_cloud_id>`
- `fields`: `["summary", "status", "priority", "project"]`
- `maxResults`: 10

If no keys are found, fall back to:
```
assignee = "<atlassian_account_id>" AND status = "In Progress" ORDER BY priority DESC
```

### Step 2.5 — Reconcile the board against Jira

Closing a ticket in Jira does not close its calendrome task. Without a
sweep, finished work stays SCHEDULED for weeks, keeps drawing
placements, and crowds out real work — one ticket can leave several
stale rows behind, since a multi-session ticket is usually split into
chunk tasks (`(cont)`, `(wrap-up)`).

Run this every morning brief, before presenting the day.

**1. Collect the keys.** Call `mcp__calendrome__list_tasks({ status: 'SCHEDULED' })` and scan each task's **title and notes** for Jira keys matching `[A-Z][A-Z0-9]+-[0-9]+`. Read the returned rows directly — do **not** use `search_tasks` for this. It is a text search, so a title written `session_length` will not match a query of `session length`, and the stale row stays invisible.

A task may carry several keys (a deploy batch, a combined chunk). Record every key per task; the classification below depends on all of them.

**2. Query each key once.** Group the distinct keys by project prefix and issue one JQL per Jira site:

```
mcp__plugin_atlassian_atlassian__searchJiraIssuesUsingJql({
  cloudId: <atlassian_cloud_id>,
  jql: 'key in (ACME-30, ACME-41, GLBX-18)',
  fields: ['summary', 'status', 'resolution'],
  maxResults: 100
})
```

Treat an issue as done when `status.statusCategory.key === 'done'` — not by matching the status **name**, which is workflow-specific (`Done`, `Closed`, `Shipped`, `Approved to Deploy`). If a prefix belongs to a Jira site that is not configured in settings, skip those keys and say so in one line rather than guessing at their state.

**3. Classify and act.**

- **Every key done** → the task is stale. Call `mcp__calendrome__complete_task(id)`. That also clears any still-upcoming UNCONFIRMED placement, freeing the block.
- **Some keys done, some open** (e.g. a task titled `[ACME-30/ACME-41]` where only ACME-30 shipped) → **never** auto-close, and never auto-edit the title. Report it and let the user decide — the open key is usually still real work that needs the task retitled, not deleted.
- **No key at all** → out of scope. Leave it. A task whose notes only *describe* shipped work cannot be verified this way.

Never delete a task row; completing preserves history and any logged time.

**4. Report in one line**, then continue to Step 3:

```
Reconciled: closed 3 stale tasks (ACME-30 x2, ACME-41). 1 needs a look: #213 spans ACME-41 (done) and GLBX-18 (open).
```

If nothing was stale, say nothing — this step is silent on a clean board.

**One caveat worth surfacing.** When a task's notes describe a follow-up to file before closing ("open a follow-up ticket for X"), check that the follow-up actually exists before completing the row — search Jira for it. A ticket closed with its follow-up unfiled is how work disappears entirely: the parent is done, the task is gone, and nothing tracks the remainder. If it is missing, flag it in the report instead of closing silently.

### Step 2.7 — The week's plan: mode and snoozes

One read tells the brief what kind of week this is:

```
mcp__calendrome__get_week_summary({ week_start: "<this Monday ISO date>" })
```

- `plan` is null when the week has no mode set and was never locked —
  treat it as a normal, unplanned week and say nothing about mode.
- `plan.mode` other than `normal` is named once, at the top of the
  view ("Light week").
- `plan.locked_at` null on a week that has been planned is worth one
  line ("This week's intent is not locked yet — `/calendrome:week`
  ends by locking it").
- Snoozes come from `mcp__calendrome__get_envelopes({ week_start })`:
  every row with `funding: "snoozed"` is named once ("Snoozed this
  week: Mountain biking"). A row with `umbrella_id` set whose umbrella
  is snoozed is covered by naming the umbrella.

Never nag about a snoozed envelope anywhere else in the session: it
asks zero this week and is not behind.

### Step 2.8 — Inbox

End-of-session flows park open items in the inbox, so the brief reads it:

```
mcp__calendrome__inbox_list({})
```

- Split the unprocessed items by `created_at`: those created since the
  previous brief (roughly the last 24 hours, or since yesterday
  morning) are **recent**; the rest are **older**.
- Render the recent items as one compact list near the top of the
  brief, title and a short note excerpt per line.
- An item whose notes ask to be settled in the morning brief ("decide
  in tomorrow's brief", "revisit tomorrow") is raised alongside the
  Step 0 review, not left in the list.
- Older unprocessed items get a single count line ("4 older inbox
  items"), never a dump.
- Say nothing when the inbox is empty.

Processing stays the user's call: never `inbox_process` or convert an
item unasked. Offer it when the user wants to work through the list.

### Step 2.9 — Database health

```
mcp__calendrome__check_health({})
```

Call it on the main thread, alongside Step 0; it is not part of the
scout's gather. When `ok` is true, say nothing. When it is false, add
one line to the brief per failing check, in plain words with the row
ids from its `detail`, and offer to look into it. Never repair or
delete rows unasked, and never hold up the brief for it.

### Step 3 — Present today's view

Categorize events into **meetings** (standups, syncs, reviews, multi-attendee Zoom), **task blocks** (prefix-tagged solo work, focus time, and task-less envelope blocks), and **personal** (workout, lunch, stretching). A task-less block has no `task_title`; label it from its `notes`, else its project or goal name. Format as a chronological table:

```
## Today — [Day, Month Date YYYY]
Light week · Snoozed: Mountain biking

### Timeline
| Time        | Type     | Item                 | JIRA    |
|-------------|----------|----------------------|---------|
| 09:00-09:30 | Meet     | Standup              |         |
| 09:30-11:00 | Task     | ACME: Newsletter     | ACME-30 |

### Active JIRA Tickets
- [KEY] Summary — Status (linked to calendar block / no block today)
```

Compact only; no full backlog.

### Step 4 — Readiness check

For each task block, ask: "Do we have what we need to do this?" Gather context proactively. This is scout work: one background brief listing today's task blocks with their keys, repo paths and meeting titles, "under ten lines, no raw payloads", fired while Step 3 is being read; render its digest in the format below. Inline, the same reads are:

- **Code task** (prefix has a `project_repos` entry) — pull Jira ticket detail, check open PRs (`gh pr list` in the repo), note the working branch.
- **PR review** — fetch PR diff/summary.
- **Personal task** (prefix `M:` or similar) — search Gmail or local notes for the latest context.
- **Meeting prep** — check for linked agenda doc or relevant tickets.

Format:
```
### Ready to go?
- **ACME: Landing page (ACME-28)** — PR #XX open, branch sprint72/...; last comment: "fix archive pages". Ready
- **GLBX: GLBX-18** — No PR found. May need branch.
- **M: Call dentist** — last email 2/16 (unread). Open first.
```

After presenting:

> "Anything else you need before diving in? Otherwise let me know when you:
> - **Start** or **finish** a task (I'll place the block, and hand Jira off in the background)
> - **Need a time block** or a **pomodoro** (say what you're working on and how long)
> - **Want prep** for a meeting or a ticket
> - **Want to wrap up** for the day"

## Phase 2: Orchestrator

During the day the main thread is the user's desk: they talk, you
decide with them, and the slow work happens somewhere else. The chat
must stay snappy. Two rules decide where each piece of work runs:

- **Inline:** one cheap MCP call whose result the user wants right
  now. Place a block, move it, set the week mode, snooze an envelope,
  skip a placement, answer from state already in the conversation.
- **Delegated:** anything multi-step, slow, or that reads a source
  other than calendrome. Jira transitions and comments, meeting or
  task prep, PR and CI checks, reconciling, research, a batch of
  placements. Hand it to a subagent with `run_in_background: true` and
  carry on talking.

Delegation is the AI track's hand-back loop applied to the day
(`docs/ai-track.md`): the result lands in calendrome (task notes, a
placement) and the chat gets one line. Nothing lives only in the
transcript.

### How to delegate

```
Agent({
  subagent_type: "calendrome:calendrome-runner",   // or calendrome:calendrome-scout
  run_in_background: true,
  description: "Close ACME-42",
  prompt: "<the brief>"
})
```

The brief is the whole context the subagent has, so it is tight and
concrete:

1. **The decision**, already made with the user: "transition ACME-42
   to Code Review and comment 'PR #118 up'", not "deal with ACME-42".
2. **The ids and keys**: calendrome `task_id` and `time_entry_id`
   where you have them, Jira key, repo path from `project_repos`.
3. **Settings it needs**: `atlassian_cloud_id`, `calendar_timezone`,
   the relevant `project_prefixes` entry. The subagent cannot read
   the conversation.
4. **What to return**: "one line per change" for the runner, "under
   ten lines, no raw payloads" for the scout.

Scout for reads, runner for writes; never both jobs in one brief.
Several independent delegations go out in the same turn. While a
subagent runs, keep talking; never poll or wait for it in the chat,
and never predict its result. If the user asks, it is still running.

### When a result comes back

Relay one line, from the result and not from what you asked for, and
move on:

```
ACME-42 is in Code Review; task #88 completed, notes updated.
```

If the result says something was **not** done (a transition that was
not available, a task the runner declined to create because one
already exists), say that in the same line and ask the one question it
raises. Do not re-run the brief yourself in the main thread; either
send a corrected brief or do the single inline call that remains.

### Task completion

"Done with [task]", "finished [ticket]", "completed ACME-42":

1. Identify the Jira key and the calendrome task (from the day's view,
   else one `search_tasks`).
2. Ask one question, in the same breath: "Transition ACME-42 to Code
   Review and complete the task? Any comment for the ticket?"
3. On yes, delegate to the runner: key, target status by name, the
   comment, `task_id`, `atlassian_cloud_id`. The runner lists the
   transitions, moves the ticket, adds the comment, completes the task
   and appends a dated note. If the current block for the task is
   still UNCONFIRMED and the user says how long it took, add
   "confirm time_entry <id> with actual_minutes N" to the brief.
4. Relay the one line when it returns. Keep the key for the wrap
   summary.

### Pomodoro

"Pomodoro on the newsletter", "25 minutes on ACME-30", "another one":

A pomodoro is a placement on the **existing** task, nothing more.
There is no live timer and no GUI timing widget (dropped deliberately:
calendrome is placement-first, and the confirm is the clock).

1. Find the task in today's view, else one `search_tasks`. Never
   create a task for a pomodoro; if nothing matches, ask which task
   it is for or fall back to `place_block` on the envelope.
2. Inline: `mcp__calendrome__place_task { task_id, start: <now in calendar_timezone> }`.
   The task's `duration_minutes` sizes the block; for a shorter block
   follow with `move_placement { time_entry_id, new_start_at: <same start>, new_end_at: <start + 25 or 50 min> }`.
   "Another one" or "keep going" on a task already placed right now
   is `move_placement` extending the current block's `new_end_at`,
   not a second block.
3. Say: "Placed: ACME-30 Newsletter 14:00-14:25. Tell me when you're
   done." When the user says done, relay the completion ("Done: 25
   min on ACME-30, confirm it at the wrap") and, if they also finished
   the ticket, continue with Task completion above.

A string of pomodoros on one task is one task placed several times
(or one block extended), never `(cont)` tasks. If several pomodoros
need placing at once ("three on GLBX-18 after lunch"), that is a
batch for the runner.

### Quick calendar block
"I'm going to work on X", "next hour on Y":

Calendrome owns placement — **never** call `mcp__claude_ai_Google_Calendar__create_event` directly. Either defer to `/calendrome:block`, or inline the same workflow:

1. Parse activity + duration (default 30 min).
2. Apply prefix from `project_prefixes` if context matches (case-insensitive substring against `name`).
3. Decide whether there is a task:
   - The user named a piece of work ("the login hotfix", a ticket key) → **resolve before create**. `search_tasks` is a literal match, so a paraphrase misses the task it means; look in this order and stop at the first hit:
     1. today's placements and the in-progress block (the morning brief's timeline);
     2. open tasks with the same Jira key — `mcp__calendrome__search_tasks { query: "ACME-42" }`, status NEW / SCHEDULED / IN_PROGRESS;
     3. open tasks in the project — `mcp__calendrome__list_tasks { project_id, status: "NEW" }` (then SCHEDULED, IN_PROGRESS), read for the same work under other words;
     4. habits and goals — `list_habits { active: true }` / `list_goals { active: true }`: a routine is `place_habit_instance`, goal hours are `place_block`, not a task.

     Only when nothing resolves, say it ("New task: ACME: Deploy hotfix — ok?") and `mcp__calendrome__create_task { project_id, title, duration_minutes }` with the Jira key in the title; capture `task.id`. The server refuses a title whose Jira key an open task in the project already carries (the error names the task: place that one) and returns `similar_open_tasks` on every create; if that list is not empty, show it and ask before placing.

     A new task is justified only for (a) a different Jira key, (b) a genuinely new errand, or (c) a one-off client ask. Continuing work, reviews, sub-steps and follow-ups on the same ticket are more placements of the existing task; a recurring step of a ticket is more placements, never a habit. Thinking out loud is not a task. Habits are for personal routines, and only when the user asks.
   - The user named only an envelope ("two hours of ACME", "an hour of Spanish") → no task. Do **not** invent one to have something to place.
4. Get current time in `<calendar_timezone>`.
5. Place it:
   - With a task: `mcp__calendrome__place_task { task_id, start }`.
   - Without one: `mcp__calendrome__place_block { envelope_type: "project" | "goal", envelope_id, start, duration_minutes, notes? }` (`envelope_id` is the project id or the goal id as a string). A habit session goes through `place_habit_instance`, not `place_block`.

   Either way this creates an UNCONFIRMED `time_entry` reviewed like any other placement.
6. Confirm: "Placed: [title] [HH:MM]–[HH:MM] — confirm in tomorrow's /calendrome:today."

### Changing the week in one sentence

The week's shape changes with a sentence, never a settings walk:

- **"I'm sick" / "go light this week" / "big week, push it"** → one call:

  ```
  mcp__calendrome__set_week_mode({ week_start: "<this Monday>", mode: "light" | "perfect" | "normal" | "ambitious", note: "<the user's reason>" })
  ```

  Map the phrasing: sick, travelling, low energy → `light`; "a week I
  can actually hit" → `perfect`; "back to normal" → `normal`; "push",
  "ambitious" → `ambitious`. Then report from the result, briefly:
  `changed` (what moved, old → new), `kept_manual` and `kept_snoozed`
  (left alone on purpose), and `surplus_instances` (habit sessions
  still on the grid beyond the new target — offer to skip the ones not
  yet started, or re-run with `skip_surplus: true`).

  **Ceilings are a follow-up question, never a silent change.** Every
  entry in `needs_confirmation` is a capped project the mode did not
  touch. Ask once, covering them together ("ACME is capped at 20h —
  keep it, or take it to 10h for the light week?"), and only for the
  ones the user agrees to, call `set_week_mode` again with the same
  mode and `confirm_ceilings: ["<project id>", ...]`. A `billable`
  entry is client time: say so in the question.

- **"Skip X this week" / "no Spanish this week"** →

  ```
  mcp__calendrome__snooze_envelope({ envelope_type, envelope_id, week_start: "<this Monday>", note })
  ```

  The envelope asks zero for this week only and is not counted as
  missed; the snooze ends on its own at the week boundary. Report
  `cascades_to` (activities snoozed along with a floor project) and
  `surplus_instances`. "Actually I'm fine for X" →
  `mcp__calendrome__unsnooze_envelope`. A skip of a single day's
  session is not a snooze — that is `skip_placement` on the entry.

- **"Drop X to N hours from now on" / "put it back"** → a standing
  change, not a week change:
  `mcp__calendrome__set_standing_target({ envelope_type, envelope_id, minutes })`.
  Always pass `minutes`; removing a target takes an explicit
  `minutes: null`. A by-date goal is changed with `update_goal`.

A finished week cannot have its mode changed or be snoozed; say so
rather than retrying.

### Starting a ticket

"Starting on GLBX-18", "picking up the checkout bug":

- The block is inline (Quick calendar block above, on the existing
  task).
- The Jira move is delegated: offer "move GLBX-18 to In Progress?"
  and, on yes, a runner brief with the key, the target status and
  `atlassian_cloud_id`. Calendrome has no live timer; time is captured
  by confirming the placement at the wrap or by `log_time` after the
  fact.

### Prep, status and research

"What's the state of the ACME PR", "prep me for the 2pm", "what did
they say on GLBX-18", "find out whether X":

Scout brief, background, with the specific question, the keys, the
repo path from `project_repos`, the calendar event id or title, and
"under ten lines, no raw payloads". When the digest returns, relay the
two or three facts that matter. If the user wants the digest kept,
that is a runner brief: "append this to task #<id> notes", never a
Google Calendar event and never a note that lives only in the chat.

### Logging after the fact

"I spent an hour on the dashboard bug": one `search_tasks` for the
task, then inline `log_time` with `task_id` (round to 15 minutes), as
in Step 0. Several entries at once, or entries that need Jira comments
to match, are a runner batch.

### Schedule awareness

- Meeting in the next 15 minutes: "Heads up: [meeting] in [X] minutes".
- Working past a scheduled block's end: one gentle nudge, with the
  offer to extend it (`move_placement` with a later `new_end_at`,
  inline).
- A subagent result that arrives mid-conversation is relayed in one
  line at the next natural pause, never as an interruption of a
  question you are waiting on.

## Phase 3: End-of-Day Wrap

Triggered by "wrap up", "done for today", "EOD", "calling it a day", or `/calendrome:today wrap`.

Same list-then-one-sentence pattern as the morning brief — just scoped to **today's** placements that have already started.

### Step 1 — Pull today's pending entries

```
mcp__calendrome__list_pending_review({
  from: <today's date, YYYY-MM-DD>,
  to:   <today's date, YYYY-MM-DD>,
  category: 'all'
})
```

`category: 'all'` folds personal and goal blocks into the same wrap —
otherwise they rot unconfirmed and goal progress under-reads (#148).
The range is day-granular and inclusive, so placements later today
that haven't started yet come back too. As in the morning review, the
buckets are UTC days: in a timezone behind UTC, set `to` to tomorrow's
date so this evening's entries are included, then keep only rows whose
local date is today. Drop any entry whose
`start_at` is still in the future before rendering — the wrap only
reviews entries that have already started (an evening Spanish block
still ahead shouldn't be asked about at a 5pm wrap; it'll surface in
tomorrow's morning brief instead).

### Step 2 — Render and ask one question

```
Today so far — 3 entries waiting to be confirmed:
  · ACME-42 login hotfix      2.0h placed (09:00–11:00)
  · Standup                   0.5h placed (11:00–11:30)
  · Newsletter feed (ACME-41) 2.0h placed (13:00–15:00)

How'd today actually go?
```

### Step 3 — Resolve the sentence in parallel

Use the exact same mapping rules as Phase 1 Step 0:

- amended → `confirm_placement(id, { actual_minutes })`
- as-placed → `confirm_placement(id)`
- skipped → `skip_placement(id)`
- new work → `log_time({...})` (round to 15-minute increments). Search for and link a matching calendrome task by `task_id` whenever the notes contain a Jira key or recognizable task identifier; only log unlinked when no match exists.
- reschedule → `move_placement(...)` then `confirm_placement` if needed

Apply the same four edge cases (everything-as-planned, partial coverage, new work, unaccounted-for entry), and the same two rules for habit rows (confirm, then `complete_habit_instance`) and already-confirmed rows (`actual_minutes` only lands on the first confirm).

### Step 4 — Jira + summary

After placements resolve:

1. **Flag pending Jira transitions**: tickets worked on today that haven't moved status — offer to transition; on yes, one runner brief for all of them.
2. **Progress against the week's intent**: call `mcp__calendrome__get_week_summary({ week_start: "<this Monday>" })` and add one or two lines from it — never the whole table mid-week. While `summary.in_progress` is true, report distance, not a verdict: name the floors furthest from their intent and any ceiling already over ("Spanish 1h of 3h, ACME 14h of 20h cap"), using each envelope's `intended_minutes` and `did_minutes`. Skip envelopes whose `status` is `snoozed`, `no_target`, `inactive` or `no_record`. If `summary.locked` is false, say the numbers are against current targets, since the week was never locked.
3. **On the last day of the week**, close with the kept-week line instead: `summary.line` verbatim, then each envelope's `line` for the ones that were not kept. State it plainly — no praise, no scolding, no streak talk. A light week that met its light intent is a kept week.
4. **Summarize**: "Logged 7.0h. Open: ACME-42 still In Progress. See you tomorrow."

Catching up before bed means tomorrow's morning brief starts with a clean slate.

## Edge cases

- Settings file present but missing keys (e.g., `atlassian_account_id` empty) → skip the Jira step gracefully, note "Atlassian not configured — run `/calendrome:onboard` to add."
- Calendar MCP unreachable → fall back to "I don't have today's calendar; what's on?"
