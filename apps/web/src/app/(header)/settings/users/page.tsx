import { createSignal, createTrackedEffect, For, Show } from 'solid-js';
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from '@/components/ui/card';
import { Dialog, DialogBody, DialogContent, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { Badge } from '@/components/ui/badge';
import { Switch } from '@/components/ui/switch';
import { Users } from '@lucide/solid';
import { useAuth } from '@/contexts/AuthContext';
import { useLanguage } from '@/contexts/LanguageContext';
import { apiClient } from '@/lib/api';
import type { ApiEnvelope, AdminUser } from '@/types/auth';
import { useToast } from '@/hooks/use-toast';
import { useConfirmContext } from '@/contexts/ConfirmProvider';
import { useStepUpDialog } from '@/hooks/use-step-up-dialog';
import { extractApiError } from '@/lib/utils/api-utils';
import { formatDate } from '@/lib/utils/utils';

interface CreateUserForm {
  username: string;
  isAdmin: boolean;
}

interface ResetPasswordForm {
  newPassword: string;
  confirmPassword: string;
}

export default function UsersSettingsPage() {
  const { t } = useLanguage();
  const auth = useAuth();
  const { success, error: showError } = useToast();
  const { confirm } = useConfirmContext();
  const { requestStepUp, stepUpDialog } = useStepUpDialog();

  const [loading, setLoading] = createSignal(false);

  // Users list
  const [users, setUsers] = createSignal<AdminUser[]>([]);
  const [usersLoading, setUsersLoading] = createSignal(false);

  // Create user form
  const [createForm, setCreateForm] = createSignal<CreateUserForm>({
    username: '',
    isAdmin: false,
  });

  // Reset password form
  const [resetPasswordUser, setResetPasswordUser] = createSignal<AdminUser | null>(null);
  const [resetPasswordForm, setResetPasswordForm] = createSignal<ResetPasswordForm>({
    newPassword: '',
    confirmPassword: '',
  });

  // Check if current user is admin
  const isAdmin = () => auth.isAuthenticated && (auth.user?.isAdmin === true);

  const getErrorMessage = (error: unknown, fallback: string) => extractApiError(error, fallback);

  const loadUsers = async () => {
    if (!auth.isAuthenticated) return;
    setUsersLoading(true);
    try {
      const resp = await apiClient.get<ApiEnvelope<{ users: AdminUser[] }>>('/api/auth/admin/users');
      setUsers(resp.data.data.users || []);
    } catch (e) {
      showError(getErrorMessage(e, 'Failed to load users'));
    } finally {
      setUsersLoading(false);
    }
  };

  createTrackedEffect(() => {
    const isAuthenticated = auth.isAuthenticated;
    if (isAuthenticated) {
      void loadUsers();
    }
  });

  const handleCreateUser = async () => {
    const form = createForm();
    if (!form.username.trim()) {
      showError(t('auth.usernameRequired'));
      return;
    }

    setLoading(true);

    try {
      const resp = await apiClient.post<ApiEnvelope<{ user: AdminUser; generatedPassword: string }>>('/api/auth/admin/users', {
        username: form.username.trim(),
        isAdmin: form.isAdmin,
      });

      const createdUser = resp.data.data.user;
      const generatedPassword = resp.data.data.generatedPassword;
      success(`${t('auth.userCreatedSuccess')} "${createdUser.username}", ${t('auth.generatedPassword')}: ${generatedPassword}`);
      setCreateForm({
        username: '',
        isAdmin: false,
      });
      await loadUsers();
    } catch (e) {
      showError(getErrorMessage(e, 'Failed to create user'));
    } finally {
      setLoading(false);
    }
  };

  const handleToggleAdmin = async (userId: number, isAdmin: boolean) => {
    setLoading(true);
    try {
      await apiClient.put(`/api/auth/admin/users/${userId}/role`, {
        isAdmin,
      });
      success(t('auth.userRoleUpdated'));
      await loadUsers();
    } catch (e) {
      showError(getErrorMessage(e, 'Failed to update user role'));
    } finally {
      setLoading(false);
    }
  };

  const handleDeleteUser = async (userId: number) => {
    const confirmed = await confirm({
      title: t('auth.confirmDeleteUser'),
      description: t('auth.confirmDeleteUserMessage'),
      confirmText: t('common.delete'),
      cancelText: t('common.cancel'),
      variant: 'destructive',
    });

    if (!confirmed) return;

    setLoading(true);
    try {
      await apiClient.delete(`/api/auth/admin/users/${userId}`);
      success(t('auth.userDeletedSuccess'));
      await loadUsers();
    } catch (e) {
      showError(getErrorMessage(e, 'Failed to delete user'));
    } finally {
      setLoading(false);
    }
  };

  const handleResetPassword = async () => {
    const targetUser = resetPasswordUser();
    if (!targetUser) return;

    const form = resetPasswordForm();

    if (form.newPassword !== form.confirmPassword) {
      showError(t('auth.passwordMismatch'));
      return;
    }

    if (form.newPassword.length < 6) {
      showError(t('auth.passwordTooShort'));
      return;
    }

    setLoading(true);
    try {
      const stepUpVerified = await requestStepUp(t('auth.resetPasswordFor', { username: targetUser.username }));
      if (!stepUpVerified) {
        showError(t('auth.stepUpCancelled'));
        return;
      }
      await apiClient.post(`/api/auth/admin/users/${targetUser.id}/reset-password`, {
        newPassword: form.newPassword,
      });
      success(t('auth.passwordResetSuccess'));
      setResetPasswordUser(null);
      setResetPasswordForm({ newPassword: '', confirmPassword: '' });
    } catch (e) {
      showError(getErrorMessage(e, 'Failed to reset password'));
    } finally {
      setLoading(false);
    }
  };

  return (
    <Show
      when={auth.isAuthenticated}
      fallback={
        <div class="space-y-6">
          <div class="flex items-center justify-between">
            <div class="space-y-1">
              <h2 class="text-xl font-semibold flex items-center gap-2">
                <Users class="w-5 h-5" />
                {t('settings.users')}
              </h2>
              <p class="text-sm text-muted-foreground">{t('auth.loginToManageTokens')}</p>
            </div>
          </div>
          <Card>
            <CardContent class="pt-6 space-y-4">
              {/* Empty content */}
            </CardContent>
          </Card>
        </div>
      }
    >
      <Show
        when={isAdmin()}
        fallback={
          <div class="space-y-6">
            <div class="flex items-center justify-between">
              <div class="space-y-1">
                <h2 class="text-xl font-semibold flex items-center gap-2">
                  <Users class="w-5 h-5" />
                  {t('settings.users')}
                </h2>
                <p class="text-sm text-muted-foreground">{t('common.accessDenied')}</p>
              </div>
            </div>
            <Card>
              <CardContent class="pt-6 space-y-4">
                {/* Empty content */}
              </CardContent>
            </Card>
          </div>
        }
      >
        <div class="space-y-6">
          {stepUpDialog}
          <div class="flex items-center justify-between">
            <div class="space-y-1">
              <h2 class="text-xl font-semibold flex items-center gap-2">
                <Users class="w-5 h-5" />
                {t('settings.users')}
              </h2>
              <p class="text-sm text-muted-foreground">{t('settings.usersDescription')}</p>
            </div>
          </div>

          <Card>
            <CardHeader>
              <CardTitle>{t('auth.createUser')}</CardTitle>
              <CardDescription>{t('auth.createUserDescription')}</CardDescription>
            </CardHeader>
            <CardContent class="space-y-4">
              <div class="grid gap-3 sm:grid-cols-2">
                <div class="space-y-2">
                  <Label for="username">{t('auth.username')}</Label>
                  <Input
                    id="username"
                    value={createForm().username}
                    onChange={(e: any) => setCreateForm(prev => ({ ...prev, username: e.target.value }))}
                    placeholder={t('auth.usernamePlaceholder')}
                    disabled={loading()}
                    maxLength={64}
                  />
                </div>
                <div class="flex items-center space-x-2 pt-8">
                  <Switch
                    id="isAdmin"
                    checked={createForm().isAdmin}
                    onCheckedChange={(checked: boolean) => setCreateForm(prev => ({ ...prev, isAdmin: checked }))}
                    disabled={loading()}
                  />
                  <Label for="isAdmin">{t('auth.makeAdmin')}</Label>
                </div>
              </div>

              <Button onClick={handleCreateUser} disabled={loading() || !createForm().username.trim()}>
                {loading() ? t('common.creating') : t('auth.createUser')}
              </Button>
            </CardContent>
          </Card>

          <Card>
            <CardHeader>
              <CardTitle>{t('auth.manageUsers')}</CardTitle>
              <CardDescription>{t('auth.manageUsersDescription')}</CardDescription>
            </CardHeader>
            <CardContent class="space-y-4">
              <div class="flex items-center justify-between">
                <p class="text-sm text-muted-foreground">{t('auth.users')}</p>
                <Button variant="ghost" size="sm" onClick={loadUsers} disabled={usersLoading()}>
                  {t('common.refresh')}
                </Button>
              </div>
              {usersLoading() ? (
                <p class="text-sm text-muted-foreground">{t('common.loading')}</p>
              ) : users().length === 0 ? (
                <p class="text-sm text-muted-foreground">{t('auth.noUsers')}</p>
              ) : (
                <div class="space-y-2">
                  <For each={users()}>
                    {(u) => (
                      <div class="flex flex-col gap-2 rounded-md border p-3 sm:flex-row sm:items-center sm:justify-between">
                        <div class="min-w-0 space-y-1">
                          <div class="flex items-center gap-2">
                            <span class="font-medium">{u.username}</span>
                            <Badge variant={u.isAdmin ? "default" : "secondary"}>
                              {u.isAdmin ? t('auth.admin') : t('auth.user')}
                            </Badge>
                          </div>
                          {u.createdAt && (
                            <p class="text-xs text-muted-foreground">
                              {t('auth.createdAt')}: {formatDate(u.createdAt)}
                            </p>
                          )}
                        </div>
                        <div class="flex gap-2">
                          <Button
                            variant="outline"
                            size="sm"
                            onClick={() => setResetPasswordUser(u)}
                            disabled={loading() || u.id === auth.user?.id}
                          >
                            {t('auth.resetPassword')}
                          </Button>
                          <div class="flex items-center gap-2">
                            <Label for={`admin-${u.id}`} class="text-xs">
                              {t('auth.admin')}
                            </Label>
                            <Switch
                              id={`admin-${u.id}`}
                              checked={u.isAdmin}
                              onCheckedChange={(checked: boolean) => handleToggleAdmin(u.id, checked)}
                              disabled={loading() || u.id === auth.user?.id}
                            />
                          </div>
                          <Button
                            variant="destructive"
                            size="sm"
                            onClick={() => handleDeleteUser(u.id)}
                            disabled={loading() || u.id === auth.user?.id}
                          >
                            {t('common.delete')}
                          </Button>
                        </div>
                      </div>
                    )}
                  </For>
                </div>
              )}
            </CardContent>
          </Card>

          <Dialog open={!!resetPasswordUser()} onOpenChange={(open) => {
            if (!open) {
              setResetPasswordUser(null);
              setResetPasswordForm({ newPassword: '', confirmPassword: '' });
            }
          }}>
            <DialogContent size="sm">
              <DialogHeader>
                <DialogTitle>{t('auth.resetPassword')}</DialogTitle>
              </DialogHeader>
              <DialogBody class="space-y-4">
                {resetPasswordUser() && (
                  <p class="text-sm text-muted-foreground">
                    {t('auth.resetPasswordFor', { username: resetPasswordUser()!.username })}
                  </p>
                )}
                <div class="grid gap-3 sm:grid-cols-2">
                  <div class="space-y-2">
                    <Label for="newPassword">{t('auth.newPassword')}</Label>
                    <Input
                      id="newPassword"
                      type="password"
                      value={resetPasswordForm().newPassword}
                      onChange={(e: any) => setResetPasswordForm(prev => ({ ...prev, newPassword: e.target.value }))}
                      placeholder={t('auth.newPasswordPlaceholder')}
                      disabled={loading()}
                    />
                  </div>
                  <div class="space-y-2">
                    <Label for="confirmNewPassword">{t('auth.confirmPassword')}</Label>
                    <Input
                      id="confirmNewPassword"
                      type="password"
                      value={resetPasswordForm().confirmPassword}
                      onChange={(e: any) => setResetPasswordForm(prev => ({ ...prev, confirmPassword: e.target.value }))}
                      placeholder={t('auth.confirmPasswordPlaceholder')}
                      disabled={loading()}
                    />
                  </div>
                </div>
                {(resetPasswordForm().newPassword && resetPasswordForm().confirmPassword && resetPasswordForm().newPassword !== resetPasswordForm().confirmPassword) && (
                  <p class="text-sm text-destructive">{t('auth.passwordMismatch')}</p>
                )}
              </DialogBody>
              <DialogFooter>
                <Button variant="outline" onClick={() => {
                  setResetPasswordUser(null);
                  setResetPasswordForm({ newPassword: '', confirmPassword: '' });
                }} disabled={loading()}>
                  {t('common.cancel')}
                </Button>
                <Button onClick={handleResetPassword} disabled={loading()}>
                  {loading() ? t('common.saving') : t('auth.resetPassword')}
                </Button>
              </DialogFooter>
            </DialogContent>
          </Dialog>
        </div>
      </Show>
    </Show>
  );
}
