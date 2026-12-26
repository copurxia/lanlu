import { createSignal, createTrackedEffect, untrack } from 'solid-js';
import { ArchiveService } from '@/lib/services/archive-service';
import { logger } from '@/lib/utils/logger';
import { loadChunkWithRecovery } from '@/lib/utils/chunk-load-recovery';
import type { ReaderPageItem, ReaderSegment } from '@/features/reader/domain/models/reader-item';
import { resolveReaderInitialPage } from '@/features/reader/application/use-cases/resolve-reader-initial-page';

type MutableRef<T> = { current: T };
type MaybeAccessor<T> = T | (() => T);

function readValue<T>(value: MaybeAccessor<T>): T {
  return typeof value === 'function' ? (value as () => T)() : value;
}

export type ReaderNextArchiveCandidate = {
  id: string;
  title: string;
  coverAssetId?: number;
  coverUrl?: string;
  source: 'tankoubon' | 'archive_related';
};

export type ReaderSourceSessionRefs = {
  currentPageRef: MutableRef<number>;
  pendingUrlPageIndexRef: MutableRef<number | null>;
  pendingUrlPageRawRef: MutableRef<number | null>;
  pendingUrlStateApplyRef: MutableRef<{ archiveId: string; pageIndex: number } | null>;
  appliedVirtualFromUrlForIdRef: MutableRef<string | null>;
  handledUrlPositionRef: MutableRef<string | null>;
  urlSyncTimerRef: MutableRef<ReturnType<typeof setTimeout> | null>;
  queryIdSuppressTimerRef: MutableRef<ReturnType<typeof setTimeout> | null>;
  pendingWebtoonScrollToIndexRef: MutableRef<number | null>;
  pendingWebtoonScrollToEdgeRef: MutableRef<'top' | 'bottom' | null>;
  pendingWebtoonScrollDeadlineRef: MutableRef<number>;
  suppressNextQueryIdSyncRef: MutableRef<string | null>;
  pagesLengthRef: MutableRef<number>;
  seamlessAppendInFlightRef: MutableRef<boolean>;
  seamlessAppendTriggeredRef: MutableRef<boolean>;
  virtualEndEnteredAtRef: MutableRef<number>;
  wasCollectionEndPageRef: MutableRef<boolean>;
  webtoonVirtualPageSeenRef: MutableRef<boolean>;
  appendedArchiveIdsRef: MutableRef<Set<string>>;
  currentArchiveIdRef: MutableRef<string | null>;
  nextArchiveCandidateCacheRef: MutableRef<Map<string, ReaderNextArchiveCandidate>>;
  nextArchiveCandidateRequestRef: MutableRef<Map<string, Promise<ReaderNextArchiveCandidate | null>>>;
};

export function createReaderSourceSessionRefs(
  options: { initialArchiveId?: string | null } = {}
): ReaderSourceSessionRefs {
  return {
    currentPageRef: { current: 0 },
    pendingUrlPageIndexRef: { current: null },
    pendingUrlPageRawRef: { current: null },
    pendingUrlStateApplyRef: { current: null },
    appliedVirtualFromUrlForIdRef: { current: null },
    handledUrlPositionRef: { current: null },
    urlSyncTimerRef: { current: null },
    queryIdSuppressTimerRef: { current: null },
    pendingWebtoonScrollToIndexRef: { current: null },
    pendingWebtoonScrollToEdgeRef: { current: null },
    pendingWebtoonScrollDeadlineRef: { current: 0 },
    suppressNextQueryIdSyncRef: { current: null },
    pagesLengthRef: { current: 0 },
    seamlessAppendInFlightRef: { current: false },
    seamlessAppendTriggeredRef: { current: false },
    virtualEndEnteredAtRef: { current: 0 },
    wasCollectionEndPageRef: { current: false },
    webtoonVirtualPageSeenRef: { current: false },
    appendedArchiveIdsRef: { current: new Set<string>() },
    currentArchiveIdRef: { current: options.initialArchiveId ?? null },
    nextArchiveCandidateCacheRef: { current: new Map<string, ReaderNextArchiveCandidate>() },
    nextArchiveCandidateRequestRef: { current: new Map<string, Promise<ReaderNextArchiveCandidate | null>>() },
  };
}

