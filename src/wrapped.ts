/**
 * Calendrome Wrapped — the read model behind the GUI's `#/wrapped`
 * story deck and the `get_wrapped` MCP tool. One calendar year of
 * confirmed time, turned into a fixed-order deck of cards: totals, top
 * projects, a planning archetype, the shape of the year, the deep-work
 * hour, the task that would not end, habits, goals, kept weeks, agent
 * runs and one roast.
 *
 * Every number comes from `time_entry` and the same helpers the budget
 * surfaces use (`DURATION_SQL`, `habitWeekScore`, `getKeptWeeks`,
 * `listAgentRuns`). Nothing here writes. The builder returns numbers
 * and letters only; the GUI owns the sentences, so the server never
 * depends on copy.
 *
 * Every card has a skip rule. When its data is empty the section is
 * `null` and the card id is absent from `deck`, so the deck never
 * shows a zero dressed up as a headline.
 *
 * Time: the year is bounded in each project's category timezone
 * (#146). "Now" is the server clock (`CALENDROME_NOW` aware, #149).
 * Minutes everywhere.
 */
import type { DB } from './db/connection.js';
import { nowDate } from './clock.js';
import {
  addDays,
  localDayOf,
  mondayOfDay,
  toCanonicalUtc,
  tzOffsetMs,
  zonedTimeToUtcMs,
} from './day-range.js';
import { DURATION_SQL } from './insights.js';
import { listCategories, projectTimezone, currentLocalWeekMonday } from './categories.js';
import { listProjects } from './projects.js';
import { listHabits, habitWeekScore } from './habits.js';
import { listGoals } from './goals.js';
import { getKeptWeeks, type WeekMode } from './week-plan.js';
import { listAgentRuns } from './agent-runs.js';
import { humanTimeSql } from './time-entry-sources.js';

export type WrappedCardId =
  | 'intro'
  | 'top_projects'
  | 'archetype'
  | 'shape'
  | 'deep_hour'
  | 'got_away'
  | 'habits'
  | 'goals'
  | 'weeks_kept'
  | 'agents'
  | 'roast'
  | 'outro';

/** Deck order. Intro and outro are always present. */
export const DECK_ORDER: WrappedCardId[] = [
  'intro',
  'top_projects',
  'archetype',
  'shape',
  'deep_hour',
  'got_away',
  'habits',
  'goals',
  'weeks_kept',
  'agents',
  'roast',
  'outro',
];

export interface WrappedOptions {
  /** Only projects in this category (the GUI's Work/All switch). Default: all. */
  category_id?: string | null;
}

export interface WrappedTotals {
  /** Confirmed project work: non-meeting, not a goal block, not a habit. */
  work_minutes: number;
  meeting_minutes: number;
  goal_minutes: number;
  habit_minutes: number;
  /** work + goal + habit (meetings excluded). */
  tracked_minutes: number;
  /** Distinct local days with any tracked minutes. */
  worked_days: number;
  /** Confirmed non-meeting entries. */
  entries: number;
  /** Local date of the first tracked entry in the year. */
  first_day: string | null;
  last_day: string | null;
}

export interface WrappedProject {
  project_id: string;
  name: string;
  color: string | null;
  minutes: number;
  meeting_minutes: number;
  /** Share of all project work, 0..1. */
  share: number;
}

export interface WrappedArchetype {
  /** Four letters, axis order fixed: planning, chronotype, estimate, focus. */
  letters: string;
  axes: {
    planning: { letter: 'P' | 'I'; placement_share: number; placement_minutes: number; manual_minutes: number };
    chronotype: { letter: 'L' | 'O'; median_start_hour: number };
    estimate: { letter: 'D' | 'R'; ratio: number; tasks: number; estimated_minutes: number; actual_minutes: number };
    focus: { letter: 'M' | 'J'; mean_projects_per_day: number; worked_days: number };
  };
}

