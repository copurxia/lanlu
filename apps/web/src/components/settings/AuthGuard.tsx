import { Show } from 'solid-js';
import { Dynamic } from '@solidjs/web';
import { Card, CardContent } from '@/components/ui/card';

interface AuthGuardProps {
  isAuthenticated: boolean;
  isAdmin?: boolean;
  requireAdmin?: boolean;
  title: string;
  description?: string;
  icon: any;
  t: (key: string) => string;
  children: any;
}

export function AuthGuard(props: AuthGuardProps) {
  const Header = () => (
    <div class="space-y-1">
      <h2 class="text-xl font-semibold flex items-center gap-2">
        <Dynamic component={props.icon} class="w-5 h-5" />
        {props.title}
      </h2>
      <p class="text-sm text-muted-foreground">
        {props.t('auth.loginToManageTokens')}
      </p>
    </div>
  );

  const DeniedHeader = () => (
    <div class="space-y-1">
      <h2 class="text-xl font-semibold flex items-center gap-2">
        <Dynamic component={props.icon} class="w-5 h-5" />
        {props.title}
      </h2>
      <p class="text-sm text-muted-foreground">{props.t('common.accessDenied')}</p>
    </div>
  );

  return (
    <Show
      when={props.isAuthenticated}
      fallback={
        <div class="space-y-6">
          <div class="flex items-center justify-between">
            <Header />
          </div>
          <Card>
            <CardContent class="pt-6 space-y-4" />
          </Card>
        </div>
      }
    >
      <Show
        when={!props.requireAdmin || props.isAdmin}
        fallback={
          <div class="space-y-6">
            <div class="flex items-center justify-between">
              <DeniedHeader />
            </div>
            <Card>
              <CardContent class="pt-6 space-y-4" />
            </Card>
          </div>
        }
      >
        {props.children}
      </Show>
    </Show>
  );
}
