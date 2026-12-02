/**
 * Week auto-layout (docs/unified-envelope.md): propose task-less
 * blocks for a week from assignments alone.
 *
 * Need per envelope = the week's target minus confirmed and scheduled
 * time. Free time = the envelope's category window (plus `open_time`)
 * minus every existing entry and `block_time` reservation, from "now"
 * when the week is in progress. The fill is greedy and deterministic:
 * largest need first, one block per envelope per pass, each pass
 * choosing the day that envelope has the least on, earliest free slot.
 * A proposed block is taken out of every category's free time, so two
 * envelopes are never proposed for the same hour. A ceiling is filled
 * up to its cap: the cap is the hours the week plans for it.
 *
 * It is a proposal generator, not an optimiser, and it never writes
 * unless `apply` is set. Habits are left out: their instances already
 * sit on the grid.
 */
import type { DB } from './db/connection.js';
import { getEnvelopes, type EnvelopeRow } from './assignments.js';
import { listAvailabilityOverrides } from './availability.js';
import { listCategories } from './categories.js';
import { nowMs } from './clock.js';
import { addDays, localDayOf, weekRange } from './day-range.js';
import { assertMonday, getGoal } from './goals.js';
import { placeEnvelopeBlock } from './placement.js';
import { getProject } from './projects.js';
import {
  intersectIntervals,
  mergeIntervals,
  subtractIntervals,
  windowIntervals,
  type Interval,
} from './supply.js';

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
  /** Set when `apply` placed the block. */
  time_entry_id?: number;
}

export interface WeekLayoutProposal {
  week_start: string;
  applied: boolean;
  blocks: ProposedBlock[];
  /** Need that found no free slot. */
  unplaced: { envelope_type: string; envelope_id: string; title: string; minutes: number }[];
  proposed_minutes: number;
}

export interface ProposeLayoutOptions {
  /** Place the proposed blocks (default false: proposal only). */
  apply?: boolean;
  /** Smallest block worth proposing (default 60; a goal's min_chunk_minutes wins). */
  min_block_minutes?: number;
  /** Longest single block (default 120). */
  max_block_minutes?: number;
  /** Only propose at or after this instant (default: now, when inside the week). */
  from?: string;
  /** Limit to these envelopes ("type:id"). */
  only?: string[];
}

const STEP_MS = 15 * 60_000;
const ceilStep = (ms: number): number => Math.ceil(ms / STEP_MS) * STEP_MS;

function localHhmm(ms: number, timeZone: string): string {
  return new Intl.DateTimeFormat('en-GB', {
    timeZone,
    hour: '2-digit',
    minute: '2-digit',
    hourCycle: 'h23',
  }).format(new Date(ms));
}

interface Candidate {
  row: EnvelopeRow;
  type: 'project' | 'goal';
  categoryId: string;
  timezone: string;
  remaining: number;
  minChunk: number;
  perDay: Map<string, number>;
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

  const categories = new Map(listCategories(db).map((c) => [c.id, c]));
  const rows = getEnvelopes(db, weekStart);
  const only = opts.only ? new Set(opts.only) : null;

