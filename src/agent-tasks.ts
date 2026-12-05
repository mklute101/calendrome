/**
 * Agent-runnable tasks (#36, #43 — prototype, see
 * docs/superpowers/specs/2026-10-27-agent-schedule-design.md).
 *
 * A task with `actor = 'agent'` is work an AI agent executes instead
 * of the human. It is placed on the grid like any other task; its
 * UNCONFIRMED placement is the trigger window. Nothing here executes
 * anything — this is the read a runtime (a `/loop` tick, a
 * SessionStart hook, a scheduler) polls to learn what is due.
 */
import type { DB } from './db/connection.js';
import { nowDate } from './clock.js';
import { toCanonicalUtc } from './day-range.js';
import type { Task } from './tasks.js';
import { TASK_PLACEMENT_SOURCES_SQL } from './time-entry-sources.js';

export const ACTORS = ['human', 'agent'] as const;
export type Actor = (typeof ACTORS)[number];

export function assertActor(value: unknown, label = 'actor'): asserts value is Actor {
  if (!ACTORS.includes(value as Actor)) {
    throw new Error(`${label} must be one of ${ACTORS.join(', ')}; got ${String(value)}`);
  }
}

export interface DueAgentTask extends Task {
  /** The placement that makes it due. */
  time_entry_id: number;
  start_at: string;
  end_at: string;
}

export interface DueAgentTasksOptions {
  /** Inclusive lower bound on the placement start (ISO); default none. */
  since?: string;
  /** Inclusive upper bound on the placement start (ISO); default now. */
  until?: string;
}

/**
 * Agent tasks whose UNCONFIRMED placement starts inside the window,
 * oldest first. Only live tasks (NEW / SCHEDULED / IN_PROGRESS) count:
 * a COMPLETE task with a leftover placement is review material for
 * the human, not work for the runtime. Confirming or skipping the
 * placement removes the task from the next poll.
 */
export function listDueAgentTasks(db: DB, opts: DueAgentTasksOptions = {}): DueAgentTask[] {
  const until = toCanonicalUtc(
    opts.until ?? nowDate().toISOString(),
    'until',
  );
  const since = opts.since === undefined ? null : toCanonicalUtc(opts.since, 'since');
  return db
    .prepare(
      `SELECT t.*, te.id AS time_entry_id, te.start_at, te.end_at
         FROM tasks t
         JOIN time_entry te ON te.task_id = t.id
        WHERE t.actor = 'agent'
          AND t.status IN ('NEW', 'SCHEDULED', 'IN_PROGRESS')
          AND te.status = 'UNCONFIRMED'
          AND te.source IN ${TASK_PLACEMENT_SOURCES_SQL}
          AND te.start_at <= ?
          ${since === null ? '' : 'AND te.start_at >= ?'}
        ORDER BY te.start_at, te.id`,
    )
    .all(...(since === null ? [until] : [until, since])) as DueAgentTask[];
}
