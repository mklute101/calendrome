import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { freshDb } from './helpers/db.js';
import { openDatabase } from '../src/db/connection.js';
import { BASELINE_WEEK, migrate, migrateUnifiedEnvelope } from '../src/db/migrate.js';
import { createProject, getProject, updateProject } from '../src/projects.js';
import { createGoal } from '../src/goals.js';
import { createHabit, generateHabitInstances } from '../src/habits.js';
import { insertTimeEntry } from '../src/time-entry.js';
import { assignHours, getEnvelopes, type EnvelopeRow } from '../src/assignments.js';
import { computeWeekSupply } from '../src/supply.js';
import { placeEnvelopeBlock } from '../src/placement.js';
import { listTargetHistory, standingTargetAt } from '../src/standing-assignments.js';
import { createAvailabilityOverride } from '../src/availability.js';
import { proposeWeekLayout } from '../src/layout.js';
import { buildTools } from '../src/mcp/tools/index.js';
import { buildWeekPayload } from '../src/gui/week-data.js';
import { placementLabel } from '../src/gui/app/lib/weekdays.js';
import {
  applyWeekMode,
  getKeptWeeks,
  getModeFactors,
  getWeekSummary,
  lockWeekIntent,
  setModeFactors,
  setStandingTarget,
  snoozeEnvelope,
  unsnoozeEnvelope,
} from '../src/week-plan.js';

// 2026-07-13 is a Monday. The clock sits on that Monday morning.
const WEEK = '2026-07-13';
const NEXT = '2026-07-20';

beforeEach(() => {
  process.env.CALENDROME_NOW = '2026-07-13T08:00:00Z';
});
afterEach(() => {
  delete process.env.CALENDROME_NOW;
});

function setup() {
  const db = freshDb();
  createProject(db, { id: 'acme', name: 'Acme Corp', prefix: 'ACME', weekly_budget_minutes: 600, billable: true });
  createProject(db, {
    id: 'fit',
    name: 'Fitness',
    prefix: 'FIT',
    weekly_budget_minutes: 480,
    category_id: 'personal',
    target_direction: 'floor',
  });
  const ride = createGoal(db, { project_id: 'fit', title: 'Riding', target_minutes: 180, refill_period: 'week' });
  const gym = createHabit(db, {
    project_id: 'fit',
    title: 'Gym',
    duration_minutes: 60,
    days_of_week: '1,3,5,6',
    start_time: '18:00',
  });
  const lang = createGoal(db, { project_id: 'acme', title: 'Language', target_minutes: 300, refill_period: 'week' });
  return { db, ride, gym, lang };
}

const find = (rows: EnvelopeRow[], type: string, id: string | number) =>
  rows.find((r) => r.envelope_type === type && r.envelope_id === String(id))!;

function confirm(db: ReturnType<typeof freshDb>, input: { project_id: string; goal_id?: number; start: string; minutes: number }) {
  const startMs = Date.parse(input.start);
  return insertTimeEntry(db, {
    project_id: input.project_id,
    goal_id: input.goal_id ?? null,
    start_at: input.start,
    end_at: new Date(startMs + input.minutes * 60_000).toISOString(),
    status: 'CONFIRMED',
    source: 'manual',
  });
}

describe('migrateUnifiedEnvelope', () => {
  it('upgrades an older database additively and is idempotent', () => {
    const db = openDatabase(':memory:');
    migrate(db);
    // Rebuild the pre-migration shape: drop the new columns and tables.
    db.exec('ALTER TABLE projects DROP COLUMN target_direction');
    db.exec('ALTER TABLE projects DROP COLUMN billable');
    db.exec('ALTER TABLE assignments DROP COLUMN origin');
    db.exec('DELETE FROM target_history');
    db.prepare(
      `INSERT INTO projects (id, name, prefix, harvest_project_id, category_id) VALUES
        ('a', 'A', 'A', 7, 'work'), ('b', 'B', 'B', NULL, 'work')`,
    ).run();
    db.prepare(
      `INSERT INTO assignments (envelope_type, envelope_id, week_start, minutes) VALUES
        ('project', 'a', 'standing', 600), ('project', 'a', '2026-07-13', 300)`,
    ).run();

    migrateUnifiedEnvelope(db);
    migrateUnifiedEnvelope(db);

    expect(getProject(db, 'a')).toMatchObject({ billable: 1, target_direction: 'ceiling', weekly_budget_minutes: 600 });
    expect(getProject(db, 'b')).toMatchObject({ billable: 0, target_direction: 'ceiling' });
    const origins = db.prepare('SELECT DISTINCT origin FROM assignments').all();
    expect(origins).toEqual([{ origin: 'manual' }]);
    const history = listTargetHistory(db);
    expect(history).toHaveLength(1);
    expect(history[0]).toMatchObject({ envelope_id: 'a', minutes: 600, effective_week: BASELINE_WEEK });

    // A manual billable = 0 survives the next boot.
    updateProject(db, 'a', { billable: false });
    migrate(db);
    expect(getProject(db, 'a')?.billable).toBe(0);
  });
});

