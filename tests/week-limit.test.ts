import { afterEach, describe, expect, it } from 'vitest';
import { freshDb } from './helpers/db.js';
import type { DB } from '../src/db/connection.js';
import { createAvailabilityOverride } from '../src/availability.js';
import { addDays, mondayOfDay } from '../src/day-range.js';
import { createGoal } from '../src/goals.js';
import { createHabit } from '../src/habits.js';
import { createProject } from '../src/projects.js';
import { createTask } from '../src/tasks.js';
import { insertTimeEntry } from '../src/time-entry.js';
import { weekAmbition } from '../src/ambition.js';
import { buildTools } from '../src/mcp/tools/index.js';
import { checkWeekPlan } from '../src/week-check.js';
import { allocateDated, planLimitedWeek } from '../src/week-limit.js';
import { getWeekLimits, saveWeekLimit } from '../src/week-limit-store.js';

/** Seeded categories are UTC; work window Mon-Fri 09-17 (40h). */
const NOW = '2026-08-03'; // Monday; history is the 6 weeks before
const AWAY = addDays(NOW, 14);

function setup(usual = 30) {
  process.env.CALENDROME_NOW = `${addDays(NOW, -42)}T08:00:00Z`;
  const db = freshDb();
  createProject(db, { id: 'acme', name: 'Acme', prefix: 'ACME', category_id: 'work' });
  createProject(db, { id: 'home', name: 'Home', prefix: 'HOME', category_id: 'personal' });
  for (let i = -6; i < 0 && usual > 0; i++) entry(db, addDays(NOW, 7 * i), usual, { status: 'CONFIRMED' });
  process.env.CALENDROME_NOW = `${NOW}T08:00:00Z`;
  return db;
}
function entry(db: DB, day: string, hours: number, over: Partial<Parameters<typeof insertTimeEntry>[1]> = {}) {
  return insertTimeEntry(db, {
    project_id: 'acme', start_at: `${day}T09:00:00Z`, end_at: `${day}T10:00:00Z`,
    actual_minutes: hours * 60, status: 'UNCONFIRMED', source: 'placement', ...over,
  });
}
const task = (db: DB, title: string, hours: number, over: Partial<Parameters<typeof createTask>[1]> = {}) =>
  createTask(db, { project_id: 'acme', title, duration_minutes: hours * 60, ...over });

afterEach(() => {
  delete process.env.CALENDROME_NOW;
});

describe('allocateDated', () => {
  it('leaves work over only when no arrangement could fit it', () => {
    let seed = 7;
    const rnd = (n: number) => (seed = (seed * 48271) % 2147483647) % n;
    const weeks = [0, 7, 14, 21].map((d) => addDays(NOW, d));
    const lastWeek = (due: string) => (due === mondayOfDay(due) && due !== NOW ? addDays(due, -7) : mondayOfDay(due));
    for (let run = 0; run < 500; run++) {
      const slots = weeks.map((week_start) => ({ week_start, room: rnd(8) * 60 }));
      const work = Array.from({ length: 1 + rnd(6) }, (_, i) => ({
        title: `t${i}`, due: addDays(NOW, rnd(28)), minutes: (1 + rnd(8)) * 60,
      }));
      const { placed, short } = allocateDated(work, slots, AWAY);
      // Best possible shortfall: the worst overflow of any run of weeks.
      const best = Math.max(0, ...weeks.map((w) =>
        work.filter((x) => lastWeek(x.due) <= w).reduce((n, x) => n + x.minutes, 0) -
        slots.filter((s) => s.week_start <= w).reduce((n, s) => n + s.room, 0)));
      expect(short.reduce((n, x) => n + x.minutes, 0)).toBe(best);
      for (const p of placed) expect(p.week_start <= lastWeek(p.due)).toBe(true);
      for (const s of slots) {
        expect(placed.filter((p) => p.week_start === s.week_start).reduce((n, p) => n + p.minutes, 0)).toBeLessThanOrEqual(s.room);
      }
    }
  });
});

