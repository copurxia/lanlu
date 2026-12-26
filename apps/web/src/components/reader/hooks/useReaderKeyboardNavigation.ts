import { onSettled } from 'solid-js';
import type { ReadingMode } from '@/hooks/use-reader-settings';

type MaybeAccessor<T> = T | (() => T);

function readValue<T>(value: MaybeAccessor<T>): T {
  return typeof value === 'function' ? (value as () => T)() : value;
}

function isEditableTarget(target: EventTarget | null): boolean {
  if (!(target instanceof HTMLElement)) return false;
  if (target instanceof HTMLInputElement) return true;
  if (target instanceof HTMLTextAreaElement) return true;
  if (target instanceof HTMLSelectElement) return true;
  return target.isContentEditable;
}

function isActivatableTarget(target: EventTarget | null): boolean {
  if (!(target instanceof HTMLElement)) return false;
  return Boolean(target.closest('button, a, [role="button"], [role="menuitem"], [role="option"], [role="slider"]'));
}

const WEBTOON_SCROLL_RATIO = 0.85;

export function useReaderKeyboardNavigation({
  readingMode,
  onPrevPage,
  onNextPage,
  onGoFirstPage,
  onGoLastPage,
  onToggleFullscreen,
  onZoomIn,
  onZoomOut,
  onResetZoom,
  webtoonContainerRef,
}: {
  readingMode: MaybeAccessor<ReadingMode>;
  onPrevPage: () => void;
  onNextPage: () => void;
  onGoFirstPage?: () => void;
  onGoLastPage?: () => void;
  onToggleFullscreen?: () => void;
  onZoomIn?: () => void;
  onZoomOut?: () => void;
  onResetZoom?: () => void;
  webtoonContainerRef?: { current: HTMLDivElement | null };
}) {
  const handleKeyDown = (e: KeyboardEvent) => {
    if (e.defaultPrevented || e.repeat) return;
    if (isEditableTarget(e.target)) return;
    if (e.metaKey || e.ctrlKey || e.altKey) return;
    if (typeof document !== 'undefined' && document.querySelector('[role="dialog"][aria-modal="true"]')) return;

    const mode = readValue(readingMode);
    const key = e.key;

    if (key === 'f' || key === 'F') {
      if (!onToggleFullscreen || e.shiftKey) return;
      e.preventDefault();
      onToggleFullscreen();
      return;
    }

    if (onZoomIn && (key === '+' || key === '=')) {
      e.preventDefault();
      onZoomIn();
      return;
    }
    if (onZoomOut && (key === '-' || key === '_')) {
      e.preventDefault();
      onZoomOut();
      return;
    }
    if (onResetZoom && key === '0') {
      e.preventDefault();
      onResetZoom();
      return;
    }

    const isSpace = key === ' ' || key === 'Spacebar';
    if (isSpace && isActivatableTarget(e.target)) return;

    if (mode === 'webtoon') {
      const container = webtoonContainerRef?.current;
      if (!container) return;
      const step = Math.max(120, container.clientHeight * WEBTOON_SCROLL_RATIO);
      let handled = true;
      if (isSpace && !e.shiftKey) {
        container.scrollBy({ top: step, behavior: 'smooth' });
      } else if (isSpace && e.shiftKey) {
        container.scrollBy({ top: -step, behavior: 'smooth' });
      } else if (key === 'PageDown') {
        container.scrollBy({ top: step, behavior: 'smooth' });
      } else if (key === 'PageUp') {
        container.scrollBy({ top: -step, behavior: 'smooth' });
      } else if (key === 'Home') {
        container.scrollTo({ top: 0, behavior: 'smooth' });
      } else if (key === 'End') {
        container.scrollTo({ top: container.scrollHeight, behavior: 'smooth' });
      } else {
        handled = false;
      }
      if (handled) e.preventDefault();
      return;
    }

    const goPrev = () => {
      e.preventDefault();
      onPrevPage();
    };
    const goNext = () => {
      e.preventDefault();
      onNextPage();
    };

    switch (key) {
      case 'ArrowLeft':
        if (mode === 'single-rtl') {
          goNext();
        } else {
          goPrev();
        }
        break;
      case 'ArrowRight':
        if (mode === 'single-rtl') {
          goPrev();
        } else {
          goNext();
        }
        break;
      case 'ArrowUp':
        if (mode === 'single-ttb') {
          goPrev();
        }
        break;
      case 'ArrowDown':
        if (mode === 'single-ttb') {
          goNext();
        }
        break;
      case ' ':
      case 'Spacebar':
        if (e.shiftKey) {
          if (!isActivatableTarget(e.target)) goPrev();
        } else if (!isActivatableTarget(e.target)) {
          goNext();
        }
        break;
      case 'PageUp':
        goPrev();
        break;
      case 'PageDown':
        goNext();
        break;
      case 'Home':
        if (onGoFirstPage) {
          e.preventDefault();
          onGoFirstPage();
        }
        break;
      case 'End':
        if (onGoLastPage) {
          e.preventDefault();
          onGoLastPage();
        }
        break;
    }
  };

  onSettled(() => {
    window.addEventListener('keydown', handleKeyDown);
    return () => {
      window.removeEventListener('keydown', handleKeyDown);
    };
  });
}
