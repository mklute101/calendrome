/**
 * Week supply computation (#106, M4) — the "income" side of envelope
 * budgeting for time.
 *
 * The week has a computable hour supply: category scheduling windows
 * (`categories.default_window` — work Mon–Fri 9–5, personal evenings/
 * weekends, seeded in `src/db/migrate.ts`) minus synced calendar
 * events (`time_entry` rows with `source='gcal-sync'`) minus
 * `block_time` reservations (`availability_overrides.available = 0`)
 * plus `open_time` carve-outs (`available = 1`) plus scheduled time
 * sitting outside all of the above (see below). Supply is *swaths,
 * not blocks* — open time exists without being scheduled — and it is
 * per-category but fungible: category splits shape where the planner
 * *suggests* hours land, never walls between pools.
 *
 * Windows are guidelines, not rules: nothing gates placing an entry
 * outside its category's window, and the act of scheduling there IS
 * the override — no `open_time` ceremony required. Out-of-window
 * scheduled time (non-gcal entries beyond window + opens) self-
 * supplies as `scheduled_outside_minutes`, so an evening work
 * placement adds the hours it actually claims instead of making the
 * week read falsely overcommitted.
 *
 * To-Be-Assigned = total supply − assigned (the sum of effective
 * envelope assignments from `getEnvelopes`). Negative means the week
 * is overcommitted — YNAB's "you assigned more than you have".
 *
 * Edge decisions (v1), each enforced below:
 *  - Overlapping events are merged before subtracting — a double-
 *    booked hour costs the supply one hour, not two.
 *  - A block over an event doesn't double-subtract: blocked minutes
 *    are counted only where the window is not already event-occupied.
 *  - `open_time` inside a window adds nothing (the window already
 *    counts it); opened swaths are also carved by events and blocks,
 *    and block wins over open ("actually I'm free again" is
 *    `clear_availability`, not a competing open).
 *  - Global (category_id NULL) blocks apply to every category's
 *    window. Global opens are attributed to the first category by
 *    display order so the total never double-counts them — supply is
 *    fungible, so the attribution only affects the per-category
 *    split, not the bottom line.
 *  - Windows spanning midnight (end <= start) are unsupported in v1
 *    and contribute nothing.
 *  - Window times are interpreted in the category's timezone; the
 *    week's days are its 7 civil dates (Monday..Sunday). Overrides
 *    and events are UTC instants (see src/day-range.ts).
 *  - Categories with overlapping windows would each count the shared
 *    wall-clock time (windows are eligibility, not exclusive
 *    ownership); the seeded work/personal windows don't overlap.
 *  - Out-of-window scheduled time self-supplies only where the time
 *    is genuinely unclaimed: overlapping entries merge first, and
 *    minutes already covered by the window, an open, a synced event,
 *    or an explicit block mint nothing. A block is explicit user
 *    intent ("not then"), so placing over one is allowed but does
 *    not add supply. Entries without a project fall back to the
 *    'work' category (the GUI's convention); like overlapping
 *    windows, cross-category placements only shape the per-category
 *    split — supply stays fungible.
 */
import type { DB } from './db/connection.js';
import { getEnvelopes, totalAssignedMinutes } from './assignments.js';
import { listAvailabilityOverrides } from './availability.js';
import { getCategory, listCategories, type CategoryWindow } from './categories.js';
import {
  addDays,
  currentWeekMonday,
  weekRange,
  zonedTimeToUtcMs,
  type WeekRange,
} from './day-range.js';
import { assertMonday } from './goals.js';
import { humanTimeSql } from './time-entry-sources.js';

export interface CategorySupply {
  category_id: string;
  /** Minutes the category's default window spans this week. */
  window_minutes: number;
  /** Window minutes occupied by synced (gcal-sync) events. */
  event_minutes: number;
  /** Window minutes reserved via block_time (not already event-occupied). */
  blocked_minutes: number;
  /** Extra minutes carved out via open_time outside the window. */
  opened_minutes: number;
  /**
   * Scheduled (non-gcal) entry minutes outside window + opens — the
   * implicit override: placing there is what claims the hours.
   */
  scheduled_outside_minutes: number;
  /** window − events − blocked + opened + scheduled_outside. */
  supply_minutes: number;
}

export interface WeekSupply {
  week_start: string;
  by_category: CategorySupply[];
  total_supply_minutes: number;
  /** Sum of effective envelope assignments (getEnvelopes; snoozed = 0). */
  assigned_minutes: number;
  /** total supply − assigned; negative = overcommitted. */
  to_be_assigned_minutes: number;
}

