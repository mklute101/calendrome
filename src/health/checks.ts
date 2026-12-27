/**
 * Invariant health checks (#164).
 *
 * Tracing shows what happened; these assertions say whether the
 * database is in a bad state *right now*. Each check is one cheap SQL
 * query against the existing schema — no new tables — and each guards
 * a failure mode this project has actually shipped:
 *
 * - `time_entry_canonical_utc`: rows must store the canonical UTC
 *   form (`YYYY-MM-DDTHH:MM:SSZ`). An offset-stamped or fractional
 *   timestamp makes `DATE(start_at)` day bucketing disagree with the
 *   literal local day in the string (#92, #95).
 * - `habit_timezone_not_utc`: an active habit with `timezone = 'UTC'`
 *   is almost always the schema default leaking through — instances
 *   land at the wrong local hour every week.
 * - `task_due_not_placement_written`: `place_task` once wrote the
 *   placement start into `task.due` (#79). A timestamp-form due that
 *   exactly equals one of the task's placement starts is that stale
 *   artifact, not a deliberate deadline.
 * - `placement_backing_commitment`: a `source = 'placement'` entry
 *   must point at an existing task, goal or project. A project with
 *   neither task nor goal is a deliberate `place_block` hold; a row
 *   with no link, or a link to a deleted row, is an orphan.
 * - `calendar_event_id_unique`: `sync_calendar_events` upserts by
 *   `external_id` and relies on the partial unique index; duplicate
 *   ids (legacy DBs predating the index, hand edits) double-count
 *   meetings and break the upsert.
 * - `week_bucket_agreement`: weekly accounting follows the category
 *   timezone (#146). Budgets bucket a CONFIRMED entry by its
 *   project's category; envelopes bucket a goal entry by the goal's
 *   project category and a habit entry by the habit's own timezone.
 *   When those clocks differ, a Sunday-evening entry can land in one
 *   week for budgets and the next for envelopes. A stored timezone
 *   `Intl` rejects is reported by this check, not thrown; entries
 *   with no project are skipped (budgets never count them).
 *
 * The sixth concern from the issue — GUI and MCP serving different
 * database files — cannot be asserted from inside one process, so the
 * report carries this process's resolved `db` path (same idea as
 * `GET /api/version`) and the caller diffs the two surfaces' answers.
 *
 * Exposed identically by `GET /api/health` and the `check_health` MCP
 * tool; failures surface in the shape (`ok` flag + `failing` count),
 * not in prose.
 */
import { resolve } from 'node:path';
import { assertValidTimezone, currentWeekMonday } from '../day-range.js';
import type { DB } from '../db/connection.js';
import { TASK_PLACEMENT_SOURCES_SQL } from '../time-entry-sources.js';

export interface HealthCheck {
  name: string;
  ok: boolean;
  detail: string;
}

export interface HealthReport {
  /** True only when every check passed. */
  ok: boolean;
  /** Number of failing checks — zero on a healthy database. */
  failing: number;
  /** This process's resolved database path; diff across surfaces. */
  db: string;
  checks: HealthCheck[];
}

/** Format a failing-row id list, capped so detail stays readable. */
function sample(ids: Array<number | string>): string {
  const shown = ids.slice(0, 10).join(', ');
  return ids.length > 10 ? `${shown}, +${ids.length - 10} more` : shown;
}

/**
 * SQL GLOB translation of `CANONICAL_UTC` in `src/day-range.ts` — the
 * single source of truth for the stored timestamp form. A regex cannot
 * run inside a SQLite WHERE clause, so the pattern is restated as a
 * GLOB; `tests/health.test.ts` asserts the two stay in agreement, so a
 * change to the canonical form cannot silently drift past this check.
 * Exported for that guard test only.
 */
export const CANONICAL_GLOB =
  '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z';

/**
 * Every `time_entry` timestamp must be stored in the canonical UTC
 * form. Offset-stamped rows bucket under a different UTC day than the
 * local day literally written in the string (#92, #95).
 */
export function checkTimeEntryCanonicalUtc(db: DB): HealthCheck {
  const rows = db
    .prepare(
      `SELECT id FROM time_entry
       WHERE start_at NOT GLOB ? OR end_at NOT GLOB ?
       ORDER BY id`,
    )
    .all(CANONICAL_GLOB, CANONICAL_GLOB) as Array<{ id: number }>;
  return {
    name: 'time_entry_canonical_utc',
    ok: rows.length === 0,
    detail:
      rows.length === 0
        ? 'all time_entry timestamps are canonical UTC (YYYY-MM-DDTHH:MM:SSZ)'
        : `${rows.length} time_entry row(s) with non-canonical timestamps ` +
          `(UTC day bucket disagrees with the written local day): ` +
          `id ${sample(rows.map((r) => r.id))}`,
  };
}

