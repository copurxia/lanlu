import { createSignal, createTrackedEffect } from 'solid-js';
import { ArchiveService } from '@/lib/services/archive-service';
import { logger } from '@/lib/utils/logger';
import { extractApiError } from '@/lib/utils/api-utils';
import type { ArchiveMetadata } from '@/types/archive';

type UseArchiveMetadataParams = {
  id: string | null;
  language: string;
  t: (key: string) => string;
};

export function useArchiveMetadata(params: UseArchiveMetadataParams) {
  const [metadata, setMetadata] = createSignal<ArchiveMetadata | null>(null);
  const [loading, setLoading] = createSignal(true);
  const [error, setError] = createSignal<string | null>(null);
  const [isFavorite, setIsFavorite] = createSignal(false);

  const fetchMetadata = async (): Promise<ArchiveMetadata | null> => {
    const id = params.id;
    if (!id) return null;

    try {
      const data = await ArchiveService.getMetadata(id, params.language);
      setMetadata(() => data);
      setIsFavorite(Boolean(data.isfavorite));
      return data;
    } catch (err) {
      logger.apiError('fetch metadata', err);
      setError(extractApiError(err, params.t('archive.fetchError')));
      setMetadata(null);
      return null;
    }
  };

  createTrackedEffect(() => {
    const id = params.id;
    const t = params.t;
    void params.language;
    let cancelled = false;

    async function load() {
      if (!id) {
        setError(t('archive.missingId'));
        setLoading(false);
        return;
      }

      setError(null);
      setLoading(true);
      try {
        await fetchMetadata();
      } catch (err) {
        logger.apiError('fetch archive metadata', err);
        if (!cancelled) setError(t('archive.fetchError'));
      } finally {
        if (!cancelled) setLoading(false);
      }
    }

    void load();
    return () => {
      cancelled = true;
    };
  });

  return {
    get metadata() {
      return metadata();
    },
    setMetadata,
    get loading() {
      return loading();
    },
    get error() {
      return error();
    },
    get isFavorite() {
      return isFavorite();
    },
    setIsFavorite,
    refetch: fetchMetadata,
  };
}
