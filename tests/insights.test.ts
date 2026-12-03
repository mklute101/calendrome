import { describe, it, expect, afterEach } from 'vitest';
import { freshDb } from './helpers/db.js';
import { createProject } from '../src/projects.js';
import { createTask } from '../src/tasks.js';
import { createGoal } from '../src/goals.js';
import { createHabit, generateHabitInstances, completeHabitInstance } from '../src/habits.js';
import { assignHours } from '../src/assignments.js';
import { insertTimeEntry, confirmTimeEntry } from '../src/time-entry.js';
import { placeGoalBlock } from '../src/placement.js';
import { computeWeekSupply } from '../src/supply.js';
import { buildWeekInsights } from '../src/insights.js';
import { buildTools } from '../src/mcp/tools/index.js';

/**
 * Week insights (read model): composed from the same core functions the
 * budget surfaces use, plus a look-ahead from the server clock. Seeded
 * categories are UTC (migrate's defaults), work window Mon-Fri 09-17.
 */

const WEEK = '2026-07-13'; // Monday
// Wednesday 2026-07-15 12:00Z: Mon, Tue and Wed morning are behind us.
const NOW = '2026-07-15T12:00:00Z';

function setup() {
  process.env.CALENDROME_NOW = NOW;
  const db = freshDb();
  createProject(db, { id: 'acme', name: 'Acme', prefix: 'ACME', weekly_budget_minutes: 600 });
  return db;
}

afterEach(() => {
  delete process.env.CALENDROME_NOW;
});

describe('computeWeekSupply from-horizon', () => {
  it('clips windows, events and blocks to [from, week end)', () => {
    const db = setup();
    const whole = computeWeekSupply(db, WEEK);
    const fromWed = computeWeekSupply(db, WEEK, { from: NOW });
    // Work window is 5 x 8h = 2400 min; from Wed 12:00Z there are 5h of
    // Wed plus Thu + Fri = 21h = 1260 min left.
    const work = whole.by_category.find((c) => c.category_id === 'work')!;
    const workLeft = fromWed.by_category.find((c) => c.category_id === 'work')!;
    expect(work.window_minutes).toBe(2400);
    expect(workLeft.window_minutes).toBe(1260);
    expect(fromWed.assigned_minutes).toBe(whole.assigned_minutes);
    expect(() => computeWeekSupply(db, WEEK, { from: 'nope' })).toThrow(/ISO 8601/);
  });
});

