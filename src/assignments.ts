/**
 * Envelope assignments + pulls (#106) — YNAB for time.
 *
 * An *envelope* is anything that claims weekly hours: a project (its
 * standing assignment), a goal (its weekly ask), or a habit (its
 * frequency ask). The standing config is the default; an
 * `assignments` row is "this week's word" — same standing-vs-this-week
 * split as availability overrides. `minutes NULL` = snoozed (unfunded
 * envelope). A project's standing cap is itself an `assignments` row
 * (`week_start = 'standing'`, #173) — see `src/standing-assignments.ts`.
 *
 * The *pull* is the mechanic that matters: moving minutes between two
 * envelopes in the same week is zero-sum and logged to
 * `envelope_moves` (Recent Moves). Either side may be the unassigned
 * supply (NULL).
 *
 * Activity attribution rule (getEnvelopes): every time_entry in the
 * week is counted against exactly one envelope —
 *   - goal envelope:    entries with that goal_id
 *   - habit envelope:   source='habit' entries joined through
 *                       habit_instances.time_entry_id → habit_id
 *   - project envelope: entries with that project_id that no active
 *                       goal or habit envelope credits
 *                       (CREDITED_ELSEWHERE_SQL) — what's left after its
 *                       goals and habits claimed theirs, including time
 *                       on a deactivated goal or retired habit
 * A goal/habit's activity is deliberately NOT double-counted into its
 * project's row; the project row is the "everything else" bucket.
 */
import type { DB } from './db/connection.js';
import { projectTimezone } from './categories.js';
import { now } from './clock.js';
import { weekRange, type WeekRange } from './day-range.js';
import { assertMonday, goalProgress, getGoal, listGoals } from './goals.js';
import { getHabit, habitWeekScore, listHabits } from './habits.js';
import { listProjects } from './projects.js';
import {
  effectiveAssignment,
  getStandingProjectMinutes,
  loadAssignments,
  resolveAssignment,
  type EffectiveAssignment,
} from './standing-assignments.js';
import { humanTimeSql } from './time-entry-sources.js';

export type EnvelopeType = 'project' | 'goal' | 'habit';

export interface Assignment {
  envelope_type: EnvelopeType;
  envelope_id: string;
  week_start: string;
  minutes: number | null;
  note: string | null;
  updated_at: string;
  origin: AssignmentOrigin;
  /** What a snooze replaced; restored by unsnooze. */
  prior_minutes: number | null;
  prior_origin: AssignmentOrigin | null;
  prior_note: string | null;
}

/** Who wrote a week row; a week mode only rewrites its own. */
export type AssignmentOrigin = 'manual' | 'mode' | 'snooze';

export interface EnvelopeMove {
  id: number;
  week_start: string;
  from_type: string | null;
  from_id: string | null;
  to_type: string | null;
  to_id: string | null;
  minutes: number;
  note: string | null;
  created_at: string;
}

export interface EnvelopeRef {
  type: EnvelopeType;
  id: string;
}

export interface EnvelopeRow {
  envelope_type: EnvelopeType;
  envelope_id: string;
  title: string;
  /**
   * Explicit assignment row if present, else the standing default.
   * NULL is either snoozed (explicit NULL row) or an uncapped project
   * (NULL standing budget, #150) — funding tells them apart
   * ('snoozed' vs 'on_track').
   */
  assigned: number | null;
  activity: { confirmed_minutes: number; scheduled_minutes: number };
  /** assigned − (confirmed + scheduled); 0-based when snoozed or uncapped. */
  available: number;
  /**
   * Caps and floors are different forces (#119, spec round 4): a
   * project cap nags *down* only — 'overspent' when activity exceeds
   * the assignment, never 'underfunded' (no virtue in hitting a cap
   * exactly). A goal/habit floor nags *up* only — 'underfunded' while
   * the week's ask is uncovered, never 'overspent' for over-doing.
   */
  funding: 'overspent' | 'underfunded' | 'on_track' | 'snoozed';
  status_line: string;
  /**
   * Goal/habit envelopes: minutes of this week's ask not yet covered
   * by activity — the number behind "Nh more needed this week".
   * Always 0 for projects (they have caps, not asks).
   */
  needed_minutes: number;
  /** Habit envelopes only: the weekly frequency meter. */
  week_score?: { done: number; target: number };
  /**
   * Unified envelope fields (docs/unified-envelope.md). `direction`:
   * a ceiling nags down, a floor nags up. Goals, habits and floor
   * projects are floors.
   */
  direction: 'ceiling' | 'floor';
  /** Invoiced time: projects only; a week mode never scales it silently. */
  billable: boolean;
  /** The floor project this goal/habit is an activity of, else null. */
  umbrella_id: string | null;
  /** Who wrote this week's row; null when the standing target applies. */
  assignment_origin: AssignmentOrigin | null;
  /** The standing ask before any week row (null = no target). */
  standing_minutes: number | null;
}

