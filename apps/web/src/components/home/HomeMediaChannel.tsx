import { For, Show, createMemo, createSignal, createTrackedEffect, onSettled } from 'solid-js';
import { Check, Eye, Film, Heart, Square } from '@lucide/solid';
import { FeedPreviewPlaceholder } from '@/components/home/HomeFeedLoading';
import { HomeMediaItemMenu } from '@/components/home/HomeMediaItemMenu';
import { useArchivePreviewFeed } from '@/components/home/useArchivePreviewFeed';
import { Button } from '@/components/ui/button';
import { Spinner } from '@/components/ui/spinner';
import { MemoizedImage } from '@/components/reader/components/MemoizedMedia';
import { useLanguage } from '@/contexts/LanguageContext';
import { ArchiveService, type PageInfo } from '@/lib/services/archive-service';
import { getArchiveAssetId, getCoverAssetId } from '@/lib/utils/archive-assets';
import {
  computeChannelPreviewLayout,
  DEFAULT_CHANNEL_ASPECT_RATIO,
  type ChannelPreviewLayoutItem,
} from '@/lib/utils/channel-preview-layout';
import { buildExactTagSearchQuery, parseTags, stripNamespace } from '@/lib/utils/tag-utils';
import { cn } from '@/lib/utils/utils';
import type { Archive } from '@/types/archive';
import type { Tankoubon } from '@/types/tankoubon';

const CHANNEL_PREVIEW_LIMIT = 9;
const CHANNEL_PREVIEW_SOURCE_SCAN_LIMIT = 24;
const CHANNEL_PREVIEW_INTERSECTION_MARGIN = '0px 0px';
const CHANNEL_PREVIEW_INSERT_TIMEOUT_MS = 1200;
const channelPreviewAspectRatioCache = new Map<string, number>();
const channelPreviewMediaWarmCache = new Set<string>();
const CHANNEL_PREVIEW_FILE_PARAMS = {
  limit: CHANNEL_PREVIEW_SOURCE_SCAN_LIMIT,
  offset: 0,
  include_metadata: true,
} as const;

function getChannelPreviewAspectRatioCacheKey(archiveId: string, pageKey: string): string {
  return `${archiveId}|${pageKey}`;
}

type HomeMediaChannelProps = {
  items: Array<Archive | Tankoubon>;
  selectionMode: boolean;
  selectedArchiveIds: Set<string>;
  selectedTankoubonIds: Set<string>;
  onRequestEnterSelection: () => void;
  onToggleArchiveSelect: (id: string, selected: boolean) => void;
  onToggleTankoubonSelect: (id: string, selected: boolean) => void;
};

type ChannelTag = {
  canonical: string;
  label: string;
};

type ChannelPreviewItem = {
  alt: string;
  aspectRatio: number;
  id: string;
  mediaKind: 'image' | 'video' | 'video-poster';
  measurementKey: string;
  posterSrc?: string;
  src: string;
};

type ChannelPreviewSource = {
  id: string;
  label: string;
  mediaKind: ChannelPreviewItem['mediaKind'];
  pageKey: string;
  posterSrc?: string;
  src: string;
};

type HomeMediaChannelCardProps = {
  description: string;
  detailPath: string;
  id: string;
  isFavorite: boolean;
  isNew?: boolean;
  progress?: number;
  rawTags: string;
  readerTargetId?: string;
  previewArchiveId?: string;
  contentMeta: string;
  contentWidth: number;
  selectionMode: boolean;
  selected: boolean;
  thumbnailAssetId?: number;
  coverPreviewUrl?: string;
  title: string;
  type: 'archive' | 'tankoubon';
  onToggleSelected: (selected: boolean) => void;
  onRequestEnterSelection: () => void;
};

function isTankoubonItem(item: Archive | Tankoubon): item is Tankoubon {
  return 'tankoubon_id' in item;
}

function extractAuthor(tags: string, fallback: string): string {
  const artistTag = parseTags(tags).find((tag) => tag.trim().toLowerCase().startsWith('artist:'));
  if (!artistTag) return fallback;
  const label = stripNamespace(artistTag).trim();
  return label || fallback;
}

