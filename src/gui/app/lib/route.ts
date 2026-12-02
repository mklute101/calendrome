/**
 * Week-in-the-hash helpers (#120). The GUI's router is the location
 * hash (`#/`, `#/budget`, `#/tasks`); the selected week rides along
 * as a query on that hash — `#/?week=2026-07-13` — so switching
 * between the timeline and budget views keeps the week. Week writes
 * go through history.replaceState, not `location.hash =`: no
 * hashchange event, so the mounted view isn't remounted and history
 * isn't spammed with one entry per arrow click.
 *
 * The pure parse/build pair below is window-free (unit-testable);
 * the two thin wrappers bind it to the real location.
 */

const WEEK_RE = /^\d{4}-\d{2}-\d{2}$/;

/** `week` from a hash string, or null when absent/malformed. */
export function parseWeekFromHash(hash: string): string | null {
  const q = hash.indexOf('?');
  if (q === -1) return null;
  const week = new URLSearchParams(hash.slice(q + 1)).get('week');
  return week !== null && WEEK_RE.test(week) ? week : null;
}

/** `year` from a `#/wrapped?year=YYYY` hash, or null when absent/malformed. */
export function parseYearFromHash(hash: string): number | null {
  const q = hash.indexOf('?');
  if (q === -1) return null;
  const year = new URLSearchParams(hash.slice(q + 1)).get('year');
  if (year === null || !/^\d{4}$/.test(year)) return null;
  return Number(year);
}

/**
 * The hash with its `week` query set (or removed, for `null` — the
 * "Today" reset). Other query params survive; an empty hash counts
 * as the week route (`#/`).
 */
export function hashWithWeek(hash: string, week: string | null): string {
  const base = hash === '' ? '#/' : hash;
  const q = base.indexOf('?');
  const path = q === -1 ? base : base.slice(0, q);
  const params = new URLSearchParams(q === -1 ? '' : base.slice(q + 1));
  if (week === null) params.delete('week');
  else params.set('week', week);
  const qs = params.toString();
  return qs === '' ? path : `${path}?${qs}`;
}

// The wrappers reach location/history through globalThis with
// structural types: the unit tests import this module under the
// server tsconfig (no DOM lib), where `window`/`history` don't
// typecheck. Nothing is dereferenced until a browser calls them.
const browser = globalThis as unknown as {
  location: { hash: string };
  history: { replaceState(data: unknown, unused: string, url: string): void };
};

/**
 * A week param snapped to its Monday. Every view and every weekly
 * API (`/api/envelopes`, `/api/supply`, `/api/insights`) wants a
 * Monday; a hand-edited or stale `?week=2026-10-28` otherwise rendered
 * a Wednesday-first grid under Mon..Sun headers and a raw 400 on the
 * budget and insights pages.
 */
export function normalizeWeek(week: string | null): string | null {
  if (week === null) return null;
  const [y, m, d] = week.split('-').map(Number);
  const dt = new Date(y, m - 1, d, 12);
  // A Date rolls an impossible day over instead of failing; require the
  // round trip to agree with what was written.
  if (dt.getMonth() !== m - 1 || dt.getDate() !== d) return null;
  const dow = dt.getDay();
  dt.setDate(dt.getDate() - dow + (dow === 0 ? -6 : 1));
  const pad = (n: number) => String(n).padStart(2, '0');
  return `${dt.getFullYear()}-${pad(dt.getMonth() + 1)}-${pad(dt.getDate())}`;
}

/** The current route's week (a Monday), for a view's initial weekStart. */
export function routeWeek(): string | null {
  return normalizeWeek(parseWeekFromHash(browser.location.hash));
}

/** Write the week into the current hash; `null` clears it (Today). */
export function setRouteWeek(week: string | null): void {
  browser.history.replaceState(
    null,
    '',
    hashWithWeek(browser.location.hash, week),
  );
}

/** An `href` for cross-view nav links that carries the week along. */
export function weekHref(path: string, week: string): string {
  return hashWithWeek(path, week);
}
