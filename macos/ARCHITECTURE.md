# Calendrome for Mac: architecture

The native app is a client of the GUI HTTP server (`src/gui/server.ts`),
never of SQLite. Everything is one Swift package plus a one-file app
target. Building, running and the sandbox are in `README.md`; the shell
and the terminal have their own notes in `SHELL.md` and `TERMINAL.md`.

```
macos/
  CalendromeKit/                 the Swift package
    Sources/CalendromeKit/       UI-free: models, API, view models (see its README)
    Sources/CalendromeUI/        SwiftUI/AppKit, one directory per owner
    Sources/CalendromeWidgetViews/  the widgets' SwiftUI views, over Kit only
    Sources/calendrome-widget-probe/  the widget data path as a tool (scripts/widget-probe.sh)
    Sources/calendrome-snap/     renders views to PNG
    Tests/CalendromeKitTests/    Kit tests and the recorded fixtures
    Tests/CalendromeUITests/     store, seams, snapshot tooling, one file per feature,
                                 IntegrationTests.swift for what only the assembled app can break
  Calendrome/                    the app target: CalendromeApp.swift, the icon
  CalendromeWidgets/             the WidgetKit extension target (three widgets, one control)
  CalendromeIntents/             App Intents, compiled into the app target
  project.yml                    XcodeGen spec (Calendrome.xcodeproj is generated)
  extensions.yml                 the extension target and the intents, included unless CALENDROME_EXTENSIONS=false
  scripts/build-app.sh           xcodegen + xcodebuild -> macos/build/Calendrome.app
  scripts/run-sandbox.sh         throwaway server + app with a throwaway defaults suite
```

## Who owns what

| Directory (under `Sources/CalendromeUI/`) | Owner | Root views and types it must keep |
| --- | --- | --- |
| `Core/` | foundation | `AppContext`, `AppStore`, `AppClock`, `AppRouter`, `CommandRegistry`, `PlacementDragCoordinator`, `TerminalBridge`, `ServerEndpoint`, `Theme`, `WindowLayout`, `PlacePickerPresentation`, `ToastCenter`, the scaffold, the snapshot tooling |
| `Timeline/` | timeline | `WeekTimelineView()`, `TimelineFeature` |
| `Panels/` | panels | `TopBarToolbar()` (ToolbarContent), `WeekPlanBarView()`, `TaskPanelView()`, `EnvelopeRailView()`, `PlacePickerView()`, `PanelsFeature` |
| `Views/` | secondary views | `CompactGridView()`, `TasksPageView()`, `BudgetView()`, `InsightsView()`, `WrappedView()`, `ViewsFeature` |
| `Shell/` | shell | `SettingsView()`, `MenuBarLabelView()`, `MenuBarContentView()`, `OnboardingView()`, `CommandPaletteView()`, `ServerStatusView()`, `SidebarFooterView()`, `ShellFeature` |
| `Terminal/` | terminal | `TerminalPaneView()`, `TerminalFeature` |
| `Widgets/` (plus `Sources/CalendromeWidgetViews/`, `macos/CalendromeWidgets/`, `macos/CalendromeIntents/`) | widgets | `WidgetsFeature`, `WidgetSnapshotPublisher`, `IntentActions` |

Every root view takes no arguments and reads what it needs from the
Environment. No stub is left: every slot of `MainWindowView` is a
feature's real root view. Keep changes inside the owning directory; what
two features share lives in one place (`EmptyLine` in
`Views/ViewsShared.swift`, `BlockStripe` in
`Timeline/TimelineBlockView.swift`, the Claude settings form in
`Terminal/TerminalSettingsView.swift`, which Settings embeds).
`Package.swift`, `project.yml` and `Calendrome/` belong to the integrator.

Where the features meet:

| Bridge | How |
| --- | --- |
| Panel row to timeline | rows call `.placementDragSource(drag)`; the timeline registers its grid with `PlacementDragCoordinator`; the drop runs a Kit plan through `store.run` |
| Empty slot to picker | `TimelineInteraction.emptyClick` opens `PlacePickerPresentation`; `MainWindowView` overlays `PlacePickerView`; a pick goes through `context.pick` |
| Anything to Claude | `AskClaudeButton(subject)` in the context menu of timeline blocks, day headers, task rows, goals, habits, rail rows, budget rows and compact days; it calls `context.askClaude`, which is the real `SwiftTermBridge` |
| Shell to terminal | onboarding hand-off, "Plan with Claude" (menu bar, Dock), `terminal.onboard` call `context.terminal.run(command:)` |
| Store to menu bar, notifications, widgets | all three observe `AppStore` (`nowPlaying`, the current week); the widget publisher writes `snapshot.json` on every change |
| Commands | one `CommandRegistry` feeds the menus, the palette and the script (`calendrome://` links reach its navigation commands only); `IntegrationTests` fails when two commands share a shortcut |

