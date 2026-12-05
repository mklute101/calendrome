/**
 * Week auto-layout (docs/unified-envelope.md): propose task-less
 * blocks for a week from assignments alone.
 *
 * Need per envelope = the week's target minus confirmed and scheduled
 * time. Free time = the envelope's category window (plus `open_time`)
 * minus every existing entry and `block_time` reservation, from "now"
 * when the week is in progress.
 *
 * Placement is scored and deterministic. Each turn an envelope looks
 * at every free slot it could start a block in, drops the ones a hard
 * constraint rules out (never windows, only_days, daylight, a daily
 * block limit, the minimum gap between its blocks), and takes the best
 * of the rest:
 *
 *   score = time-of-day fit (its own day-part weights plus the
 *           category day shape for its energy tag, averaged over the
 *           block) + preferred-day bonus - minutes it already has on
 *           that day / spread scale
 *
 * Ties go to the earlier day, then the earlier start. Envelopes with
 * preferences are laid out first, most constrained first; neutral
 * envelopes then fill what is left, largest need first, one block per
 * envelope per pass. With no preferences stored every fit is zero, so
 * the order collapses to "lightest day, earliest free slot": the
 * greedy fill this replaced.
 *
 * A block is never proposed where its fit is negative (an avoided
 * part of the day) and never extends into one; that need is returned
 * under `unplaced` with the reason instead. A proposed block is taken
 * out of every category's free time, so two envelopes are never
 * proposed for the same hour. A ceiling is filled up to its cap: the
 * cap is the hours the week plans for it.
 *
 * It never writes unless `apply` is set. Habits are left out: their
 * instances already sit on the grid. Preferences: src/layout-prefs.ts.
 */
import type { DB } from './db/connection.js';
import { getEnvelopes, type EnvelopeRow } from './assignments.js';
import { listAvailabilityOverrides } from './availability.js';
import { listCategories } from './categories.js';
import { nowMs } from './clock.js';
import { addDays, tzOffsetMs, weekRange, zonedTimeToUtcMs } from './day-range.js';
import { assertMonday, getGoal } from './goals.js';
import {
  getDayShape,
  getLayoutConfig,
  getLayoutPreferences,
  hhmmToMinutes,
  type DayShape,
  type LayoutConfig,
  type LayoutPreferences,
} from './layout-prefs.js';
import { placeEnvelopeBlock } from './placement.js';
import { getProject } from './projects.js';
import {
  intersectIntervals,
  mergeIntervals,
  subtractIntervals,
  windowIntervals,
  type Interval,
} from './supply.js';
import { humanTimeSql } from './time-entry-sources.js';

export interface ProposedBlock {
  envelope_type: 'project' | 'goal';
  envelope_id: string;
  title: string;
  category_id: string;
  start: string;
  end: string;
  minutes: number;
  /** Civil date and wall-clock times in the category's timezone. */
  local_day: string;
  local_start: string;
  local_end: string;
  /** Time-of-day fit of this block, -1..1 plus any preferred-day bonus. 0 when nothing is preferred. */
  score: number;
  /** One line on why the block sits here. */
  reason: string;
  /** Set when `apply` placed the block. */
  time_entry_id?: number;
}

export interface UnplacedNeed {
  envelope_type: string;
  envelope_id: string;
  title: string;
  minutes: number;
  /** Why no acceptable slot was found. */
  reason: string;
}

export interface WeekLayoutProposal {
  week_start: string;
  applied: boolean;
  blocks: ProposedBlock[];
  /** Need that found no acceptable slot. */
  unplaced: UnplacedNeed[];
  proposed_minutes: number;
}

export interface ProposeLayoutOptions {
  /** Place the proposed blocks (default false: proposal only). */
  apply?: boolean;
  /** Smallest block worth proposing (default 60; a preference or a goal's min_chunk_minutes wins). */
  min_block_minutes?: number;
  /** Longest single block (default 120; a preference wins). */
  max_block_minutes?: number;
  /** Only propose at or after this instant (default: now, when inside the week). */
  from?: string;
  /** Limit to these envelopes ("type:id"). */
  only?: string[];
  /** Lay the week out as if no preferences or day shapes were stored. */
  ignore_preferences?: boolean;
}

const STEP_MIN = 15;
const STEP_MS = STEP_MIN * 60_000;
const EPSILON = 1e-9;
const ceilStep = (ms: number): number => Math.ceil(ms / STEP_MS) * STEP_MS;

