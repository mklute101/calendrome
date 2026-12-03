/**
 * The week plan (docs/unified-envelope.md): week modes, one-week
 * snooze, standing target changes, and the kept-week record.
 *
 * Everything here is a thin composition over `assignments`:
 *  - a week mode writes `origin = 'mode'` week rows for floors and
 *    reports ceilings instead of scaling them;
 *  - a snooze is the week row with `minutes NULL`, `origin = 'snooze'`;
 *  - the lock snapshots `getEnvelopes` into `week_intents`;
 *  - the summary compares that intent with confirmed time.
 *
 * No points, badges or streaks: "kept" only means the user did what
 * they said they would that week.
 */
import type { DB } from './db/connection.js';
import {
  assignHours,
  clearWeekAssignment,
  derivedAsk,
  envelopeWeekRange,
  getEnvelopes,
  type AssignmentOrigin,
  type EnvelopeRow,
  type EnvelopeType,
} from './assignments.js';
import { currentLocalWeekMonday, listCategories, projectTimezone } from './categories.js';
import { now, nowDate, nowMs } from './clock.js';
import { addDays, currentWeekMonday, weekRange } from './day-range.js';
import { assertMonday, getGoal, updateGoal } from './goals.js';
import { getHabit, skipHabitInstance } from './habits.js';
import { getProject } from './projects.js';
import {
  getStandingProjectMinutes,
  hasTargetHistory,
  recordTargetChange,
  setStandingMinutes,
  setStandingProjectMinutes,
  standingTargetAt,
} from './standing-assignments.js';

// ---------------------------------------------------------------------------
// Settings: week mode factors.
// ---------------------------------------------------------------------------

export type WeekMode = 'light' | 'perfect' | 'normal' | 'ambitious';
export const WEEK_MODES: WeekMode[] = ['light', 'perfect', 'normal', 'ambitious'];

export const DEFAULT_MODE_FACTORS: Record<WeekMode, number> = {
  light: 0.5,
  perfect: 0.75,
  normal: 1,
  ambitious: 1.25,
};

const FACTORS_KEY = 'week_mode_factors';

export function getModeFactors(db: DB): Record<WeekMode, number> {
  const row = db.prepare('SELECT value FROM settings WHERE key = ?').get(FACTORS_KEY) as
    | { value: string }
    | undefined;
  if (!row) return { ...DEFAULT_MODE_FACTORS };
  try {
    return { ...DEFAULT_MODE_FACTORS, ...(JSON.parse(row.value) as Partial<Record<WeekMode, number>>) };
  } catch {
    return { ...DEFAULT_MODE_FACTORS };
  }
}

export function setModeFactors(
  db: DB,
  patch: Partial<Record<WeekMode, number>>,
): Record<WeekMode, number> {
  for (const [mode, factor] of Object.entries(patch)) {
    if (!WEEK_MODES.includes(mode as WeekMode)) throw new Error(`unknown week mode: ${mode}`);
    if (typeof factor !== 'number' || !Number.isFinite(factor) || factor < 0 || factor > 3) {
      throw new Error(`factor for ${mode} must be a number between 0 and 3, got: ${factor}`);
    }
  }
  const next = { ...getModeFactors(db), ...patch };
  db.prepare(
    `INSERT INTO settings (key, value, updated_at) VALUES (?, ?, ?)
     ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at`,
  ).run(FACTORS_KEY, JSON.stringify(next), now());
  return next;
}

// ---------------------------------------------------------------------------
// Week plan header.
// ---------------------------------------------------------------------------

export interface WeekPlan {
  week_start: string;
  mode: WeekMode;
  factor: number;
  note: string | null;
  locked_at: string | null;
  relocked_at: string | null;
  revisions: number;
  updated_at: string;
}

export function getWeekPlan(db: DB, weekStart: string): WeekPlan | null {
  const row = db.prepare('SELECT * FROM week_plans WHERE week_start = ?').get(weekStart) as
    | WeekPlan
    | undefined;
  return row ?? null;
}

function upsertPlanMode(db: DB, weekStart: string, mode: WeekMode, factor: number, note: string | null): void {
  db.prepare(
    `INSERT INTO week_plans (week_start, mode, factor, note, updated_at)
     VALUES (?, ?, ?, ?, ?)
     ON CONFLICT(week_start) DO UPDATE SET
       mode = excluded.mode, factor = excluded.factor,
       note = excluded.note, updated_at = excluded.updated_at`,
  ).run(weekStart, mode, factor, note, now());
}

// ---------------------------------------------------------------------------
// Week boundaries.
// ---------------------------------------------------------------------------

/** The instant the week ends in the last category timezone to reach it. */
function weekEndMs(db: DB, weekStart: string): number {
  const zones = listCategories(db).map((c) => c.timezone || 'UTC');
  if (zones.length === 0) zones.push('UTC');
  return Math.max(...zones.map((tz) => Date.parse(weekRange(weekStart, tz).endIso)));
}

