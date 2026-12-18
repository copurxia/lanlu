import { createSignal, createTrackedEffect, For, onSettled, Show } from 'solid-js';
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from '@/components/ui/card';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { QrCode, ShieldCheck } from '@lucide/solid';
import QRCode from 'qrcode';
import { useAuth } from '@/contexts/AuthContext';
import { useLanguage } from '@/contexts/LanguageContext';
import { TotpAuthService } from '@/lib/services/totp-auth-service';
import type { TotpEnrollmentPayload, TotpStatus } from '@/types/auth';
import { useToast } from '@/hooks/use-toast';
import { useConfirmContext } from '@/contexts/ConfirmProvider';
import { formatDate } from '@/lib/utils/utils';
import { getAuthErrorMessage, type AuthSectionContext } from './auth-section-utils';

export function AuthTotpCard(props: AuthSectionContext) {
  const { t } = useLanguage();
  const auth = useAuth();
  const { success: toastSuccess, error: toastError } = useToast();
  const { confirm } = useConfirmContext();

  const [totpStatus, setTotpStatus] = createSignal<TotpStatus | null>(null);
  const [totpLoading, setTotpLoading] = createSignal(false);
  const [enrollingTotp, setEnrollingTotp] = createSignal(false);
  const [confirmingTotp, setConfirmingTotp] = createSignal(false);
  const [regeneratingRecoveryCodes, setRegeneratingRecoveryCodes] = createSignal(false);
  const [disablingTotp, setDisablingTotp] = createSignal(false);
  const [totpEnrollment, setTotpEnrollment] = createSignal<TotpEnrollmentPayload | null>(null);
  const [qrDataUrl, setQrDataUrl] = createSignal<string | null>(null);
  const [totpName, setTotpName] = createSignal('');
  const [totpCode, setTotpCode] = createSignal('');
  const [recoveryCodes, setRecoveryCodes] = createSignal<string[]>([]);

  const loadTotpStatus = async () => {
    if (!auth.isAuthenticated) return;
    setTotpLoading(true);
    try {
      const resp = await TotpAuthService.getStatus();
      setTotpStatus(resp.data);
    } catch (e) {
      props.setError(getAuthErrorMessage(e, t('auth.totpStatusLoadFailed')));
    } finally {
      setTotpLoading(false);
    }
  };

  onSettled(() => {
    void loadTotpStatus();
  });

  const startTotpEnrollment = async () => {
    setEnrollingTotp(true);
    props.setError(null);
    try {
      if (!(await props.requestStepUp())) {
        return;
      }
      const resp = await TotpAuthService.startEnrollment(totpName().trim());
      setTotpEnrollment(resp.data);
      setRecoveryCodes([]);
      props.setSuccess(null);
    } catch (e) {
      const msg = getAuthErrorMessage(e, t('auth.totpEnrollStartFailed'));
      props.setError(msg);
      toastError(msg);
    } finally {
      setEnrollingTotp(false);
    }
  };

  const confirmTotpEnrollment = async () => {
    const enrollment = totpEnrollment();
    if (!enrollment || !totpCode().trim()) return;
    setConfirmingTotp(true);
    props.setError(null);
    try {
      const resp = await TotpAuthService.confirmEnrollment({
        challengeId: enrollment.challengeId,
        code: totpCode().trim(),
        name: totpName().trim(),
      });
      setRecoveryCodes(resp.data.recoveryCodes || []);
      setTotpEnrollment(null);
      setTotpCode('');
      await loadTotpStatus();
      props.setSuccess(t('auth.totpEnabled'));
      toastSuccess(t('auth.totpEnabled'));
    } catch (e) {
      const msg = getAuthErrorMessage(e, t('auth.totpConfirmFailed'));
      props.setError(msg);
      toastError(msg);
    } finally {
      setConfirmingTotp(false);
    }
  };

  const regenerateTotpRecoveryCodes = async () => {
    if (!totpCode().trim()) return;
    const confirmed = await confirm({
      title: t('auth.confirmRegenerateRecoveryCodesTitle'),
      description: t('auth.confirmRegenerateRecoveryCodesDescription'),
      confirmText: t('auth.regenerateRecoveryCodes'),
      cancelText: t('common.cancel'),
      variant: 'destructive',
    });
    if (!confirmed) return;

    setRegeneratingRecoveryCodes(true);
    props.setError(null);
    try {
      if (!(await props.requestStepUp())) {
        return;
      }
      const resp = await TotpAuthService.regenerateRecoveryCodes(totpCode().trim());
      setRecoveryCodes(resp.data.recoveryCodes || []);
      setTotpCode('');
      await loadTotpStatus();
      props.setSuccess(t('auth.totpRecoveryCodesRegenerated'));
      toastSuccess(t('auth.totpRecoveryCodesRegenerated'));
    } catch (e) {
      const msg = getAuthErrorMessage(e, t('auth.totpRecoveryCodesRegenerateFailed'));
      props.setError(msg);
      toastError(msg);
    } finally {
      setRegeneratingRecoveryCodes(false);
    }
  };

  const disableTotp = async () => {
    setDisablingTotp(true);
    props.setError(null);
    try {
      if (!(await props.requestStepUp())) {
        return;
      }
      await TotpAuthService.disable();
      setRecoveryCodes([]);
      setTotpEnrollment(null);
      setTotpCode('');
      await loadTotpStatus();
      props.setSuccess(t('auth.totpDisabled'));
      toastSuccess(t('auth.totpDisabled'));
    } catch (e) {
      const msg = getAuthErrorMessage(e, t('auth.totpDisableFailed'));
      props.setError(msg);
      toastError(msg);
    } finally {
      setDisablingTotp(false);
    }
  };

  const copyRecoveryCodes = async () => {
    if (recoveryCodes().length === 0) return;
    try {
      await navigator.clipboard.writeText(recoveryCodes().join('\n'));
      toastSuccess(t('auth.recoveryCodesCopied'));
    } catch {
      toastError(t('auth.recoveryCodesCopyFailed'));
    }
  };

  const downloadRecoveryCodes = () => {
    if (recoveryCodes().length === 0) return;
    const blob = new Blob([recoveryCodes().join('\n')], { type: 'text/plain;charset=utf-8' });
    const url = URL.createObjectURL(blob);
    const link = document.createElement('a');
    link.href = url;
    link.download = 'lanlu-totp-recovery-codes.txt';
    link.click();
    URL.revokeObjectURL(url);
  };

  createTrackedEffect(() => {
    const enrollment = totpEnrollment();
    if (!enrollment?.otpauthUri) {
      setQrDataUrl(null);
      return;
    }
    let cancelled = false;
    setQrDataUrl(null);
    QRCode.toDataURL(enrollment.otpauthUri, { width: 160, margin: 0, errorCorrectionLevel: 'M' })
      .then((url) => {
        if (!cancelled) setQrDataUrl(url);
      })
      .catch((err) => {
        console.error('Failed to generate TOTP QR code:', err);
      });
    return () => {
      cancelled = true;
    };
  });

  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('auth.totpManagement')}</CardTitle>
        <CardDescription>{t('auth.totpManagementDescription')}</CardDescription>
      </CardHeader>
      <CardContent class="space-y-4">
        <div class="flex items-center justify-between">
          <div class="space-y-1">
            <div class="flex items-center gap-2">
              <ShieldCheck class="h-4 w-4 text-muted-foreground" />
              <span class="font-medium">
                {totpStatus()?.enabled ? t('auth.totpEnabledLabel') : t('auth.totpDisabledLabel')}
              </span>
            </div>
            {totpStatus()?.enabled ? (
              <p class="text-sm text-muted-foreground">
                {totpStatus()!.credentialName || t('auth.totpDefaultCredential')}
                {totpStatus()!.createdAt ? ` · ${formatDate(totpStatus()!.createdAt!)}` : ''}
              </p>
            ) : (
              <p class="text-sm text-muted-foreground">{t('auth.totpSetupHint')}</p>
            )}
          </div>
          <Button variant="ghost" size="sm" onClick={loadTotpStatus} disabled={totpLoading()}>
            {t('common.refresh')}
          </Button>
        </div>

        {!totpStatus()?.enabled ? (
          <div class="space-y-4 rounded-md border p-4">
            <div class="space-y-2">
              <Label for="totpName">{t('auth.totpAppName')}</Label>
              <Input
                id="totpName"
                value={totpName()}
                onChange={(e: any) => setTotpName(e.target.value)}
                placeholder={t('auth.totpAppNamePlaceholder')}
                disabled={enrollingTotp() || confirmingTotp()}
              />
            </div>
            <Show
              when={totpEnrollment()}
              keyed
              fallback={
                <Button onClick={startTotpEnrollment} disabled={enrollingTotp()}>
                  {enrollingTotp() ? t('auth.totpGenerating') : t('auth.totpStartEnrollment')}
                </Button>
              }
            >
              {(enrollment) => (
                <div class="space-y-4">
                  <div class="flex flex-col gap-4 md:flex-row">
                    <div class="rounded-lg border bg-white p-3">
                      {qrDataUrl() ? (
                        <img src={qrDataUrl()!} width={160} height={160} alt="TOTP QR code" />
                      ) : (
                        <div class="h-[160px] w-[160px]" />
                      )}
                    </div>
                    <div class="min-w-0 flex-1 space-y-3">
                      <div class="space-y-1">
                        <p class="text-sm font-medium flex items-center gap-2">
                          <QrCode class="h-4 w-4" />
                          {t('auth.scanQrCode')}
                        </p>
                        <p class="text-sm text-muted-foreground">{t('auth.scanQrCodeDescription')}</p>
                      </div>
                      <div class="space-y-1">
                        <p class="text-sm font-medium">{t('auth.manualEntryKey')}</p>
                        <p class="break-all rounded-md border bg-muted/40 px-3 py-2 font-mono text-sm">
                          {enrollment.manualEntryKey}
                        </p>
                      </div>
                    </div>
                  </div>

                  <div class="space-y-2">
                    <Label for="totpCode">{t('auth.totpCode')}</Label>
                    <Input
                      id="totpCode"
                      name="totp"
                      type="text"
                      value={totpCode()}
                      onChange={(e: any) => setTotpCode(e.target.value)}
                      placeholder={t('auth.totpCodePlaceholder')}
                      disabled={confirmingTotp()}
                      inputMode="numeric"
                      autoComplete="one-time-code"
                      autoCapitalize="none"
                      autoCorrect="off"
                    />
                  </div>
                  <div class="flex flex-wrap gap-2">
                    <Button onClick={confirmTotpEnrollment} disabled={confirmingTotp() || !totpCode().trim()}>
                      {confirmingTotp() ? t('auth.totpConfirming') : t('auth.totpConfirmEnrollment')}
                    </Button>
                    <Button variant="ghost" onClick={() => setTotpEnrollment(null)} disabled={confirmingTotp()}>
                      {t('common.cancel')}
                    </Button>
                  </div>
                </div>
              )}
            </Show>
          </div>
        ) : (
          <div class="space-y-4 rounded-md border p-4">
            <p class="text-sm text-muted-foreground">
              {t('auth.recoveryCodesRemaining')}: {totpStatus()?.recoveryCodesRemaining ?? 0}
            </p>

            <div class="space-y-2">
              <Label for="totpCurrentCode">{t('auth.totpCode')}</Label>
              <Input
                id="totpCurrentCode"
                name="totp"
                type="text"
                value={totpCode()}
                onChange={(e: any) => setTotpCode(e.target.value)}
                placeholder={t('auth.totpCodePlaceholder')}
                disabled={regeneratingRecoveryCodes()}
                inputMode="numeric"
                autoComplete="one-time-code"
                autoCapitalize="none"
                autoCorrect="off"
              />
              <Button onClick={regenerateTotpRecoveryCodes} disabled={regeneratingRecoveryCodes() || !totpCode().trim()}>
                {regeneratingRecoveryCodes() ? t('auth.totpRegeneratingRecoveryCodes') : t('auth.regenerateRecoveryCodes')}
              </Button>
            </div>

            <div class="space-y-2">
              <Button
                variant="destructive"
                onClick={disableTotp}
                disabled={disablingTotp()}
              >
                {disablingTotp() ? t('auth.disablingTotp') : t('auth.disableTotp')}
              </Button>
            </div>
          </div>
        )}

        {recoveryCodes().length > 0 ? (
          <div class="space-y-3 rounded-md border border-dashed p-4">
            <div class="flex flex-wrap items-center justify-between gap-2">
              <div>
                <p class="font-medium">{t('auth.recoveryCodes')}</p>
                <p class="text-sm text-muted-foreground">{t('auth.recoveryCodesDescription')}</p>
              </div>
              <div class="flex gap-2">
                <Button variant="secondary" size="sm" onClick={copyRecoveryCodes}>
                  {t('auth.copyRecoveryCodes')}
                </Button>
                <Button variant="secondary" size="sm" onClick={downloadRecoveryCodes}>
                  {t('auth.downloadRecoveryCodes')}
                </Button>
              </div>
            </div>
            <div class="grid gap-2 sm:grid-cols-2">
              <For each={recoveryCodes()}>
                {(code) => (
                  <div class="rounded-md border bg-muted/40 px-3 py-2 font-mono text-sm">
                    {code}
                  </div>
                )}
              </For>
            </div>
          </div>
        ) : null}
      </CardContent>
    </Card>
  );
}
