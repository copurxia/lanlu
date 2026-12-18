import { onSettled } from 'solid-js';
import type { ReadingMode } from '@/hooks/use-reader-settings';

type MaybeAccessor<T> = T | (() => T);

function readValue<T>(value: MaybeAccessor<T>): T {
  return typeof value === 'function' ? (value as () => T)() : value;
}

export function useReaderKeyboardNavigation({
  readingMode,
  onPrevPage,
  onNextPage,
}: {
  readingMode: MaybeAccessor<ReadingMode>;
  onPrevPage: () => void;
  onNextPage: () => void;
}) {
  const handleKeyDown = (e: KeyboardEvent) => {
    if (e.target instanceof HTMLInputElement) return;

    const mode = readValue(readingMode);
    switch (e.key) {
      case 'ArrowLeft':
        if (mode === 'single-rtl') {
          onNextPage();
        } else if (mode !== 'webtoon') {
          onPrevPage();
        }
        break;
      case 'ArrowRight':
        if (mode === 'single-rtl') {
          onPrevPage();
        } else if (mode !== 'webtoon') {
          onNextPage();
        }
        break;
      case 'ArrowUp':
        if (mode === 'single-ttb') {
          onPrevPage();
        }
        break;
      case 'ArrowDown':
        if (mode === 'single-ttb') {
          onNextPage();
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