function buildChannelTags(rawTags: string): ChannelTag[] {
  return parseTags(rawTags)
    .filter((tag) => {
      const namespace = tag.split(':', 1)[0]?.trim().toLowerCase() || '';
      return namespace !== 'artist';
    })
    .slice(0, 10)
    .map((tag) => ({
      canonical: tag,
      label: `#${stripNamespace(tag).replace(/\s+/g, '')}`,
    }));
}

function getAuthorInitial(author: string): string {
  const trimmed = author.trim();
  if (!trimmed) return '?';
  return Array.from(trimmed)[0]?.toUpperCase() || '?';
}

function getPagePreviewMedia(page: PageInfo): { mediaKind: ChannelPreviewItem['mediaKind']; posterSrc?: string; src: string } | null {
  const pageMetadata = ArchiveService.getPageDisplayMetadata(page);
  const pageUrl = ArchiveService.getResolvedPageUrl(page);
  const posterSrc = pageMetadata?.thumb?.trim() || '';
  if (page.type === 'video') {
    if (posterSrc) {
      return {
        mediaKind: 'video-poster',
        posterSrc,
        src: posterSrc,
      };
    }
    if (!pageUrl.trim()) return null;
    return {
      mediaKind: 'video',
      src: pageUrl.trim(),
    };
  }
  if (page.type === 'image' && pageUrl.trim()) {
    return {
      mediaKind: 'image',
      posterSrc: posterSrc || undefined,
      src: posterSrc || pageUrl.trim(),
    };
  }
  if (posterSrc) {
    return {
      mediaKind: 'image',
      posterSrc,
      src: posterSrc,
    };
  }
  return null;
}

async function loadChannelPreviewSources(archiveId: string): Promise<ChannelPreviewSource[]> {
  const result = await ArchiveService.getFiles(archiveId, CHANNEL_PREVIEW_FILE_PARAMS);
  return result.pages
    .flatMap((page, index) => {
      const media = getPagePreviewMedia(page);
      if (!media) return [];
      const pageKey = ArchiveService.getPagePrimaryKey(page) || String(index);
      return [{
        id: `${archiveId}:${pageKey}`,
        label: page.title || '',
        mediaKind: media.mediaKind,
        pageKey,
        posterSrc: media.posterSrc,
        src: media.src,
      }];
    })
    .slice(0, CHANNEL_PREVIEW_LIMIT);
}

function preloadChannelPreviewImage(src: string): Promise<void> {
  if (!src) return Promise.resolve();
  if (channelPreviewMediaWarmCache.has(src)) return Promise.resolve();

  return new Promise((resolve) => {
    const image = new Image();
    let settled = false;

    const finish = () => {
      if (settled) return;
      settled = true;
      image.onload = null;
      image.onerror = null;
      resolve();
    };

    const markLoaded = () => {
      channelPreviewMediaWarmCache.add(src);
      finish();
    };

    image.onload = () => {
      if (typeof image.decode !== 'function') {
        markLoaded();
        return;
      }
      void image.decode().then(markLoaded).catch(markLoaded);
    };
    image.onerror = finish;
    image.src = src;

    if (image.complete) {
      if (typeof image.decode !== 'function') {
        markLoaded();
        return;
      }
      void image.decode().then(markLoaded).catch(markLoaded);
    }
  });
}

