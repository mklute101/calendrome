import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { freshDb } from './helpers/db.js';
import { createProject } from '../src/projects.js';
import { createGoal } from '../src/goals.js';
import { updateCategory } from '../src/categories.js';
import { createAvailabilityOverride } from '../src/availability.js';
import { insertTimeEntry } from '../src/time-entry.js';
import { proposeWeekLayout, type ProposedBlock, type WeekLayoutProposal } from '../src/layout.js';
import {
  DEFAULT_LAYOUT_CONFIG,
  getDayShape,
  getLayoutConfig,
  getLayoutPreferences,
  listLayoutPreferences,
  setDayShape,
  setLayoutConfig,
  setLayoutPreferences,
} from '../src/layout-prefs.js';
import { buildTools } from '../src/mcp/tools/index.js';

// 2026-07-13 is a Monday.
const WEEK = '2026-07-13';
const FROM = '2026-07-13T00:00:00Z';

const clock = (iso: string) => {
  process.env.CALENDROME_NOW = iso;
};
beforeEach(() => clock('2026-07-13T08:00:00Z'));
afterEach(() => {
  delete process.env.CALENDROME_NOW;
});

const overlaps = (blocks: { start: string; end: string }[]) =>
  blocks.some((a, i) => blocks.some((b, j) => i < j && a.start < b.end && b.start < a.end));
const of = (proposal: WeekLayoutProposal, id: string | number): ProposedBlock[] =>
  proposal.blocks.filter((b) => b.envelope_id === String(id));
const mins = (hhmm: string) => Number(hhmm.slice(0, 2)) * 60 + Number(hhmm.slice(3));
const realMinutes = (b: ProposedBlock) => (Date.parse(b.end) - Date.parse(b.start)) / 60_000;

/** Work Mon-Fri 09:00-17:00 UTC with three fictional projects. */
function workDb() {
  const db = freshDb();
  createProject(db, { id: 'acme', name: 'Acme Corp', prefix: 'ACME', weekly_budget_minutes: 600 });
  createProject(db, { id: 'glbx', name: 'Globex', prefix: 'GLBX', weekly_budget_minutes: 300 });
  createProject(db, { id: 'init', name: 'Initech', prefix: 'INIT', weekly_budget_minutes: 300 });
  return db;
}

describe('layout preferences store', () => {
  it('merges, removes a key on null, and clears on a null patch', () => {
    const db = workDb();
    expect(getLayoutPreferences(db, 'project', 'acme')).toBeNull();
    setLayoutPreferences(db, 'project', 'acme', { energy: 'deep', day_parts: { morning: 1 } });
    expect(setLayoutPreferences(db, 'project', 'acme', { max_block_minutes: 90 })).toEqual({
      energy: 'deep',
      day_parts: { morning: 1 },
      max_block_minutes: 90,
    });
    expect(setLayoutPreferences(db, 'project', 'acme', { energy: null })).toEqual({
      day_parts: { morning: 1 },
      max_block_minutes: 90,
    });
    expect(listLayoutPreferences(db)).toHaveLength(1);
    expect(setLayoutPreferences(db, 'project', 'acme', null)).toBeNull();
    expect(listLayoutPreferences(db)).toEqual([]);
  });

  it('validates before it saves', () => {
    const db = workDb();
    const bad = (prefs: Record<string, unknown>) => () => setLayoutPreferences(db, 'project', 'acme', prefs);
    expect(bad({ day_parts: { brunch: 1 } })).toThrow(/unknown day part/);
    expect(bad({ day_parts: { morning: 2 } })).toThrow(/between -1 and 1/);
    expect(bad({ never: [{ start: '22:00', end: '06:00' }] })).toThrow(/end after it starts/);
    expect(bad({ min_block_minutes: 20 })).toThrow(/multiple of 15/);
    expect(bad({ min_block_minutes: 90, max_block_minutes: 60 })).toThrow(/max_block_minutes/);
    expect(bad({ only_days: [] })).toThrow(/only_days/);
    expect(bad({ preferred_days: [7] })).toThrow(/weekday/);
    expect(bad({ energy: 'frantic' })).toThrow(/energy/);
    expect(bad({ window: 'everywhere' })).toThrow(/window/);
    expect(bad({ colour: 'blue' })).toThrow(/unknown preference/);
    expect(() => setLayoutPreferences(db, 'project', 'nope', { energy: 'deep' })).toThrow(/not found/);
    expect(() => setLayoutPreferences(db, 'goal', '99', { energy: 'deep' })).toThrow(/not found/);
    expect(listLayoutPreferences(db)).toEqual([]);

    expect(() => setDayShape(db, 'work', { brunch: { deep: 1 } })).toThrow(/unknown day part/);
    expect(() => setDayShape(db, 'work', { morning: { frantic: 1 } as never })).toThrow(/energy tag/);
    expect(() => setDayShape(db, 'nope', { morning: { deep: 1 } })).toThrow(/category not found/);
    expect(getDayShape(db, 'work')).toBeNull();

    expect(() =>
      setLayoutConfig(db, { day_parts: { a: { start: '08:00', end: '12:00' }, b: { start: '11:00', end: '13:00' } } }),
    ).toThrow(/overlap/);
    expect(() => setLayoutConfig(db, { daylight: { '13': { sunrise: '07:00', sunset: '17:00' } } })).toThrow(/month/);
    expect(() => setLayoutConfig(db, { daylight: { '6': { sunrise: '20:00', sunset: '05:00' } } })).toThrow(/sunset/);
    expect(() => setLayoutConfig(db, { spread_scale_minutes: 0 })).toThrow(/spread_scale_minutes/);
    expect(getLayoutConfig(db)).toEqual(DEFAULT_LAYOUT_CONFIG);
    const next = setLayoutConfig(db, { daylight: { '12': { sunrise: '08:00', sunset: '16:00' } } });
    expect(next.daylight['12']).toEqual({ sunrise: '08:00', sunset: '16:00' });
    expect(next.daylight['6']).toEqual(DEFAULT_LAYOUT_CONFIG.daylight['6']);
  });
});

