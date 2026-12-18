import { Moon, Sun } from '@lucide/solid';
import { useTheme } from './theme-provider';

import { Button } from '@/components/ui/button';

export function ThemeToggle() {
  const themeCtx = useTheme();

  return (
    <Button
      variant="ghost"
      size="sm"
      onClick={() => themeCtx.setTheme(themeCtx.theme === 'light' ? 'dark' : 'light')}
      class="flex items-center space-x-2"
    >
      <Sun class="h-[1.2rem] w-[1.2rem] rotate-0 scale-100 transition-all dark:-rotate-90 dark:scale-0" />
      <Moon class="absolute h-[1.2rem] w-[1.2rem] rotate-90 scale-0 transition-all dark:rotate-0 dark:scale-100" />
      <span class="sr-only">切换主题</span>
    </Button>
  );
}

// 简单的主题切换按钮版本（用于移动端菜单）
export function ThemeButton() {
  const themeCtx = useTheme();

  return (
    <Button
      variant="ghost"
      size="icon"
      onClick={() => themeCtx.setTheme(themeCtx.theme === 'light' ? 'dark' : 'light')}
      class="h-9 w-9 rounded-md text-muted-foreground hover:text-foreground hover:bg-muted"
      title={themeCtx.theme === 'light' ? '切换到深色主题' : '切换到浅色主题'}
    >
      <Sun class="h-[1.2rem] w-[1.2rem] rotate-0 scale-100 transition-all dark:-rotate-90 dark:scale-0" />
      <Moon class="absolute h-[1.2rem] w-[1.2rem] rotate-90 scale-0 transition-all dark:rotate-0 dark:scale-100" />
      <span class="sr-only">{themeCtx.theme === 'light' ? '切换到深色主题' : '切换到浅色主题'}</span>
    </Button>
  );
}
