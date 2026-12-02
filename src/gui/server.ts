/**
 * GUI HTTP server — interactive weekly planner (#24, #86).
 *
 * Express app serving the SPA in `public/` plus `/api/*` JSON
 * endpoints: reads for the dashboard payloads, writes for the
 * interactive actions (drag-to-reschedule, place/complete/snooze,
 * confirm/skip/unplace). Every request opens a fresh SQLite
 * connection and closes it in `finally` — that keeps the GUI honest
 * about cross-process writes from the MCP server.
 *
 * Writes reuse the exact core functions behind the MCP tools (via
 * `src/placement.ts` and `./mutations.ts`) so the two surfaces can
 * never drift.
 *
 * Write posture: the server binds 127.0.0.1 only, never sends CORS
 * headers, and rejects any write whose Origin header is not a local
 * GUI origin (the served app, the Vite dev server, or the Tauri
 * shell). A browser tab on a hostile site therefore can't mutate
 * your schedule: cross-origin fetches to localhost require a CORS
 * preflight we never answer, and form posts carry a foreign Origin.
 */
// Must be the first import: the OTel bootstrap (inert unless
// CALENDROME_OTEL=1) has to evaluate before any instrumented module
// loads — express in particular (#162).
import '../observability/otel.js';
import { guiSpanMiddleware } from '../observability/spans.js';
import express from 'express';
import { readFileSync, statSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { openDatabase } from '../db/connection.js';
import { migrate } from '../db/migrate.js';
import { runHealthChecks } from '../health/checks.js';
import { listProjects } from '../projects.js';
import { listCategories } from '../categories.js';
import { listDueAgentTasks } from '../agent-tasks.js';
import { buildAgentRunsPayload, type AgentRunStatus } from '../agent-runs.js';
import { buildWeekPayload } from './week-data.js';
import { buildTasksPayload } from './tasks-data.js';
import { buildEnvelopesPayload, buildMovesPayload } from './budget-data.js';
import { computeWeekSupply } from '../supply.js';
import { buildWeekInsights } from '../insights.js';
import { buildWrapped, defaultWrappedYear } from '../wrapped.js';
import {
  GoogleCalendarClient,
  LocalCalendarClient,
  type CalendarClient,
} from '../calendar/index.js';
import {
  guiPlace,
  guiPlaceGoal,
  guiMove,
  guiConfirm,
  guiSkip,
  guiUnplace,
  guiComplete,
  reopenTask,
  guiSnooze,
  guiAssign,
  guiPull,
  guiHabitComplete,
  guiHabitSkip,
  guiHabitMove,
  guiPlaceHabit,
  guiUnplaceHabit,
  reopenHabitInstance,
  buildWeekPlanPayload,
  guiWeekMode,
  guiWeekLock,
  guiEnvelopeSnooze,
  guiEnvelopeUnsnooze,
  guiPlaceBlock,
} from './mutations.js';
import type { EnvelopeRef, EnvelopeType } from '../assignments.js';

const __dirname = dirname(fileURLToPath(import.meta.url));
// Absolute always: the server is spawned from three different cwds
// (Tauri shell, gui_start launcher, manual npm run gui), and a
// cwd-relative default silently opens/creates a different empty DB
// (#132). The compiled file lives at dist/src/gui, so ../../.. is the
// repo root.
const DB_PATH = resolve(
  process.env.CALENDROME_DB ?? join(__dirname, '..', '..', '..', 'calendrome.db'),
);
// CALENDROME_GUI_PORT is the specific override (for machines where
// something else also reads PORT); bare PORT is what the sandbox
// skill documents and what people reach for first (#75).
const PORT = Number(
  process.env.CALENDROME_GUI_PORT ?? process.env.PORT ?? 3737,
);

export function createApp(
  dbPath: string,
  calendar: CalendarClient,
): express.Express {
  // Open a fresh connection per request so cross-process writes
  // (from the MCP server) are always visible.
  function getDb() {
    return openDatabase(dbPath);
  }

  const app = express();
  // No ETag on API responses: a webview revalidating against a weak
  // ETag is one more way to see stale data (#132).
  app.set('etag', false);
  app.use(express.json());
  app.use(express.static(join(__dirname, 'public'), { extensions: ['html'] }));

  // The SPA uses hash routing; the old standalone /tasks page is now
  // the #/tasks route. Keep the old URL working.
  app.get('/tasks', (_req, res) => res.redirect('/#/tasks'));

  // Wide-span enrichment (#163): stamp domain attributes (db_path,
  // tz) on the active request span created by http/express
  // auto-instrumentation under CALENDROME_OTEL=1. Deeper attributes
  // (entity identity, rows written, the local/UTC day pair) land on
  // the same span from the core write paths via `recordEntityWrite`.
  // No-op with the flag off: there is no active span to annotate.
  app.use('/api', guiSpanMiddleware(resolve(dbPath)));

  // Origin guard for writes (see header). GET stays unguarded — the
  // payloads are already readable by any local process via the DB.
  app.use('/api', (req, res, next) => {
    // Freshness data must never come from an HTTP cache (#132).
    res.set('Cache-Control', 'no-store');
    if (req.method === 'GET') return next();
    const origin = req.headers.origin;
    if (origin && !isLocalGuiOrigin(origin)) {
      res.status(403).json({ error: `cross-origin write rejected: ${origin}` });
      return;
    }
    next();
  });

  /** Shared write-route wrapper: JSON result, `{error}` on throw. */
  async function mutate(
    res: express.Response,
    fn: () => unknown | Promise<unknown>,
  ): Promise<void> {
    try {
      res.json(await fn());
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      res.status(/not found/i.test(msg) ? 404 : 409).json({ error: msg });
    }
  }

  const idParam = (req: express.Request): number => {
    const id = Number(req.params.id);
    if (!Number.isInteger(id)) throw new Error(`invalid id: ${req.params.id}`);
    return id;
  };

  /**
   * Change stamp for client freshness polling (#132). Derived from
   * the mtimes of the DB file and its WAL sidecar — any committed
   * write (WAL append or checkpoint) changes the stamp, pure reads
   * don't, and no SQLite connection is opened (PRAGMA data_version is
   * per-connection, meaningless under open-per-request; a long-lived
   * watch connection would re-open #90). The response names the
   * absolute DB path so "which DB is this server serving?" is one
   * curl away.
   */
  app.get('/api/version', (_req, res) => {
    const stamp = ['', '-wal']
      .map((suffix) => {
        try {
          return statSync(dbPath + suffix).mtimeMs;
        } catch {
          return 0;
        }
      })
      .join('-');
    res.json({ db: resolve(dbPath), stamp });
  });

  /**
   * Run the invariant health checks (#164) over the served database.
   * Identical structure to the `check_health` MCP tool:
   * `{ok, failing, db, checks: [{name, ok, detail}]}` — `ok: false`
   * plus a non-zero `failing` count make trouble obvious in the
   * shape. `db` is this process's resolved database path (same idea
   * as `/api/version`); diffing it against the MCP surface's answer
   * catches the two processes serving different files.
   */
  app.get('/api/health', (_req, res) => {
    const db = getDb();
    try {
      res.json(runHealthChecks(db));
    } finally {
      db.close();
    }
  });

  /**
   * List active projects with budgets and Harvest mappings.
   * Source for the budget cards on the dashboard.
   */
  app.get('/api/projects', (_req, res) => {
    const db = getDb();
    try {
      res.json(listProjects(db, { active: true }));
    } finally {
      db.close();
    }
  });

  /**
   * List categories (work, personal, …). Source for the Work/All toggle
   * in the dashboard header — the client builds a project→category map
   * from `/api/projects` and filters everything client-side.
   */
  app.get('/api/categories', (_req, res) => {
    const db = getDb();
    try {
      res.json(listCategories(db));
    } finally {
      db.close();
    }
  });

  /**
   * Return everything needed to render one week of the dashboard:
   * tasks, materialized habit instances, placements, time logs,
   * project budgets, synced calendar events, and availability
   * overrides. `start` is YYYY-MM-DD; the range covers seven days.
   * Assembly lives in `week-data.ts` so the payload contract is
   * unit-testable without the server.
   */
  app.get('/api/week', (req, res) => {
    const start = String(req.query.start ?? '');
    if (!/^\d{4}-\d{2}-\d{2}$/.test(start)) {
      res.status(400).json({ error: 'start param required (YYYY-MM-DD)' });
      return;
    }

    const db = getDb();
    try {
      res.json(buildWeekPayload(db, start));
    } finally {
      db.close();
    }
  });

  /**
   * List every pending/unfinished task (NEW, IN_PROGRESS, SCHEDULED),
   * ordered by priority then due date. Source for the tasks panel and
   * the full-page `#/tasks` view (#85). Assembly lives in `tasks-data.ts`
   * so the payload contract is unit-testable without the server.
   */
  app.get('/api/tasks', (_req, res) => {
    const db = getDb();
    try {
      res.json(buildTasksPayload(db));
    } finally {
      db.close();
    }
  });

  /**
   * Place a task on the calendar: creates the calendar event and the
   * paired UNCONFIRMED placement time_entry (same path as the
   * `place_task` MCP tool). Body: `{task_id, start, end?}` — `end`
   * defaults to `start + task.duration_minutes`.
   */
  app.post('/api/placements', (req, res) => {
    const { task_id, start, end } = req.body ?? {};
    if (typeof task_id !== 'number' || typeof start !== 'string') {
      res.status(400).json({ error: 'body requires task_id (number) and start (string)' });
      return;
    }
    const db = getDb();
    mutate(res, () => guiPlace(db, calendar, { task_id, start, end })).finally(
      () => db.close(),
    );
  });

  /**
   * Place a block against a goal's bucket (same path as the
   * `place_goal_block` MCP tool — no calendar event). Body:
   * `{goal_id, start, duration_minutes?, end?}` — one of
   * `duration_minutes` / `end` is required.
   */
  app.post('/api/goal-blocks', (req, res) => {
    const { goal_id, start, duration_minutes, end } = req.body ?? {};
    if (
      typeof goal_id !== 'number' ||
      typeof start !== 'string' ||
      (typeof end !== 'string' && typeof duration_minutes !== 'number')
    ) {
      res.status(400).json({
        error:
          'body requires goal_id (number), start (string), and duration_minutes (number) or end (string)',
      });
      return;
    }
    const db = getDb();
    mutate(res, () => guiPlaceGoal(db, { goal_id, start, duration_minutes, end })).finally(
      () => db.close(),
    );
  });

  /**
   * Move or resize a placement (drag-to-reschedule). Body:
   * `{start, end?}` — omitting `end` preserves the duration; setting
   * it resizes. Guards mirror `move_placement`: CONFIRMED, gcal-sync,
   * and manual entries refuse with 409.
   */
  app.post('/api/placements/:id/move', (req, res) => {
    const { start, end } = req.body ?? {};
    if (typeof start !== 'string') {
      res.status(400).json({ error: 'body requires start (string)' });
      return;
    }
    const db = getDb();
    mutate(res, () => guiMove(db, idParam(req), { start, end })).finally(() =>
      db.close(),
    );
  });

  /**
   * Confirm an UNCONFIRMED placement actually happened (same as the
   * `confirm_placement` MCP tool). Body: `{actual_minutes?, notes?}`.
   * Idempotent on already-CONFIRMED entries.
   */
  app.post('/api/placements/:id/confirm', (req, res) => {
    const { actual_minutes, notes } = req.body ?? {};
    const db = getDb();
    mutate(res, () => guiConfirm(db, idParam(req), { actual_minutes, notes })).finally(
      () => db.close(),
    );
  });

  /**
   * Skip an UNCONFIRMED placement — the slot didn't happen. Deletes
   * the row (same as `skip_placement`) and returns the deleted span
   * so the client's undo can re-place the task.
   */
  app.post('/api/placements/:id/skip', (req, res) => {
    const db = getDb();
    mutate(res, () => guiSkip(db, idParam(req))).finally(() => db.close());
  });

  /**
   * Unplace a task: removes its calendar event + paired UNCONFIRMED
   * placement and resets SCHEDULED → NEW (same as `unplace_task`).
   * Returns the removed span (`was`) for undo.
   */
  app.post('/api/tasks/:id/unplace', (req, res) => {
    const db = getDb();
    mutate(res, () => guiUnplace(db, calendar, idParam(req))).finally(() =>
      db.close(),
    );
  });

  /** Mark a task COMPLETE (same as the `complete_task` MCP tool). */
  app.post('/api/tasks/:id/complete', (req, res) => {
    const db = getDb();
    mutate(res, () => guiComplete(db, calendar, idParam(req))).finally(() =>
      db.close(),
    );
  });

  /**
   * Reopen a COMPLETE task — the undo path for an accidental
   * complete. Body: `{status: 'NEW'|'SCHEDULED'|'IN_PROGRESS'}`.
   * Documented deviation from ALLOWED_TRANSITIONS (which only allows
   * COMPLETE → ARCHIVED); refuses tasks that aren't COMPLETE.
   */
  app.post('/api/tasks/:id/reopen', (req, res) => {
    const { status } = req.body ?? {};
    if (!['NEW', 'SCHEDULED', 'IN_PROGRESS'].includes(status)) {
      res.status(400).json({ error: 'body requires status: NEW|SCHEDULED|IN_PROGRESS' });
      return;
    }
    const db = getDb();
    mutate(res, () => reopenTask(db, idParam(req), status)).finally(() =>
      db.close(),
    );
  });

  /**
   * Snooze a task until a date (or clear the snooze with null). Body:
   * `{until: string | null}` — presets like "+1 day" are client-side
   * sugar that compute the ISO date.
   */
  app.post('/api/tasks/:id/snooze', (req, res) => {
    const body = req.body ?? {};
    if (!('until' in body) || (body.until !== null && typeof body.until !== 'string')) {
      res.status(400).json({ error: 'body requires until (string | null)' });
      return;
    }
    const db = getDb();
    mutate(res, () => guiSnooze(db, idParam(req), body.until)).finally(() =>
      db.close(),
    );
  });

  /**
   * Mark a habit instance done (#118): status → COMPLETE, paired
   * time_entry confirmed. 404 unknown id, 409 non-PLANNED.
   */
  app.post('/api/habit-instances/:id/complete', (req, res) => {
    const db = getDb();
    mutate(res, () => guiHabitComplete(db, idParam(req))).finally(() =>
      db.close(),
    );
  });

  /**
   * Skip a habit instance (#118): status → SKIPPED, paired entry
   * deleted. The miss stays counted in the weekly meter. Undo via
   * `/reopen`. 404 unknown id, 409 non-PLANNED.
   */
  app.post('/api/habit-instances/:id/skip', (req, res) => {
    const db = getDb();
    mutate(res, () => guiHabitSkip(db, idParam(req))).finally(() => db.close());
  });

  /**
   * Place one habit instance (#138), same path as the
   * `place_habit_instance` MCP tool. Body: `{habit_id, start}`. 409
   * when the week already meets the habit's target or the slot is
   * taken.
   */
  app.post('/api/habit-instances', (req, res) => {
    const { habit_id, start } = req.body ?? {};
    if (typeof habit_id !== 'number' || typeof start !== 'string') {
      res.status(400).json({ error: 'body requires habit_id (number) and start (string)' });
      return;
    }
    const db = getDb();
    mutate(res, () => guiPlaceHabit(db, { habit_id, start })).finally(() => db.close());
  });

  /**
   * Undo a habit placement (#138): deletes a PLANNED, hand-placed
   * instance and its entry. 409 for a generated or non-PLANNED one.
   */
  app.post('/api/habit-instances/:id/unplace', (req, res) => {
    const db = getDb();
    mutate(res, () => guiUnplaceHabit(db, idParam(req))).finally(() => db.close());
  });

  /**
   * Move a habit instance anywhere in its local week (#129). Body:
   * `{start, end?}`. Leaving the week is a skip, not a move, and 409s
   * here.
   */
  app.post('/api/habit-instances/:id/move', (req, res) => {
    const { start, end } = req.body ?? {};
    if (typeof start !== 'string') {
      res.status(400).json({ error: 'body requires start (string)' });
      return;
    }
    const db = getDb();
    mutate(res, () => guiHabitMove(db, idParam(req), { start, end })).finally(
      () => db.close(),
    );
  });

  /**
   * Reopen a COMPLETE/SKIPPED habit instance back to PLANNED — the
   * undo path for the ✓/✕ toasts (#118). Documented GUI-only
   * deviation, like `/api/tasks/:id/reopen`.
   */
  app.post('/api/habit-instances/:id/reopen', (req, res) => {
    const db = getDb();
    mutate(res, () => reopenHabitInstance(db, idParam(req))).finally(() =>
      db.close(),
    );
  });

  // Budget view (#106 M2) — shared query/body parsing helpers.
  const ENVELOPE_TYPES: EnvelopeType[] = ['project', 'goal', 'habit'];
  /** `?week=` must be a Monday ISO date; returns null after sending 400. */
  const weekParam = (req: express.Request, res: express.Response): string | null => {
    const week = String(req.query.week ?? '');
    if (!/^\d{4}-\d{2}-\d{2}$/.test(week)) {
      res.status(400).json({ error: 'week param required (YYYY-MM-DD, a Monday)' });
      return null;
    }
    return week;
  };
  /** Parse an optional `{type, id}` envelope ref; throws on bad shape. */
  const envelopeRef = (v: unknown, label: string): EnvelopeRef | null => {
    if (v === undefined || v === null) return null;
    const ref = v as { type?: unknown; id?: unknown };
    if (
      typeof ref !== 'object' ||
      !ENVELOPE_TYPES.includes(ref.type as EnvelopeType) ||
      (typeof ref.id !== 'string' && typeof ref.id !== 'number')
    ) {
      throw new Error(`${label} must be {type: project|goal|habit, id}`);
    }
    return { type: ref.type as EnvelopeType, id: String(ref.id) };
  };

  /**
   * Envelope rows for a week — the budget view's read (#106 M2).
   * `?week=` is a Monday ISO date. Each row is a `getEnvelopes` row
   * (assigned / activity / available / funding / status_line) plus
   * the owning `project_id` so the client can group by category →
   * project. 400 on a missing or non-Monday week.
   */
  app.get('/api/envelopes', (req, res) => {
    const week = weekParam(req, res);
    if (!week) return;
    const db = getDb();
    try {
      res.json(buildEnvelopesPayload(db, week));
    } catch (err) {
      res.status(400).json({ error: err instanceof Error ? err.message : String(err) });
    } finally {
      db.close();
    }
  });

  /**
   * Recent Moves for a week, newest first — the pull audit trail the
   * budget view renders (and undoes via reverse pulls). `?week=` is a
   * Monday ISO date.
   */
  app.get('/api/moves', (req, res) => {
    const week = weekParam(req, res);
    if (!week) return;
    const db = getDb();
    try {
      res.json(buildMovesPayload(db, week));
    } catch (err) {
      res.status(400).json({ error: err instanceof Error ? err.message : String(err) });
    } finally {
      db.close();
    }
  });

  /**
   * The week's hour supply (#106 M4) — category windows − events −
   * blocks + opens, plus assigned and To-Be-Assigned totals for the
   * budget-view header. Negative to_be_assigned = overcommitted.
   * `?week=` is a Monday ISO date.
   */
  app.get('/api/supply', (req, res) => {
    const week = weekParam(req, res);
    if (!week) return;
    const db = getDb();
    try {
      res.json(computeWeekSupply(db, week));
    } catch (err) {
      res.status(400).json({ error: err instanceof Error ? err.message : String(err) });
    } finally {
      db.close();
    }
  });

  /**
   * Week insights for `#/insights` (read-only): this week's envelopes
   * and supply, goal progress + pace, habit meters + streaks, a trend
   * over recent weeks and the rest-of-week look-ahead (per-day open
   * capacity vs planned blocks, review backlog, due-but-unplaced tasks,
   * uncovered asks, at-risk summary). Same builder as the
   * `get_week_insights` MCP tool — see `src/insights.ts` for the
   * shape. `?week=` Monday, `?weeks=` history length (default 6).
   */
  app.get('/api/insights', (req, res) => {
    const week = weekParam(req, res);
    if (!week) return;
    const weeks = req.query.weeks === undefined ? undefined : Number(req.query.weeks);
    if (weeks !== undefined && !Number.isInteger(weeks)) {
      res.status(400).json({ error: 'weeks must be an integer' });
      return;
    }
    const db = getDb();
    try {
      res.json(buildWeekInsights(db, week, { weeks }));
    } catch (err) {
      res.status(400).json({ error: err instanceof Error ? err.message : String(err) });
    } finally {
      db.close();
    }
  });

  /**
   * Calendrome Wrapped for `#/wrapped` (read-only): one calendar year
   * as a deck of review cards. Same builder as the `get_wrapped` MCP
   * tool — see `src/wrapped.ts` for the shape and the per-card skip
   * rules. `?year=` (default: current local year), `?category=`
   * limits projects to one category.
   */
  app.get('/api/wrapped', (req, res) => {
    const db = getDb();
    try {
      let year: number;
      if (req.query.year === undefined || req.query.year === '') {
        year = defaultWrappedYear(db);
      } else {
        year = Number(req.query.year);
        if (!Number.isInteger(year)) {
          res.status(400).json({ error: 'year must be an integer' });
          return;
        }
      }
      const category = typeof req.query.category === 'string' && req.query.category !== '' ? req.query.category : null;
      res.json(buildWrapped(db, year, { category_id: category }));
    } catch (err) {
      res.status(400).json({ error: err instanceof Error ? err.message : String(err) });
    } finally {
      db.close();
    }
  });

  /**
   * Set an envelope's weekly assignment (inline-assign in the budget
   * view; same core as the `assign_hours` MCP tool). Body:
   * `{envelope_type, envelope_id, week, minutes, note?}` —
   * `minutes: null` snoozes the envelope for the week. The GUI API
   * says `week` everywhere, GETs and POSTs alike (#120); the core
   * (and the MCP surface) keeps `week_start`.
   */
  app.post('/api/assign', (req, res) => {
    const { envelope_type, envelope_id, week, minutes, note } = req.body ?? {};
    if (
      !ENVELOPE_TYPES.includes(envelope_type) ||
      (typeof envelope_id !== 'string' && typeof envelope_id !== 'number') ||
      typeof week !== 'string' ||
      (minutes !== null && typeof minutes !== 'number')
    ) {
      res.status(400).json({
        error:
          'body requires envelope_type (project|goal|habit), envelope_id, week (string), minutes (number | null)',
      });
      return;
    }
    const db = getDb();
    mutate(res, () =>
      guiAssign(db, {
        envelope_type,
        envelope_id: String(envelope_id),
        week_start: week,
        minutes,
        note,
      }),
    ).finally(() => db.close());
  });

  /**
   * Move minutes between two envelopes in a week — the YNAB pull
   * (click-to-pull in the budget view; same core as the `pull_hours`
   * MCP tool). Body: `{week, from?, to?, minutes, note?}` with
   * `from`/`to` as `{type, id}`; omit `from` to fund from unassigned
   * supply, omit `to` to release back to it. Undo is the reverse pull
   * — the client swaps from/to, no dedicated endpoint.
   */
  app.post('/api/pull', (req, res) => {
    const { week, from, to, minutes, note } = req.body ?? {};
    let refs: { from: EnvelopeRef | null; to: EnvelopeRef | null };
    try {
      refs = { from: envelopeRef(from, 'from'), to: envelopeRef(to, 'to') };
    } catch (err) {
      res.status(400).json({ error: err instanceof Error ? err.message : String(err) });
      return;
    }
    if (typeof week !== 'string' || typeof minutes !== 'number') {
      res.status(400).json({
        error: 'body requires week (string) and minutes (number)',
      });
      return;
    }
    const db = getDb();
    mutate(res, () =>
      guiPull(db, { week_start: week, from: refs.from, to: refs.to, minutes, note }),
    ).finally(() => db.close());
  });

  // ---- Unified envelope controls (docs/unified-envelope.md) ----

  /** `{envelope_type, envelope_id, week}` from a write body, or null after a 400. */
  const envelopeWeekBody = (
    req: express.Request,
    res: express.Response,
  ): { envelope_type: EnvelopeType; envelope_id: string; week_start: string } | null => {
    const { envelope_type, envelope_id, week } = req.body ?? {};
    if (
      !ENVELOPE_TYPES.includes(envelope_type) ||
      (typeof envelope_id !== 'string' && typeof envelope_id !== 'number') ||
      typeof week !== 'string'
    ) {
      res.status(400).json({
        error: 'body requires envelope_type (project|goal|habit), envelope_id, week (string)',
      });
      return null;
    }
    return { envelope_type, envelope_id: String(envelope_id), week_start: week };
  };

  /**
   * The week's plan: mode, lock state and the kept-week summary ("set
   * out to do X, did Y" per envelope). Same reads as `get_week_summary`.
   * `?week=` is a Monday ISO date. `finished` is true once the week is
   * over, when the mode switch and snooze refuse.
   */
  app.get('/api/week-plan', (req, res) => {
    const week = weekParam(req, res);
    if (!week) return;
    const db = getDb();
    try {
      res.json(buildWeekPlanPayload(db, week));
    } catch (err) {
      res.status(400).json({ error: err instanceof Error ? err.message : String(err) });
    } finally {
      db.close();
    }
  });

  /**
   * Apply a week mode (same core as the `set_week_mode` MCP tool).
   * Body: `{week, mode, confirm_ceilings?, override_manual?}`. Floors
   * are scaled; a ceiling the mode would scale is returned under
   * `needs_confirmation` and left at its standing target until a
   * second call names it in `confirm_ceilings`. 409 on a finished week.
   */
  app.post('/api/week-mode', (req, res) => {
    const { week, mode, confirm_ceilings, override_manual } = req.body ?? {};
    if (
      typeof week !== 'string' ||
      typeof mode !== 'string' ||
      (confirm_ceilings !== undefined &&
        !(Array.isArray(confirm_ceilings) && confirm_ceilings.every((c) => typeof c === 'string'))) ||
      (override_manual !== undefined && typeof override_manual !== 'boolean')
    ) {
      res.status(400).json({
        error:
          'body requires week (string) and mode (light|perfect|normal|ambitious); confirm_ceilings is a string array',
      });
      return;
    }
    const db = getDb();
    mutate(res, () =>
      guiWeekMode(db, {
        week_start: week,
        mode: mode as Parameters<typeof guiWeekMode>[1]['mode'],
        confirm_ceilings,
        override_manual,
      }),
    ).finally(() => db.close());
  });

  /**
   * Lock the week's intent (same core as `lock_week_intent`). Body:
   * `{week}`. Idempotent: an already-locked week returns
   * `already_locked: true` and changes nothing. 409 on a finished week.
   */
  app.post('/api/week-lock', (req, res) => {
    const { week } = req.body ?? {};
    if (typeof week !== 'string') {
      res.status(400).json({ error: 'body requires week (string)' });
      return;
    }
    const db = getDb();
    mutate(res, () => guiWeekLock(db, week)).finally(() => db.close());
  });

  /**
   * Snooze one envelope or activity for one week (same core as
   * `snooze_envelope`): it asks zero and is not counted as missed.
   * Body: `{envelope_type, envelope_id, week}`.
   */
  app.post('/api/envelope-snooze', (req, res) => {
    const body = envelopeWeekBody(req, res);
    if (!body) return;
    const db = getDb();
    mutate(res, () => guiEnvelopeSnooze(db, body)).finally(() => db.close());
  });

  /**
   * Undo a snooze (same core as `unsnooze_envelope`); the row the
   * snooze replaced comes back. Body: `{envelope_type, envelope_id, week}`.
   */
  app.post('/api/envelope-unsnooze', (req, res) => {
    const body = envelopeWeekBody(req, res);
    if (!body) return;
    const db = getDb();
    mutate(res, () => guiEnvelopeUnsnooze(db, body)).finally(() => db.close());
  });

  /**
   * Place a task-less block against a project or goal (same core as
   * the `place_block` MCP tool; no calendar event). Body:
   * `{envelope_type, envelope_id, start, duration_minutes?, end?}`;
   * one of `duration_minutes` / `end` is required. A habit is refused:
   * its instances go through `/api/habit-instances`.
   */
  app.post('/api/blocks', (req, res) => {
    const { envelope_type, envelope_id, start, duration_minutes, end } = req.body ?? {};
    if (
      !ENVELOPE_TYPES.includes(envelope_type) ||
      (typeof envelope_id !== 'string' && typeof envelope_id !== 'number') ||
      typeof start !== 'string' ||
      (typeof end !== 'string' && typeof duration_minutes !== 'number')
    ) {
      res.status(400).json({
        error:
          'body requires envelope_type (project|goal), envelope_id, start (string), and duration_minutes (number) or end (string)',
      });
      return;
    }
    const db = getDb();
    mutate(res, () =>
      guiPlaceBlock(db, {
        envelope_type,
        envelope_id: String(envelope_id),
        start,
        duration_minutes,
        end,
      }),
    ).finally(() => db.close());
  });

  /**
   * Due agent tasks (#36, #43 prototype) — the same read as the
   * `list_due_agent_tasks` MCP tool. `?until=` / `?since=` ISO bounds
   * on the placement start; `until` defaults to now.
   */
  app.get('/api/agent-tasks', (req, res) => {
    const since = req.query.since === undefined ? undefined : String(req.query.since);
    const until = req.query.until === undefined ? undefined : String(req.query.until);
    const db = getDb();
    try {
      res.json({ tasks: listDueAgentTasks(db, { since, until }) });
    } catch (err) {
      res.status(400).json({ error: err instanceof Error ? err.message : String(err) });
    } finally {
      db.close();
    }
  });

  /**
   * Agent runs (#36, #43 prototype; docs/ai-track.md) — the same read
   * as the `list_agent_runs` MCP tool plus `counts` for a panel badge.
   * `?review_open=1` narrows to finished runs the human still has to
   * look at; `?task_id=`, `?status=`, `?limit=` as on the tool.
   */
  app.get('/api/agent-runs', (req, res) => {
    const q = req.query;
    const opts = {
      task_id: q.task_id === undefined ? undefined : Number(q.task_id),
      status: q.status === undefined ? undefined : (String(q.status) as AgentRunStatus),
      review_open:
        q.review_open === undefined ? undefined : ['1', 'true'].includes(String(q.review_open)),
      limit: q.limit === undefined ? undefined : Number(q.limit),
    };
    const db = getDb();
    try {
      res.json(buildAgentRunsPayload(db, opts));
    } catch (err) {
      res.status(400).json({ error: err instanceof Error ? err.message : String(err) });
    } finally {
      db.close();
    }
  });

  /**
   * Serve the inline-comment-derived documentation bundle that powers
   * the `/docs` page. Generated at build time by `scripts/extract-docs.mjs`.
   */
  app.get('/api/docs', (_req, res) => {
    const docsPath = join(__dirname, 'public', 'docs.json');
    try {
      const text = readFileSync(docsPath, 'utf8');
      res.type('application/json').send(text);
    } catch {
      res.status(503).json({
        error:
          'docs not yet generated — run `npm run build` to produce docs.json',
      });
    }
  });

  return app;
}

function isLocalGuiOrigin(origin: string): boolean {
  if (origin === 'tauri://localhost' || origin === 'http://tauri.localhost') {
    return true;
  }
  try {
    const u = new URL(origin);
    return (
      (u.protocol === 'http:' || u.protocol === 'https:') &&
      (u.hostname === 'localhost' || u.hostname === '127.0.0.1')
    );
  } catch {
    return false;
  }
}

// Entry point: only migrate + listen when run directly
// (`node dist/src/gui/server.js`), not when imported by tests.
if (import.meta.url === pathToFileURL(process.argv[1] ?? '').href) {
  const initDb = openDatabase(DB_PATH);
  migrate(initDb);
  initDb.close();

  const calendar: CalendarClient =
    process.env.CALENDROME_CALENDAR === 'google'
      ? new GoogleCalendarClient()
      : new LocalCalendarClient();

  createApp(DB_PATH, calendar).listen(PORT, '127.0.0.1', () => {
    console.log(`Calendrome GUI → http://localhost:${PORT}`);
    console.log(`Database: ${DB_PATH}`);
  });
}
