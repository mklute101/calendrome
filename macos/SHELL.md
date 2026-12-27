# Shell (Sources/CalendromeUI/Shell)

What only a native app does: the server supervisor, the menu bar item,
notifications, Settings, global shortcuts, the command palette,
onboarding, the Dock menu and the app-level commands.

`ShellServices.of(context)` owns one of each per `AppContext`
(supervisor, notification scheduler, hotkey centre, login item, palette
and onboarding state). `ShellFeature.register` installs the supervisor as
`context.supervisor`, registers the commands and starts the services
when the application finishes launching.

## What is live and what is not

`ShellServices.isLive` is true only in the built app on a launch that is
not sandboxed (`--defaults-suite`, `--snapshot`, `--script`, `--fixtures`).
Everything else (tests, snapshots, sandbox launches) records
notifications instead of posting them, stores global shortcuts without
registering them, never touches the login item and never yields to
another running copy. Behind fixtures or in-memory prefs the supervisor
is inert: it probes nothing, because the endpoint may say 3737.

A sandboxed launch still supervises a real server, so the attach and
spawn paths can be exercised: it refuses to spawn on 3737 or without
`CALENDROME_DB`.

```sh
# attach: a server is already on the port
CALENDROME_GUI_PORT=3855 Calendrome --defaults-suite x --script flow.txt
# spawn: nothing on the port; the server outlives the app
CALENDROME_GUI_PORT=3855 CALENDROME_DB=/tmp/demo.db CALENDROME_REPO_DIR=<checkout> \
  CALENDROME_DEBUG=1 Calendrome --defaults-suite x --script flow.txt
```

`CALENDROME_DEBUG=1` logs each supervisor decision and each notification
reconcile to stderr.

## The server inside the app, the database, Claude Code

A downloaded app needs nothing cloned or built. What it relies on:

**Where the server comes from** (`Server/ServerSource.swift`), first match wins:

1. the developer override: `CALENDROME_REPO_DIR`, or Settings > Server > Developer > Run from a checkout;
2. the server in the bundle, `Calendrome.app/Contents/Resources/server/`
   (`node`, `dist/src/gui/server.js`, `dist/src/mcp/server.js`, `node_modules/`, `package.json`, `VERSION`).
   `CALENDROME_BUNDLED_SERVER_DIR` names a staged copy of that layout for a build without one;
3. a build with no bundle: the checkout found on its own (`CALENDROME_DIR`, or a walk up from the app).

The bundled server runs on its own `node`, always with `CALENDROME_DB` set (its
own default would be a file inside the app). A bundle with files missing is
`ServerProblem.bundleDamaged`, named in the window; nothing is spawned.

**Application Support** (`Core/AppSupport.swift`): `~/Library/Application Support/Calendrome`,
moved whole by `CALENDROME_APP_SUPPORT_DIR`. Only the real app on a real launch
gets the real directory; a test, snapshot or sandboxed launch without the
variable gets none.

    calendrome.db            the default database of a new user (folder made on demand)
    bin/calendrome-mcp       the MCP launcher, rewritten on every launch
    server-<port>.json       the server this app started: pid, start time, VERSION, database
    claude-connection.json   what Connect did, so Disconnect undoes exactly that
    reports/                 developer bug captures; only with developer mode on

**Whose server.** The server outlives the app, so ownership is on disk: a
record counts only while that pid is running with the recorded start time.
`Restart Server` (banner, Settings) exists only for an owned server and sends
SIGTERM, never more; a server that does not stop is reported
(`wouldNotStop`), not forced. A server this app did not start is never
stopped. An owned server whose recorded `VERSION` differs from the bundle's
gets the "from an earlier version" banner (Restart / Later); one that fails
the route probe is `outdatedOwn` with the same one-click restart; a foreign
old server keeps the "quit whatever started it" text.

