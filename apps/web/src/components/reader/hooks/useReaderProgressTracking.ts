import { createTrackedEffect, onSettled } from 'solid-js';
import { ArchiveService } from '@/lib/services/archive-service';
import { logger } from '@/lib/utils/logger';
import type { ReaderItemType } from '@/features/reader/domain/models/reader-item';
import { computeProgressPage } from '@/features/reader/application/use-cases/compute-progress-page';

type MaybeAccessor<T> = T | (() => T);

function readValue<T>(value: MaybeAccessor<T>): T {
  return typeof value === 'function' ? (value as () => T)() : value;
}

const PROGRESS_DEBOUNCE_MS = 500;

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
  let debounceTimer: ReturnType<typeof setTimeout> | null = null;
  let lastSentKey: string | null = null;
  let sendQueue: Promise<void> = Promise.resolve();

  const resolveTarget = () => {
    const archiveId = readValue(id);
    const length = readValue(pagesLength);
    const page = readValue(currentPage);
    if (!archiveId || length <= 0 || page < 0 || page >= length) return null;

    const actualPage = computeProgressPage({
      currentPage: page,
      pagesLength: length,
      doublePageMode: readValue(doublePageMode),
      splitCoverMode: readValue(splitCoverMode),
      currentItemType: currentItemType !== undefined ? readValue(currentItemType) : undefined,
    });
    const progressPage = actualPage + 1;
    return {
      archiveId,
      progressPage,
      key: `${archiveId}:${progressPage}`,
    };
  };

  const flush = () => {
    if (debounceTimer) {
      clearTimeout(debounceTimer);
      debounceTimer = null;
    }

    const target = resolveTarget();
    if (!target) return;
    // Avoid duplicate PUTs for the same archive/page (initial mount, effect
    // cleanups, visibility changes and pagehide all funnel through here).
    if (lastSentKey === target.key) return;

    lastSentKey = target.key;
    sendQueue = sendQueue.then(async () => {
      try {
        await ArchiveService.updateProgress(target.archiveId, target.progressPage);
      } catch (err) {
        if (lastSentKey === target.key) lastSentKey = null;
        logger.operationFailed('update reading progress', err);
      }
    });
  };

  const schedule = () => {
    if (debounceTimer) {
      clearTimeout(debounceTimer);
      debounceTimer = null;
    }
    debounceTimer = setTimeout(() => {
      debounceTimer = null;
      flush();
    }, PROGRESS_DEBOUNCE_MS);
  };

  createTrackedEffect(() => {
    readValue(id);
    readValue(currentPage);
    readValue(pagesLength);
    readValue(doublePageMode);
    readValue(splitCoverMode);
    if (currentItemType !== undefined) readValue(currentItemType);

    schedule();

    return () => {
      if (debounceTimer) {
        clearTimeout(debounceTimer);
        debounceTimer = null;
      }
    };
  });

  // Flush pending progress immediately when the tab is hidden/closed or the
  // reader unmounts so progress is not lost inside the debounce window.
  onSettled(() => {
    const handleVisibility = () => {
      if (document.visibilityState === 'hidden') flush();
    };
    window.addEventListener('pagehide', flush);
    document.addEventListener('visibilitychange', handleVisibility);
    return () => {
      window.removeEventListener('pagehide', flush);
      document.removeEventListener('visibilitychange', handleVisibility);
      flush();
    };
  });
}
