import { useCallback, useEffect, useState } from 'react';
import {
  applyTheme,
  isThemePref,
  nextTheme,
  THEME_KEY,
  type ThemePref,
} from '../lib/theme';

function readPref(): ThemePref {
  try {
    const v = localStorage.getItem(THEME_KEY);
    return isThemePref(v) ? v : 'auto';
  } catch {
    return 'auto';
  }
}

/** Theme preference state + a cycle action; applies to <html> on change. */
export function useTheme(): [ThemePref, () => void] {
  const [pref, setPref] = useState<ThemePref>(readPref);
  useEffect(() => {
    applyTheme(pref, document.documentElement);
    try {
      localStorage.setItem(THEME_KEY, pref);
    } catch {
      // private mode / blocked storage: the attribute still applied
    }
  }, [pref]);
  const cycle = useCallback(() => setPref((p) => nextTheme(p)), []);
  return [pref, cycle];
}