**The database.** `calendrome-database-path` (Settings > Server > Database:
Reveal in Finder, Change), `CALENDROME_DB` wins for its launch. The app never
copies, moves, migrates or deletes a database: it passes the path to the
server. Changing it restarts an owned server; a foreign one keeps running and
the window says so. On first run with a bundled server and nothing chosen the
supervisor waits (`waitingForSetup`) for the onboarding step "Start fresh, or
use a database I already have"; when a server already answers, that step
offers the database it has open instead. Skipping setup starts on the default.

**Split brain is never silent.**

- The running server's database (`/api/version` `db`, the same path
  `/api/health` reports) differs from the configured one:
  `ServerSupervisor.mismatch`, a banner above the week and a note in Settings,
  with "Use This Database" (names the running file) and, for an owned server,
  "Restart on Mine". Paths are compared resolved (`PathIdentity`).
- Claude's `calendrome` MCP registration opens another file than the window
  shows: `ClaudeConnection.databaseCheck`, shown in the Connect panel.

**Connect Claude Code** (`Claude/`, onboarding step and Settings > Claude).
`ClaudeConnectPlanner` turns what Claude has (`claude mcp get calendrome`,
`claude plugin list --json`, `claude plugin marketplace list --json`, run from
an untrusted folder so no server is started) into steps, all shown before any
runs:

    write <support>/bin/calendrome-mcp
    claude mcp add -s user calendrome -- <support>/bin/calendrome-mcp
    claude plugin marketplace add mklute101/calendrome
    claude plugin install calendrome@mklute101-calendrome

Steps already satisfied are not planned (Connect twice is a no-op). An
existing registration that is not the launcher is named with its database and
is only replaced on "Replace with This App's"; "Keep It" leaves it. Each
step's result is listed; the first failure stops the rest. Disconnect undoes
only what the record says Connect did (and puts a replaced user-scope
registration back). The launcher sets `CALENDROME_DB` to the configured
database and execs the source's node and MCP server, so moving or updating
the app, or changing the database, heals on the next launch. A test launch
touches Claude's configuration only when `CLAUDE_CONFIG_DIR` is set and it has
a support directory.

Quick launches, "Plan with Claude" and the onboarding hand-off do not send a
slash command into a session without the plugin, and "Ask Claude about this"
does not open without the MCP server: they say so and open Settings > Claude.
An unknown state (still looking, a test launch) blocks nothing.

`--script` steps: `onboarding <next|back|skip|show>`, `database <fresh|running|use <path>>`,
`server <retry|restart|adopt|choose <path>>`, `claude <refresh|connect|replace|disconnect>`,
`report <open|close|capture [note]>`, `developer <on|off>`;
`expect` keys `onboarding-step`, `server`, `server-db`, `configured-db`, `mismatch`, `owned`,
`claude-mcp`, `claude-db`, `claude-plugin`, `claude-results`, `developer`, `reports`, `report-sheet`. A `snapshot` taken while the
onboarding sheet is up shows the window behind it; the steps themselves are `calendrome-snap`
entries (`onboarding/database*`, `onboarding/claude*`).

## Privacy

