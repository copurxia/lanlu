import { createTrackedEffect } from 'solid-js';
import { useJumpCountdown, type ReaderTranslate } from '@/components/reader/hooks/useJumpCountdown';

type MaybeAccessor<T> = T | (() => T);

function readValue<T>(value: MaybeAccessor<T>): T {
  return typeof value === 'function' ? (value as () => T)() : value;
}

export function useReaderVideoAutoNext({
  currentPage,
  pagesLength,
  doublePageMode,
  splitCoverMode,
  onNextPage,
  t,
}: {
  currentPage: MaybeAccessor<number>;
  pagesLength: MaybeAccessor<number>;
  doublePageMode: MaybeAccessor<boolean>;
  splitCoverMode: MaybeAccessor<boolean>;
  onNextPage: () => void;
  t: ReaderTranslate;
}) {
  const countdown = useJumpCountdown(t);

  // Clear countdown when page changes
  createTrackedEffect(() => {
    readValue(currentPage);
    countdown.cancel();
  });

  const handleVideoEnded = (pageIndex: number) => {
    const page = readValue(currentPage);
    const length = readValue(pagesLength);
    const doublePage = readValue(doublePageMode);
    const splitCover = readValue(splitCoverMode);
    const isCountingDown = countdown.active;

    // Only handle video ended for the current page (or current + 1 in double page mode)
    const isCurrentPage = pageIndex === page;
    const isNextPageInDoubleMode =
      doublePage &&
      !splitCover &&
      page === 0 &&
      pageIndex === page + 1;

    if (!isCurrentPage && !isNextPageInDoubleMode) {
      return;
    }

    // Check if there's a next page
    if (doublePage) {
      if (page >= length - (splitCover && page === 0 ? 1 : 2)) {
        return;
      }
    } else {
      if (page >= length - 1) {
        return;
      }
    }

    // If already showing countdown, don't start another
    if (isCountingDown) {
      return;
    }

    countdown.start('nextPage', onNextPage);
  };

  return {
    handleVideoEnded,
    get showAutoNextCountdown() {
      return countdown.active;
    },
    clearVideoAutoNextCountdown: countdown.cancel,
  };
}
