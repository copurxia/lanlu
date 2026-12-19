import { createMemo, createSignal, createTrackedEffect, For, Match, Show, Switch, untrack } from 'solid-js';
import { HtmlRenderer } from '@/components/ui/html-renderer';
import { Spinner } from '@/components/ui/spinner';
import { MemoizedImage } from '@/components/reader/components/MemoizedMedia';
import { ReaderAudioStage } from '@/components/reader/components/ReaderAudioStage';
import { ReaderVideoStage } from '@/components/reader/components/ReaderVideoStage';
import { getTapTurnAction } from '@/components/reader/hooks/useReaderInteractionHandlers';
import { getHtmlSpreadMetrics, getHtmlSpreadSlotOffset } from '@/components/reader/utils/html-spread';
import { ArchiveService, type PageInfo } from '@/lib/services/archive-service';
import type { ReadingMode } from '@/hooks/use-reader-settings';

const LONG_PAGE_ASPECT_RATIO = 2.2;
const DRAG_SCROLL_THRESHOLD_PX = 6;

type SpreadLayout = {
  leftW: number;
  rightW: number;
  groupH: number;
  groupW: number;
};

export function ReaderSingleModeView(props: {
  enabled: boolean;
  readingMode: ReadingMode;
  sidebarOpen: boolean;
  readerAreaRef: { current: HTMLDivElement | null };
  tapTurnPageEnabled: boolean;
  longPageEnabled: boolean;
  pages: PageInfo[];
  currentSubtitleIndexByPageIndex: Record<number, number[]>;
  currentLyricsIndexByPageIndex: Record<number, number[]>;
  cachedPages: string[];
  currentPage: number;
  doublePageMode: boolean;
  splitCoverMode: boolean;
  imagesLoading: Set<number>;
  loadedImages: Set<number>;
  scale: number;
  translateX: number;
  translateY: number;
  htmlContents: Record<number, string>;
  imageRefs: { current: (HTMLImageElement | null)[] };
  videoRefs: { current: (HTMLMediaElement | null)[] };
  htmlContainerRefs: { current: (HTMLDivElement | null)[] };
  imageRequestUrls: { current: (string | null)[] };
  onImageLoaded: (pageIndex: number) => void;
  onImageError: (pageIndex: number) => void;
  onCacheImage: (url: string, pageIndex: number) => void;
  onDoubleClick: (e: MouseEvent) => void;
  onImageDragStart: (e: DragEvent) => void;
  onVideoClick?: () => void;
  onVideoEnded?: (pageIndex: number) => void;
  showToolbar?: boolean;
  t: (key: string) => string;
}) {
  const [imageMeta, setImageMeta] = createSignal<Record<number, { w: number; h: number; isLong: boolean }>>({});
  const lastRenderedPageRef: { current: number | null } = { current: null };
  const consumePageAnimationClass = () => {
    const previous = lastRenderedPageRef.current;
    const current = props.currentPage;
    if (previous === null || previous === current) {
      lastRenderedPageRef.current = current;
      return '';
    }
    lastRenderedPageRef.current = current;
    const forward = current > previous;
    if (props.readingMode === 'single-ttb') {
      return forward ? 'motion-safe:animate-reader-page-down' : 'motion-safe:animate-reader-page-up';
    }
    const effectiveForward = props.readingMode === 'single-rtl' ? !forward : forward;
    return effectiveForward ? 'motion-safe:animate-reader-page-next' : 'motion-safe:animate-reader-page-prev';
  };
  const spreadViewportRef: { current: HTMLDivElement | null } = { current: null };
  const [spreadViewportSize, setSpreadViewportSize] = createSignal({ w: 0, h: 0 });
  const htmlSpreadSnapTimerRef: { current: ReturnType<typeof setTimeout> | null } = { current: null };

  const registerImageMeta = (pageIndex: number, img: HTMLImageElement) => {
    const w = img.naturalWidth || img.width;
    const h = img.naturalHeight || img.height;
    if (!w || !h) return;

    const isLong = h / w >= LONG_PAGE_ASPECT_RATIO;
    setImageMeta((prev) => {
      const existing = prev[pageIndex];
      if (existing && existing.w === w && existing.h === h && existing.isLong === isLong) return prev;
      return { ...prev, [pageIndex]: { w, h, isLong } };
    });
  };

  const currentPageType = () => props.pages[props.currentPage]?.type;
  const isHtmlSpreadView = () => props.doublePageMode && currentPageType() === 'html';
  const isSingleImageLayout = () =>
    !props.doublePageMode || isHtmlSpreadView() || (props.doublePageMode && props.splitCoverMode && props.currentPage === 0);
  const currentMeta = () => imageMeta()[props.currentPage];
  const useLongPageScroll = () => Boolean(props.longPageEnabled && isSingleImageLayout() && currentMeta()?.isLong);
  const shouldTransform = () => props.scale !== 1 || props.translateX !== 0 || props.translateY !== 0;
  const isDoubleSpread = () =>
    props.doublePageMode &&
    !isHtmlSpreadView() &&
    !(props.splitCoverMode && props.currentPage === 0) &&
    props.currentPage + 1 < props.pages.length;

  // 翻页时旧 DOM 会立即卸载。若新图尚未解码，背景会闪出一帧空白；
  // 这里把上一页画面作为底层缓冲保留到新页图片 onLoad，实现无白屏切换。
  const [fallbackSnapshot, setFallbackSnapshot] = createSignal<{ pages: number[]; rtl: boolean } | null>(null);
  const collectRenderedImagePages = (page: number): number[] => {
    const list = props.pages;
    if (!list[page] || list[page].type !== 'image') return [];
    const imagePages = [page];
    if (
      props.doublePageMode &&
      !(props.splitCoverMode && page === 0) &&
      page + 1 < list.length &&
      list[page + 1]?.type === 'image'
    ) {
      imagePages.push(page + 1);
    }
    return imagePages;
  };
  let lastTrackedPage = untrack(() => props.currentPage);
  let pendingSnapshotPages = new Set<number>();
  let snapshotTimer: ReturnType<typeof setTimeout> | null = null;
  const clearFallbackSnapshot = () => {
    if (snapshotTimer) {
      clearTimeout(snapshotTimer);
      snapshotTimer = null;
    }
    setFallbackSnapshot(null);
  };
  createTrackedEffect(() => {
    const current = props.currentPage;
    if (current === lastTrackedPage) return;
    const previous = lastTrackedPage;
    lastTrackedPage = current;
    const previousImagePages = collectRenderedImagePages(previous);
    const currentImagePages = collectRenderedImagePages(current);
    pendingSnapshotPages = new Set(currentImagePages);
    if (previousImagePages.length > 0 && currentImagePages.length > 0) {
      if (snapshotTimer) clearTimeout(snapshotTimer);
      setFallbackSnapshot({ pages: previousImagePages, rtl: props.readingMode === 'single-rtl' });
      snapshotTimer = setTimeout(() => {
        snapshotTimer = null;
        setFallbackSnapshot(null);
      }, 6000);
    } else {
      clearFallbackSnapshot();
    }
  });
  const markRenderedPageReady = (pageIndex: number) => {
    if (!pendingSnapshotPages.has(pageIndex)) return;
    pendingSnapshotPages.delete(pageIndex);
    if (pendingSnapshotPages.size === 0) clearFallbackSnapshot();
  };
  const markRenderedPageFailed = (pageIndex: number) => {
    markRenderedPageReady(pageIndex);
  };

  const getSubtitleAttachments = (pageIndex: number) => {
    const metadata = ArchiveService.getPageDisplayMetadata(props.pages[pageIndex]);
    const allAttachments = ArchiveService.getSubtitleAttachments(metadata);
    const currentIndexes = props.currentSubtitleIndexByPageIndex[pageIndex] ?? [];
    return currentIndexes
      .filter((idx) => idx >= 0 && idx < allAttachments.length)
      .map((idx) => allAttachments[idx]);
  };

  const getLyricsAttachmentsForPage = (pageIndex: number) => {
    const metadata = ArchiveService.getPageDisplayMetadata(props.pages[pageIndex]);
    const allAttachments = ArchiveService.getLyricsAttachments(metadata);
    const currentIndexes = props.currentLyricsIndexByPageIndex[pageIndex] ?? [];
    return currentIndexes
      .filter((idx) => idx >= 0 && idx < allAttachments.length)
      .map((idx) => allAttachments[idx]);
  };

  const getSubtitleAssetIds = (pageIndex: number) => {
    return getSubtitleAttachments(pageIndex)
      .map((att) => att.asset_id)
      .filter((id): id is number => id !== undefined);
  };

  const getSubtitleKinds = (pageIndex: number) => {
    return getSubtitleAttachments(pageIndex)
      .map((att) => att.kind)
      .filter((kind): kind is string => kind !== undefined);
  };

  const getPageTitle = (pageIndex: number, fallbackPageNumber: number): string => {
    return (
      ArchiveService.getPageDisplayTitle(props.pages[pageIndex]) ||
      props.t('reader.pageAlt').replace('{page}', String(fallbackPageNumber))
    );
  };

  createTrackedEffect(() => {
    const sidebarOpen = props.sidebarOpen;
    void sidebarOpen;
    const el = spreadViewportRef.current;
    if (!el) return;

    const update = () => {
      // Use content box size; transforms are applied on a different wrapper.
      setSpreadViewportSize({ w: el.clientWidth, h: el.clientHeight });
    };

    update();

    if (typeof ResizeObserver === 'undefined') {
      window.addEventListener('resize', update);
      return () => {
        window.removeEventListener('resize', update);
      };
    }

    const ro = new ResizeObserver(update);
    ro.observe(el);
    window.addEventListener('resize', update);
    return () => {
      ro.disconnect();
      window.removeEventListener('resize', update);
    };
  });

  createTrackedEffect(() => {
    const currentPage = props.currentPage;
    const doublePageMode = props.doublePageMode;
    const current = props.htmlContainerRefs.current[currentPage];
    if (!current) return;
    if (props.pages[currentPage]?.type !== 'html') return;

    current.scrollTop = 0;
    if (doublePageMode) {
      current.scrollLeft = 0;
    }
  });

  createTrackedEffect(() => {
    const htmlSpread = isHtmlSpreadView();
    const currentPage = props.currentPage;
    if (!htmlSpread) return;
    const container = props.htmlContainerRefs.current[currentPage];
    if (!container) return;

    const snapToSpread = () => {
      const metrics = getHtmlSpreadMetrics(container);
      if (metrics.maxScrollLeft <= 1) return;
      const target = getHtmlSpreadSlotOffset(metrics.maxScrollLeft, metrics.step, metrics.currentSlot);
      if (Math.abs(target - container.scrollLeft) <= 2) return;
      container.scrollTo({ left: target, behavior: 'auto' });
    };

    const onScroll = () => {
      if (htmlSpreadSnapTimerRef.current) clearTimeout(htmlSpreadSnapTimerRef.current);
      htmlSpreadSnapTimerRef.current = setTimeout(snapToSpread, 120);
    };

    container.addEventListener('scroll', onScroll, { passive: true });
    return () => {
      container.removeEventListener('scroll', onScroll);
      if (htmlSpreadSnapTimerRef.current) {
        clearTimeout(htmlSpreadSnapTimerRef.current);
        htmlSpreadSnapTimerRef.current = null;
      }
    };
  });

  const spreadLayout = createMemo((): SpreadLayout | null => {
    if (!isDoubleSpread()) return null;
    const currentPage = props.currentPage;
    if (props.pages[currentPage]?.type !== 'image' || props.pages[currentPage + 1]?.type !== 'image') return null;
    const meta = imageMeta();
    const left = meta[currentPage];
    const right = meta[currentPage + 1];
    if (!left || !right) return null;
    const size = spreadViewportSize();
    if (size.w <= 0 || size.h <= 0) return null;

    // Fit both pages into the available viewport. Prefer fitting by height to create side margins.
    const scaleByHeight = Math.min(size.h / left.h, size.h / right.h);
    const scaleByWidth = size.w / (left.w + right.w);
    const s = Math.min(scaleByHeight, scaleByWidth);

    const leftW = Math.max(1, Math.floor(left.w * s));
    const leftH = Math.max(1, Math.floor(left.h * s));
    const rightW = Math.max(1, Math.floor(right.w * s));
    const rightH = Math.max(1, Math.floor(right.h * s));
    const groupH = Math.max(leftH, rightH);

    return {
      leftW,
      rightW,
      groupH,
      // Keep the wrapper width exact so there is no seam between pages.
      groupW: leftW + rightW,
    };
  });

  const dragStateRef: {
    current: {
      active: boolean;
      dragging: boolean;
      pointerId: number | null;
      startX: number;
      startY: number;
      startScrollTop: number;
      startScrollLeft: number;
      suppressClick: boolean;
    };
  } = {
    current: {
      active: false,
      dragging: false,
      pointerId: null,
      startX: 0,
      startY: 0,
      startScrollTop: 0,
      startScrollLeft: 0,
      suppressClick: false,
    },
  };

  const handleLongPagePointerDown = (e: PointerEvent & { currentTarget: HTMLDivElement }) => {
    if (!useLongPageScroll()) return;
    if (e.pointerType === 'touch') return; // touch uses native scrolling; don't fight it
    if (e.button !== 0) return;

    if (props.tapTurnPageEnabled) {
      const action = getTapTurnAction(props.readerAreaRef.current, e.clientX, e.clientY, props.readingMode);
      if (action === 'prev' || action === 'next') return; // edges are reserved for page turning
    }

    const el = e.currentTarget;
    dragStateRef.current.active = true;
    dragStateRef.current.dragging = false;
    dragStateRef.current.pointerId = e.pointerId;
    dragStateRef.current.startX = e.clientX;
    dragStateRef.current.startY = e.clientY;
    dragStateRef.current.startScrollTop = el.scrollTop;
    dragStateRef.current.startScrollLeft = el.scrollLeft;
    dragStateRef.current.suppressClick = false;

    // Capture so we keep getting move/up even if pointer leaves the container.
    el.setPointerCapture(e.pointerId);
  };

  const handleLongPagePointerMove = (e: PointerEvent & { currentTarget: HTMLDivElement }) => {
    if (!useLongPageScroll()) return;
    const state = dragStateRef.current;
    if (!state.active || state.pointerId !== e.pointerId) return;

    const dx = e.clientX - state.startX;
    const dy = e.clientY - state.startY;

    if (!state.dragging) {
      if (Math.abs(dx) < DRAG_SCROLL_THRESHOLD_PX && Math.abs(dy) < DRAG_SCROLL_THRESHOLD_PX) return;
      state.dragging = true;
      state.suppressClick = true;
    }

    e.preventDefault();
    e.stopPropagation();

    const el = e.currentTarget;
    el.scrollTop = state.startScrollTop - dy;
    el.scrollLeft = state.startScrollLeft - dx;
  };

  const finishLongPageDrag = (e: PointerEvent & { currentTarget: HTMLDivElement }) => {
    if (!useLongPageScroll()) return;
    const state = dragStateRef.current;
    if (!state.active || state.pointerId !== e.pointerId) return;

    if (state.dragging) {
      // Prevent the drag from becoming a click that toggles UI / turns page.
      e.preventDefault();
      e.stopPropagation();
    }

    state.active = false;
    state.dragging = false;
    state.pointerId = null;
  };

  const handleLongPageClickCapture = (e: MouseEvent & { currentTarget: HTMLDivElement }) => {
    if (!useLongPageScroll()) return;
    if (!dragStateRef.current.suppressClick) return;
    dragStateRef.current.suppressClick = false;
    e.preventDefault();
    e.stopPropagation();
  };

  const renderSinglePageMedia = (page: number) => (
    <Switch fallback={null}>
      <Match when={props.pages[page]?.type === 'video'}>
        <ReaderVideoStage
          src={ArchiveService.getResolvedPageUrl(props.pages[page])}
          videoRef={(el) => {
            props.videoRefs.current[page] = el;
          }}
          subtitleAssetIds={getSubtitleAssetIds(page)}
          subtitleKinds={getSubtitleKinds(page)}
          showToolbar={props.showToolbar}
          class={`
            ${
              props.doublePageMode && !isHtmlSpreadView() && !(props.splitCoverMode && page === 0)
                ? 'object-cover'
                : 'object-contain'
            } select-none touch-none
            w-full h-full

            ${props.doublePageMode && !isHtmlSpreadView() ? 'max-h-full' : ''}
          `}
          style={{
            'max-height': '100%',
            height: '100%',
            opacity: 1,
            transform: !props.doublePageMode && shouldTransform() ? `scale(${props.scale}) translate(${props.translateX}px, ${props.translateY}px)` : undefined,
            transition: !props.doublePageMode && shouldTransform() ? 'transform 0.1s ease-out' : undefined,
          }}
          onLoadedData={() => props.onImageLoaded(page)}
          onError={() => {
            props.onImageError(page);
            markRenderedPageFailed(page);
          }}
          onVideoClick={props.onVideoClick}
          onEnded={() => props.onVideoEnded?.(page)}
        />
      </Match>

      <Match when={props.pages[page]?.type === 'audio'}>
        <ReaderAudioStage
          title={getPageTitle(page, page + 1)}
          description={ArchiveService.getPageDisplayMetadata(props.pages[page])?.description}
          thumb={ArchiveService.getPageDisplayMetadata(props.pages[page])?.thumb}
          lyricsAttachmentAssetId={getLyricsAttachmentsForPage(page)[0]?.asset_id}
          subtitleAttachmentAssetId={getSubtitleAttachments(page)[0]?.asset_id}
          audioUrl={ArchiveService.getResolvedPageUrl(props.pages[page])}
          audioRef={(el) => {
            props.videoRefs.current[page] = el;
          }}
          onLoadedData={() => props.onImageLoaded(page)}
          onError={() => {
            props.onImageError(page);
            markRenderedPageFailed(page);
          }}
          t={props.t}
        />
      </Match>

      <Match when={props.pages[page]?.type === 'html'}>
        <div
          ref={(el) => {
            props.htmlContainerRefs.current[page] = el;
          }}
          class={
            isHtmlSpreadView()
              ? 'reader-html-page-container reader-html-spread-container w-full h-full overflow-x-auto overflow-y-hidden bg-white'
              : 'reader-html-page-container w-full h-full overflow-auto bg-white'
          }
        >
          <HtmlRenderer
            html={props.htmlContents[page] || ''}
            scrollable={false}
            class={isHtmlSpreadView() ? 'reader-html-spread-content' : 'max-w-4xl mx-auto p-4'}
            style={
              isHtmlSpreadView()
                ? {
                    width: '100%',
                    'max-width': '100%',
                    height: '100%',
                    'min-height': '100%',
                    'column-count': 2,
                    'column-width': 'calc((100% - 36px) / 2)',
                    'column-gap': '36px',
                    'column-rule': '1px solid hsl(var(--border) / 0.65)',
                    'column-fill': 'auto',
                    'box-sizing': 'border-box',
                    padding: '20px 24px',
                  }
                : undefined
            }
          />
        </div>
      </Match>
    </Switch>
  );

  const renderSingleLayout = (page: number) => {
    const pageAnimationClass = consumePageAnimationClass();
    return (
    <div
      class={`relative w-full h-full flex ${pageAnimationClass} ${
        props.doublePageMode && props.readingMode === 'single-rtl' ? 'flex-row-reverse' : ''
      }`}
    >
      <div
        class={`relative ${
          props.doublePageMode && !isHtmlSpreadView() && !(props.splitCoverMode && page === 0) ? 'flex-1' : 'w-full'
        } h-full min-w-0`}
      >
        {props.pages[page]?.type === 'video' || props.pages[page]?.type === 'audio' || props.pages[page]?.type === 'html' ? (
          renderSinglePageMedia(page)
        ) : (
          <div
            class={
              useLongPageScroll()
                ? 'long-page-scroll-container w-full h-full overflow-y-auto overflow-x-hidden flex justify-center cursor-grab active:cursor-grabbing'
                : 'w-full h-full'
            }
            onPointerDown={handleLongPagePointerDown}
            onPointerMove={handleLongPagePointerMove}
            onPointerUp={finishLongPageDrag}
            onPointerCancel={finishLongPageDrag}
            onPointerLeave={finishLongPageDrag}
            onClick={handleLongPageClickCapture}
          >
            <div class={useLongPageScroll() ? 'w-full lg:max-w-[800px] lg:px-4' : 'w-full h-full'}>
              {useLongPageScroll() && currentMeta() ? (
                <MemoizedImage
                  ref={(el) => {
                    props.imageRefs.current[page] = el;
                  }}
                  src={props.cachedPages[page] || ArchiveService.getResolvedPageUrl(props.pages[page])}
                  alt={props.t('reader.pageAlt').replace('{page}', String(page + 1))}
                  width={currentMeta()!.w}
                  height={currentMeta()!.h}
                  decoding="async"
                  loading="eager"
                  fetchPriority="high"
                  class={`
                    w-full h-auto
                    select-none touch-pan-y

                  `}
                  style={{
                    opacity: 1,
                    transform: shouldTransform() ? `scale(${props.scale})` : undefined,
                    'transform-origin': 'top center',
                    cursor: props.doublePageMode ? 'pointer' : props.scale > 1 ? 'grab' : 'default',
                  }}
                  onLoad={(e: Event & { currentTarget: HTMLImageElement }) => {
                    const img = e.currentTarget;
                    props.imageRequestUrls.current[page] = img.currentSrc || img.src;
                    registerImageMeta(page, img);
                    props.onImageLoaded(page);
                    markRenderedPageReady(page);
                    const pageUrl = ArchiveService.getResolvedPageUrl(props.pages[page]);
                    if (!props.cachedPages[page] && pageUrl) {
                      props.onCacheImage(pageUrl, page);
                    }
                  }}
                  onError={() => {
            props.onImageError(page);
            markRenderedPageFailed(page);
          }}
                  onDoubleClick={props.onDoubleClick}
                  onDragStart={props.onImageDragStart}
                  draggable={false}
                />
              ) : (
                <div class="relative w-full h-full">
                  <MemoizedImage
                    ref={(el) => {
                      props.imageRefs.current[page] = el;
                    }}
                    src={props.cachedPages[page] || ArchiveService.getResolvedPageUrl(props.pages[page])}
                    alt={props.t('reader.pageAlt').replace('{page}', String(page + 1))}
                    decoding="async"
                    loading="eager"
                    fetchPriority="high"
                    class={`
                      absolute inset-0
                      ${
                        props.doublePageMode && !isHtmlSpreadView() && !(props.splitCoverMode && page === 0)
                          ? 'object-cover'
                          : 'object-contain'
                      }
                      select-none touch-none

                      w-full h-full
                      ${props.doublePageMode && !isHtmlSpreadView() ? 'max-h-full' : ''}
                    `}
                    style={{
                      'max-height': '100%',
                      height: '100%',
                      opacity: 1,
                      transform:
                        !props.doublePageMode && shouldTransform()
                          ? `scale(${props.scale}) translate(${props.translateX}px, ${props.translateY}px)`
                          : undefined,
                      transition: !props.doublePageMode && shouldTransform() ? 'transform 0.1s ease-out' : undefined,
                      cursor: props.doublePageMode ? 'pointer' : props.scale > 1 ? 'grab' : 'default',
                    }}
                    onLoad={(e: Event & { currentTarget: HTMLImageElement }) => {
                      const img = e.currentTarget;
                      props.imageRequestUrls.current[page] = img.currentSrc || img.src;
                      registerImageMeta(page, img);
                      props.onImageLoaded(page);
                      markRenderedPageReady(page);
                      const pageUrl = ArchiveService.getResolvedPageUrl(props.pages[page]);
                      if (!props.cachedPages[page] && pageUrl) {
                        props.onCacheImage(pageUrl, page);
                      }
                    }}
                    onError={() => {
            props.onImageError(page);
            markRenderedPageFailed(page);
          }}
                    onDoubleClick={props.onDoubleClick}
                    onDragStart={props.onImageDragStart}
                    draggable={false}
                  />
                </div>
              )}
            </div>
          </div>
        )}
      </div>

      {props.doublePageMode &&
        !isHtmlSpreadView() &&
        !(props.splitCoverMode && page === 0) &&
        page + 1 < props.pages.length && (
        <div class="relative flex-1 h-full min-w-0">
          {props.pages[page + 1]?.type === 'video' ? (
            <ReaderVideoStage
              src={ArchiveService.getResolvedPageUrl(props.pages[page + 1])}
              videoRef={(el) => {
                props.videoRefs.current[page + 1] = el;
              }}
              subtitleAssetIds={getSubtitleAssetIds(page + 1)}
              subtitleKinds={getSubtitleKinds(page + 1)}
              showToolbar={props.showToolbar}
              class={`
                object-cover select-none touch-none
                w-full h-full

                max-h-full
              `}
              style={{
                'max-height': '100%',
                height: '100%',
                opacity: 1,
              }}
              onLoadedData={() => props.onImageLoaded(page + 1)}
              onError={() => {
                props.onImageError(page + 1);
                markRenderedPageFailed(page + 1);
              }}
              onVideoClick={props.onVideoClick}
              onEnded={() => props.onVideoEnded?.(page + 1)}
            />
          ) : props.pages[page + 1]?.type === 'audio' ? (
            <ReaderAudioStage
              title={getPageTitle(page + 1, page + 2)}
              description={ArchiveService.getPageDisplayMetadata(props.pages[page + 1])?.description}
              thumb={ArchiveService.getPageDisplayMetadata(props.pages[page + 1])?.thumb}
              lyricsAttachmentAssetId={getLyricsAttachmentsForPage(page + 1)[0]?.asset_id}
              subtitleAttachmentAssetId={getSubtitleAttachments(page + 1)[0]?.asset_id}
              audioUrl={ArchiveService.getResolvedPageUrl(props.pages[page + 1])}
              audioRef={(el) => {
                props.videoRefs.current[page + 1] = el;
              }}
              onLoadedData={() => props.onImageLoaded(page + 1)}
              onError={() => {
                props.onImageError(page + 1);
                markRenderedPageFailed(page + 1);
              }}
              t={props.t}
            />
          ) : props.pages[page + 1]?.type === 'html' ? (
            <div
              ref={(el) => {
                props.htmlContainerRefs.current[page + 1] = el;
              }}
              class="w-full h-full overflow-auto bg-white"
            >
              <HtmlRenderer html={props.htmlContents[page + 1] || ''} scrollable={false} class="max-w-4xl mx-auto p-4" />
            </div>
          ) : (
            <MemoizedImage
              ref={(el) => {
                props.imageRefs.current[page + 1] = el;
              }}
              src={props.cachedPages[page + 1] || ArchiveService.getResolvedPageUrl(props.pages[page + 1])}
              alt={props.t('reader.pageAlt').replace('{page}', String(page + 2))}
              decoding="async"
              loading="eager"
              fetchPriority="high"
              class={`
                absolute inset-0
                object-cover select-none touch-none
                w-full h-full

                max-h-full
              `}
              style={{
                'max-height': '100%',
                height: '100%',
                opacity: 1,
                cursor: 'pointer',
              }}
              onLoad={(e: Event & { currentTarget: HTMLImageElement }) => {
                const img = e.currentTarget;
                props.imageRequestUrls.current[page + 1] = img.currentSrc || img.src;
                registerImageMeta(page + 1, img);
                props.onImageLoaded(page + 1);
                markRenderedPageReady(page + 1);
                const pageUrl = ArchiveService.getResolvedPageUrl(props.pages[page + 1]);
                if (!props.cachedPages[page + 1] && pageUrl) {
                  props.onCacheImage(pageUrl, page + 1);
                }
              }}
              onError={() => {
                props.onImageError(page + 1);
                markRenderedPageFailed(page + 1);
              }}
              onDoubleClick={props.onDoubleClick}
              onDragStart={props.onImageDragStart}
              draggable={false}
            />
          )}
        </div>
      )}
    </div>
    );
  };

  const renderSpreadLayout = (layout: () => SpreadLayout, page: number) => {
    const pageAnimationClass = consumePageAnimationClass();
    return (
    <div
      class={`flex items-center justify-center h-full w-full ${pageAnimationClass} ${
        props.readingMode === 'single-rtl' ? 'flex-row-reverse' : ''
      }`}
      style={{ 'max-height': '100%' }}
    >
      <div
        class="flex items-stretch justify-center"
        style={{ width: layout().groupW + 'px', height: layout().groupH + 'px' }}
      >
        <div class="relative" style={{ width: layout().leftW + 'px', height: layout().groupH + 'px' }}>
          <MemoizedImage
            ref={(el) => {
              props.imageRefs.current[page] = el;
            }}
            src={props.cachedPages[page] || ArchiveService.getResolvedPageUrl(props.pages[page])}
            alt={props.t('reader.pageAlt').replace('{page}', String(page + 1))}
            decoding="async"
            loading="eager"
            fetchPriority="high"
            class="absolute inset-0 object-contain select-none touch-none w-full h-full "
            style={{
              opacity: 1,
              cursor: 'pointer',
              'max-height': '100%',
              height: '100%',
            }}
            onLoad={(e: Event & { currentTarget: HTMLImageElement }) => {
              const img = e.currentTarget;
              props.imageRequestUrls.current[page] = img.currentSrc || img.src;
              registerImageMeta(page, img);
              props.onImageLoaded(page);
              markRenderedPageReady(page);
              const pageUrl = ArchiveService.getResolvedPageUrl(props.pages[page]);
              if (!props.cachedPages[page] && pageUrl) {
                props.onCacheImage(pageUrl, page);
              }
            }}
            onError={() => {
            props.onImageError(page);
            markRenderedPageFailed(page);
          }}
            onDoubleClick={props.onDoubleClick}
            onDragStart={props.onImageDragStart}
            draggable={false}
          />
        </div>

        <div class="relative" style={{ width: layout().rightW + 'px', height: layout().groupH + 'px' }}>
          <MemoizedImage
            ref={(el) => {
              props.imageRefs.current[page + 1] = el;
            }}
            src={props.cachedPages[page + 1] || ArchiveService.getResolvedPageUrl(props.pages[page + 1])}
            alt={props.t('reader.pageAlt').replace('{page}', String(page + 2))}
            decoding="async"
            loading="eager"
            fetchPriority="high"
            class="absolute inset-0 object-contain select-none touch-none w-full h-full "
            style={{
              opacity: 1,
              cursor: 'pointer',
              'max-height': '100%',
              height: '100%',
            }}
            onLoad={(e: Event & { currentTarget: HTMLImageElement }) => {
              const img = e.currentTarget;
              props.imageRequestUrls.current[page + 1] = img.currentSrc || img.src;
              registerImageMeta(page + 1, img);
              props.onImageLoaded(page + 1);
              markRenderedPageReady(page + 1);
              const pageUrl = ArchiveService.getResolvedPageUrl(props.pages[page + 1]);
              if (!props.cachedPages[page + 1] && pageUrl) {
                props.onCacheImage(pageUrl, page + 1);
              }
            }}
            onError={() => {
                props.onImageError(page + 1);
                markRenderedPageFailed(page + 1);
              }}
            onDoubleClick={props.onDoubleClick}
            onDragStart={props.onImageDragStart}
            draggable={false}
          />
        </div>
      </div>
    </div>
    );
  };

  return (
    <Show when={props.enabled}>
      <div
        class={`w-full h-full transition-all duration-300 ${
          props.sidebarOpen ? 'pl-0 md:pl-[280px] lg:pl-[320px]' : 'pl-0'
        }`}
      >
        <div
          ref={(el) => {
            spreadViewportRef.current = el;
          }}
          class="flex items-center justify-center w-full h-full relative"
        >
          <Show when={fallbackSnapshot()}>
            {(snapshot) => (
              <div
                class={`absolute inset-0 z-0 flex items-center justify-center pointer-events-none ${
                  snapshot().rtl ? 'flex-row-reverse' : ''
                }`}
                aria-hidden="true"
              >
                <For each={snapshot().pages}>
                  {(pageIndex) => {
                    const src = () =>
                      props.cachedPages[pageIndex] ||
                      ArchiveService.getResolvedPageUrl(props.pages[pageIndex]);
                    return (
                      <div class="relative flex-1 min-w-0 h-full flex items-center justify-center">
                        <img
                          src={src()}
                          alt=""
                          class="absolute inset-0 w-full h-full object-contain select-none"
                          draggable={false}
                        />
                      </div>
                    );
                  }}
                </For>
              </div>
            )}
          </Show>

          {props.doublePageMode &&
            !isHtmlSpreadView() &&
            ((props.imagesLoading.has(props.currentPage) && !props.loadedImages.has(props.currentPage)) ||
              (props.currentPage + 1 < props.pages.length &&
                props.imagesLoading.has(props.currentPage + 1) &&
                !props.loadedImages.has(props.currentPage + 1))) &&
            !props.loadedImages.has(props.currentPage) && (
              <div class="absolute inset-0 flex items-center justify-center z-20 pointer-events-none">
                <Spinner size="lg" class="drop-shadow-md" />
              </div>
            )}

          <div
            data-reader-zoom-surface="true"
            class="relative z-10 flex items-center justify-center w-full h-full"
            style={{
              'max-height': '100%',
              height: '100%',
              transform:
                props.doublePageMode && !useLongPageScroll() && shouldTransform()
                  ? `scale(${props.scale}) translate(${props.translateX}px, ${props.translateY}px)`
                  : 'none',
              transition: props.doublePageMode && !useLongPageScroll() && shouldTransform() ? 'transform 300ms ease-in-out' : 'none',
              cursor: props.doublePageMode && !useLongPageScroll() && props.scale > 1 ? 'grab' : 'default',
            }}
          >
            <Show
              when={spreadLayout()}
              fallback={
                <Show when={props.currentPage + 1} keyed>
                  {(pagePlusOne) => renderSingleLayout(pagePlusOne - 1)}
                </Show>
              }
            >
              {(layout) => (
                <Show when={props.currentPage + 1} keyed>
                  {(pagePlusOne) => renderSpreadLayout(layout, pagePlusOne - 1)}
                </Show>
              )}
            </Show>
          </div>
        </div>
      </div>
    </Show>
  );
}