// ---------------------------------------------------------------------------
// Interval math — half-open [start, end) epoch-ms intervals.
// ---------------------------------------------------------------------------

export interface Interval {
  start: number; // epoch ms, inclusive
  end: number; // epoch ms, exclusive
}

/** Sort + coalesce overlapping/adjacent intervals; drops empty ones. */
export function mergeIntervals(intervals: Interval[]): Interval[] {
  const sorted = intervals
    .filter((iv) => iv.end > iv.start)
    .slice()
    .sort((a, b) => a.start - b.start);
  const merged: Interval[] = [];
  for (const iv of sorted) {
    const last = merged[merged.length - 1];
    if (last && iv.start <= last.end) {
      last.end = Math.max(last.end, iv.end);
    } else {
      merged.push({ ...iv });
    }
  }
  return merged;
}

/** Intersection of two merged interval lists. */
export function intersectIntervals(a: Interval[], b: Interval[]): Interval[] {
  const out: Interval[] = [];
  let i = 0;
  let j = 0;
  while (i < a.length && j < b.length) {
    const start = Math.max(a[i].start, b[j].start);
    const end = Math.min(a[i].end, b[j].end);
    if (end > start) out.push({ start, end });
    if (a[i].end < b[j].end) i++;
    else j++;
  }
  return out;
}

/** base − cuts, both merged interval lists. */
export function subtractIntervals(base: Interval[], cuts: Interval[]): Interval[] {
  const out: Interval[] = [];
  let j = 0;
  for (const iv of base) {
    let cursor = iv.start;
    // Skip cuts that end before this base interval.
    while (j < cuts.length && cuts[j].end <= iv.start) j++;
    let k = j;
    while (k < cuts.length && cuts[k].start < iv.end) {
      if (cuts[k].start > cursor) {
        out.push({ start: cursor, end: cuts[k].start });
      }
      cursor = Math.max(cursor, cuts[k].end);
      if (cursor >= iv.end) break;
      k++;
    }
    if (cursor < iv.end) out.push({ start: cursor, end: iv.end });
  }
  return out;
}

export function totalMinutes(intervals: Interval[]): number {
  const ms = intervals.reduce((sum, iv) => sum + (iv.end - iv.start), 0);
  return Math.round(ms / 60_000);
}

// ---------------------------------------------------------------------------
// Timezone-aware window expansion. The wall-clock -> UTC math lives in
// src/day-range.ts so windows and week bounds share one helper (#146).
// ---------------------------------------------------------------------------

/**
 * Expand a category window over the week's 7 civil dates into merged
 * UTC intervals. `days` uses 0=Sun..6=Sat (the CategoryWindow shape);
 * windows with end <= start (overnight) are unsupported and skipped.
 */
export function windowIntervals(
  weekStart: string,
  window: CategoryWindow | null,
  timeZone: string,
): Interval[] {
  if (!window || window.end <= window.start) return [];
  const out: Interval[] = [];
  for (let i = 0; i < 7; i++) {
    const day = addDays(weekStart, i);
    const dow = new Date(`${day}T00:00:00Z`).getUTCDay();
    if (!window.days.includes(dow)) continue;
    out.push({
      start: zonedTimeToUtcMs(day, window.start, timeZone),
      end: zonedTimeToUtcMs(day, window.end, timeZone),
    });
  }
  return mergeIntervals(out);
}

// ---------------------------------------------------------------------------
// The computation.
// ---------------------------------------------------------------------------

/**
 * The week a category's supply covers (#146): local Monday-to-Monday
 * in the category's timezone — the same helper budgets and envelopes
 * use, so the three surfaces bound identical instants. Exported for
 * the parity test.
 */
export function supplyWeekRange(db: DB, categoryId: string, weekStart: string): WeekRange {
  return weekRange(weekStart, getCategory(db, categoryId)?.timezone ?? 'UTC');
}

export interface SupplyOptions {
  /**
   * Horizon: count only supply at or after this UTC instant (the
   * look-ahead's "open capacity for the rest of the week"). Windows,
   * opens, events, blocks and scheduled entries are all clipped to
   * [from, week end); assigned stays the whole week's assignment.
   */
  from?: string;
  /**
   * One civil date of the week (YYYY-MM-DD): count only supply on that
   * local day, in each category's own timezone — the look-ahead's
   * "open capacity per day". Combines with `from` (a partial today).
   */
  day?: string;
}