function ChannelPreviewTile(props: {
  item: ChannelPreviewItem;
  onMeasure: (cacheKey: string, aspectRatio: number) => void;
  onVideoReady: (id: string) => void;
  videoReady: boolean;
  class?: string;
  style?: any;
}) {
  return (
    <div
      class={cn('channel-layout-tile relative flex h-full items-center justify-center overflow-hidden bg-muted', props.class)}
      data-ready={props.item.mediaKind === 'video' ? String(props.videoReady || Boolean(props.item.posterSrc)) : 'true'}
      style={props.style}
    >
      {props.item.mediaKind === 'video' ? (
        <>
          {!props.videoReady && !props.item.posterSrc ? (
            <div class="pointer-events-none absolute inset-0 z-10 flex items-center justify-center bg-muted/85 text-muted-foreground">
              <Film class="h-8 w-8" />
            </div>
          ) : null}
          <video
            src={props.item.src}
            poster={props.item.posterSrc || undefined}
            class="block h-full w-auto max-w-none"
            muted
            loop
            playsinline
            preload="metadata"
            onLoadedMetadata={(event) => {
              const video = event.currentTarget;
              const naturalWidth = video.videoWidth;
              const naturalHeight = video.videoHeight;
              if (!naturalWidth || !naturalHeight) return;
              props.onMeasure(props.item.measurementKey, naturalWidth / naturalHeight);
            }}
            onLoadedData={() => {
              props.onVideoReady(props.item.id);
            }}
          />
        </>
      ) : (
        <>
          <MemoizedImage
            src={props.item.src}
            alt={props.item.alt}
            class="block h-full w-auto max-w-none"
            decoding="async"
            fetchPriority="low"
            loading="lazy"
            draggable={false}
            onLoad={(event: Event & { currentTarget: HTMLImageElement }) => {
              const image = event.currentTarget;
              const naturalWidth = image.naturalWidth || image.width;
              const naturalHeight = image.naturalHeight || image.height;
              if (!naturalWidth || !naturalHeight) return;
              props.onMeasure(props.item.measurementKey, naturalWidth / naturalHeight);
            }}
          />
          {props.item.mediaKind === 'video-poster' ? (
            <div class="pointer-events-none absolute right-3 top-3 rounded-full bg-black/55 p-2 text-white shadow-xs backdrop-blur-xs">
              <Film class="h-4 w-4" />
            </div>
          ) : null}
        </>
      )}
    </div>
  );
}

