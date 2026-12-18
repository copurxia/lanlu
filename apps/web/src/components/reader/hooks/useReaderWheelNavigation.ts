import { createTrackedEffect, onSettled } from 'solid-js';
import type { PageInfo } from '@/lib/services/archive-service';
import { getHtmlSpreadMetrics, getHtmlSpreadSlotOffset, stepHtmlSpread } from '@/components/reader/utils/html-spread';
import { useJumpCountdown, type ReaderJumpTarget, type ReaderTranslate } from '@/components/reader/hooks/useJumpCountdown';

const EDGE_THRESHOLD_PX = 8;
const SPREAD_WHEEL_TRIGGER = 36;
const SPREAD_WHEEL_LOCK_MS = 380;
const PAGE_WHEEL_TRIGGER = 28;
const PAGE_WHEEL_LOCK_MS = 280;

type MaybeAccessor<T> = T | (() => T);

function readValue<T>(value: MaybeAccessor<T>): T {
  return typeof value === 'function' ? (value as () => T)() : value;
}

function isScrollable(el: HTMLElement | null): el is HTMLElement {
  if (!el) return false;
  return el.scrollHeight > el.clientHeight + 1 || el.scrollWidth > el.clientWidth + 1;
}

function resolveActiveHtmlContainer(targetEl: HTMLElement | null): HTMLElement | null {
  const inner = targetEl?.closest?.('.html-content-container') as HTMLElement | null;
  const outer = targetEl?.closest?.('.reader-html-page-container') as HTMLElement | null;

  if (outer?.classList.contains('reader-html-spread-container')) return outer;
  if (isScrollable(inner)) return inner;
  if (isScrollable(outer)) return outer;
  return inner || outer;
}

function isEditableTarget(target: EventTarget | null): boolean {
  if (!(target instanceof HTMLElement)) return false;
  if (target instanceof HTMLInputElement) return true;
  if (target instanceof HTMLTextAreaElement) return true;
  if (target instanceof HTMLSelectElement) return true;
  return target.isContentEditable;
}