Each directory has one `<Name>Feature` enum with two hooks, both called
by Core, so adding commands and snapshots never touches Core:

```swift
@MainActor
public enum TimelineFeature {
    public static func register(in context: AppContext) { /* commands, services */ }
    public static var snapshots: [SnapshotEntry] { [ /* states worth looking at */ ] }
}
```

## Rules

- **Thin views.** Logic, date math and copy strings live in CalendromeKit
  (`TimelineModel`, the panel view models, `Copy`, `Format`). A view
  builds the model and draws it. Missing or wrong Kit logic is fixed in
  Kit, with a test, and listed in your report.
- **Never `Date()` in a view body.** Read `AppClock` (`clock.now` for the
  now-line, `clock.today` for anything that only changes at midnight).
  The clock ticks on the minute, wakes with the window and rolls the day
  over at local midnight (#199).
- **Never port 3737, never `calendrome.db`.** Tests, snapshots and
  sandbox launches use fixtures or a sandbox server. `calendrome-snap
  --live`, the Kit live suites and a sandboxed app launch all refuse 3737.
- **Never the user's preferences.** Use `Prefs` (injected), not
  `UserDefaults.standard` or `@AppStorage`. Keys start with `calendrome-`.
- **Colours and fonts come from `Theme`.** `@Environment(\.theme)`,
  `.textStyle(TextStyles.taskTitle)`. No literal colours.
- **Every interactive element** gets an accessibility label and an
  `accessibilityIdentifier` (`task.21`, `topbar.today`).
- Swift 6, strict concurrency. UI state is `@MainActor @Observable`.
- One header comment per file naming the React source it replaces.

## The Environment

`appContext(_:)` (applied by the scenes and the snapshot renderer) puts
these in the Environment:

```swift
@Environment(AppContext.self) private var context          // everything, plus endpoint / terminal / supervisor
@Environment(AppStore.self) private var store              // payloads, week, prefs, writes
@Environment(AppClock.self) private var clock
@Environment(AppRouter.self) private var router
@Environment(CommandRegistry.self) private var commands
@Environment(PlacementDragCoordinator.self) private var drag
@Environment(WindowLayout.self) private var layout
@Environment(PlacePickerPresentation.self) private var picker
@Environment(ToastCenter.self) private var toasts
@Environment(\.theme) private var theme
```

## AppStore

One store owns every payload, the selected week, the prefs, the
freshness poll and the write path. It replaces `useWeekData`,
`useTasksData`, `usePolling` and the per-view state of the SPA.

```swift
// Read. Each payload is a Loadable: .value (last good), .error, .isLoading.
store.week.value            // WeekPayload, unfiltered, optimistic patch applied
store.tasks.value           // [TaskItem]
store.meta                  // ProjectMeta
store.weekPlan.value        // nil hides the plan bar
store.envelopes / .moves / .supply / .insights / .wrapped / .categories / .agentTasks / .agentRuns / .health
store.filteredWeek          // through the category view
store.dayBuckets            // what TimelinePlanner takes
store.timelineModel(dragOrigin:)   // TimelineModel for the selected week
store.nowPlaying            // current / next block (menu bar, notifications, widgets)
store.reachability          // .connecting / .up / .down(message:)

// Selection and prefs (persisted under the SPA's keys).
store.weekStart; store.navigation                      // WeekNavigation
store.setWeek("2026-10-12"); store.showPreviousWeek(); store.showNextWeek(); store.showToday()
store.categoryView = .all        // work by default
store.viewMode; store.railCollapsed; store.themePref

// Write. Both toast the result and refetch; server truth wins.
await store.run(TaskFlows.complete(task))              // a Kit Mutation
await store.run(plan)                                  // a TimelinePlan: optimistic patch, rollback on failure
await store.undo(toast: id)                            // a toast's Undo

// Hold the freshness poll while a field is focused or a menu is open.
store.beginEditing(); defer { store.endEditing() }
```

Payloads load lazily per route: the week route fetches projects, week,
tasks and the plan; budget fetches envelopes, moves and supply; and so
on (`AppStore.resources(for:)`). A view that needs something on every
route asks once: `store.require(.agentRuns)`. The poll pauses during a
drag, an in-flight write and an editing field, and a changed version
stamp refetches exactly what the active route shows.

## Seams

### Placement drag: `PlacementDragCoordinator`

One drag session shared by the rows that start a drag and the grid that
receives it, in one named coordinate space (declared by the window's
detail column). It wraps Kit's `TimelineDragSession`; nothing else keeps
drag state.

A row (task panel, envelope rail):

```swift
TaskRowView(task)
    .placementDragSource(drag, onClick: { select(task) }) {
        .place(task, meta: store.meta)       // .placeGoal(goal, meta:), .placeHabit(score, meta:), .placeBlock(row, goalsByID:, meta:)
    }
```

The timeline registers its grid, draws the ghost, and starts drags of
its own blocks the same way:

```swift
grid.frame(...)
    .onGeometryChange(for: CGRect.self) { $0.frame(in: PlacementDragCoordinator.coordinateSpace) } action: {
        drag.registerGrid(frame: $0, grid: grid)          // origin = top-left of the hour gutter
    }
    .onDisappear { drag.unregisterGrid() }

let model = store.timelineModel(dragOrigin: drag.isDragging ? drag.source : nil)   // dims the origin block
if let ghost = drag.ghost.flatMap(TimelineGhostBlock.init) { draw(ghost, in: grid.frame(of: ghost)) }

// A block of the timeline: positions in the same coordinate space.
DragGesture(minimumDistance: 0, coordinateSpace: PlacementDragCoordinator.coordinateSpace)
    .onChanged { v in
        if drag.session == nil, let source = TimelineDragSource.block(block, onResizeHandle: onHandle, meta: store.meta) {
            drag.begin(source, at: v.startLocation, blockTop: grid.frame(of: block).minY)
        }
        drag.move(to: v.location)
    }
    .onEnded { _ in if drag.end() == .click { open(block) } }
```

A valid drop reaches `drag.onDrop`, which `AppContext` wires to
`TimelinePlanner.drop` and `store.run(plan)`; you do not handle the drop.
Escape cancels (a key monitor installed for the length of the drag). A
drag past its 4pt threshold pauses the poll through the store.

### Empty-slot picker: `PlacePickerPresentation`

The timeline opens it, the panels render it, Core places it and runs the pick.

```swift
// Timeline, on an empty-slot click (point in grid coordinates):
if let anchor = TimelinePicker.anchor(at: point, model: model, grid: grid, isDragging: drag.isDragging),
   let frame = drag.gridFrame {
    picker.open(anchor, at: CGPoint(x: frame.minX + point.x, y: frame.minY + point.y))
}
if let slot = picker.slotHighlight { draw(grid.frame(of: slot)) }

// PlacePickerView (Panels):
let model = PlacePickerModel(...)                 // built from picker.anchor!.slot
picker.highlightedDuration = row.durationMinutes  // on highlight
context.pick(row.item)                            // places it and closes the picker
picker.close()                                    // Escape, click outside
```

### Terminal: `TerminalBridge`

```swift
context.terminal.run(command: "\(context.endpoint.claudeCommand) \"/calendrome:week\"")   // new session, pane shown
context.terminal.send(text: "confirm the 2pm block\n")                                    // into the active session
context.terminal.reveal()
context.terminal.sessions            // [TerminalSessionInfo]
```

`context.terminal` is `SwiftTermBridge` from `TerminalFeature.register`
on (`context.terminalPane` is the typed accessor). `PendingTerminalBridge`
only covers the moment before that: it records requests, and the real
bridge replays them. What starts a process, the quick launches and
`context.askClaude(about:question:)` are in `TERMINAL.md`. In tests and
snapshots (in-memory prefs) nothing is spawned; a tab still records its
`launch.commandLine`, which is what tests assert on.

### Commands: `CommandRegistry`

Menus, the command palette and the automation script all read one
list. A `calendrome://command/<id>` link runs navigation commands only
(`go.*`, `week.previous`, `week.next`, `week.today`, `week.refresh`):
a link can come from anywhere, so it never writes, never leaves the
work view and never starts a terminal (`DeepLink.allowsCommand`).

```swift
context.commands.register(AppCommand(
    id: "week.lock", title: "Lock the Week", subtitle: "Freeze this week's intent",
    symbol: "lock", group: .week, order: 10,
    shortcut: KeyboardShortcut("l", modifiers: [.command, .shift]),
    isEnabled: { [weak store = context.store] in store?.weekPlan.value?.finished == false },
    action: { [weak context] in /* … */ }
))

commands.search(query)          // palette rows, best match first
commands.perform("week.lock")   // false when unknown or disabled
commands.commands(in: .week)    // a menu's items
CommandItem(command: command)   // a command as a Button/Toggle, for toolbars and context menus
```

`group` picks the menu (`.navigate` is Go, `.week`, `.tasks`, `.terminal`
are their own menus, `.view`, `.file`, `.app`, `.window`, `.help` join the
system ones, `.none` is palette-only). A jump of 100 in `order` draws a
divider. Core's ids: `go.<destination>`, `go.back`, `go.forward`,
`week.previous`, `week.next`, `week.today`, `week.refresh`,
`view.category.work`, `view.category.all`, `view.rail`, `view.taskPanel`,
`view.terminal`, `view.theme`, `view.palette`, `terminal.planWeek`,
`terminal.today`.

### Navigation: `AppRouter`

```swift
router.destination                       // .timeline, .compact, .tasks, .budget, .insights, .wrapped
router.go(.budget)                       // pushes history
router.go(.wrapped, year: 2026)
router.goBack(); router.goForward()
router.open(URL(string: "calendrome://budget?week=2026-10-12")!)
router.link.url                          // the link to where we are
```

Week changes go through the store and add no history (the SPA's
`replaceState`). `.timeline` and `.compact` are the one SPA route with
its stored layout.

### Server: `ServerEndpoint` and `ServerSupervising`

```swift
context.endpoint.baseURL            // http://127.0.0.1:<port>
context.endpoint.portOrigin         // .environment / .settings / .fallback
context.endpoint.serverScript       // <repo>/dist/src/gui/server.js, nil without a repo dir
context.endpoint.claudeDirectory; context.endpoint.claudeCommand
context.endpoint.save(to: context.prefs)       // Settings
```

Resolution: environment (`CALENDROME_GUI_PORT`, `PORT`,
`CALENDROME_REPO_DIR`, `CALENDROME_CLAUDE_DIR`, `CALENDROME_DB`), then
Settings, then 3737 / no repo / home. The Shell sets
`context.supervisor` to its `ServerSupervising` in
`ShellFeature.register`; the delegate calls `ensureRunning()` at launch
unless `--no-supervisor`, and `ServerStatusView` calls it from Retry.
The supervisor attaches when the port answers, otherwise spawns
`node dist/src/gui/server.js` in its own session and never stops it; see
`SHELL.md` for its states.

### Now playing

`store.nowPlaying` is Kit's `NowPlaying` (`current`, `next`, `upcoming`,
`minutesLeft`, `menuBarTitle`, `nextLine`), built from the week holding
today whatever week is selected, through the category view.