function ChannelPreviewMedia(props: {
  contentWidth: number;
  emptyLabel: string;
  items: ChannelPreviewItem[];
  loading: boolean;
  onMeasure: (cacheKey: string, aspectRatio: number) => void;
  placeholderVisible: boolean;
}) {
  const [videoReadyMap, setVideoReadyMap] = createSignal<Record<string, boolean>>({});
  const itemIdsKey = createMemo(() => props.items.map((item) => item.id).join('|'));

  createTrackedEffect(() => {
    itemIdsKey();
    setVideoReadyMap({});
  });

  const effectiveWidth = createMemo(() => Math.max(props.contentWidth, 320));
  const layout = createMemo(() => (
    computeChannelPreviewLayout<ChannelPreviewItem & ChannelPreviewLayoutItem>(props.items, effectiveWidth())
  ));

  const handleVideoReady = (id: string) => {
    setVideoReadyMap((current) => {
      if (current[id]) return current;
      return {
        ...current,
        [id]: true,
      };
    });
  };

  const renderLayout = () => {
    if (props.items.length === 0) {
      return (
        <div class="flex aspect-16/10 w-full items-center justify-center bg-muted px-4 text-center text-sm text-muted-foreground">
          {props.loading ? <Spinner size="sm" /> : props.emptyLabel}
        </div>
      );
    }

    const currentLayout = layout();
    if (currentLayout.kind === 'single') {
      return (
        <div
          class="channel-layout-single flex w-full items-center justify-center overflow-hidden bg-muted"
          style={{
            height: `${currentLayout.heroHeight}px`,
          }}
        >
          <ChannelPreviewTile
            item={currentLayout.hero}
            onMeasure={props.onMeasure}
            onVideoReady={handleVideoReady}
            videoReady={Boolean(videoReadyMap()[currentLayout.hero.id])}
            style={{ width: '100%' }}
          />
        </div>
      );
    }

    if (currentLayout.kind === 'rows') {
      return (
        <div class="channel-layout-stack flex max-h-[460px] w-full flex-col gap-px overflow-hidden bg-border">
          <For each={currentLayout.rows}>
            {(row) => (
              <div
                class="channel-layout-row flex gap-px"
                style={{
                  height: `${row.height}px`,
                }}
              >
                <For each={row.items}>
                  {(item) => (
                    <ChannelPreviewTile
                      item={item}
                      class="shrink-0"
                      onMeasure={props.onMeasure}
                      onVideoReady={handleVideoReady}
                      videoReady={Boolean(videoReadyMap()[item.id])}
                      style={{ width: `${item.width}px` }}
                    />
                  )}
                </For>
              </div>
            )}
          </For>
        </div>
      );
    }

    if (currentLayout.kind === 'hero-side') {
      return (
        <div
          class="channel-layout-split grid max-h-[460px] w-full gap-px overflow-hidden bg-border"
          style={{
            'grid-template-columns': `${currentLayout.heroWidth}px ${Math.max(0, effectiveWidth() - currentLayout.heroWidth - 1)}px`,
            height: `${currentLayout.totalHeight}px`,
          }}
        >
          <ChannelPreviewTile
            item={currentLayout.hero}
            onMeasure={props.onMeasure}
            onVideoReady={handleVideoReady}
            videoReady={Boolean(videoReadyMap()[currentLayout.hero.id])}
            style={{ width: `${currentLayout.heroWidth}px` }}
          />
          <div class="channel-layout-stack flex flex-col gap-px overflow-hidden">
            <For each={currentLayout.rows}>
              {(row) => (
                <div
                  class="channel-layout-row flex gap-px"
                  style={{
                    height: `${row.height}px`,
                  }}
                >
                  <For each={row.items}>
                    {(item) => (
                      <ChannelPreviewTile
                        item={item}
                        class="shrink-0"
                        onMeasure={props.onMeasure}
                        onVideoReady={handleVideoReady}
                        videoReady={Boolean(videoReadyMap()[item.id])}
                        style={{ width: `${item.width}px` }}
                      />
                    )}
                  </For>
                </div>
              )}
            </For>
          </div>
        </div>
      );
    }

    return (
      <div class="channel-layout-stack flex max-h-[460px] w-full flex-col gap-px overflow-hidden bg-border">
        <div
          class="channel-layout-single flex"
          style={{
            height: `${currentLayout.heroHeight}px`,
          }}
        >
          <ChannelPreviewTile
            item={currentLayout.hero}
            onMeasure={props.onMeasure}
            onVideoReady={handleVideoReady}
            videoReady={Boolean(videoReadyMap()[currentLayout.hero.id])}
            style={{ width: '100%' }}
          />
        </div>
        <For each={currentLayout.rows}>
          {(row) => (
            <div
              class="channel-layout-row flex gap-px"
              style={{
                height: `${row.height}px`,
              }}
            >
              <For each={row.items}>
                {(item) => (
                  <ChannelPreviewTile
                    item={item}
                    class="shrink-0"
                    onMeasure={props.onMeasure}
                    onVideoReady={handleVideoReady}
                    videoReady={Boolean(videoReadyMap()[item.id])}
                    style={{ width: `${item.width}px` }}
                  />
                )}
              </For>
            </div>
          )}
        </For>
      </div>
    );
  };

  return (
    <Show
      when={!props.placeholderVisible}
      fallback={<FeedPreviewPlaceholder class="aspect-16/10 w-full rounded-none" />}
    >
      <div class="channel-layout-shell feed-media-fade w-full">
        {renderLayout()}
      </div>
    </Show>
  );
}

