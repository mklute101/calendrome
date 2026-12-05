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
 * `computeWeekSupply` / `computeSupplyWindow`), composed over a window
 * of recent weeks. The GUI and the MCP tool both call
 * `buildWeekInsights`, so neither can drift from the other or from
 * `#/budget`.
 *
 * Read-only by construction: no write path imports this module.
 *
 * Time: "now" is the server clock (`CALENDROME_NOW` aware, #149). The
 * look-ahead buckets entries by the civil date in their project's
 * category timezone, and per-day open capacity is the supply math
 * clipped to that local day (#146) — the same bounds budgets use.
 */
import type { DB } from './db/connection.js';
import { nowDate } from './clock.js';
import {
  addDays,
  localDayOf,
  toCanonicalUtc,
  weekRange,
  zonedTimeToUtcMs,
} from './day-range.js';
import { assertMonday, goalProgress, listGoals, type Goal, type GoalProgress } from './goals.js';
import { habitWeekScore, listHabits } from './habits.js';
import { listCategories, projectTimezone } from './categories.js';
import { listTasks } from './tasks.js';
import { computeSupplyWindow, computeWeekSupply, type WeekSupply } from './supply.js';
import { buildEnvelopesPayload, type BudgetEnvelopeRow } from './gui/budget-data.js';
import { humanTimeSql } from './time-entry-sources.js';

export interface InsightsOptions {
  /** Weeks of history in the trend, including `week_start` itself. */
  weeks?: number;
  /** Weeks looked back for habit streaks. */
  streak_weeks?: number;
}

/** One past week of a goal: what it asked for and what it got. */
export interface GoalWeekPoint {
  week_start: string;
  weekly_ask: number;
  week_confirmed: number;
  week_scheduled: number;
  status: GoalProgress['status'];
  /** Confirmed covered the ask. */
  met: boolean;
}

/**
 * Pace for the requested week, judged at `now`:
 *   complete — the bucket is full (by-date) / the week's ask is confirmed (refill)
 *   funded   — confirmed + scheduled covers the ask; nothing left to place
 *   on_pace  — confirmed keeps up with the elapsed share of the ask,
 *              but some of the ask is still unplaced
 *   behind   — confirmed lags the elapsed share and the gap is unplaced
 *              (or, by-date, the due date has passed with hours to go)
 */
export type GoalPace = 'complete' | 'funded' | 'on_pace' | 'behind';

export interface GoalInsight extends Goal {
  progress: GoalProgress;
  pace: GoalPace;
  /** Share of the week elapsed at `now`, 0..1, in the goal's timezone. */
  elapsed: number;
  /** weekly_ask × elapsed — what "on pace" means in minutes. */
  expected_minutes: number;
  /** Oldest -> newest, `weeks` long, ending at the requested week. */
  recent: GoalWeekPoint[];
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
  /** Minutes still ahead: the whole block, or the part after `now`. */
  minutes: number;
  title: string;
  project_id: string | null;
  kind: 'task' | 'goal' | 'habit' | 'block';
  /** Local civil date in the entry's category timezone. */
  day: string;
  /** Started before `now` and still running. */
  in_progress: boolean;
}

/** One remaining day of the week: what it still holds vs what is planned. */
export interface LookaheadDay {
  date: string;
  /** Supply on this local day from `now` on (windows − events − blocks + opens + out-of-window placements). */
  open_minutes: number;
  /** The same, split by category — the GUI's Work/All views read their own slice. */
  open_by_category: Record<string, number>;
  /** UNCONFIRMED non-meeting minutes still ahead on this day. */
  scheduled_minutes: number;
  /** Synced meeting minutes still ahead on this day. */
  meeting_minutes: number;
  /** open − scheduled; negative = the day holds less than is planned on it. */
  headroom_minutes: number;
  /** max(0, −headroom): the minutes that cannot fit as placed. */
  overbooked_minutes: number;
  entries: LookaheadEntry[];
}

/** An open task whose due date falls in (or before) the week with no block ahead of it. */
export interface DueUnplaced {
  task_id: number;
  title: string;
  project_id: string;
  due: string;
  duration_minutes: number;
  priority: string;
  /** Due before the week started. */
  overdue: boolean;
}

/** A goal or habit whose week's ask is not covered by confirmed + scheduled time. */
export interface AskAtRisk {
  type: 'goal' | 'habit';
  id: string;
  title: string;
  project_id: string;
  needed_minutes: number;
}

export interface AtRisk {
  /** Days whose planned blocks exceed what the day still holds. */
  overbooked_days: string[];
  /** Sum of uncovered goal/habit asks this week. */
  unmet_ask_minutes: number;
  /** Sum over remaining days of max(0, headroom) — where asks could still land. */
  placeable_headroom_minutes: number;
  /** max(0, unmet asks − placeable headroom): the part of the asks the week cannot absorb. */
  ask_shortfall_minutes: number;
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
  remaining_supply_by_category: Record<string, number>;
  /** remaining_supply − remaining_scheduled; negative = overbooked. */
  headroom_minutes: number;
  /** The remaining civil days, today (partial) through Sunday. Empty once the week is over. */
  days: LookaheadDay[];
  /** UNCONFIRMED non-meeting blocks in the week that already ended — the review backlog. */
  awaiting_review: { count: number; minutes: number };
  due_unplaced: DueUnplaced[];
  asks: AskAtRisk[];
  at_risk: AtRisk;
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

/** Effective minutes of a `time_entry` aliased `te`: `actual_minutes` when set, else the span. */
export const DURATION_SQL = `COALESCE(
  te.actual_minutes,
  CAST(ROUND((julianday(te.end_at) - julianday(te.start_at)) * 24 * 60) AS INTEGER)
)`;

function mondaysEndingAt(weekStart: string, n: number): string[] {
  const out: string[] = [];
  for (let i = n - 1; i >= 0; i--) out.push(addDays(weekStart, -7 * i));
  return out;
}

const clamp01 = (x: number) => Math.max(0, Math.min(1, x));

/** Pace of a goal for a week, from its progress and the elapsed share. */
export function goalPace(progress: GoalProgress, elapsed: number): GoalPace {
  if (progress.status === 'complete') return 'complete';
  if (progress.needed_this_week === 0) return 'funded';
  if (progress.status === 'behind') return 'behind';
  const expected = Math.round(progress.weekly_ask * clamp01(elapsed));
  return progress.week_confirmed >= expected ? 'on_pace' : 'behind';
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

  const now = nowDate();
  const nowIso = toCanonicalUtc(now.toISOString(), 'now');
  const nowMs = now.getTime();

  // One category lookup per project per call.
  const tzMemo = new Map<string, string>();
  const tzOf = (projectId: string | null): string => {
    const key = projectId ?? '';
    let tz = tzMemo.get(key);
    if (tz === undefined) {
      tz = projectTimezone(db, projectId);
      tzMemo.set(key, tz);
    }
    return tz;
  };

  // --- this week, straight from the budget surfaces ---
  const supply = computeWeekSupply(db, weekStart);
  const envelopes = buildEnvelopesPayload(db, weekStart).envelopes;

  // --- goals: progress, pace at now, recent weeks ---
  const goals: GoalInsight[] = listGoals(db, { active: true }).map((g) => {
    const tz = tzOf(g.project_id);
    const range = weekRange(weekStart, tz);
    const startMs = Date.parse(range.startIso);
    const endMs = Date.parse(range.endIso);
    const elapsed = clamp01((nowMs - startMs) / (endMs - startMs));
    const progress = goalProgress(db, g.id, weekStart, range);
    const recent: GoalWeekPoint[] = weeks.map((wk) => {
      const p = wk === weekStart ? progress : goalProgress(db, g.id, wk, weekRange(wk, tz));
      return {
        week_start: wk,
        weekly_ask: p.weekly_ask,
        week_confirmed: p.week_confirmed,
        week_scheduled: p.week_scheduled,
        status: p.status,
        met: p.weekly_ask > 0 && p.week_confirmed >= p.weekly_ask,
      };
    });
    return {
      ...g,
      progress,
      pace: goalPace(progress, elapsed),
      elapsed,
      expected_minutes: Math.round(progress.weekly_ask * elapsed),
      recent,
    };
  });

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
  const categories = listCategories(db);
  const ranges = categories.length
    ? categories.map((c) => weekRange(weekStart, c.timezone))
    : [weekRange(weekStart, 'UTC')];
  const weekStartIso = ranges.map((r) => r.startIso).sort()[0];
  const weekEndIso = ranges.map((r) => r.endIso).sort().at(-1)!;
  const inWeek = nowIso >= weekStartIso && nowIso < weekEndIso;
  const weekOver = nowIso >= weekEndIso;
  // The horizon: now inside the week, the week's start before it, its
  // end once it is over (nothing is ahead any more).
  const horizon = inWeek ? nowIso : weekOver ? weekEndIso : weekStartIso;
  const horizonMs = Date.parse(horizon);

  const rows = db
    .prepare(
      `SELECT te.id, te.start_at, te.end_at, te.source, te.is_meeting, te.task_id, te.goal_id,
              ${DURATION_SQL} AS minutes,
              COALESCE(te.project_id, t.project_id, g.project_id) AS project_id,
              COALESCE(t.title, g.title, h.title, te.notes, '(untitled)') AS title
         FROM time_entry te
         LEFT JOIN tasks t ON t.id = te.task_id
         LEFT JOIN goals g ON g.id = te.goal_id
         LEFT JOIN habit_instances hi ON hi.time_entry_id = te.id
         LEFT JOIN habits h ON h.id = hi.habit_id
        WHERE te.status = 'UNCONFIRMED' AND ${humanTimeSql('te')}
          AND te.start_at >= ? AND te.start_at < ?
        ORDER BY te.start_at`,
    )
    .all(weekStartIso, weekEndIso) as Array<{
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
  }>;

  const remaining: LookaheadEntry[] = [];
  const meetingsByDay = new Map<string, number>();
  let meetingMinutes = 0;
  const awaiting = { count: 0, minutes: 0 };
  for (const r of rows) {
    const endMs = Date.parse(r.end_at);
    const startMs = Date.parse(r.start_at);
    const isMeeting = r.source === 'gcal-sync';
    if (endMs <= horizonMs) {
      // Already over and never confirmed: the review backlog (meetings
      // are reconciled by sync, not by the user, so they stay out).
      if (!isMeeting) {
        awaiting.count++;
        awaiting.minutes += r.minutes;
      }
      continue;
    }
    const inProgress = startMs < horizonMs;
    // A running block counts only its remaining part; a whole block
    // keeps its effective minutes (actual_minutes when set).
    const minutes = inProgress ? Math.round((endMs - horizonMs) / 60_000) : r.minutes;
    const day = localDayOf(new Date(r.start_at), tzOf(r.project_id));
    if (isMeeting) {
      meetingMinutes += minutes;
      meetingsByDay.set(day, (meetingsByDay.get(day) ?? 0) + minutes);
      continue;
    }
    remaining.push({
      time_entry_id: r.id,
      start_at: r.start_at,
      end_at: r.end_at,
      minutes,
      title: r.title,
      project_id: r.project_id,
      kind: r.goal_id != null ? 'goal' : r.source === 'habit' ? 'habit' : r.task_id != null ? 'task' : 'block',
      day,
      in_progress: inProgress,
    });
  }
  const remainingScheduled = remaining.reduce((a, r) => a + r.minutes, 0);
  const remainingWindow = weekOver
    ? null
    : inWeek
      ? computeSupplyWindow(db, weekStart, { from: nowIso })
      : supply;
  const remainingSupply = remainingWindow?.total_supply_minutes ?? 0;
  const byCategory = (w: { by_category: { category_id: string; supply_minutes: number }[] } | null) =>
    Object.fromEntries((w?.by_category ?? []).map((c) => [c.category_id, c.supply_minutes]));

  // Per remaining civil day: the day's open capacity from now on vs
  // what sits on it. A day is still ahead while any category's local
  // midnight that ends it is after now.
  const days: LookaheadDay[] = [];
  const timezones = categories.length ? categories.map((c) => c.timezone) : ['UTC'];
  if (!weekOver) {
    for (let i = 0; i < 7; i++) {
      const date = addDays(weekStart, i);
      if (!timezones.some((tz) => localDayEndMs(date, tz) > horizonMs)) continue;
      const window = computeSupplyWindow(db, weekStart, {
        day: date,
        from: inWeek ? nowIso : undefined,
      });
      const open = window.total_supply_minutes;
      const entries = remaining.filter((r) => r.day === date);
      const scheduled = entries.reduce((a, r) => a + r.minutes, 0);
      const headroom = open - scheduled;
      days.push({
        date,
        open_minutes: open,
        open_by_category: byCategory(window),
        scheduled_minutes: scheduled,
        meeting_minutes: meetingsByDay.get(date) ?? 0,
        headroom_minutes: headroom,
        overbooked_minutes: Math.max(0, -headroom),
        entries,
      });
    }
  }

  // Open tasks due by the week's end with nothing placed ahead of them
  // (a block in a later week still counts as placed).
  const taskIdsAhead = new Set(
    (db
      .prepare(
        `SELECT task_id FROM time_entry
          WHERE status = 'UNCONFIRMED' AND task_id IS NOT NULL AND end_at > ?`,
      )
      .all(horizon) as { task_id: number }[]).map((r) => r.task_id),
  );
  const weekEndDay = addDays(weekStart, 6);
  const due_unplaced: DueUnplaced[] = weekOver
    ? []
    : listTasks(db)
        .filter((t) => t.due !== null && t.status !== 'COMPLETE' && t.status !== 'ARCHIVED')
        .filter((t) => !taskIdsAhead.has(t.id))
        .map((t) => ({ t, dueDay: dueDayOf(t.due as string, tzOf(t.project_id)) }))
        .filter(({ dueDay }) => dueDay <= weekEndDay)
        .sort((a, b) => a.dueDay.localeCompare(b.dueDay) || a.t.id - b.t.id)
        .map(({ t, dueDay }) => ({
          task_id: t.id,
          title: t.title,
          project_id: t.project_id,
          due: t.due as string,
          duration_minutes: t.duration_minutes,
          priority: t.priority,
          overdue: dueDay < weekStart,
        }));

  const asks: AskAtRisk[] = envelopes
    .filter((e) => e.envelope_type !== 'project' && e.needed_minutes > 0)
    .map((e) => ({
      type: e.envelope_type as 'goal' | 'habit',
      id: e.envelope_id,
      title: e.title,
      project_id: e.project_id,
      needed_minutes: e.needed_minutes,
    }));
  const unmet = asks.reduce((a, r) => a + r.needed_minutes, 0);
  const placeable = days.reduce((a, d) => a + Math.max(0, d.headroom_minutes), 0);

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
      remaining_supply_by_category: byCategory(remainingWindow),
      headroom_minutes: remainingSupply - remainingScheduled,
      days,
      awaiting_review: awaiting,
      due_unplaced,
      asks,
      at_risk: {
        overbooked_days: days.filter((d) => d.overbooked_minutes > 0).map((d) => d.date),
        unmet_ask_minutes: unmet,
        placeable_headroom_minutes: placeable,
        ask_shortfall_minutes: Math.max(0, unmet - placeable),
      },
    },
  };
}

/** UTC instant (ms) of the local midnight that ends civil `date` in `tz`. */
function localDayEndMs(date: string, tz: string): number {
  return zonedTimeToUtcMs(addDays(date, 1), '00:00', tz);
}

/** The civil date a task's `due` (plain date or ISO instant) falls on in `tz`. */
function dueDayOf(due: string, tz: string): string {
  if (/^\d{4}-\d{2}-\d{2}$/.test(due)) return due;
  const ms = Date.parse(due);
  return Number.isNaN(ms) ? due.slice(0, 10) : localDayOf(new Date(ms), tz);
}
