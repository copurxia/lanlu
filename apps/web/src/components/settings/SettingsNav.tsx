import { createMemo, createTrackedEffect, For } from 'solid-js';
import { Dynamic } from '@solidjs/web';
import { useLocation } from '@solidjs/router';
import { LayoutGrid, Package, ListTodo, KeyRound, Users, Tag, Filter, Server, Clock, FolderOpen, BarChart3 } from '@lucide/solid';
import { useLanguage } from '@/contexts/LanguageContext';
import { useAuth } from '@/contexts/AuthContext';
import { cn } from '@/lib/utils/utils';

type SettingsSection = {
  id: string;
  href: string;
  icon: any;
  titleKey: string;
  descriptionKey?: string;
  requiresAdmin?: boolean;
};

const baseSections: SettingsSection[] = [
  { id: 'overview', href: '/settings', icon: LayoutGrid, titleKey: 'settings.overview' },
  { id: 'auth', href: '/settings/auth', icon: KeyRound, titleKey: 'settings.auth' },
  { id: 'categories', href: '/settings/categories', icon: FolderOpen, titleKey: 'settings.categories', requiresAdmin: true },
  { id: 'tags', href: '/settings/tags', icon: Tag, titleKey: 'settings.tags', requiresAdmin: true },
  { id: 'smart-filters', href: '/settings/smart-filters', icon: Filter, titleKey: 'settings.smartFilters', requiresAdmin: true },
  { id: 'users', href: '/settings/users', icon: Users, titleKey: 'settings.users', requiresAdmin: true },
  { id: 'system', href: '/settings/system', icon: Server, titleKey: 'settings.system.title', requiresAdmin: true },
  { id: 'tasks', href: '/settings/tasks', icon: ListTodo, titleKey: 'settings.tasks', requiresAdmin: true },
  { id: 'cron', href: '/settings/cron', icon: Clock, titleKey: 'settings.cron', requiresAdmin: true },
  { id: 'plugins', href: '/settings/plugins', icon: Package, titleKey: 'settings.plugins', requiresAdmin: true },
  { id: 'stats', href: '/settings/stats', icon: BarChart3, titleKey: 'settings.stats', requiresAdmin: true },
];

interface SettingsNavProps {
  onNavigate?: () => void;
}

export function SettingsNav(props: SettingsNavProps) {
  const location = useLocation();
  const { t } = useLanguage();
  const auth = useAuth();

  createTrackedEffect(() => {
    if (!auth.isAuthenticated) {
      return;
    }
    if (auth.userStatus === 'loading' || auth.userStatus === 'error') {
      void auth.ensureMe().catch(() => {});
    }
  });

  const isAdmin = () => auth.isAuthenticated && auth.user?.isAdmin === true;

  const sections = createMemo(() =>
    baseSections.filter((section) => {
      if (section.requiresAdmin && !isAdmin()) {
        return false;
      }
      return true;
    })
  );

  const isActive = (href: string) => {
    const current = location.pathname ?? '';
    return href === '/settings'
      ? current === '/settings'
      : current === href || current.startsWith(href + '/');
  };

  return (
    <nav class="flex flex-col gap-1">
      <For each={sections()}>
        {(item) => (
          <a
            href={item.href}
            onClick={props.onNavigate}
            class={cn(
              'flex items-center gap-2 px-3 py-2 rounded-md text-sm font-medium transition-colors',
              isActive(item.href)
                ? 'bg-primary text-primary-foreground'
                : 'text-muted-foreground hover:text-foreground hover:bg-muted'
            )}
          >
            <Dynamic component={item.icon} class="h-4 w-4" />
            <span>{t(item.titleKey)}</span>
          </a>
        )}
      </For>
    </nav>
  );
}
