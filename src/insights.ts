/**
 * Week insights — the read model behind the GUI's `#/insights` view and
 * the `get_week_insights` MCP tool. Answers two questions:
 *
 *   "How is my week working against my projects, goals and habits?"
 *   "What does the rest of the week look like?"
 *
 * Nothing here computes anything new about budgets: every number comes
 * from the same core functions the other surfaces call (`getEnvelopes`
 * via the budget payload, `goalProgress`, `habitWeekScore`,
 * `computeWeekSupply`), composed over a window of recent weeks. The
 * GUI and the MCP tool both call `buildWeekInsights`, so neither can
 * drift from the other or from `#/budget`.
 *
 * Read-only by construction: no write path imports this module.
 */
import type { DB } from './db/connection.js';
import { nowDate } from './clock.js';
import { addDays, localDayOf, weekRange } from './day-range.js';
import { assertMonday, goalProgress, listGoals, type Goal, type GoalProgress } from './goals.js';
import { habitWeekScore, listHabits } from './habits.js';
import { listCategories } from './categories.js';
import { computeWeekSupply, type WeekSupply } from './supply.js';
import { buildEnvelopesPayload, type BudgetEnvelopeRow } from './gui/budget-data.js';

export interface InsightsOptions {
  /** Weeks of history in the trend, including `week_start` itself. */
  weeks?: number;
  /** Weeks looked back for habit streaks. */
  streak_weeks?: number;
}

export interface GoalInsight extends Goal {
  progress: GoalProgress;
}

export interface HabitWeekPoint {
  week_start: string;
  done: number;
  target: number;
  met: boolean;
}

export interface HabitInsight {
  habit_id: number;
  title: string;
  project_id: string;
  duration_minutes: number;
  /** This week's meter. */
  done: number;
  target: number;
  /**
   * Consecutive weeks at or above target, counted back from the
   * previous week; the current week adds one only once it is met, so a
   * streak is alive, not broken, mid-week.
   */
  streak_weeks: number;
  /** Oldest -> newest, `weeks` long, ending at the requested week. */
  recent: HabitWeekPoint[];
}

export interface TrendPoint {
  week_start: string;
  assigned: number | null;
  confirmed: number;
  scheduled: number;
  funding: BudgetEnvelopeRow['funding'];
}

export interface WeekTotals {
  week_start: string;
  supply: number;
  assigned: number;
  confirmed: number;
  scheduled: number;
}

export interface LookaheadEntry {
  time_entry_id: number;
  start_at: string;
  end_at: string;
  minutes: number;
  title: string;
  project_id: string | null;
  kind: 'task' | 'goal' | 'habit' | 'block';
  /** Local civil date in the entry's category timezone. */
  day: string;
}

export interface Lookahead {
  /** The instant the look-ahead starts from (server clock). */
  now: string;
  /** True when `now` falls inside the requested week. */
  in_week: boolean;
  /** UNCONFIRMED non-meeting entries from now to the week's end. */
  remaining: LookaheadEntry[];
  remaining_scheduled_minutes: number;
  /** Synced meeting minutes still ahead this week. */
  remaining_meeting_minutes: number;
  /** Supply from now to the week's end (windows − events − blocks + opens). */
  remaining_supply_minutes: number;
  /** remaining_supply − remaining_scheduled; negative = overbooked. */
  headroom_minutes: number;
}

export interface WeekInsights {
  week_start: string;
  supply: WeekSupply;
  envelopes: BudgetEnvelopeRow[];
  goals: GoalInsight[];
  habits: HabitInsight[];
  trend: {
    weeks: string[];
    projects: { project_id: string; title: string; points: TrendPoint[] }[];
    totals: WeekTotals[];
  };
  lookahead: Lookahead;
}

const DURATION_SQL = `COALESCE(
  te.actual_minutes,
  CAST(ROUND((julianday(te.end_at) - julianday(te.start_at)) * 24 * 60) AS INTEGER)
)`;

function mondaysEndingAt(weekStart: string, n: number): string[] {
  const out: string[] = [];
  for (let i = n - 1; i >= 0; i--) out.push(addDays(weekStart, -7 * i));
  return out;
}

