export type Theme = 'light' | 'dark' | 'system';
export type ResolvedTheme = 'light' | 'dark';

export const THEME_STORAGE_KEY = 'lanlu-ui-theme';

export function normalizeStoredTheme(value: string | null | undefined): Theme | null {
  if (value === 'light' || value === 'dark' || value === 'system') {
    return value;
  }
  return null;
}

export function resolveTheme(theme: Theme, systemTheme: ResolvedTheme): ResolvedTheme {
  return theme === 'system' ? systemTheme : theme;
}

/**
 * Pick the next theme for an icon click while keeping "follow system" reachable.
 * Every transition flips the visible appearance so clicking never looks broken.
 */
export function getNextTheme(theme: Theme, systemTheme: ResolvedTheme): Theme {
  const currentResolved = resolveTheme(theme, systemTheme);
  const opposite: ResolvedTheme = currentResolved === 'dark' ? 'light' : 'dark';
  if (theme === 'system') {
    return opposite;
  }
  // If the opposite appearance equals the system appearance, restore system mode;
  // otherwise use an explicit override so the appearance still changes.
  return systemTheme === opposite ? 'system' : opposite;
}
