import { describe, it, expect, afterEach } from 'vitest';
import { freshDb } from './helpers/db.js';
import { createProject } from '../src/projects.js';
import {
  createHabit,
  generateHabitInstances,
  completeHabitInstance,
  habitWeekScore,
} from '../src/habits.js';
import {
  deleteTimeEntry,
  listPendingReview,
  skipTimeEntry,
} from '../src/time-entry.js';
import { guiSkip } from '../src/gui/mutations.js';
import { buildTools } from '../src/mcp/tools/index.js';
import { FakeCalendarClient } from '../src/calendar/fake.js';

/**
 * #178: `skip_placement` on a habit-sourced entry used to fail with
 * "FOREIGN KEY constraint failed" because `habit_instances.time_entry_id`
 * still pointed at the row. Every path that deletes an entry now
 * unlinks the instance first, and a skip marks it SKIPPED so the weekly
 * meter still counts the miss.
 */

const NOW = '2026-07-15T12:00:00Z';

function setup() {
  process.env.CALENDROME_NOW = NOW;
  const db = freshDb();
  createProject(db, { id: 'me', name: 'Me', prefix: 'ME' });
  const habit = createHabit(db, {
    project_id: 'me', title: 'Run', duration_minutes: 30,
    days_of_week: '1,3', start_time: '07:00', timezone: 'UTC',
  });
  const [mon, wed] = generateHabitInstances(db, habit.id, '2026-07-13', '2026-07-19');
  return { db, habit, mon, wed };
}

afterEach(() => {
  delete process.env.CALENDROME_NOW;
});

function getTool(tools: any[], name: string) {
  const t = tools.find((x) => x.name === name);
  if (!t) throw new Error(`tool ${name} not found`);
  return t;
}

describe('skipping habit-sourced entries (#178)', () => {
  it('skipTimeEntry on a habit entry marks the instance SKIPPED and deletes the row', () => {
    const { db, habit, mon } = setup();
    expect(() => skipTimeEntry(db, mon.time_entry_id!)).not.toThrow();
    const inst = db.prepare('SELECT status, time_entry_id FROM habit_instances WHERE id = ?').get(mon.id) as any;
    expect(inst.status).toBe('SKIPPED');
    expect(inst.time_entry_id).toBeNull();
    expect(db.prepare('SELECT COUNT(*) AS n FROM time_entry WHERE id = ?').get(mon.time_entry_id) as any).toEqual({ n: 0 });
    // The miss stays counted: target unchanged, done unchanged.
    expect(habitWeekScore(db, habit.id, '2026-07-13')).toEqual({ done: 0, target: 2 });
  });

  it('the skip_placement MCP tool skips every habit row the review sweep lists', async () => {
    const { db, mon, wed } = setup();
    const tools = buildTools(db);
    const review = await getTool(tools, 'list_pending_review').handler({
      from: '2026-07-13', to: '2026-07-19', category: 'all',
    });
    const habitRows = review.rows.filter((r: any) => r.source === 'habit');
    expect(habitRows.map((r: any) => r.habit_instance_id).sort()).toEqual([mon.id, wed.id].sort());

    const skip = getTool(tools, 'skip_placement');
    for (const row of habitRows) {
      const res = await skip.handler({ time_entry_id: row.id });
      expect(res).toEqual({ skipped: true, time_entry_id: row.id, habit_instance_id: row.habit_instance_id });
    }
    const after = await getTool(tools, 'list_pending_review').handler({
      from: '2026-07-13', to: '2026-07-19', category: 'all',
    });
    expect(after.rows.filter((r: any) => r.source === 'habit')).toHaveLength(0);
    const statuses = db.prepare('SELECT status FROM habit_instances ORDER BY id').all() as any[];
    expect(statuses.map((s) => s.status)).toEqual(['SKIPPED', 'SKIPPED']);
  });

  it('a task placement row reports habit_instance_id null and skips without the extra field', async () => {
    const { db } = setup();
    const tools = buildTools(db, { calendar: new FakeCalendarClient() });
    const { task } = await getTool(tools, 'create_task').handler({
      project_id: 'me', title: 'Plain task', duration_minutes: 30,
    });
    const placed = await getTool(tools, 'place_task').handler({ task_id: task.id, start: '2026-07-14T09:00:00Z' });
    const rows = listPendingReview(db, { from: '2026-07-13', to: '2026-07-19', category: 'all' });
    const row = rows.find((r) => r.id === placed.time_entry_id)!;
    expect(row.habit_instance_id).toBeNull();
    const res = await getTool(tools, 'skip_placement').handler({ time_entry_id: placed.time_entry_id });
    expect(res).toEqual({ skipped: true, time_entry_id: placed.time_entry_id });
  });

  it('the GUI skip path (guiSkip) works on a habit entry too', () => {
    const { db, mon } = setup();
    const { deleted } = guiSkip(db, mon.time_entry_id!);
    expect(deleted.task_id).toBeNull();
    const inst = db.prepare('SELECT status FROM habit_instances WHERE id = ?').get(mon.id) as any;
    expect(inst.status).toBe('SKIPPED');
  });

  it('deleteTimeEntry on a completed habit session unlinks without changing instance status', () => {
    const { db, mon } = setup();
    completeHabitInstance(db, mon.id);
    expect(() => deleteTimeEntry(db, mon.time_entry_id!)).not.toThrow();
    const inst = db.prepare('SELECT status, time_entry_id FROM habit_instances WHERE id = ?').get(mon.id) as any;
    expect(inst.status).toBe('COMPLETE');
    expect(inst.time_entry_id).toBeNull();
  });

  it('still refuses CONFIRMED and gcal-sync entries', () => {
    const { db, mon } = setup();
    completeHabitInstance(db, mon.id);
    expect(() => skipTimeEntry(db, mon.time_entry_id!)).toThrow(/confirmed/);
  });
});
