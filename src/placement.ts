/**
 * Task placement — the composition shared by the `place_task` /
 * `unplace_task` MCP tools and the GUI write API (#86).
 *
 * Placing a task creates a calendar event via the configured
 * `CalendarClient` and inserts the paired UNCONFIRMED `time_entry`
 * (source `placement`, `external_id` = event id) — that row is the
 * canonical link between task and calendar event and the thing the
 * confirmation flow operates on. The task's `due` is never touched;
 * the time_entry alone says where the task sits on the calendar (#79).
 *
 * Extracted from the MCP handlers so the GUI server and the MCP
 * server share one implementation and can never drift.
 */
import type { DB } from './db/connection.js';
import type { CalendarClient } from './calendar/index.js';
import { getTask, setTaskStatus, type Task } from './tasks.js';
import { getProject } from './projects.js';
import { getGoal } from './goals.js';
import { insertTimeEntry, type TimeEntryRow } from './time-entry.js';
import { recordEntityWrite } from './observability/spans.js';
import { TASK_PLACEMENT_SOURCES_SQL, placementSourceFor } from './time-entry-sources.js';

export interface PlaceTaskArgs {
  task_id: number;
  start: string;
  /** Defaults to start + task.duration_minutes. Set to restore a resized block (undo). */
  end?: string;
  /**
   * Agent tasks only: the human block (a time_entry id) this run
   * prepares for. The hand-back attaches the run's results to it.
   */
  feeds_time_entry_id?: number | null;
}

/**
 * Validate a feeds link: only an agent task's placement feeds, and only
 * into an existing, still-pending block that is not itself agent time.
 */
export function assertFeedsTarget(db: DB, task: Task, feedsId: number): void {
  if (task.actor !== 'agent') {
    throw new Error(
      `feeds_time_entry_id is for agent tasks; task ${task.id} is actor '${task.actor}'`,
    );
  }
  const target = db
    .prepare('SELECT status, source FROM time_entry WHERE id = ?')
    .get(feedsId) as { status: string; source: string } | undefined;
  if (!target) throw new Error(`feeds_time_entry_id ${feedsId}: time_entry not found`);
  if (target.source === 'agent_placement') {
    throw new Error(`feeds_time_entry_id ${feedsId} is an agent placement; it must be a human block`);
  }
  if (target.status === 'CONFIRMED') {
    throw new Error(`feeds_time_entry_id ${feedsId} is already CONFIRMED; feed an upcoming block`);
  }
}

export interface PlaceTaskResult {
  task: Task;
  event: { id: string };
  time_entry_id: number;
}

export async function placeTask(
  db: DB,
  calendar: CalendarClient,
  args: PlaceTaskArgs,
): Promise<PlaceTaskResult> {
  const task = getTask(db, args.task_id);
  if (!task) throw new Error(`task ${args.task_id} not found`);
  const project = getProject(db, task.project_id);
  const feeds = args.feeds_time_entry_id ?? null;
  if (feeds !== null) assertFeedsTarget(db, task, feeds);

  const startMs = Date.parse(args.start);
  if (Number.isNaN(startMs)) {
    throw new Error(`start is not a valid ISO 8601 timestamp: ${args.start}`);
  }
  const end =
    args.end ?? new Date(startMs + task.duration_minutes * 60_000).toISOString();

  const event = await calendar.createEvent({
    calendar_id: project?.calendar_id ?? null,
    summary: `${project?.prefix ?? ''} ${task.title}`.trim(),
    start: args.start,
    end,
    description: task.notes ?? undefined,
  });

  // Insert paired UNCONFIRMED time_entry — this is the row the
  // confirmation flow operates on. The time_entry's `external_id`
  // (= event.id) is now the canonical link between task and
  // calendar event; we no longer stamp `task.calendar_event_id`.
  //
  // The two DB writes land together or not at all (#144). better-sqlite3
  // transactions are synchronous, so the async calendar call above had to
  // happen first; if the DB half fails we best-effort delete the event we
  // just created so neither side keeps an orphan.
  const placeTx = db.transaction(() => {
    const id = insertTimeEntry(db, {
      task_id: args.task_id,
      project_id: task.project_id,
      start_at: args.start,
      end_at: end,
      status: 'UNCONFIRMED',
      source: placementSourceFor(task.actor),
      external_id: event.id,
      notes: task.notes ?? null,
      feeds_time_entry_id: feeds,
    });
    // Re-placing an already-SCHEDULED task (splitting it across blocks)
    // is a normal planner move — SCHEDULED -> SCHEDULED isn't a
    // transition, so only flip the status when it actually changes.
    if (task.status !== 'SCHEDULED') {
      setTaskStatus(db, args.task_id, 'SCHEDULED');
    }
    return id;
  });

  let timeEntryId: number;
  try {
    timeEntryId = placeTx();
  } catch (err) {
    try {
      await calendar.deleteEvent({
        calendar_id: project?.calendar_id ?? null,
        event_id: event.id,
      });
    } catch {
      // Best-effort cleanup — the original failure is the one to surface.
    }
    throw err;
  }

  return {
    task: getTask(db, args.task_id)!,
    event,
    time_entry_id: timeEntryId,
  };
}