describe('the week assignment is the ask (#188 a)', () => {
  it('a funded goal asks what was assigned, not the derived ask', () => {
    const { db, lang } = setup();
    assignHours(db, { envelope_type: 'goal', envelope_id: String(lang.id), week_start: WEEK, minutes: 120 });
    confirm(db, { project_id: 'acme', goal_id: lang.id, start: '2026-07-14T15:00:00Z', minutes: 60 });
    const row = find(getEnvelopes(db, WEEK), 'goal', lang.id);
    expect(row.assigned).toBe(120);
    expect(row.needed_minutes).toBe(60);
    expect(row.status_line).toBe('1h more needed this week');
    expect(row.assignment_origin).toBe('manual');
    expect(row.standing_minutes).toBe(300);
    // The next week has no row: the derived ask is back.
    expect(find(getEnvelopes(db, NEXT), 'goal', lang.id).needed_minutes).toBe(300);
  });

  it('a snoozed habit asks nothing and its meter target is zero', () => {
    const { db, gym } = setup();
    snoozeEnvelope(db, { envelope_type: 'habit', envelope_id: String(gym.id), week_start: WEEK });
    const row = find(getEnvelopes(db, WEEK), 'habit', gym.id);
    expect(row.funding).toBe('snoozed');
    expect(row.needed_minutes).toBe(0);
    expect(row.week_score?.target).toBe(0);
    expect(row.assignment_origin).toBe('snooze');
  });
});

describe('floor projects are umbrellas', () => {
  it('roll up activity time and nag up, not down', () => {
    const { db, ride } = setup();
    confirm(db, { project_id: 'fit', goal_id: ride.id, start: '2026-07-14T23:00:00Z', minutes: 120 });
    confirm(db, { project_id: 'fit', start: '2026-07-15T23:00:00Z', minutes: 60 });
    const rows = getEnvelopes(db, WEEK);
    const fit = find(rows, 'project', 'fit');
    expect(fit.direction).toBe('floor');
    expect(fit.activity.confirmed_minutes).toBe(180);
    expect(fit.funding).toBe('underfunded');
    expect(fit.needed_minutes).toBe(300);
    expect(find(rows, 'goal', ride.id).umbrella_id).toBe('fit');
    expect(find(rows, 'project', 'acme')).toMatchObject({ direction: 'ceiling', billable: true });
  });

  it('supply counts an umbrella and its activities once', () => {
    const { db } = setup();
    // acme 600 + language 300 + umbrella max(480, riding 180 + gym 240) = 1380
    expect(computeWeekSupply(db, WEEK).assigned_minutes).toBe(1380);
  });

  it('snoozing an activity leaves the umbrella total; snoozing the umbrella cascades', () => {
    const { db, ride, gym } = setup();
    snoozeEnvelope(db, { envelope_type: 'goal', envelope_id: String(ride.id), week_start: WEEK });
    expect(find(getEnvelopes(db, WEEK), 'project', 'fit').assigned).toBe(480);

    const result = snoozeEnvelope(db, { envelope_type: 'project', envelope_id: 'fit', week_start: WEEK });
    expect(result.cascades_to.map((c) => c.title).sort()).toEqual(['Gym', 'Riding']);
    const rows = getEnvelopes(db, WEEK);
    expect(find(rows, 'habit', gym.id).funding).toBe('snoozed');
    expect(find(rows, 'habit', gym.id).status_line).toBe('Snoozed this week (umbrella)');
    // Gone by the next week without anyone undoing it.
    expect(find(getEnvelopes(db, NEXT), 'project', 'fit').funding).toBe('underfunded');
  });

  it('unsnooze restores the standing target and refuses a funded row', () => {
    const { db, ride } = setup();
    const key = { envelope_type: 'goal' as const, envelope_id: String(ride.id), week_start: WEEK };
    snoozeEnvelope(db, key);
    expect(unsnoozeEnvelope(db, key).cleared).toBe(true);
    expect(find(getEnvelopes(db, WEEK), 'goal', ride.id).needed_minutes).toBe(180);
    assignHours(db, { ...key, minutes: 60 });
    expect(() => unsnoozeEnvelope(db, key)).toThrow(/not snoozed/);
  });
});

