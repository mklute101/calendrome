import type { DB } from './db/connection.js';
import type { CalendarClient } from './calendar/index.js';
import { now, nowMs } from './clock.js';
import { toCanonicalUtc } from './day-range.js';
import { getGoal } from './goals.js';
import { getProject } from './projects.js';
import { getTask, setTaskStatus, type Task } from './tasks.js';
import { insertTimeEntry } from './time-entry.js';
import { recordEntityWrite } from './observability/spans.js';
import { TASK_PLACEMENT_SOURCES_SQL } from './time-entry-sources.js';

export interface LogTimeInput {
  task_id?: number;
  project_id?: string;
  /** Count this time toward a goal's bucket (#106). */
  goal_id?: number;
  started_at: string;
  stopped_at: string;
  notes?: string | null;
}

export interface LogTimeResult {
  id: number;
  task_id: number | null;
  goal_id: number | null;
  project_id: string;
  started_at: string;
  stopped_at: string;
  duration_minutes: number;
  notes: string | null;
}

const FUTURE_TOLERANCE_MS = 24 * 60 * 60 * 1000;

function parseIso(value: string, label: string): Date {
  const ms = Date.parse(value);
  if (Number.isNaN(ms)) {
    throw new Error(`${label} is not a valid ISO 8601 timestamp: ${value}`);
  }
  return new Date(ms);
}

/**
 * Insert a CONFIRMED `time_entry` row (source='manual') for work that already happened.
 *
 * Used by the `log_time` MCP tool. Either `task_id` or `project_id` must be
 * supplied; if only `task_id` is given, `project_id` is derived from the task.
 * If only `project_id` is given, the row records project-only retro time
 * (`task_id` stays NULL).
 *
 * Validation:
 *   - both timestamps parse as ISO 8601
 *   - `stopped_at` strictly greater than `started_at` (zero-duration entries are noise)
 *   - neither timestamp more than 24h in the future
 *
 * The legacy open-timer overlap check is gone: `logTime` writes to
 * `time_entry` now, while live-timer rows still live in `time_log` (legacy)
 * until that path is migrated. Task time totals come from the
 * `v_task_time_spent` view, so we no longer bump `tasks.time_spent_minutes`.
 */
export function logTime(db: DB, input: LogTimeInput): LogTimeResult {
  if (
    input.task_id === undefined &&
    input.project_id === undefined &&
    input.goal_id === undefined
  ) {
    throw new Error('log_time requires one of task_id, project_id, or goal_id');
  }

  let projectId: string | null = input.project_id ?? null;
  let taskId: number | null = input.task_id ?? null;
  const goalId: number | null = input.goal_id ?? null;

  if (taskId !== null) {
    const task = getTask(db, taskId);
    if (!task) throw new Error(`task ${taskId} not found`);
    if (projectId === null) projectId = task.project_id;
  }

  if (goalId !== null) {
    const goal = getGoal(db, goalId);
    if (!goal) throw new Error(`goal ${goalId} not found`);
    if (projectId === null) projectId = goal.project_id;
  }

  if (!projectId) {
    throw new Error('log_time requires one of task_id, project_id, or goal_id');
  }

  const startedAt = parseIso(input.started_at, 'started_at');
  const stoppedAt = parseIso(input.stopped_at, 'stopped_at');

  if (stoppedAt.getTime() <= startedAt.getTime()) {
    throw new Error(
      `stopped_at must be strictly after started_at (got ${input.started_at} → ${input.stopped_at})`,
    );
  }

  const futureCutoff = nowMs() + FUTURE_TOLERANCE_MS;
  if (startedAt.getTime() > futureCutoff || stoppedAt.getTime() > futureCutoff) {
    throw new Error(
      'time_log entries cannot be more than 24h in the future',
    );
  }

  const startIso = toCanonicalUtc(startedAt.toISOString(), 'started_at');
  const stopIso = toCanonicalUtc(stoppedAt.toISOString(), 'stopped_at');
  const durationMinutes = Math.round(
    (stoppedAt.getTime() - startedAt.getTime()) / 60000,
  );
  const notes = input.notes ?? null;

  const id = insertTimeEntry(db, {
    task_id: taskId,
    project_id: projectId,
    goal_id: goalId,
    start_at: startIso,
    end_at: stopIso,
    actual_minutes: durationMinutes,
    status: 'CONFIRMED',
    confirmed_at: stopIso,
    source: 'manual',
    notes,
  });

  return {
    id,
    task_id: taskId,
    goal_id: goalId,
    project_id: projectId,
    started_at: startIso,
    stopped_at: stopIso,
    duration_minutes: durationMinutes,
    notes,
  };
}

/**
 * Mark a task COMPLETE and clear its still-upcoming placements (#105).
 *
 * A task finished ahead of its scheduled block used to leave the
 * UNCONFIRMED placement on the board — showing up in pending review
 * and on the calendar as if the work were still to come. Completing
 * now deletes placement entries whose start is still in the future,
 * removing their paired calendar events the same way `unplaceTask`
 * does. Placements that have already started are left alone: that
 * time was plausibly spent, and the EOD wrap is the right place to
 * confirm or amend it.
 */
export async function completeTask(
  db: DB,
  calendar: CalendarClient,
  taskId: number,
): Promise<Task> {
  const task = getTask(db, taskId);
  if (!task) throw new Error(`task ${taskId} not found`);

  const upcoming = db
    .prepare(
      `SELECT id, external_id FROM time_entry
       WHERE task_id = ? AND source IN ${TASK_PLACEMENT_SOURCES_SQL}
         AND status = 'UNCONFIRMED' AND start_at > ?`,
    )
    .all(taskId, now()) as { id: number; external_id: string | null }[];

  if (upcoming.length > 0) {
    const project = getProject(db, task.project_id);
    for (const entry of upcoming) {
      if (entry.external_id) {
        await calendar.deleteEvent({
          calendar_id: project?.calendar_id ?? null,
          event_id: entry.external_id,
        });
      }
    }
    const remove = db.prepare(`DELETE FROM time_entry WHERE id = ?`);
    for (const entry of upcoming) {
      remove.run(entry.id);
      recordEntityWrite({ entity_type: 'time_entry', entity_id: entry.id });
    }
  }

  return setTaskStatus(db, taskId, 'COMPLETE');
}
