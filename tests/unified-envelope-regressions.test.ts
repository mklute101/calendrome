/**
 * Regression tests for the unified-envelope second pass: one test (or
 * group) per defect found in review, plus week-boundary and daylight
 * saving coverage with categories on America/Chicago.
 */
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { freshDb } from './helpers/db.js';
import { openDatabase } from '../src/db/connection.js';
import { BASELINE_WEEK, migrate } from '../src/db/migrate.js';
import { updateCategory } from '../src/categories.js';
import { createProject, getProject, updateProject } from '../src/projects.js';
import { createGoal, updateGoal } from '../src/goals.js';
import { createHabit, generateHabitInstances, moveHabitInstance } from '../src/habits.js';
import { insertTimeEntry } from '../src/time-entry.js';
import { assignHours, getEnvelopes, type EnvelopeRow } from '../src/assignments.js';
import { listTargetHistory } from '../src/standing-assignments.js';
import { createAvailabilityOverride } from '../src/availability.js';
import { proposeWeekLayout } from '../src/layout.js';
import { buildTools } from '../src/mcp/tools/index.js';
import {
  applyWeekMode,
  getKeptWeeks,
  getModeFactors,
  getWeekSummary,
  lockWeekIntent,
  setStandingTarget,
  snoozeEnvelope,
  unsnoozeEnvelope,
} from '../src/week-plan.js';

type Db = ReturnType<typeof freshDb>;

// 2026-07-13 is a Monday.
const WEEK = '2026-07-13';
const NEXT = '2026-07-20';

const clock = (iso: string) => {
  process.env.CALENDROME_NOW = iso;
};

beforeEach(() => clock('2026-07-13T08:00:00Z'));
afterEach(() => {
  delete process.env.CALENDROME_NOW;
});

const find = (rows: EnvelopeRow[], type: string, id: string | number) =>
  rows.find((r) => r.envelope_type === type && r.envelope_id === String(id))!;

