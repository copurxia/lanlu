import { describe, expect, it } from 'vitest';
import { getNextTheme, normalizeStoredTheme, resolveTheme, type ResolvedTheme, type Theme } from './theme-utils';

describe('normalizeStoredTheme', () => {
  it('accepts valid theme values only', () => {
    expect(normalizeStoredTheme('light')).toBe('light');
    expect(normalizeStoredTheme('dark')).toBe('dark');
    expect(normalizeStoredTheme('system')).toBe('system');
    expect(normalizeStoredTheme('auto')).toBeNull();
    expect(normalizeStoredTheme(null)).toBeNull();
    expect(normalizeStoredTheme(undefined)).toBeNull();
  });
});

describe('resolveTheme', () => {
  it('follows system theme only in system mode', () => {
    expect(resolveTheme('system', 'dark')).toBe('dark');
    expect(resolveTheme('system', 'light')).toBe('light');
    expect(resolveTheme('dark', 'light')).toBe('dark');
    expect(resolveTheme('light', 'dark')).toBe('light');
  });
});

describe('getNextTheme', () => {
  const cases: Array<[Theme, ResolvedTheme]> = [
    ['system', 'light'],
    ['system', 'dark'],
    ['light', 'light'],
    ['light', 'dark'],
    ['dark', 'light'],
    ['dark', 'dark'],
  ];

  it('always flips the visible appearance', () => {
    for (const [theme, systemTheme] of cases) {
      const next = getNextTheme(theme, systemTheme);
      expect(resolveTheme(next, systemTheme)).not.toBe(resolveTheme(theme, systemTheme));
    }
  });

  it('toggles between follow-system and explicit override', () => {
    expect(getNextTheme('system', 'light')).toBe('dark');
    expect(getNextTheme('system', 'dark')).toBe('light');
    expect(getNextTheme('dark', 'light')).toBe('system');
    expect(getNextTheme('light', 'dark')).toBe('system');
    expect(getNextTheme('dark', 'dark')).toBe('light');
    expect(getNextTheme('light', 'light')).toBe('dark');
  });
});
