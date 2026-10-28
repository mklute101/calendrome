import { describe, it, expect } from 'vitest';
import { blockContent } from '../src/gui/app/lib/block-content';
import { durationToPx } from '../src/gui/app/lib/geometry';

/** #159: content is budgeted from block height; nothing clips mid-line. */
describe('blockContent (#159)', () => {
  const short = 'Standup';
  const long = 'Braze integration debugging session';

  it('a 15-min block shows exactly one ellipsized title line', () => {
    const c = blockContent(Math.max(20, durationToPx(15)), long);
    expect(c).toEqual({ lines: 1, titleLines: 1, meta: false, chip: false });
  });

  it('a 30-min block: short title gets title + meta, long title gets a 2-line title', () => {
    const h = durationToPx(30); // 30px -> 1 line at 14px after 6px padding
    expect(blockContent(h, short).meta).toBe(false);
    const h2 = 2 * 14 + 6;
    expect(blockContent(h2, short)).toEqual({ lines: 2, titleLines: 1, meta: true, chip: false });
    expect(blockContent(h2, long)).toEqual({ lines: 2, titleLines: 2, meta: false, chip: false });
  });

  it('a 1h block with a short title shows title + time range; a long title clamps to 2 lines with meta', () => {
    const h = durationToPx(60); // 60px -> 3 lines
    expect(blockContent(h, short)).toEqual({ lines: 3, titleLines: 1, meta: true, chip: false });
    expect(blockContent(h, long)).toEqual({ lines: 3, titleLines: 2, meta: true, chip: false });
  });

  it('adornments only once four lines fit', () => {
    expect(blockContent(durationToPx(60), short).chip).toBe(false);
    expect(blockContent(durationToPx(75), short).chip).toBe(true);
  });

  it('never reports fewer than one line', () => {
    expect(blockContent(0, short).lines).toBe(1);
  });
});
