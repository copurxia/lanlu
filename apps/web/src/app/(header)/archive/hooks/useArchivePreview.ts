import { createSignal, createTrackedEffect } from 'solid-js';
import { ArchiveService, type PageInfo } from '@/lib/services/archive-service';
import { logger } from '@/lib/utils/logger';

type UseArchivePreviewParams = {
  id: string | null;
  showPreview: boolean;
  t: (key: string) => string;
  refreshToken?: number;
};

export function useArchivePreview(params: UseArchivePreviewParams) {
  const [previewLoading, setPreviewLoading] = createSignal(false);
  const [previewError, setPreviewError] = createSignal<string | null>(null);
  const [archivePages, setArchivePages] = createSignal<PageInfo[]>([]);

  createTrackedEffect(() => {
    const id = params.id;
    const showPreview = params.showPreview;
    const t = params.t;
    void (params.refreshToken ?? 0);
    let cancelled = false;

    async function fetchPages() {
      if (!id || !showPreview) return;

      setPreviewLoading(true);
      setPreviewError(null);

      try {
        const data = await ArchiveService.getFiles(id);
        if (cancelled) return;
        setArchivePages(() => data.pages);
      } catch (err) {
        logger.apiError('fetch archive pages', err);
        if (!cancelled) setPreviewError(t('archive.loadPreviewError'));
      } finally {
        if (!cancelled) setPreviewLoading(false);
      }
    }

    void fetchPages();
    return () => {
      cancelled = true;
    };
  });

  createTrackedEffect(() => {
    if (!params.showPreview) {
      setArchivePages([]);
      setPreviewError(null);
    }
  });

  return {
    get previewLoading() {
      return previewLoading();
    },
    get previewError() {
      return previewError();
    },
    get archivePages() {
      return archivePages();
    },
    get displayPages() {
      return archivePages();
    },
  };
}