describe('scored placement', () => {
  it('with nothing stored, and with preferences ignored, it is the neutral layout', () => {
    const db = workDb();
    const neutral = proposeWeekLayout(db, WEEK, { from: FROM });
    expect(neutral.blocks.every((b) => b.score === 0 && b.reason === 'earliest free slot on its lightest day')).toBe(true);
    setDayShape(db, 'work', { morning: { deep: 1 }, afternoon: { light: 1 } });
    setLayoutPreferences(db, 'project', 'glbx', { energy: 'light' });
    setLayoutPreferences(db, 'project', 'acme', { energy: 'deep' });
    expect(proposeWeekLayout(db, WEEK, { from: FROM })).not.toEqual(neutral);
    expect(proposeWeekLayout(db, WEEK, { from: FROM, ignore_preferences: true })).toEqual(neutral);
  });

  it('matches energy to the day shape: deep in the morning, light in the afternoon', () => {
    const db = workDb();
    setDayShape(db, 'work', { morning: { deep: 1, light: -0.5 }, afternoon: { light: 1 }, midday: { light: 0.25 } });
    setLayoutPreferences(db, 'project', 'acme', { energy: 'deep' });
    setLayoutPreferences(db, 'project', 'glbx', { energy: 'light' });
    const proposal = proposeWeekLayout(db, WEEK, { from: FROM });
    expect(proposal.unplaced).toEqual([]);
    expect(overlaps(proposal.blocks)).toBe(false);
    // 10h of deep work over five mornings, one two-hour block each, from the start of the window.
    const deep = of(proposal, 'acme');
    expect(deep.map((b) => [b.local_day, b.local_start, b.local_end])).toEqual([
      ['2026-07-13', '09:00', '11:00'],
      ['2026-07-14', '09:00', '11:00'],
      ['2026-07-15', '09:00', '11:00'],
      ['2026-07-16', '09:00', '11:00'],
      ['2026-07-17', '09:00', '11:00'],
    ]);
    expect(deep.every((b) => b.score === 1 && b.reason.includes('morning: deep-work time'))).toBe(true);
    // Light work never starts in the morning it avoids, and prefers the afternoon.
    const light = of(proposal, 'glbx');
    expect(light.reduce((s, b) => s + b.minutes, 0)).toBe(300);
    expect(light.every((b) => mins(b.local_start) >= 12 * 60)).toBe(true);
    expect(light.filter((b) => b.local_start === '14:00')).toHaveLength(3);
    // The neutral project fills what is left without touching either.
    expect(of(proposal, 'init').reduce((s, b) => s + b.minutes, 0)).toBe(300);
    expect(of(proposal, 'init').every((b) => b.reason === 'earliest free slot on its lightest day')).toBe(true);
  });

  it('an envelope with preferences is laid out before a larger neutral one', () => {
    const db = workDb();
    // Acme (600m, neutral) would take every 09:00 slot first under the neutral order.
    setLayoutPreferences(db, 'project', 'init', { day_parts: { morning: 1 } });
    const proposal = proposeWeekLayout(db, WEEK, { from: FROM });
    expect(of(proposal, 'init').map((b) => b.local_start)).toEqual(['09:00', '09:00', '09:00']);
    expect(of(proposal, 'init').every((b) => b.reason.startsWith('preferred morning'))).toBe(true);
    expect(overlaps(proposal.blocks)).toBe(false);
  });

  it('spreads an envelope across days before stacking, and stacks when the fit is worth it', () => {
    const db = workDb();
    setLayoutPreferences(db, 'project', 'glbx', { day_parts: { midday: 1 }, max_block_minutes: 60, min_block_minutes: 60 });
    const proposal = proposeWeekLayout(db, WEEK, { from: FROM, only: ['project:glbx'] });
    // Five hours, five days: one midday hour each rather than a stack on Monday.
    expect(of(proposal, 'glbx').map((b) => [b.local_day, b.local_start])).toEqual([
      ['2026-07-13', '12:00'],
      ['2026-07-14', '12:00'],
      ['2026-07-15', '12:00'],
      ['2026-07-16', '12:00'],
      ['2026-07-17', '12:00'],
    ]);
    // Seven hours: once every day has one, a second midday hour beats a neutral hour elsewhere.
    createProject(db, { id: 'hooli', name: 'Hooli', prefix: 'HOOL', weekly_budget_minutes: 420 });
    setLayoutPreferences(db, 'project', 'hooli', { day_parts: { midday: 1 }, max_block_minutes: 60, min_block_minutes: 60 });
    const stacked = proposeWeekLayout(db, WEEK, { from: FROM, only: ['project:hooli'] });
    expect(of(stacked, 'hooli').map((b) => [b.local_day, b.local_start, b.score])).toEqual([
      ['2026-07-13', '12:00', 1],
      ['2026-07-13', '13:00', 1],
      ['2026-07-14', '12:00', 1],
      ['2026-07-14', '13:00', 1],
      ['2026-07-15', '12:00', 1],
      ['2026-07-16', '12:00', 1],
      ['2026-07-17', '12:00', 1],
    ]);
  });

  it('gives a preferred day a bonus and carries the score and reason', () => {
    const db = workDb();
    setLayoutPreferences(db, 'project', 'init', { preferred_days: [4], max_block_minutes: 300 });
    const proposal = proposeWeekLayout(db, WEEK, { from: FROM, only: ['project:init'] });
    expect(proposal.blocks).toHaveLength(1);
    expect(proposal.blocks[0]).toMatchObject({ local_day: '2026-07-16', local_start: '09:00', minutes: 300, score: 0.25 });
    expect(proposal.blocks[0].reason).toContain('preferred day');
  });

  it('is deterministic with preferences set', () => {
    const db = workDb();
    setDayShape(db, 'work', { morning: { deep: 1 }, afternoon: { light: 1 }, evening: { passive: 1 } });
    setLayoutPreferences(db, 'project', 'acme', { energy: 'deep', never: [{ days: [3], start: '09:00', end: '12:00' }] });
    setLayoutPreferences(db, 'project', 'glbx', { energy: 'light', max_blocks_per_day: 1 });
    setLayoutPreferences(db, 'project', 'init', { day_parts: { midday: 0.5 }, preferred_days: [2, 4] });
    insertTimeEntry(db, { start_at: '2026-07-14T10:00:00Z', end_at: '2026-07-14T11:00:00Z', status: 'UNCONFIRMED', source: 'gcal-sync', external_id: 'm1', is_meeting: true });
    const first = proposeWeekLayout(db, WEEK, { from: FROM });
    for (let i = 0; i < 3; i++) expect(proposeWeekLayout(db, WEEK, { from: FROM })).toEqual(first);
    expect(overlaps(first.blocks)).toBe(false);
    // Nothing was written by proposing.
    expect((db.prepare("SELECT COUNT(*) AS n FROM time_entry WHERE source != 'gcal-sync'").get() as { n: number }).n).toBe(0);
  });
});