const ENVELOPE_TYPES: EnvelopeType[] = ['project', 'goal', 'habit'];

function assertEnvelopeExists(db: DB, type: EnvelopeType, id: string): void {
  if (!ENVELOPE_TYPES.includes(type)) {
    throw new Error(`invalid envelope_type: ${type}`);
  }
  let found: unknown;
  if (type === 'project') {
    found = db.prepare('SELECT id FROM projects WHERE id = ?').get(id);
  } else if (type === 'goal') {
    found = getGoal(db, Number(id));
  } else {
    found = getHabit(db, Number(id));
  }
  if (!found) throw new Error(`${type} ${id} not found`);
}

/** A retired habit keeps its rows readable as history but takes no new
 *  minutes: assign_hours (non-null) and pull_hours *into* it refuse
 *  (#131). Releasing what it already holds still works. */
function assertNotRetiredHabit(db: DB, type: EnvelopeType, id: string): void {
  if (type !== 'habit') return;
  if (!getHabit(db, Number(id))?.active) {
    throw new Error(`habit ${id} is retired; it cannot be assigned hours`);
  }
}

/**
 * The standing weekly default for an envelope, used when no
 * assignments row exists: project → its standing assignment row
 * (`week_start = 'standing'`, the cap side of the envelope, #173; NULL
 * when absent — a deliberately uncapped project has *no* cap, not a 0h
 * one, #150), goal → its weekly ask, habit → instances-per-week ×
 * duration (0 once retired).
 */
export function standingDefault(
  db: DB,
  type: EnvelopeType,
  id: string,
  weekStart: string,
): number | null {
  if (type === 'project') {
    return getStandingProjectMinutes(db, id);
  }
  // A goal or habit may carry an explicit standing row
  // (`set_standing_target`); it replaces the derived ask.
  const standing = db
    .prepare(
      `SELECT minutes FROM assignments
        WHERE envelope_type = ? AND envelope_id = ? AND week_start = 'standing'`,
    )
    .get(type, id) as { minutes: number | null } | undefined;
  if (standing?.minutes != null) return standing.minutes;
  return derivedAsk(db, type, id, weekStart);
}

/**
 * A goal's or habit's ask when no standing row replaces it: the goal's
 * weekly ask, or the habit's instances-per-week x duration (0 once
 * retired).
 */
export function derivedAsk(
  db: DB,
  type: 'goal' | 'habit',
  id: string,
  weekStart: string,
): number {
  if (type === 'goal') {
    return goalProgress(db, Number(id), weekStart).weekly_ask;
  }
  const habit = getHabit(db, Number(id));
  if (!habit) throw new Error(`habit ${id} not found`);
  // A retired habit asks for nothing (#131): only minutes an explicit
  // row still holds can be released from it.
  if (!habit.active) return 0;
  const perWeek =
    habit.times_per_week != null
      ? habit.times_per_week
      : habit.days_of_week.split(',').filter((s) => s.trim() !== '').length;
  return perWeek * habit.duration_minutes;
}

/**
 * The minutes an envelope has for the week given its resolved
 * assignment: the row's minutes when a row applies (NULL = snoozed),
 * else the derived standing ask (a project with no row is uncapped:
 * NULL).
 */
function assignedFrom(
  db: DB,
  eff: EffectiveAssignment,
  type: EnvelopeType,
  id: string,
  weekStart: string,
): number | null {
  if (eff.source !== 'none') return eff.minutes;
  return type === 'project' ? null : standingDefault(db, type, id, weekStart);
}

