import { createSignal } from 'solid-js';

const TAP_MOVE_THRESHOLD_PX = 10;
const TAP_MAX_DURATION_MS = 350;
const IGNORE_CLICK_AFTER_TOUCH_MS = 800;

type MaybeAccessor<T> = T | (() => T);

function readValue<T>(value: MaybeAccessor<T>): T {
  return typeof value === 'function' ? (value as () => T)() : value;
}

function getDistance(touch1: Touch, touch2: Touch) {
  const dx = touch1.clientX - touch2.clientX;
  const dy = touch1.clientY - touch2.clientY;
  return Math.sqrt(dx * dx + dy * dy);
}

function isInteractiveTarget(target: EventTarget | null) {
  if (!(target instanceof HTMLElement)) return false;
  return Boolean(
    target.closest('a,button,input,textarea,select,option,[role="button"],[role="link"],[data-no-reader-tap]')
  );
}

function isHtmlContentTarget(target: EventTarget | null) {
  if (!(target instanceof HTMLElement)) return false;
  return Boolean(target.closest('.html-content-container'));
}

export function getTapTurnAction(
  readerAreaEl: HTMLDivElement | null,
  clientX: number,
  clientY: number,
  readingMode: 'single-ltr' | 'single-rtl' | 'single-ttb' | 'webtoon' = 'single-ltr'
) {
  if (!readerAreaEl) return 'none' as const;
  const rect = readerAreaEl.getBoundingClientRect();
  const x = clientX - rect.left;
  const y = clientY - rect.top;
  if (x < 0 || y < 0 || x > rect.width || y > rect.height) return 'none' as const;

  const clamp = (value: number, min: number, max: number) => Math.max(min, Math.min(max, value));
  const edgeW = clamp(rect.width * 0.22, 72, Math.min(320, rect.width * 0.45));
  const edgeH = clamp(rect.height * 0.22, 72, Math.min(320, rect.height * 0.45));

  const inLeft = x <= edgeW;
  const inRight = x >= rect.width - edgeW;
  const inTop = y <= edgeH;
  const inBottom = y >= rect.height - edgeH;

  if (!(inLeft || inRight || inTop || inBottom)) return 'none' as const;

  const leftDist = x;
  const rightDist = rect.width - x;
  const topDist = y;
  const bottomDist = rect.height - y;
  const minDist = Math.min(leftDist, rightDist, topDist, bottomDist);

  const spatial = minDist === rightDist || minDist === bottomDist ? 'next' : 'prev';
  if (readingMode === 'single-rtl') return spatial === 'next' ? 'prev' as const : 'next' as const;
  return spatial === 'next' ? 'next' as const : 'prev' as const;
}