export function useReaderWheelNavigation(input: {
  pages: MaybeAccessor<PageInfo[]>;
  currentPage: MaybeAccessor<number>;
  readingMode: MaybeAccessor<'single-ltr' | 'single-rtl' | 'single-ttb' | 'webtoon'>;
  autoHideEnabled: MaybeAccessor<boolean>;
  showToolbar: MaybeAccessor<boolean>;
  hideToolbar: () => void;
  onPrevPage: () => void;
  onNextPage: () => void;
  t: ReaderTranslate;
  webtoonContainerRef?: { current: HTMLDivElement | null };
  isCollectionEndPage?: MaybeAccessor<boolean>;
  onWebtoonStartPrev?: () => void;
  onWebtoonEndNext?: () => void;
}) {
  const {
    pages,
    currentPage,
    readingMode,
    autoHideEnabled,
    showToolbar,
    hideToolbar,
    onPrevPage,
    onNextPage,
    t,
    webtoonContainerRef,
  } = input;

  const countdown = useJumpCountdown(t);
  const spreadWheelAccumRef = { current: 0 };
  const spreadWheelLockUntilRef = { current: 0 };
  const pageWheelAccumRef = { current: 0 };
  const pageWheelLockUntilRef = { current: 0 };

  const scrollLongPageContainer = (target: 'top' | 'bottom') => {
    const startedAt = performance.now();
    let lastScrollHeight = 0;

    const tick = () => {
      const el = document.querySelector('.long-page-scroll-container') as HTMLElement | null;
      if (!el) {
        if (performance.now() - startedAt < 2000) requestAnimationFrame(tick);
        return;
      }

      if (target === 'top') {
        el.scrollTop = 0;
        return;
      }

      const { scrollHeight, clientHeight } = el;
      el.scrollTop = scrollHeight;

      const canScroll = scrollHeight > clientHeight + 1;
      const changed = scrollHeight !== lastScrollHeight;
      lastScrollHeight = scrollHeight;

      if ((changed || !canScroll) && performance.now() - startedAt < 2000) {
        requestAnimationFrame(tick);
      }
    };

    requestAnimationFrame(tick);
  };

  const startCountdown = (target: ReaderJumpTarget, onDone: () => void) => {
    spreadWheelAccumRef.current = 0;
    pageWheelAccumRef.current = 0;
    countdown.start(target, onDone);
  };

  createTrackedEffect(() => {
    if (readValue(readingMode) === 'webtoon' && countdown.active) {
      countdown.cancel();
    }
  });

  onSettled(() => {
    return () => {
      spreadWheelAccumRef.current = 0;
      pageWheelAccumRef.current = 0;
    };
  });

  const handleWheel = (e: WheelEvent) => {
    if (e.ctrlKey || e.metaKey) return; // allow pinch/wheel browser zoom
    if (isEditableTarget(e.target)) return;
    if (typeof document !== 'undefined' && document.querySelector('[role="dialog"][aria-modal="true"]')) return;

    const targetEl = e.target as HTMLElement | null;
    if (targetEl?.closest?.('[data-reader-overlay="true"]')) return;

    const mode = readValue(readingMode);
    const countingDown = countdown.active;

    if (readValue(autoHideEnabled) && readValue(showToolbar)) {
      hideToolbar();
    }

    if (mode === 'webtoon') {
      if (countingDown) countdown.cancel();

      const container = webtoonContainerRef?.current;
      if (!container) return;
      const atTop = container.scrollTop <= 5;
      const atBottom = container.scrollTop + container.clientHeight >= container.scrollHeight - 5;

      if (readValue(currentPage) <= 0 && atTop && e.deltaY < 0 && input.onWebtoonStartPrev) {
        e.preventDefault();
        input.onWebtoonStartPrev();
        return;
      }

      if (readValue(input.isCollectionEndPage ?? false) && input.onWebtoonEndNext) {
        if (atBottom && e.deltaY > 0) {
          e.preventDefault();
          input.onWebtoonEndNext();
        }
      }
      return;
    }

    const longPageContainer = targetEl?.closest?.('.long-page-scroll-container') as HTMLElement | null;
    if (longPageContainer) {
      const scrollTop = longPageContainer.scrollTop;
      const scrollHeight = longPageContainer.scrollHeight;
      const clientHeight = longPageContainer.clientHeight;
      const isAtTop = scrollTop <= 5;
      const isAtBottom = scrollTop >= scrollHeight - clientHeight - 5;

      const deltaY = e.deltaY;

      if (countingDown) {
        e.preventDefault();
        if (!((isAtTop && deltaY < 0) || (isAtBottom && deltaY > 0))) {
          countdown.cancel();
        }
        return;
      }

      if (isAtTop && deltaY < 0) {
        e.preventDefault();
        startCountdown('prevPage', () => {
          onPrevPage();
          scrollLongPageContainer('bottom');
        });
        return;
      }

      if (isAtBottom && deltaY > 0) {
        e.preventDefault();
        startCountdown('nextPage', () => {
          onNextPage();
          scrollLongPageContainer('top');
        });
      }

      return;
    }

    const pageList = readValue(pages);
    const page = readValue(currentPage);
    const isHtmlPage = pageList[page]?.type === 'html';

    if (isHtmlPage) {
      const htmlContainer = resolveActiveHtmlContainer(targetEl);

      if (htmlContainer) {
        const isHorizontalSpread = htmlContainer.classList.contains('reader-html-spread-container');
        const primaryDelta = Math.abs(e.deltaX) > Math.abs(e.deltaY) ? e.deltaX : e.deltaY;

        if (isHorizontalSpread) {
          const metrics = getHtmlSpreadMetrics(htmlContainer);
          const isAtStart = metrics.scrollLeft <= EDGE_THRESHOLD_PX;
          const isAtEnd = metrics.scrollLeft >= metrics.maxScrollLeft - EDGE_THRESHOLD_PX;
          const now = performance.now();
          const direction = primaryDelta < 0 ? 'prev' : primaryDelta > 0 ? 'next' : null;

          if (countingDown) {
            e.preventDefault();
            if (!((isAtStart && primaryDelta < 0) || (isAtEnd && primaryDelta > 0))) {
              countdown.cancel();
            }
            return;
          }

          if (!direction) return;

          e.preventDefault();

          if (now < spreadWheelLockUntilRef.current) {
            return;
          }

          const prevAccum = spreadWheelAccumRef.current;
          spreadWheelAccumRef.current = prevAccum !== 0 && Math.sign(prevAccum) !== Math.sign(primaryDelta)
            ? primaryDelta
            : prevAccum + primaryDelta;

          if (Math.abs(spreadWheelAccumRef.current) < SPREAD_WHEEL_TRIGGER) {
            return;
          }

          spreadWheelAccumRef.current = 0;

          if ((direction === 'prev' && isAtStart) || (direction === 'next' && isAtEnd)) {
            startCountdown(direction === 'prev' ? 'prevPage' : 'nextPage', () => {
              if (direction === 'prev') {
                onPrevPage();
                setTimeout(() => {
                  const el = document.querySelector('.reader-html-spread-container') as HTMLElement | null;
                  if (el) {
                    const endMetrics = getHtmlSpreadMetrics(el);
                    el.scrollLeft = getHtmlSpreadSlotOffset(
                      endMetrics.maxScrollLeft,
                      endMetrics.step,
                      endMetrics.maxSlot
                    );
                  }
                }, 100);
              } else {
                onNextPage();
                setTimeout(() => {
                  const el = document.querySelector('.reader-html-spread-container') as HTMLElement | null;
                  if (el) el.scrollLeft = 0;
                }, 100);
              }
            });
            return;
          }

          if (stepHtmlSpread(htmlContainer, direction)) {
            spreadWheelLockUntilRef.current = now + SPREAD_WHEEL_LOCK_MS;
          }
          return;
        }

        const scrollTop = htmlContainer.scrollTop;
        const scrollHeight = htmlContainer.scrollHeight;
        const clientHeight = htmlContainer.clientHeight;
        const isAtTop = scrollTop <= EDGE_THRESHOLD_PX;
        const isAtBottom = scrollTop >= scrollHeight - clientHeight - EDGE_THRESHOLD_PX;
        const deltaY = e.deltaY;

        if (countingDown) {
          e.preventDefault();
          if (!((isAtTop && deltaY < 0) || (isAtBottom && deltaY > 0))) {
            countdown.cancel();
          }
          return;
        }

        if (isAtTop && deltaY < 0) {
          e.preventDefault();
          startCountdown('prevPage', () => {
            onPrevPage();
            setTimeout(() => {
              const el = document.querySelector('.reader-html-page-container, .html-content-container') as HTMLElement | null;
              if (el) el.scrollTop = el.scrollHeight;
            }, 100);
          });
        } else if (isAtBottom && deltaY > 0) {
          e.preventDefault();
          startCountdown('nextPage', () => {
            onNextPage();
            setTimeout(() => {
              const el = document.querySelector('.reader-html-page-container, .html-content-container') as HTMLElement | null;
              if (el) el.scrollTop = 0;
            }, 100);
          });
        }

        return;
      }
    }

    const deltaX = e.deltaX;
    const deltaY = e.deltaY;
    const primaryDelta = Math.abs(deltaX) > Math.abs(deltaY) ? deltaX : deltaY;
    if (primaryDelta === 0) return;

    // Accumulate small wheel/trackpad deltas and lock briefly so one gesture
    // turns a single page instead of racing through several.
    const now = performance.now();
    if (now < pageWheelLockUntilRef.current) return;

    const prevAccum = pageWheelAccumRef.current;
    pageWheelAccumRef.current = prevAccum !== 0 && Math.sign(prevAccum) !== Math.sign(primaryDelta)
      ? primaryDelta
      : prevAccum + primaryDelta;

    if (Math.abs(pageWheelAccumRef.current) < PAGE_WHEEL_TRIGGER) return;
    const delta = pageWheelAccumRef.current;
    pageWheelAccumRef.current = 0;
    pageWheelLockUntilRef.current = now + PAGE_WHEEL_LOCK_MS;

    if (mode === 'single-rtl') {
      if (delta > 0) {
        onPrevPage();
      } else {
        onNextPage();
      }
    } else if (mode === 'single-ttb') {
      if (delta > 0) {
        onNextPage();
      } else {
        onPrevPage();
      }
    } else if (delta > 0) {
      onNextPage();
    } else {
      onPrevPage();
    }
  };

  onSettled(() => {
    window.addEventListener('wheel', handleWheel, { passive: false });
    return () => {
      window.removeEventListener('wheel', handleWheel);
    };
  });
}
