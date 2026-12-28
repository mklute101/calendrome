// Regression guard for #235: get_week_layout must report a habit
// instance where it sits now (its linked time_entry), not at the slot
// it was generated in, and agree with list_pending_review.
import { describe, it, expect } from 'vitest';
import { freshDb } from './helpers/db';
import { createProject } from '../src/projects';
import { createHabit, generateHabitInstances, moveHabitInstance } from '../src/habits';
import { buildTools } from '../src/mcp/tools';
import { FakeCalendarClient } from '../src/calendar/fake';

// Monday 2026-07-13. In each zone the generated slot and the moved
// start fall on different UTC days.
describe.each([
  {
    tz: 'America/Chicago',
    startTime: '09:00', // 2026-07-13T14:00Z
    movedTo: '2026-07-13T20:00:00-05:00',
    movedUtc: '2026-07-14T01:00:00Z',
    movedEnd: '2026-07-14T01:30:00Z',
    fromDay: '2026-07-13',
    toDay: '2026-07-14',
  },
  {
    tz: 'Asia/Tokyo',
    startTime: '18:00', // 2026-07-13T09:00Z
    movedTo: '2026-07-13T06:00:00+09:00',
    movedUtc: '2026-07-12T21:00:00Z',
    movedEnd: '2026-07-12T21:30:00Z',
    fromDay: '2026-07-13',
    toDay: '2026-07-12',
  },
])('get_week_layout habit times after a move ($tz)', (c) => {
  async function setup() {
    const db = freshDb();
    createProject(db, { id: 'acme', name: 'Acme Corp', prefix: 'ACME' });
    const tools = buildTools(db, { calendar: new FakeCalendarClient() });
    const call = (name: string, args: Record<string, unknown>) =>
      tools.find((t) => t.name === name)!.handler(args);
    const habit = createHabit(db, {
      project_id: 'acme',
      title: 'Stretch',
      duration_minutes: 30,
      days_of_week: '1',
      start_time: c.startTime,
      timezone: c.tz,
    });
    const [inst] = generateHabitInstances(db, habit.id, '2026-07-13', '2026-07-13');
    moveHabitInstance(db, inst.id, c.movedTo);
    const layout = async (day: string) =>
      (await call('get_week_layout', { from: day, to: day })).habit_instances;
    return { call, inst, layout };
  }

  it('reports the moved time and matches list_pending_review', async () => {
    const { call, inst, layout } = await setup();
    const [row] = await layout(c.toDay);
    expect(row).toMatchObject({
      id: inst.id,
      start_at: c.movedUtc,
      end_at: c.movedEnd,
      // The slot identity is still reported, unchanged.
      scheduled_start: inst.scheduled_start,
    });
    const pending = await call('list_pending_review', {
      from: c.toDay,
      to: c.toDay,
      category: 'all',
    });
    expect(pending.rows.map((e: any) => [e.habit_instance_id, e.start_at, e.end_at])).toEqual([
      [row.id, row.start_at, row.end_at],
    ]);
  });

  it('no longer lists the instance on the day it left', async () => {
    const { layout } = await setup();
    expect(await layout(c.fromDay)).toEqual([]);
  });
});