/** A finished week is a record: its plan can no longer be changed. */
function assertWeekOpen(db: DB, weekStart: string, action: string): void {
  if (nowMs() >= weekEndMs(db, weekStart)) {
    throw new Error(`cannot ${action}: the week of ${weekStart} is over`);
  }
}

/** Same, on the envelope's own clock (categories may differ in timezone). */
function assertEnvelopeWeekOpen(db: DB, key: EnvelopeKey, weekStart: string, action: string): void {
  const { endIso } = envelopeWeekRange(db, key.envelope_type, key.envelope_id, weekStart);
  if (nowMs() >= Date.parse(endIso)) {
    throw new Error(
      `cannot ${action}: the week of ${weekStart} is over for ${key.envelope_type} ${key.envelope_id}`,
    );
  }
}

/**
 * "This week" for one envelope: the local Monday on the envelope's own
 * clock. The shared default (`currentLocalWeekMonday`) is the earliest
 * Monday across categories, which near a boundary is a week that has
 * already ended for an envelope in a later timezone.
 */
export function currentEnvelopeWeekMonday(db: DB, key: EnvelopeKey): string {
  let tz: string;
  if (key.envelope_type === 'project') {
    if (!getProject(db, key.envelope_id)) throw new Error(`project ${key.envelope_id} not found`);
    tz = projectTimezone(db, key.envelope_id);
  } else if (key.envelope_type === 'goal') {
    const goal = getGoal(db, Number(key.envelope_id));
    if (!goal) throw new Error(`goal ${key.envelope_id} not found`);
    tz = projectTimezone(db, goal.project_id);
  } else if (key.envelope_type === 'habit') {
    const habit = getHabit(db, Number(key.envelope_id));
    if (!habit) throw new Error(`habit ${key.envelope_id} not found`);
    tz = habit.timezone || 'UTC';
  } else {
    throw new Error(`invalid envelope_type: ${String(key.envelope_type)}`);
  }
  return currentWeekMonday(nowDate(), tz);
}

// ---------------------------------------------------------------------------
// Habit instances beyond a reduced target.
// ---------------------------------------------------------------------------

export interface SurplusInstance {
  habit_id: number;
  instance_id: number;
  scheduled_start: string;
  skipped: boolean;
}

/**
 * PLANNED instances of a habit in the week beyond `targetCount`
 * (COMPLETE ones count toward the target first). Latest first, so the
 * earliest sessions survive. With `skip`, the not-yet-started ones are
 * skipped; an instance that has already started is only reported.
 *
 * `scheduled_start` is the instance's fixed slot identity: moving a
 * session moves its time entry, not that column. "Started" and the
 * ordering therefore follow the linked entry's start when there is one.
 */
function surplusInstances(
  db: DB,
  habitId: number,
  weekStart: string,
  targetCount: number,
  skip: boolean,
): SurplusInstance[] {
  const { startIso, endIso } = envelopeWeekRange(db, 'habit', String(habitId), weekStart);
  const rows = db
    .prepare(
      `SELECT hi.id, hi.status, hi.scheduled_start,
              COALESCE(te.start_at, hi.scheduled_start) AS starts_at
         FROM habit_instances hi
         LEFT JOIN time_entry te ON te.id = hi.time_entry_id
        WHERE hi.habit_id = ? AND hi.scheduled_start >= ? AND hi.scheduled_start < ?
          AND hi.status IN ('PLANNED', 'COMPLETE')
        ORDER BY starts_at DESC`,
    )
    .all(habitId, startIso, endIso) as {
    id: number;
    status: string;
    scheduled_start: string;
    starts_at: string;
  }[];
  const complete = rows.filter((r) => r.status === 'COMPLETE').length;
  const planned = rows.filter((r) => r.status === 'PLANNED');
  const allowed = Math.max(0, targetCount - complete);
  const extra = planned.slice(0, Math.max(0, planned.length - allowed));
  return extra.map((r) => {
    const future = Date.parse(r.starts_at) > nowMs();
    if (skip && future) skipHabitInstance(db, r.id);
    return {
      habit_id: habitId,
      instance_id: r.id,
      scheduled_start: r.starts_at,
      skipped: skip && future,
    };
  });
}

// ---------------------------------------------------------------------------
// Week modes.
// ---------------------------------------------------------------------------

const round15 = (minutes: number): number => Math.round(minutes / 15) * 15;

export interface EnvelopeKey {
  envelope_type: EnvelopeType;
  envelope_id: string;
}

export interface ModeChange extends EnvelopeKey {
  title: string;
  standing_minutes: number;
  minutes: number;
}

export interface ApplyWeekModeInput {
  week_start: string;
  mode: WeekMode;
  /** Override the configured factor for this call. */
  factor?: number;
  /** Project ids whose ceiling the caller has confirmed may be scaled. */
  confirm_ceilings?: string[];
  /** Also rewrite rows the user set by hand this week. */
  override_manual?: boolean;
  /** Skip not-yet-started habit instances beyond the new target. */
  skip_surplus?: boolean;
  note?: string | null;
}

