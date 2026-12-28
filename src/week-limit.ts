/**
 * A limit on a whole week (#234): "that week I work 10 hours, max".
 * Read-only. It says what has to happen for that to be true, while there
 * is still time to act, and leaves every choice to the user.
 *
 * What gets the hours, in order:
 *  1. Meetings already on the calendar that week.
 *  2. Work with a deadline. A deadline is hard: it is never suggested to
 *     move it. Work due by then goes into the weeks before, up to a
 *     usual week each; work due the week after goes there first. Only
 *     what is left over lands in the limited week.
 *  3. Work the user gave a priority.
 *  4. Everything else can wait. Nothing is asked about it.
 *
 * No ceremony: at most one question, and only when things do not fit.
 * There is no estimating step either. It takes the durations tasks already have, minus
 * time spent, and stretches them if finished tasks have run long.
 *
 * `LOW` is what a task gets when nobody sets a priority, so it counts as
 * "no priority" here.
 */
import { getEnvelopes } from './assignments.js';
import { hours, weekAmbition } from './ambition.js';
import { getCategory, projectTimezone } from './categories.js';
import { nowDate, nowMs } from './clock.js';
import type { DB } from './db/connection.js';
import { addDays, currentWeekMonday, localDayOf, mondayOfDay, toCanonicalUtc, weekRange } from './day-range.js';
import { assertMonday, goalProgress, listGoals } from './goals.js';
import { computeSupplyWindow } from './supply.js';
import { humanTimeSql } from './time-entry-sources.js';
import { getWeekLimits } from './week-limit-store.js';

/** Finished tasks needed before their overrun is trusted, and its cap. */
const MIN_FINISHED_TASKS = 5;
const MAX_STRETCH = 2;

export interface WeekSlot {
  week_start: string;
  /** Minutes that can still go into this week. */
  room: number;
}

export interface DatedWork {
  title: string;
  /** Local due day. */
  due: string;
  /** Minutes that still need a place. */
  minutes: number;
}

export interface Allocation {
  title: string;
  due: string;
  week_start: string;
  minutes: number;
}

/**
 * Give dated work its weeks. Earliest deadline first, never after it.
 * Each item prefers any other week over the limited one: weeks after it
 * if the deadline allows, then weeks before. Because items are taken in
 * deadline order, work is only left over when it truly cannot fit.
 */
export function allocateDated(
  work: DatedWork[],
  slots: WeekSlot[],
  limited: string,
): { placed: Allocation[]; short: DatedWork[] } {
  const room = new Map(slots.map((s) => [s.week_start, s.room]));
  const rank = (w: string) => (w > limited ? 0 : w < limited ? 1 : 2);
  const order = [...room.keys()].sort((a, b) => rank(a) - rank(b) || a.localeCompare(b));
  const first = [...room.keys()].sort()[0];
  const placed: Allocation[] = [];
  const short: DatedWork[] = [];
  for (const item of [...work].sort((a, b) => a.due.localeCompare(b.due))) {
    let left = item.minutes;
    for (const week of order) {
      if (left === 0) break;
      // Due on a Monday means done the week before, unless it is due now.
      if (week > mondayOfDay(item.due) || (week === item.due && week !== first)) continue;
      const minutes = Math.min(left, room.get(week)!);
      if (minutes <= 0) continue;
      placed.push({ title: item.title, due: item.due, week_start: week, minutes });
      room.set(week, room.get(week)! - minutes);
      left -= minutes;
    }
    if (left > 0) short.push({ ...item, minutes: left });
  }
  return { placed, short };
}

export interface LimitedWeek {
  week_start: string;
  limit_minutes: number;
  /** On that week's calendar right now, meetings included. */
  planned_minutes: number;
  meeting_minutes: number;
  /** Where the dated work goes. */
  dated: Allocation[];
  /** Dated work that fits nowhere before its deadline. */
  short: DatedWork[];
  /** Prioritised work planned that week that still fits, and that does not. */
  priority: { title: string; minutes: number; fits: boolean }[];
  /** No deadline, no priority: suggested to skip that week. */
  can_wait: { title: string; minutes: number }[];
  /** Unclaimed minutes under the limit. */
  free_minutes: number;
  /** 1.15 = finished tasks took 15% longer than planned, and so might these. */
  stretch: number;
  /** Plain sentences, most important first. */
  lines: string[];
}