export function useReaderSourceSession({
  queryArchiveId,
  seamlessEnabled,
  readingMode,
  pageParam,
  tankoubonParam: _tankoubonParam,
  session,
}: {
  queryArchiveId: MaybeAccessor<string | null>;
  seamlessEnabled: MaybeAccessor<boolean>;
  readingMode: MaybeAccessor<'single-ltr' | 'single-rtl' | 'single-ttb' | 'webtoon'>;
  pageParam: MaybeAccessor<string | null>;
  tankoubonParam: MaybeAccessor<string | null>;
  session: ReaderSourceSessionRefs;
}) {
  const {
    suppressNextQueryIdSyncRef,
    appliedVirtualFromUrlForIdRef,
    handledUrlPositionRef,
    seamlessAppendTriggeredRef,
    seamlessAppendInFlightRef,
    virtualEndEnteredAtRef,
    wasCollectionEndPageRef,
    webtoonVirtualPageSeenRef,
    pendingUrlPageRawRef,
    pendingUrlPageIndexRef,
    pendingWebtoonScrollToIndexRef,
    pendingWebtoonScrollToEdgeRef,
    appendedArchiveIdsRef,
  } = session;

  const [sourceArchiveId, setSourceArchiveId] = createSignal<string | null>(() => readValue(queryArchiveId));
  const [pages, setPages] = createSignal<ReaderPageItem[]>([]);
  const [segments, setSegments] = createSignal<ReaderSegment[]>([]);
  const [currentPage, setCurrentPage] = createSignal(0);
  const [loading, setLoading] = createSignal(true);
  const [error, setError] = createSignal<string | null>(null);
  const [initialPreloadPage, setInitialPreloadPage] = createSignal<number | null>(null);
  const latestPageParamRef: MutableRef<string | null> = { current: untrack(() => readValue(pageParam)) };
  // readingMode 不参与 fetchPages 依赖（见下），但 fetchPages 内仍需读取最新值，
  // 用 ref 转发避免把 mode 变成重拉触发器。
  const readingModeRef: MutableRef<'single-ltr' | 'single-rtl' | 'single-ttb' | 'webtoon'> = {
    current: untrack(() => readValue(readingMode)),
  };

  createTrackedEffect(() => {
    readingModeRef.current = readValue(readingMode);
  });

  createTrackedEffect(() => {
    latestPageParamRef.current = readValue(pageParam);
  });

  createTrackedEffect(() => {
    const queryId = readValue(queryArchiveId);
    const seamless = readValue(seamlessEnabled);
    const currentSourceId = sourceArchiveId();
    const currentSegments = segments();

    if (!queryId) {
      // Guard writes to avoid re-triggering this tracked effect in a loop
      // (always assigning fresh [] arrays would spin forever on /reader).
      if (currentSourceId !== null) setSourceArchiveId(null);
      if (currentSegments.length > 0) setSegments(() => []);
      setPages((prev) => (prev.length === 0 ? prev : []));
      setLoading(false);
      return;
    }

    if (suppressNextQueryIdSyncRef.current === queryId) {
      suppressNextQueryIdSyncRef.current = null;
      return;
    }

    if (seamless && currentSourceId && queryId !== currentSourceId) {
      const isKnownSegment = currentSegments.some((segment) => segment.archiveId === queryId);
      if (isKnownSegment) return;
    }

    if (currentSourceId === queryId) return;
    setSourceArchiveId(queryId);
  });

  createTrackedEffect(() => {
    const effectiveArchiveId = sourceArchiveId();
    let cancelled = false;

    async function fetchPages() {
      if (!effectiveArchiveId) {
        setError('Missing archive ID');
        setLoading(false);
        return;
      }

      setLoading(true);
      setError(null);
      // Drop the previous archive's pages immediately so the reader never
      // renders/records progress against stale page indices while the new
      // archive is loading.
      setPages(() => []);
      setSegments(() => []);
      setCurrentPage(0);
      setInitialPreloadPage(null);
      appliedVirtualFromUrlForIdRef.current = null;
      handledUrlPositionRef.current = null;
      seamlessAppendTriggeredRef.current = false;
      seamlessAppendInFlightRef.current = false;
      virtualEndEnteredAtRef.current = 0;
      wasCollectionEndPageRef.current = false;
      webtoonVirtualPageSeenRef.current = false;

      try {
        // Unified path: ArchiveService.getFiles handles both Source and local formats
        const data = await ArchiveService.getFiles(effectiveArchiveId);
        if (cancelled) return;
        const { mapPageDtosToReaderPageItems } = await loadChunkWithRecovery(() =>
          import('@/features/reader/domain/mappers/page-dto-mapper')
        );
        if (cancelled) return;
        const initialPages = mapPageDtosToReaderPageItems(data.pages, effectiveArchiveId);

        appendedArchiveIdsRef.current = new Set([effectiveArchiveId]);
        setSegments(() => [
          {
            archiveId: effectiveArchiveId,
            start: 0,
            count: initialPages.length,
            title: '',
          },
        ]);

        const doublePageModeFromStorage = typeof window !== 'undefined'
          ? localStorage.getItem('reader-double-page-mode') === 'true'
          : false;
        const splitCoverModeFromStorage = typeof window !== 'undefined'
          ? localStorage.getItem('reader-split-cover-mode') === 'true'
          : false;

        const initialPageParam = latestPageParamRef.current;
        const parsedRequestedPage = initialPageParam ? Number.parseInt(initialPageParam, 10) : Number.NaN;
        const requestedPageIndex = Number.isFinite(parsedRequestedPage) && parsedRequestedPage > 0
          ? Math.max(0, Math.min(initialPages.length - 1, parsedRequestedPage - 1))
          : 0;
        const initialPageResolution = resolveReaderInitialPage({
          pageParam: initialPageParam,
          pagesLength: initialPages.length,
          doublePageMode: doublePageModeFromStorage,
          splitCoverMode: splitCoverModeFromStorage,
          initialPageType: initialPages[requestedPageIndex]?.type,
        });

        const initialPage = initialPageResolution.initialPage;
        pendingUrlPageRawRef.current = initialPageResolution.pendingUrlPageRaw;
        pendingUrlPageIndexRef.current = initialPageResolution.pendingUrlPageIndex;
        pendingWebtoonScrollToEdgeRef.current = initialPageResolution.pendingWebtoonScrollEdge;

        setPages(() => initialPages);
        setCurrentPage(initialPage);
        if (readingModeRef.current === 'webtoon') {
          pendingWebtoonScrollToIndexRef.current = initialPage;
          if (!pendingWebtoonScrollToEdgeRef.current && initialPage <= 0) {
            pendingWebtoonScrollToEdgeRef.current = 'top';
          }
        }

        if (initialPage > 0 && initialPages[initialPage]?.type !== 'html') {
          setInitialPreloadPage(initialPage);
        } else {
          setInitialPreloadPage(null);
        }
      } catch (err) {
        if (cancelled) return;
        logger.apiError('fetch reader pages', err);
        setError('Failed to fetch archive pages');
      } finally {
        if (!cancelled) setLoading(false);
      }
    }

    void fetchPages();
    return () => {
      cancelled = true;
    };
    // pageParam intentionally excluded from deps - it should only affect initial page selection,
    // not trigger re-fetching on every page turn (which causes full page refresh)
    // readingMode 也排除在依赖外：页面列表与阅读方向无关，切模式重拉会导致
    // 整个阅读器 loading=true 全屏黑屏、图片加载状态清零，弱网下还易触发
    // 连点竞态的加载失败（webtoon 的初始滚动设置改由下方独立 effect 处理）。
  });

  // 首次进入时已在 webtoon 模式：设置初始滚动目标（从 fetchPages 中拆出，
  // 避免 readingMode 变成页面列表重拉的依赖）
  createTrackedEffect(() => {
    const mode = readValue(readingMode);
    if (mode !== 'webtoon') return;
    if (pages().length === 0) return;
    if (pendingWebtoonScrollToIndexRef.current != null) return;
    if (pendingWebtoonScrollToEdgeRef.current) return;
    // 仅在因切模式进入 webtoon 且无既定滚动目标时兜底到当前页
    pendingWebtoonScrollToIndexRef.current = null;
  });

  return {
    sourceArchiveId,
    setSourceArchiveId,
    pages,
    setPages,
    segments,
    setSegments,
    currentPage,
    setCurrentPage,
    loading,
    setLoading,
    error,
    setError,
    initialPreloadPage,
  } as const;
}
