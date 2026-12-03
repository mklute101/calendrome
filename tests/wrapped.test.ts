import { describe, it, expect, afterEach } from 'vitest';
import { freshDb } from './helpers/db.js';
import { createProject } from '../src/projects.js';
import { createTask } from '../src/tasks.js';
import { createGoal } from '../src/goals.js';
import { createHabit, generateHabitInstances, completeHabitInstance, skipHabitInstance } from '../src/habits.js';
import { insertTimeEntry } from '../src/time-entry.js';
import { recordAgentRun, finishAgentRun } from '../src/agent-runs.js';
import { setStandingTarget } from '../src/week-plan.js';
import { buildWrapped, defaultWrappedYear, DECK_ORDER } from '../src/wrapped.js';
import { buildTools } from '../src/mcp/tools/index.js';

/**
 * Calendrome Wrapped (read model): one calendar year as a deck of
 * cards with per-card skip rules. Seeded categories are UTC unless a
 * test moves them to America/Chicago for the boundary cases.
 */

// Wednesday 2026-12-02 15:00Z; the current local week is 2026-11-30.
const NOW = '2026-12-02T15:00:00Z';

function setup() {
  process.env.CALENDROME_NOW = NOW;
  const db = freshDb();
  createProject(db, { id: 'acme', name: 'Acme', prefix: 'ACME' });
  createProject(db, { id: 'globex', name: 'Globex', prefix: 'GLBX' });
  // Projects exist all year: a past week only counts for envelopes that existed then.
  db.prepare("UPDATE projects SET created_at = '2026-01-01T00:00:00Z'").run();
  return db;
}

afterEach(() => {
  delete process.env.CALENDROME_NOW;
});

type Entry = {
  project_id?: string | null;
  task_id?: number;
  goal_id?: number;
  start: string;
  end: string;
  source?: 'placement' | 'manual' | 'habit' | 'gcal-sync';
  actual?: number;
  is_meeting?: boolean;
};

function confirmed(db: ReturnType<typeof freshDb>, e: Entry): number {
  return insertTimeEntry(db, {
    task_id: e.task_id ?? null,
    project_id: e.project_id === undefined ? 'acme' : e.project_id,
    goal_id: e.goal_id ?? null,
    start_at: e.start,
    end_at: e.end,
    actual_minutes: e.actual ?? null,
    status: 'CONFIRMED',
    confirmed_at: e.end,
    source: e.source ?? 'manual',
    is_meeting: e.is_meeting ?? false,
    external_id: e.source === 'gcal-sync' ? `evt-${e.start}` : null,
  });
}

/** A completed task with `sessions` one-hour confirmed placements on consecutive days. */
function doneTask(
  db: ReturnType<typeof freshDb>,
  title: string,
  sessions: number,
  firstDay: string,
  opts: { estimate?: number; project_id?: string; minutesPerSession?: number } = {},
) {
  const project = opts.project_id ?? 'acme';
  const t = createTask(db, { project_id: project, title, duration_minutes: opts.estimate ?? 60 });
  for (let i = 0; i < sessions; i++) {
    const day = new Date(Date.parse(`${firstDay}T00:00:00Z`) + i * 86_400_000).toISOString().slice(0, 10);
    confirmed(db, {
      task_id: t.id,
      project_id: project,
      start: `${day}T09:00:00Z`,
      end: `${day}T10:00:00Z`,
      actual: opts.minutesPerSession,
      source: 'placement',
    });
  }
  db.prepare("UPDATE tasks SET status = 'COMPLETE' WHERE id = ?").run(t.id);
  return t;
}

