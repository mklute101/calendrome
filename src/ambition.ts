/**
 * Week ambition (#234): how big is this week's plan next to the weeks
 * the user has actually had? Read-only, informs, never blocks.
 *
 * The rule:
 *  1. A week's size is its hours on projects, goals and habits. The plan
 *     is confirmed + scheduled time; a past week is confirmed time only.
 *     Calendar events that belong to no project count in neither.
 *  2. "Usual" is the median of the last 6 normal weeks. A normal week is
 *     finished (from its Saturday on, so planning on Sunday and on
 *     Monday agree) and is not time off.
 *  3. Time off is a week with nothing confirmed, a week under half of
 *     the typical one, or a week with 2+ workdays' worth of `block_time`
 *     that also came out clearly smaller than typical. It is left out,
 *     never counted as a low week.
 *  4. A plan is in line when it is within 15% (or 1h) of usual, or that
 *     close to a size the user managed twice in those 6 weeks. Above that,
 *     the message says how far above, says so if it beats every week on
 *     record, and stays relaxed about a slow steady climb.
 *
 * Projects, goals and habits get the same treatment over the same normal
 * weeks, minus the weeks before they existed or when they were snoozed.
 * A zero there does count: a habit that never happens has a usual of 0.
 *
 * "Ever" means ever *logged*. Past plans are not stored (skipping a
 * block deletes it), so "the most you have ever planned" would be a
 * guess; "more than you have ever logged" is a fact.
 */
import { CREDITED_ELSEWHERE_SQL, type EnvelopeType } from './assignments.js';
import { listAvailabilityOverrides } from './availability.js';
import { listCategories, projectTimezone } from './categories.js';
import { nowMs } from './clock.js';
import type { DB } from './db/connection.js';
import { addDays, localDayOf, mondayOfDay, weekRange } from './day-range.js';
import { assertMonday, listGoals } from './goals.js';
import { listHabits } from './habits.js';
import { listProjects } from './projects.js';
import { intersectIntervals, mergeIntervals, totalMinutes, windowIntervals } from './supply.js';
import { humanTimeSql } from './time-entry-sources.js';
import { getWeekLimits } from './week-limit-store.js';

/** Normal weeks the baseline looks at, and the fewest it needs. */
export const BASELINE_WEEKS = 6;
export const MIN_BASELINE_WEEKS = 3;
/** Worked weeks used to decide what "typical" is when spotting time off. */
const TYPICAL_WEEKS = 12;
/** Under this share of the past year's median, a week cannot help set "typical". */
const TRACE_SHARE = 0.2;
/** Under this share of a typical week, a week is time off, marked or not. */
const LOW_SHARE = 0.5;
/** A week marked off still counts as normal at or above this share. */
const MARKED_LOW_SHARE = 0.8;
/** Share of the main category's window under `block_time` that marks a week off. */
const MARKED_BLOCKED_SHARE = 0.35;
/** The largest step from one normal week to the next that is still small. */
const CLIMB_STEP = 1.15;
/** However gradual the climb, past this multiple of usual it is worth saying. */
const CLIMB_LIMIT = 1.5;
/** A week counts as finished this long before it ends: from Saturday. */
const WEEKEND_MS = 2 * 86_400_000;

/** How far from usual still counts as usual: the larger of the two. */
export interface Tolerance {
  share: number;
  minutes: number;
}
export const WEEK_TOLERANCE: Tolerance = { share: 0.15, minutes: 60 };
export const ENVELOPE_TOLERANCE: Tolerance = { share: 0.25, minutes: 60 };

export type AmbitionLevel =
  | 'empty' // nothing planned yet
  | 'learning' // too little history to have a usual
  | 'time_off' // part of this week is blocked off, and the plan is smaller for it
  | 'lighter'
  | 'usual'
  | 'step_up' // above usual, but close to the last normal week
  | 'above'
  | 'record'; // above usual and above every week on record

/** Median, in minutes. NULL for no values. */
export function median(values: number[]): number | null {
  if (values.length === 0) return null;
  const s = [...values].sort((a, b) => a - b);
  const mid = s.length >> 1;
  return s.length % 2 ? s[mid] : Math.round((s[mid - 1] + s[mid]) / 2);
}

