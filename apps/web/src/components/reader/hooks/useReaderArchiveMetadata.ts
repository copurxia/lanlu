import { createMemo, createSignal, createTrackedEffect } from 'solid-js';
import type { ArchiveMetadata } from '@/types/archive';
import { ArchiveService } from '@/lib/services/archive-service';
import { FavoriteService } from '@/lib/services/favorite-service';
import { logger } from '@/lib/utils/logger';

type MaybeAccessor<T> = T | (() => T);

function readValue<T>(value: MaybeAccessor<T>): T {
  return typeof value === 'function' ? (value as () => T)() : value;
}

export function useReaderArchiveMetadata({
  id,
  language,
}: {
  id: MaybeAccessor<string | null>;
  language: MaybeAccessor<string>;
}) {
  const [archiveTitle, setArchiveTitle] = createSignal<string>('');
  const [archiveMetadata, setArchiveMetadata] = createSignal<ArchiveMetadata | null>(null);
  const [isFavorited, setIsFavorited] = createSignal(false);

  createTrackedEffect(() => {
    const currentId = readValue(id);
    const currentLanguage = readValue(language);
    if (!currentId) {
      setArchiveMetadata(null);
      setIsFavorited(false);
      setArchiveTitle('');
      return;
    }

    let cancelled = false;
    setArchiveMetadata(null);
    setArchiveTitle('');

    (async () => {
      try {
        const metadata = await ArchiveService.getMetadata(currentId, currentLanguage);
        if (cancelled) return;
        setArchiveMetadata(metadata);
        setIsFavorited(Boolean(metadata.isfavorite));
        if (metadata.title && metadata.title.trim()) {
          setArchiveTitle(metadata.title);
        }
      } catch (metaErr) {
        logger.apiError('fetch archive metadata', metaErr);
        if (cancelled) return;
        setArchiveMetadata(null);
        setArchiveTitle('');
      }
    })();

    return () => {
      cancelled = true;
    };
  });

  const metadataTags = createMemo(() => {
    const metadata = archiveMetadata();
    return Array.isArray(metadata?.tags)
      ? metadata.tags.map((tag) => String(tag || '').trim()).filter(Boolean)
      : [];
  });

  const toggleFavorite = async (e?: MouseEvent) => {
    const currentId = readValue(id);
    if (!currentId) return;

    e?.preventDefault();
    e?.stopPropagation();

    try {
      await FavoriteService.setFavorite('archive', currentId, !isFavorited());
      setIsFavorited((current) => !current);
    } catch (err) {
      logger.operationFailed('toggle favorite', err);
    }
  };

  return {
    get archiveTitle() {
      return archiveTitle();
    },
    setArchiveTitle,
    get archiveMetadata() {
      return archiveMetadata();
    },
    get metadataTags() {
      return metadataTags();
    },
    get isFavorited() {
      return isFavorited();
    },
    toggleFavorite,
  } as const;
}