describe('hard constraints', () => {
  it('never windows, allowed days and the daily block limit are never broken', () => {
    const db = workDb();
    setLayoutPreferences(db, 'project', 'acme', {
      never: [{ start: '09:00', end: '10:30' }, { days: [5], start: '00:00', end: '24:00' }],
      max_blocks_per_day: 1,
      max_block_minutes: 120,
    });
    setLayoutPreferences(db, 'project', 'glbx', { only_days: [2, 4], max_block_minutes: 60, min_block_minutes: 30 });
    const proposal = proposeWeekLayout(db, WEEK, { from: FROM });
    const acme = of(proposal, 'acme');
    expect(acme.length).toBeGreaterThan(0);
    expect(acme.every((b) => mins(b.local_start) >= 10 * 60 + 30)).toBe(true);
    expect(acme.some((b) => b.local_day === '2026-07-17')).toBe(false); // Friday is a never day
    expect(new Set(acme.map((b) => b.local_day)).size).toBe(acme.length); // one block a day
    // One two-hour block on each of four days: 480 of 600 placed, the rest reported.
    expect(acme.reduce((s, b) => s + b.minutes, 0)).toBe(480);
    expect(proposal.unplaced).toMatchObject([
      { envelope_id: 'acme', minutes: 120, reason: 'its daily block limit is reached on every day with free time' },
    ]);
    const glbx = of(proposal, 'glbx');
    expect(glbx.reduce((s, b) => s + b.minutes, 0)).toBe(300);
    expect(glbx.every((b) => ['2026-07-14', '2026-07-16'].includes(b.local_day) && b.minutes <= 60)).toBe(true);
    expect(overlaps(proposal.blocks)).toBe(false);
  });

  it('an explicit maximum block length is not stretched to absorb a sliver', () => {
    const db = workDb();
    insertTimeEntry(db, { start_at: '2026-07-13T09:45:00Z', end_at: '2026-07-13T17:00:00Z', status: 'UNCONFIRMED', source: 'gcal-sync', external_id: 'm2', is_meeting: true });
    setLayoutPreferences(db, 'project', 'glbx', { max_block_minutes: 30, min_block_minutes: 30 });
    const proposal = proposeWeekLayout(db, WEEK, { from: FROM, only: ['project:glbx'] });
    expect(proposal.blocks.every((b) => b.minutes === 30)).toBe(true);
    expect(proposal.proposed_minutes).toBe(300);
  });

  it('min_gap_minutes keeps short blocks apart instead of back to back', () => {
    const db = workDb();
    setLayoutPreferences(db, 'project', 'glbx', { max_block_minutes: 30, min_block_minutes: 30, min_gap_minutes: 90 });
    const proposal = proposeWeekLayout(db, WEEK, { from: FROM, only: ['project:glbx'] });
    const blocks = of(proposal, 'glbx');
    expect(proposal.proposed_minutes).toBe(300);
    for (const a of blocks) {
      for (const b of blocks) {
        if (a === b || a.start > b.start) continue;
        expect(Date.parse(b.start) - Date.parse(a.end)).toBeGreaterThanOrEqual(90 * 60_000);
      }
    }
    // Two a day at 09:00 and 11:00: the second start is exactly one gap after the first ends.
    expect(blocks.map((b) => [b.local_day, b.local_start])).toEqual([
      ['2026-07-13', '09:00'],
      ['2026-07-13', '11:00'],
      ['2026-07-14', '09:00'],
      ['2026-07-14', '11:00'],
      ['2026-07-15', '09:00'],
      ['2026-07-15', '11:00'],
      ['2026-07-16', '09:00'],
      ['2026-07-16', '11:00'],
      ['2026-07-17', '09:00'],
      ['2026-07-17', '11:00'],
    ]);
    expect(() => setLayoutPreferences(db, 'project', 'glbx', { min_gap_minutes: 10 })).toThrow(/min_gap_minutes/);
  });

  it('does not strand a short stretch it likes in front of a block', () => {
    const db = workDb();
    setDayShape(db, 'work', { midday: { light: 0.25 }, afternoon: { light: 1 } });
    // Lunch is off limits, which leaves 13:30-14:00 of midday before the afternoon starts.
    setLayoutPreferences(db, 'project', 'glbx', { energy: 'light', never: [{ start: '12:00', end: '13:30' }], max_block_minutes: 90 });
    const proposal = proposeWeekLayout(db, WEEK, { from: FROM, only: ['project:glbx'] });
    // Starting at 14:00 would score higher but waste the half hour; the block starts at 13:30.
    expect(of(proposal, 'glbx').slice(0, 1)).toMatchObject([{ local_day: '2026-07-13', local_start: '13:30', local_end: '15:00', score: 0.75 }]);
    expect(of(proposal, 'glbx').every((b) => b.local_start !== '14:00')).toBe(true);
  });

  it('never proposes an avoided part of the day: the need comes back with the reason', () => {
    const db = workDb();
    setLayoutPreferences(db, 'project', 'glbx', { day_parts: { morning: -1, midday: -1, afternoon: 1 } });
    // Only the mornings and middays are still free.
    for (const day of ['13', '14', '15', '16', '17']) {
      insertTimeEntry(db, { start_at: `2026-07-${day}T14:00:00Z`, end_at: `2026-07-${day}T17:00:00Z`, status: 'UNCONFIRMED', source: 'gcal-sync', external_id: `pm-${day}`, is_meeting: true });
    }
    const proposal = proposeWeekLayout(db, WEEK, { from: FROM, only: ['project:glbx'] });
    expect(proposal.blocks).toEqual([]);
    expect(proposal.unplaced).toMatchObject([
      { envelope_id: 'glbx', minutes: 300, reason: 'only avoided times of day are left' },
    ]);
  });

  it('a block stops at the edge of an avoided part instead of running into it', () => {
    const db = workDb();
    setLayoutPreferences(db, 'project', 'glbx', { day_parts: { midday: 1, afternoon: -1 }, max_block_minutes: 240 });
    const proposal = proposeWeekLayout(db, WEEK, { from: FROM, only: ['project:glbx'] });
    expect(proposal.blocks.every((b) => mins(b.local_end) <= 14 * 60)).toBe(true);
    expect(proposal.proposed_minutes).toBe(300);
  });

  it('an over-full week keeps every rule and reports what did not fit', () => {
    const db = freshDb();
    createProject(db, { id: 'acme', name: 'Acme Corp', prefix: 'ACME', weekly_budget_minutes: 1800 });
    createProject(db, { id: 'glbx', name: 'Globex', prefix: 'GLBX', weekly_budget_minutes: 1500 });
    createProject(db, { id: 'init', name: 'Initech', prefix: 'INIT', weekly_budget_minutes: 600 });
    setDayShape(db, 'work', { morning: { deep: 1 }, afternoon: { deep: -1, light: 1 }, midday: { deep: -1 } });
    setLayoutPreferences(db, 'project', 'acme', { energy: 'deep' });
    setLayoutPreferences(db, 'project', 'glbx', { energy: 'light', never: [{ start: '09:00', end: '12:00' }] });
    createAvailabilityOverride(db, { start: '2026-07-15T00:00:00Z', end: '2026-07-16T00:00:00Z', available: 0, category_id: null, reason: 'off' });
    const proposal = proposeWeekLayout(db, WEEK, { from: FROM });
    expect(overlaps(proposal.blocks)).toBe(false);
    // 65h asked of a 32h week (Wednesday is blocked).
    expect(proposal.proposed_minutes).toBe(4 * 8 * 60);
    expect(proposal.blocks.some((b) => b.local_day === '2026-07-15')).toBe(false);
    for (const b of proposal.blocks) {
      expect(mins(b.local_start)).toBeGreaterThanOrEqual(9 * 60);
      expect(mins(b.local_end)).toBeLessThanOrEqual(17 * 60);
      expect(realMinutes(b)).toBe(b.minutes);
    }
    // Deep work stays in the mornings (4 x 3h) and is reported short, not pushed into the afternoon.
    expect(of(proposal, 'acme').every((b) => mins(b.local_end) <= 12 * 60)).toBe(true);
    expect(of(proposal, 'acme').reduce((s, b) => s + b.minutes, 0)).toBe(720);
    expect(of(proposal, 'glbx').every((b) => mins(b.local_start) >= 12 * 60)).toBe(true);
    const unplaced = Object.fromEntries(proposal.unplaced.map((u) => [u.envelope_id, u]));
    expect(unplaced.acme).toMatchObject({ minutes: 1080, reason: 'only avoided times of day are left' });
    // By the time light work ran out of afternoons, deep work had taken every morning.
    expect(unplaced.glbx).toMatchObject({ minutes: 300, reason: 'no free time left in its window' });
    expect(unplaced.init.reason).toBe('no free time left in its window');
    expect(proposal.proposed_minutes + proposal.unplaced.reduce((s, u) => s + u.minutes, 0)).toBe(3900);
  });
});