export function planLimitedWeek(
  db: DB,
  weekStart: string,
  limitMinutes: number,
  opts: { category?: string } = {},
): LimitedWeek {
  assertMonday(weekStart);
  if (!Number.isInteger(limitMinutes) || limitMinutes < 0) {
    throw new Error(`limit must be a non-negative whole number of minutes, got: ${limitMinutes}`);
  }
  const category = opts.category ?? 'work';
  const tz = getCategory(db, category)?.timezone;
  if (tz === undefined) throw new Error(`category ${category} not found`);
  const thisWeek = currentWeekMonday(nowDate(), tz);
  if (weekStart < thisWeek) throw new Error(`the week of ${weekStart} is over`);
  const weekAfter = addDays(weekStart, 7);
  const now = toCanonicalUtc(nowDate().toISOString(), 'now');
  const { startIso, endIso } = weekRange(weekStart, tz);

  // --- what is on the calendar from now on ---
  const upcoming = db
    .prepare(
      `SELECT te.start_at, te.source, te.task_id, te.goal_id, t.priority, t.due,
              COALESCE(t.title, g.title, h.title, te.notes, p.name) AS title,
              COALESCE(te.actual_minutes,
                CAST(ROUND((julianday(te.end_at) - julianday(te.start_at)) * 24 * 60) AS INTEGER)) AS minutes
         FROM time_entry te
         JOIN projects p ON p.id = te.project_id
         LEFT JOIN tasks t ON t.id = te.task_id
         LEFT JOIN goals g ON g.id = te.goal_id
         LEFT JOIN habit_instances hi ON hi.time_entry_id = te.id
         LEFT JOIN habits h ON h.id = hi.habit_id
        WHERE te.status = 'UNCONFIRMED' AND te.start_at >= ? AND p.category_id = ? AND ${humanTimeSql('te')}
        ORDER BY te.start_at`,
    )
    .all(now, category) as {
    start_at: string;
    source: string;
    task_id: number | null;
    goal_id: number | null;
    priority: string | null;
    due: string | null;
    title: string;
    minutes: number;
  }[];
  const inWeek = upcoming.filter((e) => e.start_at >= startIso && e.start_at < endIso);
  const sum = (xs: { minutes: number }[]) => xs.reduce((n, x) => n + x.minutes, 0);

  // Time already confirmed counts against the limit when the week is on.
  const spentInWeek = weekAmbition(db, weekStart, { category }).confirmed_minutes;
  const meetings = inWeek.filter((e) => e.source === 'gcal-sync');
  const claimed = spentInWeek + sum(meetings);

  // --- dated work, up to the end of the week after ---
  const dueDay = (due: string, zone: string) =>
    /^\d{4}-\d{2}-\d{2}$/.test(due) ? due : localDayOf(new Date(due), zone);
  const lastDay = addDays(weekAfter, 6);
  const today = localDayOf(nowDate(), tz);
  const stretch = usualStretch(db, category);
  /** Minutes already placed for it in some other week that is in time. */
  const placedElsewhere = (match: (e: (typeof upcoming)[number]) => boolean, due: string) =>
    sum(
      upcoming.filter(
        (e) =>
          match(e) &&
          !(e.start_at >= startIso && e.start_at < endIso) &&
          localDayOf(new Date(e.start_at), tz) <= due,
      ),
    );

  const tasks = db
    .prepare(
      `SELECT t.id, t.title, t.due, t.duration_minutes, t.project_id, COALESCE(s.minutes, 0) AS spent
         FROM tasks t
         JOIN projects p ON p.id = t.project_id
         LEFT JOIN v_task_time_spent s ON s.task_id = t.id
        WHERE t.due IS NOT NULL AND t.actor = 'human' AND p.active = 1 AND p.category_id = ?
          AND t.status NOT IN ('COMPLETE', 'ARCHIVED')`,
    )
    .all(category) as {
    id: number;
    title: string;
    due: string;
    duration_minutes: number;
    project_id: string;
    spent: number;
  }[];
  const dated: DatedWork[] = [];
  const datedTasks = new Set<number>();
  const datedGoals = new Set<number>();
  const addDated = (title: string, rawDue: string, remaining: number, elsewhere: (due: string) => number) => {
    // Overdue work is due now: it still has to happen.
    const due = rawDue < today ? today : rawDue;
    const minutes = Math.max(0, remaining - elsewhere(due));
    if (minutes > 0) dated.push({ title, due, minutes });
  };
  for (const t of tasks) {
    const due = dueDay(t.due, projectTimezone(db, t.project_id));
    if (due > lastDay) continue;
    datedTasks.add(t.id);
    const remaining = Math.round((t.duration_minutes * stretch) / 15) * 15 - t.spent;
    addDated(t.title, due, remaining, (d) => placedElsewhere((e) => e.task_id === t.id, d));
  }
  const projectsInCategory = new Set(
    (db.prepare('SELECT id FROM projects WHERE category_id = ?').all(category) as { id: string }[]).map((p) => p.id),
  );
  const goals = listGoals(db, { active: true }).filter((g) => projectsInCategory.has(g.project_id));
  for (const g of goals) {
    if (g.due === null) continue;
    const due = dueDay(g.due, tz);
    if (due > lastDay) continue;
    datedGoals.add(g.id);
    const remaining = goalProgress(db, g.id, thisWeek).remaining_minutes ?? 0;
    addDated(g.title, due, remaining, (d) => placedElsewhere((e) => e.goal_id === g.id, d));
  }

  // --- room in the weeks around it: up to a usual week, never past the open hours ---
  const slots: WeekSlot[] = [];
  const limits = getWeekLimits(db);
  for (let w = thisWeek; w <= weekAfter; w = addDays(w, 7)) {
    if (w === weekStart) {
      slots.push({ week_start: w, room: Math.max(0, limitMinutes - claimed) });
      continue;
    }
    const range = weekRange(w, tz);
    const supply = computeSupplyWindow(db, w, nowMs() > Date.parse(range.startIso) ? { from: now } : {});
    const own = supply.by_category.find((c) => c.category_id === category);
    // Meetings are already out of `supply_minutes`; blocks are not.
    const blocks = upcoming.filter(
      (e) => e.source !== 'gcal-sync' && e.start_at >= range.startIso && e.start_at < range.endIso,
    );
    const open = (own?.supply_minutes ?? 0) - sum(blocks);
    const a = weekAmbition(db, w, { category });
    // A neighbouring week with its own limit offers no more than that.
    const most = limits[w]?.category === category ? limits[w].minutes : (a.usual_minutes ?? Infinity);
    const underUsual = most - a.planned_minutes;
    slots.push({ week_start: w, room: Math.max(0, Math.floor(Math.min(open, underUsual) / 15) * 15) });
  }
  const { placed, short } = allocateDated(dated, slots, weekStart);

  // --- what is left of the limit: priorities, then nothing is assumed ---
  let free = limitMinutes - claimed - sum(placed.filter((p) => p.week_start === weekStart));
  const group = (entries: typeof inWeek) => {
    const byTitle = new Map<string, number>();
    for (const e of entries) byTitle.set(e.title, (byTitle.get(e.title) ?? 0) + e.minutes);
    return [...byTitle].map(([title, minutes]) => ({ title, minutes }));
  };
  const flexible = inWeek.filter(
    (e) =>
      e.source !== 'gcal-sync' &&
      !(e.task_id !== null && datedTasks.has(e.task_id)) &&
      !(e.goal_id !== null && datedGoals.has(e.goal_id)),
  );
  const isPriority = (e: (typeof inWeek)[number]) => e.priority !== null && e.priority !== 'LOW';
  const rank = (p: string | null) => (p === 'HIGH' ? 0 : 1);
  const priority = group(
    flexible.filter(isPriority).sort((a, b) => rank(a.priority) - rank(b.priority)),
  ).map((x) => {
    const fits = x.minutes <= free;
    if (fits) free -= x.minutes;
    return { ...x, fits };
  });
  const canWait = group(flexible.filter((e) => !isPriority(e)));
  // Goals and habits ask for hours that week even before they are placed.
  for (const row of getEnvelopes(db, weekStart)) {
    if (row.envelope_type === 'project' || !row.assigned) continue;
    const owner =
      row.envelope_type === 'goal'
        ? goals.find((g) => String(g.id) === row.envelope_id && !datedGoals.has(g.id))
        : db
            .prepare('SELECT h.id FROM habits h JOIN projects p ON p.id = h.project_id WHERE h.id = ? AND p.category_id = ?')
            .get(Number(row.envelope_id), category);
    if (owner && !canWait.some((c) => c.title === row.title)) {
      canWait.push({ title: row.title, minutes: row.assigned });
    }
  }

  const plan = {
    week_start: weekStart,
    limit_minutes: limitMinutes,
    planned_minutes: spentInWeek + sum(inWeek),
    meeting_minutes: sum(meetings),
    dated: placed,
    short,
    priority,
    can_wait: canWait,
    free_minutes: Math.max(0, free),
    stretch,
  };
  return { ...plan, lines: limitLines(plan, claimed) };
}