/**
 * Active habits must carry a real IANA timezone. `'UTC'` is the schema
 * default leaking through — instances land at the wrong local hour.
 */
export function checkHabitTimezoneNotUtc(db: DB): HealthCheck {
  const rows = db
    .prepare(
      `SELECT id FROM habits WHERE active = 1 AND timezone = 'UTC' ORDER BY id`,
    )
    .all() as Array<{ id: number }>;
  return {
    name: 'habit_timezone_not_utc',
    ok: rows.length === 0,
    detail:
      rows.length === 0
        ? 'no active habits stored with the default UTC timezone'
        : `${rows.length} active habit(s) stored with timezone 'UTC' ` +
          `(instances land at the wrong local hour): ` +
          `id ${sample(rows.map((r) => r.id))}`,
  };
}

/**
 * A timestamp-form `task.due` equal to one of the task's placement
 * starts is the pre-#79 artifact of `place_task` writing `due`, not a
 * deliberate deadline. Deliberate dues are plain dates (no 'T'), so
 * those are never flagged. `strftime` normalizes offset-stamped dues
 * to the canonical UTC form the placement rows store.
 */
export function checkTaskDueNotPlacementWritten(db: DB): HealthCheck {
  const rows = db
    .prepare(
      `SELECT DISTINCT t.id FROM tasks t
       JOIN time_entry te ON te.task_id = t.id AND te.source IN ${TASK_PLACEMENT_SOURCES_SQL}
       WHERE t.due IS NOT NULL
         AND instr(t.due, 'T') > 0
         AND strftime('%Y-%m-%dT%H:%M:%SZ', t.due) = te.start_at
       ORDER BY t.id`,
    )
    .all() as Array<{ id: number }>;
  return {
    name: 'task_due_not_placement_written',
    ok: rows.length === 0,
    detail:
      rows.length === 0
        ? 'no task dues matching a placement start (stale place_task writes)'
        : `${rows.length} task(s) whose due equals a placement start ` +
          `(stale pre-#79 write, clear with update_task {due: null}): ` +
          `id ${sample(rows.map((r) => r.id))}`,
  };
}

/**
 * Every `source = 'placement'` entry must reference an existing task
 * or goal, or be a task-less project block (`place_block`), which
 * carries only its project. Any link it does carry must resolve.
 */
export function checkPlacementBackingCommitment(db: DB): HealthCheck {
  const rows = db
    .prepare(
      `SELECT te.id FROM time_entry te
       LEFT JOIN tasks t ON t.id = te.task_id
       LEFT JOIN goals g ON g.id = te.goal_id
       LEFT JOIN projects p ON p.id = te.project_id
       WHERE te.source IN ${TASK_PLACEMENT_SOURCES_SQL}
         AND ((te.task_id IS NULL AND te.goal_id IS NULL AND te.project_id IS NULL)
           OR (te.task_id IS NOT NULL AND t.id IS NULL)
           OR (te.goal_id IS NOT NULL AND g.id IS NULL)
           OR (te.project_id IS NOT NULL AND p.id IS NULL))
       ORDER BY te.id`,
    )
    .all() as Array<{ id: number }>;
  return {
    name: 'placement_backing_commitment',
    ok: rows.length === 0,
    detail:
      rows.length === 0
        ? 'every placement time_entry references an existing task, goal or project'
        : `${rows.length} placement time_entry row(s) with no backing ` +
          `task, goal or project: id ${sample(rows.map((r) => r.id))}`,
  };
}

/**
 * `external_id` (the calendar event id) must be unique across
 * `time_entry` — the sync upsert keys on it. Duplicates come from
 * legacy DBs predating the partial unique index or from hand edits.
 */
export function checkCalendarEventIdUnique(db: DB): HealthCheck {
  const rows = db
    .prepare(
      `SELECT external_id FROM time_entry
       WHERE external_id IS NOT NULL
       GROUP BY external_id HAVING COUNT(*) > 1
       ORDER BY external_id`,
    )
    .all() as Array<{ external_id: string }>;
  return {
    name: 'calendar_event_id_unique',
    ok: rows.length === 0,
    detail:
      rows.length === 0
        ? 'no duplicate calendar event ids in time_entry'
        : `${rows.length} calendar event id(s) appearing on multiple ` +
          `time_entry rows: ${sample(rows.map((r) => r.external_id))}`,
  };
}

