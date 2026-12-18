import { createSignal, For, onSettled } from 'solid-js';
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from '@/components/ui/card';
import { Button } from '@/components/ui/button';
import { Badge } from '@/components/ui/badge';
import { useAuth } from '@/contexts/AuthContext';
import { useLanguage } from '@/contexts/LanguageContext';
import { AuthService } from '@/lib/services/auth-service';
import type { AuthSession } from '@/types/auth';
import { useToast } from '@/hooks/use-toast';
import { useConfirmContext } from '@/contexts/ConfirmProvider';
import { formatDate } from '@/lib/utils/utils';
import { getAuthErrorMessage, type AuthSectionContext } from './auth-section-utils';

export function AuthSessionsCard(props: AuthSectionContext) {
  const { t } = useLanguage();
  const auth = useAuth();
  const { logout } = auth;
  const { success: toastSuccess, error: toastError } = useToast();
  const { confirm } = useConfirmContext();

  const [loading, setLoading] = createSignal(false);
  const [sessions, setSessions] = createSignal<AuthSession[]>([]);
  const [sessionsLoading, setSessionsLoading] = createSignal(false);

  const loadSessions = async () => {
    if (!auth.isAuthenticated) return;
    setSessionsLoading(true);
    try {
      const resp = await AuthService.listSessions();
      setSessions(resp.data.sessions || []);
    } catch (e) {
      props.setError(getAuthErrorMessage(e, 'Failed to load sessions'));
    } finally {
      setSessionsLoading(false);
    }
  };

  onSettled(() => {
    void loadSessions();
  });

  const revokeSession = async (id: number) => {
    const targetSession = sessions().find((session) => session.id === id) || null;
    const confirmed = await confirm({
      title: targetSession?.current ? t('auth.confirmLogoutCurrentSessionTitle') : t('auth.confirmRevokeSessionTitle'),
      description: targetSession?.current ? t('auth.confirmLogoutCurrentSessionDescription') : t('auth.confirmRevokeSessionDescription'),
      confirmText: targetSession?.current ? t('auth.logout') : t('auth.revokeSession'),
      cancelText: t('common.cancel'),
      variant: 'destructive',
    });
    if (!confirmed) return;

    setLoading(true);
    props.setError(null);
    try {
      await AuthService.revokeSession(id);
      if (targetSession?.current) {
        await logout();
        return;
      }
      await loadSessions();
    } catch (e) {
      props.setError(getAuthErrorMessage(e, 'Failed to revoke session'));
    } finally {
      setLoading(false);
    }
  };

  const revokeOtherSessions = async () => {
    const confirmed = await confirm({
      title: t('auth.confirmRevokeOtherSessionsTitle'),
      description: t('auth.confirmRevokeOtherSessionsDescription'),
      confirmText: t('auth.revokeOtherSessions'),
      cancelText: t('common.cancel'),
      variant: 'destructive',
    });
    if (!confirmed) return;

    setLoading(true);
    props.setError(null);
    try {
      await AuthService.revokeOtherSessions();
      await loadSessions();
      props.setSuccess(t('auth.otherSessionsRevoked'));
      toastSuccess(t('auth.otherSessionsRevoked'));
    } catch (e) {
      const msg = getAuthErrorMessage(e, t('auth.revokeOtherSessionsFailed'));
      props.setError(msg);
      toastError(msg);
    } finally {
      setLoading(false);
    }
  };

  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('auth.sessionManagement')}</CardTitle>
        <CardDescription>{t('auth.sessionManagementDescription')}</CardDescription>
      </CardHeader>
      <CardContent class="space-y-4">
        <div class="flex items-center justify-between">
          <p class="text-sm text-muted-foreground">{t('auth.sessions')}</p>
          <div class="flex items-center gap-2">
            <Button variant="outline" size="sm" onClick={revokeOtherSessions} disabled={loading() || sessionsLoading() || sessions().length <= 1}>
              {t('auth.revokeOtherSessions')}
            </Button>
            <Button variant="ghost" size="sm" onClick={loadSessions} disabled={sessionsLoading()}>
              {t('common.refresh')}
            </Button>
          </div>
        </div>
        {sessionsLoading() ? (
          <p class="text-sm text-muted-foreground">{t('common.loading')}</p>
        ) : sessions().length === 0 ? (
          <p class="text-sm text-muted-foreground">{t('auth.noSessions')}</p>
        ) : (
          <div class="space-y-2">
            <For each={sessions()}>
              {(session) => (
                <div
                  class="flex flex-col gap-2 rounded-md border p-3 sm:flex-row sm:items-center sm:justify-between"
                >
                  <div class="min-w-0 space-y-1">
                    <div class="flex items-center gap-2">
                      <span class="font-medium">{session.name || t('auth.unnamedSession')}</span>
                      <Badge variant="outline">{session.prefix}</Badge>
                      {session.current ? <Badge>{t('auth.currentSession')}</Badge> : null}
                    </div>
                    {session.createdAt && (
                      <p class="text-xs text-muted-foreground">
                        {t('auth.createdAt')}: {formatDate(session.createdAt)}
                      </p>
                    )}
                    {session.lastUsedAt && (
                      <p class="text-xs text-muted-foreground">
                        {t('auth.lastUsed')}: {formatDate(session.lastUsedAt)}
                      </p>
                    )}
                    {session.lastUsedIp ? (
                      <p class="text-xs text-muted-foreground">
                        IP: {session.lastUsedIp}
                      </p>
                    ) : null}
                  </div>
                  <Button variant="destructive" size="sm" onClick={() => revokeSession(session.id)} disabled={loading()}>
                    {session.current ? t('auth.logout') : t('auth.revokeSession')}
                  </Button>
                </div>
              )}
            </For>
          </div>
        )}
      </CardContent>
    </Card>
  );
}