describe('daylight and timezones (America/Chicago)', () => {
  function central() {
    const db = freshDb();
    updateCategory(db, 'work', { timezone: 'America/Chicago' });
    updateCategory(db, 'personal', { timezone: 'America/Chicago' });
    createProject(db, { id: 'acme', name: 'Acme Corp', prefix: 'ACME', weekly_budget_minutes: 600 });
    createProject(db, { id: 'fit', name: 'Fitness', prefix: 'FIT', category_id: 'personal' });
    const ride = createGoal(db, { project_id: 'fit', title: 'Riding', target_minutes: 360, refill_period: 'week' });
    return { db, ride };
  }

  it('regression: an outdoor daylight activity is never proposed after dark in December', () => {
    clock('2026-12-07T12:00:00Z');
    const DEC = '2026-12-07';
    const { db, ride } = central();
    // Evenings and weekends: the window the neutral layout fills from 18:00.
    updateCategory(db, 'personal', { default_window: { days: [0, 1, 2, 3, 4, 5, 6], start: '06:00', end: '22:00' } });
    const sunset = mins(DEFAULT_LAYOUT_CONFIG.daylight['12'].sunset);
    const sunrise = mins(DEFAULT_LAYOUT_CONFIG.daylight['12'].sunrise);
    // Daytime is busy all week; only 16:00 onward is free.
    for (let d = 7; d <= 13; d++) {
      const day = String(d).padStart(2, '0');
      createAvailabilityOverride(db, { start: `2026-12-${day}T12:00:00Z`, end: `2026-12-${day}T22:00:00Z`, available: 0, category_id: null, reason: 'busy' });
    }
    const dark = proposeWeekLayout(db, DEC, { only: [`goal:${ride.id}`], from: '2026-12-07T06:00:00Z' });
    expect(dark.proposed_minutes).toBe(360);
    expect(dark.blocks.every((b) => mins(b.local_end) > sunset)).toBe(true); // neutral: every ride runs into the dark

    setLayoutPreferences(db, 'goal', String(ride.id), { daylight_only: true });
    const lit = proposeWeekLayout(db, DEC, { only: [`goal:${ride.id}`], from: '2026-12-07T06:00:00Z' });
    // 16:00 to 16:45 is all the daylight left each day: under an hour, so nothing is forced in.
    expect(lit.blocks).toEqual([]);
    expect(lit.unplaced).toMatchObject([
      { minutes: 360, reason: 'the free time left is outside its allowed hours (never windows, allowed days, daylight or the gap between blocks)' },
    ]);
    // With short rides allowed, each one fits the last of the light and nothing ends after sunset.
    setLayoutPreferences(db, 'goal', String(ride.id), { min_block_minutes: 30 });
    const short = proposeWeekLayout(db, DEC, { only: [`goal:${ride.id}`], from: '2026-12-07T06:00:00Z' });
    expect(short.blocks).toHaveLength(7);
    for (const b of short.blocks) {
      expect(mins(b.local_start)).toBeGreaterThanOrEqual(sunrise);
      expect(mins(b.local_end)).toBeLessThanOrEqual(sunset);
      expect([b.local_start, b.local_end]).toEqual(['16:00', '16:45']);
      expect(b.reason).toContain('in daylight');
    }
    expect(short.unplaced).toMatchObject([{ minutes: 45 }]);
  });

  it('daylight bounds follow the month table and a configured override', () => {
    clock('2026-12-07T12:00:00Z');
    const DEC = '2026-12-07';
    const { db, ride } = central();
    updateCategory(db, 'personal', { default_window: { days: [6, 0], start: '05:00', end: '22:00' } });
    setLayoutPreferences(db, 'goal', String(ride.id), { daylight_only: true, max_block_minutes: 180, day_parts: { early_morning: 1, morning: 0.5 } });
    const proposal = proposeWeekLayout(db, DEC, { only: [`goal:${ride.id}`], from: '2026-12-07T06:00:00Z' });
    // Early is preferred, but not before the December sunrise.
    expect(proposal.blocks.map((b) => [b.local_day, b.local_start, b.local_end])).toEqual([
      ['2026-12-12', '07:30', '10:30'],
      ['2026-12-13', '07:30', '10:30'],
    ]);
    setLayoutConfig(db, { daylight: { '12': { sunrise: '08:15', sunset: '16:00' } } });
    const later = proposeWeekLayout(db, DEC, { only: [`goal:${ride.id}`], from: '2026-12-07T06:00:00Z' });
    expect(later.blocks.map((b) => b.local_start)).toEqual(['08:15', '08:15']);
  });

  it("window 'any' lets an early activity sit outside the category window", () => {
    clock('2026-07-13T08:00:00Z');
    const { db, ride } = central();
    // Personal default: evenings and weekends. The work day is a meeting-free 09:00-17:00.
    setLayoutPreferences(db, 'goal', String(ride.id), {
      window: 'any',
      daylight_only: true,
      day_parts: { early_morning: 1 },
      never: [{ days: [1, 2, 3, 4, 5], start: '09:00', end: '17:00' }],
      max_block_minutes: 90,
      max_blocks_per_day: 1,
    });
    const proposal = proposeWeekLayout(db, WEEK, { only: [`goal:${ride.id}`], from: '2026-07-13T05:00:00Z' });
    expect(proposal.proposed_minutes).toBe(360);
    expect(proposal.blocks.every((b) => b.local_start === '06:00' && b.local_end === '07:30')).toBe(true);
    expect(proposal.blocks.every((b) => b.reason.includes('outside the category window allowed'))).toBe(true);
    expect(new Set(proposal.blocks.map((b) => b.local_day)).size).toBe(4);
  });

  it('spring forward (Sunday 8 March 2026): wall-clock preferences hold on both sides', () => {
    clock('2026-03-02T15:00:00Z');
    const SPRING = '2026-03-02';
    const { db, ride } = central();
    updateCategory(db, 'personal', { default_window: { days: [6, 0], start: '00:00', end: '22:00' } });
    setLayoutPreferences(db, 'goal', String(ride.id), { daylight_only: true, day_parts: { morning: 1 }, max_block_minutes: 180 });
    setDayShape(db, 'work', { morning: { deep: 1 } });
    setLayoutPreferences(db, 'project', 'acme', { energy: 'deep' });
    const proposal = proposeWeekLayout(db, SPRING, { from: '2026-03-02T06:00:00Z' });
    expect(overlaps(proposal.blocks)).toBe(false);
    // Saturday is CST, Sunday is CDT: both rides start at 08:00 on the wall clock.
    expect(of(proposal, ride.id).map((b) => [b.local_day, b.local_start, b.local_end, b.start])).toEqual([
      ['2026-03-07', '08:00', '11:00', '2026-03-07T14:00:00Z'],
      ['2026-03-08', '08:00', '11:00', '2026-03-08T13:00:00Z'],
    ]);
    for (const b of proposal.blocks) expect(realMinutes(b)).toBe(b.minutes);
    expect(of(proposal, 'acme').every((b) => b.local_start === '09:00')).toBe(true);
    expect(proposeWeekLayout(db, SPRING, { from: '2026-03-02T06:00:00Z' })).toEqual(proposal);
  });

  it('spring forward: a block never lands in the hour that does not exist', () => {
    clock('2026-03-02T15:00:00Z');
    const SPRING = '2026-03-02';
    const { db, ride } = central();
    updateCategory(db, 'personal', { default_window: { days: [0], start: '00:00', end: '06:00' } });
    setLayoutConfig(db, { day_parts: { small_hours: { start: '01:00', end: '04:00' } } });
    setLayoutPreferences(db, 'goal', String(ride.id), { day_parts: { small_hours: 1 }, max_block_minutes: 60, min_block_minutes: 60 });
    const proposal = proposeWeekLayout(db, SPRING, { only: [`goal:${ride.id}`], from: '2026-03-08T06:00:00Z' });
    // 00:00 CST to 06:00 CDT is five real hours; 02:00-03:00 is skipped by the clock.
    expect(proposal.proposed_minutes).toBe(300);
    expect(overlaps(proposal.blocks)).toBe(false);
    expect(proposal.blocks.map((b) => b.local_start)).toEqual(['00:00', '01:00', '03:00', '04:00', '05:00']);
    // The two hours inside the preferred part were taken first, at full score.
    expect(proposal.blocks.filter((b) => b.score === 1).map((b) => b.local_start)).toEqual(['01:00', '03:00']);
    for (const b of proposal.blocks) expect(realMinutes(b)).toBe(60);
  });

  it('fall back (Sunday 1 November 2026): the repeated hour is used once per instant', () => {
    clock('2026-10-26T15:00:00Z');
    const FALL = '2026-10-26';
    const { db, ride } = central();
    updateCategory(db, 'personal', { default_window: { days: [6, 0], start: '00:00', end: '22:00' } });
    setLayoutPreferences(db, 'goal', String(ride.id), { daylight_only: true, day_parts: { morning: 1 }, max_block_minutes: 180 });
    const proposal = proposeWeekLayout(db, FALL, { only: [`goal:${ride.id}`], from: '2026-10-26T05:00:00Z' });
    // Saturday is CDT (October sunrise 07:30), Sunday is CST (November sunrise 07:00); morning starts 08:00 on both.
    expect(proposal.blocks.map((b) => [b.local_day, b.local_start, b.local_end, b.start])).toEqual([
      ['2026-10-31', '08:00', '11:00', '2026-10-31T13:00:00Z'],
      ['2026-11-01', '08:00', '11:00', '2026-11-01T14:00:00Z'],
    ]);

    // Small hours across the repeated 01:00: six real hours between 00:00 CDT and 05:00 CST.
    updateCategory(db, 'personal', { default_window: { days: [0], start: '00:00', end: '05:00' } });
    setLayoutPreferences(db, 'goal', String(ride.id), null);
    setLayoutPreferences(db, 'goal', String(ride.id), { max_block_minutes: 60, min_block_minutes: 60, day_parts: { early_morning: 0.5 } });
    const night = proposeWeekLayout(db, FALL, { only: [`goal:${ride.id}`], from: '2026-11-01T05:00:00Z' });
    expect(night.proposed_minutes).toBe(360);
    expect(new Set(night.blocks.map((b) => b.start)).size).toBe(6);
    expect(overlaps(night.blocks)).toBe(false);
    expect(night.blocks.filter((b) => b.local_start === '01:00')).toHaveLength(2);
    for (const b of night.blocks) expect(realMinutes(b)).toBe(60);
  });
});

