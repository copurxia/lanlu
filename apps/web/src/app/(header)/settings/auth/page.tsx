import { createMemo, createSignal, createTrackedEffect, For, onSettled, Show } from 'solid-js';
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from '@/components/ui/card';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { Badge } from '@/components/ui/badge';
import { Slider } from '@/components/ui/slider';
import { KeyRound, QrCode, ShieldCheck, User } from '@lucide/solid';
import QRCode from 'qrcode';
import { useAuth } from '@/contexts/AuthContext';
import { useLanguage } from '@/contexts/LanguageContext';
import { AuthService } from '@/lib/services/auth-service';
import { TotpAuthService } from '@/lib/services/totp-auth-service';
import { WebauthnAuthService } from '@/lib/services/webauthn-auth-service';
import type { AuthToken, AuthSession, PasskeyCredential, TotpEnrollmentPayload, TotpStatus } from '@/types/auth';
import { AuthGuard } from '@/components/settings/AuthGuard';
import { useToast } from '@/hooks/use-toast';
import { useStepUpDialog } from '@/hooks/use-step-up-dialog';
import { useConfirmContext } from '@/contexts/ConfirmProvider';
import { Avatar, AvatarFallback, AvatarImage } from '@/components/ui/avatar';
import { Dialog, DialogBody, DialogContent, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { extractApiError } from '@/lib/utils/api-utils';
import { formatDate } from '@/lib/utils/utils';

export default function AuthSettingsPage() {
  const { t } = useLanguage();
  const auth = useAuth();
  const { logout, refreshMe } = auth;
  const { success: toastSuccess, error: toastError } = useToast();
  const { requestStepUp, stepUpDialog } = useStepUpDialog();
  const { confirm } = useConfirmContext();

  const [loading, setLoading] = createSignal(false);
  const [error, setError] = createSignal<string | null>(null);
  const [successMsg, setSuccessMsg] = createSignal<string | null>(null);

  // API Tokens
  const [tokens, setTokens] = createSignal<AuthToken[]>([]);
  const [tokensLoading, setTokensLoading] = createSignal(false);
  const [newTokenName, setNewTokenName] = createSignal('');
  const [newTokenValue, setNewTokenValue] = createSignal<string | null>(null);

  // 登录设备
  const [sessions, setSessions] = createSignal<AuthSession[]>([]);
  const [sessionsLoading, setSessionsLoading] = createSignal(false);

  // Passkeys
  const [passkeys, setPasskeys] = createSignal<PasskeyCredential[]>([]);
  const [passkeysLoading, setPasskeysLoading] = createSignal(false);
  const [passkeySupported, setPasskeySupported] = createSignal(false);
  const [registeringPasskey, setRegisteringPasskey] = createSignal(false);
  const [newPasskeyName, setNewPasskeyName] = createSignal('');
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

  // 修改凭据表单
  const [newUsername, setNewUsername] = createSignal('');
  const [newPassword, setNewPassword] = createSignal('');
  const [confirmPassword, setConfirmPassword] = createSignal('');
  const [avatarLoading, setAvatarLoading] = createSignal(false);
  const [avatarFile, setAvatarFile] = createSignal<File | null>(null);
  const [avatarUrl, setAvatarUrl] = createSignal<string | null>(null);
  const [avatarZoom, setAvatarZoom] = createSignal(1);
  const [avatarPan, setAvatarPan] = createSignal({ x: 0, y: 0 });
  const [avatarNaturalSize, setAvatarNaturalSize] = createSignal<{ w: number; h: number } | null>(null);
  const [dragState, setDragState] = createSignal<{ dragging: boolean; startX: number; startY: number; startPanX: number; startPanY: number } | null>(null);
  const [avatarDialogOpen, setAvatarDialogOpen] = createSignal(false);
  let fileInputEl: HTMLInputElement | undefined;

  const canChangeUsername = createMemo(() => {
    const value = newUsername();
    return !!value && value.length >= 3 && value !== auth.user?.username;
  });

  const canChangePassword = createMemo(() => {
    const value = newPassword();
    return !!value && value.length >= 6 && value === confirmPassword();
  });

  const canSave = createMemo(() => canChangeUsername() || canChangePassword());

  const getErrorMessage = (error: unknown, fallback: string) => extractApiError(error, fallback);

  const loadTokens = async () => {
    if (!auth.isAuthenticated) return;
    setTokensLoading(true);
    try {
      const resp = await AuthService.listTokens();
      setTokens(resp.data.tokens || []);
    } catch (e) {
      setError(getErrorMessage(e, 'Failed to load tokens'));
    } finally {
      setTokensLoading(false);
    }
  };

  const loadSessions = async () => {
    if (!auth.isAuthenticated) return;
    setSessionsLoading(true);
    try {
      const resp = await AuthService.listSessions();
      setSessions(resp.data.sessions || []);
    } catch (e) {
      setError(getErrorMessage(e, 'Failed to load sessions'));
    } finally {
      setSessionsLoading(false);
    }
  };

  const loadPasskeys = async () => {
    if (!auth.isAuthenticated || !passkeySupported()) return;
    setPasskeysLoading(true);
    try {
      const resp = await WebauthnAuthService.listCredentials();
      setPasskeys(resp.data.credentials || []);
    } catch (e) {
      setError(getErrorMessage(e, t('auth.passkeyLoadFailed')));
    } finally {
      setPasskeysLoading(false);
    }
  };

  const loadTotpStatus = async () => {
    if (!auth.isAuthenticated) return;
    setTotpLoading(true);
    try {
      const resp = await TotpAuthService.getStatus();
      setTotpStatus(resp.data);
    } catch (e) {
      setError(getErrorMessage(e, t('auth.totpStatusLoadFailed')));
    } finally {
      setTotpLoading(false);
    }
  };

  onSettled(() => {
    setPasskeySupported(WebauthnAuthService.isSupported());
  });

  createTrackedEffect(() => {
    if (!auth.isAuthenticated) return;
    passkeySupported();
    let cancelled = false;
    void (async () => {
      try {
        await refreshMe();
      } catch {
        // ignore
      }
      if (cancelled) return;
      await Promise.all([loadTokens(), loadSessions(), loadPasskeys(), loadTotpStatus()]);
    })();
    return () => {
      cancelled = true;
    };
  });

  const handleSave = async () => {
    if (!canSave()) return;
    setLoading(true);
    setError(null);
    setSuccessMsg(null);

    try {
      if (canChangeUsername()) {
        await AuthService.changeUsername(newUsername());
        setNewUsername('');
      }

      if (canChangePassword()) {
        if (!(await requestStepUp())) {
          return;
        }
        await AuthService.changePassword({ newPassword: newPassword() });
        setNewPassword('');
        setConfirmPassword('');
        await logout();
        return;
      }

      await refreshMe();
      setSuccessMsg(t('auth.credentialsUpdated'));
    } catch (e) {
      setError(getErrorMessage(e, 'Failed to update credentials'));
    } finally {
      setLoading(false);
    }
  };

  const createToken = async () => {
    if (!newTokenName().trim()) return;
    setLoading(true);
    setError(null);
    setNewTokenValue(null);
    try {
      const resp = await AuthService.createToken(newTokenName().trim());
      setNewTokenValue(resp.data.token.token || null);
      setNewTokenName('');
      await loadTokens();
    } catch (e) {
      setError(getErrorMessage(e, 'Failed to create token'));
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
    setError(null);
    try {
      await AuthService.revokeToken(id);
      await loadTokens();
    } catch (e) {
      setError(getErrorMessage(e, 'Failed to revoke token'));
    } finally {
      setLoading(false);
    }
  };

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
    setError(null);
    try {
      await AuthService.revokeSession(id);
      if (targetSession?.current) {
        await logout();
        return;
      }
      await loadSessions();
    } catch (e) {
      setError(getErrorMessage(e, 'Failed to revoke session'));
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
    setError(null);
    try {
      await AuthService.revokeOtherSessions();
      await loadSessions();
      setSuccessMsg(t('auth.otherSessionsRevoked'));
      toastSuccess(t('auth.otherSessionsRevoked'));
    } catch (e) {
      const msg = getErrorMessage(e, t('auth.revokeOtherSessionsFailed'));
      setError(msg);
      toastError(msg);
    } finally {
      setLoading(false);
    }
  };

  const registerPasskey = async () => {
    if (!passkeySupported()) return;
    setRegisteringPasskey(true);
    setError(null);
    setSuccessMsg(null);
    try {
      if (!(await requestStepUp())) {
        return;
      }
      await WebauthnAuthService.registerPasskey(newPasskeyName().trim());
      setNewPasskeyName('');
      await loadPasskeys();
      setSuccessMsg(t('auth.passkeyRegistered'));
      toastSuccess(t('auth.passkeyRegistered'));
    } catch (e) {
      const msg = getErrorMessage(e, t('auth.passkeyRegisterFailed'));
      setError(msg);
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
    setError(null);
    try {
      if (!(await requestStepUp())) {
        return;
      }
      await WebauthnAuthService.revokeCredential(id);
      await loadPasskeys();
      setSuccessMsg(t('auth.passkeyDeleted'));
      toastSuccess(t('auth.passkeyDeleted'));
    } catch (e) {
      const msg = getErrorMessage(e, t('auth.passkeyDeleteFailed'));
      setError(msg);
      toastError(msg);
    } finally {
      setLoading(false);
    }
  };

  const startTotpEnrollment = async () => {
    setEnrollingTotp(true);
    setError(null);
    try {
      if (!(await requestStepUp())) {
        return;
      }
      const resp = await TotpAuthService.startEnrollment(totpName().trim());
      setTotpEnrollment(resp.data);
      setRecoveryCodes([]);
      setSuccessMsg(null);
    } catch (e) {
      const msg = getErrorMessage(e, t('auth.totpEnrollStartFailed'));
      setError(msg);
      toastError(msg);
    } finally {
      setEnrollingTotp(false);
    }
  };

  const confirmTotpEnrollment = async () => {
    const enrollment = totpEnrollment();
    if (!enrollment || !totpCode().trim()) return;
    setConfirmingTotp(true);
    setError(null);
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
      setSuccessMsg(t('auth.totpEnabled'));
      toastSuccess(t('auth.totpEnabled'));
    } catch (e) {
      const msg = getErrorMessage(e, t('auth.totpConfirmFailed'));
      setError(msg);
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
    setError(null);
    try {
      if (!(await requestStepUp())) {
        return;
      }
      const resp = await TotpAuthService.regenerateRecoveryCodes(totpCode().trim());
      setRecoveryCodes(resp.data.recoveryCodes || []);
      setTotpCode('');
      await loadTotpStatus();
      setSuccessMsg(t('auth.totpRecoveryCodesRegenerated'));
      toastSuccess(t('auth.totpRecoveryCodesRegenerated'));
    } catch (e) {
      const msg = getErrorMessage(e, t('auth.totpRecoveryCodesRegenerateFailed'));
      setError(msg);
      toastError(msg);
    } finally {
      setRegeneratingRecoveryCodes(false);
    }
  };

  const disableTotp = async () => {
    setDisablingTotp(true);
    setError(null);
    try {
      if (!(await requestStepUp())) {
        return;
      }
      await TotpAuthService.disable();
      setRecoveryCodes([]);
      setTotpEnrollment(null);
      setTotpCode('');
      await loadTotpStatus();
      setSuccessMsg(t('auth.totpDisabled'));
      toastSuccess(t('auth.totpDisabled'));
    } catch (e) {
      const msg = getErrorMessage(e, t('auth.totpDisableFailed'));
      setError(msg);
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

  const handleAvatarSelected = async (file: File | null) => {
    if (!file) return;
    setError(null);
    setSuccessMsg(null);
    setAvatarFile(file);
    setAvatarZoom(1);
    setAvatarPan({ x: 0, y: 0 });
    const url = URL.createObjectURL(file);
    setAvatarUrl(url);
  };

  // Cleanup object URLs
  createTrackedEffect(() => {
    const url = avatarUrl();
    return () => {
      if (url) URL.revokeObjectURL(url);
    };
  });

  // Load image natural size
  createTrackedEffect(() => {
    const url = avatarUrl();
    if (!url) {
      setAvatarNaturalSize(null);
      return;
    }
    const img = new Image();
    img.onload = () => {
      setAvatarNaturalSize({ w: img.naturalWidth, h: img.naturalHeight });
    };
    img.src = url;
    return () => {
      img.onload = null;
    };
  });

  const renderAvatarPreview = (canvas: HTMLCanvasElement) => {
    const ctx = canvas.getContext('2d');
    if (!ctx) return;

    const size = canvas.width; // square
    ctx.clearRect(0, 0, size, size);

    const url = avatarUrl();
    const naturalSize = avatarNaturalSize();
    if (!url || !naturalSize) {
      return;
    }

    const zoom = avatarZoom();
    const pan = avatarPan();

    const img = new Image();
    img.onload = () => {
      const w = naturalSize.w;
      const h = naturalSize.h;
      const baseScale = Math.max(size / w, size / h);
      const scale = baseScale * zoom;
      const dw = w * scale;
      const dh = h * scale;

      // centered position + pan
      let dx = (size - dw) / 2 + pan.x;
      let dy = (size - dh) / 2 + pan.y;

      // clamp so image always covers the square
      const minDx = size - dw;
      const minDy = size - dh;
      dx = Math.min(0, Math.max(minDx, dx));
      dy = Math.min(0, Math.max(minDy, dy));

      // Draw the image clipped to a circle (common avatar UX).
      ctx.save();
      ctx.beginPath();
      ctx.arc(size / 2, size / 2, size / 2 - 6, 0, Math.PI * 2);
      ctx.closePath();
      ctx.clip();
      ctx.drawImage(img, dx, dy, dw, dh);
      ctx.restore();

      // No manual frame here; rely on CSS borders to avoid dark rings in light mode.

      // Don't mutate state here; this function can be used by multiple preview canvases.
    };
    img.src = url;
  };

  const [avatarCanvasEl, setAvatarCanvasEl] = createSignal<HTMLCanvasElement | null>(null);
  const [avatarPreview100El, setAvatarPreview100El] = createSignal<HTMLCanvasElement | null>(null);
  const [avatarPreview50El, setAvatarPreview50El] = createSignal<HTMLCanvasElement | null>(null);

  createTrackedEffect(() => {
    const main = avatarCanvasEl();
    const preview100 = avatarPreview100El();
    const preview50 = avatarPreview50El();
    avatarUrl();
    avatarZoom();
    avatarPan();
    avatarNaturalSize();
    if (main) renderAvatarPreview(main);
    if (preview100) renderAvatarPreview(preview100);
    if (preview50) renderAvatarPreview(preview50);
  });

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

  const exportAvatarAsFile = async (): Promise<File> => {
    const size = 256;
    const canvas = document.createElement('canvas');
    canvas.width = size;
    canvas.height = size;

    // Render using current settings into export canvas.
    const ctx = canvas.getContext('2d');
    if (!ctx) throw new Error('canvas not supported');
    const url = avatarUrl();
    const naturalSize = avatarNaturalSize();
    if (!url || !naturalSize) throw new Error('no avatar selected');

    const img = new Image();
    img.src = url;
    await new Promise<void>((resolve, reject) => {
      img.onload = () => resolve();
      img.onerror = () => reject(new Error('failed to load image'));
    });

    const zoom = avatarZoom();
    const pan = avatarPan();
    const w = naturalSize.w;
    const h = naturalSize.h;
    const baseScale = Math.max(size / w, size / h);
    const scale = baseScale * zoom;
    const dw = w * scale;
    const dh = h * scale;
    let dx = (size - dw) / 2 + pan.x;
    let dy = (size - dh) / 2 + pan.y;
    const minDx = size - dw;
    const minDy = size - dh;
    dx = Math.min(0, Math.max(minDx, dx));
    dy = Math.min(0, Math.max(minDy, dy));

    // Render cropped square (server will convert to AVIF; we keep alpha-free PNG).
    ctx.fillStyle = '#000';
    ctx.fillRect(0, 0, size, size);
    ctx.drawImage(img, dx, dy, dw, dh);

    const blob: Blob = await new Promise((resolve, reject) => {
      canvas.toBlob((b) => (b ? resolve(b) : reject(new Error('failed to encode image'))), 'image/png', 0.92);
    });

    return new File([blob], 'avatar.png', { type: 'image/png' });
  };

  const handleAvatarUpload = async () => {
    if (!avatarFile()) return;
    setAvatarLoading(true);
    setError(null);
    setSuccessMsg(null);
    try {
      const cropped = await exportAvatarAsFile();
      await AuthService.uploadAvatar(cropped);
      await refreshMe();
      toastSuccess(t('auth.avatarUpdated'));
      // Keep the editor open, but you can clear selection if you prefer.
      setAvatarFile(null);
      const url = avatarUrl();
      if (url) URL.revokeObjectURL(url);
      setAvatarUrl(null);
      setAvatarNaturalSize(null);
    } catch (e) {
      const msg = getErrorMessage(e, 'Failed to upload avatar');
      setError(msg);
      toastError(msg);
    } finally {
      setAvatarLoading(false);
    }
  };

  const resetAvatarEditor = () => {
    setAvatarFile(null);
    const url = avatarUrl();
    if (url) URL.revokeObjectURL(url);
    setAvatarUrl(null);
    setAvatarNaturalSize(null);
    setAvatarZoom(1);
    setAvatarPan({ x: 0, y: 0 });
    setDragState(null);
    setError(null);
    setSuccessMsg(null);
  };

  const triggerAvatarFilePicker = () => fileInputEl?.click();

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

      <Card>
        <CardContent class="py-4 space-y-3">
          {/* Hidden file input for avatar selection; triggered by "Change Avatar" buttons. */}
          <input
            ref={(node) => { fileInputEl = node; }}
            type="file"
            accept="image/*"
            class="hidden"
            disabled={avatarLoading()}
            onChange={async (e) => {
              const target = e.target as HTMLInputElement;
              const f = target.files?.[0] || null;
              target.value = '';
              if (!f) return; // user canceled
              const currentUrl = avatarUrl();
              if (currentUrl) URL.revokeObjectURL(currentUrl);
              await handleAvatarSelected(f);
              setAvatarDialogOpen(true);
            }}
          />

          <div class="flex flex-col gap-4 sm:flex-row sm:items-center sm:justify-between">
            <div class="flex items-center gap-4 min-w-0">
              <Avatar class="h-14 w-14">
                <AvatarImage src={auth.user?.avatarAssetId ? `/api/assets/${auth.user.avatarAssetId}` : ''} alt={auth.user?.username || ''} />
                <AvatarFallback>
                  <User class="h-6 w-6" />
                </AvatarFallback>
              </Avatar>
              <div class="min-w-0 space-y-1">
                <div class="flex items-center gap-2 flex-wrap">
                  <Badge variant="secondary">{t('auth.loggedInAs')}</Badge>
                  <span class="font-medium truncate">{auth.user?.username || auth.user?.id || '-'}</span>
                  {auth.user?.isAdmin ? <Badge variant="outline">{t('auth.admin')}</Badge> : null}
                </div>
                <p class="text-sm text-muted-foreground truncate">
                  ID: {auth.user?.id ?? '-'}{auth.user?.avatarAssetId ? ` • avatar #${auth.user.avatarAssetId}` : ''}
                </p>
              </div>
            </div>
            <div class="flex items-center gap-2">
              <Button type="button" variant="outline" onClick={triggerAvatarFilePicker} disabled={loading() || avatarLoading()}>
                {t('auth.changeAvatar')}
              </Button>
              <Button variant="outline" onClick={logout}>
                {t('auth.logout')}
              </Button>
            </div>
          </div>

          {error() ? <p class="text-sm text-destructive">{error()}</p> : null}
          {successMsg() ? <p class="text-sm text-green-600">{successMsg()}</p> : null}
        </CardContent>
      </Card>

      <Dialog open={avatarDialogOpen()} onOpenChange={(open) => {
        setAvatarDialogOpen(open);
        if (!open) resetAvatarEditor();
      }}>
        <DialogContent size="xl">
          <DialogHeader>
            <DialogTitle>{t('auth.editAvatar')}</DialogTitle>
          </DialogHeader>
          <DialogBody>
            <div class="grid gap-6 lg:grid-cols-[1fr_320px]">
              <div class="space-y-3">
                <div class="flex items-center justify-between gap-3">
                  <p class="text-sm text-muted-foreground">{t('auth.avatarDragHint')}</p>
                  <Button
                    type="button"
                    variant="outline"
                    disabled={avatarLoading()}
                    onClick={triggerAvatarFilePicker}
                  >
                    {t('auth.avatarUpload')}
                  </Button>
                </div>

                <div class="w-full max-w-[640px]">
                  <canvas
                    width={420}
                    height={420}
                    ref={(node) => setAvatarCanvasEl(node)}
                    class="w-full h-auto rounded-md border bg-muted cursor-move touch-none select-none"
                    onPointerDown={(e) => {
                      if (!avatarUrl()) return;
                      e.currentTarget.setPointerCapture(e.pointerId);
                      const pan = avatarPan();
                      setDragState({
                        dragging: true,
                        startX: e.clientX,
                        startY: e.clientY,
                        startPanX: pan.x,
                        startPanY: pan.y,
                      });
                    }}
                    onPointerMove={(e) => {
                      const drag = dragState();
                      if (!drag?.dragging) return;
                      const dx = e.clientX - drag.startX;
                      const dy = e.clientY - drag.startY;
                      setAvatarPan({ x: drag.startPanX + dx, y: drag.startPanY + dy });
                    }}
                    onPointerUp={(e) => {
                      e.currentTarget.releasePointerCapture(e.pointerId);
                      setDragState(null);
                    }}
                    onPointerCancel={() => setDragState(null)}
                  />
                </div>

                <div class="space-y-2">
                  <Label>{t('auth.avatarZoom')}</Label>
                  <Slider
                    min={1}
                    max={3}
                    step={0.01}
                    value={[avatarZoom()]}
                    onValueChange={(v: number[]) => setAvatarZoom(v[0] ?? 1)}
                    disabled={!avatarUrl() || avatarLoading()}
                  />
                </div>
              </div>

              <div class="rounded-lg border bg-muted/30 p-4 space-y-5">
                <div class="space-y-3 text-center">
                  <p class="font-medium">{t('auth.avatarPreview')}</p>
                  <div class="flex flex-col items-center gap-4">
                    <div class="space-y-2">
                      <canvas
                        width={100}
                        height={100}
                        class="rounded-full border bg-muted"
                        ref={(node) => setAvatarPreview100El(node)}
                      />
                      <p class="text-xs text-muted-foreground">100x100px</p>
                    </div>
                    <div class="space-y-2">
                      <canvas
                        width={50}
                        height={50}
                        class="rounded-full border bg-muted"
                        ref={(node) => setAvatarPreview50El(node)}
                      />
                      <p class="text-xs text-muted-foreground">50x50px</p>
                    </div>
                  </div>
                </div>
              </div>
            </div>
          </DialogBody>
          <DialogFooter>
            <Button type="button" variant="outline" disabled={avatarLoading()} onClick={() => setAvatarDialogOpen(false)}>
              {t('common.cancel')}
            </Button>
            <Button type="button" disabled={!avatarUrl() || avatarLoading()} onClick={handleAvatarUpload}>
              {avatarLoading() ? t('common.saving') : t('common.save')}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>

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

      {newTokenValue() ? (
        <Card class="border-dashed">
          <CardHeader class="pb-2">
            <CardTitle class="text-base">{t('auth.newToken')}</CardTitle>
            <CardDescription>{t('auth.newTokenHint')}</CardDescription>
          </CardHeader>
          <CardContent class="space-y-2">
            <Input readOnly value={newTokenValue()} />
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
      </div>
    </AuthGuard>
  );
}