/** The usual week: median of the last 6 normal ones, NULL under 3. */
export function usualWeek(normal: number[]): number | null {
  return normal.length < MIN_BASELINE_WEEKS ? null : median(normal.slice(-BASELINE_WEEKS));
}

/**
 * Which past weeks were time off. `weeks` is oldest first; `marked`
 * says the user blocked a large part of the week.
 */
export function timeOffWeeks(weeks: { minutes: number; marked: boolean }[]): boolean[] {
  // A long leave must not become "typical", so marked weeks and weeks
  // with only a trace of work do not get a say while others can.
  const worked = weeks.filter((w) => w.minutes > 0);
  const unmarked = worked.filter((w) => !w.marked);
  const voters = (unmarked.length >= MIN_BASELINE_WEEKS ? unmarked : worked).map((w) => w.minutes);
  const trace = (median(voters.slice(-52)) ?? 0) * TRACE_SHARE;
  const typical = median(voters.filter((m) => m >= trace).slice(-TYPICAL_WEEKS));
  return weeks.map(
    ({ minutes, marked }) =>
      typical === null ||
      minutes === 0 ||
      minutes < typical * (marked ? MARKED_LOW_SHARE : LOW_SHARE),
  );
}

/**
 * Is the plan just the next small step? True when it is close to the
 * last normal week and that week was itself reached without a jump, so
 * a second huge week in a row is not waved through.
 */
function isSmallStep(planned: number, normal: number[]): boolean {
  const steps = [...normal.slice(-3), planned];
  return steps.every((m, i) => i === 0 || m <= steps[i - 1] * CLIMB_STEP);
}

/**
 * Place a plan against a baseline. `normal` is the confirmed minutes of
 * the normal weeks, oldest first; `best` the biggest week on record.
 */
export function judgePlan(
  planned: number,
  normal: number[],
  best: number,
  usual: number | null,
  tolerance: Tolerance = WEEK_TOLERANCE,
): AmbitionLevel {
  if (planned === 0) return 'empty';
  if (usual === null) return 'learning';
  const slack = Math.max(usual * tolerance.share, tolerance.minutes);
  if (planned < usual - slack) return 'lighter';
  if (planned <= usual + slack) return 'usual';
  // Uneven weeks (every other week off, two clients in turn): a size
  // managed twice lately is not news, whatever the median says.
  const second = [...normal.slice(-BASELINE_WEEKS)].sort((a, b) => b - a)[1];
  if (planned <= second + Math.max(second * tolerance.share, tolerance.minutes)) return 'usual';
  if (isSmallStep(planned, normal) && planned <= usual * CLIMB_LIMIT) return 'step_up';
  // Compared as displayed, so "40h planned, your biggest is 40h" never shows.
  return Math.round(planned / 30) > Math.round(best / 30) ? 'record' : 'above';
}

// ---------------------------------------------------------------------------
// Wording.
// ---------------------------------------------------------------------------

/** Hours to the nearest half: 90 -> "1.5h". */
export function hours(minutes: number): string {
  return `${Math.round(minutes / 30) / 2}h`;
}

/** "About 40% above", "About twice", "About 2.5 times". */
function howFarAbove(planned: number, usual: number): string {
  const ratio = planned / usual;
  if (ratio < 1.9) return `About ${Math.round((ratio - 1) * 20) * 5}% above`;
  const times = Math.round(ratio * 2) / 2;
  return times === 2 ? 'About twice' : `About ${times} times`;
}

export interface Comparison {
  level: AmbitionLevel;
  planned_minutes: number;
  /** NULL while learning. */
  usual_minutes: number | null;
  /** Biggest confirmed week on record; NULL without history. */
  best_minutes: number | null;
  /** The confirmed minutes behind `usual`, oldest first. */
  baseline: { week_start: string; minutes: number }[];
}

export interface WeekComparison extends Comparison {
  /** Still-unconfirmed minutes inside the baseline weeks: `usual` may read low. */
  unconfirmed_baseline_minutes: number;
}