/** The supply side of `computeWeekSupply`, without the assignment total. */
export interface SupplyWindow {
  week_start: string;
  by_category: CategorySupply[];
  total_supply_minutes: number;
}

/**
 * Compute the week's hour supply for the Monday-anchored week
 * `weekStart` (rejects non-Mondays). See the module header for the
 * formula and every edge decision.
 */
export function computeWeekSupply(
  db: DB,
  weekStart: string,
  opts: SupplyOptions = {},
): WeekSupply {
  const window = computeSupplyWindow(db, weekStart, opts);
  // Effective assignments: explicit row or standing default per
  // envelope; snoozed and uncapped (NULL) count as 0.
  const assigned_minutes = totalAssignedMinutes(getEnvelopes(db, weekStart));
  return {
    ...window,
    assigned_minutes,
    // No categories = no supply at all: the whole assignment is the
    // overcommitment (kept as `-assigned`, the pre-split arithmetic).
    to_be_assigned_minutes:
      window.by_category.length === 0
        ? -assigned_minutes
        : window.total_supply_minutes - assigned_minutes,
  };
}

/**
 * The hour supply of the week, or of a slice of it (`opts.from`,
 * `opts.day`), without the envelope assignment total — the piece a
 * per-day look-ahead calls seven times without re-reading every
 * envelope each time. `computeWeekSupply` is this plus assignments.
 */
