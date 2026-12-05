/**
 * GUI write operations (#24, #86).
 *
 * One function per write endpoint in `server.ts`, each a thin,
 * unit-testable wrapper over the same core functions the MCP tools
 * use — the GUI never grows its own mutation logic, so the two
 * surfaces cannot drift. Every function takes the per-request `db`
 * (the GUI server opens a fresh connection per request for
 * cross-process visibility) and returns the refreshed row(s) the
 * client needs to reconcile its optimistic state.
 *
 * Known pre-existing gap, accepted here as in the MCP layer: moving
 * a placement does not update the linked calendar event
 * (`moveTimeEntry` never touches the CalendarClient). Fine under
 * `LocalCalendarClient`, the production default.
 */
import type { DB } from '../db/connection.js';
import { now } from '../clock.js';
import type { CalendarClient } from '../calendar/index.js';
import {
  placeTask,
  unplaceTask,
  placeGoalBlock,
  placeEnvelopeBlock,
  type PlaceTaskResult,
  type UnplaceTaskResult,
} from '../placement.js';
import { notePlacedEntry } from '../supply.js';
import { recordEntityWrite } from '../observability/spans.js';
import {
  confirmTimeEntry,
  insertTimeEntry,
  skipTimeEntry,
  type TimeEntryRow,
} from '../time-entry.js';
import { completeTask } from '../time-log.js';
import { getTask, updateTask, type Task, type TaskStatus } from '../tasks.js';
import {
  completeHabitInstance,
  getHabit,
  moveHabitInstance,
  moveEntryRespectingHabit,
  placeHabitInstance,
  unplaceHabitInstance,
  skipHabitInstance,
  type HabitInstance,
} from '../habits.js';
import {
  assignHours,
  pullHours,
  type Assignment,
  type AssignHoursInput,
  type EnvelopeMove,
  type PullHoursInput,
} from '../assignments.js';
import {
  applyWeekMode,
  getModeFactors,
  getWeekPlan,
  getWeekSummary,
  lockWeekIntent,
  snoozeEnvelope,
  unsnoozeEnvelope,
  WEEK_MODES,
  type ApplyWeekModeResult,
  type EnvelopeKey,
  type LockResult,
  type SnoozeResult,
  type WeekMode,
  type WeekSummary,
} from '../week-plan.js';
import { TASK_PLACEMENT_SOURCES_SQL } from '../time-entry-sources.js';

function getEntry(db: DB, id: number): TimeEntryRow {
  const row = db
    .prepare(`SELECT * FROM time_entry WHERE id = ?`)
    .get(id) as TimeEntryRow | undefined;
  if (!row) throw new Error(`time_entry ${id} not found`);
  return row;
}

export async function guiPlace(
  db: DB,
  calendar: CalendarClient,
  args: { task_id: number; start: string; end?: string },
): Promise<PlaceTaskResult & { note?: string }> {
  const result = await placeTask(db, calendar, args);
  // Same informational out-of-window/over-block note the MCP tool
  // returns — never a gate, the placement already happened.
  const note = notePlacedEntry(db, result.time_entry_id);
  return note ? { ...result, note } : result;
}

/**
 * Place a block against a goal's bucket (same core as the
 * `place_goal_block` MCP tool). No calendar event — goal blocks live
 * only on the grid until confirmed.
 */
export function guiPlaceGoal(
  db: DB,
  args: { goal_id: number; start: string; duration_minutes?: number; end?: string },
): { entry: TimeEntryRow; note?: string } {
  const result = placeGoalBlock(db, args);
  const note = notePlacedEntry(db, result.entry.id);
  return note ? { ...result, note } : result;
}

export function guiMove(
  db: DB,
  id: number,
  args: { start: string; end?: string },
): { placement: TimeEntryRow } {
  moveEntryRespectingHabit(db, id, args.start, { newEnd: args.end });
  return { placement: getEntry(db, id) };
}

export function guiConfirm(
  db: DB,
  id: number,
  args: { actual_minutes?: number | null; notes?: string | null },
): { time_entry: TimeEntryRow } {
  confirmTimeEntry(db, id, args);
  return { time_entry: getEntry(db, id) };
}

