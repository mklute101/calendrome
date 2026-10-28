import { describe, it, expect, afterEach } from 'vitest';
import { freshDb } from './helpers/db.js';
import { openDatabase } from '../src/db/connection.js';
import { migrate, hasColumn } from '../src/db/migrate.js';
import { createProject } from '../src/projects.js';
import { createTask, listTasks, updateTask } from '../src/tasks.js';
import { placeTask } from '../src/placement.js';
import { confirmTimeEntry, skipTimeEntry } from '../src/time-entry.js';
import { FakeCalendarClient } from '../src/calendar/fake.js';
import { listDueAgentTasks } from '../src/agent-tasks.js';
import { buildTools } from '../src/mcp/tools/index.js';

/**
 * Agent-runnable tasks (#36, #43 prototype): `tasks.actor` and the
 * due-list read a runtime polls. Nothing executes; the calendar is the
 * queue and confirming/skipping the placement dequeues.
 */

const NOW = '2026-07-15T12:00:00Z';

function setup() {
  process.env.CALENDROME_NOW = NOW;
  const db = freshDb();
  createProject(db, { id: 'acme', name: 'Acme', prefix: 'ACME' });
  return { db, calendar: new FakeCalendarClient() };
}

afterEach(() => {
  delete process.env.CALENDROME_NOW;
});

describe('tasks.actor', () => {
  it('defaults to human, accepts agent, rejects anything else', () => {
    const { db } = setup();
    const t = createTask(db, { project_id: 'acme', title: 'Review' });
    expect(t.actor).toBe('human');
    const a = createTask(db, { project_id: 'acme', title: 'Run tests', actor: 'agent' });
    expect(a.actor).toBe('agent');
    expect(() => createTask(db, { project_id: 'acme', title: 'x', actor: 'robot' as never })).toThrow(/actor must be one of/);
    expect(() => updateTask(db, t.id, { actor: 'bot' as never })).toThrow(/actor must be one of/);
    expect(updateTask(db, t.id, { actor: 'agent' }).actor).toBe('agent');
    expect(listTasks(db, { actor: 'agent' }).map((x) => x.id).sort()).toEqual([t.id, a.id].sort());
  });

  it('migrate() adds the column to a database that predates it', () => {
    const db = openDatabase(':memory:');
    migrate(db);
    db.exec('ALTER TABLE tasks DROP COLUMN actor'); // a pre-prototype database
    expect(hasColumn(db, 'tasks', 'actor')).toBe(false);
    migrate(db);
    expect(hasColumn(db, 'tasks', 'actor')).toBe(true);
    createProject(db, { id: 'acme', name: 'Acme', prefix: 'ACME' });
    expect(createTask(db, { project_id: 'acme', title: 'after' }).actor).toBe('human');
  });
});

describe('listDueAgentTasks', () => {
  it('lists live agent tasks with a placement at or before until, oldest first; confirm/skip dequeue', async () => {
    const { db, calendar } = setup();
    const human = createTask(db, { project_id: 'acme', title: 'Review PR', duration_minutes: 60 });
    const early = createTask(db, { project_id: 'acme', title: 'Run suite', duration_minutes: 30, actor: 'agent' });
    const late = createTask(db, { project_id: 'acme', title: 'Nightly report', duration_minutes: 30, actor: 'agent' });
    const future = createTask(db, { project_id: 'acme', title: 'Next week', duration_minutes: 30, actor: 'agent' });
    createTask(db, { project_id: 'acme', title: 'Unplaced agent task', actor: 'agent' });
    await placeTask(db, calendar, { task_id: human.id, start: '2026-07-15T09:00:00Z' });
    const lateP = await placeTask(db, calendar, { task_id: late.id, start: '2026-07-15T11:00:00Z' });
    const earlyP = await placeTask(db, calendar, { task_id: early.id, start: '2026-07-14T06:00:00Z' });
    await placeTask(db, calendar, { task_id: future.id, start: '2026-07-20T06:00:00Z' });

    let due = listDueAgentTasks(db);
    expect(due.map((d) => [d.id, d.time_entry_id, d.start_at])).toEqual([
      [early.id, earlyP.time_entry_id, '2026-07-14T06:00:00Z'],
      [late.id, lateP.time_entry_id, '2026-07-15T11:00:00Z'],
    ]);
    expect(due[0].actor).toBe('agent');

    // The window: since trims the older one; until reaches the future one.
    expect(listDueAgentTasks(db, { since: '2026-07-15T00:00:00Z' }).map((d) => d.id)).toEqual([late.id]);
    expect(listDueAgentTasks(db, { until: '2026-07-21T00:00:00Z' }).map((d) => d.id)).toEqual([early.id, late.id, future.id]);
    expect(() => listDueAgentTasks(db, { until: 'soon' })).toThrow(/until/);

    confirmTimeEntry(db, earlyP.time_entry_id, { actual_minutes: 12 });
    skipTimeEntry(db, lateP.time_entry_id);
    expect(listDueAgentTasks(db)).toEqual([]);
  });

  it('is exposed as the list_due_agent_tasks MCP tool and honors the window', async () => {
    const { db, calendar } = setup();
    const t = createTask(db, { project_id: 'acme', title: 'Lint', duration_minutes: 15, actor: 'agent' });
    await placeTask(db, calendar, { task_id: t.id, start: '2026-07-15T10:00:00Z' });
    const tools = buildTools(db, { calendar });
    const tool = tools.find((x: any) => x.name === 'list_due_agent_tasks')!;
    expect((await tool.handler({})).tasks.map((x: any) => x.id)).toEqual([t.id]);
    expect((await tool.handler({ until: '2026-07-15T09:00:00Z' })).tasks).toEqual([]);
    const created = await tools.find((x: any) => x.name === 'create_task')!.handler({
      project_id: 'acme', title: 'Via tool', actor: 'agent',
    });
    expect(created.task.actor).toBe('agent');
  });
});
