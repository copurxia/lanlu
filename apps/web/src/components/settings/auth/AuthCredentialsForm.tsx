import { createMemo, createSignal } from 'solid-js';
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from '@/components/ui/card';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { useAuth } from '@/contexts/AuthContext';
import { useLanguage } from '@/contexts/LanguageContext';
import { AuthService } from '@/lib/services/auth-service';
import { getAuthErrorMessage, type AuthSectionContext } from './auth-section-utils';

export function AuthCredentialsForm(props: AuthSectionContext) {
  const { t } = useLanguage();
  const auth = useAuth();
  const { refreshMe, logout } = auth;

  const [loading, setLoading] = createSignal(false);
  const [newUsername, setNewUsername] = createSignal('');
  const [newPassword, setNewPassword] = createSignal('');
  const [confirmPassword, setConfirmPassword] = createSignal('');

  const canChangeUsername = createMemo(() => {
    const value = newUsername();
    return !!value && value.length >= 3 && value !== auth.user?.username;
  });

  const canChangePassword = createMemo(() => {
    const value = newPassword();
    return !!value && value.length >= 6 && value === confirmPassword();
  });

  const canSave = createMemo(() => canChangeUsername() || canChangePassword());

  const handleSave = async () => {
    if (!canSave()) return;
    setLoading(true);
    props.setError(null);
    props.setSuccess(null);

    try {
      if (canChangeUsername()) {
        await AuthService.changeUsername(newUsername());
        setNewUsername('');
      }

      if (canChangePassword()) {
        if (!(await props.requestStepUp())) {
          return;
        }
        await AuthService.changePassword({ newPassword: newPassword() });
        setNewPassword('');
        setConfirmPassword('');
        await logout();
        return;
      }

      await refreshMe();
      props.setSuccess(t('auth.credentialsUpdated'));
    } catch (e) {
      props.setError(getAuthErrorMessage(e, 'Failed to update credentials'));
    } finally {
      setLoading(false);
    }
  };

  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('auth.changeCredentials')}</CardTitle>
        <CardDescription>{t('auth.changeCredentialsDescription')}</CardDescription>
      </CardHeader>
      <CardContent class="space-y-6">
        <div class="space-y-2">
          <Label for="newUsername">{t('auth.username')}</Label>
          <Input
            id="newUsername"
            type="text"
            value={newUsername()}
            onChange={(e: any) => setNewUsername(e.target.value)}
            placeholder={auth.user?.username || ''}
            disabled={loading()}
            maxLength={64}
          />
          {newUsername() && newUsername().length < 3 && (
            <p class="text-sm text-destructive">{t('auth.usernameTooShort')}</p>
          )}
          {newUsername() === auth.user?.username && newUsername().length >= 3 && (
            <p class="text-sm text-muted-foreground">{t('auth.usernameUnchanged')}</p>
          )}
        </div>

        <div class="space-y-2">
          <Label for="newPassword">{t('auth.newPassword')}</Label>
          <Input
            id="newPassword"
            type="password"
            value={newPassword()}
            onChange={(e: any) => setNewPassword(e.target.value)}
            placeholder={t('auth.newPasswordPlaceholder')}
            disabled={loading()}
          />
          <Input
            type="password"
            value={confirmPassword()}
            onChange={(e: any) => setConfirmPassword(e.target.value)}
            placeholder={t('auth.confirmPasswordPlaceholder')}
            disabled={loading()}
          />
          {newPassword() && confirmPassword() && newPassword() !== confirmPassword() && (
            <p class="text-sm text-destructive">{t('auth.passwordMismatch')}</p>
          )}
          {newPassword() && newPassword().length < 6 && (
            <p class="text-sm text-destructive">{t('auth.passwordTooShort')}</p>
          )}
        </div>

        <Button onClick={handleSave} disabled={loading() || !canSave()} class="w-full">
          {loading() ? t('common.saving') : t('common.save')}
        </Button>
      </CardContent>
    </Card>
  );
}