export interface WrappedGotAway {
  task_id: number;
  title: string;
  project_id: string;
  sessions: number;
  minutes: number;
  estimate_minutes: number;
  ratio: number;
  first_session: string;
  last_session: string;
  span_days: number;
  runner_up: { title: string; sessions: number } | null;
}

export interface WrappedHabit {
  habit_id: number;
  title: string;
  project_id: string;
  completed: number;
  skipped: number;
  longest_streak_weeks: number;
  current_streak_weeks: number;
  met_weeks: number;
  counted_weeks: number;
}

export interface WrappedGoal {
  goal_id: number;
  title: string;
  project_id: string;
  flavor: 'by_date' | 'refill';
  target_minutes: number;
  confirmed_minutes: number;
  active: boolean;
}

export interface WrappedRoast {
  kind: 'skipped_habit' | 'snoozed_envelope' | 'review_backlog' | 'estimate_miss';
  title: string;
  count: number;
  minutes: number | null;
  project_id: string | null;
}

export interface WrappedPayload {
  year: number;
  generated_at: string;
  category_id: string | null;
  /** Card ids present after skip rules, in deck order. The GUI renders exactly this. */
  deck: WrappedCardId[];
  totals: WrappedTotals;
  top_projects: null | { total_minutes: number; projects: WrappedProject[] };
  archetype: null | WrappedArchetype;
  shape: null | {
    weeks: { week_start: string; minutes: number }[];
    peak: { week_start: string; minutes: number };
    quietest: { week_start: string; minutes: number } | null;
    zero_weeks: number;
    longest_run_weeks: number;
  };
  deep_hour: null | {
    by_hour: number[];
    peak_hour: number;
    peak_minutes: number;
    peak_share: number;
    /** Share of work minutes before 12:00 local. */
    morning_share: number;
  };
  got_away: null | WrappedGotAway;
  habits: null | { habits: WrappedHabit[]; best: { habit_id: number; longest_streak_weeks: number }; total_completed: number };
  goals: null | { goals: WrappedGoal[]; total_minutes: number };
  weeks_kept: null | {
    counted: number;
    kept: number;
    by_mode: Record<WeekMode, { total: number; kept: number }>;
    longest_run: number;
  };
  agents: null | {
    runs: number;
    succeeded: number;
    failed: number;
    minutes: number;
    agents: number;
    top_agent: string | null;
    review_open: number;
  };
  roast: null | WrappedRoast;
}

const MIN_ENTRIES_FOR_ARCHETYPE = 20;
const MIN_TASKS_FOR_ESTIMATE = 5;

/** The calendar year `now` falls in, in the first category's timezone. */
export function defaultWrappedYear(db: DB, now: Date = nowDate()): number {
  const tz = listCategories(db)[0]?.timezone ?? 'UTC';
  return Number(localDayOf(now, tz).slice(0, 4));
}

export function assertYear(year: unknown): asserts year is number {
  if (!Number.isInteger(year) || (year as number) < 2000 || (year as number) > 2200) {
    throw new Error(`year must be an integer between 2000 and 2200, got: ${String(year)}`);
  }
}

interface EntryRow {
  id: number;
  start_at: string;
  end_at: string;
  minutes: number;
  source: string;
  is_meeting: number;
  task_id: number | null;
  goal_id: number | null;
  project_id: string | null;
  category_id: string | null;
}

interface TaskRow {
  id: number;
  title: string;
  project_id: string;
  category_id: string | null;
  duration_minutes: number;
  sessions: number;
  minutes: number;
  first_at: string;
  last_at: string;
}

function longestRun<T>(items: T[], ok: (x: T) => boolean): number {
  let best = 0;
  let run = 0;
  for (const x of items) {
    run = ok(x) ? run + 1 : 0;
    if (run > best) best = run;
  }
  return best;
}

/** Weighted median of `values`, each with a weight; 0 when empty. */
function weightedMedian(points: { value: number; weight: number }[]): number {
  const total = points.reduce((a, p) => a + p.weight, 0);
  if (total <= 0) return 0;
  const sorted = [...points].sort((a, b) => a.value - b.value);
  let acc = 0;
  for (const p of sorted) {
    acc += p.weight;
    if (acc * 2 >= total) return p.value;
  }
  return sorted[sorted.length - 1].value;
}

