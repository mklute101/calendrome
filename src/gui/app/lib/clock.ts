/**
 * Wall-clock subscription for the week view (#199).
 *
 * Version-gated polling (#132) only re-renders when the DB changes,
 * which removed the incidental re-render that used to move the
 * now-line and roll the "today" column at midnight. This module is
 * the explicit clock: a tick aligned to the minute boundary, plus an
 * immediate tick on `focus` / `visibilitychange` / `pageshow` so a
 * backgrounded Tauri webview catches up the moment it wakes instead
 * of up to a minute later. It knows nothing about data polling — the
 * two stay independent, so #132's "refetch only on change" is intact.
 *
 * Framework-free on purpose: the React hook (`useNow`) is a thin
 * wrapper, and this part is what the unit tests exercise with fake
 * timers and a fake event target.
 */

export interface ClockTarget {
  addEventListener(type: string, listener: () => void): void;
  removeEventListener(type: string, listener: () => void): void;
}

export interface ClockOptions {
  /** Tick cadence in ms; ticks are aligned to multiples of it. */
  intervalMs: number;
  onTick: (now: Date) => void;
  /** `window`-like target for focus/pageshow; defaults to globalThis. */
  win?: ClockTarget;
  /** `document`-like target for visibilitychange; defaults to globalThis. */
  doc?: ClockTarget;
  /** Clock source, injectable for tests. */
  nowMs?: () => number;
}

/** Milliseconds until the next multiple of `intervalMs` after `nowMs`. */
export function msUntilNextTick(nowMs: number, intervalMs: number): number {
  const rem = nowMs % intervalMs;
  return rem === 0 ? intervalMs : intervalMs - rem;
}

/**
 * Start ticking; returns a stop function. The first tick fires at the
 * next boundary (not immediately — the caller already has a fresh
 * `now` from its initial render), then every `intervalMs`.
 */
export function startClock(opts: ClockOptions): () => void {
  const win = opts.win ?? (globalThis as unknown as ClockTarget);
  const doc = opts.doc ?? (globalThis as unknown as ClockTarget);
  const nowMs = opts.nowMs ?? (() => Date.now());
  let stopped = false;
  let timer: ReturnType<typeof setTimeout> | null = null;

  const tick = () => {
    if (stopped) return;
    opts.onTick(new Date(nowMs()));
  };
  // setTimeout re-armed each tick instead of setInterval: a throttled
  // background tab that fires late realigns to the boundary on the
  // next arm instead of drifting for the rest of the session.
  const arm = () => {
    if (stopped) return;
    timer = setTimeout(() => {
      tick();
      arm();
    }, msUntilNextTick(nowMs(), opts.intervalMs));
  };
  const onWake = () => {
    tick();
    if (timer !== null) clearTimeout(timer);
    arm();
  };

  arm();
  win.addEventListener('focus', onWake);
  win.addEventListener('pageshow', onWake);
  doc.addEventListener('visibilitychange', onWake);

  return () => {
    stopped = true;
    if (timer !== null) clearTimeout(timer);
    win.removeEventListener('focus', onWake);
    win.removeEventListener('pageshow', onWake);
    doc.removeEventListener('visibilitychange', onWake);
  };
}
