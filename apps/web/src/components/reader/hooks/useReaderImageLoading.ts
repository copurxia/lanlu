import { createMemo, createSignal, createTrackedEffect, onSettled, untrack } from 'solid-js';
import { ArchiveService } from '@/lib/services/archive-service';
import type { PageInfo } from '@/lib/services/archive-service';
import type { ReadingMode } from '@/hooks/use-reader-settings';

type VisibleRange = { start: number; end: number };
type MaybeAccessor<T> = T | (() => T);

function readValue<T>(value: MaybeAccessor<T>): T {
  return typeof value === 'function' ? (value as () => T)() : value;
}

const MAX_RETRIES = 5;
const BASE_RETRY_DELAY_MS = 500;
const MAX_RETRY_DELAY_MS = 15000;

function getRetryDelayMs(attempt: number) {
  const exp = Math.min(attempt - 1, 10);
  const base = Math.min(MAX_RETRY_DELAY_MS, BASE_RETRY_DELAY_MS * Math.pow(2, exp));
  const jitter = Math.random() * 0.2 + 0.9; // 0.9x ~ 1.1x
  return Math.round(base * jitter);
}

export function useReaderImageLoading({
  pages,
  readingMode,
  currentPage,
  priorityIndices,
  visibleRange,
  resetKey,
  imageRefs,
  sourceId,
  sourceParentRemoteId: _sourceParentRemoteId,
}: {
  pages: MaybeAccessor<PageInfo[]>;
  readingMode: MaybeAccessor<ReadingMode>;
  currentPage: MaybeAccessor<number>;
  priorityIndices?: MaybeAccessor<number[]>;
  visibleRange: MaybeAccessor<VisibleRange>;
  resetKey?: MaybeAccessor<string | null>;
  imageRefs: { current: (HTMLImageElement | null)[] };
  sourceId?: MaybeAccessor<string | null>;
  sourceParentRemoteId?: MaybeAccessor<string | null>;
}) {
  const [cachedPages, setCachedPages] = createSignal<string[]>([]);
  const [imagesLoading, setImagesLoading] = createSignal<Set<number>>(new Set());
  const [loadedImages, setLoadedImages] = createSignal<Set<number>>(new Set());

  const observerRef: { current: IntersectionObserver | null } = { current: null };
  const pagesRef: { current: PageInfo[] } = { current: untrack(() => readValue(pages)) };
  const loadedImagesRef: { current: Set<number> } = { current: untrack(loadedImages) };
  const imagesLoadingRef: { current: Set<number> } = { current: untrack(imagesLoading) };
  const retryStateRef = { current: new Map<number, { attempts: number; nextRetryAt: number }>() };
  const retryTimersRef = { current: new Map<number, ReturnType<typeof setTimeout>>() };
  const mountedRef = { current: true };
  const preloadTimerRef: { current: ReturnType<typeof setTimeout> | null } = { current: null };
  const currentPageRef = { current: untrack(() => readValue(currentPage)) };
  const visibleRangeRef: { current: VisibleRange } = { current: untrack(() => readValue(visibleRange)) };
  const readingModeRef: { current: ReadingMode } = { current: untrack(() => readValue(readingMode)) };
  const pagesLengthRef = { current: untrack(() => readValue(pages).length) };

  createTrackedEffect(() => {
    pagesRef.current = readValue(pages);
  });

  createTrackedEffect(() => {
    loadedImagesRef.current = loadedImages();
  });

  createTrackedEffect(() => {
    imagesLoadingRef.current = imagesLoading();
  });

  onSettled(() => {
    mountedRef.current = true;
    const retryTimers = retryTimersRef.current;
    return () => {
      mountedRef.current = false;
      if (preloadTimerRef.current) {
        clearTimeout(preloadTimerRef.current);
        preloadTimerRef.current = null;
      }
      retryTimers.forEach((timerId) => clearTimeout(timerId));
      retryTimers.clear();
    };
  });

  createTrackedEffect(() => {
    readValue(resetKey);
    setCachedPages(() => []);
    setImagesLoading(() => new Set<number>());
    setLoadedImages(() => new Set<number>());
    retryStateRef.current.clear();
    if (preloadTimerRef.current) {
      clearTimeout(preloadTimerRef.current);
      preloadTimerRef.current = null;
    }
    retryTimersRef.current.forEach((timerId) => clearTimeout(timerId));
    retryTimersRef.current.clear();
  });

  createTrackedEffect(() => {
    currentPageRef.current = readValue(currentPage);
  });

  createTrackedEffect(() => {
    visibleRangeRef.current = readValue(visibleRange);
  });

  createTrackedEffect(() => {
    readingModeRef.current = readValue(readingMode);
  });

  const pagesLength = createMemo(() => readValue(pages).length);
  createTrackedEffect(() => {
    pagesLengthRef.current = pagesLength();
    const length = pagesLength();
    if (length === 0) {
      retryStateRef.current.clear();
      retryTimersRef.current.forEach((timerId) => clearTimeout(timerId));
      retryTimersRef.current.clear();
      return;
    }

    // Prune retry state/timers for indexes that no longer exist.
    retryStateRef.current.forEach((_, index) => {
      if (index >= length) retryStateRef.current.delete(index);
    });
    retryTimersRef.current.forEach((timerId, index) => {
      if (index >= length) {
        clearTimeout(timerId);
        retryTimersRef.current.delete(index);
      }
    });
  });

  const shouldLoadIndexNow = (pageIndex: number) => {
    const now = Date.now();
    const state = retryStateRef.current.get(pageIndex);
    if (!state) return true;
    if (state.attempts >= MAX_RETRIES) return false;
    return now >= state.nextRetryAt;
  };

  const isIndexDesiredNow = (pageIndex: number) => {
    const length = pagesLengthRef.current;
    if (pageIndex < 0 || pageIndex >= length) return false;
    if (loadedImagesRef.current.has(pageIndex)) return false;

    const page = pagesRef.current[pageIndex];
    // HTML pages are loaded by useReaderHtmlPages (fetch + parse); keep them out of image/video preloading.
    if (page?.type === 'html') return false;

    const mode = readingModeRef.current;
    const cp = currentPageRef.current;
    const vr = visibleRangeRef.current;

    if (mode === 'webtoon') {
      const preloadRange = 2;
      const withinCurrent = pageIndex >= Math.max(0, cp - preloadRange) && pageIndex <= Math.min(length - 1, cp + preloadRange);
      const withinVisible = pageIndex >= vr.start && pageIndex <= vr.end;
      return withinCurrent || withinVisible;
    }

    const preloadBefore = 1;
    const preloadAfter = 5;
    return pageIndex >= Math.max(0, cp - preloadBefore) && pageIndex <= Math.min(length - 1, cp + preloadAfter);
  };

  const handleImageError = (pageIndex: number) => {
    setImagesLoading((prev) => {
      const newSet = new Set(prev);
      newSet.delete(pageIndex);
      return newSet;
    });

    if (loadedImagesRef.current.has(pageIndex)) return;

    const prevState = retryStateRef.current.get(pageIndex);
    const attempts = (prevState?.attempts ?? 0) + 1;
    if (attempts >= MAX_RETRIES) {
      retryStateRef.current.set(pageIndex, { attempts, nextRetryAt: Number.POSITIVE_INFINITY });
      const existingTimerId = retryTimersRef.current.get(pageIndex);
      if (existingTimerId) {
        clearTimeout(existingTimerId);
        retryTimersRef.current.delete(pageIndex);
      }
      return;
    }

    const delayMs = getRetryDelayMs(attempts);
    const nextRetryAt = Date.now() + delayMs;
    retryStateRef.current.set(pageIndex, { attempts, nextRetryAt });

    const existingTimerId = retryTimersRef.current.get(pageIndex);
    if (existingTimerId) clearTimeout(existingTimerId);
    const timerId = setTimeout(() => {
      retryTimersRef.current.delete(pageIndex);
      if (!mountedRef.current) return;
      if (!isIndexDesiredNow(pageIndex)) return;
      if (!shouldLoadIndexNow(pageIndex)) return;
      if (imagesLoadingRef.current.has(pageIndex)) return;
      setImagesLoading((prev) => {
        if (prev.has(pageIndex)) return prev;
        const updated = new Set(prev);
        updated.add(pageIndex);
        return updated;
      });
    }, delayMs);
    retryTimersRef.current.set(pageIndex, timerId);
  };

  const cacheImage = async (url: string, index: number) => {
    setCachedPages((prev) => {
      const newCachedPages = [...prev];
      newCachedPages[index] = url;
      return newCachedPages;
    });
  };

  const handleImageLoad = (pageIndex: number) => {
    setImagesLoading((prev) => {
      const newSet = new Set(prev);
      newSet.delete(pageIndex);
      return newSet;
    });
    setLoadedImages((prev) => {
      const newSet = new Set(prev);
      newSet.add(pageIndex);
      return newSet;
    });

    retryStateRef.current.delete(pageIndex);
    const existingTimerId = retryTimersRef.current.get(pageIndex);
    if (existingTimerId) {
      clearTimeout(existingTimerId);
      retryTimersRef.current.delete(pageIndex);
    }

    if (readValue(readingMode) === 'webtoon') {
      const preloadAdjacent = (index: number) => {
        const pageList = readValue(pages);
        [index - 1, index + 1].forEach((adjacentIndex) => {
          if (adjacentIndex < 0 || adjacentIndex >= pageList.length) return;
          if (loadedImagesRef.current.has(adjacentIndex)) return;
          if (imagesLoadingRef.current.has(adjacentIndex)) return;
          if (!shouldLoadIndexNow(adjacentIndex)) return;
          setImagesLoading((prev) => {
            const updated = new Set(prev);
            updated.add(adjacentIndex);
            return updated;
          });
        });
      };

      if (preloadTimerRef.current) clearTimeout(preloadTimerRef.current);
      preloadTimerRef.current = setTimeout(() => {
        preloadTimerRef.current = null;
        preloadAdjacent(pageIndex);
      }, 100);
    }
  };

  createTrackedEffect(() => {
    const pageList = readValue(pages);
    if (pageList.length === 0) return;

    const current = readValue(currentPage);
    const mode = readValue(readingMode);
    const loaded = loadedImages();
    const prioritySet = new Set(readValue(priorityIndices ?? [current]));
    const visible = readValue(visibleRange);
    const isPriorityReady = () => {
      for (const idx of prioritySet) {
        if (idx < 0 || idx >= pageList.length) continue;
        const page = pageList[idx];
        // HTML pages are handled by useReaderHtmlPages; don't block image/video preloading on them.
        if (page?.type === 'html') continue;
        if (!loaded.has(idx)) return false;
      }
      return true;
    };

    if (mode === 'webtoon') {
      const preloadRange = 2;
      setImagesLoading((prev) => {
        const updated = new Set(prev);
        const priorityReady = isPriorityReady();

        for (let i = Math.max(0, current - preloadRange); i <= Math.min(pageList.length - 1, current + preloadRange); i++) {
          if (!loaded.has(i)) {
            if (!shouldLoadIndexNow(i)) continue;
            if (pageList[i]?.type !== 'html' && (priorityReady || prioritySet.has(i))) updated.add(i);
          }
        }

        for (let i = visible.start; i <= visible.end; i++) {
          if (i >= 0 && i < pageList.length && !loaded.has(i)) {
            if (!shouldLoadIndexNow(i)) continue;
            if (pageList[i]?.type !== 'html' && (priorityReady || prioritySet.has(i))) updated.add(i);
          }
        }

        // Prevent unbounded growth when rapidly scrolling/jumping.
        for (const idx of Array.from(updated)) {
          if (!isIndexDesiredNow(idx)) updated.delete(idx);
        }

        if (!priorityReady) {
          for (const idx of Array.from(updated)) {
            if (!prioritySet.has(idx)) updated.delete(idx);
          }
        }

        return updated;
      });
    } else {
      setImagesLoading((prev) => {
        const updated = new Set(prev);
        const preloadBefore = 1;
        const preloadAfter = 5;
        const priorityReady = isPriorityReady();

        for (
          let i = Math.max(0, current - preloadBefore);
          i <= Math.min(pageList.length - 1, current + preloadAfter);
          i++
        ) {
          if (!loaded.has(i)) {
            if (!shouldLoadIndexNow(i)) continue;
            if (pageList[i]?.type !== 'html' && (priorityReady || prioritySet.has(i))) updated.add(i);
          }
        }

        for (const idx of Array.from(updated)) {
          if (!isIndexDesiredNow(idx)) updated.delete(idx);
        }

        if (!priorityReady) {
          for (const idx of Array.from(updated)) {
            if (!prioritySet.has(idx)) updated.delete(idx);
          }
        }

        return updated;
      });
    }
  });

  createTrackedEffect(() => {
    const mode = readValue(readingMode);
    if (mode !== 'webtoon') return;
    const length = pagesLength();
    const visible = readValue(visibleRange);

    observerRef.current = new IntersectionObserver(
      (entries) => {
        entries.forEach((entry) => {
          if (!entry.isIntersecting) return;
          const imgElement = entry.target as HTMLImageElement;
          const index = parseInt(imgElement.dataset.index || '0', 10);

          if (!loadedImagesRef.current.has(index) && !imagesLoadingRef.current.has(index)) {
            if (!shouldLoadIndexNow(index)) return;
            setImagesLoading((prev) => {
              const updated = new Set(prev);
              updated.add(index);
              return updated;
            });

            const pageList = pagesRef.current;
            [index - 1, index + 1].forEach((adjacentIndex) => {
              if (adjacentIndex < 0 || adjacentIndex >= pageList.length) return;
              if (loadedImagesRef.current.has(adjacentIndex)) return;
              if (imagesLoadingRef.current.has(adjacentIndex)) return;
              if (!shouldLoadIndexNow(adjacentIndex)) return;
              setImagesLoading((prev) => {
                const updated = new Set(prev);
                updated.add(adjacentIndex);
                return updated;
              });
            });
          }

          observerRef.current?.unobserve(imgElement);
        });
      },
      { rootMargin: '2000px 0px 2000px 0px' }
    );

    imageRefs.current.forEach((img, index) => {
      if (!img) return;
      if (index < visible.start || index > visible.end) return;
      img.dataset.index = index.toString();
      observerRef.current?.observe(img);
    });

    return () => {
      observerRef.current?.disconnect();
    };
  });

  // Resolve source pages on-demand via page URL (backend uses path as resource key)
  const resolvingPagesRef = { current: new Set<number>() };
  const abortControllerRef: { current: AbortController | null } = { current: null };

  // Create/re-create AbortController on each render cycle (covers all in-flight resolutions)
  createTrackedEffect(() => {
    readValue(sourceId);
    abortControllerRef.current = new AbortController();
    const controller = abortControllerRef.current;
    return () => {
      controller.abort();
      abortControllerRef.current = null;
    };
  });

  createTrackedEffect(() => {
    const currentSourceId = readValue(sourceId);
    if (!currentSourceId || !ArchiveService.isSourceId(currentSourceId)) return;
    const pageList = readValue(pages);
    if (pageList.length === 0) return;
    const loadingSet = imagesLoading();
    const cached = cachedPages();
    const loaded = loadedImages();
    void loaded;

    const controller = abortControllerRef.current;
    void controller;

    for (const pageIndex of Array.from(loadingSet)) {
      if (resolvingPagesRef.current.has(pageIndex)) continue;
      if (loaded.has(pageIndex)) continue;
      if (cached[pageIndex]) continue;

      const page = pageList[pageIndex];
      if (!page) continue;
      const source = ArchiveService.getPageSource(page);
      if (!source) continue;

      // Skip if page already has a URL (most common case)
      const url = source.url?.trim() || '';
      if (url) continue;

      // Fallback: use path to build the URL (for pages without a pre-generated URL)
      const pagePath = source.path || page.path || source.metadata?.path || page.metadata?.path;
      if (!pagePath) continue;

      resolvingPagesRef.current.add(pageIndex);

      const resolvedUrl = `/api/archives/${encodeURIComponent(currentSourceId)}/page?path=${encodeURIComponent(pagePath)}`;
      setCachedPages((prev) => {
        const next = [...prev];
        next[pageIndex] = resolvedUrl;
        return next;
      });
      setImagesLoading((prev) => {
        const next = new Set(prev);
        next.add(pageIndex);
        return next;
      });
      resolvingPagesRef.current.delete(pageIndex);
    }
  });

  return {
    get cachedPages() {
      return cachedPages();
    },
    setCachedPages,
    get imagesLoading() {
      return imagesLoading();
    },
    setImagesLoading,
    get loadedImages() {
      return loadedImages();
    },
    setLoadedImages,
    handleImageLoad,
    handleImageError,
    cacheImage,
  } as const;
}
