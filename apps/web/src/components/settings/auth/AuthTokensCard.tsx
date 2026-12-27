import { createSignal, For, onSettled, Show } from 'solid-js';
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from '@/components/ui/card';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { Badge } from '@/components/ui/badge';
import { useAuth } from '@/contexts/AuthContext';
import { useLanguage } from '@/contexts/LanguageContext';
import { AuthService } from '@/lib/services/auth-service';
import type { AuthToken, TokenPermission } from '@/types/auth';
import { useConfirmContext } from '@/contexts/ConfirmProvider';
import { getAuthErrorMessage, type AuthSectionContext } from './auth-section-utils';

type PermissionChecklistProps = {
  definitions: TokenPermission[];
  selected: string[];
  disabled?: boolean;
  onToggle: (key: string) => void;
};

function PermissionChecklist(props: PermissionChecklistProps) {
  const languageCtx = useLanguage();
  const labelOf = (perm: TokenPermission) =>
    languageCtx.language === 'en' ? perm.label_en || perm.label : perm.label;
  const descriptionOf = (perm: TokenPermission) =>
    languageCtx.language === 'en' ? perm.description_en || perm.description || '' : perm.description || '';

  return (
    <div class="grid gap-2 sm:grid-cols-2">
      <For each={props.definitions}>
        {(perm) => (
          <label class="flex items-start gap-2 rounded-md border p-2 text-sm leading-tight">
            <input
              type="checkbox"
              class="mt-0.5 h-4 w-4 shrink-0 accent-primary"
              checked={props.selected.includes(perm.key)}
              onChange={() => props.onToggle(perm.key)}
              disabled={props.disabled}
            />
            <span class="min-w-0 space-y-0.5">
              <span class="block font-medium">{labelOf(perm)}</span>
              <span class="block text-xs text-muted-foreground">{descriptionOf(perm)}</span>
            </span>
          </label>
        )}
      </For>
    </div>
  );
}