export interface PlaceGoalBlockArgs {
  goal_id: number;
  start: string;
  /** Exactly one of end / duration_minutes is required. */
  end?: string;
  duration_minutes?: number;
  /** Defaults to the goal's title. */
  notes?: string | null;
}

/**
 * Schedule an UNCONFIRMED time_entry against a goal's bucket — the
 * composition shared by the `place_goal_block` MCP tool and the GUI
 * write API. Unlike `placeTask`, a goal block deliberately creates no
 * calendar event: goal hours live only on the calendrome grid until
 * confirmed. Keep that asymmetry — don't "fix" it here.
 */
export function placeGoalBlock(
  db: DB,
  args: PlaceGoalBlockArgs,
): { entry: TimeEntryRow } {
  const goal = getGoal(db, args.goal_id);
  if (!goal) throw new Error(`goal ${args.goal_id} not found`);

  let end: string;
  if (typeof args.end === 'string') {
    end = args.end;
  } else {
    const dur = args.duration_minutes;
    if (typeof dur !== 'number' || Number.isNaN(dur)) {
      throw new Error(`missing required number field: duration_minutes`);
    }
    const startMs = Date.parse(args.start);
    if (Number.isNaN(startMs)) {
      throw new Error(`start is not a valid ISO 8601 timestamp: ${args.start}`);
    }
    end = new Date(startMs + dur * 60_000).toISOString();
  }

  const id = insertTimeEntry(db, {
    project_id: goal.project_id,
    goal_id: args.goal_id,
    start_at: args.start,
    end_at: end,
    status: 'UNCONFIRMED',
    source: 'placement',
    notes: args.notes ?? goal.title,
  });
  return {
    entry: db
      .prepare('SELECT * FROM time_entry WHERE id = ?')
      .get(id) as TimeEntryRow,
  };
}

export interface UnplaceTaskResult {
  task: Task;
  /** The removed placement's span — lets an undo re-place at the same slot. */
  was: { start_at: string; end_at: string } | null;
}

