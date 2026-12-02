---
name: status
description: Show calendrome status — this week's mode and snoozes, envelopes (projects, goals, habits) against their targets, the kept-week line, active task count, and available commands. Use when the user runs `/calendrome:status`, says "show calendrome status", "what's calendrome doing", "calendrome dashboard", or asks about budget/projects/tasks state. Also serves as the help/dashboard entry point after onboarding.
argument-hint: "(no args)"
allowed-tools: Read, Bash
---

# Calendrome Status

Lightweight read-only dashboard over the calendrome MCP. Two output paths:

- **Empty install** → first-time setup pointer (suggest `/calendrome:onboard`)
- **Configured install** → status table + command reference

## Step 1: Check state

Read settings: `~/.claude/calendrome.local.md` (use defaults if missing).

Run these calendrome MCP tools in parallel:

- `mcp__calendrome__list_projects {}` — all configured projects
- `mcp__calendrome__get_envelopes { week_start: "<this Monday's ISO date>" }` — one row per project, goal and habit: this week's assignment, activity, direction (ceiling/floor), snooze state
- `mcp__calendrome__get_week_summary { week_start: "<this Monday's ISO date>" }` — the week's plan (mode, lock) and the kept-week summary so far
- `mcp__calendrome__get_kept_weeks { weeks: 12 }` — kept-week history line
- `mcp__calendrome__list_tasks {}` — active task counts (filter `status` NEW or SCHEDULED)

This is a read-only dashboard: never call `set_week_mode`, `snooze_envelope`, `lock_week_intent` or any other write from here. Point to `/calendrome:week` for changes.

If the MCP is unreachable, tell the user: "Calendrome MCP is not responding. Check that it's running, and `~/.claude.json` has the calendrome entry. Run `/calendrome:onboard` if you haven't yet."

## Step 2: Decide output

If `list_projects` is empty → **First-time setup pointer**:

```
Calendrome is reachable but no projects exist yet.

Run `/calendrome:onboard` to walk through setup, or call
`mcp__calendrome__create_project` directly if you know what you want.
```

Otherwise → **Status dashboard**:

```
## Calendrome Status

### This week
Mode: <light | perfect | normal | ambitious> · Intent: <locked Mon HH:MM | not locked>
Snoozed: <titles of rows with funding "snoozed", or "none">
<summary.line — the kept-week line so far>
<get_kept_weeks line, e.g. "Kept 9 of the last 12 weeks; 3 were light by choice.">

### Envelopes (<N>)
| Envelope | Target | This week | Confirmed | Scheduled | Status |
|----------|--------|----------:|----------:|----------:|--------|
| ACME (project) | ceiling | 20h | 6h | 8h | On track |
| Fitness (project) | floor | 6h | 2h | 2h | 2h more needed this week |
| · Workout (habit) | floor | 3h | 1h | 1h | 1/3 |
| Spanish (goal) | floor | 3h | 2h | 0h | 1h more needed this week |
| Hobby (project) | ceiling | snoozed | 0h | 0h | Snoozed |

### Tasks
- Active: <count of NEW + SCHEDULED>
- In progress: <count with active time entries, if available>

### Available Commands
| Command | What it does |
|---|---|
| `/calendrome:week` | Weekly planning — calendar + JIRA + budgets unified |
| `/calendrome:today` | Daily working session — morning brief, active assist, EOD wrap |
| `/calendrome:block` | Quick "block this on my calendar starting now" |
| `/calendrome:onboard` | Re-run setup — add projects, edit settings, demo |
| `/calendrome:sandbox` | Throwaway calendrome instance for testing or demos |
| `/calendrome:harvest-push` | Push the week's time entries to Harvest, with a dry-run preview |

### Integrations
- Harvest: <configured if any project has harvest_project_id, else not configured>
- Calendar: <calendar_timezone from settings>
- Jira: <jira_project_keys from settings, comma-separated>
```

## Formatting rules

- Tables for envelopes, bullets for action lists.
- Use the **current Monday** as `week_start` for every week query (compute from today's date in the user's `calendar_timezone`).
- Keep the output one screen — this is a dashboard, not a tutorial.
- **Mode line**: `plan` from `get_week_summary` is null when the week has no mode set and was never locked — print "Mode: normal · Intent: not locked". Otherwise use `plan.mode` and `plan.locked_at` (rendered in `calendar_timezone`).
- **Envelope rows**: Target is the row's `direction`; This week is `assigned` (null with `funding: "snoozed"` → "snoozed"; null otherwise → "no target"); Confirmed and Scheduled come from `activity`; Status is the row's `status_line` verbatim. A habit row shows its `week_score` (done/target). Indent a row whose `umbrella_id` is set under that project; the umbrella's activity already includes it, so never sum the two.
- **Kept-week line**: `summary.line` verbatim. While `summary.in_progress` is true it describes the week so far, not a verdict — prefix it with "So far:". If `summary.locked` is false, add "(not locked; judged against current targets)". Omit the history line when `get_kept_weeks` reports `total: 0`.
- A snoozed envelope is never described as behind, missed or underfunded.
- State results plainly: no praise, points or streak language.

## Edge cases

- Settings file missing but MCP reachable: show dashboard normally; mention "No `~/.claude/calendrome.local.md` found — run `/calendrome:onboard` to write one."
- Settings file present but MCP unreachable: surface the MCP error first; settings-only output is not useful.