function HomeMediaChannelCard(props: HomeMediaChannelCardProps) {
  const { t } = useLanguage();
  const [previewLayoutVersion, setPreviewLayoutVersion] = createSignal(0);
  const [contentExpanded, setContentExpanded] = createSignal(false);
  const [previewGateOpen, setPreviewGateOpen] = createSignal(false);
  let layoutFlushFrame: number | null = null;
  const {
    items: previewSources,
    loading: previewLoading,
    ready: previewReady,
    targetRef: previewRef,
  } = useArchivePreviewFeed<ChannelPreviewSource, HTMLButtonElement>({
    get archiveId() {
      return props.previewArchiveId;
    },
    eager: false,
    get enabled() {
      return Boolean(props.previewArchiveId);
    },
    loaderKey: 'channel-preview',
    loadItems: loadChannelPreviewSources,
    rootMargin: CHANNEL_PREVIEW_INTERSECTION_MARGIN,
  });
  const previewGateSignature = createMemo(() => (
    previewSources()
      .map((item) => `${item.id}:${item.mediaKind}:${item.src}:${item.posterSrc || ''}`)
      .join('|')
  ));
  const coverPreviewItem = (): ChannelPreviewItem | null => {
    const src = props.coverPreviewUrl?.trim() || '';
    if (!src) return null;
    const measurementKey = getChannelPreviewAspectRatioCacheKey(props.id, 'cover');
    return {
      alt: props.title,
      aspectRatio: channelPreviewAspectRatioCache.get(measurementKey) || DEFAULT_CHANNEL_ASPECT_RATIO,
      id: `${props.id}:cover`,
      mediaKind: 'image',
      measurementKey,
      src,
    };
  };
  const hasCoverPreview = () => Boolean(coverPreviewItem());
  const previewWarmupSources = createMemo(() => (
    previewSources()
      .filter((item) => item.mediaKind !== 'video')
      .map((item) => item.src)
  ));

  const handleMeasurePreview = (cacheKey: string, aspectRatio: number) => {
    const normalized = Number.isFinite(aspectRatio) && aspectRatio > 0
      ? aspectRatio
      : DEFAULT_CHANNEL_ASPECT_RATIO;

    const current = channelPreviewAspectRatioCache.get(cacheKey) ?? DEFAULT_CHANNEL_ASPECT_RATIO;
    if (Math.abs(current - normalized) < 0.01) return;
    channelPreviewAspectRatioCache.set(cacheKey, normalized);
    if (layoutFlushFrame != null) return;
    layoutFlushFrame = window.requestAnimationFrame(() => {
      layoutFlushFrame = null;
      setPreviewLayoutVersion((value) => value + 1);
    });
  };

  onSettled(() => {
    return () => {
      if (layoutFlushFrame == null) return;
      window.cancelAnimationFrame(layoutFlushFrame);
    };
  });

  createTrackedEffect(() => {
    void [props.previewArchiveId, previewGateSignature()];
    setPreviewGateOpen(false);
  });

  createTrackedEffect(() => {
    let cancelled = false;
    const ready = previewReady();
    const warmupSources = previewWarmupSources();
    if (!ready) {
      return () => {
        cancelled = true;
      };
    }

    if (warmupSources.length === 0) {
      setPreviewGateOpen(true);
      return () => {
        cancelled = true;
      };
    }

    let gateOpened = false;
    const openGate = () => {
      if (cancelled || gateOpened) return;
      gateOpened = true;
      setPreviewGateOpen(true);
    };

    const timeoutId = window.setTimeout(openGate, CHANNEL_PREVIEW_INSERT_TIMEOUT_MS);
    const preloadTasks = warmupSources.map((src) => preloadChannelPreviewImage(src));

    void Promise.all(preloadTasks)
      .then(openGate)
      .catch(openGate)
      .finally(() => {
        window.clearTimeout(timeoutId);
      });

    return () => {
      cancelled = true;
      window.clearTimeout(timeoutId);
    };
  });

  return (
    <HomeMediaItemMenu
      id={props.id}
      type={props.type}
      title={props.title}
      description={props.description}
      tags={props.rawTags}
      thumbnailAssetId={props.thumbnailAssetId}
      readerTargetId={props.readerTargetId}
      isFavorite={props.isFavorite}
      isNew={props.isNew ?? false}
      progress={props.progress}
      selectable
      selectionMode={props.selectionMode}
      selected={props.selected}
      onToggleSelect={props.onToggleSelected}
      onRequestEnterSelection={props.onRequestEnterSelection}
      children={(state) => {
        const author = () => extractAuthor(state.displayTags, props.type === 'archive' ? t('home.unknownArtist') : t('tankoubon.collection'));
        const tags = () => buildChannelTags(state.displayTags);
        const contentText = () => [state.displayTitle.trim(), state.displayDescription.trim()].filter(Boolean).join('\n\n');
        const canToggleContent = () => {
          const text = contentText();
          return text.length > 180 || text.includes('\n');
        };
        const previewItems = (): ChannelPreviewItem[] => {
          previewLayoutVersion();
          const archiveId = props.previewArchiveId;
          if (!archiveId) {
            const cover = coverPreviewItem();
            return cover ? [cover] : [];
          }
          return previewSources().map((item, index) => {
            const measurementKey = getChannelPreviewAspectRatioCacheKey(archiveId, item.pageKey);
            return {
              alt: item.label || `${state.displayTitle || author()} ${index + 1}`,
              aspectRatio: channelPreviewAspectRatioCache.get(measurementKey) || DEFAULT_CHANNEL_ASPECT_RATIO,
              id: item.id,
              mediaKind: item.mediaKind,
              measurementKey,
              posterSrc: item.posterSrc,
              src: item.src,
            };
          });
        };
        const visiblePreviewItems = () => (previewGateOpen() || hasCoverPreview()) ? previewItems() : [];
        const showPreviewPlaceholder = () => !hasCoverPreview() && Boolean(props.previewArchiveId) && (!previewReady() || (previewItems().length > 0 && !previewGateOpen()));

        return (
          <article
            class={cn('feed-card-enter px-1 py-2', props.selected && 'rounded-3xl bg-primary/6 dark:bg-primary/10')}
            onContextMenu={state.handleContextMenu}
          >
            <div class="flex items-end gap-3">
              <div class="flex h-10 w-10 shrink-0 items-center justify-center rounded-full bg-sky-100 text-sm font-semibold text-sky-700 dark:bg-sky-950/60 dark:text-sky-300">
                {getAuthorInitial(author())}
              </div>

              <div class="min-w-0 flex-1">
                <div
                  class={cn(
                    'group relative w-full overflow-hidden rounded-[1.75rem] rounded-bl-md border border-border/70 bg-card/95 text-card-foreground shadow-[0_16px_40px_hsl(var(--foreground)/0.08)] backdrop-blur-sm transition-[background-color,border-color,box-shadow] duration-200 dark:bg-card/88 dark:shadow-[0_20px_48px_hsl(220_40%_2%/0.35)]',
                    props.selected && 'ring-2 ring-primary/30'
                  )}
                >
                  <div class="pointer-events-none absolute right-3 top-3 z-10 opacity-0 transition-opacity duration-150 group-hover:opacity-100 group-focus-within:opacity-100">
                    <div class="pointer-events-auto flex items-center gap-2 rounded-full border border-border/60 bg-background/88 px-2 py-1 text-foreground shadow-[0_10px_28px_hsl(var(--foreground)/0.12)] backdrop-blur-md dark:bg-background/78 dark:shadow-[0_14px_30px_hsl(220_40%_2%/0.42)]">
                      <Button
                        asChild
                        variant="ghost"
                        size="icon"
                        class="h-8 w-8 rounded-full text-muted-foreground hover:bg-accent/80 hover:text-accent-foreground"
                        title={t('archive.details')}
                      >
                        <a href={props.detailPath} onClick={(event: MouseEvent) => event.stopPropagation()}>
                          <Eye class="h-4 w-4" />
                        </a>
                      </Button>

                      <Button
                        type="button"
                        variant="ghost"
                        size="icon"
                        class={cn(
                          'h-8 w-8 rounded-full text-muted-foreground hover:bg-accent/80 hover:text-accent-foreground',
                          state.isFavorite && 'text-red-500'
                        )}
                        title={state.isFavorite ? t('common.unfavorite') : t('common.favorite')}
                        disabled={state.favoriteLoading}
                        onClick={(event: MouseEvent) => {
                          event.stopPropagation();
                          void state.toggleFavorite();
                        }}
                      >
                        {state.favoriteLoading ? <Spinner size="sm" /> : <Heart class={cn('h-4 w-4', state.isFavorite && 'fill-current')} />}
                      </Button>

                      <Button
                        type="button"
                        variant={props.selected ? 'default' : 'ghost'}
                        size="icon"
                        class="h-8 w-8 rounded-full"
                        aria-label={props.selected ? t('home.unselectItem') : t('home.selectItem')}
                        title={props.selected ? t('home.unselectItem') : t('home.selectItem')}
                        onClick={(event: MouseEvent) => {
                          event.stopPropagation();
                          state.toggleSelected(!props.selected);
                        }}
                      >
                        {props.selected ? <Check class="h-4 w-4" /> : <Square class="h-4 w-4" />}
                      </Button>
                    </div>
                  </div>

                  <button
                    type="button"
                    ref={previewRef}
                    class="block w-full overflow-hidden text-left transition-[opacity,filter] duration-200 hover:opacity-95"
                    onClick={() => {
                      if (props.selectionMode) {
                        state.toggleSelected(!props.selected);
                        return;
                      }
                      state.navigateToReader();
                    }}
                  >
                    <ChannelPreviewMedia
                      contentWidth={props.contentWidth}
                      items={visiblePreviewItems()}
                      loading={previewLoading()}
                      emptyLabel={state.displayTitle || author()}
                      onMeasure={handleMeasurePreview}
                      placeholderVisible={showPreviewPlaceholder()}
                    />
                  </button>

                  <div class="space-y-3 px-4 py-3 sm:px-5">
                    {contentText() ? (
                      <div>
                        <div
                          class={cn(
                            'whitespace-pre-wrap wrap-break-word text-[15px] leading-6 text-card-foreground',
                            !contentExpanded() && canToggleContent() && 'line-clamp-5'
                          )}
                        >
                          {contentText()}
                        </div>
                        {canToggleContent() ? (
                          <button
                            type="button"
                            class="mt-2 text-sm font-medium text-sky-600 transition-colors hover:text-sky-500 hover:underline dark:text-sky-400 dark:hover:text-sky-300"
                            onClick={(event) => {
                              event.stopPropagation();
                              setContentExpanded((current) => !current);
                            }}
                          >
                            {contentExpanded() ? t('common.collapse') : t('common.expand')}
                          </button>
                        ) : null}
                      </div>
                    ) : null}

                    {tags().length > 0 ? (
                      <div class="flex flex-wrap gap-x-3 gap-y-1 text-sm">
                        <For each={tags()}>
                          {(tag) => {
                            const exactQuery = buildExactTagSearchQuery(tag.canonical);
                            const href = exactQuery ? `/?q=${encodeURIComponent(exactQuery)}` : '/';
                            return (
                              <a
                                href={href}
                                class="font-medium text-sky-600 transition-colors hover:text-sky-500 hover:underline dark:text-sky-400 dark:hover:text-sky-300"
                              >
                                {tag.label}
                              </a>
                            );
                          }}
                        </For>
                      </div>
                    ) : null}

                    <div class="flex justify-end">
                      <span class="text-xs text-muted-foreground">{props.contentMeta}</span>
                    </div>
                  </div>
                </div>
              </div>
            </div>
          </article>
        );
      }}
    />
  );
}