describe('planLimitedWeek', () => {
  it('is one line when nothing is in the way', () => {
    expect(planLimitedWeek(setup(), AWAY, 600).lines).toEqual(['10h works.']);
  });

  it('pulls deadlines forward up to a usual week, then uses the limited week', () => {
    const db = setup();
    entry(db, NOW, 26); // 4h under usual this week, 0h under next week
    entry(db, addDays(NOW, 7), 30);
    task(db, 'Report', 9, { due: addDays(AWAY, 3) });
    const p = planLimitedWeek(db, AWAY, 600);
    expect(p.dated.map((d) => [d.week_start, d.minutes])).toEqual([[NOW, 240], [AWAY, 300]]);
    expect(p.lines).toEqual(['10h works.', 'Do first, week of Aug 3: Report (4h).', 'That week: Report (5h).']);
  });

  it('says how short it is, never offers to move a deadline, and asks one question', () => {
    const db = setup();
    entry(db, NOW, 30);
    entry(db, addDays(NOW, 7), 30);
    task(db, 'Report', 14, { due: addDays(AWAY, 3) });
    const p = planLimitedWeek(db, AWAY, 600);
    expect(p.lines[0]).toBe('10h is 4h short: Report (4h left over, due Aug 20).');
    expect(p.lines.at(-1)).toBe('Do more beforehand, cut the work down, or raise the limit?');
    expect(p.lines.join(' ').match(/\?/g)).toHaveLength(1);
  });

  it('leaves work due the week after for the week after', () => {
    const db = setup();
    task(db, 'Slides', 5, { due: addDays(AWAY, 10) });
    expect(planLimitedWeek(db, AWAY, 600).lines).toContain('Leave for after, week of Aug 24: Slides (5h).');
  });

  it('counts time already spent and already placed in time, but not time placed that week', () => {
    const db = setup();
    const t = task(db, 'Report', 10, { due: addDays(AWAY, 3) });
    entry(db, addDays(NOW, -3), 2, { task_id: t.id, status: 'CONFIRMED' });
    entry(db, addDays(NOW, 1), 3, { task_id: t.id });
    entry(db, addDays(AWAY, 1), 5, { task_id: t.id });
    const p = planLimitedWeek(db, AWAY, 600);
    expect(p.dated.reduce((n, d) => n + d.minutes, 0)).toBe(300);
    expect(p.can_wait).toEqual([]);
  });

  it('keeps meetings and priorities, and lets the rest wait', () => {
    const db = setup();
    entry(db, AWAY, 3, { source: 'gcal-sync', external_id: 'm', is_meeting: true, notes: 'Sync' });
    for (const [title, h, priority] of [['Pitch', 5, 'HIGH'], ['Audit', 4, 'MEDIUM'], ['Archive', 2, undefined]] as const) {
      entry(db, AWAY, h, { task_id: task(db, title, h, priority ? { priority } : {}).id });
    }
    createHabit(db, { project_id: 'acme', title: 'Inbox zero', duration_minutes: 30, days_of_week: '1,3', start_time: '09:00' });
    createHabit(db, { project_id: 'home', title: 'Run', duration_minutes: 30, days_of_week: '1,3', start_time: '07:00' });
    expect(planLimitedWeek(db, AWAY, 600).lines).toEqual([
      '10h covers meetings and deadlines, not all your priorities.',
      'Right now 14h is on that week, 4h over.',
      'That week: meetings (3h), Pitch (5h).',
      "Priorities that don't fit: Audit (4h).",
      'Can wait: Archive (2h), Inbox zero (1h).',
      'Which matters most?',
    ]);
  });

  it('treats a goal with a date as a deadline, and a weekly goal as able to wait', () => {
    const db = setup();
    const cert = createGoal(db, { project_id: 'acme', title: 'Cert', target_minutes: 600, due: addDays(AWAY, 4) });
    entry(db, addDays(NOW, -3), 4, { goal_id: cert.id, status: 'CONFIRMED' });
    createGoal(db, { project_id: 'acme', title: 'Reading', target_minutes: 120, refill_period: 'week' });
    expect(planLimitedWeek(db, AWAY, 600).lines).toEqual([
      '10h works.',
      'Do first, week of Aug 3: Cert (6h).',
      'Can wait: Reading (2h).',
    ]);
  });

  it('counts finished work when the limited week is already under way', () => {
    const db = setup();
    entry(db, NOW, 7, { status: 'CONFIRMED' });
    task(db, 'Report', 5, { due: addDays(NOW, 4) });
    process.env.CALENDROME_NOW = `${addDays(NOW, 2)}T08:00:00Z`;
    expect(planLimitedWeek(db, NOW, 600).lines[0]).toBe('10h is 2h short: Report (2h left over, due Aug 7).');
  });

  it('says so when meetings alone break the limit', () => {
    const db = setup();
    entry(db, AWAY, 12, { source: 'gcal-sync', external_id: 'm', is_meeting: true });
    expect(planLimitedWeek(db, AWAY, 600).lines[0]).toBe('That week is already at 12h with meetings and finished work, over your 10h.');
  });

  it('stretches durations when finished tasks have run long, without asking', () => {
    const db = setup();
    for (let i = 0; i < 5; i++) {
      const t = task(db, `Done ${i}`, 2);
      entry(db, addDays(NOW, -7), 3, { task_id: t.id, status: 'CONFIRMED' });
      db.prepare("UPDATE tasks SET status = 'COMPLETE' WHERE id = ?").run(t.id);
    }
    task(db, 'Report', 4, { due: addDays(NOW, 3) });
    const p = planLimitedWeek(db, AWAY, 600);
    expect(p.stretch).toBe(1.5);
    expect(p.dated[0].minutes).toBe(360);
  });

  it('works without history, and refuses a finished week', () => {
    const db = setup(0);
    task(db, 'Report', 4, { due: addDays(AWAY, 3) });
    expect(planLimitedWeek(db, AWAY, 600).short).toEqual([]);
    expect(() => planLimitedWeek(db, addDays(NOW, -7), 600)).toThrow(/is over/);
  });
});