export function computeSupplyWindow(
  db: DB,
  weekStart: string,
  opts: SupplyOptions = {},
): SupplyWindow {
  assertMonday(weekStart);
  const fromMs = opts.from === undefined ? null : Date.parse(opts.from);
  if (fromMs !== null && Number.isNaN(fromMs)) {
    throw new Error(`from is not a valid ISO 8601 timestamp: ${opts.from}`);
  }
  if (opts.day !== undefined) {
    const offset = (Date.parse(`${opts.day}T00:00:00Z`) - Date.parse(`${weekStart}T00:00:00Z`)) / 86_400_000;
    if (!Number.isInteger(offset) || offset < 0 || offset > 6) {
      throw new Error(`day must be a date inside the week of ${weekStart}, got: ${opts.day}`);
    }
  }
  // Each category's week is local Monday-to-Monday in its own timezone
  // (#146). Rows are fetched once over the union of those spans and
  // clipped per category below.
  const categories = listCategories(db);
  if (categories.length === 0) {
    return { week_start: weekStart, by_category: [], total_supply_minutes: 0 };
  }
  const categoryWeeks = new Map<string, WeekRange>(
    categories.map((c) => [c.id, supplyWeekRange(db, c.id, weekStart)]),
  );
  let weekStartIso = '';
  let weekEndIso = '';
  for (const r of categoryWeeks.values()) {
    if (weekStartIso === '' || r.startIso < weekStartIso) weekStartIso = r.startIso;
    if (r.endIso > weekEndIso) weekEndIso = r.endIso;
  }

  // Synced events overlapping the week, merged so a double-booked hour
  // subtracts once. Both UNCONFIRMED and CONFIRMED occupy time.
  // Timestamps are canonical UTC (src/day-range.ts), so the string
  // range filter and Date.parse agree.
  const eventRows = db
    .prepare(
      `SELECT start_at, end_at FROM time_entry
        WHERE source = 'gcal-sync' AND start_at < ? AND end_at > ?`,
    )
    .all(weekEndIso, weekStartIso) as { start_at: string; end_at: string }[];
  const events = mergeIntervals(
    eventRows.map((r) => ({
      start: Date.parse(r.start_at),
      end: Date.parse(r.end_at),
    })),
  );

  // Scheduled (non-gcal) entries overlapping the week, bucketed by
  // their project's category ('work' fallback, GUI convention). The
  // out-of-window remainder self-supplies — windows are guidelines.
  const scheduledRows = db
    .prepare(
      `SELECT te.start_at, te.end_at, COALESCE(p.category_id, 'work') AS category_id
         FROM time_entry te
         LEFT JOIN projects p ON p.id = te.project_id
        WHERE te.source != 'gcal-sync' AND ${humanTimeSql('te')}
          AND te.start_at < ? AND te.end_at > ?`,
    )
    .all(weekEndIso, weekStartIso) as {
    start_at: string;
    end_at: string;
    category_id: string;
  }[];

  // Availability overrides overlapping the week. category_id NULL =
  // global (applies everywhere).
  const overrides = listAvailabilityOverrides(db, {
    from: weekStartIso,
    to: weekEndIso,
  });
  const toInterval = (o: { start: string; end: string }): Interval => ({
    start: Date.parse(o.start),
    end: Date.parse(o.end),
  });

  const by_category: CategorySupply[] = categories.map((category, index) => {
    const range = categoryWeeks.get(category.id) as WeekRange;
    // The slice this category contributes: its local week, narrowed to
    // one local day (`day`) and/or from a horizon instant (`from`).
    let sliceStart = Date.parse(range.startIso);
    let sliceEnd = Date.parse(range.endIso);
    if (opts.day !== undefined) {
      sliceStart = Math.max(sliceStart, zonedTimeToUtcMs(opts.day, '00:00', category.timezone));
      sliceEnd = Math.min(sliceEnd, zonedTimeToUtcMs(addDays(opts.day, 1), '00:00', category.timezone));
    }
    if (fromMs !== null) sliceStart = Math.max(sliceStart, fromMs);
    const week: Interval[] = sliceEnd > sliceStart ? [{ start: sliceStart, end: sliceEnd }] : [];
    // Windows sit inside the week's civil dates already; the clip only
    // matters when `from` or `day` is set.
    const windows = intersectIntervals(
      windowIntervals(weekStart, category.default_window, category.timezone),
      week,
    );

    const blocks = mergeIntervals(
      overrides
        .filter(
          (o) =>
            o.available === 0 &&
            (o.category_id === null || o.category_id === category.id),
        )
        .map(toInterval),
    );
    // Global opens go to the first category only, so the total counts
    // them once (see module header — attribution, not a wall).
    const opens = mergeIntervals(
      overrides
        .filter(
          (o) =>
            o.available === 1 &&
            (o.category_id === category.id ||
              (o.category_id === null && index === 0)),
        )
        .map(toInterval),
    );

    const eventOverlap = intersectIntervals(windows, events);
    const blockedOverlap = intersectIntervals(
      subtractIntervals(windows, events),
      blocks,
    );
    // Opened = open swaths clipped to the week, outside the window,
    // not event-occupied, and not re-blocked (block wins over open).
    const opened = subtractIntervals(
      subtractIntervals(
        subtractIntervals(intersectIntervals(opens, week), windows),
        events,
      ),
      blocks,
    );

    // Out-of-window scheduled time claims its own hours: the merged
    // entry swaths, clipped to the week, minus everything already
    // counted (window, opens) or explicitly excluded (events, blocks).
    const scheduled = mergeIntervals(
      scheduledRows
        .filter((r) => r.category_id === category.id)
        .map((r) => ({
          start: Date.parse(r.start_at),
          end: Date.parse(r.end_at),
        })),
    );
    const scheduledOutside = subtractIntervals(
      subtractIntervals(
        subtractIntervals(
          subtractIntervals(intersectIntervals(scheduled, week), windows),
          opens,
        ),
        events,
      ),
      blocks,
    );

    const window_minutes = totalMinutes(windows);
    const event_minutes = totalMinutes(eventOverlap);
    const blocked_minutes = totalMinutes(blockedOverlap);
    const opened_minutes = totalMinutes(opened);
    const scheduled_outside_minutes = totalMinutes(scheduledOutside);
    return {
      category_id: category.id,
      window_minutes,
      event_minutes,
      blocked_minutes,
      opened_minutes,
      scheduled_outside_minutes,
      supply_minutes:
        window_minutes -
        event_minutes -
        blocked_minutes +
        opened_minutes +
        scheduled_outside_minutes,
    };
  });

  const total_supply_minutes = by_category.reduce(
    (sum, c) => sum + c.supply_minutes,
    0,
  );
  return { week_start: weekStart, by_category, total_supply_minutes };
}

// ---------------------------------------------------------------------------
// Placement note — the calm out-of-window mention.
// ---------------------------------------------------------------------------

/**
 * One informational sentence about a placement's slot, or null when
 * there is nothing worth mentioning. Never a gate: the placement has
 * already happened by the time this runs. Windows are guidelines —
 * an out-of-window slot simply self-supplies (see module header) and
 * gets a passing mention; a slot overlapping an explicit `block_time`
 * gets a slightly firmer one because blocked time mints no supply.
 */
