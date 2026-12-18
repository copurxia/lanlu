import { Show, createTrackedEffect } from 'solid-js';
import { Card, CardContent } from '@/components/ui/card';
import { RefreshCw } from '@lucide/solid';
import { useAuth } from '@/contexts/AuthContext';
import { useLanguage } from '@/contexts/LanguageContext';

interface SettingsPageWrapperProps {
  title: string;
  description?: string;
  icon?: any;
  loading?: boolean;
  requireAuth?: boolean;
  requireAdmin?: boolean;
  children: any;
  actions?: any;
  empty?: boolean;
  emptyTitle?: string;
  emptyDescription?: string;
  emptyIcon?: any;
}

export function SettingsPageWrapper(props: SettingsPageWrapperProps) {
  const { t } = useLanguage();
  const auth = useAuth();

  createTrackedEffect(() => {
    if (!props.requireAdmin || !auth.isAuthenticated) {
      return;
    }
    if (auth.userStatus === 'loading' || auth.userStatus === 'error') {
      void auth.ensureMe().catch(() => {});
    }
  });

  const Header = (headerProps: { showActions?: boolean }) => (
    <div class="flex items-center justify-between">
      <div class="space-y-1">
        <h2 class="text-xl font-semibold flex items-center gap-2">
          {props.icon}
          {props.title}
        </h2>
        <Show when={props.description}>
          <p class="text-sm text-muted-foreground">{props.description}</p>
        </Show>
      </div>
      <Show when={headerProps.showActions}>{props.actions}</Show>
    </div>
  );

  return (
    <Show
      when={!props.requireAuth || auth.isAuthenticated}
      fallback={
        <div class="space-y-6">
          <div class="space-y-1">
            <h2 class="text-xl font-semibold flex items-center gap-2">
              {props.icon}
              {props.title}
            </h2>
            <Show when={props.description}>
              <p class="text-sm text-muted-foreground">{t('auth.loginToManageTokens')}</p>
            </Show>
          </div>
          <Card>
            <CardContent class="pt-6 space-y-4">
              <div class="text-center text-muted-foreground">
                {t('common.unauthorized')}
              </div>
            </CardContent>
          </Card>
        </div>
      }
    >
      <Show
        when={!(props.requireAdmin && auth.userStatus === 'loading')}
        fallback={
          <div class="space-y-6">
            <div class="space-y-1">
              <h2 class="text-xl font-semibold flex items-center gap-2">
                {props.icon}
                {props.title}
              </h2>
              <Show when={props.description}>
                <p class="text-sm text-muted-foreground">{props.description}</p>
              </Show>
            </div>
            <Card>
              <CardContent class="pt-6">
                <div class="flex items-center justify-center h-64">
                  <RefreshCw class="w-8 h-8 animate-spin text-muted-foreground" />
                </div>
              </CardContent>
            </Card>
          </div>
        }
      >
        <Show
          when={!(props.requireAdmin && !auth.user?.isAdmin)}
          fallback={
            <div class="space-y-6">
              <div class="space-y-1">
                <h2 class="text-xl font-semibold flex items-center gap-2">
                  {props.icon}
                  {props.title}
                </h2>
                <Show when={props.description}>
                  <p class="text-sm text-muted-foreground">{props.description}</p>
                </Show>
              </div>
              <Card>
                <CardContent class="pt-6">
                  <div class="text-center text-muted-foreground">
                    {t('common.accessDenied')}
                  </div>
                </CardContent>
              </Card>
            </div>
          }
        >
          <Show
            when={!props.loading}
            fallback={
              <div class="space-y-6">
                <Header showActions />
                <Card>
                  <CardContent class="pt-6">
                    <div class="flex items-center justify-center h-64">
                      <RefreshCw class="w-8 h-8 animate-spin text-muted-foreground" />
                    </div>
                  </CardContent>
                </Card>
              </div>
            }
          >
            <Show
              when={!props.empty}
              fallback={
                <div class="space-y-6">
                  <Header showActions />
                  <Card>
                    <CardContent class="pt-6">
                      <div class="text-center py-12">
                        {props.emptyIcon}
                        <Show when={props.emptyTitle}>
                          <p class="mt-4 text-muted-foreground">{props.emptyTitle}</p>
                        </Show>
                        <Show when={props.emptyDescription}>
                          <p class="text-sm text-muted-foreground mt-2">{props.emptyDescription}</p>
                        </Show>
                      </div>
                    </CardContent>
                  </Card>
                </div>
              }
            >
              <div class="space-y-6">
                <Header showActions />
                {props.children}
              </div>
            </Show>
          </Show>
        </Show>
      </Show>
    </Show>
  );
}
