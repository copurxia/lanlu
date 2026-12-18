import { createSignal, createTrackedEffect, For, onSettled, Show } from 'solid-js';
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from '@/components/ui/card';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { Badge } from '@/components/ui/badge';
import { useAuth } from '@/contexts/AuthContext';
import { useLanguage } from '@/contexts/LanguageContext';
import { WebauthnAuthService } from '@/lib/services/webauthn-auth-service';
import type { PasskeyCredential } from '@/types/auth';
import { useToast } from '@/hooks/use-toast';
import { useConfirmContext } from '@/contexts/ConfirmProvider';
import { formatDate } from '@/lib/utils/utils';
import { getAuthErrorMessage, type AuthSectionContext } from './auth-section-utils';

export function AuthPasskeysCard(props: AuthSectionContext) {
  const { t } = useLanguage();
  const auth = useAuth();
  const { success: toastSuccess, error: toastError } = useToast();
  const { confirm } = useConfirmContext();

  const [loading, setLoading] = createSignal(false);
  const [passkeys, setPasskeys] = createSignal<PasskeyCredential[]>([]);
  const [passkeysLoading, setPasskeysLoading] = createSignal(false);
  const [passkeySupported, setPasskeySupported] = createSignal(false);
  const [registeringPasskey, setRegisteringPasskey] = createSignal(false);
  const [newPasskeyName, setNewPasskeyName] = createSignal('');

  const loadPasskeys = async () => {
    if (!auth.isAuthenticated || !passkeySupported()) return;
    setPasskeysLoading(true);
    try {
      const resp = await WebauthnAuthService.listCredentials();
      setPasskeys(resp.data.credentials || []);
    } catch (e) {
      props.setError(getAuthErrorMessage(e, t('auth.passkeyLoadFailed')));
    } finally {
      setPasskeysLoading(false);
    }
  };

  onSettled(() => {
    setPasskeySupported(WebauthnAuthService.isSupported());
  });

  createTrackedEffect(() => {
    if (!auth.isAuthenticated) return;
    if (!passkeySupported()) return;
    void loadPasskeys();
  });

  const registerPasskey = async () => {
    if (!passkeySupported()) return;
    setRegisteringPasskey(true);
    props.setError(null);
    props.setSuccess(null);
    try {
      if (!(await props.requestStepUp())) {
        return;
      }
      await WebauthnAuthService.registerPasskey(newPasskeyName().trim());
      setNewPasskeyName('');
      await loadPasskeys();
      props.setSuccess(t('auth.passkeyRegistered'));
      toastSuccess(t('auth.passkeyRegistered'));
    } catch (e) {
      const msg = getAuthErrorMessage(e, t('auth.passkeyRegisterFailed'));
      props.setError(msg);
      toastError(msg);
    } finally {
      setRegisteringPasskey(false);
    }
  };

  const revokePasskey = async (id: number) => {
    const confirmed = await confirm({
      title: t('auth.confirmDeletePasskeyTitle'),
      description: t('auth.confirmDeletePasskeyDescription'),
      confirmText: t('common.delete'),
      cancelText: t('common.cancel'),
      variant: 'destructive',
    });
    if (!confirmed) return;

    setLoading(true);
    props.setError(null);
    try {
      if (!(await props.requestStepUp())) {
        return;
      }
      await WebauthnAuthService.revokeCredential(id);
      await loadPasskeys();
      props.setSuccess(t('auth.passkeyDeleted'));
      toastSuccess(t('auth.passkeyDeleted'));
    } catch (e) {
      const msg = getAuthErrorMessage(e, t('auth.passkeyDeleteFailed'));
      props.setError(msg);
      toastError(msg);
    } finally {
      setLoading(false);
    }
  };

  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('auth.passkeyManagement')}</CardTitle>
        <CardDescription>{t('auth.passkeyManagementDescription')}</CardDescription>
      </CardHeader>
      <CardContent class="space-y-4">
        <Show
          when={passkeySupported()}
          fallback={<p class="text-sm text-muted-foreground">{t('auth.passkeyUnavailable')}</p>}
        >
          <div class="grid gap-3 sm:grid-cols-[1fr_auto] sm:items-end">
            <div class="space-y-2">
              <Label for="newPasskeyName">{t('auth.passkeyName')}</Label>
              <Input
                id="newPasskeyName"
                value={newPasskeyName()}
                onChange={(e: any) => setNewPasskeyName(e.target.value)}
                placeholder={t('auth.passkeyNamePlaceholder')}
                disabled={registeringPasskey()}
              />
            </div>
            <Button onClick={registerPasskey} disabled={registeringPasskey()}>
              {registeringPasskey() ? t('auth.passkeyRegistering') : t('auth.passkeyRegister')}
            </Button>
          </div>

          <div class="flex items-center justify-between">
            <p class="text-sm text-muted-foreground">{t('auth.passkeys')}</p>
            <Button variant="ghost" size="sm" onClick={loadPasskeys} disabled={passkeysLoading()}>
              {t('common.refresh')}
            </Button>
          </div>

          {passkeysLoading() ? (
            <p class="text-sm text-muted-foreground">{t('common.loading')}</p>
          ) : passkeys().length === 0 ? (
            <p class="text-sm text-muted-foreground">{t('auth.noPasskeys')}</p>
          ) : (
            <div class="space-y-2">
              <For each={passkeys()}>
                {(passkey) => (
                  <div
                    class="flex flex-col gap-2 rounded-md border p-3 sm:flex-row sm:items-center sm:justify-between"
                  >
                    <div class="min-w-0 space-y-1">
                      <div class="flex items-center gap-2 flex-wrap">
                        <span class="font-medium">{passkey.name || t('auth.unnamedPasskey')}</span>
                        <Badge variant="outline">{passkey.algorithm}</Badge>
                        {passkey.userVerified ? <Badge variant="secondary">{t('auth.passkeyUserVerified')}</Badge> : null}
                      </div>
                      <p class="text-xs text-muted-foreground break-all">
                        {passkey.credentialId}
                      </p>
                      {passkey.lastUsedAt ? (
                        <p class="text-xs text-muted-foreground">
                          {t('auth.lastUsed')}: {formatDate(passkey.lastUsedAt)}
                        </p>
                      ) : null}
                    </div>
                    <Button variant="destructive" size="sm" onClick={() => revokePasskey(passkey.id)} disabled={loading()}>
                      {t('common.delete')}
                    </Button>
                  </div>
                )}
              </For>
            </div>
          )}
        </Show>
      </CardContent>
    </Card>
  );
}