export function useReaderInteractionHandlers(input: {
  readerAreaRef: { current: HTMLDivElement | null };
  readingMode: MaybeAccessor<'single-ltr' | 'single-rtl' | 'single-ttb' | 'webtoon'>;
  tapTurnPageEnabled: MaybeAccessor<boolean>;
  autoHideEnabled: MaybeAccessor<boolean>;
  showToolbar: MaybeAccessor<boolean>;
  onToggleToolbar: () => void;
  onHideToolbar: () => void;
  onPrevPage: () => void;
  onNextPage: () => void;
  onWebtoonStartPrev?: () => void;
  onWebtoonEndNext?: () => void;
  currentPage: MaybeAccessor<number>;
  setCurrentPage: (page: number) => void;
  pagesLength: MaybeAccessor<number>;
  webtoonContainerRef: { current: HTMLDivElement | null };
  imageHeights: MaybeAccessor<number[]>;
  containerHeight: MaybeAccessor<number>;
  setScale: (value: number | ((prev: number) => number)) => void;
}) {
  const {
    readerAreaRef,
    readingMode,
    tapTurnPageEnabled,
    autoHideEnabled,
    showToolbar,
    onToggleToolbar,
    onHideToolbar,
    onPrevPage,
    onNextPage,
    currentPage,
    setCurrentPage,
    pagesLength,
    webtoonContainerRef,
    imageHeights,
    containerHeight,
    setScale,
  } = input;

  const [touchStart, setTouchStart] = createSignal<{ x: number; y: number } | null>(null);
  const [touchEnd, setTouchEnd] = createSignal<{ x: number; y: number } | null>(null);
  const [lastTouchDistance, setLastTouchDistance] = createSignal(0);

  const tapStartRef: { current: { x: number; y: number; time: number } | null } = { current: null };
  const tapMovedRef = { current: false };
  const lastTouchAtRef = { current: 0 };

  const runTapTurnAction = (action: 'prev' | 'next') => {
    const mode = readValue(readingMode);
    if (readValue(autoHideEnabled) && readValue(showToolbar)) {
      onHideToolbar();
    }

    const page = readValue(currentPage);
    const length = readValue(pagesLength);

    if (mode === 'webtoon' && webtoonContainerRef.current) {
      if (action === 'prev' && page <= 0 && input.onWebtoonStartPrev) {
        input.onWebtoonStartPrev();
        return;
      }
      if (action === 'next' && page >= length - 1 && input.onWebtoonEndNext) {
        input.onWebtoonEndNext();
        return;
      }

      const nextPage =
        action === 'prev'
          ? Math.max(0, page - 1)
          : Math.min(length - 1, page + 1);

      setCurrentPage(nextPage);

      const heights = readValue(imageHeights);
      const height = readValue(containerHeight);

      requestAnimationFrame(() => {
        const container = webtoonContainerRef.current;
        if (!container) return;
        let accumulatedHeight = 0;
        for (let i = 0; i < nextPage; i++) {
          accumulatedHeight += heights[i] || height || window.innerHeight * 0.7;
        }
        container.scrollTop = accumulatedHeight;
      });

      return;
    }

    if (action === 'prev') {
      onPrevPage();
    } else {
      onNextPage();
    }
  };

  const onTouchStart = (e: TouchEvent) => {
    lastTouchAtRef.current = Date.now();
    const mode = readValue(readingMode);

    if (e.touches.length === 1) {
      tapStartRef.current = {
        x: e.touches[0].clientX,
        y: e.touches[0].clientY,
        time: Date.now(),
      };
      tapMovedRef.current = false;
    } else {
      tapStartRef.current = null;
      tapMovedRef.current = true;
    }

    if (mode === 'webtoon') return;

    if (e.touches.length === 1) {
      setTouchEnd(null);
      setTouchStart({ x: e.touches[0].clientX, y: e.touches[0].clientY });
    } else if (e.touches.length === 2) {
      const distance = getDistance(e.touches[0] as Touch, e.touches[1] as Touch);
      setLastTouchDistance(distance);
      setTouchStart(null);
    }
  };

  const onTouchMove = (e: TouchEvent) => {
    lastTouchAtRef.current = Date.now();
    const mode = readValue(readingMode);

    if (e.touches.length === 1 && tapStartRef.current) {
      const dx = e.touches[0].clientX - tapStartRef.current.x;
      const dy = e.touches[0].clientY - tapStartRef.current.y;
      if (Math.abs(dx) > TAP_MOVE_THRESHOLD_PX || Math.abs(dy) > TAP_MOVE_THRESHOLD_PX) {
        tapMovedRef.current = true;
      }
    } else if (e.touches.length > 1) {
      tapMovedRef.current = true;
    }

    if (mode === 'webtoon') return;

    const start = touchStart();
    const lastDistance = lastTouchDistance();
    if (e.touches.length === 1 && start) {
      setTouchEnd({ x: e.touches[0].clientX, y: e.touches[0].clientY });
    } else if (e.touches.length === 2) {
      e.preventDefault();
      const distance = getDistance(e.touches[0] as Touch, e.touches[1] as Touch);
      if (lastDistance > 0) {
        const scaleChange = distance / lastDistance;
        setScale((prev) => Math.min(Math.max(prev * scaleChange, 0.5), 3));
      }
      setLastTouchDistance(distance);
    }
  };

  const onTouchEnd = (e: TouchEvent) => {
    lastTouchAtRef.current = Date.now();
    const mode = readValue(readingMode);

    const start = tapStartRef.current;
    const now = Date.now();
    const duration = start ? now - start.time : Infinity;
    const endTouch = e.changedTouches?.[0];
    const movedByEnd =
      Boolean(start && endTouch) &&
      (Math.abs(endTouch.clientX - start!.x) > TAP_MOVE_THRESHOLD_PX ||
        Math.abs(endTouch.clientY - start!.y) > TAP_MOVE_THRESHOLD_PX);
    const moved = tapMovedRef.current || movedByEnd;
    const isTap = Boolean(start && !moved && duration <= TAP_MAX_DURATION_MS);

    if (isTap) {
      if (isHtmlContentTarget(e.target) || isInteractiveTarget(e.target)) {
        tapStartRef.current = null;
        tapMovedRef.current = false;
        return;
      }

      if (readValue(tapTurnPageEnabled) && endTouch) {
        const action = getTapTurnAction(readerAreaRef.current, endTouch.clientX, endTouch.clientY, mode);
        if (action === 'prev' || action === 'next') {
          runTapTurnAction(action);
          tapStartRef.current = null;
          tapMovedRef.current = false;
          setTouchStart(null);
          setTouchEnd(null);
          setLastTouchDistance(0);
          return;
        }
      }

      onToggleToolbar();
      tapStartRef.current = null;
      tapMovedRef.current = false;
      setTouchStart(null);
      setTouchEnd(null);
      setLastTouchDistance(0);
      return;
    }

    if (readValue(autoHideEnabled) && readValue(showToolbar) && moved) {
      onHideToolbar();
    }

    tapStartRef.current = null;
    tapMovedRef.current = false;

    const startPos = touchStart();
    const endPos = touchEnd();
    if (!startPos || !endPos) {
      setLastTouchDistance(0);
      return;
    }

    if (mode === 'webtoon') {
      setTouchStart(null);
      setTouchEnd(null);
      setLastTouchDistance(0);
      return;
    }

    const deltaX = startPos.x - endPos.x;
    const deltaY = startPos.y - endPos.y;
    const isHorizontalSwipe = Math.abs(deltaX) > Math.abs(deltaY);
    const isSwipe = Math.abs(deltaX) > 50 || Math.abs(deltaY) > 50;

    if (isSwipe) {
      if (isHorizontalSwipe) {
        if (mode === 'single-rtl') {
          if (deltaX > 50) {
            onPrevPage();
          } else if (deltaX < -50) {
            onNextPage();
          }
        } else {
          if (deltaX > 50) {
            onNextPage();
          } else if (deltaX < -50) {
            onPrevPage();
          }
        }
      } else {
        if (mode === 'single-ttb') {
          if (deltaY > 50) {
            onNextPage();
          } else if (deltaY < -50) {
            onPrevPage();
          }
        }
      }
    }

    setTouchStart(null);
    setTouchEnd(null);
    setLastTouchDistance(0);
  };

  const onClick = (e: MouseEvent) => {
    if (isHtmlContentTarget(e.target) || isInteractiveTarget(e.target)) return;
    if (Date.now() - lastTouchAtRef.current < IGNORE_CLICK_AFTER_TOUCH_MS) return;

    if (readValue(tapTurnPageEnabled)) {
      const action = getTapTurnAction(readerAreaRef.current, e.clientX, e.clientY, readValue(readingMode));
      if (action === 'prev' || action === 'next') {
        runTapTurnAction(action);
        return;
      }
    }

    onToggleToolbar();
  };

  return {
    onClick,
    onTouchStart,
    onTouchMove,
    onTouchEnd,
  };
}