export async function unplaceTask(
  db: DB,
  calendar: CalendarClient,
  taskId: number,
): Promise<UnplaceTaskResult> {
  const task = getTask(db, taskId);
  if (!task) throw new Error(`task ${taskId} not found`);

  // Find the paired placement time_entry, if any. The time_entry
  // is now the sole source of truth for "is this task placed?".
  const pairedEntry = db
    .prepare(
      `SELECT id, status, external_id, start_at, end_at FROM time_entry
       WHERE task_id = ? AND source IN ${TASK_PLACEMENT_SOURCES_SQL}
       ORDER BY id DESC LIMIT 1`,
    )
    .get(taskId) as
    | {
        id: number;
        status: string;
        external_id: string | null;
        start_at: string;
        end_at: string;
      }
    | undefined;

  if (pairedEntry && pairedEntry.status === 'CONFIRMED') {
    throw new Error(
      `cannot unplace task ${taskId}: its time_entry is already CONFIRMED`,
    );
  }

  if (pairedEntry && pairedEntry.external_id) {
    const project = getProject(db, task.project_id);
    await calendar.deleteEvent({
      calendar_id: project?.calendar_id ?? null,
      event_id: pairedEntry.external_id,
    });
  }

  if (pairedEntry) {
    db.prepare(`DELETE FROM time_entry WHERE id = ?`).run(pairedEntry.id);
    recordEntityWrite({ entity_type: 'time_entry', entity_id: pairedEntry.id });
  }

  // Only flip status when the task was actually SCHEDULED. For NEW
  // (never placed), IN_PROGRESS, or COMPLETE we leave the status
  // alone — unplacing the calendar event shouldn't yank a task out
  // of in-progress or completed state. A split task (#144) keeps
  // SCHEDULED while any other placement row remains.
  const remaining = db
    .prepare(
      `SELECT COUNT(*) AS n FROM time_entry
       WHERE task_id = ? AND source IN ${TASK_PLACEMENT_SOURCES_SQL}`,
    )
    .get(taskId) as { n: number };
  if (task.status === 'SCHEDULED' && remaining.n === 0) {
    setTaskStatus(db, taskId, 'NEW');
  }
  return {
    task: getTask(db, taskId)!,
    was: pairedEntry
      ? { start_at: pairedEntry.start_at, end_at: pairedEntry.end_at }
      : null,
  };
}

export interface PlaceEnvelopeBlockArgs {
  envelope_type: 'project' | 'goal' | 'habit';
  envelope_id: string;
  start: string;
  /** Exactly one of end / duration_minutes is required. */
  end?: string;
  duration_minutes?: number;
  /** Defaults to the envelope's title. */
  notes?: string | null;
}

/**
 * Place a task-less block against any envelope
 * (docs/unified-envelope.md). A project block is an UNCONFIRMED
 * `time_entry` carrying only the project: time reserved before the
 * work is chosen. A goal block is `placeGoalBlock`. A habit block is
 * refused: its instance carries the schedule, so it goes through
 * `place_habit_instance`. Like goal blocks, no calendar event is made.
 */
export function placeEnvelopeBlock(
  db: DB,
  args: PlaceEnvelopeBlockArgs,
): { entry: TimeEntryRow } {
  if (args.envelope_type === 'goal') {
    return placeGoalBlock(db, {
      goal_id: Number(args.envelope_id),
      start: args.start,
      end: args.end,
      duration_minutes: args.duration_minutes,
      notes: args.notes,
    });
  }
  if (args.envelope_type === 'habit') {
    throw new Error(
      'a habit block is placed with place_habit_instance (the instance carries the schedule)',
    );
  }
  if (args.envelope_type !== 'project') {
    throw new Error(`invalid envelope_type: ${String(args.envelope_type)}`);
  }
  const project = getProject(db, args.envelope_id);
  if (!project) throw new Error(`project ${args.envelope_id} not found`);

  const startMs = Date.parse(args.start);
  if (Number.isNaN(startMs)) {
    throw new Error(`start is not a valid ISO 8601 timestamp: ${args.start}`);
  }
  let end: string;
  if (typeof args.end === 'string') {
    end = args.end;
  } else {
    const dur = args.duration_minutes;
    if (typeof dur !== 'number' || Number.isNaN(dur) || dur <= 0) {
      throw new Error('missing required number field: duration_minutes');
    }
    end = new Date(startMs + dur * 60_000).toISOString();
  }
  const id = insertTimeEntry(db, {
    project_id: project.id,
    start_at: args.start,
    end_at: end,
    status: 'UNCONFIRMED',
    source: 'placement',
    notes: args.notes ?? project.name,
  });
  return {
    entry: db.prepare('SELECT * FROM time_entry WHERE id = ?').get(id) as TimeEntryRow,
  };
}
