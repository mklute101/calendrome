import { describe, expect, it } from 'vitest';
import {
  ceilingLine,
  lockLabel,
  modeTitle,
  summaryRows,
} from '../src/gui/app/lib/week-plan.js';
import { blockProjects, pickerRows, PROJECT_BLOCK_MINUTES } from '../src/gui/app/lib/picker-rows.js';
import type { KeptEnvelopeSummary } from '../src/gui/app/types.js';

const FACTORS = { light: 0.5, perfect: 0.75, normal: 1, ambitious: 1.25 };

describe('week plan bar wording', () => {
  it('names the factor and the ceiling rule in a mode tooltip', () => {
    expect(modeTitle('light', FACTORS)).toMatch(/at 50%/);
    expect(modeTitle('ambitious', FACTORS)).toMatch(/at 125%/);
    expect(modeTitle('light', FACTORS)).toMatch(/ceilings ask first/);
  });

  it('writes a ceiling confirm row in hours, flagging billable time', () => {
    const base = {
      envelope_type: 'project' as const,
      envelope_id: 'acme',
      title: 'Acme Corp',
      standing_minutes: 600,
      minutes: 300,
    };
    expect(ceilingLine({ ...base, billable: true })).toBe('Acme Corp: 10h to 5h (billable)');
    expect(ceilingLine({ ...base, minutes: 315, billable: false })).toBe('Acme Corp: 10h to 5.25h');
  });

  it('describes the lock state', () => {
    expect(lockLabel({ locked_at: null, revisions: 0, finished: false })).toBe('Not locked');
    expect(lockLabel({ locked_at: null, revisions: 0, finished: true })).toBe('Never locked');
    expect(lockLabel({ locked_at: '2026-07-13T08:00:00Z', revisions: 0, finished: false })).toBe('Locked');
    expect(lockLabel({ locked_at: '2026-07-13T08:00:00Z', revisions: 1, finished: false })).toBe(
      'Locked, revised 1 time',
    );
    expect(lockLabel({ locked_at: '2026-07-13T08:00:00Z', revisions: 3, finished: true })).toBe(
      'Locked, revised 3 times',
    );
  });

  it('lists verdicts and snoozes, dropping rows with nothing to say', () => {
    const row = (title: string, status: KeptEnvelopeSummary['status']): KeptEnvelopeSummary => ({
      envelope_type: 'goal',
      envelope_id: title,
      title,
      direction: 'floor',
      intended_minutes: 60,
      original_minutes: null,
      did_minutes: 0,
      status,
      line: '',
    });
    const rows = summaryRows([
      row('a', 'kept'),
      row('b', 'missed'),
      row('c', 'over'),
      row('d', 'snoozed'),
      row('e', 'no_target'),
      row('f', 'inactive'),
      row('g', 'no_record'),
    ]);
    expect(rows.map((r) => r.title)).toEqual(['a', 'b', 'c', 'd']);
  });
});

describe('picker project block rows', () => {
  const meta = {
    acme: { name: 'Acme Corp', color: '#111', category_id: 'work' },
    globex: { name: 'Globex', color: '#222', category_id: 'work' },
    fit: { name: 'Fitness', color: '#333', category_id: 'personal' },
  };

  it('offers projects under the category view, by name', () => {
    expect(blockProjects(meta, 'work').map((p) => p.project_id)).toEqual(['acme', 'globex']);
    expect(blockProjects(meta, 'all').map((p) => p.name)).toEqual(['Acme Corp', 'Fitness', 'Globex']);
  });

  it('appends one block row per project, after tasks, goals and habits', () => {
    const rows = pickerRows({
      tasks: [],
      goals: [],
      habits: [],
      meta,
      query: '',
      projects: blockProjects(meta, 'work'),
    });
    expect(rows.map((r) => r.kind)).toEqual(['project', 'project']);
    expect(rows[0]).toMatchObject({
      key: 'p-acme',
      title: 'Acme Corp',
      project_id: 'acme',
      durationMinutes: PROJECT_BLOCK_MINUTES,
    });
  });

  it('filters block rows by the query and offers none when not asked', () => {
    const projects = blockProjects(meta, 'all');
    expect(
      pickerRows({ tasks: [], goals: [], habits: [], meta, query: 'glob', projects }).map((r) => r.title),
    ).toEqual(['Globex']);
    expect(pickerRows({ tasks: [], goals: [], habits: [], meta, query: '' })).toEqual([]);
  });
});