// ---------------------------------------------------------------------------
// Local wall-clock reads, cached per timezone and instant.
// ---------------------------------------------------------------------------

interface LocalTime {
  day: string;
  /** Minutes since local midnight. */
  minutes: number;
  /** 0=Sun..6=Sat. */
  dow: number;
  month: number;
}

function localClock(): (ms: number, timeZone: string) => LocalTime {
  const cache = new Map<string, Map<number, LocalTime>>();
  return (ms, timeZone) => {
    let zone = cache.get(timeZone);
    if (!zone) {
      zone = new Map();
      cache.set(timeZone, zone);
    }
    let hit = zone.get(ms);
    if (!hit) {
      const local = new Date(ms + (timeZone === 'UTC' ? 0 : tzOffsetMs(timeZone, ms)));
      hit = {
        day: local.toISOString().slice(0, 10),
        minutes: local.getUTCHours() * 60 + local.getUTCMinutes(),
        dow: local.getUTCDay(),
        month: local.getUTCMonth() + 1,
      };
      zone.set(ms, hit);
    }
    return hit;
  };
}

const hhmm = (minutes: number): string =>
  `${String(Math.floor(minutes / 60)).padStart(2, '0')}:${String(minutes % 60).padStart(2, '0')}`;

// ---------------------------------------------------------------------------
// Candidates.
// ---------------------------------------------------------------------------

interface DayPart {
  name: string;
  start: number;
  end: number;
}

interface Candidate {
  row: EnvelopeRow;
  type: 'project' | 'goal';
  key: string;
  categoryId: string;
  timezone: string;
  remaining: number;
  minChunk: number;
  maxBlock: number;
  /** A preference fixed the longest block: never stretch past it. */
  strictMax: boolean;
  prefs: LayoutPreferences;
  shape: DayShape | null;
  /** Anything stored that can move or rule out a block. */
  hasPrefs: boolean;
  /** It has a soft time-of-day or day preference. */
  soft: boolean;
  /** Hard constraints count double, a soft preference once: most constrained goes first. */
  constraintRank: number;
  perDay: Map<string, number>;
  blocksPerDay: Map<string, number>;
  /** Blocks proposed so far, for min_gap_minutes. */
  placed: Interval[];
  /** Why the search found nothing, for the unplaced report. Free time only shrinks, so the first miss is final. */
  failure: string;
  exhausted: boolean;
}

interface Choice {
  start: number;
  minutes: number;
  day: string;
  fit: number;
  total: number;
  parts: string[];
  preferredDay: boolean;
}