export interface ApplyWeekModeResult {
  week_start: string;
  mode: WeekMode;
  factor: number;
  changed: ModeChange[];
  /** Mode rows removed because the target is back to standing. */
  restored: (EnvelopeKey & { title: string })[];
  /** Ceilings the mode would scale; nothing was written for them. */
  needs_confirmation: (ModeChange & { billable: boolean })[];
  kept_manual: (EnvelopeKey & { title: string; minutes: number | null })[];
  kept_snoozed: (EnvelopeKey & { title: string })[];
  skipped_no_target: (EnvelopeKey & { title: string })[];
  surplus_instances: SurplusInstance[];
  relocked: boolean;
}

/** What a mode asks of one envelope: minutes, and sessions for a habit. */
function modeTarget(
  db: DB,
  row: EnvelopeRow,
  standing: number,
  factor: number,
): { target: number; targetCount: number | null } {
  // Factor 1 is the standing target itself, whatever its size: no
  // rounding, so `normal` always restores exactly.
  if (factor === 1) return { target: standing, targetCount: null };
  if (row.envelope_type === 'habit') {
    const per = getHabit(db, Number(row.envelope_id))?.duration_minutes ?? 0;
    if (per > 0) {
      const baseCount = Math.round(standing / per);
      const targetCount = factor === 0 ? 0 : Math.max(1, Math.round(baseCount * factor));
      return { target: targetCount * per, targetCount };
    }
  }
  return { target: round15(standing * factor), targetCount: null };
}

/**
 * Apply a week mode in one call. Floors are scaled; ceilings are
 * reported and only scaled when confirmed (an unconfirmed ceiling goes
 * back to its standing target rather than keeping an earlier mode's
 * number); hand-set rows and snoozes are left alone, and a snoozed
 * envelope remembers the mode's number for when it is unsnoozed.
 * Re-applying a different mode rewrites only the rows a mode wrote. If
 * the week's intent was already locked, the envelopes this call
 * changed are re-locked, keeping their original intent beside the new
 * one; everything else keeps the intent it was locked with. A finished
 * week is refused.
 */
export function applyWeekMode(db: DB, input: ApplyWeekModeInput): ApplyWeekModeResult {
  assertMonday(input.week_start);
  if (!WEEK_MODES.includes(input.mode)) {
    throw new Error(`mode must be one of ${WEEK_MODES.join(', ')}, got: ${String(input.mode)}`);
  }
  const factor = input.factor ?? getModeFactors(db)[input.mode];
  if (!Number.isFinite(factor) || factor < 0 || factor > 3) {
    throw new Error(`factor must be a number between 0 and 3, got: ${factor}`);
  }
  assertWeekOpen(db, input.week_start, 'change the week mode');
  const confirmed = new Set(input.confirm_ceilings ?? []);
  const result: ApplyWeekModeResult = {
    week_start: input.week_start,
    mode: input.mode,
    factor,
    changed: [],
    restored: [],
    needs_confirmation: [],
    kept_manual: [],
    kept_snoozed: [],
    skipped_no_target: [],
    surplus_instances: [],
    relocked: false,
  };
  const touched: EnvelopeKey[] = [];
  const setPrior = db.prepare(
    `UPDATE assignments SET prior_minutes = ?, prior_origin = ?, prior_note = ?
      WHERE envelope_type = ? AND envelope_id = ? AND week_start = ?`,
  );
  const getPrior = db.prepare(
    `SELECT prior_origin FROM assignments
      WHERE envelope_type = ? AND envelope_id = ? AND week_start = ?`,
  );

  const tx = db.transaction(() => {
    for (const row of getEnvelopes(db, input.week_start)) {
      const key = { envelope_type: row.envelope_type, envelope_id: row.envelope_id };
      const titled = { ...key, title: row.title };
      const standing = row.standing_minutes;
      const isCeiling = row.direction === 'ceiling';
      const mayScale = !isCeiling || confirmed.has(row.envelope_id);

      if (row.assignment_origin === 'snooze') {
        result.kept_snoozed.push(titled);
        // Keep what the snooze remembers in step with the mode, so an
        // unsnooze lands on this week's number, not an earlier mode's.
        const prior = getPrior.get(key.envelope_type, key.envelope_id, input.week_start) as
          | { prior_origin: AssignmentOrigin | null }
          | undefined;
        const priorOrigin = prior?.prior_origin ?? null;
        if (standing === null || (priorOrigin === 'manual' && !input.override_manual)) continue;
        const { target } = modeTarget(db, row, standing, factor);
        if (target !== standing && mayScale) {
          setPrior.run(target, 'mode', `mode:${input.mode}`, key.envelope_type, key.envelope_id, input.week_start);
        } else if (priorOrigin !== null) {
          setPrior.run(null, null, null, key.envelope_type, key.envelope_id, input.week_start);
        }
        continue;
      }
      if (row.assignment_origin === 'manual' && !input.override_manual) {
        result.kept_manual.push({ ...titled, minutes: row.assigned });
        continue;
      }
      if (standing === null) {
        result.skipped_no_target.push(titled);
        continue;
      }

      const { target, targetCount } = modeTarget(db, row, standing, factor);
      const change: ModeChange = { ...titled, standing_minutes: standing, minutes: target };

      if (target === standing) {
        // Back to standing: drop the row a mode (or, with override, the user) wrote.
        if (row.assignment_origin !== null) {
          clearWeekAssignment(db, row.envelope_type, row.envelope_id, input.week_start);
          result.restored.push(titled);
          touched.push(key);
        }
      } else if (!mayScale) {
        // An unconfirmed ceiling must not keep an earlier mode's number
        // while the plan says otherwise: back to standing, and ask.
        if (row.assignment_origin === 'mode') {
          clearWeekAssignment(db, row.envelope_type, row.envelope_id, input.week_start);
          result.restored.push(titled);
          touched.push(key);
        }
        result.needs_confirmation.push({ ...change, billable: row.billable });
        continue;
      } else {
        assignHours(db, {
          ...key,
          week_start: input.week_start,
          minutes: target,
          note: `mode:${input.mode}`,
          origin: 'mode',
        });
        result.changed.push(change);
        touched.push(key);
      }
      if (targetCount !== null) {
        result.surplus_instances.push(
          ...surplusInstances(
            db,
            Number(row.envelope_id),
            input.week_start,
            targetCount,
            input.skip_surplus === true,
          ),
        );
      }
    }
    upsertPlanMode(db, input.week_start, input.mode, factor, input.note ?? null);
    if (getWeekPlan(db, input.week_start)?.locked_at && touched.length > 0) {
      lockWeekIntent(db, input.week_start, { relock: true, only: touched });
      result.relocked = true;
    }
  });
  tx();
  return result;
}