/** The verdict on the whole week, with a caveat when the past is under-confirmed. */
export function weekMessage(c: WeekComparison): string {
  const line = verdict(c);
  const confirmed = c.baseline.reduce((sum, b) => sum + b.minutes, 0);
  if (!['above', 'record'].includes(c.level) || c.unconfirmed_baseline_minutes <= confirmed * 0.1) {
    return line;
  }
  return `${line} (${hours(c.unconfirmed_baseline_minutes)} in your recent weeks is still unconfirmed, so your usual may read low.)`;
}

function verdict(c: WeekComparison): string {
  const plan = hours(c.planned_minutes);
  const usual = c.usual_minutes ?? 0;
  const best = hours(c.best_minutes ?? 0);
  switch (c.level) {
    case 'empty':
      return 'Nothing planned yet.';
    case 'learning':
      return c.best_minutes
        ? `${plan} planned. Still learning your usual week; your biggest so far is ${best}.`
        : `${plan} planned. Still learning your usual week.`;
    case 'time_off':
      return `Part of this week is blocked off, with ${c.planned_minutes ? plan : 'nothing'} planned.`;
    case 'lighter':
      return `Lighter than your usual week: ${plan} planned, usually about ${hours(usual)}.`;
    case 'usual':
      return `In line with your recent weeks: ${plan} planned.`;
    case 'step_up': {
      const last = c.baseline.at(-1)!.minutes;
      return c.planned_minutes > last
        ? `A small step up: ${plan} planned, after ${hours(last)} in your last normal week.`
        : `In line with your last normal week: ${plan} planned, after ${hours(last)}.`;
    }
    case 'above':
      return `${howFarAbove(c.planned_minutes, usual)} your usual week: ${plan} planned, usually about ${hours(usual)}.`;
    case 'record':
      return `This is more than you've logged in any week so far: ${plan} planned, your biggest is ${best}. Ready for that?`;
  }
}

/** The line for one project, goal or habit; NULL when there is nothing to say. */
export function envelopeMessage(title: string, c: Comparison): string | null {
  if (!['above', 'record'].includes(c.level)) return null;
  const plan = hours(c.planned_minutes);
  if (!c.usual_minutes) return `${title}: ${plan} planned; most recent weeks had none.`;
  return `${title}: ${plan} planned, usually about ${hours(c.usual_minutes)}.`;
}

// ---------------------------------------------------------------------------
// Reading the database.
// ---------------------------------------------------------------------------

export interface EnvelopeAmbition extends Comparison {
  envelope_type: EnvelopeType;
  envelope_id: string;
  title: string;
  message: string | null;
}

export interface WeekAmbition extends WeekComparison {
  week_start: string;
  /** Part of `planned_minutes` that is already confirmed. */
  confirmed_minutes: number;
  /** Every finished week on record, oldest first; time off is left out of the baseline. */
  history: { week_start: string; minutes: number; time_off: boolean }[];
  message: string;
  envelopes: EnvelopeAmbition[];
}

type Totals = Map<string, { confirmed: number; scheduled: number }>;

/**
 * Tells which weeks have 2+ workdays' worth of a category's window under
 * `block_time`. Reads the blocks once; the returned test is cheap.
 */
export function blockedWeeks(db: DB, category: string): (week: string) => boolean {
  const main = listCategories(db).find((c) => c.id === category);
  if (!main) return () => false;
  const blocks = mergeIntervals(
    listAvailabilityOverrides(db)
      .filter((o) => o.available === 0 && (o.category_id === null || o.category_id === category))
      .map((o) => ({ start: Date.parse(o.start), end: Date.parse(o.end) })),
  );
  return (week) => {
    const { startIso, endIso } = weekRange(week, main.timezone);
    const inWeek = intersectIntervals(blocks, [{ start: Date.parse(startIso), end: Date.parse(endIso) }]);
    if (inWeek.length === 0) return false;
    const window = windowIntervals(week, main.default_window, main.timezone);
    const total = totalMinutes(window);
    return total > 0 && totalMinutes(intersectIntervals(window, inWeek)) / total >= MARKED_BLOCKED_SHARE;
  };
}

/**
 * Compare the plan for the week of `weekStart` with the user's own past
 * weeks, overall and per active project, goal and habit. Uses only weeks
 * that have finished by the server clock. With `category`, only that
 * category's hours count ("my usual work week").
 */