describe('placeEnvelopeBlock', () => {
  it('places a task-less project block that counts as scheduled', () => {
    const { db } = setup();
    const { entry } = placeEnvelopeBlock(db, {
      envelope_type: 'project',
      envelope_id: 'acme',
      start: '2026-07-17T14:00:00Z',
      duration_minutes: 180,
    });
    expect(entry).toMatchObject({ project_id: 'acme', task_id: null, goal_id: null, status: 'UNCONFIRMED', source: 'placement', notes: 'Acme Corp' });
    expect(find(getEnvelopes(db, WEEK), 'project', 'acme').activity.scheduled_minutes).toBe(180);
  });

  it('delegates goals and refuses habits', () => {
    const { db, ride, gym } = setup();
    const { entry } = placeEnvelopeBlock(db, { envelope_type: 'goal', envelope_id: String(ride.id), start: '2026-07-18T15:00:00Z', end: '2026-07-18T16:00:00Z' });
    expect(entry.goal_id).toBe(ride.id);
    expect(() => placeEnvelopeBlock(db, { envelope_type: 'habit', envelope_id: String(gym.id), start: '2026-07-18T15:00:00Z', duration_minutes: 30 })).toThrow(/place_habit_instance/);
    expect(() => placeEnvelopeBlock(db, { envelope_type: 'project', envelope_id: 'nope', start: '2026-07-18T15:00:00Z', duration_minutes: 30 })).toThrow(/not found/);
  });
});