// ---------------------------------------------------------------------------
// Snooze: a one-week skip of one envelope.
// ---------------------------------------------------------------------------

export interface SnoozeResult {
  week_start: string;
  envelope_type: EnvelopeType;
  envelope_id: string;
  /** Activities snoozed with a floor umbrella (read-time cascade). */
  cascades_to: (EnvelopeKey & { title: string })[];
  /** Planned habit instances still on the grid this week. */
  surplus_instances: SurplusInstance[];
  relocked: boolean;
}

/** Goals and habits under a floor project (its activities). */
function activitiesOf(db: DB, key: EnvelopeKey, weekStart: string): (EnvelopeKey & { title: string })[] {
  if (key.envelope_type !== 'project') return [];
  return getEnvelopes(db, weekStart)
    .filter((r) => r.umbrella_id === key.envelope_id)
    .map((r) => ({ envelope_type: r.envelope_type, envelope_id: r.envelope_id, title: r.title }));
}

/**
 * Snooze one envelope for one week: it asks zero and is not counted
 * as missed. The row belongs to that week only, so the snooze ends at
 * the week boundary without anyone undoing it. Snoozing an activity
 * leaves its umbrella's total alone; snoozing a floor umbrella snoozes
 * its activities for the week. The row it replaces (a hand-set or mode
 * number) is remembered and comes back on unsnooze. A week that is
 * already over for the envelope is refused.
 */
export function snoozeEnvelope(
  db: DB,
  input: EnvelopeKey & { week_start: string; note?: string | null; skip_surplus?: boolean },
): SnoozeResult {
  assertMonday(input.week_start);
  const key: EnvelopeKey = { envelope_type: input.envelope_type, envelope_id: input.envelope_id };
  let surplus: SurplusInstance[] = [];
  let relocked = false;
  let cascades: SnoozeResult['cascades_to'] = [];
  db.transaction(() => {
    assignHours(db, {
      envelope_type: input.envelope_type,
      envelope_id: input.envelope_id,
      week_start: input.week_start,
      minutes: null,
      note: input.note ?? null,
      origin: 'snooze',
    });
    // After assignHours, which has verified the envelope exists.
    assertEnvelopeWeekOpen(db, key, input.week_start, 'snooze');
    if (input.envelope_type === 'habit') {
      surplus = surplusInstances(
        db,
        Number(input.envelope_id),
        input.week_start,
        0,
        input.skip_surplus === true,
      );
    }
    cascades = activitiesOf(db, key, input.week_start);
    if (getWeekPlan(db, input.week_start)?.locked_at) {
      lockWeekIntent(db, input.week_start, { relock: true, only: [key, ...cascades] });
      relocked = true;
    }
  })();
  return {
    week_start: input.week_start,
    envelope_type: input.envelope_type,
    envelope_id: input.envelope_id,
    cascades_to: cascades,
    surplus_instances: surplus,
    relocked,
  };
}