  // Candidates: targeted, unsnoozed projects and goals with need left.
  const candidates: Candidate[] = [];
  for (const row of rows) {
    if (row.envelope_type === 'habit') continue;
    if (only && !only.has(`${row.envelope_type}:${row.envelope_id}`)) continue;
    if (row.funding === 'snoozed' || row.assigned === null) continue;
    const total = row.activity.confirmed_minutes + row.activity.scheduled_minutes;
    const need = Math.floor(Math.max(0, row.assigned - total) / 15) * 15;
    if (need < 15) continue;
    let projectId = row.envelope_id;
    let minChunk = minBlock;
    if (row.envelope_type === 'goal') {
      const goal = getGoal(db, Number(row.envelope_id));
      if (!goal) continue;
      projectId = goal.project_id;
      if (goal.min_chunk_minutes != null) minChunk = goal.min_chunk_minutes;
    }
    const categoryId = getProject(db, projectId)?.category_id ?? 'work';
    const category = categories.get(categoryId);
    if (!category) continue;
    candidates.push({
      row,
      type: row.envelope_type,
      categoryId,
      timezone: category.timezone || 'UTC',
      remaining: need,
      minChunk,
      perDay: new Map(),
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
    (a, b) =>
      b.remaining - a.remaining ||
      `${a.type}:${a.row.envelope_id}`.localeCompare(`${b.type}:${b.row.envelope_id}`),
  );

  // Free time per category.
  const free = new Map<string, Interval[]>();
  for (const category of categories.values()) {
    const tz = category.timezone || 'UTC';
    const range = weekRange(weekStart, tz);
    const startMs = Math.max(Date.parse(range.startIso), fromMs);
    const endMs = Date.parse(range.endIso);
    if (endMs <= startMs) {
      free.set(category.id, []);
      continue;
    }
    const week: Interval[] = [{ start: startMs, end: endMs }];
    const busy = mergeIntervals(
      (
        db
          .prepare('SELECT start_at, end_at FROM time_entry WHERE start_at < ? AND end_at > ?')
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
  }

  const days = Array.from({ length: 7 }, (_, i) => addDays(weekStart, i));
  const blocks: ProposedBlock[] = [];

  const takeSlot = (c: Candidate): boolean => {
    const slots = free.get(c.categoryId) ?? [];
    const chunkMin = Math.min(c.minChunk, c.remaining);
    // Days ordered by how little this envelope already has on them.
    const order = [...days].sort(
      (a, b) => (c.perDay.get(a) ?? 0) - (c.perDay.get(b) ?? 0) || a.localeCompare(b),
    );
    for (const day of order) {
      for (let i = 0; i < slots.length; i++) {
        const slot = slots[i];
        const start = ceilStep(slot.start);
        if (localDayOf(new Date(start), c.timezone) !== day) continue;
        const roomMin = Math.floor((slot.end - start) / STEP_MS) * 15;
        if (roomMin < chunkMin) continue;
        let minutes = Math.min(maxBlock, c.remaining, roomMin);
        // Never strand a tail shorter than the minimum chunk: shorten
        // this block so the rest is a full chunk, or take it all.
        const tail = c.remaining - minutes;
        if (tail > 0 && tail < c.minChunk) {
          if (c.remaining - c.minChunk >= c.minChunk) minutes = c.remaining - c.minChunk;
          else if (roomMin >= c.remaining) minutes = c.remaining;
        }
        // Do not leave a sliver of free time too short to use: absorb it.
        const slack = roomMin - minutes;
        const tailAfter = c.remaining - roomMin;
        if (slack > 0 && slack < chunkMin && (tailAfter === 0 || tailAfter >= c.minChunk)) {
          minutes = roomMin;
        }
        const end = start + minutes * 60_000;
        // Carve the block out of every category's free list, not just
        // this one: a person is in one place at a time, so an hour that
        // is free in two categories can only be proposed once.
        for (const [categoryId, list] of free) {
          free.set(categoryId, subtractIntervals(list, [{ start, end }]));
        }
        blocks.push({
          envelope_type: c.type,
          envelope_id: c.row.envelope_id,
          title: c.row.title,
          category_id: c.categoryId,
          start: new Date(start).toISOString().replace('.000Z', 'Z'),
          end: new Date(end).toISOString().replace('.000Z', 'Z'),
          minutes,
          local_day: day,
          local_start: localHhmm(start, c.timezone),
          local_end: localHhmm(end, c.timezone),
        });
        c.remaining -= minutes;
        c.perDay.set(day, (c.perDay.get(day) ?? 0) + minutes);
        return true;
      }
    }
    return false;
  };

  // Round-robin passes until nothing more fits.
  let progress = true;
  while (progress) {
    progress = false;
    for (const c of candidates) {
      if (c.remaining < 15) continue;
      if (takeSlot(c)) progress = true;
    }
  }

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
      })),
    proposed_minutes: blocks.reduce((sum, b) => sum + b.minutes, 0),
  };
}