/** How much longer than planned finished tasks took; 1 until there are enough. */
function usualStretch(db: DB, category: string): number {
  const r = db
    .prepare(
      `SELECT COUNT(*) AS n, SUM(s.minutes) AS spent, SUM(t.duration_minutes) AS planned
         FROM tasks t
         JOIN v_task_time_spent s ON s.task_id = t.id
         JOIN projects p ON p.id = t.project_id
        WHERE t.status = 'COMPLETE' AND t.actor = 'human' AND p.category_id = ? AND t.duration_minutes > 0`,
    )
    .get(category) as { n: number; spent: number | null; planned: number | null };
  if (r.n < MIN_FINISHED_TASKS || !r.spent || !r.planned) return 1;
  return Math.min(MAX_STRETCH, Math.max(1, r.spent / r.planned));
}

// ---------------------------------------------------------------------------
// Wording.
// ---------------------------------------------------------------------------

const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
export const dayName = (day: string) => `${MONTHS[Number(day.slice(5, 7)) - 1]} ${Number(day.slice(8, 10))}`;
export const list = (xs: { title: string; minutes: number }[], max = Infinity) =>
  xs.slice(0, max).map((x) => `${x.title} (${hours(x.minutes)})`).join(', ') +
  (xs.length > max ? ` and ${xs.length - max} more` : '');

