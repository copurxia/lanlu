import { createMemo, createSignal, For, onSettled, type Accessor } from 'solid-js';
import { Film, FileText, Music } from '@lucide/solid';
import { MemoizedImage } from '@/components/reader/components/MemoizedMedia';
import { ArchiveService, type PageInfo } from '@/lib/services/archive-service';
import { useVirtualMasonryLayout, type VirtualMasonryLayoutItem } from '@/components/ui/hooks/useVirtualMasonryLayout';
import { getPageReleaseAt } from '@/lib/utils/tv-media';
import { formatDate } from '@/lib/utils/utils';

const GRID_GAP_PX = 8;
const OVERSCAN_PX = 480;
const DEFAULT_ASPECT_RATIO = 3 / 4;
const THUMB_IMAGE_CLASS = 'block h-auto w-full transition-opacity duration-200';
const CONTENT_PADDING_CLASS = 'px-3 pb-2 pt-2';
const THUMB_CAPTION_HEIGHT_PX = 34;

type ThumbnailLayoutItem = {
  layout: VirtualMasonryLayoutItem<PageInfo>;
  mediaHeight: number;
};

type MasonryThumbnailGridProps = {
  pages: PageInfo[];
  currentPage?: number;
  onSelectPage?: (pageIndex: number) => void;
  isLink?: boolean;
  archiveId?: string;
  t: (key: string) => string;
  class?: string;
  contentClassName?: string;
};

function getPageDisplayTitle(page: PageInfo, pageIndex: number, t: (key: string) => string): string {
  const customTitle = ArchiveService.getPageDisplayTitle(page);
  if (customTitle) return customTitle;
  return t('reader.pageAlt').replace('{page}', String(pageIndex + 1));
}

function getPageDisplayDescription(page: PageInfo): string {
  const releaseAt = getPageReleaseAt(page);
  return releaseAt ? formatDate(releaseAt) : '';
}

function getColumnCount(contentWidth: number): number {
  if (contentWidth < 400) return 2;
  if (contentWidth < 600) return 3;
  if (contentWidth < 900) return 4;
  if (contentWidth < 1200) return 5;
  if (contentWidth < 1600) return 6;
  return 7;
}

