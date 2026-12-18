import { Show } from 'solid-js';
import { Image as ImageIcon, ImagePlus } from '@lucide/solid';
import { Button } from '@/components/ui/button';
import { RawImage } from '@/components/ui/raw-image';

type Props = {
  t: (key: string) => string;
  title?: string;
  disabled?: boolean;
  coverAssetId: string;
  onCoverAssetIdChange?: (next: string) => void;
  backdropAssetId: string;
  onBackdropAssetIdChange?: (next: string) => void;
  clearlogoAssetId: string;
  onClearlogoAssetIdChange?: (next: string) => void;
  coverValue?: string;
  backdropValue?: string;
  clearlogoValue?: string;
  onUploadCover?: () => void;
  onUploadBackdrop?: () => void;
  onUploadClearlogo?: () => void;
  uploadingCover?: boolean;
  uploadingBackdrop?: boolean;
  uploadingClearlogo?: boolean;
};

function parseAssetId(raw: string): number {
  const n = Number.parseInt(String(raw || '').trim(), 10);
  if (!Number.isFinite(n) || n <= 0) return 0;
  return Math.trunc(n);
}

function resolvePreviewUrl(rawValue: string | undefined, rawAssetId: string): string {
  const value = String(rawValue || '').trim();
  if (value) {
    if (/^\d+$/.test(value)) {
      return `/api/assets/${value}`;
    }
    if (value.startsWith('/') || /^https?:\/\//i.test(value)) {
      return value;
    }
  }

  const assetId = parseAssetId(rawAssetId);
  return assetId > 0 ? `/api/assets/${assetId}` : '';
}

export function MetadataAssetsEditor(props: Props) {
  const title = () => props.title ?? '';
  const disabled = () => props.disabled ?? false;
  const uploadingCover = () => props.uploadingCover ?? false;
  const uploadingBackdrop = () => props.uploadingBackdrop ?? false;
  const uploadingClearlogo = () => props.uploadingClearlogo ?? false;
  const coverPreviewUrl = () => resolvePreviewUrl(props.coverValue ?? '', props.coverAssetId);
  const backdropPreviewUrl = () => resolvePreviewUrl(props.backdropValue ?? '', props.backdropAssetId);
  const clearlogoPreviewUrl = () => resolvePreviewUrl(props.clearlogoValue ?? '', props.clearlogoAssetId);
  const clearlogoPlaceholder = () => String(title() || '').trim() || props.t('archive.titleField');

  return (
    <div class="rounded-md border overflow-hidden">
      <div class="relative h-40 sm:h-44">
        <div class="absolute inset-0 group/backdrop">
          <Show
            when={backdropPreviewUrl()}
            fallback={
              <div
                class="absolute inset-0 bg-muted"
                style={{
                  'background-image':
                    'radial-gradient(120% 90% at 100% 0%, rgba(148,163,184,0.28), transparent 55%), radial-gradient(120% 90% at 0% 100%, rgba(100,116,139,0.22), transparent 55%)',
                }}
              />
            }
          >
            <RawImage
              src={backdropPreviewUrl()}
              alt={props.t('archive.assetBackdropLabel')}
              class="absolute inset-0 h-full w-full object-cover"
            />
          </Show>
          <div class="absolute inset-0 bg-linear-to-r from-black/35 via-black/10 to-black/30" />
          <div class="absolute inset-x-0 bottom-0 h-28 bg-linear-to-t from-background/95 via-background/65 to-transparent" />
          <Button
            type="button"
            variant="outline"
            size="icon"
            onClick={props.onUploadBackdrop}
            disabled={disabled() || uploadingBackdrop() || !props.onUploadBackdrop}
            class="absolute right-3 top-3 z-20 h-8 w-8 rounded-full border-white/20 bg-background/85 p-0 shadow-xs backdrop-blur-xs opacity-0 pointer-events-none transition-opacity group-hover/backdrop:opacity-100 group-hover/backdrop:pointer-events-auto group-focus-within/backdrop:opacity-100 group-focus-within/backdrop:pointer-events-auto focus-visible:opacity-100 focus-visible:pointer-events-auto [@media(hover:none)]:opacity-100 [@media(hover:none)]:pointer-events-auto"
            title={props.t('archive.assetUploadBackdrop')}
          >
            <ImagePlus class="h-4 w-4" />
            <span class="sr-only">{props.t('archive.assetUploadBackdrop')}</span>
          </Button>
        </div>

        <div class="absolute left-4 bottom-4 z-10 group/cover">
          <div class="h-28 w-20 sm:h-32 sm:w-24 rounded-lg border-2 border-white/80 bg-muted/40 shadow-xl overflow-hidden flex items-center justify-center">
            <Show
              when={coverPreviewUrl()}
              fallback={<ImageIcon class="h-8 w-8 text-muted-foreground/80" />}
            >
              <RawImage
                src={coverPreviewUrl()}
                alt={props.t('archive.assetCoverLabel')}
                class="h-full w-full object-cover"
              />
            </Show>
          </div>
          <Button
            type="button"
            variant="outline"
            size="icon"
            onClick={props.onUploadCover}
            disabled={disabled() || uploadingCover() || !props.onUploadCover}
            class="absolute right-1.5 top-1.5 z-20 h-8 w-8 rounded-full border-white/20 bg-background/85 p-0 shadow-xs backdrop-blur-xs opacity-0 pointer-events-none transition-opacity group-hover/cover:opacity-100 group-hover/cover:pointer-events-auto group-focus-within/cover:opacity-100 group-focus-within/cover:pointer-events-auto focus-visible:opacity-100 focus-visible:pointer-events-auto [@media(hover:none)]:opacity-100 [@media(hover:none)]:pointer-events-auto"
            title={props.t('archive.assetUploadCover')}
          >
            <ImageIcon class="h-4 w-4" />
            <span class="sr-only">{props.t('archive.assetUploadCover')}</span>
          </Button>
        </div>

        <div class="absolute left-28 sm:left-32 right-4 bottom-6 z-10 h-24 sm:h-28 px-3 flex items-center justify-center rounded-md group/clearlogo">
          <Show
            when={clearlogoPreviewUrl()}
            fallback={
              <span class="max-w-full truncate text-sm sm:text-base font-semibold text-white/90 drop-shadow-xs">{clearlogoPlaceholder()}</span>
            }
          >
            <RawImage
              src={clearlogoPreviewUrl()}
              alt={props.t('archive.assetClearlogoLabel')}
              class="max-h-16 sm:max-h-20 max-w-full object-contain"
            />
          </Show>
          <Button
            type="button"
            variant="outline"
            size="icon"
            onClick={props.onUploadClearlogo}
            disabled={disabled() || uploadingClearlogo() || !props.onUploadClearlogo}
            class="absolute right-2 top-2 z-20 h-8 w-8 rounded-full border-white/20 bg-background/85 p-0 shadow-xs backdrop-blur-xs opacity-0 pointer-events-none transition-opacity group-hover/clearlogo:opacity-100 group-hover/clearlogo:pointer-events-auto group-focus-within/clearlogo:opacity-100 group-focus-within/clearlogo:pointer-events-auto focus-visible:opacity-100 focus-visible:pointer-events-auto [@media(hover:none)]:opacity-100 [@media(hover:none)]:pointer-events-auto"
            title={props.t('archive.assetUploadClearlogo')}
          >
            <ImageIcon class="h-4 w-4" />
            <span class="sr-only">{props.t('archive.assetUploadClearlogo')}</span>
          </Button>
        </div>
      </div>
    </div>
  );
}
