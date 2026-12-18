import { createSignal, createTrackedEffect } from 'solid-js';
import { Card, CardContent } from '@/components/ui/card';
import { Button } from '@/components/ui/button';
import { Label } from '@/components/ui/label';
import { Badge } from '@/components/ui/badge';
import { Slider } from '@/components/ui/slider';
import { User } from '@lucide/solid';
import { useAuth } from '@/contexts/AuthContext';
import { useLanguage } from '@/contexts/LanguageContext';
import { AuthService } from '@/lib/services/auth-service';
import { useToast } from '@/hooks/use-toast';
import { Avatar, AvatarFallback, AvatarImage } from '@/components/ui/avatar';
import { Dialog, DialogBody, DialogContent, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { computeAvatarDrawGeometry, getAuthErrorMessage } from './auth-section-utils';

export function AuthProfileCard(props: {
  error: string | null;
  successMsg: string | null;
  setError: (message: string | null) => void;
  setSuccess: (message: string | null) => void;
}) {
  const { t } = useLanguage();
  const auth = useAuth();
  const { logout, refreshMe } = auth;
  const { success: toastSuccess, error: toastError } = useToast();

  const [avatarLoading, setAvatarLoading] = createSignal(false);
  const [avatarFile, setAvatarFile] = createSignal<File | null>(null);
  const [avatarUrl, setAvatarUrl] = createSignal<string | null>(null);
  const [avatarZoom, setAvatarZoom] = createSignal(1);
  const [avatarPan, setAvatarPan] = createSignal({ x: 0, y: 0 });
  const [avatarNaturalSize, setAvatarNaturalSize] = createSignal<{ w: number; h: number } | null>(null);
  const [dragState, setDragState] = createSignal<{ dragging: boolean; startX: number; startY: number; startPanX: number; startPanY: number } | null>(null);
  const [avatarDialogOpen, setAvatarDialogOpen] = createSignal(false);
  let fileInputEl: HTMLInputElement | undefined;

  const handleAvatarSelected = async (file: File | null) => {
    if (!file) return;
    props.setError(null);
    props.setSuccess(null);
    setAvatarFile(file);
    setAvatarZoom(1);
    setAvatarPan({ x: 0, y: 0 });
    const url = URL.createObjectURL(file);
    setAvatarUrl(url);
  };

  // Cleanup object URLs
  createTrackedEffect(() => {
    const initialUrl = avatarUrl();
    return () => {
      if (initialUrl) URL.revokeObjectURL(initialUrl);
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
      const { dx, dy, dw, dh } = computeAvatarDrawGeometry(size, naturalSize.w, naturalSize.h, zoom, pan);

      // Draw the image clipped to a circle (common avatar UX).
      ctx.save();
      ctx.beginPath();
      ctx.arc(size / 2, size / 2, size / 2 - 6, 0, Math.PI * 2);
      ctx.closePath();
      ctx.clip();
      ctx.drawImage(img, dx, dy, dw, dh);
      ctx.restore();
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

  const exportAvatarAsFile = async (): Promise<File> => {
    const size = 256;
    const canvas = document.createElement('canvas');
    canvas.width = size;
    canvas.height = size;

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
    const { dx, dy, dw, dh } = computeAvatarDrawGeometry(size, naturalSize.w, naturalSize.h, zoom, pan);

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
    props.setError(null);
    props.setSuccess(null);
    try {
      const cropped = await exportAvatarAsFile();
      await AuthService.uploadAvatar(cropped);
      await refreshMe();
      toastSuccess(t('auth.avatarUpdated'));
      setAvatarFile(null);
      const url = avatarUrl();
      if (url) URL.revokeObjectURL(url);
      setAvatarUrl(null);
      setAvatarNaturalSize(null);
    } catch (e) {
      const msg = getAuthErrorMessage(e, 'Failed to upload avatar');
      props.setError(msg);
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
    props.setError(null);
    props.setSuccess(null);
  };

  const triggerAvatarFilePicker = () => fileInputEl?.click();

  return (
    <>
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
              <Button type="button" variant="outline" onClick={triggerAvatarFilePicker} disabled={avatarLoading()}>
                {t('auth.changeAvatar')}
              </Button>
              <Button variant="outline" onClick={logout}>
                {t('auth.logout')}
              </Button>
            </div>
          </div>

          {props.error ? <p class="text-sm text-destructive">{props.error}</p> : null}
          {props.successMsg ? <p class="text-sm text-green-600">{props.successMsg}</p> : null}
        </CardContent>
      </Card>

      <Dialog
        open={avatarDialogOpen()}
        onOpenChange={(open) => {
          setAvatarDialogOpen(open);
          if (!open) resetAvatarEditor();
        }}
      >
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
    </>
  );
}
