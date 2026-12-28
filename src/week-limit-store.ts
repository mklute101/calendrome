/**
 * Where weekly limits live (#234): one JSON object in `settings`, keyed
 * by the week's Monday. Kept apart from week-limit.ts so that
 * ambition.ts can read it without a cycle.
 */
import { getCategory } from './categories.js';
import { now, nowDate } from './clock.js';
import type { DB } from './db/connection.js';
import { currentWeekMonday } from './day-range.js';
import { assertMonday } from './goals.js';

const KEY = 'week_limits';

export interface WeekLimit {
  minutes: number;
  /** The limit covers this category's hours. */
  category: string;
}

/** Every saved limit by week_start, past ones included. */
export function getWeekLimits(db: DB): Record<string, WeekLimit> {
  const row = db.prepare('SELECT value FROM settings WHERE key = ?').get(KEY) as { value: string } | undefined;
  if (!row) return {};
  try {
    return JSON.parse(row.value) as Record<string, WeekLimit>;
  } catch {
    return {};
  }
}

/** Save a week's limit, or remove it with `minutes: null`. */
export function saveWeekLimit(db: DB, weekStart: string, minutes: number | null, category = 'work'): void {
  assertMonday(weekStart);
  if (minutes !== null && (!Number.isInteger(minutes) || minutes < 0)) {
    throw new Error(`minutes must be a non-negative integer or null, got: ${minutes}`);
  }
  const tz = getCategory(db, category)?.timezone;
  if (tz === undefined) throw new Error(`category ${category} not found`);
  if (weekStart < currentWeekMonday(nowDate(), tz)) {
    throw new Error(`cannot limit the week of ${weekStart}: it is over`);
  }
  db.transaction(() => {
    const limits = getWeekLimits(db);
    if (minutes === null) delete limits[weekStart];
    else limits[weekStart] = { minutes, category };
    db.prepare(
      `INSERT INTO settings (key, value, updated_at) VALUES (?, ?, ?)
       ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at`,
    ).run(KEY, JSON.stringify(limits), now());
  })();
}
