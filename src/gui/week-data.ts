/**
 * Week payload assembly for the GUI dashboard.
 *
 * Extracted from the `/api/week` route so the payload contract is
 * unit-testable without standing up the Express server.
 *
 * Placement semantics (#79): everything time-positioned on the
 * timeline comes from `time_entry` rows — `placements` for
 * UNCONFIRMED (planned) work, `time_logs` for CONFIRMED (done)
 * work. `task.due` is a pure deadline field and never positions a
 * block; unplaced tasks with a `due` inside the week are surfaced
 * by the client as deadline markers only.
 */
import type { DB } from '../db/connection.js';
import { listTasks } from '../tasks.js';
import {
  listHabits,
  generateHabitInstances,
  materializationFloor,
  habitWeekScore,
  habitWeekRemaining,
} from '../habits.js';
import { getAllBudgets } from '../budgets.js';
import { mondayOfDay } from '../day-range.js';
import { listCalendarEvents, getLastSync } from '../calendar-sync.js';
import { listAvailabilityOverrides } from '../availability.js';
import { listGoals, goalProgress } from '../goals.js';
import { buildEnvelopesPayload } from './budget-data.js';
import { computeWeekSupply } from '../supply.js';
import { buildAgentLane } from './agent-lane.js';

// Effective minutes of a time_entry: explicit actual_minutes wins,
// otherwise derive from the start/end span.
const DURATION_SQL = `COALESCE(
  te.actual_minutes,
  CAST(ROUND((julianday(te.end_at) - julianday(te.start_at)) * 24 * 60) AS INTEGER)
)`;

/**
 * Build the `/api/week` JSON payload for the seven days starting at
 * `start` (YYYY-MM-DD).
 */
