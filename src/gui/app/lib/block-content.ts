/**
 * Height-aware block content (#159). A timeline block's height is set
 * by its duration, so the content has to be budgeted from that height
 * instead of rendered unconditionally and clipped mid-line:
 *
 *   lines = floor((heightPx - verticalPadding) / lineHeight)
 *
 *   1 line   title only, ellipsized
 *   2 lines  short title -> title + meta; long title -> 2-line title, no meta
 *   3+ lines 1-2 line title + meta
 *   4+ lines adornments (goal progress chip) allowed
 *
 * Meta lines never wrap. Pure, so the rule is unit-tested without a
 * DOM; the components only apply the result.
 */

export const BLOCK_PAD_V = 6; // 3px top + 3px bottom (styles.css)
export const BLOCK_LINE_H = 14; // px, 11px type
export const LONG_TITLE = 22; // chars; beyond this a title wants two lines

export interface BlockContent {
  lines: number;
  /** 1 = nowrap ellipsis, 2 = two-line clamp. */
  titleLines: 1 | 2;
  meta: boolean;
  chip: boolean;
}

export function blockContent(
  heightPx: number,
  title: string,
  opts: { padV?: number; lineH?: number } = {},
): BlockContent {
  const padV = opts.padV ?? BLOCK_PAD_V;
  const lineH = opts.lineH ?? BLOCK_LINE_H;
  const lines = Math.max(1, Math.floor((heightPx - padV) / lineH));
  const long = title.length > LONG_TITLE;
  if (lines <= 1) return { lines, titleLines: 1, meta: false, chip: false };
  if (lines === 2) {
    return long
      ? { lines, titleLines: 2, meta: false, chip: false }
      : { lines, titleLines: 1, meta: true, chip: false };
  }
  return { lines, titleLines: long ? 2 : 1, meta: true, chip: lines >= 4 };
}