/**
 * The time_entry rows some goal or habit envelope credits: entries of
 * an *active* goal, and habit entries linked through habit_instances
 * to an *active* habit. A project envelope (and its budget) counts its
 * entries minus exactly these — so time on a deactivated goal, a
 * retired habit, or an unlinked habit entry falls back to the project
 * instead of being counted nowhere (#173). One definition, used by
 * `getEnvelopes` and `getProjectBudget`. Expects the entry aliased `te`.
 */
export const CREDITED_ELSEWHERE_SQL = `(
  (te.goal_id IS NOT NULL
    AND EXISTS (SELECT 1 FROM goals g WHERE g.id = te.goal_id AND g.active = 1))
  OR (te.source = 'habit'
    AND EXISTS (SELECT 1 FROM habit_instances hi
                  JOIN habits h ON h.id = hi.habit_id
                 WHERE hi.time_entry_id = te.id AND h.active = 1))
)`;

export interface AssignHoursInput {
  envelope_type: EnvelopeType;
  envelope_id: string;
  week_start: string;
  /** NULL = snooze the envelope for the week (unfunded). */
  minutes: number | null;
  note?: string | null;
  /** Defaults to 'snooze' for NULL minutes, else 'manual'. */
  origin?: AssignmentOrigin;
}

export function assignHours(db: DB, input: AssignHoursInput): Assignment {
  assertMonday(input.week_start);
  assertEnvelopeExists(db, input.envelope_type, input.envelope_id);
  // Clearing (null) is allowed: it releases a retired habit's week.
  if (input.minutes !== null) {
    assertNotRetiredHabit(db, input.envelope_type, input.envelope_id);
  }
  if (
    input.minutes !== null &&
    (!Number.isInteger(input.minutes) || input.minutes < 0)
  ) {
    throw new Error(`minutes must be a non-negative integer or null, got: ${input.minutes}`);
  }
  db.prepare(
    `INSERT INTO assignments (envelope_type, envelope_id, week_start, minutes, note, updated_at, origin)
     VALUES (?, ?, ?, ?, ?, ?, ?)
     ON CONFLICT(envelope_type, envelope_id, week_start)
     DO UPDATE SET
       -- A snooze remembers the funded row it replaces (a second snooze
       -- keeps what the first one remembered); any funded write forgets it.
       prior_minutes = CASE WHEN excluded.minutes IS NULL
                            THEN COALESCE(assignments.minutes, assignments.prior_minutes) END,
       prior_origin  = CASE WHEN excluded.minutes IS NULL
                            THEN CASE WHEN assignments.minutes IS NOT NULL
                                      THEN assignments.origin ELSE assignments.prior_origin END END,
       prior_note    = CASE WHEN excluded.minutes IS NULL
                            THEN CASE WHEN assignments.minutes IS NOT NULL
                                      THEN assignments.note ELSE assignments.prior_note END END,
       minutes = excluded.minutes,
       note = excluded.note,
       updated_at = excluded.updated_at,
       origin = excluded.origin`,
  ).run(
    input.envelope_type,
    input.envelope_id,
    input.week_start,
    input.minutes,
    input.note ?? null,
    now(),
    input.origin ?? (input.minutes === null ? 'snooze' : 'manual'),
  );
  return db
    .prepare(
      `SELECT * FROM assignments
        WHERE envelope_type = ? AND envelope_id = ? AND week_start = ?`,
    )
    .get(input.envelope_type, input.envelope_id, input.week_start) as Assignment;
}

export interface PullHoursInput {
  week_start: string;
  /** Omit for "from unassigned supply". */
  from?: EnvelopeRef | null;
  /** Omit for "released back to supply". */
  to?: EnvelopeRef | null;
  minutes: number;
  note?: string | null;
}

/**
 * Move minutes between two envelopes in a week — the YNAB pull.
 *
 * Missing assignment rows are seeded from the standing default first,
 * so "take 2h from ACME" works even when ACME is still riding its
 * standing cap. A snoozed envelope counts as 0 assigned: pulling from
 * it throws; pulling *into* it re-funds it from 0. An uncapped project
 * has nothing to give and cannot receive (that would invent a cap):
 * both directions throw. Never goes
 * negative — a shortfall throws with the numbers in the message.
 * Every pull logs one envelope_moves row (Recent Moves).
 */