export function proposeWeekLayout(
  db: DB,
  weekStart: string,
  opts: ProposeLayoutOptions = {},
): WeekLayoutProposal {
  assertMonday(weekStart);
  const minBlock = opts.min_block_minutes ?? 60;
  const maxBlock = opts.max_block_minutes ?? 120;
  if (!Number.isInteger(minBlock) || minBlock < 15 || !Number.isInteger(maxBlock) || maxBlock < minBlock) {
    throw new Error('min_block_minutes must be >= 15 and max_block_minutes >= min_block_minutes');
  }
  let fromMs = opts.from !== undefined ? Date.parse(opts.from) : nowMs();
  if (Number.isNaN(fromMs)) throw new Error(`from is not a valid ISO 8601 timestamp: ${opts.from}`);
  fromMs = ceilStep(fromMs);

  const usePrefs = opts.ignore_preferences !== true;
  const config: LayoutConfig = getLayoutConfig(db);
  const dayParts: DayPart[] = Object.entries(config.day_parts)
    .map(([name, bounds]) => ({
      name,
      start: hhmmToMinutes(bounds.start, name),
      end: hhmmToMinutes(bounds.end, name, true),
    }))
    .sort((a, b) => a.start - b.start);
  const local = localClock();

  const categories = new Map(listCategories(db).map((c) => [c.id, c]));
  const shapes = new Map<string, DayShape | null>();
  const shapeOf = (categoryId: string): DayShape | null => {
    if (!usePrefs) return null;
    if (!shapes.has(categoryId)) shapes.set(categoryId, getDayShape(db, categoryId));
    return shapes.get(categoryId) ?? null;
  };
  const rows = getEnvelopes(db, weekStart);
  const only = opts.only ? new Set(opts.only) : null;

  // Candidates: targeted, unsnoozed projects and goals with need left.
  const candidates: Candidate[] = [];
  for (const row of rows) {
    if (row.envelope_type === 'habit') continue;
    const key = `${row.envelope_type}:${row.envelope_id}`;
    if (only && !only.has(key)) continue;
    if (row.funding === 'snoozed' || row.assigned === null) continue;
    const total = row.activity.confirmed_minutes + row.activity.scheduled_minutes;
    const need = Math.floor(Math.max(0, row.assigned - total) / 15) * 15;
    if (need < 15) continue;
    const prefs: LayoutPreferences = usePrefs
      ? (getLayoutPreferences(db, row.envelope_type, row.envelope_id) ?? {})
      : {};
    let projectId = row.envelope_id;
    let minChunk = minBlock;
    if (row.envelope_type === 'goal') {
      const goal = getGoal(db, Number(row.envelope_id));
      if (!goal) continue;
      projectId = goal.project_id;
      if (goal.min_chunk_minutes != null) minChunk = goal.min_chunk_minutes;
    }
    if (prefs.min_block_minutes !== undefined) minChunk = prefs.min_block_minutes;
    const strictMax = prefs.max_block_minutes !== undefined;
    let longest = prefs.max_block_minutes ?? maxBlock;
    if (strictMax && longest < minChunk) minChunk = longest;
    if (!strictMax && prefs.min_block_minutes !== undefined && longest < minChunk) longest = minChunk;
    const categoryId = getProject(db, projectId)?.category_id ?? 'work';
    const category = categories.get(categoryId);
    if (!category) continue;
    const shape = prefs.energy ? shapeOf(categoryId) : null;
    const hard =
      (prefs.daylight_only ? 1 : 0) +
      (prefs.never?.length ? 1 : 0) +
      (prefs.only_days ? 1 : 0) +
      (prefs.max_blocks_per_day !== undefined ? 1 : 0) +
      (prefs.min_gap_minutes !== undefined ? 1 : 0);
    const soft =
      Object.keys(prefs.day_parts ?? {}).length > 0 ||
      (prefs.preferred_days?.length ?? 0) > 0 ||
      (shape !== null && Object.keys(shape).length > 0);
    candidates.push({
      row,
      type: row.envelope_type,
      key,
      categoryId,
      timezone: category.timezone || 'UTC',
      remaining: need,
      minChunk,
      maxBlock: longest,
      strictMax,
      prefs,
      shape,
      hasPrefs: hard > 0 || soft || prefs.window === 'any' || strictMax || prefs.min_block_minutes !== undefined,
      soft,
      constraintRank: hard * 2 + (soft ? 1 : 0),
      perDay: new Map(),
      blocksPerDay: new Map(),
      placed: [],
      failure: 'no free time left in its window',
      exhausted: false,
    });
  }
  // An umbrella's need is covered first by its activities' own blocks.
  for (const umbrella of candidates) {
    if (umbrella.type !== 'project' || umbrella.row.direction !== 'floor') continue;
    const children = candidates
      .filter((c) => c.row.umbrella_id === umbrella.row.envelope_id)
      .reduce((sum, c) => sum + c.remaining, 0);
    umbrella.remaining = Math.max(0, umbrella.remaining - children);
  }
  candidates.sort(
    (a, b) => b.constraintRank - a.constraintRank || b.remaining - a.remaining || a.key.localeCompare(b.key),
  );

  // Free time per category: inside its window, and anywhere in its week.
  const free = new Map<string, Interval[]>();
  const freeAny = new Map<string, Interval[]>();
  for (const category of categories.values()) {
    const tz = category.timezone || 'UTC';
    const range = weekRange(weekStart, tz);
    const startMs = Math.max(Date.parse(range.startIso), fromMs);
    const endMs = Date.parse(range.endIso);
    if (endMs <= startMs) {
      free.set(category.id, []);
      freeAny.set(category.id, []);
      continue;
    }
    const week: Interval[] = [{ start: startMs, end: endMs }];
    const busy = mergeIntervals(
      (
        db
          .prepare(
            `SELECT start_at, end_at FROM time_entry
              WHERE start_at < ? AND end_at > ? AND ${humanTimeSql('')}`,
          )
          .all(range.endIso, range.startIso) as { start_at: string; end_at: string }[]
      ).map((r) => ({ start: Date.parse(r.start_at), end: Date.parse(r.end_at) })),
    );
    const overrides = listAvailabilityOverrides(db, { from: range.startIso, to: range.endIso });
    const mine = (o: { category_id: string | null }) =>
      o.category_id === null || o.category_id === category.id;
    const toIv = (o: { start: string; end: string }): Interval => ({
      start: Date.parse(o.start),
      end: Date.parse(o.end),
    });
    const blocks = mergeIntervals(overrides.filter((o) => o.available === 0 && mine(o)).map(toIv));
    const opens = overrides.filter((o) => o.available === 1 && mine(o)).map(toIv);
    const open = mergeIntervals([
      ...windowIntervals(weekStart, category.default_window, tz),
      ...opens,
    ]);
    free.set(
      category.id,
      subtractIntervals(subtractIntervals(intersectIntervals(open, week), busy), blocks),
    );
    freeAny.set(category.id, subtractIntervals(subtractIntervals(week, busy), blocks));
  }

  const blocks: ProposedBlock[] = [];

  // -- Per-step reads for one candidate ------------------------------------

  const partAt = (minutes: number): string | null => {
    for (const part of dayParts) if (minutes >= part.start && minutes < part.end) return part.name;
    return null;
  };

  /** A hard constraint rules this 15-minute step out. */
  const stepForbidden = (c: Candidate, ms: number): boolean => {
    const p = c.prefs;
    if (p.min_gap_minutes !== undefined) {
      const gap = p.min_gap_minutes * 60_000;
      for (const b of c.placed) if (ms < b.end + gap && ms + STEP_MS > b.start - gap) return true;
    }
    if (!p.only_days && !p.never && !p.daylight_only) return false;
    const t = local(ms, c.timezone);
    if (p.only_days && !p.only_days.includes(t.dow)) return true;
    const stepEnd = t.minutes + STEP_MIN;
    if (p.never) {
      for (const w of p.never) {
        if (w.days && !w.days.includes(t.dow)) continue;
        const start = hhmmToMinutes(w.start, 'never');
        const end = hhmmToMinutes(w.end, 'never', true);
        if (t.minutes < end && stepEnd > start) return true;
      }
    }
    if (p.daylight_only) {
      const bounds = config.daylight[String(t.month)];
      if (bounds) {
        const rise = hhmmToMinutes(bounds.sunrise, 'sunrise');
        const set = hhmmToMinutes(bounds.sunset, 'sunset', true);
        if (t.minutes < rise || stepEnd > set) return true;
      }
    }
    return false;
  };

  /** Time-of-day weight of one step: own day-part weight plus the day shape for its energy. */
  const stepWeight = (c: Candidate, ms: number): { weight: number; part: string | null } => {
    const part = partAt(local(ms, c.timezone).minutes);
    if (part === null) return { weight: 0, part };
    const own = c.prefs.day_parts?.[part] ?? 0;
    const shaped = c.prefs.energy ? (c.shape?.[part]?.[c.prefs.energy] ?? 0) : 0;
    return { weight: own + shaped, part };
  };

  /** Extra block starts worth trying inside a slot: where a day part, a never window or daylight begins. */
  const anchorsIn = (c: Candidate, slot: Interval): number[] => {
    const out = new Set<number>([ceilStep(slot.start)]);
    if (!c.hasPrefs) return [...out];
    const marks = new Set<string>();
    for (const part of dayParts) {
      marks.add(hhmm(part.start));
      if (part.end < 1440) marks.add(hhmm(part.end));
    }
    for (const w of c.prefs.never ?? []) if (w.end !== '24:00') marks.add(w.end);
    if (c.prefs.daylight_only) for (const b of Object.values(config.daylight)) marks.add(b.sunrise);
    marks.add('00:00');
    if (c.prefs.min_gap_minutes !== undefined) {
      for (const b of c.placed) {
        const at = b.end + c.prefs.min_gap_minutes * 60_000;
        if (at > slot.start && at < slot.end) out.add(at);
      }
    }
    let day = local(slot.start, c.timezone).day;
    const lastDay = local(slot.end - 1, c.timezone).day;
    for (;;) {
      for (const mark of marks) {
        const at = ceilStep(zonedTimeToUtcMs(day, mark, c.timezone));
        if (at > slot.start && at < slot.end) out.add(at);
      }
      if (day >= lastDay) break;
      day = addDays(day, 1);
    }
    return [...out].sort((a, b) => a - b);
  };

  const describe = (c: Candidate, choice: Choice): string => {
    if (!c.hasPrefs) return 'earliest free slot on its lightest day';
    const bits: string[] = [];
    if (choice.fit > EPSILON && choice.parts.length > 0) {
      const where = choice.parts.join(' and ').replace(/_/g, ' ');
      bits.push(c.prefs.energy && c.shape ? `${where}: ${c.prefs.energy}-work time` : `preferred ${where}`);
    } else if (c.soft) {
      bits.push('neutral time, preferred times were taken or not free');
    }
    if (choice.preferredDay) bits.push('preferred day');
    if (c.prefs.daylight_only) bits.push('in daylight');
    if (c.prefs.window === 'any') bits.push('outside the category window allowed');
    if ((c.perDay.get(choice.day) ?? 0) === 0) bits.push('first block that day');
    return bits.length > 0 ? bits.join('; ') : 'earliest free slot that meets its limits';
  };

  // -- One turn: the best acceptable block for a candidate ------------------

  const takeSlot = (c: Candidate): boolean => {
    const slots = (c.prefs.window === 'any' ? freeAny : free).get(c.categoryId) ?? [];
    const chunkMin = Math.min(c.minChunk, c.remaining);
    let best: Choice | null = null;
    let sawAny = false;
    let sawRoom = false;
    let sawAllowed = false;
    let sawUnderLimit = false;
    for (const slot of slots) {
      const slotStart = ceilStep(slot.start);
      const slotRoom = Math.floor((slot.end - slotStart) / STEP_MS) * STEP_MIN;
      if (slotRoom >= STEP_MIN) sawAny = true;
      if (slotRoom >= chunkMin) sawRoom = true;
      else continue;
      for (const start of anchorsIn(c, slot)) {
        // Do not strand a sliver in front of the block: when the run
        // of time this envelope likes (positive weight, nothing hard
        // against it) just before the anchor is shorter than its
        // minimum block, an earlier candidate (the slot start, or
        // where that run begins) covers it instead. Neutral time in
        // front is left alone: it costs this envelope nothing to skip.
        if (c.hasPrefs && start > slotStart) {
          let lead = 0;
          for (let at = start - STEP_MS; at >= slotStart && lead < chunkMin; at -= STEP_MS) {
            if (stepForbidden(c, at) || stepWeight(c, at).weight <= EPSILON) break;
            lead += STEP_MIN;
          }
          if (lead > 0 && lead < chunkMin) continue;
        }
        // Room: consecutive steps that no hard constraint rules out and
        // that are not an avoided part of the day.
        const steps = Math.floor((slot.end - start) / STEP_MS);
        let allowedSteps = steps;
        let goodSteps = steps;
        const weights: { weight: number; part: string | null }[] = [];
        if (c.hasPrefs) {
          // Nothing past the need plus one spare chunk changes the block.
          const scan = Math.min(steps, Math.ceil((c.remaining + chunkMin) / STEP_MIN) + 1);
          allowedSteps = 0;
          goodSteps = 0;
          let stillGood = true;
          for (let i = 0; i < scan; i++) {
            const at = start + i * STEP_MS;
            if (stepForbidden(c, at)) break;
            allowedSteps++;
            const w = stepWeight(c, at);
            weights.push(w);
            if (stillGood && w.weight >= -EPSILON) goodSteps++;
            else stillGood = false;
          }
        }
        if (allowedSteps * STEP_MIN >= chunkMin) sawAllowed = true;
        else continue;
        const t = local(start, c.timezone);
        if (
          c.prefs.max_blocks_per_day !== undefined &&
          (c.blocksPerDay.get(t.day) ?? 0) >= c.prefs.max_blocks_per_day
        ) {
          continue;
        }
        sawUnderLimit = true;
        const roomMin = goodSteps * STEP_MIN;
        if (roomMin < chunkMin) continue;
        let minutes = Math.min(c.maxBlock, c.remaining, roomMin);
        // Never strand a tail shorter than the minimum chunk: shorten
        // this block so the rest is a full chunk, or take it all.
        const tail = c.remaining - minutes;
        if (tail > 0 && tail < c.minChunk) {
          if (c.remaining - c.minChunk >= c.minChunk) minutes = c.remaining - c.minChunk;
          else if (roomMin >= c.remaining && (!c.strictMax || c.remaining <= c.maxBlock)) minutes = c.remaining;
        }
        // Do not leave a sliver of free time too short to use: absorb it.
        const slack = roomMin - minutes;
        const tailAfter = c.remaining - roomMin;
        if (!c.strictMax && slack > 0 && slack < chunkMin && (tailAfter === 0 || tailAfter >= c.minChunk)) {
          minutes = roomMin;
        }
        const used = minutes / STEP_MIN;
        let sum = 0;
        const partMinutes = new Map<string, number>();
        for (let i = 0; i < used && i < weights.length; i++) {
          sum += weights[i].weight;
          const part = weights[i].part;
          if (part !== null && weights[i].weight > EPSILON) {
            partMinutes.set(part, (partMinutes.get(part) ?? 0) + STEP_MIN);
          }
        }
        const preferredDay = c.prefs.preferred_days?.includes(t.dow) ?? false;
        const fit = sum / used + (preferredDay ? config.preferred_day_bonus : 0);
        const total = fit - (c.perDay.get(t.day) ?? 0) / config.spread_scale_minutes;
        const choice: Choice = {
          start,
          minutes,
          day: t.day,
          fit,
          total,
          parts: [...partMinutes.entries()].sort((a, b) => b[1] - a[1]).map(([name]) => name),
          preferredDay,
        };
        if (
          best === null ||
          choice.total > best.total + EPSILON ||
          (Math.abs(choice.total - best.total) <= EPSILON &&
            (choice.day < best.day || (choice.day === best.day && choice.start < best.start)))
        ) {
          best = choice;
        }
      }
    }
    if (best === null) {
      if (!sawAny) c.failure = 'no free time left in its window';
      else if (!sawRoom) c.failure = `only free slots shorter than its ${chunkMin}-minute minimum block are left`;
      else if (!sawAllowed) {
        c.failure =
          'the free time left is outside its allowed hours (never windows, allowed days, daylight or the gap between blocks)';
      } else if (!sawUnderLimit) c.failure = 'its daily block limit is reached on every day with free time';
      else c.failure = 'only avoided times of day are left';
      c.exhausted = true;
      return false;
    }
    const start = best.start;
    const end = start + best.minutes * 60_000;
    // Carve the block out of every category's free list, not just
    // this one: a person is in one place at a time, so an hour that
    // is free in two categories can only be proposed once.
    for (const map of [free, freeAny]) {
      for (const [categoryId, list] of map) {
        map.set(categoryId, subtractIntervals(list, [{ start, end }]));
      }
    }
    const endLocal = local(end, c.timezone);
    blocks.push({
      envelope_type: c.type,
      envelope_id: c.row.envelope_id,
      title: c.row.title,
      category_id: c.categoryId,
      start: new Date(start).toISOString().replace('.000Z', 'Z'),
      end: new Date(end).toISOString().replace('.000Z', 'Z'),
      minutes: best.minutes,
      local_day: best.day,
      local_start: hhmm(local(start, c.timezone).minutes),
      local_end: hhmm(endLocal.minutes),
      score: Math.round(best.fit * 100) / 100,
      reason: describe(c, best),
    });
    c.remaining -= best.minutes;
    c.perDay.set(best.day, (c.perDay.get(best.day) ?? 0) + best.minutes);
    c.blocksPerDay.set(best.day, (c.blocksPerDay.get(best.day) ?? 0) + 1);
    c.placed.push({ start, end });
    return true;
  };

  // Round-robin passes until nothing more fits: envelopes with
  // preferences first, so a neutral envelope does not take the hours
  // they asked for; then everything else.
  const fill = (group: Candidate[]): void => {
    let progress = true;
    while (progress) {
      progress = false;
      for (const c of group) {
        if (c.remaining < 15 || c.exhausted) continue;
        if (takeSlot(c)) progress = true;
      }
    }
  };
  fill(candidates.filter((c) => c.constraintRank > 0));
  fill(candidates.filter((c) => c.constraintRank === 0));

  blocks.sort((a, b) => a.start.localeCompare(b.start));
  if (opts.apply) {
    db.transaction(() => {
      for (const block of blocks) {
        const { entry } = placeEnvelopeBlock(db, {
          envelope_type: block.envelope_type,
          envelope_id: block.envelope_id,
          start: block.start,
          end: block.end,
        });
        block.time_entry_id = entry.id;
      }
    })();
  }
  return {
    week_start: weekStart,
    applied: opts.apply === true,
    blocks,
    unplaced: candidates
      .filter((c) => c.remaining >= 15)
      .map((c) => ({
        envelope_type: c.type,
        envelope_id: c.row.envelope_id,
        title: c.row.title,
        minutes: c.remaining,
        reason: c.failure,
      })),
    proposed_minutes: blocks.reduce((sum, b) => sum + b.minutes, 0),
  };
}