/**
 * Undo a snooze. The row the snooze replaced comes back (a light
 * week's number stays light); with nothing remembered the standing
 * target applies again. Refuses a funded row.
 */
export function unsnoozeEnvelope(
  db: DB,
  input: EnvelopeKey & { week_start: string },
): { cleared: boolean; relocked: boolean; restored_minutes: number | null } {
  assertMonday(input.week_start);
  const key: EnvelopeKey = { envelope_type: input.envelope_type, envelope_id: input.envelope_id };
  const row = db
    .prepare(
      `SELECT minutes, prior_minutes, prior_origin, prior_note FROM assignments
        WHERE envelope_type = ? AND envelope_id = ? AND week_start = ?`,
    )
    .get(input.envelope_type, input.envelope_id, input.week_start) as
    | {
        minutes: number | null;
        prior_minutes: number | null;
        prior_origin: AssignmentOrigin | null;
        prior_note: string | null;
      }
    | undefined;
  if (row === undefined) return { cleared: false, relocked: false, restored_minutes: null };
  if (row.minutes !== null) {
    throw new Error(
      `${input.envelope_type} ${input.envelope_id} is not snoozed for ${input.week_start} ` +
        `(it has ${row.minutes}m assigned)`,
    );
  }
  assertEnvelopeWeekOpen(db, key, input.week_start, 'unsnooze');
  let relocked = false;
  const restore = row.prior_origin !== null && row.prior_minutes !== null;
  db.transaction(() => {
    if (restore) {
      db.prepare(
        `UPDATE assignments
            SET minutes = prior_minutes, origin = prior_origin, note = prior_note,
                prior_minutes = NULL, prior_origin = NULL, prior_note = NULL, updated_at = ?
          WHERE envelope_type = ? AND envelope_id = ? AND week_start = ?`,
      ).run(now(), input.envelope_type, input.envelope_id, input.week_start);
    } else {
      clearWeekAssignment(db, input.envelope_type, input.envelope_id, input.week_start);
    }
    if (getWeekPlan(db, input.week_start)?.locked_at) {
      lockWeekIntent(db, input.week_start, {
        relock: true,
        only: [key, ...activitiesOf(db, key, input.week_start)],
      });
      relocked = true;
    }
  })();
  return { cleared: true, relocked, restored_minutes: restore ? row.prior_minutes : null };
}

// ---------------------------------------------------------------------------
// Standing targets.
// ---------------------------------------------------------------------------

export interface SetStandingTargetResult extends EnvelopeKey {
  previous_minutes: number | null;
  minutes: number | null;
  effective_week: string;
}

/**
 * Change an envelope's standing target in one call and record it in
 * `target_history`. Project: its standing row (NULL = uncapped).
 * Weekly-refill goal: its target. Habit: a standing row that replaces
 * the frequency ask (NULL restores it). A by-date goal is refused:
 * its ask is paced from target and due date.
 */
export function setStandingTarget(
  db: DB,
  input: EnvelopeKey & { minutes: number | null; note?: string | null; effective_week?: string },
): SetStandingTargetResult {
  const { envelope_type: type, envelope_id: id, minutes } = input;
  if (minutes !== null && (!Number.isInteger(minutes) || minutes < 0)) {
    throw new Error(`minutes must be a non-negative integer or null, got: ${minutes}`);
  }
  const thisWeek = currentLocalWeekMonday(db);
  const effective = input.effective_week ?? thisWeek;
  assertMonday(effective, 'effective_week');
  // The standing row changes now, so the change cannot be dated later
  // than now: the weeks in between would be judged against the wrong
  // number. Backdating is allowed.
  if (effective > thisWeek) {
    throw new Error(
      `effective_week ${effective} is in the future; a standing target changes from the ` +
        `current week (${thisWeek}). For one week only, use assign_hours or set_week_mode.`,
    );
  }
  let previous: number | null = null;
  db.transaction(() => {
    if (type === 'project') {
      if (!getProject(db, id)) throw new Error(`project ${id} not found`);
      previous = getStandingProjectMinutes(db, id);
      setStandingProjectMinutes(db, id, minutes);
    } else if (type === 'goal') {
      const goal = getGoal(db, Number(id));
      if (!goal) throw new Error(`goal ${id} not found`);
      if (goal.due !== null) {
        throw new Error(
          `goal ${id} is paced toward ${goal.due}; change its target or due date with update_goal`,
        );
      }
      if (minutes === null || minutes === 0) {
        throw new Error(`a goal needs a positive target; deactivate goal ${id} instead`);
      }
      previous = goal.target_minutes;
      // updateGoal records the change in target_history.
      updateGoal(db, goal.id, { target_minutes: minutes }, { note: input.note ?? null, effective_week: effective });
    } else if (type === 'habit') {
      const habit = getHabit(db, Number(id));
      if (!habit) throw new Error(`habit ${id} not found`);
      const row = db
        .prepare(
          `SELECT minutes FROM assignments
            WHERE envelope_type = 'habit' AND envelope_id = ? AND week_start = 'standing'`,
        )
        .get(id) as { minutes: number | null } | undefined;
      previous = row?.minutes ?? null;
      setStandingMinutes(db, 'habit', id, minutes);
    } else {
      throw new Error(`invalid envelope_type: ${String(type)}`);
    }
    if (type !== 'goal' && previous !== minutes) {
      recordTargetChange(db, type, id, minutes, input.note ?? null, effective, previous);
    }
  })();
  return { envelope_type: type, envelope_id: id, previous_minutes: previous, minutes, effective_week: effective };
}