describe('week modes', () => {
  it('light scales floors, reports ceilings, rounds habits to whole sessions', () => {
    const { db, ride, gym, lang } = setup();
    const result = applyWeekMode(db, { week_start: WEEK, mode: 'light' });
    expect(result.factor).toBe(0.5);
    const rows = getEnvelopes(db, WEEK);
    expect(find(rows, 'project', 'fit').assigned).toBe(240);
    expect(find(rows, 'goal', ride.id).assigned).toBe(90);
    expect(find(rows, 'goal', lang.id).assigned).toBe(150);
    expect(find(rows, 'habit', gym.id).assigned).toBe(120);
    expect(find(rows, 'habit', gym.id).week_score?.target).toBe(2);
    // The ceiling is untouched and reported.
    expect(find(rows, 'project', 'acme').assigned).toBe(600);
    expect(result.needs_confirmation).toEqual([
      expect.objectContaining({ envelope_id: 'acme', standing_minutes: 600, minutes: 300, billable: true }),
    ]);
    expect(find(rows, 'goal', ride.id).assignment_origin).toBe('mode');
    // Only this week.
    expect(find(getEnvelopes(db, NEXT), 'project', 'fit').assigned).toBe(480);
  });

  it('scales a ceiling only when confirmed', () => {
    const { db } = setup();
    applyWeekMode(db, { week_start: WEEK, mode: 'light', confirm_ceilings: ['acme'] });
    expect(find(getEnvelopes(db, WEEK), 'project', 'acme').assigned).toBe(300);
  });

  it('keeps hand-set rows and snoozes; a later mode rewrites only mode rows', () => {
    const { db, ride, lang } = setup();
    assignHours(db, { envelope_type: 'goal', envelope_id: String(lang.id), week_start: WEEK, minutes: 45 });
    snoozeEnvelope(db, { envelope_type: 'goal', envelope_id: String(ride.id), week_start: WEEK });
    const light = applyWeekMode(db, { week_start: WEEK, mode: 'light' });
    expect(light.kept_manual.map((k) => k.title)).toEqual(['Language']);
    expect(light.kept_snoozed.map((k) => k.title)).toEqual(['Riding']);

    const ambitious = applyWeekMode(db, { week_start: WEEK, mode: 'ambitious' });
    let rows = getEnvelopes(db, WEEK);
    expect(find(rows, 'project', 'fit').assigned).toBe(600);
    expect(find(rows, 'goal', lang.id).assigned).toBe(45);
    expect(find(rows, 'goal', ride.id).funding).toBe('snoozed');
    expect(ambitious.kept_manual).toHaveLength(1);

    const normal = applyWeekMode(db, { week_start: WEEK, mode: 'normal' });
    rows = getEnvelopes(db, WEEK);
    expect(find(rows, 'project', 'fit')).toMatchObject({ assigned: 480, assignment_origin: null });
    expect(normal.restored.map((r) => r.title).sort()).toEqual(['Fitness', 'Gym']);

    applyWeekMode(db, { week_start: WEEK, mode: 'light', override_manual: true });
    expect(find(getEnvelopes(db, WEEK), 'goal', lang.id).assigned).toBe(150);
  });

  it('names planned habit sessions beyond the target and skips them on request', () => {
    const { db, gym } = setup();
    generateHabitInstances(db, gym.id, '2026-07-13', '2026-07-19');
    const dry = applyWeekMode(db, { week_start: WEEK, mode: 'light' });
    expect(dry.surplus_instances).toHaveLength(2);
    expect(dry.surplus_instances.every((s) => !s.skipped)).toBe(true);
    const wet = applyWeekMode(db, { week_start: WEEK, mode: 'light', skip_surplus: true });
    expect(wet.surplus_instances.filter((s) => s.skipped)).toHaveLength(2);
    const planned = db.prepare("SELECT COUNT(*) AS n FROM habit_instances WHERE habit_id = ? AND status = 'PLANNED'").get(gym.id) as { n: number };
    expect(planned.n).toBe(2);
  });

  it('factors are configurable and validated', () => {
    const { db } = setup();
    setModeFactors(db, { light: 0.25 });
    expect(getModeFactors(db)).toMatchObject({ light: 0.25, ambitious: 1.25 });
    applyWeekMode(db, { week_start: WEEK, mode: 'light' });
    expect(find(getEnvelopes(db, WEEK), 'project', 'fit').assigned).toBe(120);
    expect(() => setModeFactors(db, { light: -1 })).toThrow(/between 0 and 3/);
    expect(() => applyWeekMode(db, { week_start: WEEK, mode: 'huge' as never })).toThrow(/mode must be/);
    expect(() => applyWeekMode(db, { week_start: '2026-07-14', mode: 'light' })).toThrow();
  });
});

describe('standing targets', () => {
  it('records dated changes and answers which target was in force', () => {
    const { db } = setup();
    setStandingTarget(db, { envelope_type: 'project', envelope_id: 'fit', minutes: 300, note: 'no bike' });
    expect(getProject(db, 'fit')?.weekly_budget_minutes).toBe(300);
    expect(standingTargetAt(db, 'project', 'fit', '2026-07-06')).toBeUndefined();
    expect(standingTargetAt(db, 'project', 'fit', WEEK)).toBe(300);
    process.env.CALENDROME_NOW = '2026-08-12T08:00:00Z';
    const back = setStandingTarget(db, { envelope_type: 'project', envelope_id: 'fit', minutes: 480 });
    expect(back).toMatchObject({ previous_minutes: 300, minutes: 480, effective_week: '2026-08-10' });
    expect(standingTargetAt(db, 'project', 'fit', '2026-08-03')).toBe(300);
    expect(standingTargetAt(db, 'project', 'fit', '2026-08-10')).toBe(480);
    expect(listTargetHistory(db, { envelope_type: 'project', envelope_id: 'fit' }).map((h) => h.minutes)).toEqual([480, 300, 480]);
  });

  it('handles goals and habits; refuses paced goals', () => {
    const { db, ride, gym } = setup();
    setStandingTarget(db, { envelope_type: 'goal', envelope_id: String(ride.id), minutes: 120 });
    setStandingTarget(db, { envelope_type: 'habit', envelope_id: String(gym.id), minutes: 120 });
    const rows = getEnvelopes(db, WEEK);
    expect(find(rows, 'goal', ride.id).needed_minutes).toBe(120);
    expect(find(rows, 'habit', gym.id)).toMatchObject({ assigned: 120, needed_minutes: 120 });
    expect(find(rows, 'habit', gym.id).week_score?.target).toBe(2);
    setStandingTarget(db, { envelope_type: 'habit', envelope_id: String(gym.id), minutes: null });
    expect(find(getEnvelopes(db, WEEK), 'habit', gym.id).assigned).toBe(240);

    const paced = createGoal(db, { project_id: 'acme', title: 'Cert', target_minutes: 600, due: '2026-09-01' });
    expect(() => setStandingTarget(db, { envelope_type: 'goal', envelope_id: String(paced.id), minutes: 60 })).toThrow(/update_goal/);
    expect(() => setStandingTarget(db, { envelope_type: 'goal', envelope_id: String(ride.id), minutes: null })).toThrow(/deactivate/);
  });
});

