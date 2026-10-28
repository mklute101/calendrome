import { describe, it, expect, vi, afterEach } from 'vitest';
import { msUntilNextTick, startClock } from '../src/gui/app/lib/clock';

/**
 * The week view's clock (#199): the now-line and the today column
 * must move without a data change. `startClock` is the framework-free
 * core of `useNow`; it ticks on minute boundaries and immediately on
 * window wake, and stops cleanly.
 */

class FakeTarget {
  listeners = new Map<string, Set<() => void>>();
  addEventListener(type: string, fn: () => void) {
    if (!this.listeners.has(type)) this.listeners.set(type, new Set());
    this.listeners.get(type)!.add(fn);
  }
  removeEventListener(type: string, fn: () => void) {
    this.listeners.get(type)?.delete(fn);
  }
  fire(type: string) {
    for (const fn of this.listeners.get(type) ?? []) fn();
  }
  count(type: string) {
    return this.listeners.get(type)?.size ?? 0;
  }
}

afterEach(() => {
  vi.useRealTimers();
});

describe('msUntilNextTick', () => {
  it('aligns to the next multiple of the interval', () => {
    expect(msUntilNextTick(0, 60_000)).toBe(60_000);
    expect(msUntilNextTick(59_000, 60_000)).toBe(1_000);
    expect(msUntilNextTick(60_000, 60_000)).toBe(60_000);
    expect(msUntilNextTick(61_500, 60_000)).toBe(58_500);
  });
});

describe('startClock (#199)', () => {
  it('ticks at least once a minute with no data changes, on the minute boundary', () => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date('2026-10-20T14:20:30Z'));
    const ticks: Date[] = [];
    const win = new FakeTarget();
    const doc = new FakeTarget();
    const stop = startClock({ intervalMs: 60_000, onTick: (d) => ticks.push(d), win, doc });

    vi.advanceTimersByTime(29_000);
    expect(ticks).toHaveLength(0); // not yet at :21:00
    vi.advanceTimersByTime(1_000);
    expect(ticks).toHaveLength(1);
    expect(ticks[0].toISOString()).toBe('2026-10-20T14:21:00.000Z');
    vi.advanceTimersByTime(60_000 * 3);
    expect(ticks).toHaveLength(4);
    stop();
  });

  it('ticks immediately on focus, pageshow and visibilitychange, then realigns', () => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date('2026-10-20T14:20:30Z'));
    const ticks: Date[] = [];
    const win = new FakeTarget();
    const doc = new FakeTarget();
    const stop = startClock({ intervalMs: 60_000, onTick: (d) => ticks.push(d), win, doc });

    vi.advanceTimersByTime(10_000); // 14:20:40, a backgrounded window wakes
    win.fire('focus');
    expect(ticks).toHaveLength(1);
    expect(ticks[0].toISOString()).toBe('2026-10-20T14:20:40.000Z');
    doc.fire('visibilitychange');
    win.fire('pageshow');
    expect(ticks).toHaveLength(3);
    // The boundary tick still lands at :21:00, not 60s after the wake.
    vi.advanceTimersByTime(20_000);
    expect(ticks).toHaveLength(4);
    expect(ticks[3].toISOString()).toBe('2026-10-20T14:21:00.000Z');
    stop();
  });

  it('crosses local midnight: the tick after 23:59 reports the next calendar day', () => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date(2026, 9, 20, 23, 59, 30)); // local 23:59:30
    const ticks: Date[] = [];
    const stop = startClock({
      intervalMs: 60_000,
      onTick: (d) => ticks.push(d),
      win: new FakeTarget(),
      doc: new FakeTarget(),
    });
    vi.advanceTimersByTime(30_000);
    expect(ticks).toHaveLength(1);
    expect(ticks[0].getDate()).toBe(21);
    expect(ticks[0].getHours()).toBe(0);
    stop();
  });

  it('stop() clears the timer and the wake listeners', () => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date('2026-10-20T14:20:30Z'));
    const ticks: Date[] = [];
    const win = new FakeTarget();
    const doc = new FakeTarget();
    const stop = startClock({ intervalMs: 60_000, onTick: (d) => ticks.push(d), win, doc });
    expect(win.count('focus')).toBe(1);
    expect(doc.count('visibilitychange')).toBe(1);
    stop();
    expect(win.count('focus')).toBe(0);
    expect(win.count('pageshow')).toBe(0);
    expect(doc.count('visibilitychange')).toBe(0);
    vi.advanceTimersByTime(10 * 60_000);
    win.fire('focus');
    expect(ticks).toHaveLength(0);
  });
});