export function guiSkip(
  db: DB,
  id: number,
): { deleted: { task_id: number | null; start_at: string; end_at: string } } {
  const row = getEntry(db, id);
  skipTimeEntry(db, id);
  // Returned so the undo toast can re-place the task at the same slot.
  return {
    deleted: { task_id: row.task_id, start_at: row.start_at, end_at: row.end_at },
  };
}

export async function guiUnplace(
  db: DB,
  calendar: CalendarClient,
  taskId: number,
): Promise<UnplaceTaskResult> {
  return unplaceTask(db, calendar, taskId);
}

export async function guiComplete(
  db: DB,
  calendar: CalendarClient,
  taskId: number,
): Promise<{ task: Task }> {
  return { task: await completeTask(db, calendar, taskId) };
}

/**
 * Undo path for "complete". `ALLOWED_TRANSITIONS` in tasks.ts allows
 * only COMPLETE → ARCHIVED, so undoing an accidental complete needs
 * a direct status write. Deliberate, GUI-undo-only deviation:
 * validated to only ever move a task *out of* COMPLETE.
 */
export function reopenTask(
  db: DB,
  taskId: number,
  to: Extract<TaskStatus, 'NEW' | 'SCHEDULED' | 'IN_PROGRESS'>,
): { task: Task } {
  const task = getTask(db, taskId);
  if (!task) throw new Error(`task ${taskId} not found`);
  if (task.status !== 'COMPLETE') {
    throw new Error(
      `cannot reopen task ${taskId}: status is ${task.status}, not COMPLETE`,
    );
  }
  if (!['NEW', 'SCHEDULED', 'IN_PROGRESS'].includes(to)) {
    throw new Error(`cannot reopen to ${to}`);
  }
  // completeTask clears still-upcoming placements (#105), so the undo
  // of a complete often asks for SCHEDULED with no block left. That
  // state is stuck (not draggable, not in the picker); SCHEDULED only
  // when a placement row actually remains, else NEW.
  let status: TaskStatus = to;
  if (to === 'SCHEDULED') {
    const remaining = db
      .prepare(
        `SELECT COUNT(*) AS n FROM time_entry WHERE task_id = ? AND source IN ${TASK_PLACEMENT_SOURCES_SQL}`,
      )
      .get(taskId) as { n: number };
    if (remaining.n === 0) status = 'NEW';
  }
  db.prepare(
    `UPDATE tasks SET status = ?, updated_at = ? WHERE id = ?`,
  ).run(status, now(), taskId);
  return { task: getTask(db, taskId)! };
}

function getHabitInstance(db: DB, id: number): HabitInstance {
  const row = db
    .prepare(`SELECT * FROM habit_instances WHERE id = ?`)
    .get(id) as HabitInstance | undefined;
  if (!row) throw new Error(`habit_instance ${id} not found`);
  return row;
}

/** Requires PLANNED — the core fns don't guard status, the GUI does
 *  so a stale double-click 409s instead of silently re-completing. */
function requirePlanned(inst: HabitInstance): void {
  if (inst.status !== 'PLANNED') {
    throw new Error(
      `habit_instance ${inst.id} is ${inst.status}, not PLANNED`,
    );
  }
}

/**
 * Mark a habit instance done (#118) — same core as the
 * `complete_habit_instance` path: status → COMPLETE and the paired
 * time_entry confirmed.
 */
export function guiHabitComplete(db: DB, id: number): { instance: HabitInstance } {
  requirePlanned(getHabitInstance(db, id));
  return { instance: completeHabitInstance(db, id) };
}

/**
 * Skip a habit instance (#118) — the slot didn't happen. Status →
 * SKIPPED and the paired UNCONFIRMED time_entry is deleted. The skip
 * is counted, not hidden: it stays in the DB for the weekly meter.
 * Undo is `reopenHabitInstance`, not a re-insert here.
 */
export function guiHabitSkip(db: DB, id: number): { instance: HabitInstance } {
  requirePlanned(getHabitInstance(db, id));
  return { instance: skipHabitInstance(db, id) };
}

/**
 * Place one habit instance at a slot (#138) — same core as the
 * `place_habit_instance` MCP tool, including the target-met refusal
 * and the informational out-of-window note.
 */
