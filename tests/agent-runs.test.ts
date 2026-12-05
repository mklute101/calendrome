import { describe, it, expect, afterEach, beforeAll, afterAll } from 'vitest';
import { mkdtempSync, rmSync, copyFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import type { Server } from 'node:http';
import { freshDb } from './helpers/db.js';
import { openDatabase } from '../src/db/connection.js';
import { migrate } from '../src/db/migrate.js';
import { createProject } from '../src/projects.js';
import { createTask, getTask, setTaskStatus } from '../src/tasks.js';
import { placeTask } from '../src/placement.js';
import { completeTask } from '../src/time-log.js';
import { confirmTimeEntry, skipTimeEntry } from '../src/time-entry.js';
import { FakeCalendarClient } from '../src/calendar/fake.js';
import { getProjectBudget } from '../src/budgets.js';
import {
  recordAgentRun,
  finishAgentRun,
  handBackAgentRun,
  listAgentRuns,
  getAgentRun,
  buildAgentRunsPayload,
  renderRunBlock,
} from '../src/agent-runs.js';
import { buildTools } from '../src/mcp/tools/index.js';
import { createApp } from '../src/gui/server.js';

/**
 * Agent runs and the hand-back loop (#36, #43 prototype;
 * docs/ai-track.md). The two invariants under test: agent wall-clock
 * never becomes a time_entry (so it cannot consume the human's
 * budget), and the hand-back is an ordinary human task + placement
 * that does.
 */

const NOW = '2026-07-15T08:00:00Z';

function setup() {
  process.env.CALENDROME_NOW = NOW;
  const db = freshDb();
  createProject(db, { id: 'acme', name: 'Acme', prefix: 'ACME', weekly_budget_minutes: 600 });
  const calendar = new FakeCalendarClient();
  const agentTask = createTask(db, {
    project_id: 'acme',
    title: 'Fix the flaky suite',
    notes: 'Run the suite, bisect, fix.',
    duration_minutes: 120,
    actor: 'agent',
    priority: 'HIGH',
  });
  return { db, calendar, agentTask };
}

afterEach(() => {
  delete process.env.CALENDROME_NOW;
});

describe('agent_runs migration', () => {
  it('is additive and idempotent on a fresh database', () => {
    const db = openDatabase(':memory:');
    migrate(db);
    migrate(db);
    const tables = (db
      .prepare("SELECT name FROM sqlite_master WHERE type='table'")
      .all() as { name: string }[]).map((r) => r.name);
    expect(tables).toContain('agent_runs');
  });

  it('migrates a temp copy of the shipped demo DB without touching existing rows', () => {
    const dir = mkdtempSync(join(tmpdir(), 'calendrome-agent-runs-'));
    try {
      const path = join(dir, 'demo.db');
      copyFileSync(join(process.cwd(), 'demo', 'calendrome-demo.db'), path);
      const db = openDatabase(path);
      const before = {
        tasks: (db.prepare('SELECT COUNT(*) AS n FROM tasks').get() as { n: number }).n,
        entries: (db.prepare('SELECT COUNT(*) AS n FROM time_entry').get() as { n: number }).n,
      };
      migrate(db);
      migrate(db);
      const after = {
        tasks: (db.prepare('SELECT COUNT(*) AS n FROM tasks').get() as { n: number }).n,
        entries: (db.prepare('SELECT COUNT(*) AS n FROM time_entry').get() as { n: number }).n,
      };
      expect(after).toEqual(before);
      expect((db.prepare('SELECT COUNT(*) AS n FROM agent_runs').get() as { n: number }).n).toBe(0);
      // Every pre-existing task is human; the column is there with its default.
      expect(
        (db.prepare("SELECT COUNT(*) AS n FROM tasks WHERE actor != 'human'").get() as { n: number }).n,
      ).toBe(0);
      db.close();
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});

describe('recordAgentRun / finishAgentRun', () => {
  it('refuses a task that is not agent-runnable', () => {
    const { db } = setup();
    const human = createTask(db, { project_id: 'acme', title: 'Human task' });
    expect(() => recordAgentRun(db, { task_id: human.id })).toThrow(/not agent-runnable/);
    expect(() => recordAgentRun(db, { task_id: 9999 })).toThrow(/not found/);
  });

  it('records a live run, moves the task to IN_PROGRESS, links the latest placement', async () => {
    const { db, calendar, agentTask } = setup();
    const placed = await placeTask(db, calendar, { task_id: agentTask.id, start: '2026-07-15T02:00:00Z' });
    expect(getTask(db, agentTask.id)!.status).toBe('SCHEDULED');

    const run = recordAgentRun(db, {
      task_id: agentTask.id,
      agent: 'overnight/bugs',
      started_at: '2026-07-15T02:00:00Z',
    });
    expect(run.status).toBe('running');
    expect(run.started_at).toBe('2026-07-15T02:00:00Z');
    expect(run.finished_at).toBeNull();
    expect(run.time_entry_id).toBe(placed.time_entry_id);
    expect(run.outputs).toEqual([]);
    expect(run.review_needed).toBe(true);
    expect(getTask(db, agentTask.id)!.status).toBe('IN_PROGRESS');
    // A running run has not written to the task notes yet.
    expect(getTask(db, agentTask.id)!.notes).toBe('Run the suite, bisect, fix.');

    const done = finishAgentRun(db, run.id, {
      status: 'succeeded',
      finished_at: '2026-07-15T03:10:00Z',
      summary: 'Bisected to the timezone helper; fixed and green.',
      outputs: [
        { kind: 'branch', ref: 'overnight/bugs' },
        { kind: 'file', ref: 'REVIEW.md', label: 'what changed' },
      ],
      notes: 'One test skipped pending a product call.',
    });
    expect(done.status).toBe('succeeded');
    expect(done.finished_at).toBe('2026-07-15T03:10:00Z');
    expect(done.outputs).toHaveLength(2);

    // The block lands on the task notes and the UNCONFIRMED placement.
    const notes = getTask(db, agentTask.id)!.notes!;
    expect(notes.startsWith('Run the suite, bisect, fix.')).toBe(true);
    expect(notes).toContain(`--- Agent run #${run.id}: succeeded (2026-07-15T02:00:00Z to 2026-07-15T03:10:00Z, agent: overnight/bugs) ---`);
    expect(notes).toContain('Bisected to the timezone helper');
    expect(notes).toContain('- branch: overnight/bugs');
    expect(notes).toContain('- file: REVIEW.md (what changed)');
    expect(notes).toContain('One test skipped');
    const entry = db.prepare('SELECT notes FROM time_entry WHERE id = ?').get(placed.time_entry_id) as { notes: string };
    expect(entry.notes).toContain('Fix the flaky suite');
    expect(entry.notes).toContain(`--- Agent run #${run.id}:`);

    expect(() => finishAgentRun(db, run.id, { status: 'failed' })).toThrow(/already finished/);
  });

  it('records a finished run after the fact and never writes a time_entry', () => {
    const { db, agentTask } = setup();
    const entriesBefore = (db.prepare('SELECT COUNT(*) AS n FROM time_entry').get() as { n: number }).n;
    const run = recordAgentRun(db, {
      task_id: agentTask.id,
      started_at: '2026-07-15T01:00:00Z',
      finished_at: '2026-07-15T04:00:00Z',
      summary: 'Three hours of machine time.',
    });
    expect(run.status).toBe('succeeded');
    expect(run.time_entry_id).toBeNull(); // never placed
    expect((db.prepare('SELECT COUNT(*) AS n FROM time_entry').get() as { n: number }).n).toBe(entriesBefore);
    const budget = getProjectBudget(db, 'acme', '2026-07-13');
    expect(budget.confirmed_minutes).toBe(0);
    expect(budget.scheduled_minutes).toBe(0);
    expect(getTask(db, agentTask.id)!.notes).toContain('Three hours of machine time.');
  });

  it('validates status, timestamps and outputs', () => {
    const { db, agentTask } = setup();
    expect(() => recordAgentRun(db, { task_id: agentTask.id, status: 'done' as never })).toThrow(/status must be one of/);
    expect(() => recordAgentRun(db, { task_id: agentTask.id, finished_at: '2026-07-15T09:00:00Z', status: 'running' })).toThrow(/running run has no finished_at/);
    expect(() =>
      recordAgentRun(db, { task_id: agentTask.id, started_at: '2026-07-15T05:00:00Z', finished_at: '2026-07-15T04:00:00Z' }),
    ).toThrow(/finished_at must not be before/);
    expect(() => recordAgentRun(db, { task_id: agentTask.id, outputs: [{ kind: 'x' }] as never })).toThrow(/outputs\[0\]/);
    expect(() => recordAgentRun(db, { task_id: agentTask.id, started_at: 'last night' })).toThrow(/started_at/);
    expect(() => recordAgentRun(db, { task_id: agentTask.id, time_entry_id: 4242 })).toThrow(/not found/);
    const other = createTask(db, { project_id: 'acme', title: 'Other agent task', actor: 'agent' });
    const otherRun = recordAgentRun(db, { task_id: other.id });
    expect(getAgentRun(db, otherRun.id)!.task_id).toBe(other.id);
    expect(getAgentRun(db, 9999)).toBeNull();
  });

  it('re-finishing is rejected but re-rendering a block replaces rather than duplicates', () => {
    const { db, agentTask } = setup();
    const first = recordAgentRun(db, { task_id: agentTask.id, finished_at: NOW, summary: 'first' });
    const second = recordAgentRun(db, { task_id: agentTask.id, finished_at: NOW, summary: 'second' });
    const notes = getTask(db, agentTask.id)!.notes!;
    expect(notes.split('--- Agent run #').length - 1).toBe(2);
    expect(notes.indexOf(`#${first.id}:`)).toBeLessThan(notes.indexOf(`#${second.id}:`));
    expect(renderRunBlock(second)).toContain('second');
  });

  it('survives the triggering placement being skipped (FK SET NULL)', async () => {
    const { db, calendar, agentTask } = setup();
    const placed = await placeTask(db, calendar, { task_id: agentTask.id, start: '2026-07-15T02:00:00Z' });
    const run = recordAgentRun(db, { task_id: agentTask.id });
    expect(run.time_entry_id).toBe(placed.time_entry_id);
    skipTimeEntry(db, placed.time_entry_id);
    expect(getAgentRun(db, run.id)!.time_entry_id).toBeNull();
  });
});

describe('handBackAgentRun', () => {
  it('creates the review task in the human week, places it, completes the agent task', async () => {
    const { db, calendar, agentTask } = setup();
    const placed = await placeTask(db, calendar, { task_id: agentTask.id, start: '2026-07-15T02:00:00Z' });
    const run = recordAgentRun(db, {
      task_id: agentTask.id,
      agent: 'overnight/bugs',
      started_at: '2026-07-15T02:00:00Z',
      finished_at: '2026-07-15T03:10:00Z',
      summary: 'Fixed and green.',
      outputs: [{ kind: 'branch', ref: 'overnight/bugs' }],
    });

    const result = await handBackAgentRun(db, calendar, {
      run_id: run.id,
      review_at: '2026-07-15T14:00:00Z',
      review_minutes: 45,
    });

    expect(result.review_task!.actor).toBe('human');
    expect(result.review_task!.project_id).toBe('acme');
    expect(result.review_task!.title).toBe('Review: Fix the flaky suite');
    expect(result.review_task!.priority).toBe('HIGH');
    expect(result.review_task!.duration_minutes).toBe(45);
    expect(result.review_task!.depends_on).toBe(agentTask.id);
    expect(result.review_task!.status).toBe('SCHEDULED');
    expect(result.review_task!.notes).toContain(`Hand-back from agent run #${run.id}`);
    expect(result.review_task!.notes).toContain('Fixed and green.');
    expect(result.review_task!.notes).toContain('- branch: overnight/bugs');
    expect(result.review_placement).toEqual({
      time_entry_id: expect.any(Number),
      start_at: '2026-07-15T14:00:00Z',
      end_at: '2026-07-15T14:45:00Z',
    });
    expect(result.run.review_task_id).toBe(result.review_task!.id);
    expect(result.agent_task.status).toBe('COMPLETE');

    // The agent's own placement had already started, so completeTask leaves
    // it on the grid; it is agent time (D1), so the review placement is the
    // only human budget line.
    const entry = db.prepare('SELECT status, source FROM time_entry WHERE id = ?').get(placed.time_entry_id) as { status: string; source: string };
    expect(entry).toEqual({ status: 'UNCONFIRMED', source: 'agent_placement' });
    const budget = getProjectBudget(db, 'acme', '2026-07-13');
    expect(budget.scheduled_minutes).toBe(45);

    // review_open until the review task completes.
    let [row] = listAgentRuns(db, { review_open: true });
    expect(row.id).toBe(run.id);
    expect(row.review_task_title).toBe('Review: Fix the flaky suite');
    expect(row.review_task_status).toBe('SCHEDULED');
    expect(row.review_start_at).toBe('2026-07-15T14:00:00Z');
    expect(row.review_open).toBe(true);
    confirmTimeEntry(db, result.review_placement!.time_entry_id, { actual_minutes: 30 });
    await completeTask(db, calendar, result.review_task!.id);
    expect(listAgentRuns(db, { review_open: true })).toEqual([]);
    [row] = listAgentRuns(db, { task_id: agentTask.id });
    expect(row.review_open).toBe(false);
    expect(row.task_status).toBe('COMPLETE');

    await expect(handBackAgentRun(db, calendar, { run_id: run.id })).rejects.toThrow(/already handed back/);
  });

  it('refuses a running run, allows no placement and keeping the agent task open', async () => {
    const { db, calendar, agentTask } = setup();
    const live = recordAgentRun(db, { task_id: agentTask.id });
    await expect(handBackAgentRun(db, calendar, { run_id: live.id })).rejects.toThrow(/still running/);
    await expect(handBackAgentRun(db, calendar, { run_id: 9999 })).rejects.toThrow(/not found/);
    finishAgentRun(db, live.id, { status: 'failed', summary: 'Blocked on credentials.' });

    const result = await handBackAgentRun(db, calendar, {
      run_id: live.id,
      review_title: 'Unblock the agent',
      review_priority: 'CRITICAL',
      complete_agent_task: false,
    });
    expect(result.review_placement).toBeNull();
    expect(result.review_task!.status).toBe('NEW');
    expect(result.review_task!.title).toBe('Unblock the agent');
    expect(result.review_task!.priority).toBe('CRITICAL');
    expect(result.agent_task.status).toBe('IN_PROGRESS');
    await expect(
      handBackAgentRun(db, calendar, { run_id: recordAgentRun(db, { task_id: agentTask.id, finished_at: NOW }).id, review_minutes: 0 }),
    ).rejects.toThrow(/review_minutes/);
  });

  it('review_needed: false runs never show as review_open', () => {
    const { db, agentTask } = setup();
    recordAgentRun(db, { task_id: agentTask.id, finished_at: NOW, review_needed: false, summary: 'lint only' });
    expect(listAgentRuns(db, { review_open: true })).toEqual([]);
    expect(listAgentRuns(db, { review_open: false })).toHaveLength(1);
    const payload = buildAgentRunsPayload(db);
    expect(payload.counts).toEqual({ running: 0, review_open: 0 });
  });
});

describe('listAgentRuns / buildAgentRunsPayload', () => {
  it('orders newest first, filters by status and task, counts running and review_open', () => {
    const { db, agentTask } = setup();
    const other = createTask(db, { project_id: 'acme', title: 'Nightly report', actor: 'agent' });
    const a = recordAgentRun(db, { task_id: agentTask.id, finished_at: NOW, summary: 'a' });
    const b = recordAgentRun(db, { task_id: other.id });
    const c = recordAgentRun(db, { task_id: agentTask.id, status: 'failed', finished_at: NOW });
    expect(listAgentRuns(db).map((r) => r.id)).toEqual([c.id, b.id, a.id]);
    expect(listAgentRuns(db, { status: 'running' }).map((r) => r.id)).toEqual([b.id]);
    expect(listAgentRuns(db, { task_id: other.id }).map((r) => r.task_title)).toEqual(['Nightly report']);
    expect(listAgentRuns(db, { limit: 1 }).map((r) => r.id)).toEqual([c.id]);
    expect(() => listAgentRuns(db, { limit: 0 })).toThrow(/limit/);
    expect(() => listAgentRuns(db, { status: 'weird' as never })).toThrow(/status must be one of/);
    const payload = buildAgentRunsPayload(db);
    expect(payload.runs).toHaveLength(3);
    expect(payload.counts).toEqual({ running: 1, review_open: 2 });
    expect(payload.runs[0].project_id).toBe('acme');
  });
});

describe('MCP tools', () => {
  it('record -> finish -> hand_back -> list through the tool handlers', async () => {
    const { db, calendar, agentTask } = setup();
    const tools = buildTools(db, { calendar });
    const tool = (name: string) => tools.find((x: any) => x.name === name)!;

    const { run } = await tool('record_agent_run').handler({ task_id: agentTask.id, agent: 'claude-code' });
    expect(run.status).toBe('running');
    const finished = await tool('finish_agent_run').handler({
      id: run.id,
      status: 'succeeded',
      summary: 'done',
      outputs: [{ kind: 'url', ref: 'https://example.invalid/run/1' }],
    });
    expect(finished.run.outputs).toEqual([{ kind: 'url', ref: 'https://example.invalid/run/1' }]);
    const handed = await tool('hand_back_agent_run').handler({ run_id: run.id, review_at: '2026-07-16T09:00:00Z' });
    expect(handed.review_task.actor).toBe('human');
    expect(handed.review_placement.start_at).toBe('2026-07-16T09:00:00Z');
    expect(handed.agent_task.status).toBe('COMPLETE');
    const listed = await tool('list_agent_runs').handler({ review_open: true });
    expect(listed.runs.map((r: any) => r.id)).toEqual([run.id]);
    expect(listed.runs[0].review_task_title).toBe('Review: Fix the flaky suite');

    // Recording after the fact in one call, and the validation surfaces as a thrown error.
    const retro = await tool('record_agent_run').handler({
      task_id: agentTask.id,
      started_at: '2026-07-15T01:00:00Z',
      finished_at: '2026-07-15T02:00:00Z',
      status: 'failed',
      notes: 'rate limited',
    });
    expect(retro.run.status).toBe('failed');
    await expect(tool('record_agent_run').handler({ task_id: agentTask.id, outputs: 'nope' })).rejects.toThrow(/outputs must be an array/);
    const human = createTask(db, { project_id: 'acme', title: 'Mine' });
    await expect(tool('record_agent_run').handler({ task_id: human.id })).rejects.toThrow(/not agent-runnable/);
    // Marking it agent-runnable is update_task.
    await tool('update_task').handler({ id: human.id, actor: 'agent' });
    expect((await tool('record_agent_run').handler({ task_id: human.id })).run.task_id).toBe(human.id);
  });
});

describe('GET /api/agent-runs', () => {
  let dir: string;
  let server: Server;
  let base: string;

  beforeAll(async () => {
    process.env.CALENDROME_NOW = NOW;
    dir = mkdtempSync(join(tmpdir(), 'calendrome-agent-runs-http-'));
    const dbPath = join(dir, 'calendrome.db');
    const db = openDatabase(dbPath);
    migrate(db);
    createProject(db, { id: 'acme', name: 'Acme', prefix: 'ACME' });
    const task = createTask(db, { project_id: 'acme', title: 'Agent job', actor: 'agent' });
    recordAgentRun(db, { task_id: task.id, finished_at: NOW, summary: 'ok' });
    recordAgentRun(db, { task_id: task.id });
    db.close();
    const app = createApp(dbPath, new FakeCalendarClient());
    await new Promise<void>((resolve) => {
      server = app.listen(0, '127.0.0.1', () => resolve());
    });
    const addr = server.address();
    if (addr === null || typeof addr === 'string') throw new Error('no port');
    base = `http://127.0.0.1:${addr.port}`;
  });

  afterAll(async () => {
    await new Promise((resolve) => server.close(resolve));
    rmSync(dir, { recursive: true, force: true });
    delete process.env.CALENDROME_NOW;
  });

  it('returns runs with counts and honors filters', async () => {
    const all = (await (await fetch(`${base}/api/agent-runs`)).json()) as any;
    expect(all.runs).toHaveLength(2);
    expect(all.counts).toEqual({ running: 1, review_open: 1 });
    expect(all.runs[1].task_title).toBe('Agent job');
    const open = (await (await fetch(`${base}/api/agent-runs?review_open=1`)).json()) as any;
    expect(open.runs).toHaveLength(1);
    expect(open.runs[0].summary).toBe('ok');
    const running = (await (await fetch(`${base}/api/agent-runs?status=running&limit=5`)).json()) as any;
    expect(running.runs).toHaveLength(1);
    const bad = await fetch(`${base}/api/agent-runs?status=bogus`);
    expect(bad.status).toBe(400);
  });
});
