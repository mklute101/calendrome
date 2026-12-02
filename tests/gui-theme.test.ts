import { describe, it, expect } from 'vitest';
import { applyTheme, isThemePref, nextTheme, themeAttribute } from '../src/gui/app/lib/theme';

describe('theme preference', () => {
  it('cycles auto -> light -> dark -> auto', () => {
    expect(nextTheme('auto')).toBe('light');
    expect(nextTheme('light')).toBe('dark');
    expect(nextTheme('dark')).toBe('auto');
  });

  it('auto clears data-theme; light and dark set it', () => {
    expect(themeAttribute('auto')).toBeNull();
    expect(themeAttribute('dark')).toBe('dark');
    const root = { dataset: {} as Record<string, string | undefined> };
    applyTheme('dark', root);
    expect(root.dataset.theme).toBe('dark');
    applyTheme('auto', root);
    expect(root.dataset.theme).toBeUndefined();
  });

  it('rejects junk from storage', () => {
    expect(isThemePref('dark')).toBe(true);
    expect(isThemePref('neon')).toBe(false);
    expect(isThemePref(null)).toBe(false);
  });
});