describe('buildWrapped', () => {
  it('an empty year is intro + outro with every section null', () => {
    const db = setup();
    const out = buildWrapped(db, 2026);
    expect(out.year).toBe(2026);
    expect(out.generated_at).toBe(NOW);
    expect(out.deck).toEqual(['intro', 'outro']);
    expect(out.totals.work_minutes).toBe(0);
    expect(out.totals.first_day).toBeNull();
    for (const key of ['top_projects', 'archetype', 'shape', 'deep_hour', 'got_away', 'habits', 'goals', 'weeks_kept', 'agents', 'roast'] as const) {
      expect(out[key]).toBeNull();
    }
  });

  it('rejects a year outside 2000..2200 and defaults to the current local year', () => {
    const db = setup();
    expect(() => buildWrapped(db, 1999)).toThrow(/year/);
    expect(defaultWrappedYear(db)).toBe(2026);
    // Dec 31 23:30 in Chicago is already Jan 1 in UTC; the local year wins.
    db.prepare("UPDATE categories SET timezone = 'America/Chicago'").run();
    process.env.CALENDROME_NOW = '2027-01-01T05:30:00Z';
    expect(defaultWrappedYear(db)).toBe(2026);
  });

  it('bounds the year in the category timezone', () => {
    const db = setup();
    db.prepare("UPDATE categories SET timezone = 'America/Chicago'").run();
    // 2026-01-01T03:00Z is Dec 31 21:00 in Chicago -> 2025.
    confirmed(db, { start: '2026-01-01T03:00:00Z', end: '2026-01-01T04:00:00Z' });
    // 2026-01-01T06:00Z is Jan 1 00:00 in Chicago -> 2026.
    confirmed(db, { start: '2026-01-01T06:00:00Z', end: '2026-01-01T08:00:00Z' });
    // 2027-01-01T02:00Z is Dec 31 20:00 in Chicago -> 2026.
    confirmed(db, { start: '2027-01-01T02:00:00Z', end: '2027-01-01T03:00:00Z' });
    expect(buildWrapped(db, 2026).totals.work_minutes).toBe(180);
    expect(buildWrapped(db, 2026).totals.first_day).toBe('2026-01-01');
    expect(buildWrapped(db, 2026).totals.last_day).toBe('2026-12-31');
    expect(buildWrapped(db, 2025).totals.work_minutes).toBe(60);
  });

  it('top projects: work only, meetings split out, goal and habit time credited elsewhere, shares sum to 1', () => {
    const db = setup();
    createProject(db, { id: 'home', name: 'Home', prefix: 'HOME', category_id: 'personal' });
    confirmed(db, { project_id: 'acme', start: '2026-03-02T09:00:00Z', end: '2026-03-02T12:00:00Z' });
    confirmed(db, { project_id: 'globex', start: '2026-03-03T09:00:00Z', end: '2026-03-03T10:00:00Z' });
    confirmed(db, { project_id: 'home', start: '2026-03-07T09:00:00Z', end: '2026-03-07T11:00:00Z' });
    confirmed(db, { project_id: 'acme', start: '2026-03-04T09:00:00Z', end: '2026-03-04T09:30:00Z', source: 'gcal-sync', is_meeting: true });
    const goal = createGoal(db, { project_id: 'acme', title: 'Cert', target_minutes: 600, refill_period: 'week' });
    confirmed(db, { project_id: 'acme', goal_id: goal.id, start: '2026-03-05T18:00:00Z', end: '2026-03-05T19:00:00Z' });
    confirmed(db, { project_id: 'acme', start: '2026-03-06T07:00:00Z', end: '2026-03-06T07:30:00Z', source: 'habit' });

    const out = buildWrapped(db, 2026);
    expect(out.totals).toMatchObject({
      work_minutes: 360,
      meeting_minutes: 30,
      goal_minutes: 60,
      habit_minutes: 30,
      tracked_minutes: 450,
      worked_days: 5,
      entries: 5,
    });
    const top = out.top_projects!;
    expect(top.total_minutes).toBe(360);
    expect(top.projects.map((p) => [p.project_id, p.minutes, p.meeting_minutes])).toEqual([
      ['acme', 180, 30],
      ['home', 120, 0],
      ['globex', 60, 0],
    ]);
    expect(top.projects.reduce((a, p) => a + p.share, 0)).toBeCloseTo(1, 9);
    expect(out.deck).toContain('top_projects');
    expect(out.deck).toContain('goals');
    expect(out.goals!.total_minutes).toBe(60);
    expect(out.goals!.goals[0]).toMatchObject({ goal_id: goal.id, flavor: 'refill', confirmed_minutes: 60 });

    const work = buildWrapped(db, 2026, { category_id: 'work' });
    expect(work.category_id).toBe('work');
    expect(work.totals.work_minutes).toBe(240);
    expect(work.top_projects!.projects.map((p) => p.project_id)).toEqual(['acme', 'globex']);
  });

  it('shape and deep hour: weeks cover the year, minutes split across local hours and land on the local Monday', () => {
    const db = setup();
    db.prepare("UPDATE categories SET timezone = 'America/Chicago'").run();
    // Sunday 2026-03-08 23:00 to Monday 2026-03-09 01:00 Chicago (CDT, UTC-5).
    confirmed(db, { start: '2026-03-09T04:00:00Z', end: '2026-03-09T06:00:00Z' });
    const out = buildWrapped(db, 2026);
    const shape = out.shape!;
    // 2026-01-01 is a Thursday: the first Monday is 2025-12-29, the last 2026-12-28.
    expect(shape.weeks[0].week_start).toBe('2025-12-29');
    expect(shape.weeks[shape.weeks.length - 1].week_start).toBe('2026-12-28');
    expect(shape.weeks).toHaveLength(53);
    // Starts Sunday local, so the week of Monday 2026-03-02.
    expect(shape.peak).toEqual({ week_start: '2026-03-02', minutes: 120 });
    expect(shape.longest_run_weeks).toBe(1);
    expect(shape.quietest!.minutes).toBe(0);
    expect(shape.zero_weeks).toBeGreaterThan(30);
    const deep = out.deep_hour!;
    expect(deep.by_hour[23]).toBe(60);
    expect(deep.by_hour[0]).toBe(60);
    expect(deep.by_hour.reduce((a, b) => a + b, 0)).toBe(120);
    expect(deep.peak_share).toBe(0.5);
    expect(deep.morning_share).toBe(0.5);
  });

  it('deep hour peak is the fullest local hour; actual_minutes scale the split', () => {
    const db = setup();
    confirmed(db, { start: '2026-05-04T09:00:00Z', end: '2026-05-04T11:00:00Z', actual: 60 });
    confirmed(db, { start: '2026-05-05T14:30:00Z', end: '2026-05-05T15:00:00Z' });
    const deep = buildWrapped(db, 2026).deep_hour!;
    expect(deep.by_hour[9]).toBe(30);
    expect(deep.by_hour[10]).toBe(30);
    expect(deep.by_hour[14]).toBe(30);
    expect(deep.peak_hour).toBe(9);
    expect(deep.morning_share).toBeCloseTo(60 / 90, 3);
  });

  it('got_away: most sessions wins over more minutes; a lone session does not qualify', () => {
    const db = setup();
    doneTask(db, 'Short bursts', 4, '2026-06-01', { estimate: 60 });
    doneTask(db, 'One long day', 2, '2026-06-10', { estimate: 60, minutesPerSession: 300 });
    const out = buildWrapped(db, 2026);
    expect(out.got_away).toMatchObject({
      title: 'Short bursts',
      sessions: 4,
      minutes: 240,
      estimate_minutes: 60,
      ratio: 4,
      first_session: '2026-06-01',
      last_session: '2026-06-04',
      span_days: 3,
      runner_up: { title: 'One long day', sessions: 2 },
    });

    const lone = setup();
    doneTask(lone, 'Once', 1, '2026-06-01');
    expect(buildWrapped(lone, 2026).got_away).toBeNull();
    expect(buildWrapped(lone, 2026).deck).not.toContain('got_away');
  });

  it('got_away only counts tasks whose last session is in the year', () => {
    const db = setup();
    doneTask(db, 'Last year', 3, '2025-11-01');
    expect(buildWrapped(db, 2026).got_away).toBeNull();
    expect(buildWrapped(db, 2025).got_away!.title).toBe('Last year');
  });

  describe('archetype', () => {
    /** Twenty one-hour entries plus five completed tasks, so the card qualifies. */
    function qualify(db: ReturnType<typeof freshDb>, source: 'placement' | 'manual') {
      for (let i = 0; i < 20; i++) {
        const day = new Date(Date.parse('2026-02-02T00:00:00Z') + i * 86_400_000).toISOString().slice(0, 10);
        confirmed(db, { start: `${day}T09:00:00Z`, end: `${day}T10:00:00Z`, source });
      }
      for (let i = 0; i < 5; i++) doneTask(db, `T${i}`, 1, `2026-04-0${i + 1}`, { estimate: 60 });
    }

    it('needs enough entries and tasks', () => {
      const db = setup();
      for (let i = 0; i < 5; i++) doneTask(db, `T${i}`, 1, `2026-04-0${i + 1}`);
      expect(buildWrapped(db, 2026).archetype).toBeNull();
      qualify(db, 'placement');
      expect(buildWrapped(db, 2026).archetype).not.toBeNull();
    });

    it('planner / lark / realist / monogamist on placed morning work that matched its estimates', () => {
      const db = setup();
      qualify(db, 'placement');
      const a = buildWrapped(db, 2026).archetype!;
      expect(a.letters).toBe('PLRM');
      expect(a.axes.planning.placement_share).toBe(1);
      expect(a.axes.chronotype.median_start_hour).toBe(9);
      expect(a.axes.estimate).toMatchObject({ ratio: 1, tasks: 5, estimated_minutes: 300, actual_minutes: 300 });
      expect(a.axes.focus.mean_projects_per_day).toBe(1);
    });

    it('improviser / owl / dreamer / juggler on retro-logged evening work across two projects that ran long', () => {
      const db = setup();
      for (let i = 0; i < 20; i++) {
        const day = new Date(Date.parse('2026-02-02T00:00:00Z') + i * 86_400_000).toISOString().slice(0, 10);
        confirmed(db, { project_id: 'acme', start: `${day}T19:00:00Z`, end: `${day}T20:00:00Z`, source: 'manual' });
        confirmed(db, { project_id: 'globex', start: `${day}T20:00:00Z`, end: `${day}T21:00:00Z`, source: 'manual' });
      }
      for (let i = 0; i < 5; i++) doneTask(db, `T${i}`, 1, `2026-04-0${i + 1}`, { estimate: 30, minutesPerSession: 90 });
      const a = buildWrapped(db, 2026).archetype!;
      expect(a.letters).toBe('IODJ');
      expect(a.axes.estimate.ratio).toBe(3);
      // Task sessions at 09:00 are the minority; the evening blocks win the median.
      expect(a.axes.chronotype.median_start_hour).toBeGreaterThanOrEqual(19);
      expect(a.axes.focus.mean_projects_per_day).toBeGreaterThan(1.5);
    });

    it('ties: an even placement split is P, a noon median is O, an exact estimate is R, 1.5 projects a day is M', () => {
      const db = setup();
      for (let i = 0; i < 10; i++) {
        const day = new Date(Date.parse('2026-02-02T00:00:00Z') + i * 86_400_000).toISOString().slice(0, 10);
        confirmed(db, { project_id: 'acme', start: `${day}T12:00:00Z`, end: `${day}T13:00:00Z`, source: 'placement' });
        confirmed(db, { project_id: i % 2 ? 'acme' : 'globex', start: `${day}T12:00:00Z`, end: `${day}T13:00:00Z`, source: 'manual' });
      }
      for (let i = 0; i < 5; i++) {
        const t = createTask(db, { project_id: 'acme', title: `T${i}`, duration_minutes: 60 });
        confirmed(db, { task_id: t.id, start: `2026-04-0${i + 1}T12:00:00Z`, end: `2026-04-0${i + 1}T13:00:00Z`, source: 'placement' });
        db.prepare("UPDATE tasks SET status = 'COMPLETE' WHERE id = ?").run(t.id);
      }
      const a = buildWrapped(db, 2026).archetype!;
      expect(a.axes.planning.placement_share).toBe(0.6);
      expect(a.axes.chronotype.median_start_hour).toBe(12);
      expect(a.axes.estimate.ratio).toBe(1);
      expect(a.axes.focus.mean_projects_per_day).toBe(1.33);
      expect(a.letters).toBe('PORM');
    });
  });

  it('habits: completions, skips, longest and current streaks; a habit with no history is left out', () => {
    const db = setup();
    const run = createHabit(db, { project_id: 'acme', title: 'Run', duration_minutes: 30, days_of_week: '1', start_time: '07:00', timezone: 'UTC' });
    createHabit(db, { project_id: 'acme', title: 'Idle', duration_minutes: 30, days_of_week: '2', start_time: '07:00', timezone: 'UTC' });
    // Three met weeks, a miss, then two met weeks running into the current week.
    for (const wk of ['2026-10-05', '2026-10-12', '2026-10-19', '2026-11-16', '2026-11-23']) {
      const [inst] = generateHabitInstances(db, run.id, wk, wk);
      completeHabitInstance(db, inst.id);
    }
    const [missed] = generateHabitInstances(db, run.id, '2026-10-26', '2026-10-26');
    skipHabitInstance(db, missed.id);
    const out = buildWrapped(db, 2026);
    expect(out.habits!.habits.map((h) => h.title)).toEqual(['Run']);
    expect(out.habits!.habits[0]).toMatchObject({
      completed: 5,
      skipped: 1,
      longest_streak_weeks: 3,
      current_streak_weeks: 2,
      met_weeks: 5,
    });
    expect(out.habits!.best).toEqual({ habit_id: run.id, longest_streak_weeks: 3 });
    expect(out.habits!.total_completed).toBe(5);
    // Skips alone do not make a habits card, but they can make a roast.
    const only = setup();
    const h = createHabit(only, { project_id: 'acme', title: 'Stretch', duration_minutes: 10, days_of_week: '1', start_time: '07:00', timezone: 'UTC' });
    for (const wk of ['2026-09-07', '2026-09-14', '2026-09-21', '2026-09-28', '2026-10-05']) {
      const [inst] = generateHabitInstances(only, h.id, wk, wk);
      skipHabitInstance(only, inst.id);
    }
    const o = buildWrapped(only, 2026);
    expect(o.habits).toBeNull();
    expect(o.roast).toMatchObject({ kind: 'skipped_habit', title: 'Stretch', count: 5 });
  });

  it('weeks kept: a standing target and confirmed time make past weeks countable; nothing to judge means no card', () => {
    const db = setup();
    expect(buildWrapped(db, 2026).weeks_kept).toBeNull();
    setStandingTarget(db, { envelope_type: 'project', envelope_id: 'acme', minutes: 60, effective_week: '2026-11-02' });
    confirmed(db, { start: '2026-11-03T09:00:00Z', end: '2026-11-03T10:00:00Z' });
    confirmed(db, { start: '2026-11-10T09:00:00Z', end: '2026-11-10T11:00:00Z' });
    const kept = buildWrapped(db, 2026).weeks_kept!;
    expect(kept.counted).toBeGreaterThan(0);
    expect(kept.kept).toBeLessThanOrEqual(kept.counted);
    expect(kept.longest_run).toBeLessThanOrEqual(kept.kept);
  });

  it('agents: finished runs in the year, minutes from started to finished; none means no card', () => {
    const db = setup();
    const t = createTask(db, { project_id: 'acme', title: 'Bot job', actor: 'agent' });
    const a = recordAgentRun(db, { task_id: t.id, agent: 'overnight/bugs', started_at: '2026-08-01T01:00:00Z' });
    finishAgentRun(db, a.id, { status: 'succeeded', finished_at: '2026-08-01T02:30:00Z', review_needed: false });
    const b = recordAgentRun(db, { task_id: t.id, agent: 'overnight/bugs', started_at: '2026-08-02T01:00:00Z' });
    finishAgentRun(db, b.id, { status: 'failed', finished_at: '2026-08-02T01:10:00Z' });
    recordAgentRun(db, { task_id: t.id, agent: 'claude-code', started_at: '2026-08-03T01:00:00Z' }); // still running
    const out = buildWrapped(db, 2026);
    expect(out.agents).toEqual({
      runs: 2,
      succeeded: 1,
      failed: 1,
      minutes: 100,
      agents: 1,
      top_agent: 'overnight/bugs',
      review_open: 1,
    });
    expect(buildWrapped(db, 2025).agents).toBeNull();
  });

  it('roast priority: snoozed envelope, then review backlog, then an estimate miss', () => {
    const db = setup();
    setStandingTarget(db, { envelope_type: 'project', envelope_id: 'globex', minutes: 120 });
    // Past weeks cannot be snoozed through the API; seed the rows a snooze would have left.
    for (const wk of ['2026-09-07', '2026-09-14']) {
      db.prepare(
        "INSERT INTO assignments (envelope_type, envelope_id, week_start, minutes, origin) VALUES ('project', 'globex', ?, NULL, 'snooze')",
      ).run(wk);
    }
    expect(buildWrapped(db, 2026).roast).toMatchObject({ kind: 'snoozed_envelope', title: 'Globex', count: 2, project_id: 'globex' });

    const backlog = setup();
    for (let i = 0; i < 10; i++) {
      const day = new Date(Date.parse('2026-10-05T00:00:00Z') + i * 86_400_000).toISOString().slice(0, 10);
      insertTimeEntry(backlog, { project_id: 'acme', start_at: `${day}T09:00:00Z`, end_at: `${day}T10:00:00Z`, status: 'UNCONFIRMED', source: 'placement' });
    }
    expect(buildWrapped(backlog, 2026).roast).toMatchObject({ kind: 'review_backlog', count: 10, minutes: 600 });

    const miss = setup();
    doneTask(miss, 'Quick fix', 2, '2026-07-01', { estimate: 45, minutesPerSession: 120 });
    doneTask(miss, 'Default estimate', 2, '2026-07-10', { estimate: 30, minutesPerSession: 300 });
    const r = buildWrapped(miss, 2026).roast!;
    expect(r).toMatchObject({ kind: 'estimate_miss', title: 'Quick fix', minutes: 240 });
    expect(r.count).toBeCloseTo(5.3, 1);

    const clean = setup();
    doneTask(clean, 'On time', 2, '2026-07-01', { estimate: 120 });
    expect(buildWrapped(clean, 2026).roast).toBeNull();
  });

  it('deck follows DECK_ORDER and lists exactly the cards with data', () => {
    const db = setup();
    confirmed(db, { start: '2026-05-04T09:00:00Z', end: '2026-05-04T11:00:00Z' });
    const out = buildWrapped(db, 2026);
    expect(out.deck).toEqual(['intro', 'top_projects', 'shape', 'deep_hour', 'outro']);
    expect(DECK_ORDER.filter((id) => out.deck.includes(id))).toEqual(out.deck);
  });

  it('the get_wrapped MCP tool defaults the year from the clock and passes category_id', async () => {
    const db = setup();
    confirmed(db, { start: '2026-05-04T09:00:00Z', end: '2026-05-04T11:00:00Z' });
    const tool = buildTools(db).find((t: any) => t.name === 'get_wrapped')!;
    const out = await tool.handler({});
    expect(out.year).toBe(2026);
    expect(out.totals.work_minutes).toBe(120);
    const prior = await tool.handler({ year: 2025, category_id: 'work' });
    expect(prior.year).toBe(2025);
    expect(prior.category_id).toBe('work');
    expect(prior.deck).toEqual(['intro', 'outro']);
  });
});