// ---------------------------------------------------------------------------
// Kept week: lock, summary, history.
// ---------------------------------------------------------------------------

export interface WeekIntent extends EnvelopeKey {
  week_start: string;
  title: string;
  direction: 'ceiling' | 'floor';
  original_minutes: number | null;
  intended_minutes: number | null;
  snoozed: number;
}

function intentOf(row: EnvelopeRow): { minutes: number | null; snoozed: boolean } {
  const snoozed = row.funding === 'snoozed';
  return { minutes: snoozed ? null : row.assigned, snoozed };
}

export interface LockResult {
  plan: WeekPlan;
  intents: WeekIntent[];
  /** True when the week was already locked and `relock` was not set. */
  already_locked: boolean;
}

/**
 * Snapshot the week's intent: one row per active envelope, after any
 * mode or snooze. A second call is a no-op unless `relock` is set.
 *
 * A re-lock counts as a revision and keeps each envelope's original
 * intent beside the new one. With `only`, just those envelopes are
 * revised (what a mode or snooze call actually changed); every other
 * envelope keeps the intent it was locked with, so an edit made by
 * hand after the lock is never folded in by an unrelated call.
 * Envelopes created since the lock get their first intent row. A
 * finished week cannot be locked or re-locked.
 */
export function lockWeekIntent(
  db: DB,
  weekStart: string,
  opts: { relock?: boolean; only?: EnvelopeKey[] } = {},
): LockResult {
  assertMonday(weekStart);
  const existing = getWeekPlan(db, weekStart);
  const listIntents = (): WeekIntent[] =>
    db
      .prepare(
        'SELECT * FROM week_intents WHERE week_start = ? ORDER BY envelope_type, envelope_id',
      )
      .all(weekStart) as WeekIntent[];
  if (existing?.locked_at && !opts.relock) {
    return { plan: existing, intents: listIntents(), already_locked: true };
  }
  assertWeekOpen(db, weekStart, existing?.locked_at ? 're-lock the week' : 'lock the week');
  const only = opts.only ? new Set(opts.only.map((k) => `${k.envelope_type}:${k.envelope_id}`)) : null;
  db.transaction(() => {
    const stamp = now();
    if (!existing) {
      db.prepare(
        `INSERT INTO week_plans (week_start, mode, factor, updated_at) VALUES (?, 'normal', 1, ?)`,
      ).run(weekStart, stamp);
    }
    const firstLock = !existing?.locked_at;
    const values = `(week_start, envelope_type, envelope_id, title, direction,
          original_minutes, intended_minutes, snoozed)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?)
       ON CONFLICT(week_start, envelope_type, envelope_id)`;
    const revise = db.prepare(
      `INSERT INTO week_intents ${values} DO UPDATE SET
         title = excluded.title, direction = excluded.direction,
         intended_minutes = excluded.intended_minutes, snoozed = excluded.snoozed`,
    );
    const addIfNew = db.prepare(`INSERT INTO week_intents ${values} DO NOTHING`);
    for (const row of getEnvelopes(db, weekStart)) {
      const intent = intentOf(row);
      const scoped = firstLock || only === null || only.has(`${row.envelope_type}:${row.envelope_id}`);
      (scoped ? revise : addIfNew).run(
        weekStart,
        row.envelope_type,
        row.envelope_id,
        row.title,
        row.direction,
        intent.minutes,
        intent.minutes,
        intent.snoozed ? 1 : 0,
      );
    }
    if (firstLock) {
      db.prepare('UPDATE week_plans SET locked_at = ?, updated_at = ? WHERE week_start = ?').run(
        stamp,
        stamp,
        weekStart,
      );
    } else {
      db.prepare(
        `UPDATE week_plans SET relocked_at = ?, revisions = revisions + 1, updated_at = ?
          WHERE week_start = ?`,
      ).run(stamp, stamp, weekStart);
    }
  })();
  return { plan: getWeekPlan(db, weekStart) as WeekPlan, intents: listIntents(), already_locked: false };
}

export type KeptStatus =
  | 'kept'
  | 'missed'
  | 'over'
  | 'snoozed'
  | 'no_target'
  | 'inactive'
  /** An unlocked past week whose target at the time was never recorded. */
  | 'no_record';