describe('buildWeekInsights', () => {
  it('composes envelopes, supply, goal progress and a trend of the requested length', () => {
    const db = setup();
    const goal = createGoal(db, { project_id: 'acme', title: 'Cert', target_minutes: 600, due: '2026-09-11' });
    const out = buildWeekInsights(db, WEEK, { weeks: 4 });
    expect(out.week_start).toBe(WEEK);
    expect(out.trend.weeks).toEqual(['2026-06-22', '2026-06-29', '2026-07-06', '2026-07-13']);
    expect(out.trend.totals).toHaveLength(4);
    expect(out.trend.projects.map((p) => p.project_id)).toEqual(['acme']);
    expect(out.trend.projects[0].points.map((p) => p.assigned)).toEqual([600, 600, 600, 600]);
    expect(out.envelopes.map((e) => e.envelope_type).sort()).toEqual(['goal', 'project']);
    expect(out.goals[0].id).toBe(goal.id);
    expect(out.goals[0].progress.flavor).toBe('by_date');
    expect(out.supply.week_start).toBe(WEEK);
  });

  it('habit streaks count consecutive met weeks before this one; the current week joins once met', () => {
    const db = setup();
    const h = createHabit(db, {
      project_id: 'acme', title: 'Run', duration_minutes: 30,
      days_of_week: '1', start_time: '07:00', timezone: 'UTC',
    });
    // Three past weeks met, the one before them missed.
    for (const wk of ['2026-06-22', '2026-06-29', '2026-07-06']) {
      const [inst] = generateHabitInstances(db, h.id, wk, wk);
      completeHabitInstance(db, inst.id);
    }
    generateHabitInstances(db, h.id, '2026-06-15', '2026-06-15'); // missed
    let out = buildWeekInsights(db, WEEK, { weeks: 3 });
    let run = out.habits.find((x) => x.habit_id === h.id)!;
    expect(run.streak_weeks).toBe(3);
    expect(run.recent.map((r) => r.met)).toEqual([true, true, false]); // window ends at the unmet current week
    expect(run.done).toBe(0);

    const [cur] = generateHabitInstances(db, h.id, WEEK, WEEK);
    completeHabitInstance(db, cur.id);
    out = buildWeekInsights(db, WEEK, { weeks: 3 });
    run = out.habits.find((x) => x.habit_id === h.id)!;
    expect(run.streak_weeks).toBe(4);
    expect(run.done).toBe(1);
  });

  it('look-ahead lists only UNCONFIRMED non-meeting entries from now to the week end, with headroom', () => {
    const db = setup();
    const task = createTask(db, { project_id: 'acme', title: 'Later', duration_minutes: 60 });
    // Past (Tuesday), ahead (Thursday), confirmed ahead, a meeting ahead, next week.
    insertTimeEntry(db, { task_id: task.id, project_id: 'acme', start_at: '2026-07-14T09:00:00Z', end_at: '2026-07-14T10:00:00Z', status: 'UNCONFIRMED', source: 'placement' });
    const ahead = insertTimeEntry(db, { task_id: task.id, project_id: 'acme', start_at: '2026-07-16T09:00:00Z', end_at: '2026-07-16T10:30:00Z', status: 'UNCONFIRMED', source: 'placement' });
    const done = insertTimeEntry(db, { task_id: task.id, project_id: 'acme', start_at: '2026-07-16T13:00:00Z', end_at: '2026-07-16T14:00:00Z', status: 'UNCONFIRMED', source: 'placement' });
    confirmTimeEntry(db, done, {});
    insertTimeEntry(db, { project_id: null, start_at: '2026-07-17T10:00:00Z', end_at: '2026-07-17T11:00:00Z', status: 'UNCONFIRMED', source: 'gcal-sync', external_id: 'evt-1', is_meeting: true, notes: 'Standup' });
    insertTimeEntry(db, { task_id: task.id, project_id: 'acme', start_at: '2026-07-20T09:00:00Z', end_at: '2026-07-20T10:00:00Z', status: 'UNCONFIRMED', source: 'placement' });
    const goal = createGoal(db, { project_id: 'acme', title: 'Cert', target_minutes: 600, refill_period: 'week' });
    const gb = placeGoalBlock(db, { goal_id: goal.id, start: '2026-07-17T14:00:00Z', duration_minutes: 45 });

    const { lookahead } = buildWeekInsights(db, WEEK);
    expect(lookahead.now).toBe(NOW);
    expect(lookahead.in_week).toBe(true);
    expect(lookahead.remaining.map((r) => [r.time_entry_id, r.kind, r.day])).toEqual([
      [ahead, 'task', '2026-07-16'],
      [gb.entry.id, 'goal', '2026-07-17'],
    ]);
    expect(lookahead.remaining_scheduled_minutes).toBe(90 + 45);
    expect(lookahead.remaining_meeting_minutes).toBe(60);
    // Work: 21h of window left (1260) minus the 1h meeting; personal
    // (18-22 daily): Wed evening + Thu..Sun = 5 x 4h = 1200. Total 2400.
    expect(lookahead.remaining_supply_minutes).toBe(2400);
    expect(lookahead.headroom_minutes).toBe(2400 - 135);
  });

  it('a past week has no remaining supply; a future week has all of it', () => {
    const db = setup();
    const past = buildWeekInsights(db, '2026-07-06').lookahead;
    expect(past.in_week).toBe(false);
    expect(past.remaining_supply_minutes).toBe(0);
    const future = buildWeekInsights(db, '2026-07-20');
    expect(future.lookahead.in_week).toBe(false);
    expect(future.lookahead.remaining_supply_minutes).toBe(future.supply.total_supply_minutes);
  });

  it('the get_week_insights MCP tool returns the same payload shape', async () => {
    const db = setup();
    assignHours(db, { envelope_type: 'project', envelope_id: 'acme', week_start: WEEK, minutes: 300 });
    const tools = buildTools(db);
    const tool = tools.find((t: any) => t.name === 'get_week_insights')!;
    const out = await tool.handler({ week_start: WEEK, weeks: 2 });
    expect(out.trend.weeks).toEqual(['2026-07-06', WEEK]);
    expect(out.envelopes[0]).toMatchObject({ envelope_type: 'project', envelope_id: 'acme', assigned: 300 });
    expect(out.lookahead.now).toBe(NOW);
  });
});
