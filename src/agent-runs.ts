/**
 * Agent runs and the hand-back loop (#36, #43 prototype; see
 * docs/ai-track.md).
 *
 * An agent-runnable task (`tasks.actor = 'agent'`) is executed by a
 * runtime outside calendrome — a Claude Code session, a `/loop` tick,
 * a routine. Calendrome only keeps the record: one `agent_runs` row
 * per execution, with status, wall-clock, a summary, output
 * references (branches, files, URLs) and free-text notes.
 *
 * Two things are deliberate here and should survive refactors:
 *
 * 1. **Agent wall-clock never becomes a `time_entry`.** The budget
 *    system (assignments, supply, timesheets) sums `time_entry`
 *    rows, and those are the human's hours. A run that took three
 *    hours of machine time is recorded on the run row only. Whether
 *    agent time should get its own envelope is an open decision in
 *    the design doc, not something this module settles.
 * 2. **The hand-back is an ordinary human task.** `handBackAgentRun`
 *    creates a review task (actor `human`, same project, `depends_on`
 *    the agent task) whose notes carry the results, and optionally
 *    places it through `placeTask` — so the review lands in the
 *    human's week through the same path as any other block, consumes
 *    the human's budget like any other block, and is confirmed in
 *    the same morning brief. No new surface to learn.
 *
 * Results also land where the owner looks for them: the run block is
 * appended to the agent task's `notes`, and mirrored onto the
 * UNCONFIRMED placement that triggered the run, so "what did the
 * agent do" is answered by the task and the placed block themselves.
 */
import type { DB } from './db/connection.js';
import type { CalendarClient } from './calendar/index.js';
import { now } from './clock.js';
import { toCanonicalUtc } from './day-range.js';
import { getTask, createTask, setTaskStatus, updateTask, type Task } from './tasks.js';
import { completeTask } from './time-log.js';
import { placeTask, assertFeedsTarget } from './placement.js';
import { recordEntityWrite } from './observability/spans.js';
import { TASK_PLACEMENT_SOURCES_SQL } from './time-entry-sources.js';

export const AGENT_RUN_STATUSES = ['running', 'succeeded', 'failed', 'cancelled'] as const;
export type AgentRunStatus = (typeof AGENT_RUN_STATUSES)[number];
const TERMINAL: ReadonlySet<string> = new Set(['succeeded', 'failed', 'cancelled']);

/** A reference to something the run produced: a branch, a file, a URL, a PR. */
export interface AgentRunOutput {
  kind: string;
  ref: string;
  label?: string;
}

export interface AgentRun {
  id: number;
  task_id: number;
  agent: string | null;
  status: AgentRunStatus;
  started_at: string;
  finished_at: string | null;
  time_entry_id: number | null;
  summary: string | null;
  outputs: AgentRunOutput[];
  notes: string | null;
  review_needed: boolean;
  review_task_id: number | null;
  /** The human block this run prepares for (copied from its placement at record time). */
  feeds_time_entry_id: number | null;
  /** When the run was handed back; a run that feeds a block may have no review task. */
  handed_back_at: string | null;
  created_at: string;
  updated_at: string;
}

interface AgentRunRow extends Omit<AgentRun, 'outputs' | 'review_needed'> {
  outputs: string;
  review_needed: number;
}

export interface RecordAgentRunInput {
  task_id: number;
  /** Free label for which runtime ran it ('claude-code', 'overnight/bugs', ...). */
  agent?: string | null;
  /** Default: 'succeeded' when finished_at is given, else 'running'. */
  status?: AgentRunStatus;
  /** Default: now. */
  started_at?: string;
  /** Required for a terminal status recorded after the fact; default now for a terminal status. */
  finished_at?: string | null;
  /** The placement that triggered it; default: the task's latest placement, if any. */
  time_entry_id?: number | null;
  summary?: string | null;
  outputs?: AgentRunOutput[];
  notes?: string | null;
  /** Default true: a finished run waits for the human until handed back and reviewed. */
  review_needed?: boolean;
  /** The human block the run prepares for; default: the triggering placement's link. */
  feeds_time_entry_id?: number | null;
}

export interface FinishAgentRunInput {
  status: Exclude<AgentRunStatus, 'running'>;
  /** Default: now. */
  finished_at?: string;
  summary?: string | null;
  /** Replaces the recorded outputs when given. */
  outputs?: AgentRunOutput[];
  /** Appended to the run's notes when given. */
  notes?: string | null;
  review_needed?: boolean;
}

