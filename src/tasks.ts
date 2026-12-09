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

// -------- resolve before create (#218) --------

/** Jira issue key: `ACME-42`, `GLBX-1234`. */
export const JIRA_KEY_RE = /\b[A-Z][A-Z0-9]+-\d+\b/g;

/** Statuses that still count as "this work is open". */
export const OPEN_TASK_STATUSES: readonly TaskStatus[] = [
  'NEW',
  'SCHEDULED',
  'IN_PROGRESS',
];
const OPEN_TASK_STATUSES_SQL = "('NEW', 'SCHEDULED', 'IN_PROGRESS')";

/** Unique Jira keys found in the given texts, in order of first appearance. */
export function jiraKeysOf(
  ...texts: Array<string | null | undefined>
): string[] {
  const seen = new Set<string>();
  for (const text of texts) {
    if (!text) continue;
    for (const m of text.match(JIRA_KEY_RE) ?? []) seen.add(m);
  }
  return [...seen];
}

const TITLE_STOPWORDS = new Set([
  'the', 'and', 'for', 'with', 'from', 'into', 'onto', 'that', 'this',
  'then', 'than', 'but', 'not', 'are', 'was', 'were', 'has', 'have',
  'had', 'per', 'via', 'about', 'after', 'before', 'over', 'under',
  'task', 'work', 'block', 'time', 'hour', 'hours', 'min', 'mins',
  'minutes', 'todo', 'misc', 'stuff', 'things', 'some', 'more', 'next',
  'new', 'old', 'all', 'any', 'one', 'two',
]);

/**
 * Comparable words of a task title: lowercase, Jira keys and the
 * project's own prefix/id removed, 3+ letters, no stopwords.
 */
export function titleTokens(
  title: string,
  exclude: Iterable<string> = [],
): string[] {
  const skip = new Set<string>(TITLE_STOPWORDS);
  for (const e of exclude) skip.add(e.toLowerCase());
  const stripped = title.replace(JIRA_KEY_RE, ' ').toLowerCase();
  const out = new Set<string>();
  for (const raw of stripped.split(/[^a-z0-9]+/)) {
    if (raw.length < 3) continue;
    if (!/[a-z]/.test(raw)) continue;
    if (skip.has(raw)) continue;
    out.add(raw);
  }
  return [...out];
}

export type SimilarTaskMatch = 'jira_key' | 'title_overlap';

export interface SimilarOpenTask {
  id: number;
  project_id: string;
  title: string;
  status: TaskStatus;
  /** `jira_key`: same ticket; `title_overlap`: same words, other phrasing. */
  match: SimilarTaskMatch;
  shared_keys: string[];
  shared_tokens: string[];
}

export interface SimilarTasksQuery {
  project_id: string;
  title: string;
  notes?: string | null;
}

/**
 * Open tasks in the same project that look like the work described by
 * `title`/`notes`: those sharing a Jira key (title or notes, either
 * side), then those whose titles share meaningful words. Jira-key
 * matches come first, then by id.
 */
export function findSimilarOpenTasks(
  db: DB,
  query: SimilarTasksQuery,
): SimilarOpenTask[] {
  const project = db
    .prepare('SELECT id, prefix FROM projects WHERE id = ?')
    .get(query.project_id) as { id: string; prefix: string | null } | undefined;
  const exclude = [query.project_id, project?.prefix ?? ''].filter(Boolean);
  const wantKeys = jiraKeysOf(query.title, query.notes);
  const wantTokens = titleTokens(query.title, exclude);

  const candidates = db
    .prepare(
      `SELECT * FROM tasks
        WHERE project_id = ? AND status IN ${OPEN_TASK_STATUSES_SQL}
        ORDER BY id`,
    )
    .all(query.project_id) as Task[];

  const byKey: SimilarOpenTask[] = [];
  const byTitle: SimilarOpenTask[] = [];
  for (const t of candidates) {
    const theirKeys = jiraKeysOf(t.title, t.notes);
    const sharedKeys = wantKeys.filter((k) => theirKeys.includes(k));
    const theirTokens = titleTokens(t.title, exclude);
    const sharedTokens = wantTokens.filter((w) => theirTokens.includes(w));
    const base = {
      id: t.id,
      project_id: t.project_id,
      title: t.title,
      status: t.status,
      shared_keys: sharedKeys,
      shared_tokens: sharedTokens,
    };
    if (sharedKeys.length > 0) {
      byKey.push({ ...base, match: 'jira_key' });
      continue;
    }
    const smaller = Math.min(wantTokens.length, theirTokens.length);
    const meaningful =
      sharedTokens.length >= 2 ||
      (sharedTokens.length >= 1 && sharedTokens.length * 2 >= smaller);
    if (meaningful) byTitle.push({ ...base, match: 'title_overlap' });
  }
  return [...byKey, ...byTitle];
}

/**
 * Thrown by `createTaskGuarded` when an open task in the same project
 * already carries one of the new title's Jira keys. The message tells
 * the caller which task to place instead.
 */
export class DuplicateTaskError extends Error {
  readonly code = 'DUPLICATE_TASK';
  readonly existing: SimilarOpenTask[];
  constructor(existing: SimilarOpenTask[]) {
    const first = existing[0];
    const keys = [...new Set(existing.flatMap((e) => e.shared_keys))].join(', ');
    const others = existing.length > 1 ? ` (+${existing.length - 1} more)` : '';
    super(
      `open task #${first.id} "${first.title}" (${first.status}) in project ` +
        `${first.project_id} already carries ${keys}${others}. ` +
        `Continuing work, reviews, sub-steps and follow-ups on the same ` +
        `ticket go on that task: place it (place_task { task_id: ${first.id} }) ` +
        `instead of creating a new one. Pass allow_duplicate: true only if ` +
        `this is genuinely separate work.`,
    );
    this.name = 'DuplicateTaskError';
    this.existing = existing;
  }
}

export interface CreateTaskGuardedInput extends CreateTaskInput {
  /** Create even though an open task in the project has the same Jira key. */
  allow_duplicate?: boolean;
}

export interface CreateTaskGuardedResult {
  task: Task;
  /** Open tasks in the project that already looked like this one. */
  similar_open_tasks: SimilarOpenTask[];
}

/**
 * `createTask` with the resolve-before-create guard (#218): refuses when
 * an open task in the same project already carries the same Jira key
 * (unless `allow_duplicate`), and always reports the open tasks that
 * look like the new one so the caller can reconsider.
 */
export function createTaskGuarded(
  db: DB,
  input: CreateTaskGuardedInput,
): CreateTaskGuardedResult {
  const similar = findSimilarOpenTasks(db, {
    project_id: input.project_id,
    title: input.title,
    notes: input.notes,
  });
  // Refuse only on a key in the new task's title (its subject). A key
  // mentioned only in the new task's notes ("see ACME-41") stays
  // advisory in similar_open_tasks.
  const titleKeys = jiraKeysOf(input.title);
  const blocking = similar.filter(
    (s) =>
      s.match === 'jira_key' &&
      s.shared_keys.some((k) => titleKeys.includes(k)),
  );
  if (blocking.length > 0 && !input.allow_duplicate) {
    throw new DuplicateTaskError(blocking);
  }
  const { allow_duplicate: _allow, ...rest } = input;
  return { task: createTask(db, rest), similar_open_tasks: similar };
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
