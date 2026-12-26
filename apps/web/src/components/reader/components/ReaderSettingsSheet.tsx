import { createMemo, createSignal, createTrackedEffect, For, onSettled } from 'solid-js';
import { ArchiveSearchTagBadge } from '@/components/archive/ArchiveSearchTagBadge';
import { Badge } from '@/components/ui/badge';
import { Button } from '@/components/ui/button';
import { Slider } from '@/components/ui/slider';
import {
  Sheet,
  SheetClose,
  SheetContent,
  SheetFooter,
  SheetHeader,
  SheetTitle,
  SheetTrigger,
} from '@/components/ui/sheet';
import { useLanguage } from '@/contexts/LanguageContext';
import { TagService } from '@/lib/services/tag-service';
import { stripNamespace } from '@/lib/utils/tag-utils';
import { cn } from '@/lib/utils/utils';
import { Settings, Check, ZoomIn, ZoomOut, RotateCcw } from '@lucide/solid';
import { useNavigate } from '@solidjs/router';
import type { ArchiveMetadata } from '@/types/archive';

export type ReaderSettingButton = {
  key: string;
  label: string;
  icon: any;
  active: boolean;
  disabled: boolean;
  onClick: () => void;
  tooltip: string;
};

export type ReaderMediaSourceOption = {
  value: number;
  label: string;
};

export type ReaderZoomControls = {
  scale: number;
  min: number;
  max: number;
  onZoomIn: () => void;
  onZoomOut: () => void;
  onResetZoom: () => void;
};