/**
 * A CONFIRMED entry whose project category timezone is non-UTC must
 * roll up into the same week for budgets (keyed by `te.project_id`)
 * and envelopes (keyed by the goal's or habit's project). The SQL
 * narrows to rows where the two chains resolve to different
 * timezones; the week comparison itself runs here through the same
 * helper the rollups use (#146).
 */
export function checkWeekBucketAgreement(db: DB): HealthCheck {
  const name = 'week_bucket_agreement';
  // Category resolution mirrors `projectTimezone`: a project with no
  // category falls back to 'work'. Rows with no project are skipped:
  // budgets never count them, so there is no second bucket to differ.
  const rows = db
    .prepare(
      `SELECT te.id, te.start_at,
              COALESCE(pc.timezone, 'UTC') AS budget_tz,
              CASE
                WHEN te.goal_id IS NOT NULL THEN COALESCE(gc.timezone, 'UTC')
                WHEN hi.habit_id IS NOT NULL THEN COALESCE(h.timezone, 'UTC')
                ELSE COALESCE(pc.timezone, 'UTC')
              END AS envelope_tz
         FROM time_entry te
         JOIN projects p ON p.id = te.project_id
         LEFT JOIN categories pc ON pc.id = COALESCE(p.category_id, 'work')
         LEFT JOIN goals g ON g.id = te.goal_id
         LEFT JOIN projects gp ON gp.id = g.project_id
         LEFT JOIN categories gc ON gc.id = COALESCE(gp.category_id, 'work')
         LEFT JOIN habit_instances hi
                ON hi.time_entry_id = te.id AND te.source = 'habit'
         LEFT JOIN habits h ON h.id = hi.habit_id
        WHERE te.status = 'CONFIRMED'
          AND budget_tz != envelope_tz
        ORDER BY te.id`,
    )
    .all() as Array<{
    id: number;
    start_at: string;
    budget_tz: string;
    envelope_tz: string;
  }>;

  // Validate each distinct stored timezone once; a bad one is this
  // check's failure, reported in full rather than thrown.
  const zones = new Set<string>();
  for (const r of rows) {
    zones.add(r.budget_tz);
    zones.add(r.envelope_tz);
  }
  const invalid: string[] = [];
  for (const zone of zones) {
    try {
      assertValidTimezone(zone);
    } catch {
      invalid.push(zone);
    }
  }
  if (invalid.length > 0) {
    return {
      name,
      ok: false,
      detail:
        `${invalid.length} stored timezone(s) Intl rejects, so affected ` +
        `entries cannot be bucketed: ${sample(invalid)}`,
    };
  }

  // Row-level failures (an unparseable start_at) belong to the
  // canonical-timestamp check; skip the row here and keep counting.
  const split: number[] = [];
  const skipped: number[] = [];
  for (const r of rows) {
    const at = new Date(r.start_at);
    if (Number.isNaN(at.getTime())) {
      skipped.push(r.id);
      continue;
    }
    if (currentWeekMonday(at, r.budget_tz) !== currentWeekMonday(at, r.envelope_tz)) {
      split.push(r.id);
    }
  }
  const skippedNote =
    skipped.length === 0
      ? ''
      : ` (${skipped.length} row(s) with unparseable start_at skipped, see ` +
        `time_entry_canonical_utc: id ${sample(skipped)})`;
  return {
    name,
    ok: split.length === 0,
    detail:
      split.length === 0
        ? 'every confirmed time_entry rolls up into the same category-local week for budgets and envelopes' +
          skippedNote
        : `${split.length} confirmed time_entry row(s) counted in different ` +
          `weeks by budgets vs envelopes (project category and goal/habit ` +
          `timezone disagree): id ${sample(split)}` +
          skippedNote,
  };
}

/** Resolved path of the file this connection serves, like /api/version. */
function resolveDbPath(db: DB): string {
  const name = db.name;
  if (name === '' || name === ':memory:') return ':memory:';
  return resolve(name);
}

/**
 * Run every invariant check and fold the results into one report.
 * Cheap by construction (one indexed-table scan per check), so it is
 * safe to call at the start of every planning session.
 */
export function runHealthChecks(db: DB): HealthReport {
  const checks: HealthCheck[] = [
    checkTimeEntryCanonicalUtc(db),
    checkHabitTimezoneNotUtc(db),
    checkTaskDueNotPlacementWritten(db),
    checkPlacementBackingCommitment(db),
    checkCalendarEventIdUnique(db),
    checkWeekBucketAgreement(db),
  ];
  const failing = checks.filter((c) => !c.ok).length;
  return { ok: failing === 0, failing, db: resolveDbPath(db), checks };
}
