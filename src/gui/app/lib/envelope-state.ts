/**
 * Envelope state for the week view (visual direction C, "Envelope").
 *
 * The thesis: project identity does not deserve the color channel;
 * budget state does. A block's stripe and a rail row's bar are colored
 * by the state of the envelope the block credits — the project cap
 * for a task placement, the goal for a goal block, the habit for a
 * habit instance — and the project drops to a small dot plus its
 * prefix. State comes from the same `getEnvelopes` rows the budget
 * view renders (`WeekPayload.envelopes`), so the grid, the rail and
 * `#/budget` can never disagree about what is off the rails.
 */
import type { BudgetEnvelope, EnvelopeType, ProjectMeta } from '../types';

export type EnvState =
  | 'neutral' // uncapped project, meeting, no envelope at all
  | 'on_track'
  | 'underfunded' // a floor (goal/habit) whose week's ask is uncovered
  | 'overspent' // a cap (project) whose activity exceeds the assignment
  | 'snoozed'
  | 'done'; // confirmed time — already happened

export const STATE_LABEL: Record<EnvState, string> = {
  neutral: 'no cap',
  on_track: 'on track',
  underfunded: 'underfunded',
  overspent: 'overspent',
  snoozed: 'snoozed',
  done: 'done',
};

export interface StateLookup {
  row(type: EnvelopeType, id: string | number): BudgetEnvelope | undefined;
  state(type: EnvelopeType, id: string | number | null | undefined): EnvState;
}

/** State of one envelope row; an uncapped project reads neutral, not on track. */
export function rowState(row: BudgetEnvelope | undefined): EnvState {
  if (!row) return 'neutral';
  if (row.funding === 'on_track' && row.assigned === null) return 'neutral';
  return row.funding;
}

export function buildStateLookup(envelopes: BudgetEnvelope[] | undefined): StateLookup {
  const map = new Map<string, BudgetEnvelope>();
  for (const e of envelopes ?? []) map.set(`${e.envelope_type}:${e.envelope_id}`, e);
  return {
    row: (type, id) => map.get(`${type}:${id}`),
    state: (type, id) => (id == null ? 'neutral' : rowState(map.get(`${type}:${id}`))),
  };
}

/**
 * State for a timeline block. Confirmed time is `done` regardless of
 * envelope; a goal block credits its goal; a habit instance its habit;
 * a task placement its project cap. Meetings subtract from supply and
 * carry no envelope.
 */
export function blockState(
  lookup: StateLookup,
  block:
    | { kind: 'placement'; project_id: string | null; goal_id: number | null }
    | { kind: 'habit'; habit_id: number; complete: boolean }
    | { kind: 'meeting' }
    | { kind: 'logged' },
): EnvState {
  switch (block.kind) {
    case 'logged':
      return 'done';
    case 'meeting':
      return 'neutral';
    case 'habit':
      return block.complete ? 'done' : lookup.state('habit', block.habit_id);
    case 'placement':
      return block.goal_id != null
        ? lookup.state('goal', block.goal_id)
        : lookup.state('project', block.project_id);
  }
}

export interface EnvelopeGroup {
  category: string;
  rows: BudgetEnvelope[];
}

/**
 * Category groups, work first then alphabetical; inside a group rows
 * sort by project with the project envelope leading its goals and
 * habits — the YNAB "category rows in groups" shape. Shared by the
 * rail and the budget view.
 */
export function groupEnvelopes(rows: BudgetEnvelope[], meta: ProjectMeta): EnvelopeGroup[] {
  const TYPE_ORDER: Record<string, number> = { project: 0, goal: 1, habit: 2 };
  const byCat = new Map<string, BudgetEnvelope[]>();
  for (const e of rows) {
    const cat = meta[e.project_id]?.category_id ?? 'work';
    const list = byCat.get(cat) ?? [];
    list.push(e);
    byCat.set(cat, list);
  }
  return [...byCat.entries()]
    .sort(
      (a, b) =>
        Number(a[0] !== 'work') - Number(b[0] !== 'work') || a[0].localeCompare(b[0]),
    )
    .map(([category, list]) => ({
      category,
      rows: list.sort(
        (a, b) =>
          a.project_id.localeCompare(b.project_id) ||
          TYPE_ORDER[a.envelope_type] - TYPE_ORDER[b.envelope_type] ||
          a.title.localeCompare(b.title),
      ),
    }));
}

/** Envelopes under the active category view ('all' passes everything). */
export function filterEnvelopes(
  rows: BudgetEnvelope[],
  categoryView: string,
  meta: ProjectMeta,
): BudgetEnvelope[] {
  if (categoryView === 'all') return rows;
  return rows.filter((e) => (meta[e.project_id]?.category_id ?? 'work') === categoryView);
}
