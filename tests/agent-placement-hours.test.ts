import { describe, it, expect, afterEach, vi } from 'vitest';
import { mkdtempSync, rmSync, existsSync, readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { freshDb } from './helpers/db.js';
import { openDatabase } from '../src/db/connection.js';
import { migrate, preAgentPlacementBackupPath } from '../src/db/migrate.js';
import { createProject } from '../src/projects.js';
import { createTask, setTaskStatus, updateTask } from '../src/tasks.js';
import { placeTask, unplaceTask } from '../src/placement.js';
import { insertTimeEntry, listPendingReview, skipTimeEntry } from '../src/time-entry.js';
import { FakeCalendarClient } from '../src/calendar/fake.js';
import { getProjectBudget } from '../src/budgets.js';
import { getEnvelopes } from '../src/assignments.js';
import { computeWeekSupply } from '../src/supply.js';
import { getTimesheetSummary, exportTimesheet } from '../src/timesheet.js';
import { harvestPushTimesheet } from '../src/harvest/push.js';
import type { HarvestClient } from '../src/harvest/client.js';
import { buildWeekInsights } from '../src/insights.js';
import { buildWrapped } from '../src/wrapped.js';
import { getWeekSummary } from '../src/week-plan.js';
import { proposeWeekLayout } from '../src/layout.js';
import { listDueAgentTasks } from '../src/agent-tasks.js';
import { completeTask } from '../src/time-log.js';

/**
 * D1 (docs/ai-track.md), decided as option (a): placing an agent task
 * is scheduling intent for the agent, never the human's time. Its
 * placement carries source `agent_placement`, and every reader of the
 * human's hours leaves it out. The runtime's due-list still finds it.
 */

const WEEK = '2026-07-13'; // Monday
const NOW = '2026-07-15T12:00:00Z'; // Wednesday noon

afterEach(() => {
  delete process.env.CALENDROME_NOW;
});

function setup() {
  process.env.CALENDROME_NOW = NOW;
  const db = freshDb();
  createProject(db, {
    id: 'acme',
    name: 'Acme',
    prefix: 'ACME',
    weekly_budget_minutes: 600,
    harvest_project_id: 101,
    harvest_task_id: 202,
  });
  const calendar = new FakeCalendarClient();
  const human = createTask(db, { project_id: 'acme', title: 'Write report', duration_minutes: 60 });
  const agent = createTask(db, {
    project_id: 'acme',
    title: 'Draft the report outline',
    duration_minutes: 120,
    actor: 'agent',
  });
  // An agent task finished earlier in the week (wrapped counts completed tasks).
  const doneAgent = createTask(db, {
    project_id: 'acme',
    title: 'Collect the numbers',
    duration_minutes: 60,
    actor: 'agent',
  });
  setTaskStatus(db, doneAgent.id, 'COMPLETE');
  return { db, calendar, human, agent, doneAgent };
}

const mockHarvest = () => {
  let next = 1000;
  return {
    createTimeEntry: vi.fn(async () => ({ id: next++, project: { id: 1, name: 'P' }, task: { id: 1, name: 'T' }, spent_date: '', hours: 0, notes: null })),
    updateTimeEntry: vi.fn(async () => ({ id: 1, project: { id: 1, name: 'P' }, task: { id: 1, name: 'T' }, spent_date: '', hours: 0, notes: null })),
    listTimeEntries: vi.fn(async () => []),
    listProjects: vi.fn(async () => []),
  } as unknown as HarvestClient;
};

describe('agent placements are not human time (D1)', () => {
  it('placeTask writes agent_placement for an agent task and placement for a human one', async () => {
    const { db, calendar, human, agent } = setup();
    const h = await placeTask(db, calendar, { task_id: human.id, start: '2026-07-15T14:00:00Z' });
    const a = await placeTask(db, calendar, { task_id: agent.id, start: '2026-07-16T01:00:00Z' });
    const src = (id: number) =>
      (db.prepare('SELECT source FROM time_entry WHERE id = ?').get(id) as { source: string }).source;
    expect(src(h.time_entry_id)).toBe('placement');
    expect(src(a.time_entry_id)).toBe('agent_placement');
  });

  it('every reader of the human week is unchanged by agent placements, pending or confirmed', async () => {
    const { db, calendar, human, agent, doneAgent } = setup();
    // Human baseline: a confirmed log on Tuesday and a pending block on Wednesday.
    insertTimeEntry(db, {
      task_id: human.id,
      project_id: 'acme',
      start_at: '2026-07-14T10:00:00Z',
      end_at: '2026-07-14T11:00:00Z',
      actual_minutes: 60,
      status: 'CONFIRMED',
      confirmed_at: '2026-07-14T11:00:00Z',
      source: 'manual',
    });
    await placeTask(db, calendar, { task_id: human.id, start: '2026-07-15T14:00:00Z' });

    const read = () => ({
      budget: getProjectBudget(db, 'acme', WEEK),
      envelopes: getEnvelopes(db, WEEK),
      supply: computeWeekSupply(db, WEEK),
      pending: listPendingReview(db, { category: 'all', from: '2026-07-01', to: '2026-07-31' }).map((r) => r.id),
      summary: getTimesheetSummary(db, '2026-07-01', '2026-07-31', { categories: ['work', 'personal'] }),
      csv: exportTimesheet(db, '2026-07-01', '2026-07-31'),
      insights: buildWeekInsights(db, WEEK),
      wrapped: buildWrapped(db, 2026),
      week: getWeekSummary(db, WEEK),
      layout: proposeWeekLayout(db, WEEK, { from: NOW }),
    });
    const before = read();
    expect(before.budget.scheduled_minutes).toBe(60);
    expect(before.budget.confirmed_minutes).toBe(60);

    // Agent work: a pending block inside the work window on Thursday, one
    // overnight (outside the window), and a block someone confirmed.
    await placeTask(db, calendar, { task_id: agent.id, start: '2026-07-16T10:00:00Z' });
    await placeTask(db, calendar, { task_id: agent.id, start: '2026-07-17T01:00:00Z' });
    insertTimeEntry(db, {
      task_id: doneAgent.id,
      project_id: 'acme',
      start_at: '2026-07-14T02:00:00Z',
      end_at: '2026-07-14T03:00:00Z',
      status: 'CONFIRMED',
      confirmed_at: '2026-07-14T08:00:00Z',
      source: 'agent_placement',
    });

    const after = read();
    expect(after.budget).toEqual(before.budget);
    expect(after.envelopes).toEqual(before.envelopes);
    expect(after.supply).toEqual(before.supply);
    expect(after.pending).toEqual(before.pending);
    expect(after.summary).toEqual(before.summary);
    expect(after.csv).toEqual(before.csv);
    expect(after.insights).toEqual(before.insights);
    expect(after.wrapped).toEqual(before.wrapped);
    expect(after.week).toEqual(before.week);
    expect(after.layout).toEqual(before.layout);

    // Harvest: only the human's pending block holds up the push, and only
    // the human's confirmed entry is pushed.
    const client = mockHarvest();
    await expect(harvestPushTimesheet(db, client, '2026-07-13', '2026-07-19')).rejects.toThrow(
      /Cannot push: 1 unconfirmed entry/,
    );
    const pushed = await harvestPushTimesheet(db, client, '2026-07-13', '2026-07-19', { force: true });
    expect(pushed.pushed).toBe(1);
    expect(client.createTimeEntry).toHaveBeenCalledTimes(1);

    // The runtime still sees the agent's pending blocks.
    const due = listDueAgentTasks(db, { until: '2026-07-31T00:00:00Z' });
    expect(due.map((d) => d.id)).toEqual([agent.id, agent.id]);
  });

  it('unplace, skip and complete treat agent placements as the task placements they are', async () => {
    const { db, calendar, agent } = setup();
    const first = await placeTask(db, calendar, { task_id: agent.id, start: '2026-07-16T10:00:00Z' });
    await placeTask(db, calendar, { task_id: agent.id, start: '2026-07-17T10:00:00Z' });
    skipTimeEntry(db, first.time_entry_id);
    expect(listDueAgentTasks(db, { until: '2026-07-31T00:00:00Z' })).toHaveLength(1);
    const res = await unplaceTask(db, calendar, agent.id);
    expect(res.was).not.toBeNull();
    expect(res.task.status).toBe('NEW');

    await placeTask(db, calendar, { task_id: agent.id, start: '2026-07-18T10:00:00Z' });
    await completeTask(db, calendar, agent.id);
    const left = db.prepare('SELECT COUNT(*) AS n FROM time_entry WHERE task_id = ?').get(agent.id) as { n: number };
    expect(left.n).toBe(0); // the upcoming block went with the task
  });

  it('changing a task actor re-sources its pending placements, never confirmed history', async () => {
    const { db, calendar, human } = setup();
    const pending = await placeTask(db, calendar, { task_id: human.id, start: '2026-07-16T10:00:00Z' });
    const confirmed = insertTimeEntry(db, {
      task_id: human.id,
      project_id: 'acme',
      start_at: '2026-07-14T10:00:00Z',
      end_at: '2026-07-14T11:00:00Z',
      status: 'CONFIRMED',
      source: 'placement',
    });
    const src = (id: number) =>
      (db.prepare('SELECT source FROM time_entry WHERE id = ?').get(id) as { source: string }).source;
    updateTask(db, human.id, { actor: 'agent' });
    expect(src(pending.time_entry_id)).toBe('agent_placement');
    expect(src(confirmed)).toBe('placement');
    expect(getProjectBudget(db, 'acme', WEEK).scheduled_minutes).toBe(0);
    updateTask(db, human.id, { actor: 'human' });
    expect(src(pending.time_entry_id)).toBe('placement');
    expect(getProjectBudget(db, 'acme', WEEK).scheduled_minutes).toBe(60);
  });
});

describe('time_entry rebuild migration (agent_placement source)', () => {
  const here = dirname(fileURLToPath(import.meta.url));
  const OLD_SCHEMA = readFileSync(join(here, 'fixtures/schema-before-unified-envelope.sql'), 'utf8');

  function seedOld(path = ':memory:') {
    const db = openDatabase(path);
    db.exec(OLD_SCHEMA);
    db.exec(`
      INSERT INTO categories (id, name, display_order, default_window, timezone) VALUES
        ('work', 'Work', 0, '{"days":[1,2,3,4,5],"start":"09:00","end":"17:00"}', 'UTC');
      INSERT INTO projects (id, name, prefix, category_id) VALUES ('acme', 'Acme', 'ACME', 'work');
      INSERT INTO tasks (id, project_id, title, actor) VALUES
        (1, 'acme', 'Human task', 'human'),
        (2, 'acme', 'Agent task', 'agent');
      INSERT INTO time_entry (id, task_id, project_id, start_at, end_at, status, source) VALUES
        (10, 1, 'acme', '2026-07-14T10:00:00Z', '2026-07-14T11:00:00Z', 'UNCONFIRMED', 'placement'),
        (11, 2, 'acme', '2026-07-15T01:00:00Z', '2026-07-15T03:00:00Z', 'UNCONFIRMED', 'placement'),
        (12, 2, 'acme', '2026-07-13T01:00:00Z', '2026-07-13T02:00:00Z', 'CONFIRMED', 'placement'),
        (13, NULL, 'acme', '2026-07-13T09:00:00Z', '2026-07-13T09:30:00Z', 'CONFIRMED', 'manual');
      INSERT INTO agent_runs (task_id, status, started_at, time_entry_id) VALUES
        (2, 'running', '2026-07-15T01:00:00Z', 11);
    `);
    return db;
  }

  it('admits agent_placement, keeps every row and id, migrates pending agent placements only', () => {
    const db = seedOld();
    expect(() =>
      db.prepare("UPDATE time_entry SET source = 'agent_placement' WHERE id = 11").run(),
    ).toThrow(/CHECK/);
    migrate(db);
    migrate(db); // idempotent

    const rows = db.prepare('SELECT id, source, status FROM time_entry ORDER BY id').all();
    expect(rows).toEqual([
      { id: 10, source: 'placement', status: 'UNCONFIRMED' },
      { id: 11, source: 'agent_placement', status: 'UNCONFIRMED' },
      { id: 12, source: 'placement', status: 'CONFIRMED' }, // confirmed history keeps its source
      { id: 13, source: 'manual', status: 'CONFIRMED' },
    ]);
    const cols = (db.prepare("PRAGMA table_info('time_entry')").all() as { name: string }[]).map((c) => c.name);
    expect(cols).toContain('feeds_time_entry_id');
    const runCols = (db.prepare("PRAGMA table_info('agent_runs')").all() as { name: string }[]).map((c) => c.name);
    expect(runCols).toContain('feeds_time_entry_id');
    // Foreign keys into time_entry still resolve; indexes and the view are back.
    expect(db.prepare('PRAGMA foreign_key_check').all()).toEqual([]);
    expect(db.pragma('foreign_keys', { simple: true })).toBe(1);
    expect(
      (db.prepare('SELECT time_entry_id FROM agent_runs').get() as { time_entry_id: number }).time_entry_id,
    ).toBe(11);
    const names = (db.prepare("SELECT name FROM sqlite_master WHERE tbl_name = 'time_entry' OR name = 'v_task_time_spent'").all() as { name: string }[]).map((r) => r.name);
    expect(names).toEqual(
      expect.arrayContaining(['time_entry', 'idx_time_entry_range', 'idx_time_entry_task', 'idx_time_entry_external', 'v_task_time_spent']),
    );
    expect(names).not.toContain('time_entry_rebuild');
  });

  it('backs a file database up once before rebuilding', () => {
    const dir = mkdtempSync(join(tmpdir(), 'calendrome-agent-placement-'));
    try {
      const path = join(dir, 'calendrome.db');
      const db = seedOld(path);
      const backup = preAgentPlacementBackupPath(db)!;
      expect(backup).toBe(`${path}.pre-agent-placement.bak`);
      migrate(db);
      expect(existsSync(backup)).toBe(true);
      const old = openDatabase(backup);
      expect((old.prepare("SELECT source FROM time_entry WHERE id = 11").get() as { source: string }).source).toBe('placement');
      old.close();
      db.close();
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});