describe('saved limits', () => {
  it('saves, replaces and removes a limit, and refuses bad ones', () => {
    const db = setup();
    saveWeekLimit(db, AWAY, 600);
    saveWeekLimit(db, AWAY, 480);
    expect(getWeekLimits(db)).toEqual({ [AWAY]: { minutes: 480, category: 'work' } });
    saveWeekLimit(db, AWAY, null);
    expect(getWeekLimits(db)).toEqual({});
    expect(() => saveWeekLimit(db, addDays(AWAY, 1), 600)).toThrow(/Monday/);
    expect(() => saveWeekLimit(db, addDays(NOW, -7), 600)).toThrow(/is over/);
    expect(() => saveWeekLimit(db, AWAY, -1)).toThrow(/non-negative/);
    expect(() => saveWeekLimit(db, AWAY, 600, 'nope')).toThrow(/not found/);
  });

  it('tells an earlier planning session what to do first', () => {
    const db = setup();
    task(db, 'Report', 6, { due: addDays(AWAY, 3) });
    saveWeekLimit(db, AWAY, 600);
    const now = checkWeekPlan(db, NOW);
    expect(now.limit).toBeNull();
    expect(now.ambition?.message).toBe('Nothing planned yet.');
    expect(now.light_weeks).toEqual([
      {
        week_start: AWAY,
        do_this_week: [{ title: 'Report', minutes: 360 }],
        line: 'Light week ahead: week of Aug 17 (10h limit). Worth doing this week: Report (6h).',
      },
    ]);
    const away = checkWeekPlan(db, AWAY);
    expect(away.ambition).toBeNull();
    expect(away.limit?.lines[0]).toBe('10h works.');
    expect(away.light_weeks).toEqual([]);
  });

  it('mentions a blocked-off week nobody set a limit for, and what is due in it', () => {
    const db = setup();
    createAvailabilityOverride(db, { start: `${AWAY}T00:00:00Z`, end: `${addDays(AWAY, 5)}T00:00:00Z`, available: 0, reason: 'Cabin' });
    const line = () => checkWeekPlan(db, NOW).light_weeks.map((l) => l.line);
    expect(line()).toEqual(['Light week ahead: week of Aug 17 (Cabin).']);
    task(db, 'Report', 6, { due: addDays(AWAY, 3) });
    expect(line()).toEqual(['Light week ahead: week of Aug 17 (Cabin). Worth doing this week: Report (6h).']);
    task(db, 'Book', 80, { due: addDays(AWAY, 4) });
    expect(line()[0]).toMatch(/Won't fit before it is due: Book \(26h\)\.$/);
  });

  it('does not mention one blocked day, or a week more than four ahead', () => {
    const db = setup();
    createAvailabilityOverride(db, { start: `${AWAY}T00:00:00Z`, end: `${addDays(AWAY, 1)}T00:00:00Z`, available: 0 });
    saveWeekLimit(db, addDays(NOW, 35), 600);
    expect(checkWeekPlan(db, NOW).light_weeks).toEqual([]);
  });

  it('does not fill a neighbouring limited week past its own limit', () => {
    const db = setup();
    saveWeekLimit(db, addDays(NOW, 7), 120);
    entry(db, NOW, 30);
    task(db, 'Report', 6, { due: addDays(AWAY, 3) });
    expect(planLimitedWeek(db, AWAY, 600).dated.map((d) => [d.week_start, d.minutes])).toEqual([
      [addDays(NOW, 7), 120],
      [AWAY, 240],
    ]);
  });

  it('keeps a limited week out of the usual week afterwards', () => {
    const db = setup();
    saveWeekLimit(db, NOW, 1200);
    entry(db, NOW, 20, { status: 'CONFIRMED' }); // 20h of a usual 30h: not low enough on its own
    process.env.CALENDROME_NOW = `${addDays(NOW, 7)}T08:00:00Z`;
    expect(weekAmbition(db, addDays(NOW, 7)).history.at(-1)).toMatchObject({ week_start: NOW, time_off: true });
  });

  it('works through the tools', async () => {
    const db = setup();
    const tools = buildTools(db, {} as never);
    const run = (name: string, args: unknown) => tools.find((t) => t.name === name)!.handler(args as never) as Promise<any>;
    expect((await run('set_week_limit', { week_start: AWAY, minutes: 600 })).lines).toEqual(['10h works.']);
    expect((await run('check_week_plan', { week_start: AWAY })).limit.limit_minutes).toBe(600);
    expect(await run('set_week_limit', { week_start: AWAY, minutes: null })).toEqual({ week_start: AWAY, limit_minutes: null });
    await expect(run('set_week_limit', { week_start: AWAY })).rejects.toThrow(/minutes/);
  });
});
