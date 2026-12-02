/**
 * The placement picker's row model (#177). Pure, so the type-to-filter
 * rule is unit-tested: one flat, ordered list of placeable things —
 * NEW / IN_PROGRESS tasks under the category view, the week's goals,
 * habits still under target, then one task-less block row per project
 * (place_block) — narrowed by a case-insensitive substring
 * over the title and the project name. Keyboard navigation walks this
 * list; the groups in the popover are just headings over it.
 */
import type { Goal, HabitScore, ProjectMeta, Task } from '../types';

export type PickerRow =
  | { kind: 'task'; key: string; title: string; project_id: string; durationMinutes: number; item: Task }
  | { kind: 'goal'; key: string; title: string; project_id: string; durationMinutes: number; item: Goal }
  | { kind: 'habit'; key: string; title: string; project_id: string; durationMinutes: number; item: HabitScore }
  /** A task-less block against a project: time reserved before the work is chosen. */
  | { kind: 'project'; key: string; title: string; project_id: string; durationMinutes: number; item: { project_id: string; name: string } };

/** Default length of a task-less project block. */
export const PROJECT_BLOCK_MINUTES = 60;

export function pickerRows(args: {
  /** Already filtered to the category view and sorted (visibleTasks). */
  tasks: Task[];
  goals: Goal[];
  habits: HabitScore[];
  meta: ProjectMeta;
  query: string;
  /** Projects offered as task-less blocks, already filtered to the view. */
  projects?: { project_id: string; name: string }[];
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
  for (const p of args.projects ?? []) {
    if (matches(p.name, p.project_id)) {
      rows.push({ kind: 'project', key: `p-${p.project_id}`, title: p.name, project_id: p.project_id, durationMinutes: PROJECT_BLOCK_MINUTES, item: p });
    }
  }
  return rows;
}

/** Projects under the category view, by name: the picker's block rows. */
export function blockProjects(
  meta: ProjectMeta,
  categoryView: string,
): { project_id: string; name: string }[] {
  return Object.entries(meta)
    .filter(([, m]) => categoryView === 'all' || (m.category_id ?? 'work') === categoryView)
    .map(([project_id, m]) => ({ project_id, name: m.name }))
    .sort((a, b) => a.name.localeCompare(b.name));
}

/** Wrapping step through the list; -1 (nothing highlighted) when empty. */
export function stepHighlight(current: number, delta: number, length: number): number {
  if (length === 0) return -1;
  const base = current < 0 ? (delta > 0 ? -1 : 0) : current;
  return (((base + delta) % length) + length) % length;
}
