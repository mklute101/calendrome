import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import type { Server } from 'node:http';
import { openDatabase } from '../src/db/connection.js';
import { migrate } from '../src/db/migrate.js';
import { createProject } from '../src/projects.js';
import { createGoal } from '../src/goals.js';
import { createHabit } from '../src/habits.js';
import { FakeCalendarClient } from '../src/calendar/index.js';
import { createApp } from '../src/gui/server.js';
import { buildWeekPayload } from '../src/gui/week-data.js';

/**
 * HTTP tests for the unified-envelope GUI routes
 * (docs/unified-envelope.md): the week plan read, the mode switch with
 * its ceiling confirm step, the lock, one-week snooze and task-less
 * blocks. The cores are covered in unified-envelope*.test.ts; this
 * file proves the routes wire bodies, results and refusals.
 */

// 2026-07-13 is a Monday. The clock sits on that Monday morning.
const WEEK = '2026-07-13';
const LAST_WEEK = '2026-07-06';

describe('week plan routes', () => {
  let dir: string;
  let dbPath: string;
  let server: Server;
  let base: string;
  let goalId: number;
  let habitId: number;

  beforeAll(async () => {
    process.env.CALENDROME_NOW = '2026-07-13T08:00:00Z';
    dir = mkdtempSync(join(tmpdir(), 'calendrome-plan-http-'));
    dbPath = join(dir, 'calendrome.db');
    const db = openDatabase(dbPath);
    migrate(db);
    // A billable ceiling, a floor umbrella with one goal and one habit.
    createProject(db, {
      id: 'acme',
      name: 'Acme Corp',
      prefix: 'ACME',
      weekly_budget_minutes: 600,
      billable: true,
    });
    createProject(db, {
      id: 'fit',
      name: 'Fitness',
      prefix: 'FIT',
      weekly_budget_minutes: 480,
      category_id: 'personal',
      target_direction: 'floor',
    });
    goalId = createGoal(db, {
      project_id: 'fit',
      title: 'Riding',
      target_minutes: 180,
      refill_period: 'week',
    }).id;
    habitId = createHabit(db, {
      project_id: 'fit',
      title: 'Gym',
      duration_minutes: 60,
      days_of_week: '1,3,5,6',
      start_time: '18:00',
    }).id;
    db.close();

    const app = createApp(dbPath, new FakeCalendarClient());
    await new Promise<void>((resolve) => {
      server = app.listen(0, '127.0.0.1', () => resolve());
    });
    const addr = server.address();
    if (addr === null || typeof addr === 'string') throw new Error('no port');
    base = `http://127.0.0.1:${addr.port}`;
  });

  beforeEach(() => {
    process.env.CALENDROME_NOW = '2026-07-13T08:00:00Z';
  });
  afterEach(() => {
    delete process.env.CALENDROME_NOW;
  });

  afterAll(async () => {
    await new Promise((resolve) => server.close(resolve));
    rmSync(dir, { recursive: true, force: true });
  });

  const json = (r: Response): Promise<any> => r.json() as Promise<any>;
  const get = (path: string) => fetch(base + path);
  const post = (path: string, body?: unknown, headers: Record<string, string> = {}) =>
    fetch(base + path, {
      method: 'POST',
      headers: { 'content-type': 'application/json', ...headers },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
  const envelope = async (type: string, id: string | number) => {
    const body = await json(await get(`/api/envelopes?week=${WEEK}`));
    return body.envelopes.find(
      (e: any) => e.envelope_type === type && e.envelope_id === String(id),
    );
  };

  it('reads an unplanned week as normal, unlocked and open', async () => {
    const res = await get(`/api/week-plan?week=${WEEK}`);
    expect(res.status).toBe(200);
    const plan = await json(res);
    expect(plan).toMatchObject({
      week: WEEK,
      mode: 'normal',
      factor: 1,
      locked_at: null,
      revisions: 0,
      finished: false,
    });
    expect(plan.factors).toMatchObject({ light: 0.5, perfect: 0.75, normal: 1, ambitious: 1.25 });
    expect(plan.summary.locked).toBe(false);
    expect(typeof plan.summary.line).toBe('string');
  });

  it('requires a Monday week param', async () => {
    expect((await get('/api/week-plan')).status).toBe(400);
    expect((await get('/api/week-plan?week=2026-07-14')).status).toBe(400);
  });

  it('rejects malformed mode bodies with 400 and unknown modes with 409', async () => {
    expect((await post('/api/week-mode', { week: WEEK })).status).toBe(400);
    expect(
      (await post('/api/week-mode', { week: WEEK, mode: 'light', confirm_ceilings: 'acme' })).status,
    ).toBe(400);
    const bad = await post('/api/week-mode', { week: WEEK, mode: 'heroic' });
    expect(bad.status).toBe(409);
    expect((await json(bad)).error).toMatch(/mode must be one of/);
  });

  it('light scales floors and asks before touching a ceiling', async () => {
    const res = await post('/api/week-mode', { week: WEEK, mode: 'light' });
    expect(res.status).toBe(200);
    const body = await json(res);
    expect(body.mode).toBe('light');
    // The billable ceiling is reported, not written.
    expect(body.needs_confirmation).toHaveLength(1);
    expect(body.needs_confirmation[0]).toMatchObject({
      envelope_id: 'acme',
      standing_minutes: 600,
      minutes: 300,
      billable: true,
    });
    expect((await envelope('project', 'acme')).assigned).toBe(600);
    // Floors are scaled.
    expect((await envelope('goal', goalId)).assigned).toBe(90);
    expect((await envelope('project', 'fit')).assigned).toBe(240);

    const plan = await json(await get(`/api/week-plan?week=${WEEK}`));
    expect(plan.mode).toBe('light');
    expect(plan.factor).toBe(0.5);
  });

  it('scales a ceiling only once it is named in confirm_ceilings', async () => {
    const res = await post('/api/week-mode', {
      week: WEEK,
      mode: 'light',
      confirm_ceilings: ['acme'],
    });
    expect(res.status).toBe(200);
    expect((await json(res)).needs_confirmation).toHaveLength(0);
    expect((await envelope('project', 'acme')).assigned).toBe(300);
  });

  it('normal restores every standing target', async () => {
    const res = await post('/api/week-mode', { week: WEEK, mode: 'normal' });
    expect(res.status).toBe(200);
    expect((await envelope('project', 'acme')).assigned).toBe(600);
    expect((await envelope('goal', goalId)).assigned).toBe(180);
    expect((await envelope('project', 'fit')).assigned).toBe(480);
  });

  it('snoozes one activity for the week and brings it back', async () => {
    const ref = { envelope_type: 'goal', envelope_id: goalId, week: WEEK };
    const res = await post('/api/envelope-snooze', ref);
    expect(res.status).toBe(200);
    const row = await envelope('goal', goalId);
    expect(row.funding).toBe('snoozed');
    expect(row.needed_minutes).toBe(0);
    // The umbrella's own total is untouched.
    expect((await envelope('project', 'fit')).assigned).toBe(480);

    const back = await post('/api/envelope-unsnooze', ref);
    expect(back.status).toBe(200);
    expect((await json(back)).cleared).toBe(true);
    expect((await envelope('goal', goalId)).funding).not.toBe('snoozed');
  });

  it('snoozing a floor umbrella cascades to its activities', async () => {
    const ref = { envelope_type: 'project', envelope_id: 'fit', week: WEEK };
    const res = await json(await post('/api/envelope-snooze', ref));
    expect(res.cascades_to.map((c: any) => c.title).sort()).toEqual(['Gym', 'Riding']);
    expect((await post('/api/envelope-unsnooze', ref)).status).toBe(200);
  });

  it('rejects malformed snooze bodies and unknown envelopes', async () => {
    expect((await post('/api/envelope-snooze', { envelope_type: 'goal', week: WEEK })).status).toBe(400);
    expect(
      (await post('/api/envelope-snooze', { envelope_type: 'team', envelope_id: 1, week: WEEK })).status,
    ).toBe(400);
    const missing = await post('/api/envelope-snooze', {
      envelope_type: 'goal',
      envelope_id: 9999,
      week: WEEK,
    });
    expect(missing.status).toBe(404);
  });

  it('places a task-less project block named after the project', async () => {
    const res = await post('/api/blocks', {
      envelope_type: 'project',
      envelope_id: 'acme',
      start: '2026-07-14T14:00:00Z',
      duration_minutes: 90,
    });
    expect(res.status).toBe(200);
    const { entry } = await json(res);
    expect(entry).toMatchObject({
      project_id: 'acme',
      task_id: null,
      goal_id: null,
      status: 'UNCONFIRMED',
      source: 'placement',
      notes: 'Acme Corp',
      end_at: '2026-07-14T15:30:00Z',
    });

    // It reaches the week payload as a placement the grid can label.
    const db = openDatabase(dbPath);
    try {
      const placed = buildWeekPayload(db, WEEK).placements.find(
        (p: any) => p.time_entry_id === entry.id,
      );
      expect(placed).toMatchObject({ project_id: 'acme', task_title: null, notes: 'Acme Corp' });
    } finally {
      db.close();
    }
  });

  it('places a goal block through the same route and refuses a habit', async () => {
    const goal = await post('/api/blocks', {
      envelope_type: 'goal',
      envelope_id: goalId,
      start: '2026-07-15T23:00:00Z',
      duration_minutes: 60,
    });
    expect(goal.status).toBe(200);
    expect((await json(goal)).entry).toMatchObject({ goal_id: goalId, notes: 'Riding' });

    const habit = await post('/api/blocks', {
      envelope_type: 'habit',
      envelope_id: habitId,
      start: '2026-07-15T23:00:00Z',
      duration_minutes: 60,
    });
    expect(habit.status).toBe(409);
    expect((await json(habit)).error).toMatch(/place_habit_instance/);
  });

  it('rejects malformed block bodies with 400 and a missing project with 404', async () => {
    expect(
      (await post('/api/blocks', { envelope_type: 'project', envelope_id: 'acme', start: '2026-07-14T14:00:00Z' }))
        .status,
    ).toBe(400);
    const missing = await post('/api/blocks', {
      envelope_type: 'project',
      envelope_id: 'nope',
      start: '2026-07-14T14:00:00Z',
      duration_minutes: 30,
    });
    expect(missing.status).toBe(404);
  });

  it('locks the week once; a second lock changes nothing', async () => {
    expect((await post('/api/week-lock', {})).status).toBe(400);
    const first = await json(await post('/api/week-lock', { week: WEEK }));
    expect(first.already_locked).toBe(false);
    expect(first.plan.locked_at).toBeTruthy();
    const again = await json(await post('/api/week-lock', { week: WEEK }));
    expect(again.already_locked).toBe(true);
    expect(again.plan.locked_at).toBe(first.plan.locked_at);

    const plan = await json(await get(`/api/week-plan?week=${WEEK}`));
    expect(plan.locked_at).toBe(first.plan.locked_at);
    expect(plan.summary.locked).toBe(true);
    // Per-envelope lines read "set out to do X, did Y".
    const riding = plan.summary.envelopes.find((e: any) => e.title === 'Riding');
    expect(riding.line).toMatch(/^Set out to do 3h, did 0h\./);
  });

  it('refuses mode, lock and snooze on a finished week with the reason', async () => {
    const plan = await json(await get(`/api/week-plan?week=${LAST_WEEK}`));
    expect(plan.finished).toBe(true);

    const mode = await post('/api/week-mode', { week: LAST_WEEK, mode: 'light' });
    expect(mode.status).toBe(409);
    expect((await json(mode)).error).toMatch(/week of 2026-07-06 is over/);

    const lock = await post('/api/week-lock', { week: LAST_WEEK });
    expect(lock.status).toBe(409);

    const snooze = await post('/api/envelope-snooze', {
      envelope_type: 'goal',
      envelope_id: goalId,
      week: LAST_WEEK,
    });
    expect(snooze.status).toBe(409);
    expect((await json(snooze)).error).toMatch(/is over/);
  });

  it('applies the Origin guard to the new write routes', async () => {
    const evil = await post(
      '/api/week-mode',
      { week: WEEK, mode: 'light' },
      { origin: 'https://evil.example.com' },
    );
    expect(evil.status).toBe(403);
  });
});