function assertStatus(value: unknown): asserts value is AgentRunStatus {
  if (!AGENT_RUN_STATUSES.includes(value as AgentRunStatus)) {
    throw new Error(
      `status must be one of ${AGENT_RUN_STATUSES.join(', ')}; got ${String(value)}`,
    );
  }
}

export function normalizeOutputs(value: unknown): AgentRunOutput[] {
  if (value === undefined || value === null) return [];
  if (!Array.isArray(value)) throw new Error('outputs must be an array of {kind, ref, label?}');
  return value.map((o, i) => {
    if (
      typeof o !== 'object' || o === null ||
      typeof (o as any).kind !== 'string' || (o as any).kind.length === 0 ||
      typeof (o as any).ref !== 'string' || (o as any).ref.length === 0
    ) {
      throw new Error(`outputs[${i}] must be {kind: string, ref: string, label?: string}`);
    }
    const out: AgentRunOutput = { kind: (o as any).kind, ref: (o as any).ref };
    if (typeof (o as any).label === 'string') out.label = (o as any).label;
    return out;
  });
}

function rowToRun(row: AgentRunRow): AgentRun {
  return {
    ...row,
    outputs: JSON.parse(row.outputs) as AgentRunOutput[],
    review_needed: row.review_needed === 1,
  };
}

export function getAgentRun(db: DB, id: number): AgentRun | null {
  const row = db.prepare('SELECT * FROM agent_runs WHERE id = ?').get(id) as
    | AgentRunRow
    | undefined;
  return row ? rowToRun(row) : null;
}

function requireAgentTask(db: DB, taskId: number): Task {
  const task = getTask(db, taskId);
  if (!task) throw new Error(`task ${taskId} not found`);
  if (task.actor !== 'agent') {
    throw new Error(
      `task ${taskId} is not agent-runnable; update_task({ id: ${taskId}, actor: 'agent' }) first`,
    );
  }
  return task;
}

function latestPlacementId(db: DB, taskId: number): number | null {
  const row = db
    .prepare(
      `SELECT id FROM time_entry WHERE task_id = ? AND source IN ${TASK_PLACEMENT_SOURCES_SQL}
        ORDER BY start_at DESC, id DESC LIMIT 1`,
    )
    .get(taskId) as { id: number } | undefined;
  return row?.id ?? null;
}

/**
 * Record a run. Either a live one (`status: 'running'`, finish it
 * later with `finishAgentRun`) or a completed one recorded after the
 * fact. A NEW / SCHEDULED agent task moves to IN_PROGRESS; a terminal
 * run also appends its block to the task notes and the triggering
 * placement.
 */