describe('kept week', () => {
  it('locks the intent and judges floors and ceilings differently', () => {
    const { db, ride, gym, lang } = setup();
    applyWeekMode(db, { week_start: WEEK, mode: 'light' });
    snoozeEnvelope(db, { envelope_type: 'habit', envelope_id: String(gym.id), week_start: WEEK });
    const lock = lockWeekIntent(db, WEEK);
    expect(lock.already_locked).toBe(false);
    expect(lock.intents).toHaveLength(5);
    expect(lockWeekIntent(db, WEEK).already_locked).toBe(true);

    confirm(db, { project_id: 'fit', goal_id: ride.id, start: '2026-07-14T23:00:00Z', minutes: 90 });
    confirm(db, { project_id: 'fit', start: '2026-07-15T23:00:00Z', minutes: 150 });
    confirm(db, { project_id: 'acme', start: '2026-07-15T14:00:00Z', minutes: 660 });
    confirm(db, { project_id: 'acme', goal_id: lang.id, start: '2026-07-16T14:00:00Z', minutes: 60 });

    process.env.CALENDROME_NOW = '2026-07-21T08:00:00Z';
    const summary = getWeekSummary(db, WEEK);
    const of = (title: string) => summary.envelopes.find((e) => e.title === title)!;
    expect(of('Fitness')).toMatchObject({ status: 'kept', intended_minutes: 240, did_minutes: 240 });
    expect(of('Riding').line).toBe('Set out to do 1.5h, did 1.5h. Kept.');
    expect(of('Gym').status).toBe('snoozed');
    expect(of('Acme Corp')).toMatchObject({ status: 'over', line: 'Set a limit of 10h, did 11h. 1h over.' });
    expect(of('Language')).toMatchObject({ status: 'missed', line: 'Set out to do 2.5h, did 1h. 1.5h short.' });
    expect(summary).toMatchObject({ mode: 'light', locked: true, kept: false, counted: 4, kept_count: 2, in_progress: false });
    expect(summary.line).toBe('Week not kept on a light week: 2 of 4.');
  });

  it('a mode change after the lock re-locks and keeps the original intent', () => {
    const { db } = setup();
    lockWeekIntent(db, WEEK);
    const result = applyWeekMode(db, { week_start: WEEK, mode: 'light' });
    expect(result.relocked).toBe(true);
    const summary = getWeekSummary(db, WEEK);
    const fit = summary.envelopes.find((e) => e.title === 'Fitness')!;
    expect(fit).toMatchObject({ original_minutes: 480, intended_minutes: 240 });
    expect(summary.revisions).toBe(1);
    expect(summary.in_progress).toBe(true);
    expect(summary.line).toMatch(/kept so far on a light week\. The plan changed 1 time/);
  });

  it('judges an unlocked past week against the target in force then', () => {
    const { db } = setup();
    confirm(db, { project_id: 'fit', start: '2026-07-15T23:00:00Z', minutes: 300 });
    process.env.CALENDROME_NOW = '2026-07-27T08:00:00Z';
    // Raised two weeks later; the earlier week still owes the old 8h.
    setStandingTarget(db, { envelope_type: 'project', envelope_id: 'fit', minutes: 900 });
    const summary = getWeekSummary(db, WEEK);
    expect(summary.locked).toBe(false);
    expect(summary.envelopes.find((e) => e.title === 'Fitness')).toMatchObject({ intended_minutes: 480, status: 'missed' });
  });

  it('history counts kept weeks and the modes chosen', () => {
    // The clock walks forward: a mode and a lock belong to the week they are made in.
    process.env.CALENDROME_NOW = '2026-06-29T08:00:00Z';
    const db = freshDb();
    createProject(db, { id: 'fit', name: 'Fitness', prefix: 'FIT', weekly_budget_minutes: 120, target_direction: 'floor', category_id: 'personal' });
    confirm(db, { project_id: 'fit', start: '2026-07-01T23:00:00Z', minutes: 120 }); // week of 06-29: kept
    process.env.CALENDROME_NOW = '2026-07-06T08:00:00Z';
    applyWeekMode(db, { week_start: '2026-07-06', mode: 'light' });
    lockWeekIntent(db, '2026-07-06');
    confirm(db, { project_id: 'fit', start: '2026-07-08T23:00:00Z', minutes: 60 }); //  week of 07-06: light, kept
    process.env.CALENDROME_NOW = '2026-07-21T08:00:00Z'; // week of 07-13: nothing done
    const history = getKeptWeeks(db, { weeks: 3 });
    expect(history.weeks.map((w) => [w.week_start, w.kept])).toEqual([
      ['2026-07-13', false],
      ['2026-07-06', true],
      ['2026-06-29', true],
    ]);
    expect(history).toMatchObject({ total: 3, kept: 2 });
    expect(history.by_mode.light).toEqual({ total: 1, kept: 1 });
    expect(history.line).toBe('Kept 2 of the last 3 weeks; by choice: 1 light.');
    expect(() => getKeptWeeks(db, { weeks: 0 })).toThrow();
  });
});

