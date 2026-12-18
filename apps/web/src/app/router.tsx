import { lazy, type Component } from 'solid-js';
import { createRouter } from '@solidjs/router';
import { loadChunkWithRecovery } from '@/lib/utils/chunk-load-recovery';
import HeaderLayout from '@/app/(header)/layout';
import SettingsLayout from '@/app/(header)/settings/layout';
import SettingsStatsLayout from '@/app/(header)/settings/stats/layout';
import LoginLayout from '@/app/login/layout';

function lazyPage<T extends Component<any>>(loader: () => Promise<{ default: T }>) {
  return lazy(() => loadChunkWithRecovery(loader));
}

const HomePage = lazyPage(() => import('@/app/(header)/page'));
const ArchivePage = lazyPage(() => import('@/app/(header)/archive/page'));
const LibraryPage = lazyPage(() => import('@/app/(header)/library/page'));
const TankoubonPage = lazyPage(() => import('@/app/(header)/tankoubon/page'));
const SourcePage = lazyPage(() => import('@/app/(header)/source/page'));
const SettingsPage = lazyPage(() => import('@/app/(header)/settings/page'));
const AuthSettingsPage = lazyPage(() => import('@/app/(header)/settings/auth/page'));
const CategoriesSettingsPage = lazyPage(() => import('@/app/(header)/settings/categories/page'));
const SettingsCronPage = lazyPage(() => import('@/app/(header)/settings/cron/page'));
const SettingsPluginsPage = lazyPage(() => import('@/app/(header)/settings/plugins/page'));
const ServerInfoRedirectPage = lazyPage(() => import('@/app/(header)/settings/server-info/page'));
const SmartFiltersPage = lazyPage(() => import('@/app/(header)/settings/smart-filters/page'));
const ServerInfoSettingsPage = lazyPage(() => import('@/app/(header)/settings/stats/page'));
const SystemSettingsPage = lazyPage(() => import('@/app/(header)/settings/system/page'));
const TagsSettingsPage = lazyPage(() => import('@/app/(header)/settings/tags/page'));
const SettingsTasksPage = lazyPage(() => import('@/app/(header)/settings/tasks/page'));
const UsersSettingsPage = lazyPage(() => import('@/app/(header)/settings/users/page'));
const LoginPage = lazyPage(() => import('@/app/login/page'));
const ReaderPage = lazyPage(() => import('@/app/reader/page'));

function NotFoundPage() {
  return (
    <div class="flex min-h-dvh flex-col items-center justify-center gap-4 p-8">
      <h1 class="text-4xl font-bold">404</h1>
      <p class="text-muted-foreground">Page not found</p>
      <a href="/" class="text-primary underline">返回首页</a>
    </div>
  );
}

export const Router = createRouter({
  routes: [
    {
      path: '/',
      component: HeaderLayout,
      children: [
        { path: '/', component: HomePage },
        { path: '/archive', component: ArchivePage },
        { path: '/library', component: LibraryPage },
        { path: '/tankoubon', component: TankoubonPage },
        { path: '/source', component: SourcePage },
        {
          path: '/settings',
          component: SettingsLayout,
          children: [
            { path: '/', component: SettingsPage },
            { path: '/auth', component: AuthSettingsPage },
            { path: '/categories', component: CategoriesSettingsPage },
            { path: '/cron', component: SettingsCronPage },
            { path: '/plugins', component: SettingsPluginsPage },
            { path: '/server-info', component: ServerInfoRedirectPage },
            { path: '/smart-filters', component: SmartFiltersPage },
            {
              path: '/stats',
              component: SettingsStatsLayout,
              children: [{ path: '/', component: ServerInfoSettingsPage }],
            },
            { path: '/system', component: SystemSettingsPage },
            { path: '/tags', component: TagsSettingsPage },
            { path: '/tasks', component: SettingsTasksPage },
            { path: '/users', component: UsersSettingsPage },
          ],
        },
      ],
    },
    {
      path: '/login',
      component: LoginLayout,
      children: [{ path: '/', component: LoginPage }],
    },
    { path: '/reader', component: ReaderPage },
    { path: '*404', component: NotFoundPage },
  ],
});

export default Router;
