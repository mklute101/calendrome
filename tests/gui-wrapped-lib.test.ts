import { describe, it, expect } from 'vitest';
import { parseYearFromHash } from '../src/gui/app/lib/route.js';
import { buildDeck, wrappedHref } from '../src/gui/app/lib/wrapped-deck.js';
import { ARCHETYPE_NAMES, archetypeName, clockWord, copyFor, hoursWord } from '../src/gui/app/lib/wrapped-copy.js';
import { shareSpec, splitNumbers } from '../src/gui/app/lib/wrapped-share-spec.js';
import type { WrappedCardId, WrappedPayload } from '../src/gui/app/types.js';

/**
 * The window-free halves of the Wrapped GUI: hash parsing, deck
 * assembly, copy templates and the share-card spec. The server
 * builder is covered in wrapped.test.ts; this file proves the GUI
 * turns any payload shape into cards without leaving a slot empty.
 */

const FULL: WrappedPayload = {
  year: 2026,
  generated_at: '2026-12-02T15:00:00Z',
  category_id: null,
  deck: ['intro', 'top_projects', 'archetype', 'shape', 'deep_hour', 'got_away', 'habits', 'goals', 'weeks_kept', 'agents', 'roast', 'outro'],
  totals: { work_minutes: 24_720, meeting_minutes: 3000, goal_minutes: 1200, habit_minutes: 600, tracked_minutes: 26_520, worked_days: 159, entries: 640, first_day: '2026-01-05', last_day: '2026-12-01' },
  top_projects: {
    total_minutes: 24_720,
    projects: [
      { project_id: 'acme', name: 'Acme', color: '#58a6ff', minutes: 15_000, meeting_minutes: 2000, share: 0.607 },
      { project_id: 'globex', name: 'Globex', color: null, minutes: 9720, meeting_minutes: 1000, share: 0.393 },
    ],
  },
  archetype: {
    letters: 'ILRJ',
    axes: {
      planning: { letter: 'I', placement_share: 0.35, placement_minutes: 8000, manual_minutes: 15_000 },
      chronotype: { letter: 'L', median_start_hour: 9.5 },
      estimate: { letter: 'R', ratio: 0.9, tasks: 120, estimated_minutes: 9000, actual_minutes: 8100 },
      focus: { letter: 'J', mean_projects_per_day: 1.8, worked_days: 159 },
    },
  },
  shape: {
    weeks: Array.from({ length: 52 }, (_, i) => ({ week_start: `2026-W${i}`, minutes: i === 20 ? 1800 : 400 })),
    peak: { week_start: '2026-05-18', minutes: 1800 },
    quietest: { week_start: '2026-07-06', minutes: 0 },
    zero_weeks: 2,
    longest_run_weeks: 19,
  },
  deep_hour: { by_hour: Array.from({ length: 24 }, (_, i) => (i === 9 ? 3000 : 500)), peak_hour: 9, peak_minutes: 3000, peak_share: 0.21, morning_share: 0.61 },
  got_away: { task_id: 7, title: 'Migrate the thing', project_id: 'acme', sessions: 24, minutes: 2100, estimate_minutes: 240, ratio: 8.75, first_session: '2026-02-03', last_session: '2026-09-30', span_days: 239, runner_up: { title: 'Fix the other thing', sessions: 11 } },
  habits: {
    habits: [{ habit_id: 1, title: 'Run', project_id: 'home', completed: 40, skipped: 12, longest_streak_weeks: 6, current_streak_weeks: 2, met_weeks: 30, counted_weeks: 44 }],
    best: { habit_id: 1, longest_streak_weeks: 6 },
    total_completed: 40,
  },
  goals: { goals: [{ goal_id: 1, title: 'Cert', project_id: 'acme', flavor: 'by_date', target_minutes: 1800, confirmed_minutes: 1200, active: true }], total_minutes: 1200 },
  weeks_kept: { counted: 20, kept: 14, by_mode: { light: { total: 2, kept: 2 }, perfect: { total: 0, kept: 0 }, normal: { total: 18, kept: 12 }, ambitious: { total: 0, kept: 0 } }, longest_run: 5 },
  agents: { runs: 12, succeeded: 10, failed: 2, minutes: 900, agents: 2, top_agent: 'overnight/bugs', review_open: 3 },
  roast: { kind: 'skipped_habit', title: 'Stretch', count: 31, minutes: null, project_id: 'home' },
};

