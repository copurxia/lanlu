import {
  createContext,
  createMemo,
  createSignal,
  createTrackedEffect,
  onSettled,
  useContext,
  type ParentComponent,
} from 'solid-js';
import {
  normalizeStoredTheme,
  resolveTheme,
  THEME_STORAGE_KEY,
  type ResolvedTheme,
  type Theme,
} from './theme-utils';

type ThemeProviderProps = {
  children?: any;
  defaultTheme?: Theme;
  storageKey?: string;
};

type ThemeProviderState = {
  theme: Theme;
  resolvedTheme: ResolvedTheme;
  systemTheme: ResolvedTheme;
  setTheme: (theme: Theme) => void;
};

function getSystemTheme(): ResolvedTheme {
  if (typeof window === 'undefined' || typeof window.matchMedia !== 'function') {
    return 'light';
  }
  return window.matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light';
}

function applyTheme(theme: Theme, resolved: ResolvedTheme) {
  if (typeof window === 'undefined') return;
  const root = window.document.documentElement;
  root.classList.remove('light', 'dark');
  root.classList.add(resolved);
  root.style.colorScheme = theme === 'system' ? 'light dark' : resolved;
}

const initialState: ThemeProviderState = {
  theme: 'system',
  resolvedTheme: 'light',
  systemTheme: 'light',
  setTheme: () => null,
};

const ThemeProviderContext = createContext<ThemeProviderState>(initialState);

export const ThemeProvider: ParentComponent<ThemeProviderProps> = (props) => {
  const defaultTheme = () => props.defaultTheme ?? 'system';
  const storageKey = () => props.storageKey ?? THEME_STORAGE_KEY;
  const initialTheme = (): Theme => {
    if (typeof window === 'undefined') return defaultTheme();
    let savedTheme: string | null = null;
    try {
      savedTheme = localStorage.getItem(storageKey());
    } catch {
      savedTheme = null;
    }
    return normalizeStoredTheme(savedTheme) ?? defaultTheme();
  };
  const [theme, setThemeState] = createSignal<Theme>(() => initialTheme());
  const [systemTheme, setSystemTheme] = createSignal<ResolvedTheme>(() => getSystemTheme());
  const resolvedTheme = createMemo<ResolvedTheme>(() => resolveTheme(theme(), systemTheme()));

  createTrackedEffect(() => {
    applyTheme(theme(), resolvedTheme());
  });

  onSettled(() => {
    if (typeof window === 'undefined' || typeof window.matchMedia !== 'function') return;
    const media = window.matchMedia('(prefers-color-scheme: dark)');
    const updateSystemTheme = (matches: boolean) => {
      setSystemTheme(matches ? 'dark' : 'light');
    };
    updateSystemTheme(media.matches);
    const handleChange = (event: MediaQueryListEvent) => {
      updateSystemTheme(event.matches);
    };
    media.addEventListener('change', handleChange);
    return () => media.removeEventListener('change', handleChange);
  });

  onSettled(() => {
    if (typeof window === 'undefined') return;
    const handleStorage = (event: StorageEvent) => {
      if (event.key !== storageKey()) return;
      setThemeState(normalizeStoredTheme(event.newValue) ?? defaultTheme());
    };
    window.addEventListener('storage', handleStorage);
    return () => window.removeEventListener('storage', handleStorage);
  });

  const value: ThemeProviderState = {
    get theme() {
      return theme();
    },
    get resolvedTheme() {
      return resolvedTheme();
    },
    get systemTheme() {
      return systemTheme();
    },
    setTheme: (next: Theme) => {
      if (typeof window !== 'undefined') {
        try {
          localStorage.setItem(storageKey(), next);
        } catch {
          // Ignore storage failures (for example private browsing quota).
        }
      }
      setThemeState(next);
    },
  };

  return <ThemeProviderContext value={value}>{props.children}</ThemeProviderContext>;
};

export const useTheme = () => {
  const context = useContext(ThemeProviderContext);
  if (context === undefined) throw new Error('useTheme must be used within a ThemeProvider');
  return context;
};