export function MasonryThumbnailGrid(props: MasonryThumbnailGridProps) {
  const [scrollTop, setScrollTop] = createSignal(0);
  const [viewportHeight, setViewportHeight] = createSignal(0);
  const [contentWidth, setContentWidth] = createSignal(0);
  let scrollRef: HTMLDivElement | undefined;
  let containerRef: HTMLDivElement | undefined;
  const [aspectRatios, setAspectRatios] = createSignal<Record<string, number>>({});
  const [videoReadyMap, setVideoReadyMap] = createSignal<Record<string, boolean>>({});

  const getLayoutKey = (page: PageInfo, index: number) => {
    const pageKey = ArchiveService.getPagePrimaryKey(page);
    if (pageKey) return pageKey;
    return `page-${index}`;
  };

  const handleImageLoad = (page: PageInfo, index: number, image: HTMLImageElement) => {
    const naturalWidth = image.naturalWidth || image.width;
    const naturalHeight = image.naturalHeight || image.height;
    if (!naturalWidth || !naturalHeight) return;

    const nextRatio = naturalWidth / naturalHeight;
    if (!Number.isFinite(nextRatio) || nextRatio <= 0) return;

    const key = getLayoutKey(page, index);
    setAspectRatios((prev) => {
      const prevRatio = prev[key];
      if (prevRatio && Math.abs(prevRatio - nextRatio) < 0.01) {
        return prev;
      }
      return {
        ...prev,
        [key]: nextRatio,
      };
    });
  };

  const handleVideoMetadataLoad = (page: PageInfo, index: number, video: HTMLVideoElement) => {
    const naturalWidth = video.videoWidth;
    const naturalHeight = video.videoHeight;
    if (!naturalWidth || !naturalHeight) return;

    const nextRatio = naturalWidth / naturalHeight;
    if (!Number.isFinite(nextRatio) || nextRatio <= 0) return;

    const key = getLayoutKey(page, index);
    setAspectRatios((prev) => {
      const prevRatio = prev[key];
      if (prevRatio && Math.abs(prevRatio - nextRatio) < 0.01) {
        return prev;
      }
      return {
        ...prev,
        [key]: nextRatio,
      };
    });
  };

  const handleVideoReady = (page: PageInfo, index: number) => {
    const key = getLayoutKey(page, index);
    setVideoReadyMap((prev) => {
      if (prev[key]) return prev;
      return {
        ...prev,
        [key]: true,
      };
    });
  };

  const updateViewport = () => {
    const scrollElement = scrollRef;
    if (!scrollElement) return;

    // 获取实际的内容宽度（减去padding）
    const computedStyle = window.getComputedStyle(scrollElement);
    const paddingLeft = parseFloat(computedStyle.paddingLeft) || 0;
    const paddingRight = parseFloat(computedStyle.paddingRight) || 0;
    const nextContentWidth = scrollElement.clientWidth - paddingLeft - paddingRight;

    setViewportHeight(scrollElement.clientHeight);
    setContentWidth(Math.max(0, nextContentWidth));
  };

  onSettled(() => {
    const scrollElement = scrollRef;
    if (!scrollElement) return;

    updateViewport();
    setScrollTop(scrollElement.scrollTop);

    if (typeof ResizeObserver === 'undefined') {
      window.addEventListener('resize', updateViewport);
      return () => {
        window.removeEventListener('resize', updateViewport);
      };
    }

    const observer = new ResizeObserver(updateViewport);
    observer.observe(scrollElement);
    window.addEventListener('resize', updateViewport);
    return () => {
      observer.disconnect();
      window.removeEventListener('resize', updateViewport);
    };
  });

  const gridLayout = useVirtualMasonryLayout<PageInfo>({
    items: () => props.pages,
    containerWidth: () => contentWidth(),
    scrollTop: () => scrollTop(),
    viewportHeight: () => viewportHeight(),
    gap: GRID_GAP_PX,
    overscan: OVERSCAN_PX,
    getColumns: getColumnCount,
    getItemKey: getLayoutKey,
    getItemHeight: (page, index, itemWidth) => {
      const key = getLayoutKey(page, index);
      const aspectRatio = aspectRatios()[key] || DEFAULT_ASPECT_RATIO;
      const mediaHeight = Math.max(64, Math.round(itemWidth / Math.max(aspectRatio, 0.05)));
      return mediaHeight + THUMB_CAPTION_HEIGHT_PX;
    },
  });

  const visibleItems = createMemo(() => {
    return gridLayout.visibleItems.map((layoutItem) => ({
      layout: layoutItem,
      mediaHeight: Math.max(64, layoutItem.height - THUMB_CAPTION_HEIGHT_PX),
    }));
  });

  const renderThumbnailItem = (entry: Accessor<ThumbnailLayoutItem>) => {
    const layout = () => entry().layout;
    const mediaHeight = () => entry().mediaHeight;
    const page = () => layout().item;
    const index = () => layout().index;
    const top = () => layout().top;
    const left = () => layout().left;
    const width = () => layout().width;
    const height = () => layout().height;
    const isCurrentPage = () => props.currentPage === index();
    const metadataThumb = () => ArchiveService.getPageDisplayMetadata(page())?.thumb?.trim() || '';
    const isVideoPage = () => page().type === 'video';
    const pageUrl = () => ArchiveService.getResolvedPageUrl(page());
    const thumbSrc = () => (isVideoPage() ? '' : metadataThumb() || (page().type === 'image' ? pageUrl() : ''));
    const showImageThumb = () => Boolean(thumbSrc());
    const isVideoReady = () => Boolean(videoReadyMap()[layout().key]);
    const displayTitle = () => getPageDisplayTitle(page(), index(), props.t);
    const displayDescription = () => getPageDisplayDescription(page());
    const hasCustomTitle = () => ArchiveService.getPageDisplayTitle(page()).length > 0;
    const captionText = () => (hasCustomTitle() ? displayTitle() : String(index() + 1));

    const content = (
      <>
        {isCurrentPage() ? <div class="pointer-events-none absolute inset-0 z-10 bg-primary/10" /> : null}

        <div class="pointer-events-none absolute right-2 top-2 z-20 inline-flex items-center gap-1 rounded-full bg-black/65 px-2 py-1 text-[11px] font-medium text-white shadow-xs backdrop-blur-xs">
          <span>{index() + 1}</span>
          {page().type === 'video' ? <Film class="h-3 w-3" /> : null}
          {page().type === 'audio' ? <Music class="h-3 w-3" /> : null}
          {page().type === 'html' ? <FileText class="h-3 w-3" /> : null}
        </div>

        <div class="w-full overflow-hidden bg-muted/70" style={{ height: `${mediaHeight()}px` }}>
          {isVideoPage() ? (
            <div class="relative h-full w-full bg-muted/80">
              {!isVideoReady() ? (
                <div class="pointer-events-none absolute inset-0 z-10 flex items-center justify-center bg-muted/85 text-muted-foreground">
                  <div class="flex flex-col items-center gap-2 px-3 text-center">
                    <Film class="h-8 w-8" />
                    <span class="line-clamp-2 text-xs font-medium">{displayTitle()}</span>
                  </div>
                </div>
              ) : null}
              <video
                src={pageUrl()}
                poster={metadataThumb() || undefined}
                class="block h-full w-full object-cover"
                muted
                loop
                playsinline
                preload={metadataThumb() ? 'metadata' : 'auto'}
                onLoadedMetadata={(e) => handleVideoMetadataLoad(page(), index(), e.currentTarget)}
                onLoadedData={(e) => {
                  const video = e.currentTarget;
                  handleVideoReady(page(), index());
                  if (metadataThumb() || video.dataset.previewBootstrapped === '1') return;
                  video.dataset.previewBootstrapped = '1';
                  void video.play()
                    .then(() => {
                      window.setTimeout(() => {
                        video.pause();
                      }, 80);
                    })
                    .catch(() => {});
                }}
                onMouseEnter={(e) => {
                  const video = e.target as HTMLVideoElement;
                  video.play().catch(() => {});
                }}
                onMouseLeave={(e) => {
                  const video = e.target as HTMLVideoElement;
                  video.pause();
                }}
              />
            </div>
          ) : showImageThumb() ? (
            <MemoizedImage
              src={thumbSrc()}
              alt={displayTitle() || props.t('archive.previewPage').replace('{current}', String(index() + 1)).replace('{total}', String(props.pages.length))}
              class={THUMB_IMAGE_CLASS}
              decoding="async"
              loading="lazy"
              draggable={false}
              onLoad={(e: Event) => handleImageLoad(page(), index(), e.currentTarget as HTMLImageElement)}
            />
          ) : (
            <div class="flex h-full w-full items-center justify-center text-muted-foreground/80">
              {page().type === 'audio' ? <Music class="h-7 w-7" /> : <FileText class="h-7 w-7" />}
            </div>
          )}
        </div>

        <div class="flex min-h-[34px] items-center justify-center border-t border-black/5 bg-background/84 px-2 py-1 text-center backdrop-blur-xs">
          <span class={`block max-w-full text-[11px] leading-snug tracking-tight ${hasCustomTitle() ? 'line-clamp-2 font-normal text-foreground/80' : 'truncate text-[10px] text-muted-foreground/80'}`}>
            {captionText()}
          </span>
        </div>
      </>
    );

    const baseClassName = () => `group absolute overflow-hidden rounded-lg bg-muted shadow-xs hover:ring-2 hover:ring-primary transition-all duration-200 ${
      isCurrentPage() ? 'ring-2 ring-primary' : ''
    }`;

    if (props.isLink && props.archiveId) {
      return (
        <a
          href={`/reader?id=${props.archiveId}&page=${index() + 1}`}
          class={baseClassName()}
          title={displayDescription() || displayTitle()}
          style={{
            top: `${top()}px`,
            left: `${left()}px`,
            width: `${width()}px`,
            height: `${height()}px`,
          }}
        >
          {content}
        </a>
      );
    }

    return (
      <button
        type="button"
        onClick={() => props.onSelectPage?.(index())}
        class={baseClassName()}
        title={displayDescription() || displayTitle()}
        style={{
          top: `${top()}px`,
          left: `${left()}px`,
          width: `${width()}px`,
          height: `${height()}px`,
        }}
      >
        {content}
      </button>
    );
  };

  return (
    <div ref={(el) => { containerRef = el; }} class={props.class ?? ''}>
      <div
        ref={(el) => { scrollRef = el; }}
        class="overflow-y-auto h-full"
        onScroll={(e) => setScrollTop(e.currentTarget.scrollTop)}
      >
        <div class={props.contentClassName ?? CONTENT_PADDING_CLASS}>
          <div class="relative" style={{ height: `${gridLayout.totalHeight}px` }}>
            <For each={visibleItems()} keyed={(item) => item.layout.key}>
              {(item) => renderThumbnailItem(item)}
            </For>
          </div>
        </div>
      </div>
    </div>
  );
}