describe('proposeWeekLayout', () => {
  function layoutDb() {
    const db = freshDb();
    createProject(db, { id: 'acme', name: 'Acme Corp', prefix: 'ACME', weekly_budget_minutes: 360 });
    createProject(db, { id: 'glbx', name: 'Globex', prefix: 'GLBX', weekly_budget_minutes: 120 });
    createProject(db, { id: 'free', name: 'Uncapped', prefix: 'FREE' });
    return db;
  }

  it('proposes blocks inside the window, spread across days, without writing', () => {
    const db = layoutDb();
    const proposal = proposeWeekLayout(db, WEEK, { from: '2026-07-13T00:00:00Z' });
    expect(proposal.applied).toBe(false);
    expect(proposal.proposed_minutes).toBe(480);
    expect(proposal.unplaced).toEqual([]);
    const acme = proposal.blocks.filter((b) => b.envelope_id === 'acme');
    expect(acme.map((b) => [b.local_day, b.local_start, b.local_end])).toEqual([
      ['2026-07-13', '09:00', '11:00'],
      ['2026-07-14', '09:00', '11:00'],
      ['2026-07-15', '09:00', '11:00'],
    ]);
    expect(proposal.blocks.find((b) => b.envelope_id === 'glbx')).toMatchObject({ local_day: '2026-07-13', local_start: '11:00', minutes: 120 });
    expect(proposal.blocks.some((b) => b.envelope_id === 'free')).toBe(false);
    expect((db.prepare('SELECT COUNT(*) AS n FROM time_entry').get() as { n: number }).n).toBe(0);
    // Deterministic.
    expect(proposeWeekLayout(db, WEEK, { from: '2026-07-13T00:00:00Z' })).toEqual(proposal);
  });

  it('works around meetings and blocked time and starts from now', () => {
    const db = layoutDb();
    insertTimeEntry(db, { start_at: '2026-07-13T09:00:00Z', end_at: '2026-07-13T10:30:00Z', status: 'UNCONFIRMED', source: 'gcal-sync', external_id: 'm1', is_meeting: true });
    createAvailabilityOverride(db, { start: '2026-07-14T00:00:00Z', end: '2026-07-15T00:00:00Z', available: 0, category_id: null, reason: 'off' });
    const proposal = proposeWeekLayout(db, WEEK, { only: ['project:acme'] });
    expect(proposal.blocks.map((b) => [b.local_day, b.local_start])).toEqual([
      ['2026-07-13', '10:30'],
      ['2026-07-15', '09:00'],
      ['2026-07-16', '09:00'],
    ]);
  });

  it('counts what is already scheduled and applies on request', () => {
    const db = layoutDb();
    placeEnvelopeBlock(db, { envelope_type: 'project', envelope_id: 'acme', start: '2026-07-13T09:00:00Z', duration_minutes: 240 });
    const proposal = proposeWeekLayout(db, WEEK, { apply: true, only: ['project:acme'] });
    expect(proposal.proposed_minutes).toBe(120);
    expect(proposal.blocks[0].time_entry_id).toBeTypeOf('number');
    expect(find(getEnvelopes(db, WEEK), 'project', 'acme').activity.scheduled_minutes).toBe(360);
    expect(proposeWeekLayout(db, WEEK, { only: ['project:acme'] }).blocks).toEqual([]);
  });

  it('reports need that does not fit and respects a goal minimum chunk', () => {
    const db = freshDb();
    createProject(db, { id: 'big', name: 'Big', prefix: 'BIG', weekly_budget_minutes: 3000 });
    const goal = createGoal(db, { project_id: 'big', title: 'Deep', target_minutes: 180, refill_period: 'week', min_chunk_minutes: 90 });
    const proposal = proposeWeekLayout(db, WEEK, { from: '2026-07-13T00:00:00Z' });
    expect(proposal.proposed_minutes).toBe(2400); // the whole 40h window
    expect(proposal.unplaced.reduce((s, u) => s + u.minutes, 0)).toBe(3180 - 2400);
    expect(proposal.blocks.filter((b) => b.envelope_id === String(goal.id)).every((b) => b.minutes >= 90)).toBe(true);
    expect(() => proposeWeekLayout(db, WEEK, { min_block_minutes: 5 })).toThrow();
  });
});