function confirm(db: Db, input: { project_id: string; goal_id?: number; start: string; minutes: number }) {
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

const summaryOf = (db: Db, week: string, title: string) =>
  getWeekSummary(db, week).envelopes.find((e) => e.title === title);

const weekRow = (db: Db, type: string, id: string | number, week: string) =>
  db
    .prepare(
      'SELECT minutes, origin, prior_minutes, prior_origin FROM assignments WHERE envelope_type = ? AND envelope_id = ? AND week_start = ?',
    )
    .get(type, String(id), week) as
    | { minutes: number | null; origin: string; prior_minutes: number | null; prior_origin: string | null }
    | undefined;

const tool = (db: Db, name: string) => {
  const found = buildTools(db).find((t) => t.name === name);
  if (!found) throw new Error(`tool ${name} not found`);
  return found;
};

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

// ---------------------------------------------------------------------------
// 1. Kept-week history for weeks that were never locked.
// ---------------------------------------------------------------------------

describe('defect 1: unlocked past weeks are judged against the target in force then', () => {
  it('a goal target lowered later does not rewrite last week', () => {
    const { db, ride } = setup();
    confirm(db, { project_id: 'fit', goal_id: ride.id, start: '2026-07-14T23:00:00Z', minutes: 120 });
    clock('2026-07-20T08:00:00Z');
    expect(summaryOf(db, WEEK, 'Riding')).toMatchObject({ intended_minutes: 180, status: 'missed' });
    setStandingTarget(db, { envelope_type: 'goal', envelope_id: String(ride.id), minutes: 60 });
    expect(summaryOf(db, WEEK, 'Riding')).toMatchObject({ intended_minutes: 180, status: 'missed' });
    expect(summaryOf(db, NEXT, 'Riding')).toMatchObject({ intended_minutes: 60 });
    // The prior value was written as the baseline, once.
    expect(
      listTargetHistory(db, { envelope_type: 'goal', envelope_id: String(ride.id) }).map((h) => [h.minutes, h.effective_week]),
    ).toEqual([
      [180, BASELINE_WEEK],
      [60, NEXT],
    ]);
  });

  it('update_goal records history too', () => {
    const { db, ride } = setup();
    clock('2026-07-20T08:00:00Z');
    updateGoal(db, ride.id, { target_minutes: 60 });
    updateGoal(db, ride.id, { title: 'Riding' }); // no target change: no row
    expect(listTargetHistory(db, { envelope_type: 'goal', envelope_id: String(ride.id) }).map((h) => h.minutes)).toEqual([180, 60]);
    expect(summaryOf(db, WEEK, 'Riding')?.intended_minutes).toBe(180);
  });

  it('an uncapped project capped later had no limit last week', () => {
    const db = freshDb();
    createProject(db, { id: 'open', name: 'Open', prefix: 'OPEN' });
    confirm(db, { project_id: 'open', start: '2026-07-14T14:00:00Z', minutes: 180 });
    clock('2026-07-20T08:00:00Z');
    setStandingTarget(db, { envelope_type: 'project', envelope_id: 'open', minutes: 60 });
    expect(summaryOf(db, WEEK, 'Open')).toMatchObject({ status: 'no_target', intended_minutes: null });
    expect(summaryOf(db, NEXT, 'Open')).toMatchObject({ intended_minutes: 60 });
    // The same change through update_project.
    createProject(db, { id: 'open2', name: 'Open Two', prefix: 'OPN2' });
    updateProject(db, 'open2', { weekly_budget_minutes: 90 });
    expect(listTargetHistory(db, { envelope_id: 'open2' }).map((h) => h.minutes)).toEqual([null, 90]);
  });

  it('weeks before an envelope existed are not judged', () => {
    const db = freshDb();
    createProject(db, { id: 'acme', name: 'Acme Corp', prefix: 'ACME' });
    createGoal(db, { project_id: 'acme', title: 'Language', target_minutes: 180, refill_period: 'week' });
    const history = getKeptWeeks(db, { weeks: 4 });
    expect(history.total).toBe(0);
    expect(history.line).toBe('No weeks with a target in this range.');
    expect(getWeekSummary(db, '2026-07-06').envelopes).toEqual([]);
    // From the week it was created in, it counts.
    clock('2026-07-20T08:00:00Z');
    expect(getKeptWeeks(db, { weeks: 4 })).toMatchObject({ total: 1, kept: 0 });
  });

  it('a week whose target was never recorded reports no recorded intent', () => {
    const db = freshDb();
    createProject(db, { id: 'old', name: 'Old', prefix: 'OLD' });
    confirm(db, { project_id: 'old', start: '2026-07-14T14:00:00Z', minutes: 60 });
    clock('2026-07-27T08:00:00Z');
    // History that starts later with no baseline (written by an earlier build).
    db.prepare(
      `INSERT INTO target_history (envelope_type, envelope_id, minutes, effective_week, note, created_at)
       VALUES ('project', 'old', 120, ?, NULL, '2026-07-20T08:00:00Z')`,
    ).run(NEXT);
    db.prepare(
      `INSERT INTO assignments (envelope_type, envelope_id, week_start, minutes) VALUES ('project', 'old', 'standing', 120)`,
    ).run();
    const summary = getWeekSummary(db, WEEK);
    expect(summary.envelopes[0]).toMatchObject({ status: 'no_record', line: 'No recorded intent for this week; did 1h.' });
    expect(summary.kept).toBeNull();
    expect(summaryOf(db, NEXT, 'Old')).toMatchObject({ status: 'kept', intended_minutes: 120 });
  });
});

// ---------------------------------------------------------------------------
// 2. `normal` restores standing targets exactly.
// ---------------------------------------------------------------------------

describe('defect 2: normal mode restores targets that are not multiples of 15', () => {
  function odd() {
    const db = freshDb();
    createProject(db, { id: 'acme', name: 'Acme Corp', prefix: 'ACME', weekly_budget_minutes: 100 });
    createProject(db, { id: 'fit', name: 'Fitness', prefix: 'FIT', weekly_budget_minutes: 100, category_id: 'personal', target_direction: 'floor' });
    const goal = createGoal(db, { project_id: 'acme', title: 'Language', target_minutes: 100, refill_period: 'week' });
    const habit = createHabit(db, { project_id: 'fit', title: 'Gym', duration_minutes: 60, days_of_week: '1,3,5', start_time: '18:00' });
    setStandingTarget(db, { envelope_type: 'habit', envelope_id: String(habit.id), minutes: 100 });
    return { db, goal, habit };
  }

  it('writes nothing when applied directly', () => {
    const { db } = odd();
    const result = applyWeekMode(db, { week_start: WEEK, mode: 'normal' });
    expect(result.changed).toEqual([]);
    expect(result.needs_confirmation).toEqual([]);
    expect(db.prepare("SELECT COUNT(*) AS n FROM assignments WHERE week_start = ?").get(WEEK)).toEqual({ n: 0 });
  });

  it('removes the rows a lighter mode wrote', () => {
    const { db, goal, habit } = odd();
    applyWeekMode(db, { week_start: WEEK, mode: 'light', confirm_ceilings: ['acme'] });
    expect(find(getEnvelopes(db, WEEK), 'goal', goal.id).assigned).toBe(45);
    const result = applyWeekMode(db, { week_start: WEEK, mode: 'normal' });
    expect(result.restored).toHaveLength(4);
    expect(result.needs_confirmation).toEqual([]);
    const rows = getEnvelopes(db, WEEK);
    for (const [type, id] of [['project', 'acme'], ['project', 'fit'], ['goal', goal.id], ['habit', habit.id]] as const) {
      expect(find(rows, type, id)).toMatchObject({ assigned: 100, assignment_origin: null });
    }
  });
});

// ---------------------------------------------------------------------------
// 3. Re-lock scope, and finished weeks.
// ---------------------------------------------------------------------------

describe('defect 3: the locked intent holds', () => {
  it('an unrelated snooze does not fold a hand edit into the intent', () => {
    const { db, ride, lang } = setup();
    lockWeekIntent(db, WEEK);
    assignHours(db, { envelope_type: 'goal', envelope_id: String(lang.id), week_start: WEEK, minutes: 0 });
    expect(summaryOf(db, WEEK, 'Language')).toMatchObject({ intended_minutes: 300, status: 'missed' });
    const snooze = snoozeEnvelope(db, { envelope_type: 'goal', envelope_id: String(ride.id), week_start: WEEK });
    expect(snooze.relocked).toBe(true);
    expect(summaryOf(db, WEEK, 'Language')).toMatchObject({ intended_minutes: 300, original_minutes: 300, status: 'missed' });
    expect(summaryOf(db, WEEK, 'Riding')).toMatchObject({ status: 'snoozed', original_minutes: 180 });
    expect(getWeekSummary(db, WEEK).revisions).toBe(1);
  });

  it('a mode change revises only what it changed', () => {
    const { db, lang } = setup();
    lockWeekIntent(db, WEEK);
    assignHours(db, { envelope_type: 'goal', envelope_id: String(lang.id), week_start: WEEK, minutes: 30 });
    applyWeekMode(db, { week_start: WEEK, mode: 'light' });
    expect(summaryOf(db, WEEK, 'Language')?.intended_minutes).toBe(300); // hand-set: kept, not revised
    expect(summaryOf(db, WEEK, 'Fitness')).toMatchObject({ intended_minutes: 240, original_minutes: 480 });
    expect(summaryOf(db, WEEK, 'Acme Corp')?.intended_minutes).toBe(600); // unconfirmed ceiling
  });

  it('an envelope created after the lock gets its first intent on a re-lock', () => {
    const { db, ride } = setup();
    lockWeekIntent(db, WEEK);
    createGoal(db, { project_id: 'acme', title: 'Reading', target_minutes: 120, refill_period: 'week' });
    snoozeEnvelope(db, { envelope_type: 'goal', envelope_id: String(ride.id), week_start: WEEK });
    expect(summaryOf(db, WEEK, 'Reading')).toMatchObject({ intended_minutes: 120, original_minutes: 120 });
  });

  it('a finished week cannot be locked, re-locked, re-moded or snoozed', () => {
    const { db, ride } = setup();
    lockWeekIntent(db, WEEK);
    clock('2026-07-27T08:00:00Z');
    expect(() => applyWeekMode(db, { week_start: WEEK, mode: 'light', override_manual: true })).toThrow(/is over/);
    expect(() => lockWeekIntent(db, WEEK, { relock: true })).toThrow(/is over/);
    expect(() => lockWeekIntent(db, NEXT)).toThrow(/is over/);
    expect(() => snoozeEnvelope(db, { envelope_type: 'goal', envelope_id: String(ride.id), week_start: WEEK })).toThrow(/is over/);
    expect(lockWeekIntent(db, WEEK).already_locked).toBe(true); // reading it is fine
    expect(getWeekSummary(db, WEEK)).toMatchObject({ revisions: 0, mode: 'normal' });
    expect(weekRow(db, 'goal', ride.id, WEEK)).toBeUndefined(); // the refused snooze wrote nothing
  });
});

// ---------------------------------------------------------------------------
// 4. A habit whose standing target was cleared.
// ---------------------------------------------------------------------------

describe('defect 4: a cleared habit target falls back to the frequency ask everywhere', () => {
  it('summary agrees with get_envelopes this week and for the past week', () => {
    const { db, gym } = setup();
    setStandingTarget(db, { envelope_type: 'habit', envelope_id: String(gym.id), minutes: 120 });
    setStandingTarget(db, { envelope_type: 'habit', envelope_id: String(gym.id), minutes: null });
    expect(find(getEnvelopes(db, WEEK), 'habit', gym.id).assigned).toBe(240);
    expect(summaryOf(db, WEEK, 'Gym')).toMatchObject({ intended_minutes: 240, status: 'missed' });
    clock('2026-07-20T08:00:00Z');
    expect(summaryOf(db, WEEK, 'Gym')).toMatchObject({ intended_minutes: 240, status: 'missed' });
  });
});

// ---------------------------------------------------------------------------
// 5. An unconfirmed ceiling under a new mode.
// ---------------------------------------------------------------------------

describe('defect 5: a ceiling does not keep an earlier mode it was not confirmed out of', () => {
  it('goes back to standing and asks again', () => {
    const { db } = setup();
    applyWeekMode(db, { week_start: WEEK, mode: 'light', confirm_ceilings: ['acme'] });
    expect(find(getEnvelopes(db, WEEK), 'project', 'acme').assigned).toBe(300);
    const result = applyWeekMode(db, { week_start: WEEK, mode: 'ambitious' });
    expect(find(getEnvelopes(db, WEEK), 'project', 'acme')).toMatchObject({ assigned: 600, assignment_origin: null });
    expect(result.needs_confirmation).toMatchObject([{ envelope_id: 'acme', minutes: 750, standing_minutes: 600 }]);
    expect(result.restored.map((r) => r.envelope_id)).toContain('acme');
  });

  it('a hand-set ceiling is still left alone', () => {
    const { db } = setup();
    assignHours(db, { envelope_type: 'project', envelope_id: 'acme', week_start: WEEK, minutes: 420 });
    const result = applyWeekMode(db, { week_start: WEEK, mode: 'ambitious' });
    expect(find(getEnvelopes(db, WEEK), 'project', 'acme').assigned).toBe(420);
    expect(result.kept_manual.map((r) => r.envelope_id)).toContain('acme');
  });
});

// ---------------------------------------------------------------------------
// 6. Migration from the schema before this work.
// ---------------------------------------------------------------------------

describe('defect 6: migration from the earlier schema', () => {
  const here = dirname(fileURLToPath(import.meta.url));
  const OLD_SCHEMA = readFileSync(join(here, 'fixtures/schema-before-unified-envelope.sql'), 'utf8');

  function oldDb() {
    const db = openDatabase(':memory:');
    db.exec(OLD_SCHEMA);
    db.exec(`
      INSERT INTO categories (id, name, display_order, default_window, timezone) VALUES
        ('work', 'Work', 0, '{"days":[1,2,3,4,5],"start":"09:00","end":"17:00"}', 'UTC'),
        ('personal', 'Personal', 1, '{"days":[0,1,2,3,4,5,6],"start":"18:00","end":"22:00"}', 'UTC');
      INSERT INTO projects (id, name, prefix, harvest_project_id, category_id) VALUES
        ('acme', 'Acme Corp', 'ACME', 7, 'work'),
        ('fit', 'Fitness', 'FIT', NULL, 'personal');
      INSERT INTO goals (project_id, title, target_minutes, refill_period) VALUES ('fit', 'Riding', 180, 'week');
      INSERT INTO assignments (envelope_type, envelope_id, week_start, minutes) VALUES
        ('project', 'acme', 'standing', 600),
        ('project', 'acme', '2026-07-06', 300),
        ('goal', '1', '2026-07-13', NULL),
        ('project', 'fit', '2026-07-13', 240);
      INSERT INTO time_entry (project_id, start_at, end_at, status, source) VALUES
        ('acme', '2026-07-07T14:00:00Z', '2026-07-07T16:00:00Z', 'CONFIRMED', 'manual');
    `);
    return db;
  }

  it('starts from a database that has none of the new columns or tables', () => {
    const db = oldDb();
    const cols = (t: string) => (db.prepare(`PRAGMA table_info('${t}')`).all() as { name: string }[]).map((c) => c.name);
    expect(cols('assignments')).not.toContain('origin');
    expect(cols('projects')).not.toContain('billable');
    expect(db.prepare("SELECT name FROM sqlite_master WHERE name = 'target_history'").get()).toBeUndefined();
  });

  it('keeps every row, labels existing snoozes, and is idempotent', () => {
    const db = oldDb();
    const snapshot = () => ({
      assignments: db.prepare('SELECT envelope_type, envelope_id, week_start, minutes FROM assignments ORDER BY 1, 2, 3').all(),
      entries: db.prepare('SELECT project_id, start_at, end_at, status FROM time_entry ORDER BY id').all(),
      history: db.prepare('SELECT envelope_type, envelope_id, minutes, effective_week, note FROM target_history ORDER BY id').all(),
      origins: db.prepare('SELECT envelope_id, week_start, origin FROM assignments ORDER BY 1, 2').all(),
    });
    const before = db.prepare('SELECT envelope_type, envelope_id, week_start, minutes FROM assignments ORDER BY 1, 2, 3').all();
    migrate(db);
    const first = snapshot();
    migrate(db);
    expect(snapshot()).toEqual(first);
    expect(first.assignments).toEqual(before);
    expect(first.entries).toHaveLength(1);
    expect(first.history).toEqual([
      { envelope_type: 'project', envelope_id: 'acme', minutes: 600, effective_week: BASELINE_WEEK, note: 'baseline' },
    ]);
    expect(first.origins).toEqual([
      { envelope_id: '1', week_start: '2026-07-13', origin: 'snooze' },
      { envelope_id: 'acme', week_start: '2026-07-06', origin: 'manual' },
      { envelope_id: 'acme', week_start: 'standing', origin: 'manual' },
      { envelope_id: 'fit', week_start: '2026-07-13', origin: 'manual' },
    ]);
    expect(getProject(db, 'acme')).toMatchObject({ billable: 1, target_direction: 'ceiling', weekly_budget_minutes: 600 });
  });

  it('a week mode treats a snooze from before the migration as a snooze', () => {
    const db = oldDb();
    migrate(db);
    const result = applyWeekMode(db, { week_start: WEEK, mode: 'light', override_manual: true });
    expect(result.kept_snoozed.map((r) => r.title)).toEqual(['Riding']);
    expect(result.kept_manual).toEqual([]);
    expect(find(getEnvelopes(db, WEEK), 'goal', 1)).toMatchObject({ funding: 'snoozed', assigned: null });
  });
});

// ---------------------------------------------------------------------------
// 7. Layout never proposes the same hour twice.
// ---------------------------------------------------------------------------

describe('defect 7: the layout proposal does not double-book across categories', () => {
  const overlaps = (blocks: { start: string; end: string }[]) =>
    blocks.some((a, i) => blocks.some((b, j) => i < j && a.start < b.end && b.start < a.end));

  it('an hour free in two categories is proposed once', () => {
    const db = freshDb();
    createProject(db, { id: 'acme', name: 'Acme Corp', prefix: 'ACME', weekly_budget_minutes: 120 });
    createProject(db, { id: 'home', name: 'Home', prefix: 'HOME', category_id: 'personal' });
    createGoal(db, { project_id: 'home', title: 'Reading', target_minutes: 120, refill_period: 'week' });
    // Saturday afternoon announced as open for every category.
    createAvailabilityOverride(db, { start: '2026-07-18T14:00:00Z', end: '2026-07-18T16:00:00Z', available: 1, category_id: null, reason: 'open' });
    const proposal = proposeWeekLayout(db, WEEK, { from: '2026-07-18T14:00:00Z' });
    expect(overlaps(proposal.blocks)).toBe(false);
    expect(proposal.blocks.filter((b) => b.start === '2026-07-18T14:00:00Z')).toHaveLength(1);
    // The work project has no other free time left this week.
    expect(proposal.unplaced).toMatchObject([{ envelope_id: 'acme', minutes: 120 }]);
    const applied = proposeWeekLayout(db, WEEK, { from: '2026-07-18T14:00:00Z', apply: true });
    expect(overlaps(applied.blocks)).toBe(false);
  });

  it('overlapping category windows are shared, not doubled', () => {
    const db = freshDb();
    updateCategory(db, 'personal', { default_window: { days: [1], start: '09:00', end: '13:00' } });
    updateCategory(db, 'work', { default_window: { days: [1], start: '09:00', end: '13:00' } });
    createProject(db, { id: 'acme', name: 'Acme Corp', prefix: 'ACME', weekly_budget_minutes: 180 });
    createProject(db, { id: 'home', name: 'Home', prefix: 'HOME', category_id: 'personal', weekly_budget_minutes: 180 });
    const proposal = proposeWeekLayout(db, WEEK, { from: '2026-07-13T00:00:00Z' });
    expect(overlaps(proposal.blocks)).toBe(false);
    expect(proposal.proposed_minutes).toBe(240);
    expect(proposal.unplaced.reduce((sum, u) => sum + u.minutes, 0)).toBe(120);
  });
});

// ---------------------------------------------------------------------------
// 8 and 9. Tool input handling.
// ---------------------------------------------------------------------------

describe('defect 8: set_standing_target needs minutes or an explicit clear', () => {
  it('refuses a call without minutes and keeps the target', async () => {
    const { db } = setup();
    await expect(tool(db, 'set_standing_target').handler({ envelope_type: 'project', envelope_id: 'acme' })).rejects.toThrow(/minutes is required/);
    expect(getProject(db, 'acme')?.weekly_budget_minutes).toBe(600);
    expect(listTargetHistory(db, { envelope_id: 'acme' })).toHaveLength(1);
    await expect(
      tool(db, 'set_standing_target').handler({ envelope_type: 'project', envelope_id: 'acme', minutes: 60, clear: true }),
    ).rejects.toThrow(/not both/);
  });

  it('removes the target on an explicit null or clear', async () => {
    const { db } = setup();
    await tool(db, 'set_standing_target').handler({ envelope_type: 'project', envelope_id: 'acme', clear: true });
    expect(getProject(db, 'acme')?.weekly_budget_minutes).toBeNull();
    await tool(db, 'set_standing_target').handler({ envelope_type: 'project', envelope_id: 'fit', minutes: null });
    expect(getProject(db, 'fit')?.weekly_budget_minutes).toBeNull();
  });
});

describe('defect 9: set_week_mode validates before it persists factors', () => {
  it('a rejected call leaves the factors alone', async () => {
    const { db } = setup();
    await expect(tool(db, 'set_week_mode').handler({ mode: 'bogus', factors: { light: 0.1 } })).rejects.toThrow(/mode must be one of/);
    expect(getModeFactors(db).light).toBe(0.5);
    await expect(tool(db, 'set_week_mode').handler({ mode: 'light', week_start: '2026-07-14', factors: { light: 0.1 } })).rejects.toThrow();
    expect(getModeFactors(db).light).toBe(0.5);
    clock('2026-07-27T08:00:00Z');
    await expect(tool(db, 'set_week_mode').handler({ mode: 'light', week_start: WEEK, factors: { light: 0.1 } })).rejects.toThrow(/is over/);
    expect(getModeFactors(db).light).toBe(0.5);
    const ok = await tool(db, 'set_week_mode').handler({ mode: 'light', factors: { light: 0.25 } });
    expect(ok.factor).toBe(0.25);
    expect(getModeFactors(db).light).toBe(0.25);
  });
});

// ---------------------------------------------------------------------------
// 10. Snooze remembers what it replaced.
// ---------------------------------------------------------------------------

describe('defect 10: unsnooze restores the row the snooze replaced', () => {
  it('a light week stays light after snooze and unsnooze', () => {
    const { db, ride } = setup();
    applyWeekMode(db, { week_start: WEEK, mode: 'light' });
    snoozeEnvelope(db, { envelope_type: 'goal', envelope_id: String(ride.id), week_start: WEEK });
    expect(weekRow(db, 'goal', ride.id, WEEK)).toMatchObject({ minutes: null, origin: 'snooze', prior_minutes: 90, prior_origin: 'mode' });
    const back = unsnoozeEnvelope(db, { envelope_type: 'goal', envelope_id: String(ride.id), week_start: WEEK });
    expect(back).toMatchObject({ cleared: true, restored_minutes: 90 });
    expect(find(getEnvelopes(db, WEEK), 'goal', ride.id)).toMatchObject({ assigned: 90, assignment_origin: 'mode' });
    expect(weekRow(db, 'goal', ride.id, WEEK)).toMatchObject({ prior_minutes: null, prior_origin: null });
  });

  it('a hand-set number comes back, and a second snooze keeps remembering it', () => {
    const { db, lang } = setup();
    const key = { envelope_type: 'goal' as const, envelope_id: String(lang.id), week_start: WEEK };
    assignHours(db, { ...key, minutes: 45 });
    snoozeEnvelope(db, key);
    snoozeEnvelope(db, key);
    unsnoozeEnvelope(db, key);
    expect(find(getEnvelopes(db, WEEK), 'goal', lang.id)).toMatchObject({ assigned: 45, assignment_origin: 'manual' });
  });

  it('a mode applied while snoozed is what an unsnooze returns to', () => {
    const { db, ride } = setup();
    const key = { envelope_type: 'goal' as const, envelope_id: String(ride.id), week_start: WEEK };
    snoozeEnvelope(db, key);
    applyWeekMode(db, { week_start: WEEK, mode: 'light' });
    expect(find(getEnvelopes(db, WEEK), 'goal', ride.id).funding).toBe('snoozed');
    unsnoozeEnvelope(db, key);
    expect(find(getEnvelopes(db, WEEK), 'goal', ride.id)).toMatchObject({ assigned: 90, assignment_origin: 'mode' });
    // ...and going back to normal while snoozed forgets the light number.
    snoozeEnvelope(db, key);
    applyWeekMode(db, { week_start: WEEK, mode: 'normal' });
    unsnoozeEnvelope(db, key);
    expect(find(getEnvelopes(db, WEEK), 'goal', ride.id)).toMatchObject({ assigned: 180, assignment_origin: null });
  });

  it('with nothing to restore the standing target applies, and a funded write forgets the stash', () => {
    const { db, ride } = setup();
    const key = { envelope_type: 'goal' as const, envelope_id: String(ride.id), week_start: WEEK };
    snoozeEnvelope(db, key);
    expect(unsnoozeEnvelope(db, key)).toMatchObject({ cleared: true, restored_minutes: null });
    expect(weekRow(db, 'goal', ride.id, WEEK)).toBeUndefined();
    assignHours(db, { ...key, minutes: 45 });
    snoozeEnvelope(db, key);
    assignHours(db, { ...key, minutes: 60 });
    expect(weekRow(db, 'goal', ride.id, WEEK)).toMatchObject({ minutes: 60, prior_minutes: null, prior_origin: null });
  });
});

// ---------------------------------------------------------------------------
// The reviewer's unconfirmed concerns.
// ---------------------------------------------------------------------------

describe('reviewer concerns checked', () => {
  it('C1: surplus sessions follow where a moved session actually is', () => {
    const { db, gym } = setup();
    const instances = generateHabitInstances(db, gym.id, '2026-07-13', '2026-07-19');
    expect(instances).toHaveLength(4); // Mon, Wed, Fri, Sat at 18:00
    const friday = instances.find((i) => i.scheduled_start === '2026-07-17T18:00:00Z')!;
    const wednesday = instances.find((i) => i.scheduled_start === '2026-07-15T18:00:00Z')!;
    // Friday's session was moved to Tuesday evening, and it is now Wednesday noon.
    moveHabitInstance(db, friday.id, '2026-07-14T18:00:00Z');
    clock('2026-07-15T12:00:00Z');
    const result = applyWeekMode(db, { week_start: WEEK, mode: 'light', skip_surplus: true });
    const status = (id: number) =>
      (db.prepare('SELECT status FROM habit_instances WHERE id = ?').get(id) as { status: string }).status;
    // Two sessions survive (the earliest two, both already past); the two still ahead are skipped.
    expect(status(friday.id)).toBe('PLANNED');
    expect(status(wednesday.id)).toBe('SKIPPED');
    expect(result.surplus_instances.filter((s) => s.skipped).map((s) => s.scheduled_start).sort()).toEqual([
      '2026-07-15T18:00:00Z',
      '2026-07-18T18:00:00Z',
    ]);
  });

  it('C2: a standing change cannot be dated in the future', () => {
    const { db } = setup();
    expect(() => setStandingTarget(db, { envelope_type: 'project', envelope_id: 'fit', minutes: 300, effective_week: NEXT })).toThrow(/in the future/);
    expect(getProject(db, 'fit')?.weekly_budget_minutes).toBe(480);
    // Backdating is fine.
    setStandingTarget(db, { envelope_type: 'project', envelope_id: 'fit', minutes: 300, effective_week: '2026-07-06' });
    expect(getProject(db, 'fit')?.weekly_budget_minutes).toBe(300);
  });

  it('C3: a standing row changed outside the history is reconciled on the next boot', () => {
    const { db } = setup();
    clock('2026-07-27T08:00:00Z');
    // An older build edits the cap directly: no history row.
    db.prepare("UPDATE assignments SET minutes = 300 WHERE envelope_type = 'project' AND envelope_id = 'acme' AND week_start = 'standing'").run();
    db.prepare("DELETE FROM assignments WHERE envelope_type = 'project' AND envelope_id = 'fit' AND week_start = 'standing'").run();
    migrate(db);
    migrate(db);
    expect(listTargetHistory(db, { envelope_id: 'acme' }).map((h) => [h.minutes, h.effective_week, h.note])).toEqual([
      [600, WEEK, null],
      [300, '2026-07-27', 'reconciled'],
    ]);
    expect(listTargetHistory(db, { envelope_id: 'fit' }).map((h) => h.minutes)).toEqual([480, null]);
    expect(summaryOf(db, NEXT, 'Acme Corp')?.intended_minutes).toBe(600);
  });

  it('C5: activities of a snoozed umbrella take the mode and show it once the umbrella is back', () => {
    const { db, ride } = setup();
    snoozeEnvelope(db, { envelope_type: 'project', envelope_id: 'fit', week_start: WEEK });
    applyWeekMode(db, { week_start: WEEK, mode: 'light' });
    expect(find(getEnvelopes(db, WEEK), 'goal', ride.id).funding).toBe('snoozed');
    unsnoozeEnvelope(db, { envelope_type: 'project', envelope_id: 'fit', week_start: WEEK });
    const rows = getEnvelopes(db, WEEK);
    // The whole umbrella is on the light week it would have been on.
    expect(find(rows, 'goal', ride.id)).toMatchObject({ assigned: 90, assignment_origin: 'mode' });
    expect(find(rows, 'project', 'fit')).toMatchObject({ assigned: 240, assignment_origin: 'mode' });
  });
});

// ---------------------------------------------------------------------------
// Central time: week boundaries and daylight saving.
// ---------------------------------------------------------------------------

describe('America/Chicago week boundaries', () => {
  function central() {
    const db = freshDb();
    updateCategory(db, 'work', { timezone: 'America/Chicago' });
    updateCategory(db, 'personal', { timezone: 'America/Chicago' });
    createProject(db, { id: 'acme', name: 'Acme Corp', prefix: 'ACME', weekly_budget_minutes: 600 });
    createProject(db, { id: 'fit', name: 'Fitness', prefix: 'FIT', weekly_budget_minutes: 240, category_id: 'personal', target_direction: 'floor' });
    const ride = createGoal(db, { project_id: 'fit', title: 'Riding', target_minutes: 120, refill_period: 'week' });
    const gym = createHabit(db, { project_id: 'fit', title: 'Gym', duration_minutes: 60, days_of_week: '1,3,5,0', start_time: '18:00', timezone: 'America/Chicago' });
    return { db, ride, gym };
  }

  it('Sunday evening is still the week that is ending', async () => {
    const { db, ride } = central();
    // Sunday 19 July 20:00 CDT is already Monday 01:00 UTC.
    clock('2026-07-20T01:00:00Z');
    const mode = await tool(db, 'set_week_mode').handler({ mode: 'light' });
    expect(mode.week_start).toBe(WEEK);
    const snooze = await tool(db, 'snooze_envelope').handler({ envelope_type: 'goal', envelope_id: String(ride.id) });
    expect(snooze.week_start).toBe(WEEK);
    expect(getWeekSummary(db, WEEK).in_progress).toBe(true);
    expect(lockWeekIntent(db, WEEK).already_locked).toBe(false);

    // Monday 00:30 CDT: the week is over, and the snooze did not carry.
    clock('2026-07-20T05:30:00Z');
    expect(getWeekSummary(db, WEEK).in_progress).toBe(false);
    expect(() => applyWeekMode(db, { week_start: WEEK, mode: 'normal' })).toThrow(/is over/);
    expect(() => unsnoozeEnvelope(db, { envelope_type: 'goal', envelope_id: String(ride.id), week_start: WEEK })).toThrow(/is over/);
    expect(find(getEnvelopes(db, NEXT), 'goal', ride.id)).toMatchObject({ funding: 'underfunded', assigned: 120 });
    expect((await tool(db, 'snooze_envelope').handler({ envelope_type: 'goal', envelope_id: String(ride.id) })).week_start).toBe(NEXT);
    expect(getKeptWeeks(db, { weeks: 1 }).weeks[0].week_start).toBe(WEEK);
  });

  it('an evening entry credits its local week, not its UTC day', () => {
    const { db, ride } = central();
    // Sunday 19 July 21:00 CDT = Monday 20 July 02:00 UTC: UTC day is in the next week.
    confirm(db, { project_id: 'fit', goal_id: ride.id, start: '2026-07-20T02:00:00Z', minutes: 60 });
    // Sunday 12 July 23:30 CDT = Monday 13 July 04:30 UTC: belongs to the week before.
    confirm(db, { project_id: 'fit', goal_id: ride.id, start: '2026-07-13T04:30:00Z', minutes: 30 });
    // Monday 13 July 00:30 CDT = 05:30 UTC: the first half hour of this week.
    confirm(db, { project_id: 'fit', goal_id: ride.id, start: '2026-07-13T05:30:00Z', minutes: 15 });
    expect(find(getEnvelopes(db, WEEK), 'goal', ride.id).activity.confirmed_minutes).toBe(75);
    expect(find(getEnvelopes(db, '2026-07-06'), 'goal', ride.id).activity.confirmed_minutes).toBe(30);
    expect(find(getEnvelopes(db, NEXT), 'goal', ride.id).activity.confirmed_minutes).toBe(0);
    // The umbrella rolls the same instants into the same weeks.
    expect(find(getEnvelopes(db, WEEK), 'project', 'fit').activity.confirmed_minutes).toBe(75);
    clock('2026-07-21T15:00:00Z');
    expect(summaryOf(db, WEEK, 'Riding')).toMatchObject({ did_minutes: 75, status: 'missed' });
  });

  it('with categories in different timezones each envelope defaults to its own week', async () => {
    const { db, ride } = central();
    updateCategory(db, 'personal', { timezone: 'UTC' });
    const lang = createGoal(db, { project_id: 'acme', title: 'Language', target_minutes: 120, refill_period: 'week' });
    // Monday 01:00 UTC: a new week for the UTC category, still Sunday evening in Chicago.
    clock('2026-07-20T01:00:00Z');
    expect((await tool(db, 'snooze_envelope').handler({ envelope_type: 'goal', envelope_id: String(ride.id) })).week_start).toBe(NEXT);
    expect((await tool(db, 'snooze_envelope').handler({ envelope_type: 'goal', envelope_id: String(lang.id) })).week_start).toBe(WEEK);
    // The week that already ended for the UTC envelope is refused.
    await tool(db, 'unsnooze_envelope').handler({ envelope_type: 'goal', envelope_id: String(ride.id) });
    expect(() => snoozeEnvelope(db, { envelope_type: 'goal', envelope_id: String(ride.id), week_start: WEEK })).toThrow(/is over for goal/);
  });

  describe('spring forward (Sunday 8 March 2026)', () => {
    const SPRING = '2026-03-02';

    it('the week is 167 hours long and closes at midnight CDT', () => {
      clock('2026-03-02T15:00:00Z');
      const { db, ride } = central();
      // Sunday 23:00 CDT = Monday 04:00 UTC: last hour of the week.
      confirm(db, { project_id: 'fit', goal_id: ride.id, start: '2026-03-09T04:00:00Z', minutes: 60 });
      // Monday 00:30 CDT = 05:30 UTC: next week (it would still be this week at the winter offset).
      confirm(db, { project_id: 'fit', goal_id: ride.id, start: '2026-03-09T05:30:00Z', minutes: 45 });
      // Monday 2 March 00:15 CST = 06:15 UTC: first minutes of the week.
      confirm(db, { project_id: 'fit', goal_id: ride.id, start: '2026-03-02T06:15:00Z', minutes: 15 });
      expect(find(getEnvelopes(db, SPRING), 'goal', ride.id).activity.confirmed_minutes).toBe(75);
      expect(find(getEnvelopes(db, '2026-03-09'), 'goal', ride.id).activity.confirmed_minutes).toBe(45);

      // On the transition day itself the week is open.
      clock('2026-03-08T17:00:00Z'); // Sunday noon CDT
      expect(applyWeekMode(db, { week_start: SPRING, mode: 'light' }).changed.length).toBeGreaterThan(0);
      lockWeekIntent(db, SPRING);
      clock('2026-03-09T04:59:00Z');
      expect(getWeekSummary(db, SPRING).in_progress).toBe(true);
      snoozeEnvelope(db, { envelope_type: 'goal', envelope_id: String(ride.id), week_start: SPRING });
      unsnoozeEnvelope(db, { envelope_type: 'goal', envelope_id: String(ride.id), week_start: SPRING });
      clock('2026-03-09T05:00:00Z');
      expect(getWeekSummary(db, SPRING)).toMatchObject({ in_progress: false, mode: 'light' });
      expect(() => applyWeekMode(db, { week_start: SPRING, mode: 'normal' })).toThrow(/is over/);
      expect(summaryOf(db, SPRING, 'Riding')).toMatchObject({ intended_minutes: 60, did_minutes: 75, status: 'kept' });
    });

    it('the layout sees an 11-hour morning on the transition day', () => {
      clock('2026-03-02T15:00:00Z');
      const { db, ride } = central();
      updateCategory(db, 'personal', { default_window: { days: [0], start: '00:00', end: '12:00' } });
      setStandingTarget(db, { envelope_type: 'goal', envelope_id: String(ride.id), minutes: 720 });
      const proposal = proposeWeekLayout(db, SPRING, { only: [`goal:${ride.id}`], from: '2026-03-08T06:00:00Z' });
      // 00:00 CST to 12:00 CDT is 11 real hours: 02:00-03:00 does not exist.
      expect(proposal.proposed_minutes).toBe(660);
      expect(proposal.unplaced).toMatchObject([{ minutes: 60 }]);
      for (const block of proposal.blocks) {
        expect(block.local_day).toBe('2026-03-08');
        expect((Date.parse(block.end) - Date.parse(block.start)) / 60_000).toBe(block.minutes);
        expect(Date.parse(block.end)).toBeLessThanOrEqual(Date.parse('2026-03-08T17:00:00Z'));
      }
    });
  });

  describe('fall back (Sunday 1 November 2026)', () => {
    const FALL = '2026-10-26';

    it('the week is 169 hours long and closes at midnight CST', () => {
      clock('2026-10-26T15:00:00Z');
      const { db, ride, gym } = central();
      // Sunday 23:30 CST = Monday 05:30 UTC: still this week (it would be next week at the summer offset).
      confirm(db, { project_id: 'fit', goal_id: ride.id, start: '2026-11-02T05:30:00Z', minutes: 30 });
      // Monday 00:15 CST = 06:15 UTC: next week.
      confirm(db, { project_id: 'fit', goal_id: ride.id, start: '2026-11-02T06:15:00Z', minutes: 45 });
      // The repeated 01:00 hour on Sunday: both instants are in this week.
      confirm(db, { project_id: 'fit', goal_id: ride.id, start: '2026-11-01T06:00:00Z', minutes: 30 }); // 01:00 CDT
      confirm(db, { project_id: 'fit', goal_id: ride.id, start: '2026-11-01T07:00:00Z', minutes: 30 }); // 01:00 CST
      expect(find(getEnvelopes(db, FALL), 'goal', ride.id).activity.confirmed_minutes).toBe(90);
      expect(find(getEnvelopes(db, '2026-11-02'), 'goal', ride.id).activity.confirmed_minutes).toBe(45);

      // Habit sessions across the change keep their 18:00 wall time.
      const instances = generateHabitInstances(db, gym.id, '2026-10-26', '2026-11-01');
      expect(instances.map((i) => i.scheduled_start)).toEqual([
        '2026-10-26T23:00:00Z', // Mon 18:00 CDT
        '2026-10-28T23:00:00Z', // Wed 18:00 CDT
        '2026-10-30T23:00:00Z', // Fri 18:00 CDT
        '2026-11-02T00:00:00Z', // Sun 18:00 CST
      ]);
      // Sunday morning CST: going light skips only the session still ahead, which is this week's.
      clock('2026-11-01T14:00:00Z');
      const light = applyWeekMode(db, { week_start: FALL, mode: 'light', skip_surplus: true });
      expect(light.surplus_instances).toEqual([
        expect.objectContaining({ scheduled_start: '2026-11-02T00:00:00Z', skipped: true }),
        expect.objectContaining({ scheduled_start: '2026-10-30T23:00:00Z', skipped: false }),
      ]);

      clock('2026-11-02T05:59:00Z');
      expect(getWeekSummary(db, FALL).in_progress).toBe(true);
      lockWeekIntent(db, FALL);
      clock('2026-11-02T06:00:00Z');
      expect(getWeekSummary(db, FALL).in_progress).toBe(false);
      expect(() => lockWeekIntent(db, FALL, { relock: true })).toThrow(/is over/);
      expect(summaryOf(db, FALL, 'Riding')).toMatchObject({ intended_minutes: 60, did_minutes: 90, status: 'kept' });
    });

    it('the layout sees a 13-hour morning on the transition day', () => {
      clock('2026-10-26T15:00:00Z');
      const { db, ride } = central();
      updateCategory(db, 'personal', { default_window: { days: [0], start: '00:00', end: '12:00' } });
      setStandingTarget(db, { envelope_type: 'goal', envelope_id: String(ride.id), minutes: 780 });
      const proposal = proposeWeekLayout(db, FALL, { only: [`goal:${ride.id}`], from: '2026-11-01T05:00:00Z' });
      // 00:00 CDT to 12:00 CST is 13 real hours: 01:00-02:00 happens twice.
      expect(proposal.proposed_minutes).toBe(780);
      expect(proposal.unplaced).toEqual([]);
      const starts = proposal.blocks.map((b) => b.start);
      expect(new Set(starts).size).toBe(starts.length);
      expect(proposal.blocks.every((b) => b.local_day === '2026-11-01')).toBe(true);
    });
  });
});
