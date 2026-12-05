/**
 * `time_entry.source` values and the two predicates every reader needs
 * since agent placements got their own source (D1 in docs/ai-track.md).
 *
 * A task with `actor = 'agent'` is placed like any other task, but the
 * block is scheduling intent for the agent, not the human's time. Its
 * placement is written with source `agent_placement`, and every sum over
 * the human's hours (budgets, envelopes, supply, pending review,
 * timesheets, the Harvest push, insights, wrapped, layout free time)
 * filters it out with `humanTimeSql`. Reads that ask "is this task
 * placed" (unplace, skip, complete, the agent due-list) accept both
 * placement sources via `TASK_PLACEMENT_SOURCES_SQL`.
 *
 * Type-only imports on purpose: tasks.ts, time-entry.ts and agent-tasks.ts
 * all use these, and they already import each other.
 */
import type { Actor } from './agent-tasks.js';

export const TIME_ENTRY_SOURCES = [
  'placement',
  'agent_placement',
  'gcal-sync',
  'habit',
  'manual',
] as const;
export type TimeEntrySource = (typeof TIME_ENTRY_SOURCES)[number];

export const AGENT_PLACEMENT_SOURCE = 'agent_placement' satisfies TimeEntrySource;

/** `IN` list for "a placement of a task", human or agent. */
export const TASK_PLACEMENT_SOURCES_SQL = `('placement', 'agent_placement')`;

/**
 * SQL predicate: the entry is the human's time (anything but an agent
 * placement). `alias` is the time_entry alias in the query, or '' for
 * an unaliased `FROM time_entry`.
 */
export function humanTimeSql(alias = 'te'): string {
  return `${alias ? `${alias}.` : ''}source <> '${AGENT_PLACEMENT_SOURCE}'`;
}

/** The source a task placement is written with, by who executes the task. */
export function placementSourceFor(actor: Actor): 'placement' | 'agent_placement' {
  return actor === 'agent' ? AGENT_PLACEMENT_SOURCE : 'placement';
}
