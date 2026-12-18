import { createTrackedEffect } from 'solid-js';

type MaybeAccessor<T> = T | (() => T);

function readValue<T>(value: MaybeAccessor<T>): T {
  return typeof value === 'function' ? (value as () => T)() : value;
}

export function useReaderAutoPlay({
  autoPlayMode,
  autoPlayInterval,
  readingMode,
  webtoonContainerRef,
  imageHeights,
  currentPage,
  pagesLength,
  doublePageMode,
  splitCoverMode,
  onNextPage,
  setAutoPlayMode,
}: {
  autoPlayMode: MaybeAccessor<boolean>;
  autoPlayInterval: MaybeAccessor<number>;
  readingMode: MaybeAccessor<'single-ltr' | 'single-rtl' | 'single-ttb' | 'webtoon'>;
  webtoonContainerRef: { current: HTMLDivElement | null };
  imageHeights: MaybeAccessor<number[]>;
  currentPage: MaybeAccessor<number>;
  pagesLength: MaybeAccessor<number>;
  doublePageMode: MaybeAccessor<boolean>;
  splitCoverMode: MaybeAccessor<boolean>;
  onNextPage: () => void;
  setAutoPlayMode: (value: boolean) => void;
}) {
  createTrackedEffect(() => {
    const enabled = readValue(autoPlayMode);
    const rawInterval = Number(readValue(autoPlayInterval));
    const intervalSec = Number.isFinite(rawInterval) ? Math.max(1, Math.min(60, rawInterval)) : 3;
    const mode = readValue(readingMode);
    const heights = readValue(imageHeights);
    const page = readValue(currentPage);
    const length = readValue(pagesLength);
    const doublePage = readValue(doublePageMode);
    const splitCover = readValue(splitCoverMode);
    let intervalId: ReturnType<typeof setInterval> | null = null;

    if (enabled && length > 0) {
      intervalId = setInterval(() => {
        if (mode === 'webtoon') {
          const container = webtoonContainerRef.current;
          if (!container) return;

          const currentScrollTop = container.scrollTop;
          const containerHeight = container.clientHeight;
          const scrollHeight = container.scrollHeight;

          if (currentScrollTop + containerHeight >= scrollHeight - 10) {
            setAutoPlayMode(false);
            return;
          }

          let accumulatedHeight = 0;
          let nextImagePosition = 0;

          for (let i = 0; i < heights.length; i++) {
            const imageHeight = heights[i] || containerHeight;
            accumulatedHeight += imageHeight;
            if (accumulatedHeight > currentScrollTop + containerHeight * 0.3) {
              nextImagePosition = accumulatedHeight - imageHeight;
              break;
            }
          }

          container.scrollTo({
            top: nextImagePosition + containerHeight * 0.7,
            behavior: 'smooth',
          });

          return;
        }

        if (doublePage) {
          if (page >= length - (splitCover && page === 0 ? 1 : 2)) {
            setAutoPlayMode(false);
            return;
          }
        } else if (page >= length - 1) {
          setAutoPlayMode(false);
          return;
        }

        onNextPage();
      }, intervalSec * 1000);
    }

    return () => {
      if (intervalId) clearInterval(intervalId);
    };
  });
}
