# Terminal

The embedded Claude Code terminal: SwiftTerm ptys in tabs, beside the
week or in a window of their own. `TerminalFeature.register` installs
`SwiftTermBridge` as `context.terminal`.

## For other features

```swift
// A context menu on a task, a block, an envelope, a goal, a habit, a day:
.contextMenu { AskClaudeButton(.task(task)) }          // "Ask Claude About This…"
AskClaudeButton(ClaudeSubject(block))                   // a TimelineBlock
AskClaudeButton(.envelope(envelope))

// Or directly. No question opens the composer on the item; a question sends at once.
context.askClaude(about: .placement(placement))
context.askClaude(about: .task(task), question: "Move this to Thursday morning")

// The planner's skills (also commands: terminal.planWeek / .today / .status / .blockTime).
context.terminalPane?.launch(.planWeek)
context.terminalPane?.claude(prompt: "/calendrome:status")   // reuses a running Claude tab

// The Settings scene can embed the terminal's settings.
TerminalSettingsView()
```

A hand-off never presses Return for the user in a session that is
already running. With no Claude tab running the prompt is the new
session's argument, quoted for the login shell that reads the line (fish
has its own rules; any other shell runs the line through `/bin/sh`).
Into a running tab it is pasted (bracketed paste only, never raw
keystrokes) and a toast says to press Return: the app cannot see whether
that session is at its input box or showing a permission dialog. Every
prompt names the item by id, carries its title flattened and capped at
80 characters, and ends with a fixed sentence that the quoted name is
data and that changes need asking first.

The seam (`TerminalBridge`) still works as documented: `run(command:)`
opens a tab (a line that starts the Claude command makes a Claude tab),
`send(text:)` types into the active tab, `reveal()` shows the pane.

## Files

| File | What |
| --- | --- |
| `SwiftTermBridge.swift` | the pane's model: tabs, quick launches, hand-off, pop-out, restore |
| `TerminalSession.swift` | one tab: the SwiftTerm view, its pty process and life cycle |
| `TerminalShell.swift` | shell quoting, the login shell, the pty environment, the PATH probe |
| `ClaudePrompts.swift` | slash commands, the Claude command line, the hand-off prompt |
| `TerminalSettings.swift` | font, scrollback, extra arguments, restore; the two palettes |
| `TerminalPaneView.swift` | tab strip, composer, status banner, empty state, `AskClaudeButton` |
| `TerminalWindowController.swift` | the pop-out window and the AppKit host |
| `TerminalSettingsView.swift`, `TerminalCopy.swift`, `TerminalSnapshots.swift` | settings form, strings, snapshot states |

## What starts a process

| Launch | Policy |
| --- | --- |
| normal | everything |
| sandboxed (`--defaults-suite`, `--snapshot`, `--script`, `--fixtures`) | shells only; a Claude tab shows "not started". `CALENDROME_TERMINAL_LIVE=1` lifts this |
| in-memory prefs (tests, snapshots) | nothing |

`CALENDROME_TERMINAL_AUTORUN='<shell line>'` starts one tab running that
line at launch under any policy: how a scripted launch shows a real pty.

Sessions run `<login shell> -l -i -c 'exec claude …'` in the configured
directory, so the user's profile sets PATH first. The environment is the
app's, minus the marks of an enclosing Claude Code session, plus
`TERM=xterm-256color`, `COLORTERM=truecolor`, `TERM_PROGRAM=Calendrome`
and a UTF-8 `LANG` when there is none.
