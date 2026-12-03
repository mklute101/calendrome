import { describe, it, expect, afterEach } from 'vitest';
import { freshDb } from './helpers/db.js';
import { createProject } from '../src/projects.js';
import { createTask } from '../src/tasks.js';
import { createGoal } from '../src/goals.js';
import { createAvailabilityOverride } from '../src/availability.js';
import { insertTimeEntry } from '../src/time-entry.js';
import { placeGoalBlock } from '../src/placement.js';
import { computeSupplyWindow, computeWeekSupply } from '../src/supply.js';
import { addDays } from '../src/day-range.js';
import { buildWeekInsights } from '../src/insights.js';

/**
 * Insights extensions: per-day supply slices, goal pace, the per-day
 * look-ahead and the at-risk summary. Seeded categories are UTC
 * (migrate's defaults): work Mon-Fri 09-17 (480/day), personal daily
 * 18-22 (240/day).
 */

const WEEK = '2026-07-13'; // Monday
// Wednesday 2026-07-15 12:00Z: 2.5 of 7 days gone.
const NOW = '2026-07-15T12:00:00Z';

function setup() {
  process.env.CALENDROME_NOW = NOW;
  const db = freshDb();
  createProject(db, { id: 'acme', name: 'Acme', prefix: 'ACME', weekly_budget_minutes: 600 });
  return db;
}
type Db = ReturnType<typeof setup>;

afterEach(() => {
  delete process.env.CALENDROME_NOW;
});

describe('computeSupplyWindow day slices', () => {
  it('one civil day of the week, optionally from a horizon inside it', () => {
    const db = setup();
    // Wednesday: work 09-17 (480) + personal 18-22 (240) = 720.
    const wed = computeSupplyWindow(db, WEEK, { day: '2026-07-15' });
    expect(wed.total_supply_minutes).toBe(720);
    // From Wed 12:00Z: 5h of work left + the evening.
    const wedFromNoon = computeSupplyWindow(db, WEEK, { day: '2026-07-15', from: NOW });
    expect(wedFromNoon.by_category.find((c) => c.category_id === 'work')?.supply_minutes).toBe(300);
    expect(wedFromNoon.total_supply_minutes).toBe(540);
    // Saturday: no work window, personal evening only.
    expect(computeSupplyWindow(db, WEEK, { day: '2026-07-18' }).total_supply_minutes).toBe(240);
    // The seven slices add up to the week.
    let sum = 0;
    for (let i = 0; i < 7; i++) {
      sum += computeSupplyWindow(db, WEEK, { day: addDays(WEEK, i) }).total_supply_minutes;
    }
    expect(sum).toBe(computeWeekSupply(db, WEEK).total_supply_minutes);
    expect(() => computeSupplyWindow(db, WEEK, { day: '2026-07-20' })).toThrow(/inside the week/);
  });
});