export function placementNote(
  db: DB,
  args: { start_at: string; end_at: string; project_id: string | null },
): string | null {
  const startMs = Date.parse(args.start_at);
  const endMs = Date.parse(args.end_at);
  if (!(endMs > startMs)) return null;
  const entry: Interval[] = [{ start: startMs, end: endMs }];

  const categories = listCategories(db);
  const categoryId = args.project_id
    ? ((db
        .prepare(`SELECT category_id FROM projects WHERE id = ?`)
        .get(args.project_id) as { category_id: string | null } | undefined)
        ?.category_id ?? 'work')
    : 'work';
  const category = categories.find((c) => c.id === categoryId);
  if (!category) return null;

  const overrides = listAvailabilityOverrides(db, {
    from: args.start_at,
    to: args.end_at,
  });
  const blocks = mergeIntervals(
    overrides
      .filter(
        (o) =>
          o.available === 0 &&
          (o.category_id === null || o.category_id === category.id),
      )
      .map((o) => ({ start: Date.parse(o.start), end: Date.parse(o.end) })),
  );
  if (intersectIntervals(entry, blocks).length > 0) {
    return (
      `heads up: this overlaps time you blocked off — placed anyway, ` +
      `but blocked time doesn't count as extra supply`
    );
  }

  // No window at all = the category has no hours guideline to be
  // outside of.
  if (!category.default_window) return null;

  // Expand the window over the Monday-anchored week containing the
  // slot's start; a slot straddling weeks is judged by its start week.
  const monday = currentWeekMonday(new Date(startMs), category.timezone);
  const windows = windowIntervals(
    monday,
    category.default_window,
    category.timezone,
  );
  const opens = mergeIntervals(
    overrides
      .filter(
        (o) =>
          o.available === 1 &&
          (o.category_id === null || o.category_id === category.id),
      )
      .map((o) => ({ start: Date.parse(o.start), end: Date.parse(o.end) })),
  );
  const outside = subtractIntervals(subtractIntervals(entry, windows), opens);
  const outsideMinutes = totalMinutes(outside);
  if (outsideMinutes === 0) return null;

  const total = totalMinutes(entry);
  const portion =
    outsideMinutes === total ? 'this slot is' : `${outsideMinutes}m of this slot are`;
  return (
    `note: ${portion} outside the usual ${category.name} hours — ` +
    `that's fine, the time counts as extra ${category.name} supply this week`
  );
}

/**
 * A goal block shorter than its goal's `min_chunk_minutes` (#173).
 * The minimum chunk is a planning guideline, like a window: the block
 * stands, the note just says so, so a sliver never lands silently.
 * Null when the entry has no goal, the goal has no minimum, or the
 * block meets it.
 */
export function minChunkNote(
  db: DB,
  args: { start_at: string; end_at: string; goal_id: number | null },
): string | null {
  if (args.goal_id === null) return null;
  const goal = db
    .prepare('SELECT title, min_chunk_minutes FROM goals WHERE id = ?')
    .get(args.goal_id) as { title: string; min_chunk_minutes: number | null } | undefined;
  if (!goal || goal.min_chunk_minutes == null) return null;
  const minutes = Math.round((Date.parse(args.end_at) - Date.parse(args.start_at)) / 60_000);
  if (!(minutes > 0) || minutes >= goal.min_chunk_minutes) return null;
  return (
    `note: this ${minutes}m block is under the ${goal.min_chunk_minutes}m ` +
    `minimum chunk of "${goal.title}" — placed anyway; ` +
    `the goal asks for blocks at least that long`
  );
}

/**
 * `placementNote` (plus `minChunkNote` for goal blocks) looked up by
 * time_entry id — for an entry that was just placed or moved. Never
 * throws (a broken note must not fail the write that already
 * happened). Shared by the MCP tools and the GUI write API. Several
 * notes join with '; '.
 */
export function notePlacedEntry(db: DB, timeEntryId: number): string | null {
  try {
    const row = db
      .prepare(
        `SELECT start_at, end_at, project_id, goal_id FROM time_entry WHERE id = ?`,
      )
      .get(timeEntryId) as
      | { start_at: string; end_at: string; project_id: string | null; goal_id: number | null }
      | undefined;
    if (!row) return null;
    const notes = [placementNote(db, row), minChunkNote(db, row)].filter(
      (n): n is string => n !== null,
    );
    return notes.length > 0 ? notes.join('; ') : null;
  } catch {
    return null;
  }
}