export function buildWeekPayload(db: DB, start: string) {
  const startDate = new Date(start + 'T00:00:00Z');
  const endDate = new Date(startDate);
  endDate.setUTCDate(endDate.getUTCDate() + 6);
  const end = endDate.toISOString().slice(0, 10);

  // Timeline entities are fetched with one day of slack on each edge
  // (#133): rows are stored canonical UTC but the client buckets by
  // LOCAL day (#104), so a Sunday-evening US event stored on Monday
  // UTC would otherwise fall outside the fetch range of both weeks
  // and render in neither. buildDays discards out-of-week rows.
  const day = 86_400_000;
  const fetchStart = new Date(startDate.getTime() - day)
    .toISOString()
    .slice(0, 10);
  const fetchEnd = new Date(endDate.getTime() + day).toISOString().slice(0, 10);

  const tasks = listTasks(db);
  const weekTasks = tasks.filter((t) => {
    if (t.status === 'ARCHIVED') return false;
    return true;
  });

  // Retired habits generate nothing (#131); their past instances still
  // render below as history. Reading a week never creates a slot that
  // has already started, so past weeks stay untouched (#236).
  const habits = listHabits(db, { active: true });
  for (const h of habits) {
    try {
      generateHabitInstances(db, h.id, start, end, {
        notBefore: materializationFloor(h),
      });
    } catch {
      // already generated
    }
  }
  // Display truth for a habit block is the linked time_entry's span —
  // a moved instance (#118) keeps its immutable `scheduled_start` slot
  // identity but renders (and buckets) on the entry's day, mirroring
  // the placements query. SKIPPED instances have no entry (COALESCE
  // falls back to the scheduled slot); they stay in the payload for
  // the weekly meter and are filtered out client-side in buildDays.
  const existingInstances = db
    .prepare(
      `SELECT hi.*, h.title as habit_title, h.project_id,
              h.duration_minutes as habit_duration,
              COALESCE(te.start_at, hi.scheduled_start) AS start_at,
              COALESCE(te.end_at, hi.scheduled_end)     AS end_at
       FROM habit_instances hi
       JOIN habits h ON h.id = hi.habit_id
       LEFT JOIN time_entry te ON te.id = hi.time_entry_id
       WHERE COALESCE(te.start_at, hi.scheduled_start) >= ?
         AND COALESCE(te.start_at, hi.scheduled_start) <= ?
       ORDER BY COALESCE(te.start_at, hi.scheduled_start)`,
    )
    .all(fetchStart + 'T00:00:00', fetchEnd + 'T23:59:59') as any[];

  // UNCONFIRMED placement entries — the planned blocks on the
  // timeline. The time_entry row, not task.due, says where a task
  // sits on the calendar (#79). LEFT JOINs: a placement may be
  // task-linked, goal-linked (place_goal_block), or bare
  // project-level — all of them must render, not just task rows.
  const placements = db
    .prepare(
      `SELECT
         te.id                                         AS time_entry_id,
         te.task_id                                    AS task_id,
         te.goal_id                                    AS goal_id,
         te.start_at                                   AS start_at,
         te.end_at                                     AS end_at,
         te.status                                     AS status,
         ${DURATION_SQL}                               AS duration_minutes,
         t.title                                       AS task_title,
         g.title                                       AS goal_title,
         te.notes                                      AS notes,
         t.priority                                    AS priority,
         COALESCE(te.project_id, t.project_id, g.project_id) AS project_id
       FROM time_entry te
       LEFT JOIN tasks t ON t.id = te.task_id
       LEFT JOIN goals g ON g.id = te.goal_id
       WHERE te.source = 'placement'
         AND te.status = 'UNCONFIRMED'
         AND DATE(te.start_at) >= ? AND DATE(te.start_at) <= ?
       ORDER BY te.start_at`,
    )
    .all(fetchStart, fetchEnd) as any[];

  // Project CONFIRMED time_entry rows into the legacy time_logs
  // shape the dashboard expects (`started_at`, `duration_minutes`,
  // `task_title`, `project_id`). Includes confirmed placements —
  // once the work happened it renders as a logged block, same as a
  // manual log_time entry. gcal-sync rows stay out: they already
  // render via `calendar_events`.
  const timeLogs = db
    .prepare(
      `SELECT
         te.id                                         AS id,
         te.task_id                                    AS task_id,
         te.goal_id                                    AS goal_id,
         te.start_at                                   AS started_at,
         te.end_at                                     AS stopped_at,
         ${DURATION_SQL}                               AS duration_minutes,
         te.notes                                      AS notes,
         t.title                                       AS task_title,
         g.title                                       AS goal_title,
         COALESCE(te.project_id, t.project_id, g.project_id) AS project_id
       FROM time_entry te
       LEFT JOIN tasks t ON t.id = te.task_id
       LEFT JOIN goals g ON g.id = te.goal_id
       WHERE te.status = 'CONFIRMED'
         AND te.source IN ('manual', 'placement')
         AND DATE(te.start_at) >= ? AND DATE(te.start_at) <= ?
       ORDER BY te.start_at`,
    )
    .all(fetchStart, fetchEnd) as any[];

  // Commitments (M1 — watchable): goals with embedded progress, habit
  // weekly meters, and the week's envelope totals. goalProgress /
  // getEnvelopes / getAllBudgets key off a Monday; the GUI always requests Mondays,
  // but normalize anyway so a mid-week `start` still answers for its
  // own week instead of throwing.
  const monday = mondayOfDay(startDate.toISOString().slice(0, 10));

  // Budgets require a Monday too (#173, same contract as envelopes).
  const budgets = getAllBudgets(db, monday);

  const goals = listGoals(db, { active: true }).map((g) => ({
    ...g,
    progress: goalProgress(db, g.id, monday),
  }));

  const habitScores = listHabits(db, { active: true }).map((h) => ({
    habit_id: h.id,
    title: h.title,
    project_id: h.project_id,
    duration_minutes: h.duration_minutes,
    ...habitWeekScore(db, h.id, monday),
    // Placement headroom (#138): the picker and panel drag offer a
    // habit only while this is > 0 for the rendered week.
    remaining: habitWeekRemaining(db, h, monday).remaining,
  }));

  // The envelope rows themselves ride along (same rows as
  // `/api/envelopes`, owning project_id included) so the week view's
  // rail and block state colors come from the one `getEnvelopes`
  // computation the budget view uses — no second source of truth.
  const envelopes = buildEnvelopesPayload(db, monday).envelopes;
  const envelopeSummary = envelopes.reduce(
    (acc, e) => {
      acc.assigned_minutes += e.assigned ?? 0;
      acc.confirmed_minutes += e.activity.confirmed_minutes;
      acc.scheduled_minutes += e.activity.scheduled_minutes;
      return acc;
    },
    { assigned_minutes: 0, confirmed_minutes: 0, scheduled_minutes: 0 },
  );

  const calendarEvents = listCalendarEvents(
    db,
    fetchStart + 'T00:00:00',
    fetchEnd + 'T23:59:59',
  );

  // Explicit Z: listAvailabilityOverrides canonicalizes its bounds via
  // Date.parse, which would read a zoneless timestamp as *local* time
  // and shift the window by the process offset.
  const availability = listAvailabilityOverrides(db, {
    from: start + 'T00:00:00Z',
    to: end + 'T23:59:59Z',
  });

  return {
    start,
    end,
    tasks: weekTasks,
    habit_instances: existingInstances,
    placements,
    time_logs: timeLogs,
    budgets,
    calendar_events: calendarEvents,
    availability,
    goals,
    habit_scores: habitScores,
    envelope_summary: envelopeSummary,
    envelopes,
    // To-Be-Assigned for the rail header (#106 M4), same core as
    // `/api/supply` and the `get_supply` MCP tool.
    supply: computeWeekSupply(db, monday),
    // Agent placements and runs (docs/ai-track.md): their own lane,
    // never part of the human placements or hours above.
    agent_lane: buildAgentLane(db, fetchStart, fetchEnd),
    last_sync: getLastSync(db, start, end),
  };
}
