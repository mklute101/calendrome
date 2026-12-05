/**
 * Agent lane geometry and labels (docs/ai-track.md, section 7.2).
 * Pure functions so the lane is testable without a browser; the
 * component only maps these onto elements.
 */
import type { AgentLaneItem, AgentLaneState } from '../types';
import { durationToPx, timeToOffset, TIMELINE_HEIGHT } from './geometry';

export const LANE_STATE: Record<AgentLaneState, { glyph: string; label: string }> = {
  queued: { glyph: '○', label: 'Queued' },
  running: { glyph: '▶', label: 'Running' },
  review: { glyph: '◆', label: 'Done, needs review' },
  reviewed: { glyph: '✓', label: 'Done, reviewed' },
  failed: { glyph: '▲', label: 'Failed' },
};

/** Chip height for work outside the visible hours (overnight runs). */
export const CHIP_PX = 20;
const CHIP_GAP = 2;

export interface LaneBox {
  item: AgentLaneItem;
  top: number;
  height: number;
  /** Outside the visible hours: rendered as a stacked chip at the top or bottom edge. */
  chip: 'early' | 'late' | null;
}

/**
 * Position a day's lane items. Work entirely before the first visible
 * hour stacks as chips from the top edge, work after the last from the
 * bottom edge; work that straddles an edge is clipped to the grid.
 */
export function layoutLane(items: AgentLaneItem[]): LaneBox[] {
  let early = 0;
  let late = 0;
  return items.map((item) => {
    const top = timeToOffset(item.start_at);
    const span = Math.max(0, (Date.parse(item.end_at) - Date.parse(item.start_at)) / 60_000);
    const height = Math.max(durationToPx(span), CHIP_PX);
    const bottom = top + durationToPx(span);
    if (bottom <= 0) {
      return { item, top: CHIP_GAP + early++ * (CHIP_PX + CHIP_GAP), height: CHIP_PX, chip: 'early' };
    }
    if (top >= TIMELINE_HEIGHT) {
      return {
        item,
        top: TIMELINE_HEIGHT - (++late) * (CHIP_PX + CHIP_GAP),
        height: CHIP_PX,
        chip: 'late',
      };
    }
    const clippedTop = Math.max(0, top);
    const clippedHeight = Math.max(CHIP_PX, Math.min(TIMELINE_HEIGHT, top + height) - clippedTop);
    return { item, top: clippedTop, height: clippedHeight, chip: null };
  });
}

/** Tooltip / accessible label for a lane item. */
export function laneLabel(item: AgentLaneItem, fmtTime: (iso: string) => string): string {
  const parts = [
    `${LANE_STATE[item.state].label}: ${item.title}`,
    `${fmtTime(item.start_at)} to ${fmtTime(item.end_at)} (agent time, not your hours)`,
  ];
  if (item.feeds_time_entry_id !== null) {
    parts.push(
      `Feeds: ${item.feeds_title ?? 'a block'}${item.feeds_start_at ? ` at ${fmtTime(item.feeds_start_at)}` : ''}`,
    );
  }
  if (item.agent) parts.push(`Agent: ${item.agent}`);
  if (item.summary) parts.push(item.summary);
  return parts.join('\n');
}

/**
 * The state each fed human block should show, keyed by its
 * time_entry id. With several runs feeding one block, the one most in
 * need of attention wins (failed over waiting over done).
 */
const PRIORITY: AgentLaneState[] = ['failed', 'running', 'queued', 'review', 'reviewed'];
export function fedStates(items: AgentLaneItem[]): Map<number, AgentLaneState> {
  const out = new Map<number, AgentLaneState>();
  for (const it of items) {
    if (it.feeds_time_entry_id === null) continue;
    const prev = out.get(it.feeds_time_entry_id);
    if (prev === undefined || PRIORITY.indexOf(it.state) < PRIORITY.indexOf(prev)) {
      out.set(it.feeds_time_entry_id, it.state);
    }
  }
  return out;
}

/** The tag a fed human block carries, per the agent state feeding it. */
export function fedTag(state: AgentLaneState): { text: string; tone: 'done' | 'waiting' | 'failed' } {
  if (state === 'failed') return { text: '▲ agent failed', tone: 'failed' };
  if (state === 'queued' || state === 'running') return { text: '○ waiting on agent', tone: 'waiting' };
  return { text: '◆ from agent', tone: 'done' };
}
