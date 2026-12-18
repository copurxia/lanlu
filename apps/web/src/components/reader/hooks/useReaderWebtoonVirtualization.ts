import { createMemo, createSignal, createTrackedEffect, onSettled, untrack } from 'solid-js';
import type { PageInfo } from '@/lib/services/archive-service';
import type { ReadingMode } from '@/hooks/use-reader-settings';

type VisibleRange = { start: number; end: number };
type MaybeAccessor<T> = T | (() => T);

function readValue<T>(value: MaybeAccessor<T>): T {
  return typeof value === 'function' ? (value as () => T)() : value;
}

type ReaderVirtualEndPage = {
  type: 'virtual-end';
  archiveId: string;
};

type ReaderWebtoonPage = PageInfo | ReaderVirtualEndPage;

export function useReaderWebtoonVirtualization({
  readingMode,
  pages,
  currentPage,
  setCurrentPage,
  resetKey,
  contentWidth,
  getImageHeight,
  webtoonPageElementRefs,
  imageRefs,
  htmlContents,
  isProgrammaticScrollPending,
}: {
  readingMode: MaybeAccessor<ReadingMode>;
  pages: MaybeAccessor<ReaderWebtoonPage[]>;
  currentPage: MaybeAccessor<number>;
  setCurrentPage: (page: number | ((prev: number) => number)) => void;
  resetKey?: MaybeAccessor<string | null>;
  contentWidth: MaybeAccessor<number>;
  getImageHeight: (naturalWidth: number, naturalHeight: number) => number;
  webtoonPageElementRefs: { current: (HTMLDivElement | null)[] };
  imageRefs: { current: (HTMLImageElement | null)[] };
  htmlContents: MaybeAccessor<Record<number, string>>;
  isProgrammaticScrollPending?: () => boolean;
}) {
  const [visibleRange, setVisibleRange] = createSignal<VisibleRange>({ start: 0, end: 2 });
  const [imageHeights, setImageHeights] = createSignal<number[]>([]);
  const [containerHeight, setContainerHeight] = createSignal(0);

  const effectiveLength = createMemo(() => Math.max(0, readValue(pages).length));

  const rafRef: { current: number | null } = { current: null };
  const lastVisibleRangeRef: { current: VisibleRange } = { current: untrack(visibleRange) };
  const currentPageRef = { current: untrack(() => readValue(currentPage)) };
  const containerHeightRef = { current: untrack(containerHeight) };

  createTrackedEffect(() => {
    lastVisibleRangeRef.current = visibleRange();
  });

  createTrackedEffect(() => {
    currentPageRef.current = readValue(currentPage);
  });

  createTrackedEffect(() => {
    readValue(resetKey);
    setImageHeights(() => []);
    setVisibleRange({ start: 0, end: 2 });
    setContainerHeight(0);
  });

  createTrackedEffect(() => {
    containerHeightRef.current = containerHeight();
  });

  const prefixHeights = createMemo(() => {
    const heights = imageHeights();
    const out = new Array(heights.length + 1);
    out[0] = 0;
    for (let i = 0; i < heights.length; i += 1) {
      out[i + 1] = out[i] + (heights[i] || 0);
    }
    return out;
  });

  const totalHeight = createMemo(() => {
    const prefix = prefixHeights();
    return prefix[prefix.length - 1] || 0;
  });

  const findIndexAtOffset = (offset: number) => {
    const n = effectiveLength();
    if (n <= 0) return 0;
    if (offset <= 0) return 0;
    const total = totalHeight();
    if (total <= 0) return 0;
    if (offset >= total) return n - 1;

    const prefix = prefixHeights();
    // Binary search for the greatest i such that prefixHeights[i] <= offset.
    let lo = 0;
    let hi = n;
    while (lo < hi) {
      const mid = (lo + hi) >> 1;
      if (prefix[mid] <= offset) lo = mid + 1;
      else hi = mid;
    }
    return Math.max(0, Math.min(n - 1, lo - 1));
  };

  const calculateVisibleRange = (scrollTop: number, containerHeightInput: number) => {
    const length = effectiveLength();
    if (length === 0 || imageHeights().length === 0) {
      return { start: 0, end: Math.min(2, length - 1) };
    }

    const bufferHeight = containerHeightInput * 3;
    const startIndex = Math.max(0, findIndexAtOffset(scrollTop - bufferHeight) - 4);
    const endIndex = Math.min(length - 1, findIndexAtOffset(scrollTop + containerHeightInput + bufferHeight) + 4);

    if (endIndex - startIndex < 2 && length > 2) {
      const center = Math.floor((startIndex + endIndex) / 2);
      return {
        start: Math.max(0, center - 1),
        end: Math.min(length - 1, center + 1),
      };
    }

    return { start: Math.max(0, startIndex), end: Math.min(length - 1, endIndex) };
  };

  const handleWebtoonScroll = (e: { currentTarget: HTMLDivElement }) => {
    const container = e.currentTarget;
    if (rafRef.current != null) cancelAnimationFrame(rafRef.current);
    rafRef.current = requestAnimationFrame(() => {
      rafRef.current = null;

      const scrollTop = container.scrollTop;
      const clientHeight = container.clientHeight;
      const threshold = scrollTop + clientHeight * 0.3;
      const length = effectiveLength();
      // While page heights are not initialized the offset->page mapping cannot
      // be trusted; do not let a transient scroll event overwrite the target
      // page (e.g. an initial deep link into a later chapter).
      const heightsReady = imageHeights().length > 0 && totalHeight() > 0;
      const preserveTargetPage = isProgrammaticScrollPending?.() ?? false;
      const newPageIndex =
        heightsReady && !preserveTargetPage
          ? findIndexAtOffset(threshold)
          : currentPageRef.current;

      if (
        heightsReady &&
        !preserveTargetPage &&
        newPageIndex !== currentPageRef.current &&
        newPageIndex >= 0 &&
        newPageIndex < length
      ) {
        setCurrentPage(newPageIndex);
      }

      const newVisibleRange = calculateVisibleRange(scrollTop, clientHeight);
      const prevRange = lastVisibleRangeRef.current;
      if (newVisibleRange.start !== prevRange.start || newVisibleRange.end !== prevRange.end) {
        setVisibleRange(newVisibleRange);
      }

      if (Math.abs(clientHeight - containerHeightRef.current) > 1) {
        setContainerHeight(clientHeight);
      }
    });
  };

  onSettled(() => {
    return () => {
      if (rafRef.current != null) cancelAnimationFrame(rafRef.current);
    };
  });

  const measurePageHeight = (index: number, measured: number) => {
    if (!Number.isFinite(measured) || measured <= 0) return;
    setImageHeights((prev) => {
      const current = prev[index];
      if (current && Math.abs(current - measured) <= 2) return prev;
      const next = [...prev];
      next[index] = measured;
      return next;
    });
  };

  createTrackedEffect(() => {
    const mode = readValue(readingMode);
    if (mode !== 'webtoon') return;
    const range = visibleRange();
    const pageList = readValue(pages);
    const loadedHtmlContents = readValue(htmlContents);

    const observedElements = new Map<Element, number>();
    let observer: ResizeObserver | null = null;
    if (typeof ResizeObserver !== 'undefined') {
      observer = new ResizeObserver((entries) => {
        for (const entry of entries) {
          const index = observedElements.get(entry.target);
          if (index === undefined) continue;
          measurePageHeight(index, Math.ceil(entry.target.getBoundingClientRect().height));
        }
      });
    }

    const measureMountedHtmlPages = () => {
      for (let i = range.start; i <= range.end; i += 1) {
        const page = pageList[i];
        // Only HTML pages have content-driven height. Image/video/audio and the
        // synthetic end page already use a height derived from imageHeights.
        if (!page || page.type !== 'html') continue;
        // Keep the estimated height while the HTML is still loading so the
        // placeholder spinner never collapses the virtualized layout.
        if (!loadedHtmlContents[i]) continue;
        const el = webtoonPageElementRefs.current[i];
        if (!el) continue;

        measurePageHeight(i, Math.ceil(el.getBoundingClientRect().height));
        if (observer && !observedElements.has(el)) {
          observer.observe(el);
          observedElements.set(el, i);
        }
      }
    };

    const rafId = requestAnimationFrame(measureMountedHtmlPages);
    return () => {
      cancelAnimationFrame(rafId);
      observer?.disconnect();
      observedElements.clear();
    };
  });

  createTrackedEffect(() => {
    const width = readValue(contentWidth);
    const length = effectiveLength();
    if (length <= 0) {
      setImageHeights((prev) => (prev.length === 0 ? prev : []));
      setVisibleRange({ start: 0, end: 2 });
      return;
    }

    const fallbackWidth =
      window.innerWidth >= 1024
        ? Math.min(800, window.innerWidth * 0.8)
        : Math.min(window.innerWidth * 0.95, window.innerWidth);
    const effectiveWidth = width > 0 ? width : fallbackWidth;
    const defaultHeight = Math.min(window.innerHeight * 0.7, effectiveWidth * 1.5);

    // Keep measured heights for existing pages and only append defaults for newly appended pages.
    // Full reset here would make the scroll-anchor jump backward when seamless pages are appended.
    setImageHeights((prev) => {
      const next = prev.slice(0, length);
      while (next.length < length) {
        next.push(defaultHeight);
      }
      if (next.length === prev.length && next.every((h, idx) => h === prev[idx])) {
        return prev;
      }
      return next;
    });

    setContainerHeight((prev) => {
      if (prev > 0) return prev;
      return window.innerHeight - 100;
    });

    setVisibleRange((prev) => {
      const maxIndex = length - 1;
      const start = Math.max(0, Math.min(prev.start, maxIndex));
      const end = Math.max(start, Math.min(prev.end, maxIndex));
      if (prev.start === start && prev.end === end) return prev;
      return { start, end };
    });
  });

  createTrackedEffect(() => {
    const mode = readValue(readingMode);
    if (mode !== 'webtoon') return;
    readValue(contentWidth);
    const pageList = readValue(pages);

    setImageHeights((prev) => {
      let changed = false;
      const next = [...prev];

      imageRefs.current.forEach((img, index) => {
        const page = pageList[index];
        if (!page || page.type !== 'image') return;
        if (!img || !img.complete || img.naturalHeight <= 0) return;

        const measuredHeight = getImageHeight(img.naturalWidth, img.naturalHeight);
        const current = next[index];
        if (current && Math.abs(current - measuredHeight) <= 2) return;
        next[index] = measuredHeight;
        changed = true;
      });

      return changed ? next : prev;
    });
  });

  return {
    get visibleRange() {
      return visibleRange();
    },
    get imageHeights() {
      return imageHeights();
    },
    setImageHeights,
    get containerHeight() {
      return containerHeight();
    },
    get prefixHeights() {
      return prefixHeights();
    },
    get totalHeight() {
      return totalHeight();
    },
    handleWebtoonScroll,
    getIndexAtOffset: findIndexAtOffset,
    setVisibleRange,
    setContainerHeight,
  } as const;
}