export function AuthTokensCard(props: AuthSectionContext) {
  const { t } = useLanguage();
  const languageCtx = useLanguage();
  const auth = useAuth();
  const { confirm } = useConfirmContext();

  const [loading, setLoading] = createSignal(false);
  const [tokens, setTokens] = createSignal<AuthToken[]>([]);
  const [tokensLoading, setTokensLoading] = createSignal(false);
  const [newTokenName, setNewTokenName] = createSignal('');
  const [newTokenValue, setNewTokenValue] = createSignal<string | null>(null);
  const [permissionDefs, setPermissionDefs] = createSignal<TokenPermission[]>([]);
  const [newTokenPermissions, setNewTokenPermissions] = createSignal<string[]>([]);
  const [editingTokenId, setEditingTokenId] = createSignal<number | null>(null);
  const [editingPermissions, setEditingPermissions] = createSignal<string[]>([]);
  const [savingPermissions, setSavingPermissions] = createSignal(false);

  const allPermissionKeys = () => permissionDefs().map((p) => p.key);
  const permissionLabelOf = (perm: TokenPermission) =>
    languageCtx.language === 'en' ? perm.label_en || perm.label : perm.label;

  const togglePermission = (keys: string[], key: string) =>
    keys.includes(key) ? keys.filter((k) => k !== key) : [...keys, key];

  const tokenPermissionLabels = (tk: AuthToken): string[] => {
    const keys = tk.permissions ?? allPermissionKeys();
    const defs = permissionDefs();
    return keys.map((key) => {
      const def = defs.find((d) => d.key === key);
      return def ? permissionLabelOf(def) : key;
    });
  };

  const loadPermissionDefs = async () => {
    if (!auth.isAuthenticated) return;
    try {
      const resp = await AuthService.getTokenPermissions();
      const defs = resp.data.permissions || [];
      setPermissionDefs(defs);
      setNewTokenPermissions(defs.map((d) => d.key));
    } catch (e) {
      props.setError(getAuthErrorMessage(e, 'Failed to load token permissions'));
    }
  };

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
    void loadPermissionDefs();
    void loadTokens();
  });

  const createToken = async () => {
    if (!newTokenName().trim()) return;
    setLoading(true);
    props.setError(null);
    setNewTokenValue(null);
    try {
      const permissions = newTokenPermissions();
      const resp = await AuthService.createToken(
        newTokenName().trim(),
        permissions.length === allPermissionKeys().length && permissionDefs().length > 0
          ? undefined
          : permissions
      );
      setNewTokenValue(resp.data.token.token || null);
      setNewTokenName('');
      setNewTokenPermissions(allPermissionKeys());
      await loadTokens();
    } catch (e) {
      props.setError(getAuthErrorMessage(e, 'Failed to create token'));
    } finally {
      setLoading(false);
    }
  };

  const toggleEditingToken = (tk: AuthToken) => {
    if (editingTokenId() === tk.id) {
      setEditingTokenId(null);
      return;
    }
    setEditingTokenId(tk.id);
    setEditingPermissions([...(tk.permissions ?? allPermissionKeys())]);
  };

  const saveTokenPermissions = async (id: number) => {
    setSavingPermissions(true);
    props.setError(null);
    try {
      await AuthService.updateTokenPermissions(id, editingPermissions());
      setEditingTokenId(null);
      await loadTokens();
      props.setSuccess(t('auth.permissionsUpdated'));
    } catch (e) {
      props.setError(getAuthErrorMessage(e, t('auth.permissionsUpdateFailed')));
    } finally {
      setSavingPermissions(false);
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
      if (editingTokenId() === id) {
        setEditingTokenId(null);
      }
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
          <div class="space-y-3">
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
            <div class="space-y-2 rounded-md border p-3">
              <div class="flex flex-wrap items-center justify-between gap-2">
                <p class="text-sm font-medium">{t('auth.tokenPermissions')}</p>
                <div class="flex gap-2">
                  <Button
                    type="button"
                    variant="ghost"
                    size="sm"
                    onClick={() => setNewTokenPermissions(allPermissionKeys())}
                    disabled={loading() || permissionDefs().length === 0}
                  >
                    {t('auth.selectAllPermissions')}
                  </Button>
                  <Button
                    type="button"
                    variant="ghost"
                    size="sm"
                    onClick={() => setNewTokenPermissions([])}
                    disabled={loading() || permissionDefs().length === 0}
                  >
                    {t('auth.clearPermissions')}
                  </Button>
                </div>
              </div>
              <p class="text-xs text-muted-foreground">{t('auth.tokenPermissionsHint')}</p>
              <PermissionChecklist
                definitions={permissionDefs()}
                selected={newTokenPermissions()}
                disabled={loading()}
                onToggle={(key) => setNewTokenPermissions(togglePermission(newTokenPermissions(), key))}
              />
            </div>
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
                    <div class="flex flex-col gap-3 rounded-md border p-3">
                      <div class="flex flex-col gap-2 sm:flex-row sm:items-start sm:justify-between">
                        <div class="min-w-0 space-y-2">
                          <div class="flex flex-wrap items-center gap-2">
                            <span class="font-medium">{tk.name || t('auth.unnamedToken')}</span>
                            <Badge variant="outline">{tk.prefix}</Badge>
                          </div>
                          <div class="flex flex-wrap gap-1">
                            <Show
                              when={tokenPermissionLabels(tk).length > 0}
                              fallback={
                                <span class="text-xs text-muted-foreground">{t('auth.noPermissions')}</span>
                              }
                            >
                              <For each={tokenPermissionLabels(tk)}>
                                {(label) => <Badge variant="secondary">{label}</Badge>}
                              </For>
                            </Show>
                          </div>
                        </div>
                        <div class="flex flex-wrap gap-2">
                          <Button
                            variant="outline"
                            size="sm"
                            onClick={() => toggleEditingToken(tk)}
                            disabled={loading() || savingPermissions()}
                          >
                            {editingTokenId() === tk.id ? t('common.cancel') : t('auth.editPermissions')}
                          </Button>
                          <Button
                            variant="destructive"
                            size="sm"
                            onClick={() => revokeToken(tk.id)}
                            disabled={loading()}
                          >
                            {t('common.delete')}
                          </Button>
                        </div>
                      </div>
                      <Show when={editingTokenId() === tk.id}>
                        <div class="space-y-3 rounded-md border bg-muted/30 p-3">
                          <div class="flex flex-wrap items-center justify-between gap-2">
                            <p class="text-sm font-medium">{t('auth.tokenPermissions')}</p>
                            <div class="flex gap-2">
                              <Button
                                type="button"
                                variant="ghost"
                                size="sm"
                                onClick={() => setEditingPermissions(allPermissionKeys())}
                                disabled={savingPermissions() || permissionDefs().length === 0}
                              >
                                {t('auth.selectAllPermissions')}
                              </Button>
                              <Button
                                type="button"
                                variant="ghost"
                                size="sm"
                                onClick={() => setEditingPermissions([])}
                                disabled={savingPermissions() || permissionDefs().length === 0}
                              >
                                {t('auth.clearPermissions')}
                              </Button>
                            </div>
                          </div>
                          <PermissionChecklist
                            definitions={permissionDefs()}
                            selected={editingPermissions()}
                            disabled={savingPermissions()}
                            onToggle={(key) =>
                              setEditingPermissions(togglePermission(editingPermissions(), key))
                            }
                          />
                          <div class="flex justify-end gap-2">
                            <Button
                              type="button"
                              variant="ghost"
                              size="sm"
                              onClick={() => setEditingTokenId(null)}
                              disabled={savingPermissions()}
                            >
                              {t('common.cancel')}
                            </Button>
                            <Button
                              type="button"
                              size="sm"
                              onClick={() => saveTokenPermissions(tk.id)}
                              disabled={savingPermissions()}
                            >
                              {t('auth.savePermissions')}
                            </Button>
                          </div>
                        </div>
                      </Show>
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
