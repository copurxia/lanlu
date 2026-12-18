import { createSignal, createTrackedEffect, onSettled } from 'solid-js';
import { toast } from '@/lib/ui/feedback';

const COUNTDOWN_DURATION = 3;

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
}: {
  currentPage: MaybeAccessor<number>;
  pagesLength: MaybeAccessor<number>;
  doublePageMode: MaybeAccessor<boolean>;
  splitCoverMode: MaybeAccessor<boolean>;
  onNextPage: () => void;
}) {
  const [showAutoNextCountdown, setShowAutoNextCountdown] = createSignal(false);
  const countdownSecondsRef = { current: COUNTDOWN_DURATION };
  const countdownTimeoutRef: { current: ReturnType<typeof setInterval> | null } = { current: null };
  const countdownToastId: { current: string | number | null } = { current: null };

  const clearCountdown = () => {
    if (countdownTimeoutRef.current) {
      clearInterval(countdownTimeoutRef.current);
      countdownTimeoutRef.current = null;
    }
    if (countdownToastId.current !== null) {
      toast.dismiss(countdownToastId.current);
      countdownToastId.current = null;
    }
    setShowAutoNextCountdown(false);
    countdownSecondsRef.current = COUNTDOWN_DURATION;
  };

  // Cleanup on unmount
  onSettled(() => {
    return () => {
      clearCountdown();
    };
  });

  // Clear countdown when page changes
  createTrackedEffect(() => {
    readValue(currentPage);
    clearCountdown();
  });

  const handleVideoEnded = (pageIndex: number) => {
    const page = readValue(currentPage);
    const length = readValue(pagesLength);
    const doublePage = readValue(doublePageMode);
    const splitCover = readValue(splitCoverMode);
    const isCountingDown = showAutoNextCountdown();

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

    setShowAutoNextCountdown(true);
    countdownSecondsRef.current = COUNTDOWN_DURATION;

    countdownToastId.current = toast.loading(`即将跳转到下一页（${COUNTDOWN_DURATION}秒后）`, {
      duration: COUNTDOWN_DURATION * 1000,
      action: { label: '取消', onClick: () => clearCountdown() },
    });

    countdownTimeoutRef.current = setInterval(() => {
      countdownSecondsRef.current -= 1;
      if (countdownSecondsRef.current <= 0) {
        clearCountdown();
        onNextPage();
        return;
      }

      if (countdownToastId.current !== null) {
        toast.loading(`即将跳转到下一页（${countdownSecondsRef.current}秒后）`, {
          id: countdownToastId.current,
          duration: countdownSecondsRef.current * 1000,
          action: { label: '取消', onClick: () => clearCountdown() },
        });
      }
    }, 1000);
  };

  return {
    handleVideoEnded,
    get showAutoNextCountdown() {
      return showAutoNextCountdown();
    },
    clearVideoAutoNextCountdown: clearCountdown,
  };
}