describe('goal pace and history', () => {
  const refill = (db: Db) =>
    createGoal(db, { project_id: 'acme', title: 'Spanish', target_minutes: 420, refill_period: 'week' });
  const confirmed = (db: Db, goalId: number, start: string, minutes: number) =>
    insertTimeEntry(db, {
      project_id: 'acme',
      goal_id: goalId,
      start_at: start,
      end_at: new Date(Date.parse(start) + minutes * 60_000).toISOString().replace(/\.\d{3}Z$/, 'Z'),
      status: 'CONFIRMED',
      source: 'manual',
    });
  const goalOf = (db: Db, id: number) =>
    buildWeekInsights(db, WEEK, { weeks: 2 }).goals.find((g) => g.id === id)!;

  it('behind when confirmed lags the elapsed share of the ask and the gap is unplaced', () => {
    const db = setup();
    const g = refill(db);
    // Wed 12:00Z is 2.5/7 of a UTC week: pace point = 420 x 0.357 = 150.
    confirmed(db, g.id, '2026-07-13T09:00:00Z', 120);
    const row = goalOf(db, g.id);
    expect(row.elapsed).toBeCloseTo(2.5 / 7, 5);
    expect(row.expected_minutes).toBe(150);
    expect(row.pace).toBe('behind');
    expect(row.progress.needed_this_week).toBe(300);
  });

  it('on pace once confirmed keeps up; funded once placed blocks cover the ask; complete once confirmed does', () => {
    const db = setup();
    const g = refill(db);
    confirmed(db, g.id, '2026-07-13T09:00:00Z', 180);
    expect(goalOf(db, g.id).pace).toBe('on_pace');
    placeGoalBlock(db, { goal_id: g.id, start: '2026-07-17T09:00:00Z', duration_minutes: 240 });
    expect(goalOf(db, g.id).pace).toBe('funded');
    confirmed(db, g.id, '2026-07-14T09:00:00Z', 240);
    expect(goalOf(db, g.id).pace).toBe('complete');
  });

  it('a by-date goal past its due date with hours to go is behind regardless of pace', () => {
    const db = setup();
    const g = createGoal(db, { project_id: 'acme', title: 'Old', target_minutes: 60, due: '2026-07-01' });
    expect(goalOf(db, g.id).pace).toBe('behind');
    expect(goalOf(db, g.id).progress.status).toBe('behind');
  });

  it("recent weeks carry each week's ask and what it got, met when confirmed covered the ask", () => {
    const db = setup();
    const g = refill(db);
    confirmed(db, g.id, '2026-07-07T09:00:00Z', 420); // last week, met
    confirmed(db, g.id, '2026-07-13T09:00:00Z', 60); // this week, not
    const row = goalOf(db, g.id);
    expect(row.recent.map((r) => [r.week_start, r.weekly_ask, r.week_confirmed, r.met])).toEqual([
      ['2026-07-06', 420, 420, true],
      ['2026-07-13', 420, 60, false],
    ]);
  });
});