export function guiPlaceHabit(
  db: DB,
  args: { habit_id: number; start: string },
): { instance: HabitInstance; entry: TimeEntryRow; note?: string } {
  const result = placeHabitInstance(db, args.habit_id, args.start);
  const note = notePlacedEntry(db, result.entry.id);
  return note ? { ...result, note } : result;
}

/** Undo a habit placement (#138): deletes the placed instance and its
 *  entry, same core as `unplace_habit_instance`. */
export function guiUnplaceHabit(db: DB, id: number): { deleted: HabitInstance } {
  return unplaceHabitInstance(db, id);
}

/**
 * Move a habit instance anywhere in its local week (#129) — thin
 * wrapper over `moveHabitInstance`, which enforces the week rule and
 * moves the linked entry without touching `scheduled_start`.
 */
export function guiHabitMove(
  db: DB,
  id: number,
  args: { start: string; end?: string },
): { instance: HabitInstance; entry: TimeEntryRow } {
  return moveHabitInstance(db, id, args.start, { newEnd: args.end });
}

/**
 * Undo path for habit ✓/✕ (#118). Like `reopenTask` above, this is a
 * deliberate, GUI-undo-only deviation from the one-way core
 * transitions: validated to only ever move an instance *back to*
 * PLANNED, and only for habit-sourced state.
 *  - from SKIPPED: status → PLANNED and the UNCONFIRMED entry is
 *    re-inserted at the scheduled slot + relinked (the skip deleted
 *    it; the scheduled slot is the only position we still know).
 *  - from COMPLETE: status → PLANNED, completed_at cleared, and the
 *    linked entry un-confirmed in place (it keeps any moved position).
 */
export function reopenHabitInstance(db: DB, id: number): { instance: HabitInstance } {
  const reopenTx = db.transaction(() => {
    const inst = getHabitInstance(db, id);
    if (inst.status === 'PLANNED') {
      throw new Error(`habit_instance ${id} is already PLANNED`);
    }
    const habit = getHabit(db, inst.habit_id);
    if (!habit) throw new Error(`habit ${inst.habit_id} not found`);

    if (inst.status === 'SKIPPED') {
      const teId = insertTimeEntry(db, {
        task_id: null,
        project_id: habit.project_id,
        start_at: inst.scheduled_start,
        end_at: inst.scheduled_end,
        status: 'UNCONFIRMED',
        source: 'habit',
        notes: habit.title,
      });
      db.prepare(
        `UPDATE habit_instances
            SET status = 'PLANNED', completed_at = NULL, time_entry_id = ?
          WHERE id = ?`,
      ).run(teId, id);
      return;
    }

    // COMPLETE → PLANNED. Un-confirming has no core fn on purpose
    // (confirm is one-way everywhere else); validate the entry is
    // habit-sourced before the direct write.
    if (inst.time_entry_id != null) {
      const te = db
        .prepare(`SELECT source FROM time_entry WHERE id = ?`)
        .get(inst.time_entry_id) as { source: string } | undefined;
      if (te && te.source !== 'habit') {
        throw new Error(
          `habit_instance ${id} links non-habit time_entry ${inst.time_entry_id} (${te.source})`,
        );
      }
      db.prepare(
        `UPDATE time_entry
            SET status = 'UNCONFIRMED', confirmed_at = NULL,
                updated_at = ?
          WHERE id = ?`,
      ).run(now(), inst.time_entry_id);
      recordEntityWrite({ entity_type: 'time_entry', entity_id: inst.time_entry_id });
    }
    db.prepare(
      `UPDATE habit_instances SET status = 'PLANNED', completed_at = NULL WHERE id = ?`,
    ).run(id);
  });
  reopenTx();
  return { instance: getHabitInstance(db, id) };
}

export function guiSnooze(
  db: DB,
  taskId: number,
  until: string | null,
): { task: Task } {
  return { task: updateTask(db, taskId, { snooze_until: until }) };
}

/**
 * Set an envelope's weekly assignment (same as the `assign_hours` MCP
 * tool). `minutes: null` snoozes the envelope for the week.
 */