export function weekAmbition(
  db: DB,
  weekStart: string,
  opts: { category?: string } = {},
): WeekAmbition {
  assertMonday(weekStart);

  // --- every human hour, bucketed by envelope and local week (#146) ---
  const tzMemo = new Map<string, string>();
  const tzOf = (projectId: string): string => {
    let tz = tzMemo.get(projectId);
    if (tz === undefined) tzMemo.set(projectId, (tz = projectTimezone(db, projectId)));
    return tz;
  };
  const projects = listProjects(db, { active: true });
  const goals = listGoals(db, { active: true });
  const habits = listHabits(db, { active: true });
  const floors = new Set(projects.filter((p) => p.target_direction === 'floor').map((p) => p.id));

  const rows = db
    .prepare(
      `SELECT te.start_at, te.status, te.project_id, te.goal_id, te.source, h.id AS habit_id,
              h.timezone AS habit_tz, p.category_id, ${CREDITED_ELSEWHERE_SQL} AS credited,
              COALESCE(te.actual_minutes,
                CAST(ROUND((julianday(te.end_at) - julianday(te.start_at)) * 24 * 60) AS INTEGER)) AS minutes
         FROM time_entry te
         JOIN projects p ON p.id = te.project_id
         LEFT JOIN habit_instances hi ON hi.time_entry_id = te.id AND te.source = 'habit'
         LEFT JOIN habits h ON h.id = hi.habit_id
        WHERE ${humanTimeSql('te')} AND (@category IS NULL OR p.category_id = @category)
        ORDER BY te.start_at`,
    )
    .all({ category: opts.category ?? null }) as {
    start_at: string;
    status: 'CONFIRMED' | 'UNCONFIRMED';
    project_id: string;
    goal_id: number | null;
    habit_id: number | null;
    habit_tz: string | null;
    category_id: string | null;
    credited: number;
    minutes: number;
  }[];

  const totals = new Map<string, Totals>(); // 'week' or `type:id` -> week -> minutes
  const firstDay = new Map<string, string>(); // same keys -> first confirmed local day
  const categoryMinutes = new Map<string, number>();
  for (const r of rows) {
    const projectDay = localDayOf(new Date(r.start_at), tzOf(r.project_id));
    const keys = ['week'];
    if (r.goal_id !== null) keys.push(`goal:${r.goal_id}`);
    if (r.habit_id !== null) keys.push(`habit:${r.habit_id}`);
    if (!r.credited || floors.has(r.project_id)) keys.push(`project:${r.project_id}`);
    for (const key of keys) {
      // A habit's own row follows the habit's clock, like getEnvelopes.
      const day =
        key.startsWith('habit:') && r.habit_tz
          ? localDayOf(new Date(r.start_at), r.habit_tz)
          : projectDay;
      const week = mondayOfDay(day);
      const byWeek = totals.get(key) ?? new Map();
      totals.set(key, byWeek);
      const cell = byWeek.get(week) ?? { confirmed: 0, scheduled: 0 };
      byWeek.set(week, cell);
      cell[r.status === 'CONFIRMED' ? 'confirmed' : 'scheduled'] += r.minutes;
      if (r.status === 'CONFIRMED' && !firstDay.has(key)) firstDay.set(key, day);
    }
    if (r.status === 'CONFIRMED' && r.category_id && mondayOfDay(projectDay) < weekStart) {
      categoryMinutes.set(r.category_id, (categoryMinutes.get(r.category_id) ?? 0) + r.minutes);
    }
  }
  const cell = (key: string, week: string) =>
    totals.get(key)?.get(week) ?? { confirmed: 0, scheduled: 0 };

  // --- finished weeks, and which of them were time off ---
  const categories = listCategories(db);
  const zones = categories.map((c) => c.timezone);
  const finished = (week: string) =>
    (zones.length ? zones : ['UTC']).every((tz) => nowMs() >= Date.parse(weekRange(week, tz).endIso) - WEEKEND_MS);
  /** A start later than Monday makes the first week a partial one. */
  const firstFullWeek = (day: string) =>
    mondayOfDay(day) === day ? day : addDays(mondayOfDay(day), 7);

  const history: string[] = [];
  const start = firstDay.get('week');
  if (start !== undefined) {
    for (let w = firstFullWeek(start); w < weekStart && finished(w); w = addDays(w, 7)) history.push(w);
  }
  // Time off is judged on the category most of the hours go to, so a
  // blocked weekend does not mark a work week off.
  const mainCategory = [...categoryMinutes].sort((a, b) => b[1] - a[1])[0]?.[0];
  const isBlocked = mainCategory === undefined ? () => false : blockedWeeks(db, mainCategory);
  // A week the user capped on purpose is no guide to a usual one either.
  const limits = getWeekLimits(db);
  const off = timeOffWeeks(
    history.map((w) => ({
      minutes: cell('week', w).confirmed,
      marked: isBlocked(w) || limits[w]?.category === mainCategory,
    })),
  );
  const normalWeeks = history.filter((_, i) => !off[i]);

  const compare = (key: string, weeks: string[], tolerance: Tolerance): Comparison => {
    const { confirmed, scheduled } = cell(key, weekStart);
    const planned = confirmed + scheduled;
    const normal = weeks.map((w) => cell(key, w).confirmed);
    const all = [...(totals.get(key) ?? [])].filter(([w]) => w < weekStart);
    const best = Math.max(0, ...all.map(([, m]) => m.confirmed));
    const usual = usualWeek(normal);
    return {
      level: judgePlan(planned, normal, best, usual, tolerance),
      planned_minutes: planned,
      usual_minutes: usual,
      best_minutes: best > 0 ? best : null,
      baseline: weeks
        .map((w, i) => ({ week_start: w, minutes: normal[i] }))
        .slice(-BASELINE_WEEKS),
    };
  };

  // --- the whole week ---
  const comparison = compare('week', normalWeeks, WEEK_TOLERANCE);
  const overall: WeekComparison = {
    ...comparison,
    unconfirmed_baseline_minutes: comparison.baseline.reduce(
      (sum, b) => sum + cell('week', b.week_start).scheduled,
      0,
    ),
  };
  if (
    isBlocked(weekStart) &&
    overall.usual_minutes !== null &&
    overall.planned_minutes < overall.usual_minutes * MARKED_LOW_SHARE
  ) {
    overall.level = 'time_off';
  }

  // --- each project, goal and habit ---
  const snoozed = new Set(
    (
      db
        .prepare(
          `SELECT envelope_type || ':' || envelope_id || '@' || week_start AS k
             FROM assignments WHERE minutes IS NULL`,
        )
        .all() as { k: string }[]
    ).map((r) => r.k),
  );
  const envelope = (
    type: EnvelopeType,
    id: string,
    title: string,
    projectId: string,
    createdAt: string,
    timezone: string,
  ): EnvelopeAmbition => {
    const key = `${type}:${id}`;
    const created = localDayOf(new Date(createdAt.replace(' ', 'T').replace(/Z?$/, 'Z')), timezone);
    const first = firstDay.get(key);
    const from = firstFullWeek(first !== undefined && first < created ? first : created);
    const weeks = normalWeeks.filter(
      (w) =>
        w >= from &&
        !snoozed.has(`${key}@${w}`) &&
        !(floors.has(projectId) && snoozed.has(`project:${projectId}@${w}`)),
    );
    const c = compare(key, weeks, ENVELOPE_TOLERANCE);
    return { envelope_type: type, envelope_id: id, title, ...c, message: envelopeMessage(title, c) };
  };

  return {
    week_start: weekStart,
    ...overall,
    confirmed_minutes: cell('week', weekStart).confirmed,
    history: history.map((w, i) => ({
      week_start: w,
      minutes: cell('week', w).confirmed,
      time_off: off[i],
    })),
    message: weekMessage(overall),
    envelopes: [
      ...projects.map((p) => envelope('project', p.id, p.name, p.id, p.created_at, tzOf(p.id))),
      ...goals.map((g) => envelope('goal', String(g.id), g.title, g.project_id, g.created_at, tzOf(g.project_id))),
      ...habits.map((h) => envelope('habit', String(h.id), h.title, h.project_id, h.created_at, h.timezone || 'UTC')),
    ],
  };
}
