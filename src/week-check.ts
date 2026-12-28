/**
 * What a planning session should hear about a week (#234): how it
 * compares with the user's own weeks, its limit if it has one, and the
 * light weeks already known to be coming. Read-only.
 */
import { blockedWeeks, hours, weekAmbition, type AmbitionLevel } from './ambition.js';
import { listAvailabilityOverrides } from './availability.js';
import { getCategory } from './categories.js';
import type { DB } from './db/connection.js';
import { addDays, weekRange } from './day-range.js';
import { computeSupplyWindow } from './supply.js';
import { dayName, list, planLimitedWeek, type LimitedWeek } from './week-limit.js';
import { getWeekLimits } from './week-limit-store.js';

/** How far ahead a light week is brought up. */
const LOOK_AHEAD_WEEKS = 4;

export interface LightWeek {
  week_start: string;
  /** Deadline work best done in the week being planned. */
  do_this_week: { title: string; minutes: number }[];
  /** The whole mention, ready to show. */
  line: string;
}

export interface WeekCheck {
  week_start: string;
  /** How the plan compares; NULL when the week has a limit, which is the better yardstick. */
  ambition: { level: AmbitionLevel; message: string; envelopes: string[] } | null;
  limit: LimitedWeek | null;
  light_weeks: LightWeek[];
}

export function checkWeekPlan(db: DB, weekStart: string): WeekCheck {
  const limits = getWeekLimits(db);
  const own = limits[weekStart];
  const a = own ? null : weekAmbition(db, weekStart);
  const isBlocked = blockedWeeks(db, 'work');

  const light_weeks: LightWeek[] = [];
  for (let i = 1; i <= LOOK_AHEAD_WEEKS; i++) {
    const week = addDays(weekStart, 7 * i);
    const limit = limits[week];
    if (!limit && !isBlocked(week)) continue;
    const plan = limit
      ? planLimitedWeek(db, week, limit.minutes, { category: limit.category })
      : planLimitedWeek(db, week, unblockedMinutes(db, week));
    const do_this_week = plan.dated
      .filter((d) => d.week_start === weekStart)
      .map(({ title, minutes }) => ({ title, minutes }));
    const why = limit ? `${hours(limit.minutes)} limit` : blockReason(db, week);
    light_weeks.push({
      week_start: week,
      do_this_week,
      line: [
        `Light week ahead: week of ${dayName(week)} (${why}).`,
        ...(do_this_week.length > 0 ? [`Worth doing this week: ${list(do_this_week)}.`] : []),
        ...(plan.short.length > 0 ? [`Won't fit before it is due: ${list(plan.short)}.`] : []),
      ].join(' '),
    });
  }

  return {
    week_start: weekStart,
    ambition: a && {
      level: a.level,
      message: a.message,
      envelopes: a.envelopes.flatMap((e) => (e.message ? [e.message] : [])),
    },
    limit: own ? planLimitedWeek(db, weekStart, own.minutes, { category: own.category }) : null,
    light_weeks,
  };
}

/** Work hours left in a blocked-off week; its meetings are counted by the caller. */
function unblockedMinutes(db: DB, week: string): number {
  const work = computeSupplyWindow(db, week).by_category.find((c) => c.category_id === 'work');
  return work ? work.window_minutes - work.blocked_minutes : 0;
}

/** The reason on the week's longest block, or a plain fallback. */
function blockReason(db: DB, week: string): string {
  const { startIso, endIso } = weekRange(week, getCategory(db, 'work')?.timezone);
  const length = (o: { start: string; end: string }) => Date.parse(o.end) - Date.parse(o.start);
  const longest = listAvailabilityOverrides(db, { from: startIso, to: endIso })
    .filter((o) => o.available === 0 && (o.category_id === null || o.category_id === 'work'))
    .sort((a, b) => length(b) - length(a))[0];
  return longest?.reason || 'blocked off';
}
