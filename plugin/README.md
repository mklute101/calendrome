# Calendrome — Claude Code Plugin

Calendar-as-source-of-truth task scheduling, exposed to Claude Code as a set of conversational skills over the [calendrome](https://github.com/mklute101/calendrome) MCP server.

## What's in here

| Skill | What it does |
|---|---|
| `/calendrome:onboard` | First-run guided setup: detects existing connections (Jira, Harvest, Google Calendar), walks you through MCP install, imports projects, sets working hours and weekly budgets. Re-run to add projects, edit settings, or spin up a demo sandbox. |
| `/calendrome:status` | Show current state — the week's mode and snoozes, envelopes against their targets, the kept-week line, active tasks — and what you can do next. |
| `/calendrome:week` | Weekly planning session, hours first. Pulls from Google Calendar, JIRA, and calendrome; assigns hours per envelope, sets the week mode, snoozes what is off, proposes a layout, and locks the week's intent. Ends the week with a plain "set out to do X, did Y" summary. |
| `/calendrome:today` | Daily working session — morning brief, orchestrator during the day, end-of-day wrap-up. "Go light this week" and "skip X this week" are one sentence each; slow work (Jira, prep, PR checks) runs in background subagents and reports back in one line. |
| `/calendrome:block` | Quick "block this on my calendar starting now" for ad-hoc work, with or without a task. |
| `/calendrome:sandbox` | Spin up a throwaway calendrome instance on an alt port + alt DB. Pass `demo` to pre-seed sample data. |
| `/calendrome:harvest-push` | Push the week's calendrome time entries to Harvest, with a dry-run preview. |

## Subagents

Two agents in `agents/` keep the daytime chat snappy: the main thread talks and decides, the agents do the slow multi-step work in the background and hand results back into calendrome (task notes, placements) plus one line in chat. Invoke them with the Agent tool as `calendrome:calendrome-scout` and `calendrome:calendrome-runner`.

| Agent | What it does |
|---|---|
| `calendrome:calendrome-scout` | Read-only gather and digest: the morning calendar fetch and sync, board and pending review, Jira reconcile read, PR status, meeting prep. Returns a compact digest, never raw payloads. Its one write is `sync_calendar_events`, which mirrors what it just fetched. |
| `calendrome:calendrome-runner` | Carries out writes the conversation already decided on: Jira transitions and comments, calendrome placements, `log_time`, task notes. Reuses existing tasks instead of creating new ones, never touches Google Calendar, reports exactly what changed. |

Both run with `model: inherit`; a launcher may override that in settings.

## The model the skills plan with

Projects, goals and habits are all **envelopes**: a weekly amount of hours you plan against. The full design is in [`docs/unified-envelope.md`](../docs/unified-envelope.md).

| Idea | What it means | Status |
|---|---|---|
| Ceiling or floor | A project's target is a cap not to exceed (ceiling, the default) or an amount to reach (floor). Goals and habits are floors. | Implemented |
| Billable | Marks invoiced client time; a week mode never scales it without asking. | Implemented |
| Umbrella | A floor project owns one total; goals and habits under it are its activities and roll up into it. | Implemented |
| Standing target and this week | Two layers only. This week's assignment, when set, is the week's ask. Standing changes are one call and keep a dated history. | Implemented |
| Week modes | light / perfect / normal / ambitious scale every floor in one call; ceilings are confirmed explicitly. | Implemented |
| One-week snooze | An envelope asks zero for the week, is not counted as missed, and comes back on its own. | Implemented |
| Task-less blocks | Hold time for a project or goal before the work is chosen; a layout can be proposed from hours alone. | Implemented (MCP and skills; GUI renders the blocks but has no control to place them) |
| Kept week | The plan is locked as the week's intent; the week closes with what was set out and what was done. No points or badges. | Implemented |
| One `envelopes` table | Projects, goals and habits stored as a single type. Today they are three tables behind one read model. | Planned |
| Activities with no minimum | An activity under an umbrella that asks for nothing on its own. A goal still needs a positive target today. | Planned |
| GUI controls for mode and snooze | Today these are changed in conversation. | Planned |

These skills need a calendrome server that has the unified-envelope tools (`set_week_mode`, `snooze_envelope`, `place_block`, `propose_week_layout`, `set_standing_target`, `lock_week_intent`, `get_week_summary`, `get_kept_weeks`). Against an older server those steps fail with an unknown-tool error; rebuild the server and restart it.

## Hooks

`/calendrome:today` and `/calendrome:week` start the week-view GUI (`http://localhost:3737`) when it isn't already running, the same as calling `gui_start`. The hook finds the server through `calendrome_repo_path` in `~/.claude/calendrome.local.md` (default `~/dev/tools/calendrome`) and needs a built checkout (`npm run build`). If a GUI is already running but `npm run build` has produced a newer `server.js` since it started, the hook restarts it, including one started by hand with `npm run gui`, as long as the process on the port is this checkout's GUI server. A running process keeps serving the code it booted with, and an old build can fail against a database a newer build migrated. It never blocks the session: a missing build or a failed start just skips the GUI. Stop it with `gui_stop`.

Set `gui_autostart: false` in `~/.claude/calendrome.local.md` to turn the hook off; the GUI is then only ever started by `gui_start` or `npm run gui`.

## Launcher: `calendrome go`

One command starts a Claude Code session already configured as the calendrome orchestrator, instead of open claude, type `/calendrome:today`, wait. The CLI lives in the calendrome checkout (`bin/calendrome.mjs`, exposed as the package's `bin`), so put it on PATH once:

```bash
cd ~/dev/tools/calendrome   # or your calendrome_repo_path
npm link
```

Then:

```bash
calendrome go              # default_session from settings, else /calendrome:today
calendrome go week         # /calendrome:week
calendrome go "plan tomorrow around the dentist"   # free text as the first prompt
calendrome go today --dry-run                      # print the claude command, run nothing
```

It runs `claude --name calendrome-<date> [--model <orchestrator_model>] [--effort <orchestrator_effort>] --append-system-prompt-file <orchestrator prompt> <first prompt>`. The appended prompt is [`orchestrator.md`](orchestrator.md) plus a session block naming the `worker_model` for the plugin's `calendrome-scout` (read-only gather and digest) and `calendrome-runner` (delegated writes) subagents and whether the GUI autostarts. All five keys are optional frontmatter in `~/.claude/calendrome.local.md`: `orchestrator_model`, `worker_model`, `orchestrator_effort`, `gui_autostart`, `default_session` (`today` | `week` | `none`).

## Settings

Per-user configuration lives in `~/.claude/calendrome.local.md` (created and edited by `/calendrome:onboard`). Includes Atlassian IDs, calendar ID/timezone, JIRA project keys, the prefix → calendrome project ID mapping, and the launcher keys above. Full schema: [`skills/onboard/references/settings-schema.md`](skills/onboard/references/settings-schema.md).

## Installation

Two steps. The first registers the plugin; the second sets up the MCP server.

```bash
claude plugin marketplace add mklute101/calendrome
claude plugin install calendrome
```

That makes `/calendrome:*` available in every Claude Code session. Then, from any directory:

```
/calendrome:onboard
```

Onboard handles the rest: clone the calendrome MCP server, build it, register it with Claude Code, and walk through your first projects and budgets.

This is a self-hosted, GitHub-based marketplace — calendrome is in beta and is **not** listed on the Anthropic official marketplace. See [issue #53](https://github.com/mklute101/calendrome/issues/53) for the longer-term plan to ship the MCP layer via npm or release artifacts.

### Prefer to install only the MCP server?

If you don't want the plugin's slash commands and just want raw MCP tools, follow the manual install in the [main repo README](https://github.com/mklute101/calendrome#readme) — it skips the plugin layer entirely.
