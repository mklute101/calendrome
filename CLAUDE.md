# Calendrome

## Why this exists

Three principles:

**If it's not on the calendar, it's not real.** You can talk about
needing or wanting to do something, but until time is actually
allocated for it, it won't happen. Calendrome exists to make the gap
between "I should do this" and "this has 2 hours blocked on Tuesday"
as small as possible.

**Work expands to fill the time allotted.** Even when client work
drops, it still somehow takes all week — unless you budget
deliberately. Without explicit hour caps per project, low-priority
work absorbs every gap. Calendrome makes hour budgets visible so
you can see the drift and push back.

**Claiming and releasing time should be one sentence.** The thing
Reclaim gets wrong is making "Tuesday night I'm doing nothing"
into a settings exercise. In calendrome, that's one MCP call
(`block_time`) the planner skill makes from a single conversational
sentence. Same for "actually I'm free again" (`clear_availability`).
The friction-floor for adjusting your own schedule is a complete
sentence — never a click path.

## What we know

- Weekly hour budgets per project, YNAB-style: soft caps that warn
  loudly but never block. You decide what to do about overages.
- Tasks can be "fill the bucket" (30h total toward a certification)
  or recurring (20h/week for a client). The bucket is a **goal** —
  first-class, not a task convention: by-date ("10h before the
  event", the weekly ask re-paces as remaining ÷ weeks left) or
  weekly-refill ("3h of Spanish per week, forever"), done-ness is
  cumulative hours, and `min_chunk_minutes` keeps the planner from
  confetti-ing the bucket across tiny gaps.
- **Commitment taxonomy** (ratified 2026-10-06, #106): Task / Habit / Goal / Event
  are the four commitment types over the unified `time_entry`
  substrate, plus YNAB-for-time envelope budgeting — weekly
  assignments per envelope (`assign_hours`; NULL = snoozed) and
  zero-sum pulls (`pull_hours`, logged in `envelope_moves`). Spec:
  `docs/superpowers/specs/2026-07-17-commitment-taxonomy-design.md`
  (#106). Cut over 2026-10-16 (#173): assignments are the single
  source of budget truth; goal and habit time credits the goal or
  habit, not the project cap.
- The `/week` planner skill is the primary UX — collaborative weekly
  planning that pulls from Jira, Google Calendar, and calendrome.
- The GUI is an interactive weekly planner (React SPA, plus a native
  Mac app in `macos/`): drag placements to move/resize, drag task or
  goal rows from the panel to place them, click an empty slot to
  place from a picker, complete/snooze/confirm/skip inline. The
  timeline view is the default — compact is a read-only overview
  with no placement affordances (#138). Every GUI write goes through
  the same core functions as the MCP tools (`src/placement.ts`,
  `src/gui/mutations.ts`) — the two surfaces cannot drift. Claude
  conversations remain the planning brain; the GUI covers fast
  rearranging (#24, #86).
- Every project belongs to a **category** (`work`, `personal`, …).
  Categories own a default scheduling window — work is Mon-Fri 9-5,
  personal is evenings/weekends — shaping where the planner
  *suggests* hours land. **Windows are guidelines, not rules**: no
  placement is ever invalid for being outside one, and no `open_time`
  ceremony is needed first — scheduling outside the window *is* the
  override, and the hours self-supply (`scheduled_outside_minutes`
  in `get_supply`). Place it, mention the note in passing, move on.
  The GUI defaults to the work view so casual screen-shares never
  leak personal stuff.
- **Availability overrides** carve exceptions into those windows.
  `block_time` reserves a slot ("Tuesday night, nothing"); `open_time`
  announces an extra one ahead of time ("Saturday morning is fair
  game") so suggestions and supply see it — an announcement, never
  permission. Both exist because Reclaim makes this a chore and we
  don't want to.
- **Weeks follow the user's clock, not UTC** (#146, decided
  2026-10-06). Weekly accounting (budgets, goals, envelopes, supply)
  bounds the week in the envelope's category timezone. Range *reads*
  keep the UTC day-bucket convention (#92); only "which week does
  this hour credit" is local.
- **Corrections are one call, never a review gate** (#175, decided
  2026-10-06). A confirmed entry is editable in place
  (`update_time_entry`: minutes, start, task), audit-trailed, no
  unconfirm-then-edit ceremony. Same friction floor as `block_time`.
- **Tasks close themselves when the evidence is in** (#174, #183).
  Confirming a task's last placement completes it; a time-bound task
  (`completion_mode: on_block_end`) completes when its block ends.
  The morning brief lists what auto-closed so nothing vanishes.
- **Personal planner rules live in calendrome** (#182), not in
  dotfiles or agent memory: an instructions store the agent proposes
  to and the GUI approves, read by every planner skill at session
  start.
- **Spontaneity is one sentence, and the consequence is named**
  (#127, decided 2026-10-16). Taking work time for something
  personal is one pool of hours, not two buckets: `take_time`
  previews the tradeoff (make it up later, or the project runs
  short this week), the user picks, one more call commits. The tool
  never picks for you and never lets the cost happen silently.
- **Habits are full lifecycle citizens** (#138, #129, #131, decided
  2026-10-16): placeable, movable anywhere in their week, editable,
  retirable. Delete is only for habits with no history; anything
  with completed or confirmed time is retired, never erased.
- **Calendars for your AI** (#36, decided 2026-12-08): calendrome is
  a shared schedule between you and your AI agents. Agent tasks sit
  on the same timeline, kept apart from the human's hours. An agent
  task's placement is agent time (`source = 'agent_placement'`),
  never the human's hours; every reader of human time filters it with
  `humanTimeSql` (`src/time-entry-sources.ts`) (D1). The prototype's
  interim behaviour for D2-D15 is the decision: binary actor, task
  body in `notes`, nothing sums or budgets agent hours, exports and
  Harvest see human hours only, the GUI's agent lane is read-only.
  Full table in `docs/ai-track.md` §9.
- Integrations (Harvest, Google Calendar sync) are separate from core.

## What we're still figuring out

- **Auto-scheduling:** Narrowed (#127). Claude computes tradeoffs
  and proposes concrete slots; the user still makes every choice.
  Whether "just place this for me" with no confirmation step is
  ever wanted remains open.
- ~~**How much GUI?**~~ Resolved (#86, #24): MCP-only hit its
  ceiling at fast rescheduling — round-tripping every block move
  through a conversation was real friction. The GUI is now
  write-capable for scheduling actions; task *creation* and planning
  still happen in conversation.
- **Data store vs. orchestrator:** Right now calendrome never calls
  external services — the AI does that and pushes data in. But that
  line might move. If calendar sync should be automatic, calendrome
  needs to reach out on its own.
- **What is an AI tool?** Most tools assume a human clicking buttons.
  Calendrome is built for an AI to call via MCP. The implications of
  that are still unfolding — maybe we don't need a GUI at all, maybe
  we need a completely different kind of GUI.
## Architecture (current)

- **SQLite via better-sqlite3** — WAL mode, zero config
- **MCP stdio server** — low-level `Server` class with JSON schemas
- **GUI is a separate Express process** — reads same SQLite file,
  fresh DB connection per request for cross-process visibility
- **Native Mac app in `macos/`** — SwiftUI client of the GUI server
  over HTTP. It attaches to a running server, else starts one and
  leaves it running on quit: the server inside the bundle
  (`Contents/Resources/server/`, its own node, in a Release build or
  download) on the database chosen in the app (default
  `~/Library/Application Support/Calendrome/calendrome.db`), or a
  checkout's `dist/src/gui/server.js` when the developer override is
  set or the build carries no server. It never copies or migrates a
  database and only restarts a server it started. Connect Claude Code
  registers `<app support>/bin/calendrome-mcp`. Menu
  bar item, notifications, widgets, and a Claude Code terminal pane
  beside the week
- **Skills are the UX layer** — `/week`, `/calendrome`, `/focus`
- **Calendar events synced in** — planner skills fetch the whole
  visible week from the Google Calendar MCP and push it via
  `sync_calendar_events` with a `window` — upsert + prune of
  cancelled meetings, never touching confirmed/placed rows (#93)
- **Harvest push is bulk** — one MCP call loops internally

## Conventions

- Prefixes are uppercase (`ACME`, `GLBX`), map 1:1 to `project.id`
- Dates are ISO 8601, stored as TEXT in SQLite
- Time is minutes internally, decimal hours in exports (1.25h = 75 min)
- `time_entry` range reads normalize `from`/`to` through
  `src/day-range.ts`: inclusive UTC day buckets, never raw string
  compares against `DATE(start_at)` (#92)
- `time_entry` timestamps are stored canonical UTC
  (`YYYY-MM-DDTHH:MM:SSZ`): every write path funnels through
  `toCanonicalUtc` in `src/day-range.ts`, and `migrate()` normalizes
  legacy mixed-form rows (#95)
- Weekly accounting is category-local: budgets, goals, envelopes and
  supply bound a `week_start` Monday as `[Mon 00:00, next Mon 00:00)`
  in the envelope's category timezone via `weekRange(weekStart, tz)`
  in `src/day-range.ts`; a `UTC` category is the old UTC week (#146)
- A project's weekly cap is a standing `assignments` row
  (`envelope_type 'project'`, `week_start 'standing'`);
  `projects.weekly_budget_minutes` is gone from the schema (the
  project tools still accept/return it, backed by that row). Every
  envelope resolves through `resolveAssignment`: the week's row
  (NULL = snoozed), else standing, else none. Project activity
  excludes time an active goal/habit credits (`CREDITED_ELSEWHERE_SQL`).
  An old build fails against a migrated DB: restart every MCP server
  and the GUI after pulling (#173)
- Bookkeeping stamps (`created_at`, `updated_at`, `confirmed_at`,
  `synced_at`, `completed_at`) come from `now()` in `src/clock.ts` —
  never SQL-side `datetime('now')` — so simulated time is one env var:
  `CALENDROME_NOW` (fixed ISO timestamp, or `-3d`/`+2h`/`-90m` offset)
  shifts every server clock read (#149)
- Tests use in-memory SQLite (`freshDb()`) — isolated, no cleanup
- No PII in the repo — fictional names, `<FILL IN>` markers in skills
- **Everything reaches `main` through a GitHub PR.** Never merge a
  branch into local `main`, overnight/agent branches included: push
  the branch and open a PR against `origin/main`. To combine several
  branches, merge them into one integration branch and PR that. The
  plugin installs from GitHub, so work merged only locally never
  reaches the installed skills. Local `main` drifted 49 commits
  ahead of origin between 2026-10-27 and 2026-12-02 this way, and a
  planning session ran the stale 0.2.1 skills against the new server

## What Claude should know

- `npm test` runs vitest (270+ tests); `npm run test:e2e` runs the
  Playwright browser tests (build first)
- `npm run build` compiles TS, builds the GUI SPA (Vite), copies
  schema.sql + docs.html, regenerates docs.json
- `npm start` launches the MCP server, `npm run gui` the web app;
  `npm run dev` is Vite HMR against a running GUI server
- **Working on the GUI: run both, and use :5173.** `npm run gui`
  serves the API and the *built* bundle on :3737; `npm run dev`
  serves the SPA with HMR on :5173 and proxies `/api` to :3737.
  Edit against :5173 and changes are live with no rebuild step.
  Only server-side TS (`src/gui/server.ts`, `mutations.ts`) falls
  outside the watch — that still needs `npm run build`.
- **`dist/` is gitignored, so a branch switch never reverts a
  build.** `npm run gui` will happily serve another branch's CSS
  and JS long after `git checkout` reverted the source — the app
  looks wrong and `git status` looks clean, which reads as a bug
  in the code rather than a stale artifact. After any checkout
  that touches GUI source, either rebuild or work at :5173.
- `npm run mac:build` produces the native Mac app at
  `macos/build/Calendrome.app` (needs Xcode 27 and XcodeGen);
  `npm run mac:test` runs the Swift tests;
  `macos/scripts/package-release.sh` makes the downloadable zip
  (server and Node inside, ad-hoc signed, not notarized). See
  `macos/README.md`
- **The Mac app is a client of the GUI server, never of SQLite.**
  `macos/CalendromeKit` holds the Swift models, API client and all
  view logic ported from `src/gui/app/`; SwiftUI views are thin
  renderers over it. A change to a GUI route or to `types.ts` needs
  the matching change in `macos/CalendromeKit/Sources/CalendromeKit/`
  (Models, API) and refreshed fixtures (`macos/scripts/record-fixtures.sh`).
  Never launch the app against port 3737 in a test: use
  `macos/scripts/run-sandbox.sh`
- GUI write posture: binds 127.0.0.1, no CORS, non-local Origin
  writes rejected — see the `src/gui/server.ts` header
- Planner skill: `plugin/skills/week/SKILL.md` (the legacy
  `.claude/skills/week.md` template was retired — it fetched Mon–Fri
  only and never synced, a live wrong-cadence path, #133)
- When adding tools: update `src/mcp/tools/index.ts` + the surface
  check in `tests/mcp-tools.test.ts`
- Schema: `src/db/schema.sql` (idempotent `IF NOT EXISTS`)
- Commitments tools live in the `// -------- commitments (prototype)
  --------` section of `src/mcp/tools/index.ts`; envelope weeks are
  Monday ISO dates (`week_start`)
- **Keep the website in sync.** When changing how calendrome is
  installed, distributed, or invoked (MCP setup, plugin install,
  slash command names), update `website/index.html` (§install) and
  `website/docs.html` in the same change. The install section is
  the user's first impression — drift is costly. Treat it as part
  of the wrap-up checklist on any PR that touches install/skills.