export function pullHours(db: DB, input: PullHoursInput): EnvelopeMove {
  assertMonday(input.week_start);
  if (!Number.isInteger(input.minutes) || input.minutes <= 0) {
    throw new Error(`minutes must be a positive integer, got: ${input.minutes}`);
  }
  const from = input.from ?? null;
  const to = input.to ?? null;
  if (from === null && to === null) {
    throw new Error('pull_hours needs at least one of from/to');
  }
  if (from) assertEnvelopeExists(db, from.type, from.id);
  if (to) assertEnvelopeExists(db, to.type, to.id);
  // Only inflows are refused: pulling minutes *out* of a retired habit
  // is how its already-assigned week gets released.
  if (to) assertNotRetiredHabit(db, to.type, to.id);

  const setMinutes = db.prepare(
    `INSERT INTO assignments (envelope_type, envelope_id, week_start, minutes, updated_at)
     VALUES (?, ?, ?, ?, ?)
     ON CONFLICT(envelope_type, envelope_id, week_start)
     DO UPDATE SET minutes = excluded.minutes, updated_at = excluded.updated_at,
                   origin = 'manual',
                   prior_minutes = NULL, prior_origin = NULL, prior_note = NULL`,
  );

  // Current assigned minutes through the one resolution (#173): the
  // week's row, else the standing row, else the derived ask. Snoozed
  // (explicit NULL) and uncapped (no row) both count as 0 — neither has
  // hours to give.
  const resolve = (ref: EnvelopeRef) => {
    const eff = effectiveAssignment(db, ref.type, ref.id, input.week_start);
    return { eff, have: assignedFrom(db, eff, ref.type, ref.id, input.week_start) ?? 0 };
  };

  const pullTx = db.transaction((): EnvelopeMove => {
    const stamp = now();
    if (from) {
      const { have } = resolve(from);
      if (have < input.minutes) {
        throw new Error(
          `cannot pull ${input.minutes}m from ${from.type} ${from.id}: ` +
            `only ${have}m assigned this week (short ${input.minutes - have}m)`,
        );
      }
      setMinutes.run(from.type, from.id, input.week_start, have - input.minutes, stamp);
    }
    if (to) {
      const { eff, have } = resolve(to);
      // Pulling into an uncapped project would silently turn "no cap"
      // into a cap of exactly the pulled minutes for the week. A project
      // with no standing row and no non-null week row is uncapped, even
      // if the week is snoozed; a snoozed *capped* project re-funds.
      if (
        to.type === 'project' &&
        (eff.source === 'none' || eff.minutes === null) &&
        getStandingProjectMinutes(db, to.id) === null
      ) {
        throw new Error(
          `cannot pull into project ${to.id}: it is uncapped (no weekly budget). ` +
            `Set a cap first with update_project (weekly_budget_minutes), ` +
            `or assign_hours for week ${input.week_start}.`,
        );
      }
      setMinutes.run(to.type, to.id, input.week_start, have + input.minutes, stamp);
    }
    const result = db
      .prepare(
        `INSERT INTO envelope_moves
           (week_start, from_type, from_id, to_type, to_id, minutes, note, created_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
      )
      .run(
        input.week_start,
        from?.type ?? null,
        from?.id ?? null,
        to?.type ?? null,
        to?.id ?? null,
        input.minutes,
        input.note ?? null,
        stamp,
      );
    return db
      .prepare('SELECT * FROM envelope_moves WHERE id = ?')
      .get(Number(result.lastInsertRowid)) as EnvelopeMove;
  });
  return pullTx();
}

/** Recent Moves for a week, newest first. */
export function listMoves(db: DB, weekStart: string): EnvelopeMove[] {
  assertMonday(weekStart);
  return db
    .prepare('SELECT * FROM envelope_moves WHERE week_start = ? ORDER BY id DESC')
    .all(weekStart) as EnvelopeMove[];
}

const DURATION_SQL = `COALESCE(
  te.actual_minutes,
  CAST(ROUND((julianday(te.end_at) - julianday(te.start_at)) * 24 * 60) AS INTEGER)
)`;

function fmtHours(minutes: number): string {
  const h = minutes / 60;
  return `${Number.isInteger(h) ? h : h.toFixed(1)}h`;
}

/**
 * The budget-view read: one row per active project, goal, and habit,
 * with assigned / activity / available and a YNAB-style funding
 * status. See the module header for the attribution rule.
 */
/**
 * The week an envelope rolls up (#146): local Monday-to-Monday in the
 * envelope's timezone. A project envelope follows its own category; a
 * goal envelope follows its project's category; a habit envelope
 * follows the habit's *own* `timezone` column, because that is the
 * clock its instances were materialized in (see `habitWeekScore`).
 * `getEnvelopes` calls this for every row (with a per-call project
 * timezone memo); it is exported so the parity test asserts the path
 * production actually runs.
 */
export function envelopeWeekRange(
  db: DB,
  type: EnvelopeType,
  id: string,
  weekStart: string,
  tzOfProject: (projectId: string) => string = (p) => projectTimezone(db, p),
): WeekRange {
  if (type === 'project') {
    return weekRange(weekStart, tzOfProject(id));
  }
  if (type === 'goal') {
    const goal = getGoal(db, Number(id));
    if (!goal) throw new Error(`goal ${id} not found`);
    return weekRange(weekStart, tzOfProject(goal.project_id));
  }
  const habit = getHabit(db, Number(id));
  if (!habit) throw new Error(`habit ${id} not found`);
  return weekRange(weekStart, habit.timezone || 'UTC');
}

export function getEnvelopes(db: DB, weekStart: string): EnvelopeRow[] {
  assertMonday(weekStart);

  // One category lookup per distinct project per call, not per row.
  const tzMemo = new Map<string, string>();
  const tzOfProject = (projectId: string): string => {
    let tz = tzMemo.get(projectId);
    if (tz === undefined) {
      tz = projectTimezone(db, projectId);
      tzMemo.set(projectId, tz);
    }
    return tz;
  };

  // Week rows + standing rows, loaded once and resolved per envelope.
  const assignments = loadAssignments(db, weekStart);
  const origins = new Map<string, AssignmentOrigin>(
    (
      db
        .prepare(
          `SELECT envelope_type, envelope_id, origin FROM assignments WHERE week_start = ?`,
        )
        .all(weekStart) as { envelope_type: string; envelope_id: string; origin: AssignmentOrigin }[]
    ).map((r) => [`${r.envelope_type}:${r.envelope_id}`, r.origin]),
  );
  // Floor projects are umbrellas: they roll up their goals' and habits'
  // time, and snoozing one snoozes its activities for the week.
  const allProjects = listProjects(db, { active: true });
  const floorProjects = new Set(
    allProjects.filter((p) => p.target_direction === 'floor').map((p) => p.id),
  );
  const snoozedUmbrellas = new Set(
    [...floorProjects].filter((id) => resolveAssignment(assignments, 'project', id).snoozed),
  );

  const sums = { confirmed: 'confirmed', scheduled: 'scheduled' };
  const activitySql = `
    COALESCE(SUM(CASE WHEN te.status = 'CONFIRMED'   THEN ${DURATION_SQL} ELSE 0 END), 0) AS ${sums.confirmed},
    COALESCE(SUM(CASE WHEN te.status = 'UNCONFIRMED' THEN ${DURATION_SQL} ELSE 0 END), 0) AS ${sums.scheduled}`;

  const projectActivity = db.prepare(
    `SELECT ${activitySql} FROM time_entry te
      WHERE te.project_id = ? AND NOT ${CREDITED_ELSEWHERE_SQL}
        AND ${humanTimeSql('te')}
        AND te.start_at >= ? AND te.start_at < ?`,
  );
  // An umbrella's activity is everything inside it, activities included.
  const umbrellaActivity = db.prepare(
    `SELECT ${activitySql} FROM time_entry te
      WHERE te.project_id = ? AND ${humanTimeSql('te')}
        AND te.start_at >= ? AND te.start_at < ?`,
  );
  const goalActivity = db.prepare(
    `SELECT ${activitySql} FROM time_entry te
      WHERE te.goal_id = ? AND ${humanTimeSql('te')}
        AND te.start_at >= ? AND te.start_at < ?`,
  );
  const habitActivity = db.prepare(
    `SELECT ${activitySql} FROM time_entry te
      JOIN habit_instances hi ON hi.time_entry_id = te.id
      WHERE te.source = 'habit' AND hi.habit_id = ?
        AND te.start_at >= ? AND te.start_at < ?`,
  );

  const rows: EnvelopeRow[] = [];

  const buildRow = (
    type: EnvelopeType,
    id: string,
    title: string,
    activityRaw: { confirmed: number; scheduled: number },
    derivedNeeded: number | null, // goal/habit derived "needed" nag; null for projects
    weekScore?: { done: number; target: number },
    meta: { umbrellaId: string | null; billable: boolean; perInstance?: number } = {
      umbrellaId: null,
      billable: false,
    },
  ): EnvelopeRow => {
    // The one resolution shared with budgets and pulls (#173).
    const eff = resolveAssignment(assignments, type, id);
    // Snoozing an umbrella snoozes its activities (read-time cascade).
    const viaUmbrella = meta.umbrellaId !== null && snoozedUmbrellas.has(meta.umbrellaId);
    const snoozed = eff.snoozed || viaUmbrella;
    const assigned = snoozed ? null : assignedFrom(db, eff, type, id, weekStart);
    const confirmed_minutes = Math.round(activityRaw.confirmed);
    const scheduled_minutes = Math.round(activityRaw.scheduled);
    const activityTotal = confirmed_minutes + scheduled_minutes;
    const available = (assigned ?? 0) - activityTotal;
    const floorProject = type === 'project' && floorProjects.has(id);
    // #188 (a): an explicit row (week or standing) IS the week's ask
    // for a floor. Without one the derived ask stands. A snoozed floor
    // asks nothing; an untargeted floor project asks nothing.
    let weeklyAskNeeded: number | null;
    if (type === 'project') {
      weeklyAskNeeded = floorProject ? Math.max(0, (assigned ?? 0) - activityTotal) : null;
    } else if (snoozed) {
      weeklyAskNeeded = 0;
    } else if (eff.source !== 'none') {
      weeklyAskNeeded = Math.max(0, (assigned ?? 0) - activityTotal);
    } else {
      weeklyAskNeeded = derivedNeeded;
    }
    // The habit frequency meter follows the assignment.
    if (weekScore && meta.perInstance && meta.perInstance > 0) {
      if (snoozed) weekScore = { ...weekScore, target: 0 };
      else if (eff.source !== 'none') {
        weekScore = { ...weekScore, target: Math.ceil((assigned ?? 0) / meta.perInstance) };
      }
    }

    // Funding, per the caps-vs-floors law (#119): caps nag down only,
    // floors nag up only. `weeklyAskNeeded !== null` marks a floor
    // (goal/habit); projects are bare caps. Precedence:
    //   snoozed     — explicit NULL assignment for the week
    //   on_track    — uncapped project (#150): NULL standing budget
    //                 with no explicit row is "no cap", not a 0h cap —
    //                 activity can never overspend it
    //   overspent   — caps only: activity exceeds the assigned minutes
    //   underfunded — floors only: the week's ask isn't covered yet
    //   on_track    — otherwise (a floor past its ask is fine, a cap
    //                 under its assignment is fine)
    const isFloor = weeklyAskNeeded !== null;
    let funding: EnvelopeRow['funding'];
    let status_line: string;
    if (snoozed) {
      funding = 'snoozed';
      status_line = viaUmbrella && !eff.snoozed ? 'Snoozed this week (umbrella)' : 'Snoozed this week';
    } else if (assigned === null) {
      // Only an uncapped project's standing default reaches here —
      // goal/habit standing asks are always numbers, and an explicit
      // NULL row was caught above as snoozed.
      funding = 'on_track';
      status_line = floorProject ? 'No target' : 'No cap';
    } else if (!isFloor && activityTotal > (assigned ?? 0)) {
      funding = 'overspent';
      status_line = `Overspent: ${fmtHours(activityTotal)} of ${fmtHours(assigned ?? 0)}`;
    } else if (isFloor && (weeklyAskNeeded ?? 0) > 0) {
      funding = 'underfunded';
      status_line = `${fmtHours(weeklyAskNeeded ?? 0)} more needed this week`;
    } else {
      funding = 'on_track';
      status_line = 'On track';
    }

    return {
      envelope_type: type,
      envelope_id: id,
      title,
      assigned,
      activity: { confirmed_minutes, scheduled_minutes },
      available,
      funding,
      status_line,
      needed_minutes: weeklyAskNeeded ?? 0,
      ...(weekScore ? { week_score: weekScore } : {}),
      direction: type === 'project' && !floorProject ? 'ceiling' : 'floor',
      billable: meta.billable,
      umbrella_id: meta.umbrellaId,
      assignment_origin: eff.source === 'week' ? origins.get(`${type}:${id}`) ?? 'manual' : null,
      standing_minutes: standingDefault(db, type, id, weekStart),
    };
  };

  for (const project of allProjects) {
    const { startIso, endIso } = envelopeWeekRange(db, 'project', project.id, weekStart, tzOfProject);
    const stmt = floorProjects.has(project.id) ? umbrellaActivity : projectActivity;
    const activity = stmt.get(project.id, startIso, endIso) as {
      confirmed: number;
      scheduled: number;
    };
    rows.push(
      buildRow('project', project.id, project.name, activity, null, undefined, {
        umbrellaId: null,
        billable: project.billable === 1,
      }),
    );
  }
  const umbrellaOf = (projectId: string): string | null =>
    floorProjects.has(projectId) ? projectId : null;

  for (const goal of listGoals(db, { active: true })) {
    const { startIso, endIso } = envelopeWeekRange(db, 'goal', String(goal.id), weekStart, tzOfProject);
    const activity = goalActivity.get(goal.id, startIso, endIso) as {
      confirmed: number;
      scheduled: number;
    };
    const progress = goalProgress(db, goal.id, weekStart, { startIso, endIso });
    rows.push(
      buildRow('goal', String(goal.id), goal.title, activity, progress.needed_this_week, undefined, {
        umbrellaId: umbrellaOf(goal.project_id),
        billable: false,
      }),
    );
  }

  for (const habit of listHabits(db, { active: true })) {
    const { startIso, endIso } = envelopeWeekRange(db, 'habit', String(habit.id), weekStart, tzOfProject);
    const activity = habitActivity.get(habit.id, startIso, endIso) as {
      confirmed: number;
      scheduled: number;
    };
    const ask = standingDefault(db, 'habit', String(habit.id), weekStart) ?? 0;
    const activityTotal =
      Math.round(activity.confirmed) + Math.round(activity.scheduled);
    const needed = Math.max(0, ask - activityTotal);
    const score = habitWeekScore(db, habit.id, weekStart, { startIso, endIso });
    rows.push(
      buildRow('habit', String(habit.id), habit.title, activity, needed, score, {
        umbrellaId: umbrellaOf(habit.project_id),
        billable: false,
        perInstance: habit.duration_minutes,
      }),
    );
  }

  return rows;
}


/** Remove an envelope's explicit row for a week: the standing target applies again. */
export function clearWeekAssignment(
  db: DB,
  type: EnvelopeType,
  id: string,
  weekStart: string,
): boolean {
  assertMonday(weekStart);
  const { changes } = db
    .prepare(
      `DELETE FROM assignments
        WHERE envelope_type = ? AND envelope_id = ? AND week_start = ?`,
    )
    .run(type, id, weekStart);
  return changes > 0;
}

/**
 * Minutes the week's assignments claim, counting an umbrella and its
 * activities once: the larger of the umbrella's target and the sum of
 * its activities' minimums.
 */
export function totalAssignedMinutes(rows: EnvelopeRow[]): number {
  const childSum = new Map<string, number>();
  let total = 0;
  for (const row of rows) {
    if (row.umbrella_id !== null) {
      childSum.set(row.umbrella_id, (childSum.get(row.umbrella_id) ?? 0) + (row.assigned ?? 0));
    }
  }
  for (const row of rows) {
    if (row.umbrella_id !== null) continue;
    const own = row.assigned ?? 0;
    const children = row.envelope_type === 'project' ? childSum.get(row.envelope_id) : undefined;
    total += children === undefined ? own : Math.max(own, children);
  }
  return total;
}
