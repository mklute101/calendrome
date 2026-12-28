import { afterEach, describe, expect, it } from 'vitest';
import { freshDb } from './helpers/db.js';
import type { DB } from '../src/db/connection.js';
import { judgePlan, median, timeOffWeeks, usualWeek, weekAmbition } from '../src/ambition.js';
import { assignHours, getEnvelopes } from '../src/assignments.js';
import { createAvailabilityOverride } from '../src/availability.js';
import { addDays } from '../src/day-range.js';
import { createGoal } from '../src/goals.js';
import { completeHabitInstance, createHabit, generateHabitInstances } from '../src/habits.js';
import { createProject } from '../src/projects.js';
import { insertTimeEntry } from '../src/time-entry.js';

/** Seeded categories are UTC; work window Mon-Fri 09-17. */
const START = '2026-06-01'; // Monday
const week = (n: number) => addDays(START, 7 * n);
const clock = (day: string, hhmm = '08:00') => {
  process.env.CALENDROME_NOW = `${day}T${hhmm}:00Z`;
};
const H = (...hs: number[]) => hs.map((h) => h * 60);

function log(
  db: DB,
  day: string,
  hours: number,
  over: Partial<Parameters<typeof insertTimeEntry>[1]> = {},
) {
  return insertTimeEntry(db, {
    project_id: 'acme',
    start_at: `${day}T09:00:00Z`,
    end_at: `${day}T17:00:00Z`,
    actual_minutes: hours * 60,
    status: 'CONFIRMED',
    source: 'manual',
    ...over,
  });
}

/** One confirmed entry per past week, then the clock on the Monday after. */
function setup(past: number[], planned = 0) {
  clock(START);
  const db = freshDb();
  createProject(db, { id: 'acme', name: 'Acme', prefix: 'ACME' });
  past.forEach((h, i) => h > 0 && log(db, week(i), h));
  if (planned > 0) log(db, week(past.length), planned, { status: 'UNCONFIRMED', source: 'placement' });
  clock(week(past.length));
  return { db, now: week(past.length) };
}

afterEach(() => {
  delete process.env.CALENDROME_NOW;
});

describe('the rule on plain numbers', () => {
  it('takes the median of the last 6 normal weeks, and needs 3', () => {
    expect(median([])).toBeNull();
    expect(usualWeek([10, 20])).toBeNull();
    expect(usualWeek([10, 30, 20])).toBe(20);
    expect(usualWeek([999, 999, 10, 20, 30, 40, 50, 60])).toBe(35);
  });

  it('spots time off: empty, under half of typical, or marked and clearly smaller', () => {
    const w = (h: number, marked = false) => ({ minutes: h * 60, marked });
    expect(timeOffWeeks([w(40), w(0), w(40), w(15), w(40)])).toEqual([false, true, false, true, false]);
    // 25h of a typical 40h: normal if unmarked, time off if marked.
    expect(timeOffWeeks([w(40), w(40), w(25), w(25, true)])).toEqual([false, false, false, true]);
    // A long leave does not become typical, marked or a trace of work.
    const leave = (marked: boolean) => [...Array(20).fill(w(40)), ...Array(10).fill(w(2, marked))];
    for (const m of [true, false]) expect(timeOffWeeks(leave(m)).filter(Boolean)).toHaveLength(10);
    // Marked every week but worked as usual: still normal weeks.
    expect(timeOffWeeks([w(40, true), w(38, true), w(41, true)])).toEqual([false, false, false]);
  });

  it('grades a plan against usual and best', () => {
    const judge = (plan: number, normal: number[], best: number) =>
      judgePlan(plan * 60, H(...normal), best * 60, usualWeek(H(...normal)));
    const steady = [40, 40, 40, 40];
    expect(judge(0, steady, 40)).toBe('empty');
    expect(judge(40, [40, 40], 40)).toBe('learning');
    expect(judge(30, steady, 40)).toBe('lighter');
    expect(judge(46, steady, 40)).toBe('usual');
    expect(judge(56, steady, 60)).toBe('above');
    expect(judge(61, steady, 60)).toBe('record');
  });

  it('is relaxed about a slow climb but not about a second huge week or a runaway one', () => {
    const judge = (plan: number, normal: number[]) =>
      judgePlan(plan * 60, H(...normal), Math.max(...normal) * 60, usualWeek(H(...normal)));
    expect(judge(46, [30, 32, 35, 38, 42])).toBe('step_up');
    expect(judge(62, [40, 40, 40, 40, 60])).toBe('record');
    expect(judge(65, [30, 34, 39, 44, 50, 57])).toBe('record');
  });

  it('stays quiet about a size managed twice lately, and about a tie with the best', () => {
    const judge = (plan: number, normal: number[]) =>
      judgePlan(plan * 60, H(...normal), Math.max(...normal) * 60, usualWeek(H(...normal)));
    expect(judge(40, [40, 24, 40, 24, 40, 24])).toBe('usual');
    expect(judge(40, [40, 24, 24, 24, 24, 24])).toBe('above');
    expect(judge(40.1, [40, 24, 24, 24, 24, 24])).toBe('above');
  });
});