describe('MCP tools', () => {
  const tool = (db: ReturnType<typeof freshDb>, name: string) => {
    const found = buildTools(db).find((t) => t.name === name);
    if (!found) throw new Error(`tool ${name} not found`);
    return found;
  };

  it('set, read back, lay out, ignore, clear', async () => {
    const db = workDb();
    await tool(db, 'set_day_shape').handler({ category_id: 'work', shape: { afternoon: { light: 1 } } });
    const set = await tool(db, 'set_layout_preferences').handler({
      envelope_type: 'project',
      envelope_id: 'glbx',
      preferences: { energy: 'light', max_block_minutes: 60 },
    });
    expect(set.preferences).toEqual({ energy: 'light', max_block_minutes: 60 });
    const one = await tool(db, 'get_layout_preferences').handler({ envelope_type: 'project', envelope_id: 'glbx' });
    expect(one.preferences).toEqual({ energy: 'light', max_block_minutes: 60 });
    const all = await tool(db, 'get_layout_preferences').handler({});
    expect(all.day_shapes).toEqual({ work: { afternoon: { light: 1 } } });
    expect(all.envelopes).toEqual([{ envelope_type: 'project', envelope_id: 'glbx', preferences: { energy: 'light', max_block_minutes: 60 } }]);
    expect(Object.keys(all.config.day_parts)).toEqual(['early_morning', 'morning', 'midday', 'afternoon', 'evening']);

    const proposal = await tool(db, 'propose_week_layout').handler({ only: ['project:glbx'], from: FROM });
    expect(proposal.blocks.every((b: ProposedBlock) => mins(b.local_start) >= 14 * 60 && b.minutes === 60)).toBe(true);
    const plain = await tool(db, 'propose_week_layout').handler({ only: ['project:glbx'], from: FROM, ignore_preferences: true });
    expect(plain.blocks[0]).toMatchObject({ local_start: '09:00', minutes: 120 });

    const config = await tool(db, 'set_layout_config').handler({ preferred_day_bonus: 0.5 });
    expect(config.config.preferred_day_bonus).toBe(0.5);
    await expect(tool(db, 'set_layout_preferences').handler({ envelope_type: 'project', envelope_id: 'glbx' })).rejects.toThrow(/preferences is required/);
    await expect(tool(db, 'set_day_shape').handler({ category_id: 'work' })).rejects.toThrow(/shape is required/);
    const cleared = await tool(db, 'set_layout_preferences').handler({ envelope_type: 'project', envelope_id: 'glbx', preferences: null });
    expect(cleared.preferences).toBeNull();
    expect((await tool(db, 'set_day_shape').handler({ category_id: 'work', shape: null })).shape).toBeNull();
  });
});
