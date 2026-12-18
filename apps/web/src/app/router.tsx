import { createRouter } from '@solidjs/router';
import HeaderLayout from '@/app/(header)/layout';
import HomePage from '@/app/(header)/page';
import ArchivePage from '@/app/(header)/archive/page';
import LibraryPage from '@/app/(header)/library/page';
import TankoubonPage from '@/app/(header)/tankoubon/page';
import SourcePage from '@/app/(header)/source/page';
import SettingsLayout from '@/app/(header)/settings/layout';
import SettingsPage from '@/app/(header)/settings/page';
import AuthSettingsPage from '@/app/(header)/settings/auth/page';
import CategoriesSettingsPage from '@/app/(header)/settings/categories/page';
import SettingsCronPage from '@/app/(header)/settings/cron/page';
import SettingsPluginsPage from '@/app/(header)/settings/plugins/page';
import ServerInfoRedirectPage from '@/app/(header)/settings/server-info/page';
import SmartFiltersPage from '@/app/(header)/settings/smart-filters/page';
import SettingsStatsLayout from '@/app/(header)/settings/stats/layout';
import ServerInfoSettingsPage from '@/app/(header)/settings/stats/page';
import SystemSettingsPage from '@/app/(header)/settings/system/page';
import TagsSettingsPage from '@/app/(header)/settings/tags/page';
import SettingsTasksPage from '@/app/(header)/settings/tasks/page';
import UsersSettingsPage from '@/app/(header)/settings/users/page';
import LoginLayout from '@/app/login/layout';
import LoginPage from '@/app/login/page';
import ReaderPage from '@/app/reader/page';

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
