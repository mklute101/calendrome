/**
 * The placement picker's row model (#177). Pure, so the type-to-filter
 * rule is unit-tested: one flat, ordered list of placeable things —
 * NEW / IN_PROGRESS tasks under the category view, the week's goals,
 * habits still under target — narrowed by a case-insensitive substring
 * over the title and the project name. Keyboard navigation walks this
 * list; the groups in the popover are just headings over it.
 */
import type { Goal, HabitScore, ProjectMeta, Task } from '../types';

export type PickerRow =
  | { kind: 'task'; key: string; title: string; project_id: string; durationMinutes: number; item: Task }
  | { kind: 'goal'; key: string; title: string; project_id: string; durationMinutes: number; item: Goal }
  | { kind: 'habit'; key: string; title: string; project_id: string; durationMinutes: number; item: HabitScore };

export function pickerRows(args: {
  /** Already filtered to the category view and sorted (visibleTasks). */
  tasks: Task[];
  goals: Goal[];
  habits: HabitScore[];
  meta: ProjectMeta;
  query: string;
}): PickerRow[] {
  const q = args.query.trim().toLowerCase();
  const matches = (title: string, projectId: string) => {
    if (!q) return true;
    const project = args.meta[projectId]?.name ?? '';
    return `${title} ${project} ${projectId}`.toLowerCase().includes(q);
  };
  const rows: PickerRow[] = [];
  for (const t of args.tasks) {
    if ((t.status === 'NEW' || t.status === 'IN_PROGRESS') && matches(t.title, t.project_id)) {
      rows.push({ kind: 'task', key: `t-${t.id}`, title: t.title, project_id: t.project_id, durationMinutes: t.duration_minutes, item: t });
    }
  }
  for (const g of args.goals) {
    if (matches(g.title, g.project_id)) {
      rows.push({ kind: 'goal', key: `g-${g.id}`, title: g.title, project_id: g.project_id, durationMinutes: g.min_chunk_minutes ?? 60, item: g });
    }
  }
  for (const h of args.habits) {
    if (h.remaining > 0 && matches(h.title, h.project_id)) {
      rows.push({ kind: 'habit', key: `h-${h.habit_id}`, title: h.title, project_id: h.project_id, durationMinutes: h.duration_minutes, item: h });
    }
  }
  return rows;
}

/** Wrapping step through the list; -1 (nothing highlighted) when empty. */
export function stepHighlight(current: number, delta: number, length: number): number {
  if (length === 0) return -1;
  const base = current < 0 ? (delta > 0 ? -1 : 0) : current;
  return (((base + delta) % length) + length) % length;
}