export interface EnvelopeSummary extends EnvelopeKey {
  title: string;
  direction: 'ceiling' | 'floor';
  intended_minutes: number | null;
  /** The first lock's intent, when the plan was revised afterwards. */
  original_minutes: number | null;
  did_minutes: number | null;
  status: KeptStatus;
  line: string;
}

export interface WeekSummary {
  week_start: string;
  mode: WeekMode;
  locked: boolean;
  revisions: number;
  /** The week has not ended yet in every category's timezone. */
  in_progress: boolean;
  /** NULL when no envelope had a target to keep. */
  kept: boolean | null;
  counted: number;
  kept_count: number;
  envelopes: EnvelopeSummary[];
  line: string;
}

function fmtHours(minutes: number): string {
  const h = minutes / 60;
  return `${Number.isInteger(h) ? h : Number(h.toFixed(2))}h`;
}

/** When an envelope was created, or NaN when unknown. */
function envelopeCreatedMs(db: DB, key: EnvelopeKey): number {
  const created =
    key.envelope_type === 'project'
      ? getProject(db, key.envelope_id)?.created_at
      : key.envelope_type === 'goal'
        ? getGoal(db, Number(key.envelope_id))?.created_at
        : getHabit(db, Number(key.envelope_id))?.created_at;
  if (!created) return NaN;
  // Canonical stamps are ISO with Z; SQL-default ones are 'YYYY-MM-DD HH:MM:SS' UTC.
  const iso = /[zZ]|[+-]\d\d:?\d\d$/.test(created) ? created : `${created.replace(' ', 'T')}Z`;
  return Date.parse(iso);
}

/**
 * "You set out to do X and did Y." Compares the locked intent with
 * confirmed time, per envelope and for the week.
 *
 * A week that was never locked reports `locked: false` and is judged
 * against its week rows, else the standing target. For a past week
 * that is the target in force then (`target_history`): an envelope
 * with no recorded change has had its current target all along; one
 * whose history starts after that week has no recorded intent for it
 * (`no_record`, not kept or missed); one that did not exist yet is
 * left out. Snoozed, untargeted and unrecorded envelopes are excluded
 * from the verdict.
 */
export function getWeekSummary(db: DB, weekStart: string): WeekSummary {
  assertMonday(weekStart);
  const plan = getWeekPlan(db, weekStart);
  const locked = Boolean(plan?.locked_at);
  const rows = getEnvelopes(db, weekStart);
  const rowOf = new Map(rows.map((r) => [`${r.envelope_type}:${r.envelope_id}`, r]));

  type Intent = {
    key: EnvelopeKey;
    title: string;
    direction: 'ceiling' | 'floor';
    intended: number | null;
    original: number | null;
    snoozed: boolean;
    unrecorded?: boolean;
  };
  let intents: Intent[];
  if (locked) {
    intents = (
      db
        .prepare(
          'SELECT * FROM week_intents WHERE week_start = ? ORDER BY envelope_type, envelope_id',
        )
        .all(weekStart) as WeekIntent[]
    ).map((i) => ({
      key: { envelope_type: i.envelope_type, envelope_id: i.envelope_id },
      title: i.title,
      direction: i.direction,
      intended: i.intended_minutes,
      original: i.original_minutes,
      snoozed: i.snoozed === 1,
    }));
  } else {
    const past = weekStart < currentLocalWeekMonday(db);
    intents = [];
    for (const row of rows) {
      const key = { envelope_type: row.envelope_type, envelope_id: row.envelope_id };
      const { minutes, snoozed } = intentOf(row);
      let intended = minutes;
      let unrecorded = false;
      if (past) {
        // Not created until after that week ended: nothing to judge.
        const createdMs = envelopeCreatedMs(db, key);
        const { endIso } = envelopeWeekRange(db, row.envelope_type, row.envelope_id, weekStart);
        if (!Number.isNaN(createdMs) && createdMs >= Date.parse(endIso)) continue;
        // No explicit row that week: the standing target in force then.
        if (!snoozed && row.assignment_origin === null) {
          const then = standingTargetAt(db, row.envelope_type, row.envelope_id, weekStart);
          if (then !== undefined) {
            // NULL: a project had no target; a goal or habit had no
            // standing row, so its derived ask applied.
            intended =
              then !== null || row.envelope_type === 'project'
                ? then
                : derivedAsk(db, row.envelope_type, row.envelope_id, weekStart);
          } else if (hasTargetHistory(db, row.envelope_type, row.envelope_id)) {
            unrecorded = true;
          }
        }
      }
      intents.push({
        key,
        title: row.title,
        direction: row.direction,
        intended,
        original: intended,
        snoozed,
        unrecorded,
      });
    }
  }

  const envelopes: EnvelopeSummary[] = intents.map((intent) => {
    const row = rowOf.get(`${intent.key.envelope_type}:${intent.key.envelope_id}`);
    const did = row ? row.activity.confirmed_minutes : null;
    let status: KeptStatus;
    let line: string;
    if (intent.snoozed) {
      status = 'snoozed';
      line = 'Snoozed this week.';
    } else if (did === null) {
      status = 'inactive';
      line = 'No longer active.';
    } else if (intent.unrecorded) {
      status = 'no_record';
      line = `No recorded intent for this week; did ${fmtHours(did)}.`;
    } else if (intent.intended === null || (intent.direction === 'floor' && intent.intended === 0)) {
      status = 'no_target';
      line = `No target; did ${fmtHours(did)}.`;
    } else if (intent.direction === 'floor') {
      status = did >= intent.intended ? 'kept' : 'missed';
      line =
        `Set out to do ${fmtHours(intent.intended)}, did ${fmtHours(did)}. ` +
        (status === 'kept' ? 'Kept.' : `${fmtHours(intent.intended - did)} short.`);
    } else {
      status = did <= intent.intended ? 'kept' : 'over';
      line =
        `Set a limit of ${fmtHours(intent.intended)}, did ${fmtHours(did)}. ` +
        (status === 'kept' ? 'Kept.' : `${fmtHours(did - intent.intended)} over.`);
    }
    return {
      ...intent.key,
      title: intent.title,
      direction: intent.direction,
      intended_minutes: intent.intended,
      original_minutes: intent.original,
      did_minutes: did,
      status,
      line,
    };
  });

  const countedRows = envelopes.filter((e) => ['kept', 'missed', 'over'].includes(e.status));
  const keptCount = countedRows.filter((e) => e.status === 'kept').length;
  const kept = countedRows.length === 0 ? null : keptCount === countedRows.length;
  const inProgress = nowMs() < weekEndMs(db, weekStart);
  const mode = plan?.mode ?? 'normal';
  const modeText = mode === 'normal' ? '' : ` on a ${mode} week`;
  let line: string;
  if (kept === null) line = 'Nothing had a target this week.';
  else if (inProgress) line = `${keptCount} of ${countedRows.length} kept so far${modeText}.`;
  else if (kept) line = `Week kept${modeText}: ${keptCount} of ${countedRows.length}.`;
  else line = `Week not kept${modeText}: ${keptCount} of ${countedRows.length}.`;
  if ((plan?.revisions ?? 0) > 0) line += ` The plan changed ${plan?.revisions} time(s) after it was locked.`;

  return {
    week_start: weekStart,
    mode,
    locked,
    revisions: plan?.revisions ?? 0,
    in_progress: inProgress,
    kept,
    counted: countedRows.length,
    kept_count: keptCount,
    envelopes,
    line,
  };
}