function HomeArchiveChannelRow(props: {
  archive: Archive;
  contentWidth: number;
  selectionMode: boolean;
  selected: boolean;
  onRequestEnterSelection: () => void;
  onToggleArchiveSelect: (id: string, selected: boolean) => void;
}) {
  const { t } = useLanguage();
  const contentMeta = () => `${t('archive.pages').replace('{count}', String(props.archive.pagecount))}${props.archive.progress > 0 && props.archive.pagecount > 0 ? ` · ${Math.round((props.archive.progress / props.archive.pagecount) * 100)}% ${t('common.read')}` : ''}`;
  const coverAssetId = () => getArchiveAssetId(props.archive, 'cover');
  const isSourceItem = () => props.archive.arcid.startsWith('source:');
  const coverPreviewUrl = () => (isSourceItem() ? props.archive.cover_url?.trim() || '' : '');

  return (
    <HomeMediaChannelCard
      id={props.archive.arcid}
      type="archive"
      title={props.archive.title}
      description={props.archive.description}
      rawTags={props.archive.tags}
      detailPath={`/archive?id=${props.archive.arcid}`}
      readerTargetId={props.archive.arcid}
      previewArchiveId={isSourceItem() ? undefined : props.archive.arcid}
      coverPreviewUrl={coverPreviewUrl() || undefined}
      contentMeta={contentMeta()}
      contentWidth={props.contentWidth}
      selectionMode={props.selectionMode}
      selected={props.selected}
      isFavorite={Boolean(props.archive.isfavorite)}
      isNew={props.archive.isnew}
      progress={props.archive.progress}
      thumbnailAssetId={coverAssetId()}
      onToggleSelected={(nextSelected) => props.onToggleArchiveSelect(props.archive.arcid, nextSelected)}
      onRequestEnterSelection={props.onRequestEnterSelection}
    />
  );
}