describe('look-ahead per day, at risk', () => {
  it('lists the remaining civil days with open capacity from now, planned minutes and headroom', () => {
    const db = setup();
    const task = createTask(db, { project_id: 'acme', title: 'Later', duration_minutes: 60 });
    insertTimeEntry(db, { task_id: task.id, project_id: 'acme', start_at: '2026-07-16T09:00:00Z', end_at: '2026-07-16T10:30:00Z', status: 'UNCONFIRMED', source: 'placement' });
    insertTimeEntry(db, { project_id: null, start_at: '2026-07-16T13:00:00Z', end_at: '2026-07-16T14:00:00Z', status: 'UNCONFIRMED', source: 'gcal-sync', external_id: 'evt-2', is_meeting: true, notes: 'Review' });
    const { days } = buildWeekInsights(db, WEEK).lookahead;
    expect(days.map((d) => d.date)).toEqual(['2026-07-15', '2026-07-16', '2026-07-17', '2026-07-18', '2026-07-19']);
    const wed = days[0];
    expect(wed.open_minutes).toBe(540); // from 12:00Z: 5h work + 4h personal evening
    expect(wed.open_by_category).toEqual({ work: 300, personal: 240 });
    const thu = days[1];
    expect(thu.open_minutes).toBe(720 - 60); // the meeting comes off the work window
    expect(thu.scheduled_minutes).toBe(90);
    expect(thu.meeting_minutes).toBe(60);
    expect(thu.headroom_minutes).toBe(660 - 90);
    expect(thu.entries).toHaveLength(1);
    expect(thu.overbooked_minutes).toBe(0);
  });

  it('a running block counts only its remainder and reads in_progress', () => {
    const db = setup();
    const task = createTask(db, { project_id: 'acme', title: 'Now', duration_minutes: 120 });
    const id = insertTimeEntry(db, { task_id: task.id, project_id: 'acme', start_at: '2026-07-15T11:00:00Z', end_at: '2026-07-15T13:00:00Z', status: 'UNCONFIRMED', source: 'placement' });
    const { remaining } = buildWeekInsights(db, WEEK).lookahead;
    expect(remaining).toHaveLength(1);
    expect(remaining[0]).toMatchObject({ time_entry_id: id, minutes: 60, in_progress: true, day: '2026-07-15' });
  });

  it('a day blocked off with a block still placed on it is overbooked', () => {
    const db = setup();
    createAvailabilityOverride(db, { start: '2026-07-16T00:00:00Z', end: '2026-07-17T00:00:00Z', available: 0, reason: 'off' });
    const task = createTask(db, { project_id: 'acme', title: 'Stubborn', duration_minutes: 60 });
    insertTimeEntry(db, { task_id: task.id, project_id: 'acme', start_at: '2026-07-16T09:00:00Z', end_at: '2026-07-16T10:00:00Z', status: 'UNCONFIRMED', source: 'placement' });
    const la = buildWeekInsights(db, WEEK).lookahead;
    const thu = la.days.find((d) => d.date === '2026-07-16')!;
    expect(thu.open_minutes).toBe(0);
    expect(thu.overbooked_minutes).toBe(60);
    expect(la.at_risk.overbooked_days).toEqual(['2026-07-16']);
  });

  it('counts the review backlog, due-but-unplaced tasks, and uncovered asks against free time', () => {
    const db = setup();
    const past = createTask(db, { project_id: 'acme', title: 'Past', duration_minutes: 60 });
    insertTimeEntry(db, { task_id: past.id, project_id: 'acme', start_at: '2026-07-14T09:00:00Z', end_at: '2026-07-14T10:00:00Z', status: 'UNCONFIRMED', source: 'placement' });
    const dueFri = createTask(db, { project_id: 'acme', title: 'Due Friday', duration_minutes: 90, due: '2026-07-17' });
    const overdue = createTask(db, { project_id: 'acme', title: 'Overdue', duration_minutes: 30, due: '2026-07-10' });
    const placed = createTask(db, { project_id: 'acme', title: 'Placed', duration_minutes: 30, due: '2026-07-17' });
    insertTimeEntry(db, { task_id: placed.id, project_id: 'acme', start_at: '2026-07-20T09:00:00Z', end_at: '2026-07-20T09:30:00Z', status: 'UNCONFIRMED', source: 'placement' });
    createTask(db, { project_id: 'acme', title: 'Next week', duration_minutes: 30, due: '2026-07-21' });
    createTask(db, { project_id: 'acme', title: 'No due', duration_minutes: 30 });
    const goal = createGoal(db, { project_id: 'acme', title: 'Spanish', target_minutes: 420, refill_period: 'week' });

    const la = buildWeekInsights(db, WEEK).lookahead;
    expect(la.awaiting_review).toEqual({ count: 1, minutes: 60 });
    expect(la.due_unplaced.map((t) => [t.task_id, t.overdue])).toEqual([
      [overdue.id, true],
      [dueFri.id, false],
    ]);
    expect(la.asks).toEqual([
      { type: 'goal', id: String(goal.id), title: 'Spanish', project_id: 'acme', needed_minutes: 420 },
    ]);
    expect(la.at_risk.unmet_ask_minutes).toBe(420);
    expect(la.at_risk.placeable_headroom_minutes).toBe(
      la.days.reduce((a, d) => a + Math.max(0, d.headroom_minutes), 0),
    );
    expect(la.at_risk.ask_shortfall_minutes).toBe(0);
  });

  it('a past week has no days, no due list and no remaining supply', () => {
    const db = setup();
    const la = buildWeekInsights(db, '2026-07-06').lookahead;
    expect(la.days).toEqual([]);
    expect(la.due_unplaced).toEqual([]);
    expect(la.remaining_supply_minutes).toBe(0);
  });
});