export interface KeptWeeks {
  weeks: {
    week_start: string;
    mode: WeekMode;
    locked: boolean;
    kept: boolean | null;
    kept_count: number;
    counted: number;
  }[];
  total: number;
  kept: number;
  by_mode: Record<WeekMode, { total: number; kept: number }>;
  line: string;
}

/**
 * Kept-week history over the last `weeks` completed weeks (default
 * 12), ending at `until` (default: the week before the current one).
 * Weeks with nothing to keep are listed but not counted.
 */
export function getKeptWeeks(db: DB, opts: { weeks?: number; until?: string } = {}): KeptWeeks {
  const n = opts.weeks ?? 12;
  if (!Number.isInteger(n) || n < 1 || n > 104) {
    throw new Error(`weeks must be an integer between 1 and 104, got: ${n}`);
  }
  const until = opts.until ?? addDays(currentLocalWeekMonday(db), -7);
  assertMonday(until, 'until');
  const by_mode = Object.fromEntries(
    WEEK_MODES.map((m) => [m, { total: 0, kept: 0 }]),
  ) as KeptWeeks['by_mode'];
  const weeks: KeptWeeks['weeks'] = [];
  for (let i = 0; i < n; i++) {
    const summary = getWeekSummary(db, addDays(until, -7 * i));
    weeks.push({
      week_start: summary.week_start,
      mode: summary.mode,
      locked: summary.locked,
      kept: summary.kept,
      kept_count: summary.kept_count,
      counted: summary.counted,
    });
    if (summary.kept !== null) {
      by_mode[summary.mode].total += 1;
      if (summary.kept) by_mode[summary.mode].kept += 1;
    }
  }
  const counted = weeks.filter((w) => w.kept !== null);
  const keptN = counted.filter((w) => w.kept).length;
  const chosen = (['light', 'perfect', 'ambitious'] as WeekMode[])
    .filter((m) => by_mode[m].total > 0)
    .map((m) => `${by_mode[m].total} ${m}`);
  const line =
    counted.length === 0
      ? 'No weeks with a target in this range.'
      : `Kept ${keptN} of the last ${counted.length} weeks` +
        (chosen.length ? `; by choice: ${chosen.join(', ')}.` : '.');
  return { weeks, total: counted.length, kept: keptN, by_mode, line };
}
