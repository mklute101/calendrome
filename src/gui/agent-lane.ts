/**
 * The week view's agent lane (docs/ai-track.md, section 7.2): one item
 * per agent placement or agent run in the range, with a display state.
 * Read-only (D15): the lane shows what agents are scheduled to do and
 * what they did; it never schedules or triggers anything.
 *
 * Agent time is never human time (D1), so none of this enters the
 * day's human hours; the client sums `minutes` separately.
 */
import type { DB } from '../db/connection.js';
import { nowDate } from '../clock.js';
import { toCanonicalUtc } from '../day-range.js';
import { AGENT_PLACEMENT_SOURCE } from '../time-entry-sources.js';
import { REVIEW_OPEN_SQL } from '../agent-runs.js';

export const AGENT_LANE_STATES = ['queued', 'running', 'review', 'reviewed', 'failed'] as const;
export type AgentLaneState = (typeof AGENT_LANE_STATES)[number];

export interface AgentLaneItem {
  /** Stable React key: `p-<time_entry_id>` or `r-<run_id>`. */
  key: string;
  /** The agent placement, while it exists. */
  time_entry_id: number | null;
  /** The latest run for this placement (or the run itself). */
  run_id: number | null;
  task_id: number;
  title: string;
  project_id: string;
  start_at: string;
  end_at: string;
  /** Wall-clock span shown in the lane (agent time; never human hours). */
  minutes: number;
  state: AgentLaneState;
  agent: string | null;
  summary: string | null;
  /** The human block this work prepares for, while it exists. */
  feeds_time_entry_id: number | null;
  feeds_start_at: string | null;
  feeds_title: string | null;
}

interface PlacementRow {
  id: number;
  task_id: number;
  start_at: string;
  end_at: string;
  feeds_time_entry_id: number | null;
  title: string;
  project_id: string;
}

interface RunRow {
  id: number;
  task_id: number;
  agent: string | null;
  status: string;
  started_at: string;
  finished_at: string | null;
  time_entry_id: number | null;
  feeds_time_entry_id: number | null;
  summary: string | null;
  title: string;
  project_id: string;
  review_open: number;
}

/**
 * Display state of a run: running, failed (failed or cancelled),
 * review (finished and the human still owes a look), reviewed.
 */
export function runState(run: { status: string; review_open: boolean | number }): AgentLaneState {
  if (run.status === 'running') return 'running';
  if (run.status === 'failed' || run.status === 'cancelled') return 'failed';
  return run.review_open ? 'review' : 'reviewed';
}

const spanMinutes = (start: string, end: string) =>
  Math.max(0, Math.round((Date.parse(end) - Date.parse(start)) / 60_000));

/**
 * Lane items whose start falls in `[fromDay, toDay]` (inclusive UTC
 * days, the same bucketing as the rest of the week payload).
 */
export function buildAgentLane(db: DB, fromDay: string, toDay: string): AgentLaneItem[] {
  const placements = db
    .prepare(
      `SELECT te.id, te.task_id, te.start_at, te.end_at, te.feeds_time_entry_id,
              t.title, t.project_id
         FROM time_entry te
         JOIN tasks t ON t.id = te.task_id
        WHERE te.source = '${AGENT_PLACEMENT_SOURCE}'
          AND DATE(te.start_at) >= ? AND DATE(te.start_at) <= ?
        ORDER BY te.start_at, te.id`,
    )
    .all(fromDay, toDay) as PlacementRow[];

  const runs = db
    .prepare(
      `SELECT r.id, r.task_id, r.agent, r.status, r.started_at, r.finished_at,
              r.time_entry_id, r.feeds_time_entry_id, r.summary,
              t.title, t.project_id,
              ${REVIEW_OPEN_SQL} AS review_open
         FROM agent_runs r
         JOIN tasks t ON t.id = r.task_id
         LEFT JOIN tasks rt ON rt.id = r.review_task_id
         LEFT JOIN time_entry fb ON fb.id = r.feeds_time_entry_id
         LEFT JOIN time_entry ap ON ap.id = r.time_entry_id
        WHERE (ap.id IS NOT NULL AND ap.source = '${AGENT_PLACEMENT_SOURCE}'
               AND DATE(ap.start_at) >= ? AND DATE(ap.start_at) <= ?)
           OR ((ap.id IS NULL OR ap.source <> '${AGENT_PLACEMENT_SOURCE}')
               AND DATE(r.started_at) >= ? AND DATE(r.started_at) <= ?)
        ORDER BY r.id`,
    )
    .all(fromDay, toDay, fromDay, toDay) as RunRow[];

  const fed = db.prepare(
    `SELECT te.start_at, COALESCE(t.title, g.title, te.notes) AS title
       FROM time_entry te
       LEFT JOIN tasks t ON t.id = te.task_id
       LEFT JOIN goals g ON g.id = te.goal_id
      WHERE te.id = ?`,
  );
  const feedsOf = (id: number | null) => {
    if (id === null) return { feeds_time_entry_id: null, feeds_start_at: null, feeds_title: null };
    const row = fed.get(id) as { start_at: string; title: string | null } | undefined;
    if (!row) return { feeds_time_entry_id: null, feeds_start_at: null, feeds_title: null };
    // A title may be a multi-line note (run blocks get appended there).
    const title = row.title === null ? null : row.title.split('\n')[0];
    return { feeds_time_entry_id: id, feeds_start_at: row.start_at, feeds_title: title };
  };

  const latestRunByPlacement = new Map<number, RunRow>();
  const looseRuns: RunRow[] = [];
  const placementIds = new Set(placements.map((p) => p.id));
  for (const r of runs) {
    if (r.time_entry_id !== null && placementIds.has(r.time_entry_id)) {
      latestRunByPlacement.set(r.time_entry_id, r); // ordered by id: last wins
    } else {
      looseRuns.push(r);
    }
  }

  const items: AgentLaneItem[] = [];
  for (const p of placements) {
    const run = latestRunByPlacement.get(p.id) ?? null;
    items.push({
      key: `p-${p.id}`,
      time_entry_id: p.id,
      run_id: run?.id ?? null,
      task_id: p.task_id,
      title: p.title,
      project_id: p.project_id,
      start_at: p.start_at,
      end_at: p.end_at,
      minutes: spanMinutes(p.start_at, p.end_at),
      state: run ? runState(run) : 'queued',
      agent: run?.agent ?? null,
      summary: run?.summary ?? null,
      ...feedsOf(run?.feeds_time_entry_id ?? p.feeds_time_entry_id),
    });
  }
  const nowIso = toCanonicalUtc(nowDate().toISOString(), 'now');
  for (const r of looseRuns) {
    // A run with no placement on the grid (recorded after the fact, or
    // its placement was cleared) renders at its own wall-clock.
    let end = r.finished_at ?? (nowIso > r.started_at ? nowIso : r.started_at);
    if (spanMinutes(r.started_at, end) < 15) {
      end = new Date(Date.parse(r.started_at) + 15 * 60_000).toISOString().replace('.000Z', 'Z');
    }
    items.push({
      key: `r-${r.id}`,
      time_entry_id: null,
      run_id: r.id,
      task_id: r.task_id,
      title: r.title,
      project_id: r.project_id,
      start_at: r.started_at,
      end_at: end,
      minutes: spanMinutes(r.started_at, r.finished_at ?? end),
      state: runState(r),
      agent: r.agent,
      summary: r.summary,
      ...feedsOf(r.feeds_time_entry_id),
    });
  }
  return items.sort((a, b) => a.start_at.localeCompare(b.start_at) || a.key.localeCompare(b.key));
}