describe('weekAmbition', () => {
  it('says nothing about usual without history', () => {
    const { db, now } = setup([], 30);
    const a = weekAmbition(db, now);
    expect(a).toMatchObject({ level: 'learning', usual_minutes: null, best_minutes: null });
    expect(a.message).toBe('30h planned. Still learning your usual week.');
  });

  it('puts the numbers in the message', () => {
    const above = setup([40, 40, 60, 40, 40], 56);
    expect(weekAmbition(above.db, above.now).message).toBe(
      'About 40% above your usual week: 56h planned, usually about 40h.',
    );
    const record = setup([40, 40, 40, 40, 40, 40, 40, 40], 60);
    expect(weekAmbition(record.db, record.now).message).toBe(
      "This is more than you've logged in any week so far: 60h planned, your biggest is 40h. Ready for that?",
    );
  });

  it('leaves the baseline alone after time off, marked or not', () => {
    const { db, now } = setup([40, 40, 40, 25, 4, 0], 40);
    createAvailabilityOverride(db, {
      start: `${week(3)}T00:00:00Z`,
      end: `${addDays(week(3), 3)}T00:00:00Z`,
      available: 0,
    });
    const a = weekAmbition(db, now);
    expect(a.level).toBe('usual');
    expect(a.usual_minutes).toBe(2400);
    expect(a.history.map((h) => h.time_off)).toEqual([false, false, false, true, true, true]);
  });

  it('names a week marked off instead of comparing it', () => {
    const { db, now } = setup([40, 40, 40], 6);
    createAvailabilityOverride(db, {
      start: `${now}T00:00:00Z`,
      end: `${addDays(now, 5)}T00:00:00Z`,
      available: 0,
    });
    expect(weekAmbition(db, now).message).toBe('Part of this week is blocked off, with 6h planned.');
  });

  it('says so when unconfirmed time makes usual read low', () => {
    const { db, now } = setup([20, 20, 20], 40);
    [0, 1, 2].forEach((i) => log(db, week(i), 20, { status: 'UNCONFIRMED' }));
    expect(weekAmbition(db, now).message).toMatch(/\(60h in your recent weeks is still unconfirmed, so your usual may read low\.\)$/);
  });

  it('gives the same answer on Sunday evening as on Monday morning', () => {
    const { db, now } = setup([30, 31, 34, 39, 44], 49);
    const monday = weekAmbition(db, now).message;
    clock(addDays(now, -1), '20:00');
    expect(weekAmbition(db, now).message).toBe(monday);
  });

  it('drops a partial first week', () => {
    const { db } = setup([0, 40, 40]);
    log(db, addDays(week(0), 2), 12);
    log(db, week(3), 40, { status: 'UNCONFIRMED' });
    expect(weekAmbition(db, week(3))).toMatchObject({ level: 'learning', usual_minutes: null });
    expect(weekAmbition(db, week(3)).history).toHaveLength(2);
  });

  it('counts done and still-planned time mid-week, and never an unfinished week as history', () => {
    const { db, now } = setup([40, 40, 40], 20);
    log(db, addDays(now, 1), 22);
    log(db, week(4), 40, { status: 'UNCONFIRMED' });
    clock(addDays(now, 2), '12:00');
    expect(weekAmbition(db, now)).toMatchObject({
      level: 'usual',
      planned_minutes: 42 * 60,
      confirmed_minutes: 22 * 60,
    });
    // Planning next week from inside this one.
    expect(weekAmbition(db, week(4)).history.map((h) => h.week_start)).toEqual([week(0), week(1), week(2)]);
  });

  it('ignores agent time and events that belong to no project', () => {
    const { db, now } = setup([40, 40, 40], 40);
    log(db, now, 30, { status: 'UNCONFIRMED', source: 'agent_placement' });
    log(db, now, 8, { status: 'UNCONFIRMED', source: 'gcal-sync', project_id: null, external_id: 'x' });
    expect(weekAmbition(db, now).planned_minutes).toBe(2400);
  });

  it('agrees with getEnvelopes on what is planned', () => {
    const { db, now } = setup([40, 40, 40], 10);
    createProject(db, { id: 'home', name: 'Home', prefix: 'HOME', target_direction: 'floor' });
    const goal = createGoal(db, { project_id: 'home', title: 'Spanish', target_minutes: 180, refill_period: 'week' });
    const habit = createHabit(db, { project_id: 'acme', title: 'Run', duration_minutes: 30, days_of_week: '1,3', start_time: '07:00' });
    log(db, now, 2, { status: 'UNCONFIRMED', project_id: 'home', goal_id: goal.id });
    log(db, now, 1, { project_id: 'home' });
    const [inst] = generateHabitInstances(db, habit.id, now, addDays(now, 6));
    completeHabitInstance(db, inst.id);
    const a = weekAmbition(db, now);
    for (const row of getEnvelopes(db, now)) {
      const mine = a.envelopes.find((e) => e.envelope_type === row.envelope_type && e.envelope_id === row.envelope_id)!;
      expect([row.title, mine.planned_minutes]).toEqual([
        row.title,
        row.activity.confirmed_minutes + row.activity.scheduled_minutes,
      ]);
    }
    // The floor project repeats its goal's 2h; the week counts them once.
    expect(a.planned_minutes).toBe((10 + 2 + 1 + 1) * 60);
  });

  it('gives a brand-new habit no verdict, and a never-kept one an honest zero', () => {
    const { db } = setup([40, 40, 40, 40]);
    const make = (title: string) =>
      createHabit(db, { project_id: 'acme', title, duration_minutes: 60, days_of_week: '1,2,3', start_time: '07:00' });
    clock(week(0));
    const old = make('Stretch');
    clock(week(4));
    const fresh = make('Journal');
    for (const h of [old, fresh]) generateHabitInstances(db, h.id, week(4), addDays(week(4), 6));
    const by = (t: string) => weekAmbition(db, week(4)).envelopes.find((e) => e.title === t)!;
    expect(by('Journal')).toMatchObject({ level: 'learning', message: null });
    expect(by('Stretch')).toMatchObject({
      usual_minutes: 0,
      message: 'Stretch: 3h planned; most recent weeks had none.',
    });
  });

  it('skips the weeks an envelope was snoozed', () => {
    const { db, now } = setup([40, 40, 40, 40], 40);
    const goal = createGoal(db, { project_id: 'acme', title: 'Cert', target_minutes: 300, refill_period: 'week' });
    [0, 1, 2].forEach((i) => log(db, week(i), 5, { goal_id: goal.id }));
    assignHours(db, { envelope_type: 'goal', envelope_id: String(goal.id), week_start: week(3), minutes: null });
    const cert = weekAmbition(db, now).envelopes.find((e) => e.title === 'Cert')!;
    expect(cert.baseline.map((b) => b.week_start)).toEqual([week(0), week(1), week(2)]);
    expect(cert.usual_minutes).toBe(300);
  });
});