function HomeTankoubonChannelRow(props: {
  tankoubon: Tankoubon;
  contentWidth: number;
  selectionMode: boolean;
  selected: boolean;
  onRequestEnterSelection: () => void;
  onToggleTankoubonSelect: (id: string, selected: boolean) => void;
}) {
  const { t } = useLanguage();
  const firstArchiveId = () => typeof props.tankoubon.children?.[0] === 'string' ? props.tankoubon.children[0] : '';
  const pageCount = () => typeof props.tankoubon.pagecount === 'number' ? props.tankoubon.pagecount : 0;
  const archiveCount = () => typeof props.tankoubon.archive_count === 'number' ? props.tankoubon.archive_count : 0;
  const coverAssetId = () => getCoverAssetId(props.tankoubon);
  const contentMeta = () => `${archiveCount()} ${t('tankoubon.archives')} · ${t('tankoubon.totalPages').replace('{count}', String(pageCount()))}`;

  return (
    <HomeMediaChannelCard
      id={props.tankoubon.tankoubon_id}
      type="tankoubon"
      title={props.tankoubon.title}
      description={props.tankoubon.description}
      rawTags={props.tankoubon.tags}
      detailPath={`/tankoubon?id=${props.tankoubon.tankoubon_id}`}
      readerTargetId={firstArchiveId() || undefined}
      previewArchiveId={firstArchiveId() || undefined}
      contentMeta={contentMeta()}
      contentWidth={props.contentWidth}
      selectionMode={props.selectionMode}
      selected={props.selected}
      isFavorite={Boolean(props.tankoubon.isfavorite)}
      isNew={Boolean(props.tankoubon.isnew)}
      thumbnailAssetId={coverAssetId()}
      onToggleSelected={(nextSelected) => props.onToggleTankoubonSelect(props.tankoubon.tankoubon_id, nextSelected)}
      onRequestEnterSelection={props.onRequestEnterSelection}
    />
  );
}