describe('MCP tools and week view', () => {
  const tool = (db: ReturnType<typeof freshDb>, name: string) => {
    const found = buildTools(db).find((t) => t.name === name);
    if (!found) throw new Error(`tool ${name} not found`);
    return found;
  };

  it('one sentence each: go light, snooze, lock, summarise', async () => {
    const { db, gym } = setup();
    const mode = await tool(db, 'set_week_mode').handler({ mode: 'light', factors: { light: 0.5 } });
    expect(mode.week_start).toBe(WEEK); // defaults to the current week
    expect(mode.needs_confirmation).toHaveLength(1);
    await tool(db, 'snooze_envelope').handler({ envelope_type: 'habit', envelope_id: String(gym.id) });
    const lock = await tool(db, 'lock_week_intent').handler({});
    expect(lock.plan.mode).toBe('light');
    const { summary, plan } = await tool(db, 'get_week_summary').handler({});
    expect(plan.locked_at).toBeTruthy();
    expect(summary.envelopes.find((e: { title: string }) => e.title === 'Gym').status).toBe('snoozed');
    await tool(db, 'unsnooze_envelope').handler({ envelope_type: 'habit', envelope_id: String(gym.id) });
    const target = await tool(db, 'set_standing_target').handler({ envelope_type: 'project', envelope_id: 'fit', minutes: 300 });
    expect(target.previous_minutes).toBe(480);
    const { history } = await tool(db, 'list_target_history').handler({ envelope_id: 'fit' });
    expect(history.map((h: { minutes: number }) => h.minutes)).toEqual([480, 300]);
    expect((await tool(db, 'get_kept_weeks').handler({ weeks: 2 })).weeks).toHaveLength(2);
    const created = await tool(db, 'create_project').handler({ id: 'lang', name: 'Languages', prefix: 'LANG', target_direction: 'floor' });
    expect(created.project.target_direction).toBe('floor');
    await expect(tool(db, 'update_project').handler({ id: 'lang', target_direction: 'sideways' })).rejects.toThrow(/target_direction/);
  });

  it('a placed project block is proposed, placed and named in the week view', async () => {
    const { db } = setup();
    const proposal = await tool(db, 'propose_week_layout').handler({ only: ['project:acme'], max_block_minutes: 180 });
    expect(proposal.proposed_minutes).toBe(600);
    const { entry } = await tool(db, 'place_block').handler({
      envelope_type: 'project',
      envelope_id: 'acme',
      start: '2026-07-17T14:00:00Z',
      duration_minutes: 120,
    });
    const payload = buildWeekPayload(db, WEEK) as { placements: { time_entry_id: number; task_title: string | null; goal_title: string | null; notes: string | null }[] };
    const placed = payload.placements.find((p) => p.time_entry_id === entry.id)!;
    expect(placementLabel(placed)).toBe('Acme Corp');
  });
});
