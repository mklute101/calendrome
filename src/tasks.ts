import type { DB } from './db/connection.js';
import { now } from './clock.js';
import { assertActor, type Actor } from './agent-tasks.js';
import { placementSourceFor, TASK_PLACEMENT_SOURCES_SQL } from './time-entry-sources.js';

export type Priority = 'CRITICAL' | 'HIGH' | 'MEDIUM' | 'LOW';
export type TaskStatus =
  | 'NEW'
  | 'SCHEDULED'
  | 'IN_PROGRESS'
  | 'COMPLETE'
  | 'ARCHIVED';

export interface Task {
  id: number;
  project_id: string;
  title: string;
  notes: string | null;
  priority: Priority;
  status: TaskStatus;
  duration_minutes: number;
  due: string | null;
  snooze_until: string | null;
  depends_on: number | null;
  /** Who executes it (#36 prototype): 'human' (default) or 'agent'. */
  actor: Actor;
  created_at: string;
  updated_at: string;
}

export interface CreateTaskInput {
  project_id: string;
  title: string;
  notes?: string | null;
  priority?: Priority;
  duration_minutes?: number;
  due?: string | null;
  snooze_until?: string | null;
  depends_on?: number | null;
  actor?: Actor;
}

export interface UpdateTaskInput {
  title?: string;
  notes?: string | null;
  priority?: Priority;
  duration_minutes?: number;
  due?: string | null;
  snooze_until?: string | null;
  depends_on?: number | null;
  actor?: Actor;
}

const ALLOWED_TRANSITIONS: Record<TaskStatus, TaskStatus[]> = {
  NEW: ['SCHEDULED', 'IN_PROGRESS', 'COMPLETE', 'ARCHIVED'],
  SCHEDULED: ['NEW', 'IN_PROGRESS', 'COMPLETE', 'ARCHIVED'],
  IN_PROGRESS: ['SCHEDULED', 'COMPLETE', 'ARCHIVED'],
  COMPLETE: ['ARCHIVED'],
  ARCHIVED: ['NEW'],
};

export function createTask(db: DB, input: CreateTaskInput): Task {
  const stamp = now();
  const actor = input.actor ?? 'human';
  assertActor(actor);
  const result = db
    .prepare(
      `INSERT INTO tasks
        (project_id, title, notes, priority, duration_minutes, due, snooze_until, depends_on, actor, created_at, updated_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    )
    .run(
      input.project_id,
      input.title,
      input.notes ?? null,
      input.priority ?? 'LOW',
      input.duration_minutes ?? 30,
      input.due ?? null,
      input.snooze_until ?? null,
      input.depends_on ?? null,
      actor,
      stamp,
      stamp,
    );
  return getTask(db, Number(result.lastInsertRowid)) as Task;
}

export function getTask(db: DB, id: number): Task | null {
  const row = db.prepare('SELECT * FROM tasks WHERE id = ?').get(id) as
    | Task
    | undefined;
  return row ?? null;
}

export function updateTask(db: DB, id: number, patch: UpdateTaskInput): Task {
  if (patch.actor !== undefined) assertActor(patch.actor);
  const fields: string[] = [];
  const values: unknown[] = [];
  for (const [k, v] of Object.entries(patch)) {
    fields.push(`${k} = ?`);
    values.push(v);
  }
  fields.push('updated_at = ?');
  values.push(now());
  values.push(id);
  db.prepare(`UPDATE tasks SET ${fields.join(', ')} WHERE id = ?`).run(
    ...values,
  );
  if (patch.actor !== undefined) {
    // Who executes the task decides whether its still-pending blocks are
    // human time (D1, docs/ai-track.md). Confirmed history keeps the
    // source it was confirmed under.
    db.prepare(
      `UPDATE time_entry SET source = ?, updated_at = ?
        WHERE task_id = ? AND status = 'UNCONFIRMED'
          AND source IN ${TASK_PLACEMENT_SOURCES_SQL} AND source <> ?`,
    ).run(placementSourceFor(patch.actor), now(), id, placementSourceFor(patch.actor));
  }
  return getTask(db, id) as Task;
}

export function setTaskStatus(
  db: DB,
  id: number,
  next: TaskStatus,
): Task {
  const current = getTask(db, id);
  if (!current) throw new Error(`task ${id} not found`);
  const allowed = ALLOWED_TRANSITIONS[current.status];
  if (!allowed.includes(next)) {
    throw new Error(
      `illegal status transition ${current.status} -> ${next} for task ${id}`,
    );
  }
  db.prepare(
    'UPDATE tasks SET status = ?, updated_at = ? WHERE id = ?',
  ).run(next, now(), id);
  return getTask(db, id) as Task;
}

export interface ListTasksOpts {
  project_id?: string;
  status?: TaskStatus;
  due_before?: string;
  actor?: Actor;
}

export function listTasks(db: DB, opts: ListTasksOpts = {}): Task[] {
  const where: string[] = [];
  const values: unknown[] = [];
  if (opts.project_id) {
    where.push('project_id = ?');
    values.push(opts.project_id);
  }
  if (opts.status) {
    where.push('status = ?');
    values.push(opts.status);
  }
  if (opts.due_before) {
    where.push('due IS NOT NULL AND due < ?');
    values.push(opts.due_before);
  }
  if (opts.actor) {
    assertActor(opts.actor);
    where.push('actor = ?');
    values.push(opts.actor);
  }
  const sql =
    'SELECT * FROM tasks' +
    (where.length ? ` WHERE ${where.join(' AND ')}` : '') +
    ' ORDER BY id';
  return db.prepare(sql).all(...values) as Task[];
}

export function searchTasks(db: DB, query: string): Task[] {
  const like = `%${query.toLowerCase()}%`;
  return db
    .prepare(
      `SELECT * FROM tasks
       WHERE LOWER(title) LIKE ? OR LOWER(IFNULL(notes, '')) LIKE ?
       ORDER BY id`,
    )
    .all(like, like) as Task[];
}

export function deleteTask(db: DB, id: number): void {
  setTaskStatus(db, id, 'ARCHIVED');
}
