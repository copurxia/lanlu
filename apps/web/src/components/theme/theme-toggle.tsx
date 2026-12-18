import { Moon, Sun } from '@lucide/solid';
import { useTheme } from './theme-provider';
import { getNextTheme, resolveTheme, type Theme } from './theme-utils';
import { useLanguage } from '@/contexts/LanguageContext';

import { Button } from '@/components/ui/button';
import { cn } from '@/lib/utils/utils';

function useThemeToggleState() {
  const themeCtx = useTheme();
  const { t } = useLanguage();

  const nextTheme = (): Theme => getNextTheme(themeCtx.theme, themeCtx.systemTheme);

  const currentLabel = () => {
    if (themeCtx.theme === 'system') return t('navigation.themeSystem');
    return themeCtx.theme === 'dark' ? t('navigation.themeDark') : t('navigation.themeLight');
  };

  const nextLabel = () => {
    const next = nextTheme();
    if (next === 'system') return t('navigation.themeUseSystem');
    const nextResolved = resolveTheme(next, themeCtx.systemTheme);
    return nextResolved === 'dark' ? t('navigation.themeUseDark') : t('navigation.themeUseLight');
  };

  const description = () => `${currentLabel()} · ${nextLabel()}`;

  return {
    toggle: () => themeCtx.setTheme(nextTheme()),
    currentLabel,
    nextLabel,
    description,
  };
}

export function ThemeToggle() {
  const { toggle, description } = useThemeToggleState();

  return (
    <Button
      variant="ghost"
      size="sm"
      onClick={toggle}
      title={description()}
      aria-label={description()}
      class="relative flex items-center space-x-2"
    >
      <Sun class="h-[1.2rem] w-[1.2rem] rotate-0 scale-100 transition-all dark:-rotate-90 dark:scale-0" />
      <Moon class="absolute h-[1.2rem] w-[1.2rem] rotate-90 scale-0 transition-all dark:rotate-0 dark:scale-100" />
      <span class="sr-only">{description()}</span>
    </Button>
  );
}

// 简单的主题切换按钮版本（用于移动端菜单）
export function ThemeButton(props: { class?: string; tabIndex?: number } = {}) {
  const { toggle, description } = useThemeToggleState();

  return (
    <Button
      variant="ghost"
      size="icon"
      onClick={toggle}
      tabIndex={props.tabIndex}
      class={cn('relative h-9 w-9 rounded-md text-muted-foreground hover:text-foreground hover:bg-muted', props.class)}
      title={description()}
      aria-label={description()}
    >
      <Sun class="h-[1.2rem] w-[1.2rem] rotate-0 scale-100 transition-all dark:-rotate-90 dark:scale-0" />
      <Moon class="absolute h-[1.2rem] w-[1.2rem] rotate-90 scale-0 transition-all dark:rotate-0 dark:scale-100" />
      <span class="sr-only">{description()}</span>
    </Button>
  );
}