export function buildWeekInsights(
  db: DB,
  weekStart: string,
  opts: InsightsOptions = {},
): WeekInsights {
  assertMonday(weekStart);
  const weeksN = Math.max(1, Math.min(26, opts.weeks ?? 6));
  const streakN = Math.max(weeksN, Math.min(52, opts.streak_weeks ?? 26));
  const weeks = mondaysEndingAt(weekStart, weeksN);

  // --- this week, straight from the budget surfaces ---
  const supply = computeWeekSupply(db, weekStart);
  const envelopes = buildEnvelopesPayload(db, weekStart).envelopes;

  const goals: GoalInsight[] = listGoals(db, { active: true }).map((g) => ({
    ...g,
    progress: goalProgress(db, g.id, weekStart),
  }));

  // --- habits: meter, streak, recent weeks ---
  const habits: HabitInsight[] = listHabits(db, { active: true }).map((h) => {
    const score = (wk: string) => habitWeekScore(db, h.id, wk);
    const recent: HabitWeekPoint[] = weeks.map((wk) => {
      const s = score(wk);
      return { week_start: wk, ...s, met: s.target > 0 && s.done >= s.target };
    });
    const current = recent[recent.length - 1];
    let streak = 0;
    for (let i = 1; i <= streakN; i++) {
      const s = score(addDays(weekStart, -7 * i));
      if (s.target > 0 && s.done >= s.target) streak++;
      else break;
    }
    if (current.met) streak++;
    return {
      habit_id: h.id,
      title: h.title,
      project_id: h.project_id,
      duration_minutes: h.duration_minutes,
      done: current.done,
      target: current.target,
      streak_weeks: streak,
      recent,
    };
  });

  // --- trend: per-project envelope rows and week totals over the window ---
  const byWeek = new Map<string, BudgetEnvelopeRow[]>();
  const totals: WeekTotals[] = weeks.map((wk) => {
    const rows = wk === weekStart ? envelopes : buildEnvelopesPayload(db, wk).envelopes;
    byWeek.set(wk, rows);
    const sup = wk === weekStart ? supply : computeWeekSupply(db, wk);
    return {
      week_start: wk,
      supply: sup.total_supply_minutes,
      assigned: sup.assigned_minutes,
      confirmed: rows.reduce((a, r) => a + r.activity.confirmed_minutes, 0),
      scheduled: rows.reduce((a, r) => a + r.activity.scheduled_minutes, 0),
    };
  });
  const projects = envelopes
    .filter((r) => r.envelope_type === 'project')
    .map((r) => ({
      project_id: r.project_id,
      title: r.title,
      points: weeks.map((wk): TrendPoint => {
        const row = (byWeek.get(wk) ?? []).find(
          (x) => x.envelope_type === 'project' && x.envelope_id === r.envelope_id,
        );
        return {
          week_start: wk,
          assigned: row?.assigned ?? null,
          confirmed: row?.activity.confirmed_minutes ?? 0,
          scheduled: row?.activity.scheduled_minutes ?? 0,
          funding: row?.funding ?? 'on_track',
        };
      }),
    }));

  // --- look-ahead: what is still planned vs what the week still holds ---
  const now = nowDate();
  const nowIso = now.toISOString().replace(/\.\d{3}Z$/, 'Z');
  const categories = listCategories(db);
  const tzByCategory = new Map(categories.map((c) => [c.id, c.timezone]));
  const ranges = categories.length
    ? categories.map((c) => weekRange(weekStart, c.timezone))
    : [weekRange(weekStart, 'UTC')];
  const weekStartIso = ranges.map((r) => r.startIso).sort()[0];
  const weekEndIso = ranges.map((r) => r.endIso).sort().at(-1)!;
  const inWeek = nowIso >= weekStartIso && nowIso < weekEndIso;
  const horizon = inWeek ? nowIso : nowIso < weekStartIso ? weekStartIso : weekEndIso;

  const rows = db
    .prepare(
      `SELECT te.id, te.start_at, te.end_at, te.source, te.is_meeting, te.task_id, te.goal_id,
              ${DURATION_SQL} AS minutes,
              COALESCE(te.project_id, t.project_id, g.project_id) AS project_id,
              COALESCE(t.title, g.title, h.title, te.notes, '(untitled)') AS title,
              COALESCE(p.category_id, 'work') AS category_id
         FROM time_entry te
         LEFT JOIN tasks t ON t.id = te.task_id
         LEFT JOIN goals g ON g.id = te.goal_id
         LEFT JOIN habit_instances hi ON hi.time_entry_id = te.id
         LEFT JOIN habits h ON h.id = hi.habit_id
         LEFT JOIN projects p ON p.id = COALESCE(te.project_id, t.project_id, g.project_id)
        WHERE te.status = 'UNCONFIRMED' AND te.start_at >= ? AND te.start_at < ?
        ORDER BY te.start_at`,
    )
    .all(horizon, weekEndIso) as Array<{
    id: number;
    start_at: string;
    end_at: string;
    source: string;
    is_meeting: number;
    task_id: number | null;
    goal_id: number | null;
    minutes: number;
    project_id: string | null;
    title: string;
    category_id: string;
  }>;
  const remaining: LookaheadEntry[] = [];
  let meetingMinutes = 0;
  for (const r of rows) {
    if (r.source === 'gcal-sync') {
      meetingMinutes += r.minutes;
      continue;
    }
    remaining.push({
      time_entry_id: r.id,
      start_at: r.start_at,
      end_at: r.end_at,
      minutes: r.minutes,
      title: r.title,
      project_id: r.project_id,
      kind: r.goal_id != null ? 'goal' : r.source === 'habit' ? 'habit' : r.task_id != null ? 'task' : 'block',
      day: localDayOf(new Date(r.start_at), tzByCategory.get(r.category_id) ?? 'UTC'),
    });
  }
  const remainingScheduled = remaining.reduce((a, r) => a + r.minutes, 0);
  const remainingSupply = inWeek
    ? computeWeekSupply(db, weekStart, { from: nowIso }).total_supply_minutes
    : nowIso < weekStartIso
      ? supply.total_supply_minutes
      : 0;

  return {
    week_start: weekStart,
    supply,
    envelopes,
    goals,
    habits,
    trend: { weeks, projects, totals },
    lookahead: {
      now: nowIso,
      in_week: inWeek,
      remaining,
      remaining_scheduled_minutes: remainingScheduled,
      remaining_meeting_minutes: meetingMinutes,
      remaining_supply_minutes: remainingSupply,
      headroom_minutes: remainingSupply - remainingScheduled,
    },
  };
}