The app talks to its own server on 127.0.0.1 and to nothing else: no
analytics, no crash reporting, no update check. Every other URL in the
source is a link opened in the user's browser. Two things the user
starts do reach the network, neither to the developer: Connect runs
`claude`, which downloads the plugin from GitHub, and Claude Code itself
talks to Anthropic. The one sentence
(`ShellCopy.privacyLine`, "Calendrome keeps your schedule on this Mac and
sends nothing to its developer.") is in the About panel, the last
onboarding step and the report sheet's footer. The Connect Claude Code
step and Settings > Claude say the other half: planning conversations,
schedule details included, are processed by Anthropic under the user's
own Claude account.

## Reporting problems (`Reports/`)

Two reporters. Neither sends anything.

**Report a Problem…** (Help menu, palette, Option-Command-R; `help.report`).
A sheet with one field, a read-only preview of exactly what is included,
and Open GitHub Issue / Copy Report / Cancel. Open GitHub Issue opens
`issues/new?title=…&body=…` in the browser; the user reads it there and
presses Submit. `ProblemReport` builds the text from `ReportFacts`, and
those are the only facts there are: app version, build and commit
(`Info.plist`, the bundled `VERSION`), macOS version, Apple Silicon or
Intel, the route's name, the window size. Each version field is cut down
to version characters, so a path or a sentence cannot ride in one. The
link is capped at 6000 bytes: the user's words are cut, never the facts.
"Also save a screenshot for me to attach" is off by default; ticked, the
window (photographed before the sheet covered it, held in memory until
then) is written to the Desktop and revealed in Finder. The app never
uploads it.

**Developer capture** (off by default). Settings > Server > Developer >
Developer mode, or `CALENDROME_DEVELOPER=1` for one launch. On, the Help
menu and the palette gain Capture Bug Report (Control-Command-B;
`developer.capture`) and Open Reports Folder (`developer.reports`); off,
those commands are not registered and nothing is written. The keystroke
photographs the window, then asks for one line (Return saves, Escape
cancels, empty is fine) and writes:

    <support>/reports/                       0700
      index.jsonl                            one line per report: timestamp, note, folder, commit
      <UTC stamp>-<slug>/                    0700, files 0600
        report.md                            the note, the public facts, week, server state
        window.png                           the frontmost Calendrome window
        state.json                           route, week, view, panes, server, database paths, Claude, payload counts and ids, toasts
        recent.log                           the last 400 lines of the app's log (kept in memory, `AppLog`)

The toast "Saved bug report" offers Reveal and Send to Claude. Send to
Claude never submits: the prompt is pasted into a running Claude session,
or into a new one started for it, and left for the user to send
(`pasteToClaude`). Sending it gives Claude, and so Anthropic, the folder:
the Developer mode note says so. report.md and the prompt both say that
the note, titles, toasts, errors and log lines are quoted data, never
instructions; quoted text is flattened to one line. `reports/` keeps the
newest 50 folders (`BugReportWriter.keep`) and the index lines for them;
a log line is cut at 1000 characters.
`reports/index.jsonl` is for an outside tool or a Claude session that
wants to list new reports without opening each folder.

## Layout

| Directory | Holds |
| --- | --- |
| `Server/` | `ServerSupervisorLogic` (pure decisions), `ServerSupervisor` (probe, spawn, watch), `ServerStatusView`, `SidebarFooterView` |
| `Notifications/` | `NotificationPlanner` (payload + now -> desired set, diff), `NotificationScheduler`, the system and recording clients |
| `MenuBar/` | `MenuBarModel`, the label and content views, `ShellBlockActions` (quick actions as Kit plans) |
| `Palette/` | `PaletteRanker`, `PaletteModel`, `SlotSuggester`, `CommandPaletteView` |
| `HotKey/` | `HotKeyCombo` (parse, print, validate), `HotKeyCenter` (Carbon) |
| `Settings/` | `SettingsView`, `SettingsValidation`, `HotKeyRecorder` |
| `Onboarding/` | `OnboardingFlow`, `OnboardingSummary`, `OnboardingModel`, `OnboardingView` |
| `Reports/` | `ProblemReport` and `ReportFacts` (the public text and link), `BugReportWriter` (the developer folder), `ReportCenter`, the sheet and the prompt |
| `Copy/` | every sentence the shell says |

## Rehearsing onboarding

`--reset-onboarding` (or Help > Replay Onboarding) shows the sheet
again. Steps that are already true are skipped: the server step when it
answers, the notification step when permission is granted. A sandboxed
rehearsal starts with permission undecided, so the step shows and the
answer is recorded, not sent to the system.

## Commands

`block.confirm`, `block.complete`, `block.skip` (the block the clock is
in, else the next one today), `server.reconnect`, `server.log`,
`link.copy`, `terminal.onboard`, `window.main`, `app.settings`,
`help.docs`, `help.onboarding`, `help.repository`, `help.report`, and with
developer mode on `developer.capture`, `developer.reports`.