export function recordAgentRun(db: DB, input: RecordAgentRunInput): AgentRun {
  const task = requireAgentTask(db, input.task_id);
  const status = input.status ?? (input.finished_at ? 'succeeded' : 'running');
  assertStatus(status);
  const startedAt = toCanonicalUtc(input.started_at ?? now(), 'started_at');
  let finishedAt: string | null = null;
  if (TERMINAL.has(status)) {
    finishedAt = toCanonicalUtc(input.finished_at ?? now(), 'finished_at');
    if (finishedAt < startedAt) {
      throw new Error(`finished_at must not be before started_at (${startedAt} -> ${finishedAt})`);
    }
  } else if (input.finished_at) {
    throw new Error("a running run has no finished_at; pass status 'succeeded' | 'failed' | 'cancelled'");
  }
  const outputs = normalizeOutputs(input.outputs);

  let timeEntryId: number | null;
  if (input.time_entry_id === undefined) {
    timeEntryId = latestPlacementId(db, task.id);
  } else if (input.time_entry_id === null) {
    timeEntryId = null;
  } else {
    const entry = db
      .prepare('SELECT task_id FROM time_entry WHERE id = ?')
      .get(input.time_entry_id) as { task_id: number | null } | undefined;
    if (!entry) throw new Error(`time_entry ${input.time_entry_id} not found`);
    if (entry.task_id !== task.id) {
      throw new Error(`time_entry ${input.time_entry_id} is not a placement of task ${task.id}`);
    }
    timeEntryId = input.time_entry_id;
  }

  let feedsId: number | null;
  if (input.feeds_time_entry_id === undefined) {
    feedsId =
      timeEntryId === null
        ? null
        : ((db
            .prepare('SELECT feeds_time_entry_id FROM time_entry WHERE id = ?')
            .get(timeEntryId) as { feeds_time_entry_id: number | null }).feeds_time_entry_id);
  } else if (input.feeds_time_entry_id === null) {
    feedsId = null;
  } else {
    assertFeedsTarget(db, task, input.feeds_time_entry_id);
    feedsId = input.feeds_time_entry_id;
  }

  const stamp = now();
  const id = db.transaction(() => {
    const result = db
      .prepare(
        `INSERT INTO agent_runs
           (task_id, agent, status, started_at, finished_at, time_entry_id,
            summary, outputs, notes, review_needed, feeds_time_entry_id, created_at, updated_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
      )
      .run(
        task.id,
        input.agent ?? null,
        status,
        startedAt,
        finishedAt,
        timeEntryId,
        input.summary ?? null,
        JSON.stringify(outputs),
        input.notes ?? null,
        (input.review_needed ?? true) ? 1 : 0,
        feedsId,
        stamp,
        stamp,
      );
    const runId = Number(result.lastInsertRowid);
    if (task.status === 'NEW' || task.status === 'SCHEDULED') {
      setTaskStatus(db, task.id, 'IN_PROGRESS');
    }
    if (TERMINAL.has(status)) attachRunToTask(db, getAgentRun(db, runId)!);
    return runId;
  })();
  recordEntityWrite({ entity_type: 'agent_run', entity_id: id });
  return getAgentRun(db, id)!;
}

/** Close a running run with its result. */
export function finishAgentRun(db: DB, id: number, input: FinishAgentRunInput): AgentRun {
  const run = getAgentRun(db, id);
  if (!run) throw new Error(`agent run ${id} not found`);
  if (run.status !== 'running') {
    throw new Error(`agent run ${id} already finished (${run.status})`);
  }
  assertStatus(input.status);
  if (!TERMINAL.has(input.status)) {
    throw new Error("finish requires status 'succeeded' | 'failed' | 'cancelled'");
  }
  const finishedAt = toCanonicalUtc(input.finished_at ?? now(), 'finished_at');
  if (finishedAt < run.started_at) {
    throw new Error(`finished_at must not be before started_at (${run.started_at} -> ${finishedAt})`);
  }
  const outputs = input.outputs === undefined ? run.outputs : normalizeOutputs(input.outputs);
  const notes =
    input.notes === undefined || input.notes === null
      ? run.notes
      : run.notes
        ? `${run.notes}\n${input.notes}`
        : input.notes;
  db.transaction(() => {
    db.prepare(
      `UPDATE agent_runs SET status = ?, finished_at = ?, summary = ?, outputs = ?,
         notes = ?, review_needed = ?, updated_at = ? WHERE id = ?`,
    ).run(
      input.status,
      finishedAt,
      input.summary === undefined ? run.summary : input.summary,
      JSON.stringify(outputs),
      notes,
      (input.review_needed ?? run.review_needed) ? 1 : 0,
      now(),
      id,
    );
    attachRunToTask(db, getAgentRun(db, id)!);
  })();
  recordEntityWrite({ entity_type: 'agent_run', entity_id: id });
  return getAgentRun(db, id)!;
}

/**
 * The run as a block of text for task notes — the one place the
 * owner reads results. Plain text, no markup assumptions.
 */
export function renderRunBlock(run: AgentRun): string {
  const span = run.finished_at
    ? `${run.started_at} to ${run.finished_at}`
    : `started ${run.started_at}`;
  const lines = [
    `--- Agent run #${run.id}: ${run.status} (${span}${run.agent ? `, agent: ${run.agent}` : ''}) ---`,
  ];
  if (run.summary) lines.push(run.summary);
  if (run.outputs.length > 0) {
    lines.push('Outputs:');
    for (const o of run.outputs) {
      lines.push(`- ${o.kind}: ${o.ref}${o.label ? ` (${o.label})` : ''}`);
    }
  }
  if (run.notes) lines.push(run.notes);
  return lines.join('\n');
}

/**
 * Append the run block to the agent task's notes and mirror it onto
 * the triggering placement while that placement is still UNCONFIRMED
 * (confirmed history is never relabelled — same rule as
 * `relabelTimeEntry`). Idempotent per run: a block already present is
 * replaced, not duplicated.
 */
function attachRunToTask(db: DB, run: AgentRun): void {
  const task = getTask(db, run.task_id)!;
  const block = renderRunBlock(run);
  const marker = `--- Agent run #${run.id}:`;
  const existing = task.notes ?? '';
  const start = existing.indexOf(marker);
  let notes: string;
  if (start === -1) {
    notes = existing ? `${existing}\n\n${block}` : block;
  } else {
    // Replace this run's previous block (up to the next run marker or end).
    const rest = existing.slice(start + marker.length);
    const next = rest.indexOf('\n--- Agent run #');
    const tail = next === -1 ? '' : rest.slice(next);
    notes = existing.slice(0, start) + block + tail;
  }
  updateTask(db, task.id, { notes });

  if (run.time_entry_id !== null) {
    const entryNotes = `${task.title}\n\n${block}`;
    db.prepare(
      `UPDATE time_entry SET notes = ?, updated_at = ? WHERE id = ? AND status = 'UNCONFIRMED'`,
    ).run(entryNotes, now(), run.time_entry_id);
  }
}

export interface HandBackInput {
  run_id: number;
  /** Default: "Review: <agent task title>". */
  review_title?: string;
  /** Default 30. */
  review_minutes?: number;
  /** ISO start; when given the review task is placed there via placeTask. */
  review_at?: string;
  /** Default: the agent task's priority. */
  review_priority?: Task['priority'];
  /** Default: true for a finished run — the agent's part is done once it is handed back. */
  complete_agent_task?: boolean;
}

export interface HandBackResult {
  run: AgentRun;
  agent_task: Task;
  /** Null when the run feeds a block and no review_at was given: the fed block is the review. */
  review_task: Task | null;
  review_placement: { time_entry_id: number; start_at: string; end_at: string } | null;
  /** The human block the results were attached to, when the run feeds one. */
  fed_block: { time_entry_id: number; start_at: string; end_at: string } | null;
  /** Plain-language note on where the review landed (or that it did not). */
  note: string | null;
}

interface FedBlock {
  id: number;
  start_at: string;
  end_at: string;
  status: string;
  notes: string | null;
}

/** The run's fed block, while it still exists and is pending. */
function liveFedBlock(db: DB, run: AgentRun): FedBlock | null {
  if (run.feeds_time_entry_id === null) return null;
  const row = db
    .prepare('SELECT id, start_at, end_at, status, notes FROM time_entry WHERE id = ?')
    .get(run.feeds_time_entry_id) as FedBlock | undefined;
  return row && row.status === 'UNCONFIRMED' ? row : null;
}

/** Append (or replace) the run block in a fed block's notes. */
function attachRunToFedBlock(db: DB, block: FedBlock, run: AgentRun, taskTitle: string): void {
  const marker = `--- Agent run #${run.id}:`;
  const text = `Prepared by agent task: ${taskTitle}\n${renderRunBlock(run)}`;
  const existing = block.notes ?? '';
  // One hand-back per run, so this appends exactly once; the guard only
  // protects against a replayed write.
  if (existing.includes(marker)) return;
  const notes = existing ? `${existing}\n\n${text}` : text;
  db.prepare('UPDATE time_entry SET notes = ?, updated_at = ? WHERE id = ?').run(
    notes,
    now(),
    block.id,
  );
  recordEntityWrite({ entity_type: 'time_entry', entity_id: block.id });
}

/**
 * Hand a finished run back to the human. One hand-back per run.
 *
 * - **The run feeds a block** (its placement named the human block it
 *   prepares for): the run block is appended to that block's notes and
 *   the block *is* the review. No review task is created unless
 *   `review_at` is given; confirming the fed block closes `review_open`.
 * - **Otherwise** (or with `review_at`): a review task is created in
 *   the same project (actor `human`, `depends_on` the agent task, notes
 *   = the run block) and placed at `review_at` when given. With neither
 *   a fed block nor `review_at` the review task is left unplaced, and
 *   the result's `note` says so (D12: calendrome never picks the slot).
 *
 * By default the agent task is completed so it leaves the board.
 */
export async function handBackAgentRun(
  db: DB,
  calendar: CalendarClient,
  input: HandBackInput,
): Promise<HandBackResult> {
  const run = getAgentRun(db, input.run_id);
  if (!run) throw new Error(`agent run ${input.run_id} not found`);
  if (run.status === 'running') {
    throw new Error(`agent run ${run.id} is still running; finish it before handing back`);
  }
  if (run.review_task_id !== null || run.handed_back_at !== null) {
    throw new Error(
      `agent run ${run.id} already handed back` +
        (run.review_task_id !== null ? ` (review task ${run.review_task_id})` : ''),
    );
  }
  const agentTask = getTask(db, run.task_id)!;
  const minutes = input.review_minutes ?? 30;
  if (!Number.isInteger(minutes) || minutes <= 0) {
    throw new Error('review_minutes must be a positive integer');
  }
  const fed = liveFedBlock(db, run);
  const wantReviewTask = fed === null || input.review_at !== undefined;

  const reviewTask = db.transaction(() => {
    let review: Task | null = null;
    if (wantReviewTask) {
      review = createTask(db, {
        project_id: agentTask.project_id,
        title: input.review_title ?? `Review: ${agentTask.title}`,
        notes: `Hand-back from agent run #${run.id} on task #${agentTask.id} (${agentTask.title}).\n\n${renderRunBlock(run)}`,
        priority: input.review_priority ?? agentTask.priority,
        duration_minutes: minutes,
        depends_on: agentTask.id,
        actor: 'human',
      });
    }
    if (fed !== null) attachRunToFedBlock(db, fed, run, agentTask.title);
    db.prepare(
      `UPDATE agent_runs SET review_task_id = ?, review_needed = 1, handed_back_at = ?,
         updated_at = ? WHERE id = ?`,
    ).run(review?.id ?? null, now(), now(), run.id);
    return review;
  })();
  recordEntityWrite({ entity_type: 'agent_run', entity_id: run.id });

  let placement: HandBackResult['review_placement'] = null;
  if (reviewTask !== null && input.review_at !== undefined) {
    const placed = await placeTask(db, calendar, {
      task_id: reviewTask.id,
      start: input.review_at,
    });
    const row = db
      .prepare('SELECT start_at, end_at FROM time_entry WHERE id = ?')
      .get(placed.time_entry_id) as { start_at: string; end_at: string };
    placement = { time_entry_id: placed.time_entry_id, ...row };
  }

  if (input.complete_agent_task ?? true) {
    const current = getTask(db, agentTask.id)!;
    if (current.status !== 'COMPLETE' && current.status !== 'ARCHIVED') {
      await completeTask(db, calendar, agentTask.id);
    }
  }

  let note: string | null = null;
  if (fed !== null && reviewTask === null) {
    note = `Results attached to the block it feeds (time_entry ${fed.id}, ${fed.start_at}); that block is the review.`;
  } else if (fed === null && run.feeds_time_entry_id !== null && placement === null) {
    note = `The block this run fed (time_entry ${run.feeds_time_entry_id}) is no longer pending; review task #${reviewTask!.id} is unplaced. Place it with place_task.`;
  } else if (placement === null && reviewTask !== null) {
    note = `Review task #${reviewTask.id} is unplaced; place it with place_task or it waits in the task panel.`;
  }

  return {
    run: getAgentRun(db, run.id)!,
    agent_task: getTask(db, agentTask.id)!,
    review_task: reviewTask === null ? null : getTask(db, reviewTask.id)!,
    review_placement: placement,
    fed_block: fed === null ? null : { time_entry_id: fed.id, start_at: fed.start_at, end_at: fed.end_at },
    note,
  };
}

export interface ListAgentRunsOptions {
  task_id?: number;
  status?: AgentRunStatus;
  /** true: only runs the human still owes a look (finished, review_needed, review task not done). */
  review_open?: boolean;
  /** Default 50, newest first. */
  limit?: number;
}

export interface AgentRunListRow extends AgentRun {
  task_title: string;
  project_id: string;
  task_status: string;
  review_task_title: string | null;
  review_task_status: string | null;
  review_start_at: string | null;
  review_end_at: string | null;
  /** The run's own (agent) placement span, while it exists. */
  placement_start_at: string | null;
  placement_end_at: string | null;
  /** The fed human block, while it exists. */
  feeds_start_at: string | null;
  feeds_end_at: string | null;
  feeds_status: string | null;
  feeds_title: string | null;
  /** Derived: the human still has to look at this. */
  review_open: boolean;
}

/**
 * Expects `r` (run), `rt` (review task) and `fb` (fed block) aliases.
 * Open: finished, needs review, and neither the review task is done nor
 * (for a run with no review task) its fed block confirmed.
 */
export const REVIEW_OPEN_SQL = `(r.status != 'running' AND r.review_needed = 1
  AND (rt.id IS NULL OR rt.status NOT IN ('COMPLETE', 'ARCHIVED'))
  AND NOT (rt.id IS NULL AND fb.status IS NOT NULL AND fb.status = 'CONFIRMED'))`;

/**
 * Runs with their task, project, and review state — the read behind
 * `list_agent_runs` and `GET /api/agent-runs`. `review_open` is
 * derived, never stored: completing the review task closes it.
 */
export function listAgentRuns(db: DB, opts: ListAgentRunsOptions = {}): AgentRunListRow[] {
  const where: string[] = [];
  const values: unknown[] = [];
  if (opts.task_id !== undefined) {
    where.push('r.task_id = ?');
    values.push(opts.task_id);
  }
  if (opts.status !== undefined) {
    assertStatus(opts.status);
    where.push('r.status = ?');
    values.push(opts.status);
  }
  if (opts.review_open === true) where.push(REVIEW_OPEN_SQL);
  if (opts.review_open === false) where.push(`NOT ${REVIEW_OPEN_SQL}`);
  const limit = opts.limit ?? 50;
  if (!Number.isInteger(limit) || limit <= 0) throw new Error('limit must be a positive integer');
  const rows = db
    .prepare(
      `SELECT r.*,
              t.title AS task_title, t.project_id AS project_id, t.status AS task_status,
              rt.title AS review_task_title, rt.status AS review_task_status,
              rp.start_at AS review_start_at, rp.end_at AS review_end_at,
              ap.start_at AS placement_start_at, ap.end_at AS placement_end_at,
              fb.start_at AS feeds_start_at, fb.end_at AS feeds_end_at,
              fb.status AS feeds_status,
              COALESCE(ft.title, fg.title, fb.notes) AS feeds_title,
              ${REVIEW_OPEN_SQL} AS review_open
         FROM agent_runs r
         JOIN tasks t ON t.id = r.task_id
         LEFT JOIN tasks rt ON rt.id = r.review_task_id
         LEFT JOIN time_entry ap ON ap.id = r.time_entry_id
         LEFT JOIN time_entry fb ON fb.id = r.feeds_time_entry_id
         LEFT JOIN tasks ft ON ft.id = fb.task_id
         LEFT JOIN goals fg ON fg.id = fb.goal_id
         LEFT JOIN time_entry rp ON rp.id = (
           SELECT id FROM time_entry
            WHERE task_id = r.review_task_id AND source = 'placement'
            ORDER BY start_at DESC, id DESC LIMIT 1)
        ${where.length ? `WHERE ${where.join(' AND ')}` : ''}
        ORDER BY r.id DESC
        LIMIT ?`,
    )
    .all(...values, limit) as (AgentRunRow & Omit<AgentRunListRow, keyof AgentRun | 'review_open'> & { review_open: number })[];
  return rows.map((row) => ({
    ...rowToRun(row),
    task_title: row.task_title,
    project_id: row.project_id,
    task_status: row.task_status,
    review_task_title: row.review_task_title,
    review_task_status: row.review_task_status,
    review_start_at: row.review_start_at,
    review_end_at: row.review_end_at,
    placement_start_at: row.placement_start_at,
    placement_end_at: row.placement_end_at,
    feeds_start_at: row.feeds_start_at,
    feeds_end_at: row.feeds_end_at,
    feeds_status: row.feeds_status,
    feeds_title: row.feeds_title,
    review_open: row.review_open === 1,
  }));
}

/** The GUI payload: runs plus the two counts a panel badge needs. */
export function buildAgentRunsPayload(db: DB, opts: ListAgentRunsOptions = {}) {
  const runs = listAgentRuns(db, opts);
  const counts = db
    .prepare(
      `SELECT
         SUM(r.status = 'running') AS running,
         SUM(${REVIEW_OPEN_SQL}) AS review_open
       FROM agent_runs r
       LEFT JOIN tasks rt ON rt.id = r.review_task_id
       LEFT JOIN time_entry fb ON fb.id = r.feeds_time_entry_id`,
    )
    .get() as { running: number | null; review_open: number | null };
  return {
    runs,
    counts: { running: counts.running ?? 0, review_open: counts.review_open ?? 0 },
  };
}
