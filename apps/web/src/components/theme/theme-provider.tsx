import { createContext, createSignal, createTrackedEffect, useContext, type ParentComponent } from 'solid-js';

type Theme = 'dark' | 'light' | 'system';

type ThemeProviderProps = {
  children?: any;
  defaultTheme?: Theme;
  storageKey?: string;
};

type ThemeProviderState = {
  theme: Theme;
  setTheme: (theme: Theme) => void;
};

const initialState: ThemeProviderState = {
  theme: 'system',
  setTheme: () => null,
};

const ThemeProviderContext = createContext<ThemeProviderState>(initialState);

function applyTheme(theme: Theme) {
  if (typeof window === 'undefined') return;
  const root = window.document.documentElement;
  root.classList.remove('light', 'dark');
  root.style.colorScheme = 'light dark';
  if (theme === 'system') {
    const systemTheme = window.matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light';
    root.classList.add(systemTheme);
    return;
  }
  root.classList.add(theme);
}

export const ThemeProvider: ParentComponent<ThemeProviderProps> = (props) => {
  const defaultTheme = () => props.defaultTheme ?? 'system';
  const storageKey = () => props.storageKey ?? 'lanlu-ui-theme';
  const initialTheme = (): Theme => {
    const savedTheme = typeof window !== 'undefined' ? (localStorage.getItem(storageKey()) as Theme | null) : null;
    if (savedTheme === 'light' || savedTheme === 'dark' || savedTheme === 'system') {
      return savedTheme;
    }
    return defaultTheme();
  };
  const [theme, setThemeState] = createSignal<Theme>(() => initialTheme());

  createTrackedEffect(() => {
    applyTheme(theme());
  });

  const value: ThemeProviderState = {
    get theme() {
      return theme();
    },
    setTheme: (next: Theme) => {
      if (typeof window !== 'undefined') {
        localStorage.setItem(storageKey(), next);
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
