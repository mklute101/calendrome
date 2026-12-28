// Regression guard for #236: reading a week must not manufacture habit
// sessions that are already over (or predate the habit). Current and
// future weeks still materialize on read.
import { describe, it, expect, afterEach, vi } from 'vitest';
import { freshDb } from './helpers/db';
import { createProject } from '../src/projects';
import { createHabit, placeHabitInstance } from '../src/habits';
import { buildWeekPayload } from '../src/gui/week-data';
import type { DB } from '../src/db/connection';
import { localDayOf } from '../src/day-range';

const PAST_WEEK = '2026-07-06';
const THIS_WEEK = '2026-07-13';
const NEXT_WEEK = '2026-07-20';

function counts(db: DB) {
  const n = (table: string) =>
    (db.prepare(`SELECT COUNT(*) AS n FROM ${table}`).get() as { n: number }).n;
  return { instances: n('habit_instances'), entries: n('time_entry') };
}

afterEach(() => {
  vi.unstubAllEnvs();
});

// Wednesday 2026-07-15, 12:00 wall clock in each zone.
describe.each([
  { tz: 'America/Chicago', wednesdayNoon: '2026-07-15T17:00:00Z' },
  { tz: 'Asia/Tokyo', wednesdayNoon: '2026-07-15T03:00:00Z' },
])('habit materialization on week read ($tz)', ({ tz, wednesdayNoon }) => {
  function setup(startTime = '09:00', days = '1,2,3,4,5') {
    const db = freshDb();
    createProject(db, { id: 'acme', name: 'Acme Corp', prefix: 'ACME' });
    vi.stubEnv('CALENDROME_NOW', '2026-06-01T00:00:00Z');
    const habit = createHabit(db, {
      project_id: 'acme',
      title: 'Stretch',
      duration_minutes: 30,
      days_of_week: days,
      start_time: startTime,
      timezone: tz,
    });
    vi.stubEnv('CALENDROME_NOW', wednesdayNoon);
    return { db, habit };
  }

  const localDays = (rows: Array<{ scheduled_start: string }>) =>
    rows.map((r) => localDayOf(new Date(r.scheduled_start), tz));

  it('viewing a past week inserts nothing', () => {
    const { db } = setup();
    const before = counts(db);
    const payload = buildWeekPayload(db, PAST_WEEK);
    expect(counts(db)).toEqual(before);
    expect(payload.habit_instances).toEqual([]);
  });

  it('the current week gets only slots that have not started', () => {
    const { db } = setup();
    const payload = buildWeekPayload(db, THIS_WEEK);
    // Wednesday 09:00 is already over at noon.
    expect(localDays(payload.habit_instances)).toEqual(['2026-07-16', '2026-07-17']);
    expect(counts(db)).toEqual({ instances: 2, entries: 2 });
  });

  it("keeps today's slot when it is still ahead", () => {
    const { db } = setup('18:00');
    const payload = buildWeekPayload(db, THIS_WEEK);
    expect(localDays(payload.habit_instances)).toEqual([
      '2026-07-15',
      '2026-07-16',
      '2026-07-17',
    ]);
  });

  it('a future week materializes in full', () => {
    const { db } = setup();
    expect(buildWeekPayload(db, NEXT_WEEK).habit_instances).toHaveLength(5);
  });

  it("never generates before the habit's created_at", () => {
    const { db } = setup();
    // A simulated clock behind the creation stamp (CALENDROME_NOW).
    vi.stubEnv('CALENDROME_NOW', '2026-05-01T00:00:00Z');
    buildWeekPayload(db, '2026-05-18');
    expect(counts(db)).toEqual({ instances: 0, entries: 0 });
  });

  it('a session offered as remaining this week can still be placed', () => {
    const { db, habit } = setup('09:00', '1');
    const payload = buildWeekPayload(db, THIS_WEEK);
    expect(payload.habit_scores[0].remaining).toBe(1);
    // Make up the passed Monday on Thursday.
    placeHabitInstance(db, habit.id, '2026-07-16T12:00:00Z');
    expect(counts(db)).toEqual({ instances: 1, entries: 1 });
  });
});
