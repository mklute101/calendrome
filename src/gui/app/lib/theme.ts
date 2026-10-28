/**
 * Theme preference: `auto` follows the OS (`prefers-color-scheme`),
 * `light` / `dark` pin it via `data-theme` on <html>. The CSS tokens in
 * styles.css are defined for light, redefined under the dark media
 * query guarded by `:root:not([data-theme="light"])`, and again under
 * `:root[data-theme="dark"]`, so this module only has to set or clear
 * one attribute. Window-free helpers are unit-tested; `applyTheme`
 * touches the document.
 */

export type ThemePref = 'auto' | 'light' | 'dark';

export const THEME_KEY = 'calendrome-theme';
export const THEME_ORDER: ThemePref[] = ['auto', 'light', 'dark'];

export function isThemePref(v: unknown): v is ThemePref {
  return v === 'auto' || v === 'light' || v === 'dark';
}

/** The next preference when the toggle is clicked: auto -> light -> dark -> auto. */
export function nextTheme(current: ThemePref): ThemePref {
  return THEME_ORDER[(THEME_ORDER.indexOf(current) + 1) % THEME_ORDER.length];
}

export const THEME_LABEL: Record<ThemePref, string> = {
  auto: 'Auto',
  light: 'Light',
  dark: 'Dark',
};

/** The `data-theme` value for a preference: null means "remove the attribute". */
export function themeAttribute(pref: ThemePref): string | null {
  return pref === 'auto' ? null : pref;
}

/** `root` is structurally `document.documentElement`; no DOM lib needed server-side. */
export function applyTheme(
  pref: ThemePref,
  root: { dataset: Record<string, string | undefined> },
): void {
  const attr = themeAttribute(pref);
  if (attr === null) delete root.dataset.theme;
  else root.dataset.theme = attr;
}