const EMPTY: WrappedPayload = {
  ...FULL,
  deck: ['intro', 'outro'],
  totals: { work_minutes: 0, meeting_minutes: 0, goal_minutes: 0, habit_minutes: 0, tracked_minutes: 0, worked_days: 0, entries: 0, first_day: null, last_day: null },
  top_projects: null, archetype: null, shape: null, deep_hour: null, got_away: null, habits: null, goals: null, weeks_kept: null, agents: null, roast: null,
};

describe('parseYearFromHash', () => {
  it('reads a four-digit year off the wrapped route and rejects anything else', () => {
    expect(parseYearFromHash('#/wrapped?year=2025')).toBe(2025);
    expect(parseYearFromHash('#/wrapped')).toBeNull();
    expect(parseYearFromHash('#/wrapped?year=25')).toBeNull();
    expect(parseYearFromHash('#/wrapped?year=next')).toBeNull();
    expect(wrappedHref(2024)).toBe('#/wrapped?year=2024');
  });
});

describe('buildDeck', () => {
  it('follows the payload deck order and gives every card a headline', () => {
    const deck = buildDeck(FULL);
    expect(deck.map((c) => c.id)).toEqual(FULL.deck);
    for (const c of deck) {
      expect(c.copy.kicker.length).toBeGreaterThan(0);
      expect(c.copy.headline.length).toBeGreaterThan(0);
      expect(c.copy.body).not.toMatch(/undefined|NaN|\{/);
    }
  });

  it('an empty year is two cards that say so', () => {
    const deck = buildDeck(EMPTY);
    expect(deck.map((c) => c.id)).toEqual(['intro', 'outro']);
    expect(deck[0].copy.headline).toBe('A blank year.');
    expect(deck[1].copy.body).toMatch(/Nothing to wrap/);
  });
});

describe('copy', () => {
  it('names all sixteen archetypes and composes a fallback', () => {
    expect(Object.keys(ARCHETYPE_NAMES)).toHaveLength(16);
    for (const a of 'PI') for (const b of 'LO') for (const c of 'DR') for (const d of 'MJ') {
      expect(ARCHETYPE_NAMES[a + b + c + d]).toBeTruthy();
    }
    expect(archetypeName('ILRJ')).toBe('The Sunrise Scrambler');
    expect(archetypeName('XOXX')).toBe('The Nocturnal Improviser');
  });

  it('formats hours and clock words the way the cards read them', () => {
    expect(hoursWord(60)).toBe('1 hour');
    expect(hoursWord(90)).toBe('1.5 hours');
    expect(hoursWord(24_720)).toBe('412 hours');
    expect(clockWord(9)).toBe('9 am');
    expect(clockWord(14.5)).toBe('2:30 pm');
    expect(clockWord(0)).toBe('12 am');
  });

  it('each roast kind has its own line', () => {
    const kinds = ['skipped_habit', 'snoozed_envelope', 'review_backlog', 'estimate_miss'] as const;
    const heads = kinds.map((kind) => copyFor('roast', { ...FULL, roast: { kind, title: 'Thing', count: 3, minutes: 120, project_id: null } }).headline);
    expect(new Set(heads).size).toBe(4);
  });
});

describe('splitNumbers', () => {
  it('flags every figure with its unit so the share card can blur it', () => {
    expect(splitNumbers('744 hours on the record.')).toEqual([
      { text: '744', numeric: true },
      { text: ' hours on the record.', numeric: false },
    ]);
    expect(splitNumbers('420h, 56% of your work, 10.5x, 11:15 am').filter((t) => t.numeric).map((t) => t.text))
      .toEqual(['420h', '56%', '10.5x', '11:15']);
    expect(splitNumbers('No numbers here')).toEqual([{ text: 'No numbers here', numeric: false }]);
    expect(splitNumbers('')).toEqual([]);
  });
});

describe('shareSpec', () => {
  it('produces a drawable spec for every card, with bars only where there is a series', () => {
    const deck = buildDeck(FULL);
    const withBars: WrappedCardId[] = [];
    for (const card of deck) {
      const spec = shareSpec(card, FULL);
      expect(spec.filename).toBe(`calendrome-wrapped-2026-${card.id.replace(/_/g, '-')}.png`);
      expect(spec.headline).toBe(card.copy.headline);
      if (spec.bars) withBars.push(card.id);
    }
    expect(withBars).toEqual(['top_projects', 'shape', 'deep_hour']);
  });
});