export function ReaderSettingsSheet(props: {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  archiveTitle: string;
  archiveMetadata: ArchiveMetadata | null;
  metadataTags: string[];
  id: string | null;
  onNavigateToArchive: () => void;
  settingButtons: ReaderSettingButton[];
  autoPlayMode: boolean;
  autoPlayInterval: number;
  onAutoPlayIntervalChange: (seconds: number) => void;
  mediaSourceOptions?: ReaderMediaSourceOption[];
  activeMediaSourceIndex?: number;
  onMediaSourceChange?: (value: number) => void;
  subtitleOptions?: ReaderMediaSourceOption[];
  activeSubtitleIndexes?: number[];
  onSubtitleChange?: (value: number) => void;
  lyricsOptions?: ReaderMediaSourceOption[];
  activeLyricsIndexes?: number[];
  onLyricsChange?: (value: number) => void;
  zoom?: ReaderZoomControls | null;
  t: (key: string) => string;
}) {
  const navigate = useNavigate();
  const lang = useLanguage();
  const language = () => lang.language;
  const t = (key: string) => props.t(key);
  const [isNarrowScreen, setIsNarrowScreen] = createSignal(false);
  const [tagTranslationMap, setTagTranslationMap] = createSignal<Record<string, string>>({});

  onSettled(() => {
    if (typeof window === 'undefined') return;
    const mql = window.matchMedia('(max-width: 639px)');
    const onChange = (event: MediaQueryListEvent) => setIsNarrowScreen(event.matches);
    setIsNarrowScreen(mql.matches);
    mql.addEventListener('change', onChange);
    return () => mql.removeEventListener('change', onChange);
  });

  createTrackedEffect(() => {
    const open = props.open;
    const id = props.id;
    const currentLanguage = language();
    if (!open || !id) return;
    let cancelled = false;
    void TagService.getTranslations(currentLanguage, id)
      .then((map) => {
        if (!cancelled) setTagTranslationMap(map || {});
      })
      .catch(() => {
        if (!cancelled) setTagTranslationMap({});
      });
    return () => {
      cancelled = true;
    };
  });

  const tagReverseMap = createMemo(() => {
    const reverse: Record<string, string> = {};
    for (const [canonical, translated] of Object.entries(tagTranslationMap() || {})) {
      const translatedText = (translated || '').trim();
      if (!translatedText) continue;
      const idx = canonical.indexOf(':');
      if (idx > 0) {
        const namespace = canonical.slice(0, idx);
        reverse[`${namespace}:${translatedText}`] = canonical;
      } else {
        reverse[translatedText] = canonical;
      }
    }
    return reverse;
  });

  const toCanonicalTag = (displayFullTag: string) => tagReverseMap()[displayFullTag] || displayFullTag;

  const handleTagClick = (displayFullTag: string) => {
    const canonical = toCanonicalTag(displayFullTag);
    const q = canonical.includes(':') ? canonical : stripNamespace(canonical);
    const trimmed = q.trim();
    if (!trimmed) return;
    const exactQuery = trimmed.endsWith('$') ? trimmed : `${trimmed}$`;
    props.onOpenChange(false);
    navigate(`/?q=${encodeURIComponent(exactQuery)}`);
  };

  const renderTag = (tag: string, index: number) => {
    const canonical = toCanonicalTag(tag);
    return (
      <ArchiveSearchTagBadge
        displayFullTag={tag}
        canonicalFullTag={canonical}
        class="max-w-[240px]"
        onClick={() => handleTagClick(tag)}
      />
    );
  };

  return (
    <Sheet open={props.open} onOpenChange={props.onOpenChange}>
      <SheetTrigger asChild>
        <Button
          variant="ghost"
          size="sm"
          class={`
            rounded-full h-11 w-11 p-1
            transition-all duration-150 ease-out
            hover:scale-110 active:scale-95
            text-foreground/70 hover:text-foreground hover:bg-white/30 hover:border hover:border-white/60
            will-change-transform
          `}
          title={t('reader.settings')}
          aria-label={t('reader.settings')}
        >
          <Settings class="h-4 w-4" />
        </Button>
      </SheetTrigger>
      <SheetContent
        side={isNarrowScreen() ? 'bottom' : 'right'}
        class={
          isNarrowScreen()
            ? 'flex flex-col max-h-[85vh] rounded-t-xl border-x-0 px-4! pt-3! pb-[calc(env(safe-area-inset-bottom)+1rem)]!'
            : 'flex flex-col max-w-sm p-5! sm:p-6!'
        }
      >
        {isNarrowScreen() && <div class="mx-auto mb-1 h-1.5 w-12 rounded-full bg-muted" />}
        <SheetHeader class="space-y-3 text-left">
          <div class="flex items-center gap-2.5">
            <Settings class="h-5 w-5 shrink-0 text-muted-foreground" />
            <div class="flex flex-col">
              <SheetTitle class="text-base">{t('reader.settings')}</SheetTitle>
              {props.archiveTitle ? (
                <div class="max-w-[240px] truncate text-xs text-muted-foreground">{props.archiveTitle}</div>
              ) : null}
            </div>
          </div>
        </SheetHeader>

        <div class="mt-4 flex-1 space-y-4 overflow-y-auto pr-1">
          {props.archiveMetadata ? (
            <div class="space-y-3 rounded-xl border border-border/60 bg-muted/20 p-4">
              <div class="flex items-center justify-between gap-2">
                <span class="text-sm font-medium">{t('archive.summary')}</span>
                <Button
                  type="button"
                  variant="outline"
                  size="sm"
                  class="h-8 rounded-lg px-3"
                  disabled={!props.id}
                  onClick={props.onNavigateToArchive}
                >
                  {t('archive.details')}
                </Button>
              </div>
              <div class="text-xs leading-relaxed text-muted-foreground whitespace-pre-wrap line-clamp-4">
                {props.archiveMetadata.description ? props.archiveMetadata.description : t('archive.noSummary')}
              </div>
              <div class="space-y-2">
                <span class="text-sm font-medium">{t('archive.tags')}</span>
                {props.metadataTags.length > 0 ? (
                  <div class="flex flex-wrap gap-1.5 max-h-28 overflow-y-auto overflow-x-hidden pb-1 pr-1">
                    <For each={props.metadataTags.slice(0, 10)}>
                      {(tag, index) => renderTag(tag, index())}
                    </For>
                    {props.metadataTags.length > 10 ? (
                      <Badge variant="secondary" class="text-xs whitespace-nowrap">
                        +{props.metadataTags.length - 10}
                      </Badge>
                    ) : null}
                  </div>
                ) : (
                  <div class="text-xs text-muted-foreground">{t('archive.noTags')}</div>
                )}
              </div>
            </div>
          ) : null}

          <div class="flex flex-col gap-2.5">
            <For each={props.settingButtons}>
              {(setting) => {
                const Icon = setting.icon;
                const borderClass = () =>
                  setting.active
                    ? 'border-primary/70 bg-primary/10 text-primary'
                    : 'border-border/70 bg-background/90 text-foreground hover:border-foreground/50 hover:bg-accent/30';
                const disabledClass = () =>
                  setting.disabled
                    ? 'opacity-55 cursor-not-allowed hover:border-border/70 hover:bg-background/90'
                    : '';

                return (
                  <Button
                    variant="ghost"
                    size="sm"
                    onClick={setting.onClick}
                    disabled={setting.disabled}
                    title={setting.tooltip}
                    aria-pressed={setting.active ? 'true' : 'false'}
                    class={`
                      flex items-center w-full gap-3 rounded-xl border px-3.5 py-3 text-left text-sm font-medium
                      transition-colors duration-150 hover:shadow-xs
                      ${borderClass()}
                      ${disabledClass()}
                    `}
                  >
                    <Icon
                      class={`h-5 w-5 shrink-0 ${
                        setting.disabled
                          ? 'text-muted-foreground/50'
                          : setting.active
                            ? 'text-primary'
                            : 'text-muted-foreground'
                      }`}
                    />
                    <span class="flex-1">{setting.label}</span>
                    <span
                      class={`h-2.5 w-2.5 rounded-full ${
                        setting.disabled
                          ? 'bg-muted-foreground/25'
                          : setting.active
                            ? 'bg-primary'
                            : 'bg-muted-foreground/35'
                      }`}
                      aria-hidden="true"
                    />
                  </Button>
                );
              }}
            </For>
          </div>

          {props.zoom ? (
            <div class="space-y-3 rounded-xl border border-border/60 bg-muted/20 p-4">
              <div class="flex items-center justify-between">
                <span class="text-sm font-medium">{t('reader.zoom')}</span>
                <span class="text-sm tabular-nums text-muted-foreground">{Math.round(props.zoom.scale * 100)}%</span>
              </div>
              <div class="flex items-center gap-2">
                <Button
                  type="button"
                  variant="outline"
                  size="sm"
                  class="flex-1 rounded-lg"
                  disabled={props.zoom.scale <= props.zoom.min}
                  onClick={props.zoom.onZoomOut}
                  title={t('reader.zoomOut')}
                  aria-label={t('reader.zoomOut')}
                >
                  <ZoomOut class="h-4 w-4" />
                </Button>
                <Button
                  type="button"
                  variant="outline"
                  size="sm"
                  class="flex-1 rounded-lg"
                  disabled={props.zoom.scale >= props.zoom.max}
                  onClick={props.zoom.onZoomIn}
                  title={t('reader.zoomIn')}
                  aria-label={t('reader.zoomIn')}
                >
                  <ZoomIn class="h-4 w-4" />
                </Button>
                <Button
                  type="button"
                  variant="outline"
                  size="sm"
                  class="flex-1 rounded-lg"
                  onClick={props.zoom.onResetZoom}
                  title={t('reader.resetZoom')}
                  aria-label={t('reader.resetZoom')}
                >
                  <RotateCcw class="h-4 w-4" />
                </Button>
              </div>
            </div>
          ) : null}

          {props.autoPlayMode && (
            <div class="space-y-3 rounded-xl border border-border/60 bg-muted/20 p-4">
              <div class="flex items-center justify-between">
                <span class="text-sm font-medium">{t('reader.pageInterval')}</span>
                <span class="text-sm text-muted-foreground">
                  {t('reader.secondsValue').replace('{seconds}', String(props.autoPlayInterval))}
                </span>
              </div>
              <Slider
                value={[props.autoPlayInterval]}
                onValueChange={(value: number[]) => props.onAutoPlayIntervalChange(value[0])}
                max={10}
                min={1}
                step={1}
                class="w-full"
              />
            </div>
          )}

          {isNarrowScreen() && props.mediaSourceOptions && props.mediaSourceOptions.length > 1 ? (
            <div class="space-y-3 rounded-xl border border-border/60 bg-muted/20 p-4">
              <div class="flex items-center justify-between gap-2">
                <span class="text-sm font-medium">{t('reader.source')}</span>
                <span class="text-xs text-muted-foreground">
                  {(props.activeMediaSourceIndex ?? 0) + 1}/{props.mediaSourceOptions.length}
                </span>
              </div>
              <div class="flex flex-wrap gap-2">
                <For each={props.mediaSourceOptions}>
                  {(option) => (
                    <Button
                      type="button"
                      variant={props.activeMediaSourceIndex === option.value ? 'default' : 'outline'}
                      size="sm"
                      class="rounded-lg"
                      onClick={() => props.onMediaSourceChange?.(option.value)}
                    >
                      <span class="max-w-[14rem] truncate">{option.label}</span>
                    </Button>
                  )}
                </For>
              </div>
            </div>
          ) : null}

          {isNarrowScreen() && props.subtitleOptions && props.subtitleOptions.length > 0 ? (
            <div class="space-y-3 rounded-xl border border-border/60 bg-muted/20 p-4">
              <div class="flex items-center justify-between gap-2">
                <span class="text-sm font-medium">{t('reader.subtitle')}</span>
                <span class="text-xs text-muted-foreground">
                  {(props.activeSubtitleIndexes?.length ?? 0) > 0 ? `${props.activeSubtitleIndexes?.length || 0}/${props.subtitleOptions.length}` : t('reader.off')}
                </span>
              </div>
              <div class="flex flex-wrap gap-2">
                <For each={props.subtitleOptions}>
                  {(option) => {
                    const isSelected = () => (props.activeSubtitleIndexes ?? []).includes(option.value);
                    return (
                      <Button
                        type="button"
                        variant={isSelected() ? 'default' : 'outline'}
                        size="sm"
                        class="rounded-lg"
                        onClick={() => props.onSubtitleChange?.(option.value)}
                      >
                        <Check class={cn("w-3 h-3 mr-1", isSelected() ? "opacity-100" : "opacity-0")} />
                        <span class="max-w-[14rem] truncate">{option.label}</span>
                      </Button>
                    );
                  }}
                </For>
              </div>
            </div>
          ) : null}

          {isNarrowScreen() && props.lyricsOptions && props.lyricsOptions.length > 0 ? (
            <div class="space-y-3 rounded-xl border border-border/60 bg-muted/20 p-4">
              <div class="flex items-center justify-between gap-2">
                <span class="text-sm font-medium">{t('reader.lyrics')}</span>
                <span class="text-xs text-muted-foreground">
                  {(props.activeLyricsIndexes?.length ?? 0) > 0
                    ? `${props.activeLyricsIndexes?.length || 0}/${props.lyricsOptions.length}`
                    : t('reader.lyricsOff')}
                </span>
              </div>
              <div class="flex flex-wrap gap-2">
                <For each={props.lyricsOptions}>
                  {(option) => {
                    const isSelected = () => (props.activeLyricsIndexes ?? []).includes(option.value);
                    return (
                      <Button
                        type="button"
                        variant={isSelected() ? 'default' : 'outline'}
                        size="sm"
                        class="rounded-lg"
                        onClick={() => props.onLyricsChange?.(option.value)}
                      >
                        <Check class={cn("w-3 h-3 mr-1", isSelected() ? "opacity-100" : "opacity-0")} />
                        <span class="max-w-[14rem] truncate">{option.label}</span>
                      </Button>
                    );
                  }}
                </For>
              </div>
            </div>
          ) : null}
        </div>

        <SheetFooter class="mt-5 border-t border-border/60 pt-4">
          <SheetClose asChild>
            <Button variant="outline" class="w-full justify-center rounded-xl">
              {t('common.close')}
            </Button>
          </SheetClose>
        </SheetFooter>
      </SheetContent>
    </Sheet>
  );
}
