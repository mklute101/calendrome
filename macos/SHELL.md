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
`help.docs`, `help.onboarding`, `help.repository`, `help.issue`.
