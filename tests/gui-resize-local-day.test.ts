// Regression guard for #181: resizing a block whose UTC date differs
// from its local date must keep the end on the same local day. The
// bug only shows west of UTC in the evening (east of UTC in the early
// morning), so TZ is pinned before anything touches Date.
process.env.TZ = 'America/Chicago';

import { describe, it, expect } from 'vitest';
import { localDateTimeIso, resizeEndIso } from '../src/gui/app/lib/geometry';

describe('resizeEndIso (#181 regression guard)', () => {
  it('sanity-checks the timezone is actually pinned', () => {
    // 01:30Z on the 14th is 20:30 on the 13th in America/Chicago (CDT).
    expect(new Date('2026-07-14T01:30:00Z').getDate()).toBe(13);
  });

  it('keeps a 20:30 CDT block on the same local day when resized to 60 min', () => {
    const startAt = '2026-07-14T01:30:00Z'; // Mon 7/13 20:30 CDT
    const end = resizeEndIso(startAt, 60);
    expect(end).toBe('2026-07-14T02:30:00.000Z'); // 21:30 CDT, same evening
    expect(new Date(end).getTime() - Date.parse(startAt)).toBe(60 * 60_000);
  });

  it('documents the old bug: deriving the day from the UTC date lands 24h later', () => {
    const startAt = '2026-07-14T01:30:00Z';
    const utcDay = startAt.slice(0, 10); // '2026-07-14' — the UTC date
    const buggy = localDateTimeIso(utcDay, 20 * 60 + 30 + 60); // read as local 7/14
    expect(Date.parse(buggy) - Date.parse(startAt)).toBe((24 * 60 + 60) * 60_000);
    expect(Date.parse(resizeEndIso(startAt, 60)) - Date.parse(startAt)).toBe(60 * 60_000);
  });

  it('handles a daytime block the same way (no over-correction)', () => {
    const startAt = '2026-07-15T14:00:00Z'; // Wed 7/15 09:00 CDT
    expect(resizeEndIso(startAt, 45)).toBe('2026-07-15T14:45:00.000Z');
  });
});
