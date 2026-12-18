import { createTrackedEffect, onSettled } from 'solid-js';
import { ArchiveService } from '@/lib/services/archive-service';
import { logger } from '@/lib/utils/logger';
import type { ReaderItemType } from '@/features/reader/domain/models/reader-item';
import { computeProgressPage } from '@/features/reader/application/use-cases/compute-progress-page';

type MaybeAccessor<T> = T | (() => T);

function readValue<T>(value: MaybeAccessor<T>): T {
  return typeof value === 'function' ? (value as () => T)() : value;
}

export function useReaderProgressTracking({
  id,
  currentPage,
  pagesLength,
  doublePageMode,
  splitCoverMode,
  currentItemType,
}: {
  id: MaybeAccessor<string | null>;
  currentPage: MaybeAccessor<number>;
  pagesLength: MaybeAccessor<number>;
  doublePageMode: MaybeAccessor<boolean>;
  splitCoverMode: MaybeAccessor<boolean>;
  currentItemType?: MaybeAccessor<ReaderItemType | null>;
}) {
  const imageLoadTimeoutRef: { current: ReturnType<typeof setTimeout> | null } = { current: null };
  const currentPageRef: { current: number } = { current: 0 };

  const updateReadingProgress = async (page: number) => {
    const archiveId = readValue(id);
    if (!archiveId) return;

    try {
      const actualPage = computeProgressPage({
        currentPage: page,
        pagesLength: readValue(pagesLength),
        doublePageMode: readValue(doublePageMode),
        splitCoverMode: readValue(splitCoverMode),
        currentItemType: currentItemType !== undefined ? readValue(currentItemType) : undefined,
      });

      await ArchiveService.updateProgress(archiveId, actualPage + 1);
    } catch (err) {
      logger.operationFailed('update reading progress', err);
    }
  };

  createTrackedEffect(() => {
    currentPageRef.current = readValue(currentPage);
  });

  createTrackedEffect(() => {
    const page = readValue(currentPage);
    const length = readValue(pagesLength);
    if (length > 0 && page >= 0) {
      if (imageLoadTimeoutRef.current) {
        clearTimeout(imageLoadTimeoutRef.current);
      }

      imageLoadTimeoutRef.current = setTimeout(() => {
        void updateReadingProgress(page);
      }, 500);

      return () => {
        if (imageLoadTimeoutRef.current) {
          clearTimeout(imageLoadTimeoutRef.current);
        }
      };
    }
  });

  // Flush immediately when the tab is hidden or closed so progress is not lost
  // between the debounce window and unmount.
  onSettled(() => {
    const flush = () => {
      const length = readValue(pagesLength);
      if (length > 0 && currentPageRef.current >= 0) {
        void updateReadingProgress(currentPageRef.current);
      }
    };
    const handleVisibility = () => {
      if (document.visibilityState === 'hidden') flush();
    };
    window.addEventListener('pagehide', flush);
    document.addEventListener('visibilitychange', handleVisibility);
    return () => {
      window.removeEventListener('pagehide', flush);
      document.removeEventListener('visibilitychange', handleVisibility);
    };
  });

  createTrackedEffect(() => {
    // Track the same reactive inputs the original cleanup dependency list watched.
    readValue(pagesLength);
    readValue(id);
    readValue(doublePageMode);
    readValue(splitCoverMode);
    if (currentItemType !== undefined) readValue(currentItemType);

    return () => {
      const length = readValue(pagesLength);
      if (length > 0 && currentPageRef.current >= 0) {
        void updateReadingProgress(currentPageRef.current);
      }
    };
  });
}