### Toasts, layout, theme

```swift
toasts.show(.info("Saved")); toasts.error(message)     // most toasts come from store.run
layout.taskPanelOpen; layout.terminalVisible; layout.paletteOpen; layout.completeOnboarding()
theme.color(.surface2); theme.color(DerivedColor.todayBody); theme.color(hex: store.meta.color(of: id)); theme.color(state)
Text(title).textStyle(TextStyles.blockTitle)
view.themeShadow(theme.shadowPop)
```

### Widgets and App Intents

Additive: `CALENDROME_EXTENSIONS=false scripts/build-app.sh` builds the
app without the extension and without the intents.

- **Data path.** The extension is sandboxed and the build is signed ad
  hoc, so there is no App Group (those need a team id). The app writes
  the server's own JSON to `~/Library/Application Support/Calendrome/
  Widgets/snapshot.json` (`WidgetSnapshotPublisher`, on every change of
  the store's week); the extension reads it through a read-only sandbox
  exception for that directory, then asks the server the snapshot names
  (`network.client`) for something fresher. Both paths are Kit's
  `WidgetDataLoader`. A sandboxed launch, a test and a snapshot render
  never write the standard directory; `CALENDROME_WIDGET_DIR` redirects.
- **Models and views.** `CalendromeKit/Widgets` holds the three models
  and `WidgetTimelinePlan` (entries at block boundaries); the views are
  `CalendromeWidgetViews`; the extension only wires them to WidgetKit.
- **Proof without a desktop widget.** `scripts/widget-probe.sh` runs the
  same load in a tool signed with the extension's entitlements.
- **Intents.** `macos/CalendromeIntents` holds thin `AppIntent`s; each
  `perform` is one method of `IntentActions` (context set in
  `WidgetsFeature.register`), which writes through `store.run` only.

```swift
let actions = IntentActions(context: context)
try await actions.nowSummary()                         // "Deep work, 25m left, until 3:00 PM."
try await actions.placeTask(key: "t-21", start: nil)   // the picker's own write
```

## Window scaffold

`MainWindowView` (Core) arranges the slots: sidebar (routes) | top bar
(`TopBarToolbar`, the window toolbar) | per route: rail, plan bar over
timeline or compact grid, task panel | terminal pane (trailing,
resizable, Cmd-J). Overlays: toasts, the place picker, the command
palette; onboarding is a sheet. Pane widths and visibility persist in
`Prefs`.

The remembered pane widths are wishes. `WindowLayout.fit` turns them
into what the detail column can hold. With a pane open beside the week,
the envelope rail draws as its strip as soon as the grid would be under
`comfortableGridWidth` (700pt, about 90pt a day), then the terminal
narrows towards 320pt to keep the grid that wide. When that is not
enough the grid shrinks to `minGridWidth` (460pt), and only then does
the terminal go under 320pt (never under 280pt). The task panel is never
under 280pt; while it cannot fit it is not drawn, `PaneFit.taskPanelHidden`
is set and a toast says why. Nothing is written back to `Prefs`.

What belongs to the week on screen goes when it does: `AppStore.onSelectionChange`
fires on a week, route, layout, category-view or rail change, and the
place picker, the rail's assign field and cover list and the budget
page's editors close there.

## Seeing your work

Nobody can click. Two tools show you what you built.

### calendrome-snap: a view, from fixtures, offscreen

```sh
cd macos/CalendromeKit
swift run calendrome-snap --list
swift run calendrome-snap --view timeline --appearance dark --size 1440x900 --out /tmp/t.png
swift run calendrome-snap --view window/drag --appearance both --out /tmp/drag.png      # -light.png and -dark.png
swift run calendrome-snap --view budget --fixture rare --out /tmp/b.png                 # demo | after-writes | rare | empty | lossy
swift run calendrome-snap --all --out-dir /tmp/shots --scale 1
swift run calendrome-snap --view window --live http://127.0.0.1:3851 --out /tmp/live.png
```

The clock is frozen at the demo's Friday 2026-10-16 08:45 New York
(`--now`, `--week`, `--category` change that). Then read the PNG.

Add an entry in your `<Name>Feature.snapshots`:

```swift
SnapshotEntry(
    name: "timeline/drag-ghost", summary: "A task dragged over Wednesday 2pm",
    size: CGSize(width: 1100, height: 980),
    prepare: { context in context.store.categoryView = .all },        // before the payloads load
    afterLayout: { context in                                          // after the first layout: frames exist
        guard let task = context.store.tasks.value?.first,
              let point = context.drag.windowPoint(dayIndex: 2, minutes: 14 * 60) else { return }
        context.drag.begin(.place(task, meta: context.store.meta), at: CGPoint(x: 5, y: 5))
        context.drag.move(to: point)
    }
) { _ in WeekTimelineView() }
```

`route:` loads another route's payloads first, `fixtureSet:` pins a
fixture set, `chrome: true` renders inside a titled window, and
`makeContext:` builds the whole context (a dead server, another clock).
Hover states need a model or `@State` seam you can set from
`afterLayout`; plan for that when you write the view.

Limit: the offscreen renderer cannot draw Liquid Glass. The sidebar and
toolbar items of the `window/*` entries come out as flat white shapes.
For window chrome, use the app's own snapshot.

### The app, against a sandbox

```sh
macos/scripts/build-app.sh                                   # -> macos/build/Calendrome.app
macos/scripts/run-sandbox.sh 3851 -- --skip-onboarding --snapshot /tmp/app.png --after 3
macos/scripts/run-sandbox.sh 3851 -- --skip-onboarding --script /tmp/flow.txt
macos/scripts/run-sandbox.sh 3851 -- --reset-onboarding      # rehearse first run; quit the app to end
```

`run-sandbox.sh` copies the demo database, starts a server on the port
with `CALENDROME_NOW` pinned into the demo week, launches the app with
`CALENDROME_GUI_PORT`, `CALENDROME_APP_NOW` and a defaults suite of its
own, and removes all of it on exit. `CALENDROME_SERVER_JS` points it at
a built server when `dist/` is stale; `CALENDROME_SANDBOX_DIR` keeps the
files somewhere you choose.

Launch flags:

| Flag | Effect |
| --- | --- |
| `--defaults-suite <name>` | every pref goes to this suite |
| `--route <timeline\|compact\|tasks\|budget\|insights\|wrapped>` | start there |
| `--week <YYYY-MM-DD>` | start on that week |
| `--snapshot <path> --after <seconds>` | write the main window to PNG, then exit |
| `--script <file>` | run the automation script, then exit |
| `--size <W>x<H>`, `--appearance <light\|dark>` | window size, appearance |
| `--reset-onboarding` | first run again; `--reset-defaults` wipes the suite |
| `--skip-onboarding` | no onboarding sheet |
| `--fixtures [set]` | no server: answer from the recorded fixtures |
| `--no-supervisor` | never spawn a server |

Environment: `CALENDROME_GUI_PORT`, `CALENDROME_APP_NOW` (an ISO
timestamp the clock starts from, or `-3d` / `+2h`), `CALENDROME_DEBUG=1`
(launch log on stderr). A launch with `--defaults-suite`, `--snapshot`
or `--script` exits with an error if it would talk to port 3737, and
never writes the app's own preferences: `run-sandbox.sh` runs a copy
with its own bundle identifier, and the real bundle started with such a
flag undoes the keys AppKit wrote on quit, Ctrl-C or `kill`
(`SandboxDefaultsGuard`).

Do not pass `-ApplePersistenceIgnoreState YES`: SwiftUI then never opens
the main window.

### The automation script

One step per line; `#` comments. A failed step is logged and the run
exits non-zero.

```
settle                                  # wait for writes and loads
route budget                            # timeline | compact | tasks | budget | insights | wrapped
week 2026-10-12                         # or today | next | previous
category all
command view.terminal                   # any registered command id
open calendrome://insights?week=2026-10-05
panel tasks on                          # tasks | terminal | rail | sidebar | palette, on | off
drag task 21 slot 5 10:00               # kind id place; begins, moves, releases
drag-begin placement 12                 # task | goal | habit | placement | resize | habit-instance
drag-move slot 2 14:00                  # or: point 640,380 (window coordinates)
snapshot /tmp/mid-drag.png
drag-end                                # or drag-cancel
click-slot 2 16:00                      # an empty-slot click: opens the place picker
pick Learn                              # types into the picker, takes the first match
block 58 confirm                        # a placement block's own action (confirm | skip)
task 2 complete                         # or: task 3 unplace | task 3 snooze 2026-10-19 | task 3 snooze clear
assign project:luxe 14                  # the rail's inline editor, committed (hours)
cover project:pitch project:luxe        # the rail's "Cover from" list: target, donor
tick 2026-10-17T04:00:30Z               # advance the clock (midnight rollover)
expect route budget                     # route week category reachability placements tasks toasts last-toast
                                        # dragging onboarding task-panel terminal view-mode today terminal-requests
wait 0.5
quit
```

Drags go through `PlacementDragCoordinator` with real window points, so
they exercise the registered grid, the snap and the drop plan, and the
write reaches the sandbox server. The other write steps call the same
`PanelsState` and `TimelineInteraction` functions the controls call.

A `snapshot` asks the window server for the composited window. Under a
locked screen nothing is composited, so the script then lays
`MainWindowView` out on the same context in a window that is never
ordered in and photographs that (it prints a line saying so). Sidebar
and toolbar glass draw flat there; everything below the toolbar is real.

## Tests

```sh
cd macos/CalendromeKit && swift build && swift test
```

`Tests/CalendromeUITests/Support.swift` has `Harness` (a store on a
scriptable transport over the fixtures: fail a route, hold a request,
move the version stamp) and `eventually { … }`. `AppContext.fixtures()`
gives a whole context on fixtures with a frozen clock and in-memory prefs.
