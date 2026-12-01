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
  envelopeWeekRange,
  getEnvelopes,
  type EnvelopeRow,
  type EnvelopeType,
} from './assignments.js';
import { currentLocalWeekMonday, listCategories } from './categories.js';
import { now, nowMs } from './clock.js';
import { addDays, weekRange } from './day-range.js';
import { assertMonday, getGoal, updateGoal } from './goals.js';
import { getHabit, skipHabitInstance } from './habits.js';
import { getProject } from './projects.js';
import {
  getStandingProjectMinutes,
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
      `SELECT id, status, scheduled_start FROM habit_instances
        WHERE habit_id = ? AND scheduled_start >= ? AND scheduled_start < ?
          AND status IN ('PLANNED', 'COMPLETE')
        ORDER BY scheduled_start DESC`,
    )
    .all(habitId, startIso, endIso) as { id: number; status: string; scheduled_start: string }[];
  const complete = rows.filter((r) => r.status === 'COMPLETE').length;
  const planned = rows.filter((r) => r.status === 'PLANNED');
  const allowed = Math.max(0, targetCount - complete);
  const extra = planned.slice(0, Math.max(0, planned.length - allowed));
  return extra.map((r) => {
    const future = Date.parse(r.scheduled_start) > nowMs();
    if (skip && future) skipHabitInstance(db, r.id);
    return {
      habit_id: habitId,
      instance_id: r.id,
      scheduled_start: r.scheduled_start,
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

/**
 * Apply a week mode in one call. Floors are scaled; ceilings are
 * reported and only scaled when confirmed; hand-set rows and snoozes
 * are left alone. Re-applying a different mode rewrites only the rows
 * a mode wrote. If the week's intent was already locked it is
 * re-locked, keeping the original intent beside the new one.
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

  const tx = db.transaction(() => {
    for (const row of getEnvelopes(db, input.week_start)) {
      const key = { envelope_type: row.envelope_type, envelope_id: row.envelope_id };
      const titled = { ...key, title: row.title };
      if (row.assignment_origin === 'snooze') {
        result.kept_snoozed.push(titled);
        continue;
      }
      if (row.assignment_origin === 'manual' && !input.override_manual) {
        result.kept_manual.push({ ...titled, minutes: row.assigned });
        continue;
      }
      const standing = row.standing_minutes;
      if (standing === null) {
        result.skipped_no_target.push(titled);
        continue;
      }

      let target = round15(standing * factor);
      let targetCount: number | null = null;
      if (row.envelope_type === 'habit') {
        const per = getHabit(db, Number(row.envelope_id))?.duration_minutes ?? 0;
        if (per > 0) {
          const baseCount = Math.round(standing / per);
          targetCount = factor === 0 ? 0 : Math.max(1, Math.round(baseCount * factor));
          target = targetCount * per;
        }
      }
      const change: ModeChange = { ...titled, standing_minutes: standing, minutes: target };

      const isCeiling = row.direction === 'ceiling';
      if (target === standing) {
        // Back to standing: drop the row a mode (or, with override, the user) wrote.
        if (row.assignment_origin !== null) {
          clearWeekAssignment(db, row.envelope_type, row.envelope_id, input.week_start);
          result.restored.push(titled);
        }
      } else if (isCeiling && !confirmed.has(row.envelope_id)) {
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
    if (getWeekPlan(db, input.week_start)?.locked_at) {
      lockWeekIntent(db, input.week_start, { relock: true });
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

/**
 * Snooze one envelope for one week: it asks zero and is not counted
 * as missed. The row belongs to that week only, so the snooze ends at
 * the week boundary without anyone undoing it. Snoozing an activity
 * leaves its umbrella's total alone; snoozing a floor umbrella snoozes
 * its activities for the week.
 */
export function snoozeEnvelope(
  db: DB,
  input: EnvelopeKey & { week_start: string; note?: string | null; skip_surplus?: boolean },
): SnoozeResult {
  assertMonday(input.week_start);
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
    if (input.envelope_type === 'habit') {
      surplus = surplusInstances(
        db,
        Number(input.envelope_id),
        input.week_start,
        0,
        input.skip_surplus === true,
      );
    }
    if (input.envelope_type === 'project') {
      cascades = getEnvelopes(db, input.week_start)
        .filter((r) => r.umbrella_id === input.envelope_id)
        .map((r) => ({ envelope_type: r.envelope_type, envelope_id: r.envelope_id, title: r.title }));
    }
    if (getWeekPlan(db, input.week_start)?.locked_at) {
      lockWeekIntent(db, input.week_start, { relock: true });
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

/** Undo a snooze: the standing target applies again. Refuses a funded row. */
export function unsnoozeEnvelope(
  db: DB,
  input: EnvelopeKey & { week_start: string },
): { cleared: boolean; relocked: boolean } {
  assertMonday(input.week_start);
  const row = db
    .prepare(
      `SELECT minutes FROM assignments
        WHERE envelope_type = ? AND envelope_id = ? AND week_start = ?`,
    )
    .get(input.envelope_type, input.envelope_id, input.week_start) as
    | { minutes: number | null }
    | undefined;
  if (row === undefined) return { cleared: false, relocked: false };
  if (row.minutes !== null) {
    throw new Error(
      `${input.envelope_type} ${input.envelope_id} is not snoozed for ${input.week_start} ` +
        `(it has ${row.minutes}m assigned)`,
    );
  }
  let relocked = false;
  db.transaction(() => {
    clearWeekAssignment(db, input.envelope_type, input.envelope_id, input.week_start);
    if (getWeekPlan(db, input.week_start)?.locked_at) {
      lockWeekIntent(db, input.week_start, { relock: true });
      relocked = true;
    }
  })();
  return { cleared: true, relocked };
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
  const effective = input.effective_week ?? currentLocalWeekMonday(db);
  assertMonday(effective, 'effective_week');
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
      updateGoal(db, goal.id, { target_minutes: minutes });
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
    recordTargetChange(db, type, id, minutes, input.note ?? null, effective);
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
 * mode or snooze. A second call is a no-op unless `relock` is set; a
 * re-lock updates the intent, keeps the original, and counts as a
 * revision so the summary can say the plan moved.
 */
export function lockWeekIntent(
  db: DB,
  weekStart: string,
  opts: { relock?: boolean } = {},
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
  db.transaction(() => {
    const stamp = now();
    if (!existing) {
      db.prepare(
        `INSERT INTO week_plans (week_start, mode, factor, updated_at) VALUES (?, 'normal', 1, ?)`,
      ).run(weekStart, stamp);
    }
    const firstLock = !existing?.locked_at;
    const upsert = db.prepare(
      `INSERT INTO week_intents
         (week_start, envelope_type, envelope_id, title, direction,
          original_minutes, intended_minutes, snoozed)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?)
       ON CONFLICT(week_start, envelope_type, envelope_id) DO UPDATE SET
         title = excluded.title, direction = excluded.direction,
         intended_minutes = excluded.intended_minutes, snoozed = excluded.snoozed`,
    );
    for (const row of getEnvelopes(db, weekStart)) {
      const intent = intentOf(row);
      upsert.run(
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

export type KeptStatus = 'kept' | 'missed' | 'over' | 'snoozed' | 'no_target' | 'inactive';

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

function weekEndMs(db: DB, weekStart: string): number {
  const zones = listCategories(db).map((c) => c.timezone || 'UTC');
  if (zones.length === 0) zones.push('UTC');
  return Math.max(...zones.map((tz) => Date.parse(weekRange(weekStart, tz).endIso)));
}

/**
 * "You set out to do X and did Y." Compares the locked intent with
 * confirmed time, per envelope and for the week. A week that was never
 * locked is judged against its week rows, else the standing target in
 * force that week (`target_history`), and reports `locked: false`.
 * Snoozed and untargeted envelopes are excluded from the verdict.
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
    intents = rows.map((row) => {
      const { minutes, snoozed } = intentOf(row);
      let intended = minutes;
      // No explicit row that week: judge against the standing target
      // in force then, when history knows it.
      if (!snoozed && row.assignment_origin === null) {
        const then = standingTargetAt(db, row.envelope_type, row.envelope_id, weekStart);
        if (then !== undefined) intended = then;
      }
      return {
        key: { envelope_type: row.envelope_type, envelope_id: row.envelope_id },
        title: row.title,
        direction: row.direction,
        intended,
        original: intended,
        snoozed,
      };
    });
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
