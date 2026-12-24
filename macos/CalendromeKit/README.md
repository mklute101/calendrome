# CalendromeKit

The UI-free foundation of the native Mac app: a client of the GUI HTTP
server (`src/gui/server.ts`), never of SQLite. Week and timezone math
stays on the server; this package decodes what the server sends, lays it
out, and builds the same requests the React SPA sends. Foundation and
CoreGraphics only: no SwiftUI, no AppKit.

| Directory | What it holds | TypeScript source |
| --- | --- | --- |
| `Models/` | `Codable`, `Sendable` value types for every payload, request body and result | `src/gui/app/types.ts`, the server routes |
| `API/` | `CalendromeAPI` (one method per route), `CalendromeAPIError`, `HTTPTransport` | `src/gui/app/api.ts` |
| `Freshness/` | `FreshnessPoller`, `FetchSequence`: the version-gated poll | `hooks/usePolling.ts`, `/api/version` |
| `Design/` | colour, type, spacing and motion tokens; `ThemePref`; `ProjectMeta` | `theme.css`, `styles.css`, `lib/theme.ts`, `lib/colors.ts` |
| `Shared/` | what the timeline and the panels both use: `ViewerZone`, `Format`, `JSNumber`, `WeekDays`, `EnvState`, `CategoryView`, `APICall`, `Mutation`, `ToastQueue`, `Copy` | `lib/dates.ts`, `lib/weekdays.ts`, `lib/envelope-state.ts`, `Toasts.tsx` |
| `Timeline/` | the week timeline: model, grid, drag, picker anchor, plans, clock, agent lane | see `Sources/CalendromeKit/Timeline/README.md` |
| `Panels/` | every panel and secondary view: tasks, rail, week plan, picker, budget, insights, wrapped, compact | see `Sources/CalendromeKit/Panels/README.md` |

`Shared/NowPlaying.swift` has no TypeScript source: the current and next
block for the menu bar, notifications and widgets.

Added with the native views, also without a TypeScript source:
`Timeline/TimelineKeyboard.swift` (nudge, primary and remove plans, Tab
order), `Panels/NativePanels.swift` (supply summary, the overcommit hint
and its trim suggestions, goal pace chip, habit session rows),
`Widgets/` (snapshot file, loader, the three widget models, the timeline
plan), `Intents/IntentPlanner.swift` and `Shared/Copy/Copy+Native.swift`,
`Copy+Widgets.swift` (strings the SPA does not have; the verbatim `Copy`
files stay verbatim).

The same package holds four more targets, described in
`../ARCHITECTURE.md`:

| Target | What |
| --- | --- |
| `CalendromeUI` | SwiftUI/AppKit: store, seams, window scaffold and the six feature directories (Timeline, Panels, Views, Shell, Terminal, Widgets). Depends on SwiftTerm |
| `CalendromeWidgetViews` | the widgets' SwiftUI views over Kit only, so the extension never links SwiftTerm |
| `calendrome-snap` | any registered view to PNG, from fixtures or a sandbox server |
| `calendrome-widget-probe` | the widget extension's data path as a command-line tool |

Naming: timeline-only types carry the `Timeline` prefix; everything else is
unprefixed. The viewer's time zone is always a `zone: ViewerZone`
parameter, the category view a `view: CategoryView`, project metadata a
`meta: ProjectMeta`. A write is an `APICall`; a toast is a `ToastSpec`.

## Tests

`swift build && swift test` runs two bundles: `CalendromeKitTests` (398
tests) and `CalendromeUITests` (184). `../scripts/test.sh` runs the Kit
tests with only the Command Line Tools. Fixtures under `Tests/CalendromeKitTests/Fixtures/` are
recorded from the fictional demo database by the scripts in `../scripts/`.

Live suites are opt-in and need a sandbox server on a copy of the demo
database, its clock pinned into the demo week
(`CALENDROME_NOW=2026-10-16T12:45:00Z`). Port 3737 is always refused.

```sh
CALENDROME_LIVE_URL=http://127.0.0.1:<port> swift test                               # contract, read-only
CALENDROME_LIVE_URL=... CALENDROME_LIVE_WRITES=1 swift test                          # contract, with net-zero writes
CALENDROME_LIVE_URL=... CALENDROME_LIVE_SUITE=panels swift test                      # panel flows
CALENDROME_LIVE_URL=... CALENDROME_LIVE_SUITE=timeline swift test                    # timeline drags
```

One live suite runs per invocation: the contract suite asserts a quiet
server and the other two write while they read.
