import { describe, it, expect } from 'vitest';
import {
  blockState,
  buildStateLookup,
  filterEnvelopes,
  groupEnvelopes,
  rowState,
} from '../src/gui/app/lib/envelope-state';
import type { BudgetEnvelope } from '../src/gui/app/types';

/**
 * Visual direction C: color encodes envelope state, not project
 * identity. These pin the mapping from `getEnvelopes` rows to the
 * state a block stripe / rail bar takes.
 */

function row(partial: Partial<BudgetEnvelope> & Pick<BudgetEnvelope, 'envelope_type' | 'envelope_id'>): BudgetEnvelope {
  return {
    title: partial.envelope_id,
    assigned: 600,
    activity: { confirmed_minutes: 0, scheduled_minutes: 0 },
    available: 600,
    funding: 'on_track',
    status_line: 'On track',
    needed_minutes: 0,
    project_id: 'acme',
    ...partial,
  };
}

describe('rowState', () => {
  it('maps funding straight through, except an uncapped project reads neutral', () => {
    expect(rowState(row({ envelope_type: 'project', envelope_id: 'acme', funding: 'overspent' }))).toBe('overspent');
    expect(rowState(row({ envelope_type: 'goal', envelope_id: '1', funding: 'underfunded' }))).toBe('underfunded');
    expect(rowState(row({ envelope_type: 'project', envelope_id: 'acme', funding: 'snoozed', assigned: null }))).toBe('snoozed');
    expect(rowState(row({ envelope_type: 'project', envelope_id: 'acme', funding: 'on_track', assigned: null }))).toBe('neutral');
    expect(rowState(undefined)).toBe('neutral');
  });
});

describe('blockState', () => {
  const lookup = buildStateLookup([
    row({ envelope_type: 'project', envelope_id: 'acme', funding: 'overspent' }),
    row({ envelope_type: 'goal', envelope_id: '7', funding: 'underfunded' }),
    row({ envelope_type: 'habit', envelope_id: '3', funding: 'on_track' }),
  ]);
  it('a task placement takes its project cap state', () => {
    expect(blockState(lookup, { kind: 'placement', project_id: 'acme', goal_id: null })).toBe('overspent');
  });
  it('a goal block takes the goal state, not the project cap', () => {
    expect(blockState(lookup, { kind: 'placement', project_id: 'acme', goal_id: 7 })).toBe('underfunded');
  });
  it('a habit instance takes the habit state; a completed one is done', () => {
    expect(blockState(lookup, { kind: 'habit', habit_id: 3, complete: false })).toBe('on_track');
    expect(blockState(lookup, { kind: 'habit', habit_id: 3, complete: true })).toBe('done');
  });
  it('meetings are neutral, confirmed time is done, unknown envelopes are neutral', () => {
    expect(blockState(lookup, { kind: 'meeting' })).toBe('neutral');
    expect(blockState(lookup, { kind: 'logged' })).toBe('done');
    expect(blockState(lookup, { kind: 'placement', project_id: 'nope', goal_id: null })).toBe('neutral');
    expect(blockState(lookup, { kind: 'placement', project_id: null, goal_id: null })).toBe('neutral');
  });
});

describe('groupEnvelopes / filterEnvelopes', () => {
  const meta = {
    acme: { name: 'Acme', color: '#000', category_id: 'work' },
    home: { name: 'Home', color: '#000', category_id: 'personal' },
  };
  const rows = [
    row({ envelope_type: 'habit', envelope_id: '3', project_id: 'home', title: 'Run' }),
    row({ envelope_type: 'project', envelope_id: 'home', project_id: 'home', title: 'Home' }),
    row({ envelope_type: 'goal', envelope_id: '7', project_id: 'acme', title: 'Cert' }),
    row({ envelope_type: 'project', envelope_id: 'acme', project_id: 'acme', title: 'Acme' }),
  ];
  it('groups work first and leads each project with its own envelope', () => {
    const groups = groupEnvelopes(rows, meta);
    expect(groups.map((g) => g.category)).toEqual(['work', 'personal']);
    expect(groups[0].rows.map((r) => r.title)).toEqual(['Acme', 'Cert']);
    expect(groups[1].rows.map((r) => r.title)).toEqual(['Home', 'Run']);
  });
  it('filters to the category view, passing everything for all', () => {
    expect(filterEnvelopes(rows, 'work', meta).map((r) => r.title).sort()).toEqual(['Acme', 'Cert']);
    expect(filterEnvelopes(rows, 'all', meta)).toHaveLength(4);
  });
});
