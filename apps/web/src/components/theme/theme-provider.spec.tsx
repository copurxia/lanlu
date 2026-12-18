import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { cleanup, render } from '@solidjs/testing-library';
import { flush } from 'solid-js';
import { ThemeProvider, useTheme } from './theme-provider';

function Probe() {
  const ctx = useTheme();
  return (
    <div>
      <span data-testid="theme">{ctx.theme}</span>
      <span data-testid="resolved">{ctx.resolvedTheme}</span>
    </div>
  );
}

describe('ThemeProvider', () => {
  let systemDark = true;
  let systemListeners: Set<(event: MediaQueryListEvent) => void>;
  let mediaQueryList: {
    matches: boolean;
    media: string;
    onchange: null;
    addEventListener: (type: string, listener: (event: MediaQueryListEvent) => void) => void;
    removeEventListener: (type: string, listener: (event: MediaQueryListEvent) => void) => void;
    addListener: () => void;
    removeListener: () => void;
    dispatchEvent: () => boolean;
  };

  const setSystemDark = (dark: boolean) => {
    systemDark = dark;
    mediaQueryList.matches = dark;
    systemListeners.forEach((listener) => {
      listener({ matches: dark, media: mediaQueryList.media } as MediaQueryListEvent);
    });
  };

  beforeEach(() => {
    localStorage.clear();
    document.documentElement.className = '';
    document.documentElement.style.colorScheme = '';
    systemDark = true;
    systemListeners = new Set();
    mediaQueryList = {
      matches: true,
      media: '(prefers-color-scheme: dark)',
      onchange: null,
      addEventListener: (_type, listener) => {
        systemListeners.add(listener);
      },
      removeEventListener: (_type, listener) => {
        systemListeners.delete(listener);
      },
      addListener: () => {},
      removeListener: () => {},
      dispatchEvent: () => true,
    };
    Object.defineProperty(window, 'matchMedia', {
      configurable: true,
      writable: true,
      value: vi.fn(() => mediaQueryList),
    });
  });

  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
  });

  it('defaults to system theme and applies the system appearance', () => {
    const view = render(() => (
      <ThemeProvider>
        <Probe />
      </ThemeProvider>
    ));

    expect(view.getByTestId('theme').textContent).toBe('system');
    expect(view.getByTestId('resolved').textContent).toBe('dark');
    expect(document.documentElement.classList.contains('dark')).toBe(true);
    expect(document.documentElement.style.colorScheme).toBe('light dark');
  });

  it('reacts to system color-scheme changes while following system', () => {
    const view = render(() => (
      <ThemeProvider>
        <Probe />
      </ThemeProvider>
    ));

    setSystemDark(false);
    flush();

    expect(systemDark).toBe(false);
    expect(view.getByTestId('resolved').textContent).toBe('light');
    expect(document.documentElement.classList.contains('light')).toBe(true);
    expect(document.documentElement.classList.contains('dark')).toBe(false);
  });

  it('honors an explicit saved theme over the system preference', () => {
    localStorage.setItem('lanlu-ui-theme', 'light');
    const view = render(() => (
      <ThemeProvider defaultTheme="system">
        <Probe />
      </ThemeProvider>
    ));

    expect(view.getByTestId('theme').textContent).toBe('light');
    expect(view.getByTestId('resolved').textContent).toBe('light');
    expect(document.documentElement.classList.contains('light')).toBe(true);
  });
});
