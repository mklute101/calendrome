import { describe, it, expect } from 'vitest';
import { pickerRows, stepHighlight } from '../src/gui/app/lib/picker-rows';
import type { Goal, HabitScore, Task } from '../src/gui/app/types';

/** #177: type-to-filter and keyboard stepping for the placement picker. */

const task = (id: number, title: string, status: Task['status'] = 'NEW', project_id = 'acme'): Task => ({
  id, project_id, title, notes: null, priority: 'MEDIUM', status, duration_minutes: 30, due: null, snooze_until: null,
});
const goal = (id: number, title: string): Goal => ({
  id, project_id: 'home', title, notes: null, target_minutes: 600, due: null, refill_period: 'week', min_chunk_minutes: 45,
  progress: {} as Goal['progress'],
});
const habit = (habit_id: number, title: string, remaining: number): HabitScore => ({
  habit_id, title, project_id: 'home', duration_minutes: 20, done: 0, target: 3, remaining,
});
const meta = {
  acme: { name: 'Acme Corp', color: '#000', category_id: 'work' },
  home: { name: 'Home', color: '#000', category_id: 'personal' },
};

describe('pickerRows', () => {
  const tasks = [task(1, 'Fix login'), task(2, 'Write report', 'IN_PROGRESS'), task(3, 'Already placed', 'SCHEDULED')];
  const goals = [goal(7, 'Spanish')];
  const habits = [habit(3, 'Run', 2), habit(4, 'Stretch', 0)];

  it('with no query lists placeable tasks, every goal, and habits under target, in that order', () => {
    const rows = pickerRows({ tasks, goals, habits, meta, query: '' });
    expect(rows.map((r) => r.key)).toEqual(['t-1', 't-2', 'g-7', 'h-3']);
    expect(rows.map((r) => r.durationMinutes)).toEqual([30, 30, 45, 20]);
  });

  it('filters case-insensitively over title and project name across all three kinds', () => {
    expect(pickerRows({ tasks, goals, habits, meta, query: 'REPORT' }).map((r) => r.key)).toEqual(['t-2']);
    expect(pickerRows({ tasks, goals, habits, meta, query: 'acme' }).map((r) => r.key)).toEqual(['t-1', 't-2']);
    expect(pickerRows({ tasks, goals, habits, meta, query: 'home' }).map((r) => r.key)).toEqual(['g-7', 'h-3']);
    expect(pickerRows({ tasks, goals, habits, meta, query: 'nothing here' })).toEqual([]);
  });
});

describe('stepHighlight', () => {
  it('wraps in both directions and reports -1 on an empty list', () => {
    expect(stepHighlight(0, 1, 3)).toBe(1);
    expect(stepHighlight(2, 1, 3)).toBe(0);
    expect(stepHighlight(0, -1, 3)).toBe(2);
    expect(stepHighlight(-1, 1, 3)).toBe(0);
    expect(stepHighlight(-1, -1, 3)).toBe(2);
    expect(stepHighlight(0, 1, 0)).toBe(-1);
  });
});