/** Short on purpose: what fits, what to do sooner, what can wait, one question. */
function limitLines(p: Omit<LimitedWeek, 'lines'>, claimed: number): string[] {
  const limit = hours(p.limit_minutes);
  const total = (xs: { minutes: number }[]) => hours(xs.reduce((n, x) => n + x.minutes, 0));
  const inWeeks = (test: (w: string) => boolean) => p.dated.filter((d) => test(d.week_start));
  const kept = p.priority.filter((x) => x.fits);
  const squeezed = p.priority.filter((x) => !x.fits);
  const out: string[] = [];
  let question = '';

  if (p.short.length > 0) {
    out.push(
      `${limit} is ${total(p.short)} short: ${p.short.map((s) => `${s.title} (${hours(s.minutes)} left over, due ${dayName(s.due)})`).join(', ')}.`,
    );
    question = 'Do more beforehand, cut the work down, or raise the limit?';
  } else if (claimed > p.limit_minutes) {
    out.push(`That week is already at ${hours(claimed)} with meetings and finished work, over your ${limit}.`);
    question = 'Drop a meeting, or raise the limit?';
  } else {
    out.push(squeezed.length > 0 ? `${limit} covers meetings and deadlines, not all your priorities.` : `${limit} works.`);
  }
  if (p.planned_minutes > p.limit_minutes && claimed <= p.limit_minutes) {
    out.push(`Right now ${hours(p.planned_minutes)} is on that week, ${hours(p.planned_minutes - p.limit_minutes)} over.`);
  }
  const weeks = [...new Set(p.dated.map((d) => d.week_start))].sort();
  for (const w of weeks.filter((x) => x !== p.week_start)) {
    const verb = w < p.week_start ? 'Do first' : 'Leave for after';
    out.push(`${verb}, week of ${dayName(w)}: ${list(inWeeks((x) => x === w))}.`);
  }
  const that = [
    ...(p.meeting_minutes > 0 ? [{ title: 'meetings', minutes: p.meeting_minutes }] : []),
    ...inWeeks((x) => x === p.week_start),
    ...kept,
  ];
  if (that.length > 0) out.push(`That week: ${list(that)}.`);
  if (squeezed.length > 0) {
    out.push(`Priorities that don't fit: ${list(squeezed)}.`);
    question ||= 'Which matters most?';
  }
  if (p.can_wait.length > 0) out.push(`Can wait: ${list(p.can_wait, 3)}.`);
  if (question) out.push(question);
  return out;
}