export function guiAssign(db: DB, args: AssignHoursInput): { assignment: Assignment } {
  return { assignment: assignHours(db, args) };
}

/**
 * Move minutes between two envelopes — the YNAB pull (same as the
 * `pull_hours` MCP tool). The client's undo is simply the reverse
 * pull (from/to swapped), which `pullHours` accepts cleanly because
 * the forward pull left the destination holding the pulled minutes.
 */
export function guiPull(db: DB, args: PullHoursInput): { move: EnvelopeMove } {
  return { move: pullHours(db, args) };
}

// ---------------------------------------------------------------------------
// Unified envelope controls (docs/unified-envelope.md): week mode,
// one-week snooze, task-less blocks and the kept-week line. Thin
// wrappers over `src/week-plan.ts` and `placeEnvelopeBlock`, the same
// functions behind `set_week_mode`, `snooze_envelope`,
// `unsnooze_envelope`, `lock_week_intent`, `get_week_summary` and
// `place_block`.
// ---------------------------------------------------------------------------

export interface WeekPlanPayload {
  week: string;
  mode: WeekMode;
  factor: number;
  /** The configured factor per mode, for the switch's labels. */
  factors: Record<WeekMode, number>;
  locked_at: string | null;
  revisions: number;
  /** The week is over in every category: its plan is a record now. */
  finished: boolean;
  summary: WeekSummary;
}

/**
 * The week's plan state for the mode switch and the kept-week line:
 * mode, lock state and the "set out to do X, did Y" summary. A week
 * nobody planned reads as `normal`, unlocked.
 */
export function buildWeekPlanPayload(db: DB, week: string): WeekPlanPayload {
  const summary = getWeekSummary(db, week);
  const plan = getWeekPlan(db, week);
  const factors = getModeFactors(db);
  const mode = plan?.mode ?? 'normal';
  return {
    week,
    mode,
    factor: plan?.factor ?? factors[mode],
    factors,
    locked_at: plan?.locked_at ?? null,
    revisions: plan?.revisions ?? 0,
    finished: !summary.in_progress,
    summary,
  };
}

/**
 * Apply a week mode (same as the `set_week_mode` MCP tool). Ceilings
 * the mode would scale come back under `needs_confirmation` with
 * nothing written for them; the client asks, then calls again with
 * their ids in `confirm_ceilings`. A finished week throws.
 */
export function guiWeekMode(
  db: DB,
  args: {
    week_start: string;
    mode: WeekMode;
    confirm_ceilings?: string[];
    override_manual?: boolean;
  },
): ApplyWeekModeResult {
  if (!WEEK_MODES.includes(args.mode)) {
    throw new Error(`mode must be one of ${WEEK_MODES.join(', ')}, got: ${String(args.mode)}`);
  }
  return applyWeekMode(db, args);
}

/** Lock the week's intent (same as `lock_week_intent`); a second call is a no-op. */
export function guiWeekLock(db: DB, week: string): LockResult {
  return lockWeekIntent(db, week);
}

/** One-week snooze of an envelope or activity (same as `snooze_envelope`). */
export function guiEnvelopeSnooze(
  db: DB,
  args: EnvelopeKey & { week_start: string },
): SnoozeResult {
  return snoozeEnvelope(db, args);
}

/** Undo a snooze (same as `unsnooze_envelope`); the replaced row comes back. */
export function guiEnvelopeUnsnooze(
  db: DB,
  args: EnvelopeKey & { week_start: string },
): { cleared: boolean; relocked: boolean; restored_minutes: number | null } {
  return unsnoozeEnvelope(db, args);
}

/**
 * Place a task-less block against a project or goal (same as the
 * `place_block` MCP tool). No calendar event; the block is named after
 * its envelope.
 */
export function guiPlaceBlock(
  db: DB,
  args: {
    envelope_type: 'project' | 'goal' | 'habit';
    envelope_id: string;
    start: string;
    duration_minutes?: number;
    end?: string;
  },
): { entry: TimeEntryRow; note?: string } {
  const result = placeEnvelopeBlock(db, args);
  const note = notePlacedEntry(db, result.entry.id);
  return note ? { ...result, note } : result;
}
