import { createSignal, createTrackedEffect } from 'solid-js';
import { KeyRound } from '@lucide/solid';
import { useAuth } from '@/contexts/AuthContext';
import { useLanguage } from '@/contexts/LanguageContext';
import { AuthGuard } from '@/components/settings/AuthGuard';
import { useStepUpDialog } from '@/hooks/use-step-up-dialog';
import { AuthProfileCard } from '@/components/settings/auth/AuthProfileCard';
import { AuthCredentialsForm } from '@/components/settings/auth/AuthCredentialsForm';
import { AuthTotpCard } from '@/components/settings/auth/AuthTotpCard';
import { AuthPasskeysCard } from '@/components/settings/auth/AuthPasskeysCard';
import { AuthSessionsCard } from '@/components/settings/auth/AuthSessionsCard';
import { AuthTokensCard } from '@/components/settings/auth/AuthTokensCard';

export default function AuthSettingsPage() {
  const { t } = useLanguage();
  const auth = useAuth();
  const { requestStepUp, stepUpDialog } = useStepUpDialog();

  const [error, setError] = createSignal<string | null>(null);
  const [successMsg, setSuccessMsg] = createSignal<string | null>(null);

  createTrackedEffect(() => {
    if (!auth.isAuthenticated) return;
    void auth.refreshMe().catch(() => {
      // ignore
    });
  });

  const sectionContext = {
    setError,
    setSuccess: setSuccessMsg,
    requestStepUp,
  };

  return (
    <AuthGuard
      isAuthenticated={auth.isAuthenticated}
      title={t('settings.auth')}
      description={t('settings.authDescription')}
      icon={KeyRound}
      t={t}
    >
      <div class="space-y-6">
        {stepUpDialog}
        <div class="flex items-center justify-between">
          <div class="space-y-1">
            <h2 class="text-xl font-semibold flex items-center gap-2">
              <KeyRound class="w-5 h-5" />
              {t('settings.auth')}
            </h2>
            <p class="text-sm text-muted-foreground">{t('settings.authDescription')}</p>
          </div>
        </div>

        <AuthProfileCard
          error={error()}
          successMsg={successMsg()}
          setError={setError}
          setSuccess={setSuccessMsg}
        />
        <AuthCredentialsForm {...sectionContext} />
        <AuthTotpCard {...sectionContext} />
        <AuthPasskeysCard {...sectionContext} />
        <AuthSessionsCard {...sectionContext} />
        <AuthTokensCard {...sectionContext} />
      </div>
    </AuthGuard>
  );
}
