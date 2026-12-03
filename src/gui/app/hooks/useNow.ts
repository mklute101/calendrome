import { useEffect, useState } from 'react';
import { startClock } from '../lib/clock';

/**
 * The current wall-clock time as state, re-rendered on a minute
 * boundary and on window wake (#199). Independent of data polling:
 * the now-line, the "today" column and the overdue cues derive from
 * this, so a quiet stretch with no DB writes still keeps the view
 * honest about what time it is.
 */
export function useNow(intervalMs = 60_000): Date {
  const [now, setNow] = useState(() => new Date());
  useEffect(
    () => startClock({ intervalMs, onTick: setNow, win: window, doc: document }),
    [intervalMs],
  );
  return now;
}
