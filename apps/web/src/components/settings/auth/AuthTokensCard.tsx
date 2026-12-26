import { createSignal, For, onSettled } from 'solid-js';
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from '@/components/ui/card';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { Badge } from '@/components/ui/badge';
import { useAuth } from '@/contexts/AuthContext';
import { useLanguage } from '@/contexts/LanguageContext';
import { AuthService } from '@/lib/services/auth-service';
import type { AuthToken } from '@/types/auth';
import { useConfirmContext } from '@/contexts/ConfirmProvider';
import { getAuthErrorMessage, type AuthSectionContext } from './auth-section-utils';

export function AuthTokensCard(props: AuthSectionContext) {
  const { t } = useLanguage();
  const auth = useAuth();
  const { confirm } = useConfirmContext();

  const [loading, setLoading] = createSignal(false);
  const [tokens, setTokens] = createSignal<AuthToken[]>([]);
  const [tokensLoading, setTokensLoading] = createSignal(false);
  const [newTokenName, setNewTokenName] = createSignal('');
  const [newTokenValue, setNewTokenValue] = createSignal<string | null>(null);

  const loadTokens = async () => {
    if (!auth.isAuthenticated) return;
    setTokensLoading(true);
    try {
      const resp = await AuthService.listTokens();
      setTokens(resp.data.tokens || []);
    } catch (e) {
      props.setError(getAuthErrorMessage(e, 'Failed to load tokens'));
    } finally {
      setTokensLoading(false);
    }
  };

  onSettled(() => {
    void loadTokens();
  });

  const createToken = async () => {
    if (!newTokenName().trim()) return;
    setLoading(true);
    props.setError(null);
    setNewTokenValue(null);
    try {
      const resp = await AuthService.createToken(newTokenName().trim());
      setNewTokenValue(resp.data.token.token || null);
      setNewTokenName('');
      await loadTokens();
    } catch (e) {
      props.setError(getAuthErrorMessage(e, 'Failed to create token'));
    } finally {
      setLoading(false);
    }
  };

  const revokeToken = async (id: number) => {
    const confirmed = await confirm({
      title: t('auth.confirmRevokeTokenTitle'),
      description: t('auth.confirmRevokeTokenDescription'),
      confirmText: t('auth.revokeToken'),
      cancelText: t('common.cancel'),
      variant: 'destructive',
    });
    if (!confirmed) return;

    setLoading(true);
    props.setError(null);
    try {
      await AuthService.revokeToken(id);
      await loadTokens();
    } catch (e) {
      props.setError(getAuthErrorMessage(e, 'Failed to revoke token'));
    } finally {
      setLoading(false);
    }
  };

  return (
    <>
      {newTokenValue() ? (
        <Card class="border-dashed">
          <CardHeader class="pb-2">
            <CardTitle class="text-base">{t('auth.newToken')}</CardTitle>
            <CardDescription>{t('auth.newTokenHint')}</CardDescription>
          </CardHeader>
          <CardContent class="space-y-2">
            <Input readOnly value={newTokenValue()} aria-label={t('auth.newToken')} />
          </CardContent>
        </Card>
      ) : null}

      <Card>
        <CardHeader>
          <CardTitle>{t('auth.tokenManagement')}</CardTitle>
          <CardDescription>{t('auth.tokenManagementDescription')}</CardDescription>
        </CardHeader>
        <CardContent class="space-y-4">
          <div class="grid gap-3 sm:grid-cols-[1fr_auto] sm:items-end">
            <div class="space-y-2">
              <Label for="newTokenName">{t('auth.tokenName')}</Label>
              <Input
                id="newTokenName"
                value={newTokenName()}
                onChange={(e: any) => setNewTokenName(e.target.value)}
                placeholder={t('auth.tokenNamePlaceholder')}
                disabled={loading()}
              />
            </div>
            <Button onClick={createToken} disabled={loading() || !newTokenName().trim()}>
              {t('auth.createToken')}
            </Button>
          </div>

          <div class="space-y-2">
            <div class="flex items-center justify-between">
              <p class="text-sm text-muted-foreground">{t('auth.tokens')}</p>
              <Button variant="ghost" size="sm" onClick={loadTokens} disabled={tokensLoading()}>
                {t('common.refresh')}
              </Button>
            </div>
            {tokensLoading() ? (
              <p class="text-sm text-muted-foreground">{t('common.loading')}</p>
            ) : tokens().length === 0 ? (
              <p class="text-sm text-muted-foreground">{t('auth.noTokens')}</p>
            ) : (
              <div class="space-y-2">
                <For each={tokens()}>
                  {(tk) => (
                    <div
                      class="flex flex-col gap-2 rounded-md border p-3 sm:flex-row sm:items-center sm:justify-between"
                    >
                      <div class="min-w-0">
                        <div class="flex items-center gap-2">
                          <span class="font-medium">{tk.name || t('auth.unnamedToken')}</span>
                          <Badge variant="outline">{tk.prefix}</Badge>
                        </div>
                      </div>
                      <div class="flex gap-2">
                        <Button variant="destructive" size="sm" onClick={() => revokeToken(tk.id)} disabled={loading()}>
                          {t('common.delete')}
                        </Button>
                      </div>
                    </div>
                  )}
                </For>
              </div>
            )}
          </div>
        </CardContent>
      </Card>
    </>
  );
}