export function buildWrapped(db: DB, year: number, opts: WrappedOptions = {}): WrappedPayload {
  assertYear(year);
  const categoryFilter = opts.category_id ?? null;
  const now = nowDate();
  const nowIso = toCanonicalUtc(now.toISOString(), 'now');
  const nowMs = now.getTime();
  const yearStr = String(year);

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
  const inYear = (instant: string, tz: string): boolean =>
    localDayOf(new Date(instant), tz).slice(0, 4) === yearStr;
  const inCategory = (categoryId: string | null): boolean =>
    categoryFilter === null || categoryId === categoryFilter;

  // Coarse SQL bounds: the widest local year across every category
  // timezone; exact membership is decided per row by local date.
  const timezones = listCategories(db).map((c) => c.timezone);
  if (timezones.length === 0) timezones.push('UTC');
  const startMs = Math.min(...timezones.map((tz) => zonedTimeToUtcMs(`${year}-01-01`, '00:00', tz)));
  const endMs = Math.max(...timezones.map((tz) => zonedTimeToUtcMs(`${year + 1}-01-01`, '00:00', tz)));
  const startIso = new Date(startMs).toISOString().replace(/\.\d{3}Z$/, 'Z');
  const endIso = new Date(endMs).toISOString().replace(/\.\d{3}Z$/, 'Z');

  // Mondays covering the year: the Monday of Jan 1 through the Monday of Dec 31.
  const mondays: string[] = [];
  for (let m = mondayOfDay(`${year}-01-01`); m <= mondayOfDay(`${year}-12-31`); m = addDays(m, 7)) {
    mondays.push(m);
  }
  const currentMonday = currentLocalWeekMonday(db, now);

  // --- one pass over the year's confirmed entries ---
  const rows = db
    .prepare(
      `SELECT te.id, te.start_at, te.end_at, te.source, te.is_meeting, te.task_id, te.goal_id,
              ${DURATION_SQL} AS minutes,
              COALESCE(te.project_id, t.project_id, g.project_id) AS project_id,
              p.category_id AS category_id
         FROM time_entry te
         LEFT JOIN tasks t ON t.id = te.task_id
         LEFT JOIN goals g ON g.id = te.goal_id
         LEFT JOIN projects p ON p.id = COALESCE(te.project_id, t.project_id, g.project_id)
        WHERE te.status = 'CONFIRMED' AND ${humanTimeSql('te')}
          AND te.start_at >= ? AND te.start_at < ?
        ORDER BY te.start_at, te.id`,
    )
    .all(startIso, endIso) as EntryRow[];

  const totals: WrappedTotals = {
    work_minutes: 0,
    meeting_minutes: 0,
    goal_minutes: 0,
    habit_minutes: 0,
    tracked_minutes: 0,
    worked_days: 0,
    entries: 0,
    first_day: null,
    last_day: null,
  };
  const days = new Set<string>();
  const projectMinutes = new Map<string, { minutes: number; meeting_minutes: number }>();
  const goalMinutes = new Map<number, number>();
  const weekMinutes = new Map<string, number>();
  const byHour = new Array<number>(24).fill(0);
  const startPoints: { value: number; weight: number }[] = [];
  const projectsByDay = new Map<string, Set<string>>();
  let placementMinutes = 0;
  let manualMinutes = 0;

  for (const r of rows) {
    const tz = tzOf(r.project_id);
    if (!inYear(r.start_at, tz) || !inCategory(r.category_id)) continue;
    const isMeeting = r.is_meeting === 1 || r.source === 'gcal-sync';
    const minutes = Math.max(0, r.minutes);
    const day = localDayOf(new Date(r.start_at), tz);
    if (isMeeting) {
      totals.meeting_minutes += minutes;
      if (r.project_id) {
        const p = projectMinutes.get(r.project_id) ?? { minutes: 0, meeting_minutes: 0 };
        p.meeting_minutes += minutes;
        projectMinutes.set(r.project_id, p);
      }
      continue;
    }
    totals.entries++;
    totals.tracked_minutes += minutes;
    days.add(day);
    if (totals.first_day === null || day < totals.first_day) totals.first_day = day;
    if (totals.last_day === null || day > totals.last_day) totals.last_day = day;
    if (r.goal_id !== null) {
      totals.goal_minutes += minutes;
      goalMinutes.set(r.goal_id, (goalMinutes.get(r.goal_id) ?? 0) + minutes);
      continue;
    }
    if (r.source === 'habit') {
      totals.habit_minutes += minutes;
      continue;
    }
    // Project work from here on.
    totals.work_minutes += minutes;
    if (r.project_id) {
      const p = projectMinutes.get(r.project_id) ?? { minutes: 0, meeting_minutes: 0 };
      p.minutes += minutes;
      projectMinutes.set(r.project_id, p);
      let set = projectsByDay.get(day);
      if (!set) projectsByDay.set(day, (set = new Set()));
      set.add(r.project_id);
    }
    if (r.source === 'placement') placementMinutes += minutes;
    else if (r.source === 'manual') manualMinutes += minutes;

    const wk = mondayOfDay(day);
    weekMinutes.set(wk, (weekMinutes.get(wk) ?? 0) + minutes);

    // Local wall clock at the start; one offset per entry (a DST change
    // inside a single block is not worth the precision).
    const sMs = Date.parse(r.start_at);
    const eMs = Date.parse(r.end_at);
    const offset = tzOffsetMs(tz, sMs);
    const localStart = sMs + offset;
    const localEnd = Math.max(localStart, eMs + offset);
    const startHour = ((localStart % 86_400_000) + 86_400_000) % 86_400_000 / 3_600_000;
    startPoints.push({ value: startHour, weight: minutes });
    const span = localEnd - localStart;
    if (span <= 0) {
      byHour[Math.floor(startHour) % 24] += minutes;
    } else {
      let cursor = localStart;
      while (cursor < localEnd) {
        const hourEnd = Math.floor(cursor / 3_600_000) * 3_600_000 + 3_600_000;
        const segEnd = Math.min(hourEnd, localEnd);
        const hour = Math.floor((((cursor % 86_400_000) + 86_400_000) % 86_400_000) / 3_600_000) % 24;
        byHour[hour] += (minutes * (segEnd - cursor)) / span;
        cursor = segEnd;
      }
    }
  }
  totals.worked_days = days.size;
  for (let h = 0; h < 24; h++) byHour[h] = Math.round(byHour[h]);

  // --- top projects ---
  const projects = listProjects(db);
  const projectInfo = new Map(projects.map((p) => [p.id, p]));
  const topList: WrappedProject[] = [...projectMinutes.entries()]
    .filter(([, m]) => m.minutes > 0)
    .map(([id, m]) => ({
      project_id: id,
      name: projectInfo.get(id)?.name ?? id,
      color: projectInfo.get(id)?.color ?? null,
      minutes: m.minutes,
      meeting_minutes: m.meeting_minutes,
      share: totals.work_minutes > 0 ? m.minutes / totals.work_minutes : 0,
    }))
    .sort((a, b) => b.minutes - a.minutes || a.project_id.localeCompare(b.project_id));
  const top_projects = topList.length
    ? { total_minutes: totals.work_minutes, projects: topList.slice(0, 5) }
    : null;

  // --- completed tasks with confirmed sessions (got_away, estimate axis, roast) ---
  const taskRows = (
    db
      .prepare(
        `SELECT t.id, t.title, t.project_id, p.category_id, t.duration_minutes,
                COUNT(te.id) AS sessions, SUM(${DURATION_SQL}) AS minutes,
                MIN(te.start_at) AS first_at, MAX(te.start_at) AS last_at
           FROM tasks t
           JOIN time_entry te ON te.task_id = t.id AND te.status = 'CONFIRMED' AND ${humanTimeSql('te')}
           LEFT JOIN projects p ON p.id = t.project_id
          WHERE t.status = 'COMPLETE'
          GROUP BY t.id
         HAVING MAX(te.start_at) >= ? AND MAX(te.start_at) < ?
          ORDER BY sessions DESC, minutes DESC, t.id ASC`,
      )
      .all(startIso, endIso) as TaskRow[]
  ).filter((t) => inYear(t.last_at, tzOf(t.project_id)) && inCategory(t.category_id));

  let got_away: WrappedPayload['got_away'] = null;
  if (taskRows.length && taskRows[0].sessions >= 2) {
    const t = taskRows[0];
    const tz = tzOf(t.project_id);
    const firstDay = localDayOf(new Date(t.first_at), tz);
    const lastDay = localDayOf(new Date(t.last_at), tz);
    const runner = taskRows[1];
    got_away = {
      task_id: t.id,
      title: t.title,
      project_id: t.project_id,
      sessions: t.sessions,
      minutes: t.minutes,
      estimate_minutes: t.duration_minutes,
      ratio: t.duration_minutes > 0 ? t.minutes / t.duration_minutes : 0,
      first_session: firstDay,
      last_session: lastDay,
      span_days: Math.round((Date.parse(`${lastDay}T00:00:00Z`) - Date.parse(`${firstDay}T00:00:00Z`)) / 86_400_000),
      runner_up: runner ? { title: runner.title, sessions: runner.sessions } : null,
    };
  }

  // --- archetype ---
  let archetype: WrappedArchetype | null = null;
  const estimateTasks = taskRows.filter((t) => t.duration_minutes > 0);
  if (totals.entries >= MIN_ENTRIES_FOR_ARCHETYPE && estimateTasks.length >= MIN_TASKS_FOR_ESTIMATE) {
    const planned = placementMinutes + manualMinutes;
    const placementShare = planned > 0 ? placementMinutes / planned : 0;
    const median = weightedMedian(startPoints);
    const estimated = estimateTasks.reduce((a, t) => a + t.duration_minutes, 0);
    const actual = estimateTasks.reduce((a, t) => a + t.minutes, 0);
    const ratio = estimated > 0 ? actual / estimated : 0;
    const workedDays = projectsByDay.size;
    const meanProjects = workedDays
      ? [...projectsByDay.values()].reduce((a, s) => a + s.size, 0) / workedDays
      : 0;
    const planning = placementShare >= 0.5 ? 'P' : 'I';
    const chronotype = median < 12 ? 'L' : 'O';
    const estimate = ratio > 1 ? 'D' : 'R';
    const focus = meanProjects > 1.5 ? 'J' : 'M';
    archetype = {
      letters: `${planning}${chronotype}${estimate}${focus}`,
      axes: {
        planning: {
          letter: planning,
          placement_share: Math.round(placementShare * 1000) / 1000,
          placement_minutes: placementMinutes,
          manual_minutes: manualMinutes,
        },
        chronotype: { letter: chronotype, median_start_hour: Math.round(median * 100) / 100 },
        estimate: {
          letter: estimate,
          ratio: Math.round(ratio * 100) / 100,
          tasks: estimateTasks.length,
          estimated_minutes: estimated,
          actual_minutes: actual,
        },
        focus: {
          letter: focus,
          mean_projects_per_day: Math.round(meanProjects * 100) / 100,
          worked_days: workedDays,
        },
      },
    };
  }

  // --- shape of the year ---
  let shape: WrappedPayload['shape'] = null;
  if (totals.work_minutes > 0) {
    const weeks = mondays.map((m) => ({ week_start: m, minutes: weekMinutes.get(m) ?? 0 }));
    const peak = weeks.reduce((best, w) => (w.minutes > best.minutes ? w : best), weeks[0]);
    const firstWorked = weeks.findIndex((w) => w.minutes > 0);
    // Quietest: a completed week after work began (the current and
    // future weeks are not over yet).
    const completed = weeks.filter((w, i) => i >= firstWorked && w.week_start < currentMonday);
    const quietest = completed.length
      ? completed.reduce((best, w) => (w.minutes < best.minutes ? w : best), completed[0])
      : null;
    shape = {
      weeks,
      peak,
      quietest,
      zero_weeks: completed.filter((w) => w.minutes === 0).length,
      longest_run_weeks: longestRun(weeks, (w) => w.minutes > 0),
    };
  }

  // --- deep-work hour ---
  let deep_hour: WrappedPayload['deep_hour'] = null;
  if (totals.work_minutes > 0) {
    let peakHour = 0;
    for (let h = 1; h < 24; h++) if (byHour[h] > byHour[peakHour]) peakHour = h;
    const sum = byHour.reduce((a, b) => a + b, 0);
    const morning = byHour.slice(0, 12).reduce((a, b) => a + b, 0);
    deep_hour = {
      by_hour: byHour,
      peak_hour: peakHour,
      peak_minutes: byHour[peakHour],
      peak_share: sum > 0 ? Math.round((byHour[peakHour] / sum) * 1000) / 1000 : 0,
      morning_share: sum > 0 ? Math.round((morning / sum) * 1000) / 1000 : 0,
    };
  }

  // --- habits ---
  const instanceCounts = db
    .prepare(
      `SELECT habit_id, status, scheduled_start FROM habit_instances
        WHERE scheduled_start >= ? AND scheduled_start < ? AND status IN ('COMPLETE', 'SKIPPED')`,
    )
    .all(startIso, endIso) as { habit_id: number; status: string; scheduled_start: string }[];
  const habitList: WrappedHabit[] = [];
  const pastMondays = mondays.filter((m) => m < currentMonday);
  for (const h of listHabits(db)) {
    if (!inCategory(projectInfo.get(h.project_id)?.category_id ?? null)) continue;
    const mine = instanceCounts.filter((i) => i.habit_id === h.id && inYear(i.scheduled_start, h.timezone));
    const completed = mine.filter((i) => i.status === 'COMPLETE').length;
    const skipped = mine.filter((i) => i.status === 'SKIPPED').length;
    if (completed === 0 && skipped === 0) continue;
    const met = pastMondays.map((wk) => {
      const s = habitWeekScore(db, h.id, wk);
      return { counted: s.target > 0, met: s.target > 0 && s.done >= s.target };
    });
    let current = 0;
    for (let i = met.length - 1; i >= 0 && met[i].met; i--) current++;
    habitList.push({
      habit_id: h.id,
      title: h.title,
      project_id: h.project_id,
      completed,
      skipped,
      longest_streak_weeks: longestRun(met, (m) => m.met),
      current_streak_weeks: current,
      met_weeks: met.filter((m) => m.met).length,
      counted_weeks: met.filter((m) => m.counted).length,
    });
  }
  const withCompletions = habitList.filter((h) => h.completed > 0);
  const habits = withCompletions.length
    ? {
        habits: habitList.sort((a, b) => b.completed - a.completed || a.habit_id - b.habit_id),
        best: withCompletions
          .map((h) => ({ habit_id: h.habit_id, longest_streak_weeks: h.longest_streak_weeks }))
          .sort((a, b) => b.longest_streak_weeks - a.longest_streak_weeks || a.habit_id - b.habit_id)[0],
        total_completed: withCompletions.reduce((a, h) => a + h.completed, 0),
      }
    : null;

  // --- goals ---
  const goalList: WrappedGoal[] = listGoals(db)
    .filter((g) => inCategory(projectInfo.get(g.project_id)?.category_id ?? null))
    .map((g): WrappedGoal => ({
      goal_id: g.id,
      title: g.title,
      project_id: g.project_id,
      flavor: g.due ? 'by_date' : 'refill',
      target_minutes: g.target_minutes,
      confirmed_minutes: goalMinutes.get(g.id) ?? 0,
      active: g.active === 1,
    }))
    .filter((g) => g.confirmed_minutes > 0)
    .sort((a, b) => b.confirmed_minutes - a.confirmed_minutes || a.goal_id - b.goal_id);
  const goalTotal = goalList.reduce((a, g) => a + g.confirmed_minutes, 0);
  const goals = goalTotal > 0 ? { goals: goalList, total_minutes: goalTotal } : null;

  // --- weeks kept ---
  let weeks_kept: WrappedPayload['weeks_kept'] = null;
  {
    const firstMonday = mondays.find((m) => m >= `${year}-01-01`) ?? mondays[0];
    const lastMonday = mondays[mondays.length - 1];
    const lastCompleted = addDays(currentMonday, -7);
    const until = lastCompleted < lastMonday ? lastCompleted : lastMonday;
    const n = Math.round((Date.parse(`${until}T00:00:00Z`) - Date.parse(`${firstMonday}T00:00:00Z`)) / (7 * 86_400_000)) + 1;
    if (n >= 1) {
      const kept = getKeptWeeks(db, { weeks: Math.min(104, n), until });
      if (kept.total > 0) {
        const chronological = [...kept.weeks].reverse();
        weeks_kept = {
          counted: kept.total,
          kept: kept.kept,
          by_mode: kept.by_mode,
          longest_run: longestRun(chronological, (w) => w.kept === true),
        };
      }
    }
  }

  // --- agents ---
  let agents: WrappedPayload['agents'] = null;
  {
    const runs = (
      db
        .prepare(
          `SELECT r.id, r.agent, r.status, r.started_at, r.finished_at, t.project_id, p.category_id
             FROM agent_runs r
             JOIN tasks t ON t.id = r.task_id
             LEFT JOIN projects p ON p.id = t.project_id
            WHERE r.finished_at IS NOT NULL AND r.finished_at >= ? AND r.finished_at < ?`,
        )
        .all(startIso, endIso) as {
        id: number;
        agent: string | null;
        status: string;
        started_at: string;
        finished_at: string;
        project_id: string;
        category_id: string | null;
      }[]
    ).filter((r) => inYear(r.finished_at, tzOf(r.project_id)) && inCategory(r.category_id));
    if (runs.length) {
      const byAgent = new Map<string, number>();
      for (const r of runs) {
        const key = r.agent ?? '(unnamed)';
        byAgent.set(key, (byAgent.get(key) ?? 0) + 1);
      }
      const top = [...byAgent.entries()].sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0]))[0];
      const ids = new Set(runs.map((r) => r.id));
      agents = {
        runs: runs.length,
        succeeded: runs.filter((r) => r.status === 'succeeded').length,
        failed: runs.filter((r) => r.status === 'failed').length,
        minutes: runs.reduce(
          (a, r) => a + Math.max(0, Math.round((Date.parse(r.finished_at) - Date.parse(r.started_at)) / 60_000)),
          0,
        ),
        agents: byAgent.size,
        top_agent: top ? top[0] : null,
        review_open: listAgentRuns(db, { review_open: true, limit: 10_000 }).filter((r) => ids.has(r.id)).length,
      };
    }
  }

  // --- roast: the first fact that qualifies ---
  let roast: WrappedRoast | null = null;
  {
    const skipper = [...habitList].sort((a, b) => b.skipped - a.skipped || a.habit_id - b.habit_id)[0];
    if (skipper && skipper.skipped >= 5) {
      roast = { kind: 'skipped_habit', title: skipper.title, count: skipper.skipped, minutes: null, project_id: skipper.project_id };
    }
    if (!roast) {
      const firstMonday = mondays.find((m) => m >= `${year}-01-01`) ?? mondays[0];
      const snoozed = db
        .prepare(
          `SELECT envelope_type, envelope_id, COUNT(*) AS c FROM assignments
            WHERE minutes IS NULL AND week_start <> 'standing' AND week_start >= ? AND week_start <= ?
            GROUP BY envelope_type, envelope_id
            ORDER BY c DESC, envelope_type, envelope_id`,
        )
        .all(firstMonday, mondays[mondays.length - 1]) as { envelope_type: string; envelope_id: string; c: number }[];
      const hit = snoozed.find((s) => {
        const pid = envelopeProject(db, s.envelope_type, s.envelope_id);
        return inCategory(pid ? (projectInfo.get(pid)?.category_id ?? null) : null);
      });
      if (hit && hit.c >= 2) {
        roast = {
          kind: 'snoozed_envelope',
          title: envelopeTitle(db, hit.envelope_type, hit.envelope_id),
          count: hit.c,
          minutes: null,
          project_id: envelopeProject(db, hit.envelope_type, hit.envelope_id),
        };
      }
    }
    if (!roast) {
      const backlog = (
        db
          .prepare(
            `SELECT te.start_at, ${DURATION_SQL} AS minutes,
                    COALESCE(te.project_id, t.project_id, g.project_id) AS project_id, p.category_id
               FROM time_entry te
               LEFT JOIN tasks t ON t.id = te.task_id
               LEFT JOIN goals g ON g.id = te.goal_id
               LEFT JOIN projects p ON p.id = COALESCE(te.project_id, t.project_id, g.project_id)
              WHERE te.status = 'UNCONFIRMED' AND te.is_meeting = 0 AND te.source <> 'gcal-sync' AND ${humanTimeSql('te')}
                AND te.end_at < ? AND te.start_at >= ? AND te.start_at < ?`,
          )
          .all(nowIso, startIso, endIso) as { start_at: string; minutes: number; project_id: string | null; category_id: string | null }[]
      ).filter((r) => inYear(r.start_at, tzOf(r.project_id)) && inCategory(r.category_id));
      if (backlog.length >= 10) {
        roast = {
          kind: 'review_backlog',
          title: 'blocks that ended and were never confirmed',
          count: backlog.length,
          minutes: backlog.reduce((a, r) => a + r.minutes, 0),
          project_id: null,
        };
      }
    }
    if (!roast) {
      const miss = taskRows
        .filter((t) => t.duration_minutes !== 30 && t.duration_minutes > 0 && t.sessions >= 2)
        .map((t) => ({ t, ratio: t.minutes / t.duration_minutes }))
        .sort((a, b) => b.ratio - a.ratio || a.t.id - b.t.id)[0];
      if (miss && miss.ratio >= 2) {
        roast = {
          kind: 'estimate_miss',
          title: miss.t.title,
          count: Math.round(miss.ratio * 10) / 10,
          minutes: miss.t.minutes,
          project_id: miss.t.project_id,
        };
      }
    }
  }

  const sections: Record<Exclude<WrappedCardId, 'intro' | 'outro'>, unknown> = {
    top_projects,
    archetype,
    shape,
    deep_hour,
    got_away,
    habits,
    goals,
    weeks_kept,
    agents,
    roast,
  };
  const deck = DECK_ORDER.filter((id) => id === 'intro' || id === 'outro' || sections[id] !== null);

  return {
    year,
    generated_at: nowIso,
    category_id: categoryFilter,
    deck,
    totals,
    top_projects,
    archetype,
    shape,
    deep_hour,
    got_away,
    habits,
    goals,
    weeks_kept,
    agents,
    roast,
  };
}

function envelopeTitle(db: DB, type: string, id: string): string {
  const row =
    type === 'project'
      ? (db.prepare('SELECT name AS title FROM projects WHERE id = ?').get(id) as { title: string } | undefined)
      : type === 'goal'
        ? (db.prepare('SELECT title FROM goals WHERE id = ?').get(Number(id)) as { title: string } | undefined)
        : (db.prepare('SELECT title FROM habits WHERE id = ?').get(Number(id)) as { title: string } | undefined);
  return row?.title ?? `${type} ${id}`;
}

function envelopeProject(db: DB, type: string, id: string): string | null {
  if (type === 'project') return id;
  const table = type === 'goal' ? 'goals' : 'habits';
  const row = db.prepare(`SELECT project_id FROM ${table} WHERE id = ?`).get(Number(id)) as
    | { project_id: string }
    | undefined;
  return row?.project_id ?? null;
}
