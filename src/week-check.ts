/**
 * What a planning session should hear about a week (#234): how it
 * compares with the user's own weeks, its limit if it has one, and any
 * limited week coming up that needs work done now. Read-only.
 */
import { weekAmbition, type AmbitionLevel } from './ambition.js';
import type { DB } from './db/connection.js';
import { addDays } from './day-range.js';
import { planLimitedWeek, type LimitedWeek } from './week-limit.js';
import { getWeekLimits } from './week-limit-store.js';

/** How far ahead a limited week is brought up. */
const LOOK_AHEAD_WEEKS = 4;

export interface WeekCheck {
  week_start: string;
  /** How the plan compares; NULL when the week has a limit, which is the better yardstick. */
  ambition: { level: AmbitionLevel; message: string; envelopes: string[] } | null;
  limit: LimitedWeek | null;
  /** Limited weeks in the next four, with what they need done in this one. */
  coming_up: { week_start: string; limit_minutes: number; do_this_week: { title: string; minutes: number }[]; lines: string[] }[];
}

export function checkWeekPlan(db: DB, weekStart: string): WeekCheck {
  const limits = getWeekLimits(db);
  const own = limits[weekStart];
  const a = own ? null : weekAmbition(db, weekStart);
  return {
    week_start: weekStart,
    ambition: a && {
      level: a.level,
      message: a.message,
      envelopes: a.envelopes.flatMap((e) => (e.message ? [e.message] : [])),
    },
    limit: own ? planLimitedWeek(db, weekStart, own.minutes, { category: own.category }) : null,
    coming_up: Object.keys(limits)
      .filter((w) => w > weekStart && w <= addDays(weekStart, 7 * LOOK_AHEAD_WEEKS))
      .sort()
      .map((w) => {
        const plan = planLimitedWeek(db, w, limits[w].minutes, { category: limits[w].category });
        return {
          week_start: w,
          limit_minutes: plan.limit_minutes,
          do_this_week: plan.dated
            .filter((d) => d.week_start === weekStart)
            .map(({ title, minutes }) => ({ title, minutes })),
          lines: plan.lines,
        };
      }),
  };
}