export function HomeMediaChannel(props: HomeMediaChannelProps) {
  const [containerEl, setContainerEl] = createSignal<HTMLDivElement | null>(null);
  const [contentWidth, setContentWidth] = createSignal(0);
  let resizeFrame: number | null = null;

  createTrackedEffect(() => {
    const element = containerEl();
    if (!element) return;

    const updateWidth = () => {
      const nextWidth = element.clientWidth;
      setContentWidth((current) => (current === nextWidth ? current : nextWidth));
    };

    updateWidth();

    const scheduleWidthUpdate = () => {
      if (resizeFrame != null) return;
      resizeFrame = window.requestAnimationFrame(() => {
        resizeFrame = null;
        updateWidth();
      });
    };

    if (typeof ResizeObserver === 'undefined') {
      window.addEventListener('resize', scheduleWidthUpdate);
      return () => {
        window.removeEventListener('resize', scheduleWidthUpdate);
        if (resizeFrame != null) {
          window.cancelAnimationFrame(resizeFrame);
        }
      };
    }

    const observer = new ResizeObserver(scheduleWidthUpdate);
    observer.observe(element);
    return () => {
      observer.disconnect();
      if (resizeFrame != null) {
        window.cancelAnimationFrame(resizeFrame);
      }
    };
  });

  return (
    <div ref={(node) => setContainerEl(node)} class="space-y-4">
      <For each={props.items}>
        {(item) => {
          if (isTankoubonItem(item)) {
            return (
              <HomeTankoubonChannelRow
                tankoubon={item}
                contentWidth={contentWidth()}
                selectionMode={props.selectionMode}
                selected={props.selectedTankoubonIds.has(item.tankoubon_id)}
                onRequestEnterSelection={props.onRequestEnterSelection}
                onToggleTankoubonSelect={props.onToggleTankoubonSelect}
              />
            );
          }

          return (
            <HomeArchiveChannelRow
              archive={item}
              contentWidth={contentWidth()}
              selectionMode={props.selectionMode}
              selected={props.selectedArchiveIds.has(item.arcid)}
              onRequestEnterSelection={props.onRequestEnterSelection}
              onToggleArchiveSelect={props.onToggleArchiveSelect}
            />
          );
        }}
      </For>
    </div>
  );
}
