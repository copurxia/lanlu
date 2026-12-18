import { createMemo, createSignal } from 'solid-js';
import { useLanguage } from '@/contexts/LanguageContext';
import { useToast } from '@/hooks/use-toast';
import { useConfirmContext } from '@/contexts/ConfirmProvider';
import { useAuth } from '@/contexts/AuthContext';
import { appEvents, AppEvents } from '@/lib/utils/events';
import { loadChunkWithRecovery } from '@/lib/utils/chunk-load-recovery';
import type { BatchEditPayload } from '@/components/archive/BatchEditDialog';
import { Archive } from '@/types/archive';
import { Tankoubon } from '@/types/tankoubon';

function isTankoubonItem(item: Archive | Tankoubon): item is Tankoubon {
  return 'tankoubon_id' in item;
}

export interface UseHomeSelectionVisibleItems {
  archives: Array<Archive | Tankoubon>;
  randomArchives: Array<Archive | Tankoubon>;
  categoryRows: Record<string, (Archive | Tankoubon)[]>;
}

async function loadArchiveService() {
  return (await loadChunkWithRecovery(() => import('@/lib/services/archive-service'))).ArchiveService;
}

async function loadTankoubonService() {
  return (await loadChunkWithRecovery(() => import('@/lib/services/tankoubon-service'))).TankoubonService;
}

async function loadFavoriteService() {
  return (await loadChunkWithRecovery(() => import('@/lib/services/favorite-service'))).FavoriteService;
}

async function loadPluginService() {
  return (await loadChunkWithRecovery(() => import('@/lib/services/plugin-service'))).PluginService;
}

export type HomeSelection = ReturnType<typeof useHomeSelection>;

export function useHomeSelection(
  visibleItems: UseHomeSelectionVisibleItems,
) {
  const { t } = useLanguage();
  const { success: showSuccess, error: showError, info: showInfo } = useToast();
  const { confirm } = useConfirmContext();
  const auth = useAuth();

  const [selectionMode, setSelectionMode] = createSignal(false);
  const [selectedArchiveIds, setSelectedArchiveIds] = createSignal<Set<string>>(new Set());
  const [selectedTankoubonIds, setSelectedTankoubonIds] = createSignal<Set<string>>(new Set());
  const [batchEditOpen, setBatchEditOpen] = createSignal(false);
  const [batchEditApplying, setBatchEditApplying] = createSignal(false);
  const [metadataPlugins, setMetadataPlugins] = createSignal<Array<{ namespace: string; name: string }>>([]);
  const [batchActionRunning, setBatchActionRunning] = createSignal(false);

  const visibleItemMap = createMemo(() => {
    const map = new Map<string, Archive | Tankoubon>();
    const pushItem = (item: Archive | Tankoubon) => {
      if (isTankoubonItem(item)) {
        map.set(`tankoubon:${item.tankoubon_id}`, item);
      } else {
        map.set(`archive:${item.arcid}`, item);
      }
    };
    visibleItems.archives.forEach((item) => pushItem(item));
    visibleItems.randomArchives.forEach((item) => pushItem(item));
    Object.values(visibleItems.categoryRows).forEach((items) => {
      items.forEach((item) => pushItem(item));
    });
    return map;
  });

  const selectedArchives = createMemo(() => {
    return Array.from(selectedArchiveIds())
      .map((id) => visibleItemMap().get(`archive:${id}`))
      .filter((item): item is Archive => Boolean(item && !isTankoubonItem(item)));
  });

  const selectedTankoubons = createMemo(() => {
    return Array.from(selectedTankoubonIds())
      .map((id) => visibleItemMap().get(`tankoubon:${id}`))
      .filter((item): item is Tankoubon => Boolean(item && isTankoubonItem(item)));
  });

  const selectedArchiveCount = createMemo(() => selectedArchiveIds().size);
  const selectedTankoubonCount = createMemo(() => selectedTankoubonIds().size);
  const selectedTotal = createMemo(() => selectedArchiveCount() + selectedTankoubonCount());
  const hasAnySelected = createMemo(() => selectedTotal() > 0);
  const canBatchDownload = createMemo(() => selectedArchiveCount() > 0);
  const allSelectedArchiveFavorited = createMemo(() =>
    selectedArchiveCount() > 0 && selectedArchives().every((item) => Boolean(item.isfavorite)),
  );
  const allSelectedTankFavorited = createMemo(() =>
    selectedTankoubonCount() > 0 && selectedTankoubons().every((item) => Boolean(item.isfavorite)),
  );
  const nextFavoriteState = createMemo(
    () => !(allSelectedArchiveFavorited() && allSelectedTankFavorited()),
  );
  const favoriteActionLabel = createMemo(() =>
    nextFavoriteState() ? t('common.favorite') : t('common.unfavorite'),
  );
  const allSelectedArchiveIsNew = createMemo(
    () => selectedArchiveCount() > 0 && selectedArchives().every((item) => Boolean(item.isnew)),
  );
  const isAdmin = createMemo(() => auth.user?.isAdmin === true);
  const canBatchDelete = createMemo(() => hasAnySelected() && (
    selectedArchiveCount() > 0 ? isAdmin() : auth.isAuthenticated
  ));

  const clearSelection = () => {
    setSelectedArchiveIds(new Set<string>());
    setSelectedTankoubonIds(new Set<string>());
  };

  const enterSelectionMode = () => {
    setSelectionMode(true);
  };

  const exitSelectionMode = () => {
    setSelectionMode(false);
    setBatchEditOpen(false);
    clearSelection();
  };

  const toggleArchiveSelect = (id: string, selected: boolean) => {
    setSelectedArchiveIds((prev) => {
      const next = new Set(prev);
      if (selected) next.add(id);
      else next.delete(id);
      return next;
    });
  };

  const toggleTankoubonSelect = (id: string, selected: boolean) => {
    setSelectedTankoubonIds((prev) => {
      const next = new Set(prev);
      if (selected) next.add(id);
      else next.delete(id);
      return next;
    });
  };

  // Load metadata plugins when batch edit dialog opens
  const openBatchEdit = () => {
    setBatchEditOpen(true);
  };

  // Watch batchEditOpen to load plugins
  // This is done via a separate effect in the page, or we can do it inline.
  // We'll keep it as a callback that the page calls in an effect.
  const loadMetadataPlugins = async () => {
    try {
      const PluginService = await loadPluginService();
      const plugins = await PluginService.getMetadataPlugins();
      setMetadataPlugins(
        plugins
          .filter((plugin) => plugin.enabled)
          .map((plugin) => ({ namespace: plugin.namespace, name: plugin.name || plugin.namespace }))
      );
    } catch {
      setMetadataPlugins([]);
    }
  };

  const runBatchAction = async (title: string, jobs: Array<() => Promise<void>>) => {
    if (jobs.length === 0) return;
    if (batchActionRunning()) return;

    setBatchActionRunning(true);
    const settled = await Promise.allSettled(jobs.map((job) => job()));
    const successCount = settled.filter((item) => item.status === 'fulfilled').length;
    const failedCount = settled.length - successCount;
    if (failedCount > 0) {
      showError(`${title}: ${successCount}/${settled.length} ${t('home.batchDoneWithFailures')}`);
    } else {
      showSuccess(`${title}: ${successCount}/${settled.length}`);
    }
    appEvents.emit(AppEvents.ARCHIVES_REFRESH);
    setBatchActionRunning(false);
  };

  const mergeTags = (source: string[], add: string[], remove: string[]) => {
    const current = source.map((tag) => String(tag || '').trim()).filter(Boolean);
    const removeSet = new Set(remove.map((tag) => String(tag || '').trim()).filter(Boolean));
    const next = current.filter((tag) => !removeSet.has(tag));
    for (const tag of add.map((item) => String(item || '').trim()).filter(Boolean)) {
      if (!next.includes(tag)) next.push(tag);
    }
    return next;
  };

  const applySummary = (current: string, mode: BatchEditPayload['summaryMode'], value: string) => {
    const rawCurrent = String(current || '');
    const rawValue = String(value || '');
    if (mode === 'clear') return '';
    if (mode === 'replace') return rawValue.trim();
    return rawCurrent.trim() ? `${rawCurrent}\n${rawValue}`.trim() : rawValue.trim();
  };

  const applyBatchEdit = async (payload: BatchEditPayload): Promise<boolean> => {
    const archiveIds = new Set(selectedArchiveIds());
    const tankoubonIds = new Set(selectedTankoubonIds());
    if (!hasAnySelected() || batchEditApplying()) return false;
    if (payload.runMetadataPlugin && !payload.metadataPluginNamespace.trim()) {
      showError(t('archive.metadataPluginSelectRequired'));
      return false;
    }

    const applyToArchives = payload.scope !== 'tankoubon';
    const applyToTankoubons = payload.scope !== 'archive';
    const pluginArchiveCount = applyToArchives ? archiveIds.size : 0;
    const pluginTankCount = applyToTankoubons ? tankoubonIds.size : 0;
    const pluginTargetCount = pluginArchiveCount + pluginTankCount;

    if (payload.runMetadataPlugin && pluginTargetCount > 0) {
      const pluginDisplay = payload.metadataPluginNamespace.trim();
      const confirmed = await confirm({
        title: t('home.batchMetadataPluginConfirmTitle'),
        description: t('home.batchMetadataPluginConfirmDescription')
          .replace('{plugin}', pluginDisplay)
          .replace('{count}', String(pluginTargetCount))
          .replace('{archives}', String(pluginArchiveCount))
          .replace('{tankoubons}', String(pluginTankCount)),
        confirmText: t('common.confirm'),
        cancelText: t('common.cancel'),
      });
      if (!confirmed) return false;
    }

    setBatchEditApplying(true);
    try {
      const [ArchiveService, TankoubonService] = await Promise.all([
        loadArchiveService(),
        loadTankoubonService(),
      ]);

      const archiveJobs: Array<() => Promise<void>> = applyToArchives
        ? Array.from(archiveIds).map((id) => async () => {
            if (payload.updateTitle || payload.updateSummary || payload.updateTags) {
              const metadata = await ArchiveService.getMetadata(id);
              const baseTitle = String(metadata.title || '');
              const nextTitle = payload.updateTitle
                ? `${payload.titlePrefix}${baseTitle}${payload.titleSuffix}`.trim()
                : baseTitle;
              const baseSummary = String(metadata.description || '');
              const nextSummary = payload.updateSummary
                ? applySummary(baseSummary, payload.summaryMode, payload.summaryValue)
                : baseSummary;
              const baseTags: string[] = Array.isArray(metadata.tags) ? (metadata.tags as string[]) : [];
              const nextTags = payload.updateTags
                ? mergeTags(baseTags, payload.tagsAdd, payload.tagsRemove)
                : baseTags;

              await ArchiveService.updateMetadata(id, {
                title: nextTitle || baseTitle,
                type: 0,
                description: nextSummary,
                tags: nextTags,
                assets: metadata.assets,
              });
            }

            if (payload.runMetadataPlugin) {
              await ArchiveService.runMetadataPluginForTarget(
                'archive',
                id,
                payload.metadataPluginNamespace,
                payload.metadataPluginParam,
                undefined,
                { writeBack: true }
              );
            }
          })
        : [];

      const tankoubonJobs: Array<() => Promise<void>> = applyToTankoubons
        ? Array.from(tankoubonIds).map((id) => async () => {
            if (payload.updateTitle || payload.updateSummary || payload.updateTags) {
              const metadata = await TankoubonService.getMetadata(id);
              const baseTitle = String(metadata.title || '');
              const nextTitle = payload.updateTitle
                ? `${payload.titlePrefix}${baseTitle}${payload.titleSuffix}`.trim()
                : baseTitle;
              const baseSummary = String(metadata.description || '');
              const nextSummary = payload.updateSummary
                ? applySummary(baseSummary, payload.summaryMode, payload.summaryValue)
                : baseSummary;
              const baseTags: string[] = Array.isArray(metadata.tags) ? (metadata.tags as string[]) : [];
              const nextTags = payload.updateTags
                ? mergeTags(baseTags, payload.tagsAdd, payload.tagsRemove)
                : baseTags;

              await TankoubonService.updateMetadata(id, {
                title: nextTitle || baseTitle,
                type: 1,
                description: nextSummary,
                tags: nextTags,
                assets: metadata.assets,
                children: metadata.children,
              });
            }

            if (payload.runMetadataPlugin) {
              await ArchiveService.runMetadataPluginForTarget(
                'tankoubon',
                id,
                payload.metadataPluginNamespace,
                payload.metadataPluginParam,
                undefined,
                { writeBack: true }
              );
            }
          })
        : [];

      const jobs = [...archiveJobs, ...tankoubonJobs];
      const settled = await Promise.allSettled(jobs.map((job) => job()));
      const successCount = settled.filter((item) => item.status === 'fulfilled').length;
      const failedCount = settled.length - successCount;
      if (failedCount > 0) {
        showError(`${t('home.batchEditApplyResult')}: ${successCount}/${settled.length} ${t('home.batchDoneWithFailures')}`);
      } else {
        showSuccess(`${t('home.batchEditApplyResult')}: ${successCount}/${settled.length}`);
      }
      appEvents.emit(AppEvents.ARCHIVES_REFRESH);
      clearSelection();
      return true;
    } finally {
      setBatchEditApplying(false);
    }
  };

  const handleBatchDelete = async () => {
    const archiveIds = new Set(selectedArchiveIds());
    const tankoubonIds = new Set(selectedTankoubonIds());
    const archiveCount = archiveIds.size;
    const tankoubonCount = tankoubonIds.size;
    const selectedTotalCount = archiveCount + tankoubonCount;
    if (!hasAnySelected() || batchActionRunning()) return;
    if (archiveCount > 0 && !isAdmin()) {
      showError(t('common.accessDenied'));
      return;
    }
    if (tankoubonCount > 0 && !auth.isAuthenticated) {
      showError(t('library.loginRequired'));
      return;
    }
    const ok = await confirm({
      title: t('common.delete'),
      description: t('home.batchDeleteConfirm').replace('{count}', String(selectedTotalCount)),
      confirmText: t('common.delete'),
      cancelText: t('common.cancel'),
      variant: 'destructive',
    });
    if (!ok) return;

    const [ArchiveService, TankoubonService] = await Promise.all([
      loadArchiveService(),
      loadTankoubonService(),
    ]);
    const jobs: Array<() => Promise<void>> = [
      ...Array.from(archiveIds).map((id) => () => ArchiveService.deleteArchive(id)),
      ...Array.from(tankoubonIds).map((id) => () => TankoubonService.deleteTankoubon(id)),
    ];
    await runBatchAction(t('common.delete'), jobs);
    clearSelection();
  };

  const handleBatchFavorite = async () => {
    if (!hasAnySelected() || batchActionRunning()) return;
    const archiveIds = new Set(selectedArchiveIds());
    const tankoubonIds = new Set(selectedTankoubonIds());
    const shouldFavorite = nextFavoriteState();
    const label = favoriteActionLabel();
    const FavoriteService = await loadFavoriteService();
    const jobs: Array<() => Promise<void>> = [
      ...Array.from(archiveIds).map((id) => async () => {
        const ok = await FavoriteService.setFavorite('archive', id, shouldFavorite);
        if (!ok) throw new Error(`favorite archive failed: ${id}`);
      }),
      ...Array.from(tankoubonIds).map((id) => async () => {
        const ok = await FavoriteService.setFavorite('tankoubon', id, shouldFavorite);
        if (!ok) throw new Error(`favorite tankoubon failed: ${id}`);
      }),
    ];
    await runBatchAction(label, jobs);
  };

  const handleBatchReadStatus = async () => {
    if (!canBatchDownload() || batchActionRunning()) return;
    const archiveIds = new Set(selectedArchiveIds());
    const toRead = allSelectedArchiveIsNew();
    const title = toRead ? t('archive.markAsRead') : t('archive.markAsNew');
    const ArchiveService = await loadArchiveService();
    const jobs: Array<() => Promise<void>> = Array.from(archiveIds).map((id) => {
      return () => (toRead ? ArchiveService.clearIsNew(id) : ArchiveService.setIsNew(id));
    });
    await runBatchAction(title, jobs);
  };

  const handleBatchDownload = async () => {
    if (!canBatchDownload()) {
      showInfo(t('home.batchDownloadOnlyArchive'));
      return;
    }
    const archiveIds = new Set(selectedArchiveIds());
    const ArchiveService = await loadArchiveService();
    await Promise.all(Array.from(archiveIds).map((id) => ArchiveService.downloadArchive(id)));
    showSuccess(
      t('home.batchDownloadStarted').replace('{count}', String(archiveIds.size))
    );
  };

  return {
    // State
    get selectionMode() {
      return selectionMode();
    },
    get selectedArchiveIds() {
      return selectedArchiveIds();
    },
    get selectedTankoubonIds() {
      return selectedTankoubonIds();
    },
    get batchEditOpen() {
      return batchEditOpen();
    },
    setBatchEditOpen,
    get batchEditApplying() {
      return batchEditApplying();
    },
    get metadataPlugins() {
      return metadataPlugins();
    },
    get batchActionRunning() {
      return batchActionRunning();
    },
    // Derived
    get selectedArchiveCount() {
      return selectedArchiveCount();
    },
    get selectedTankoubonCount() {
      return selectedTankoubonCount();
    },
    get selectedTotal() {
      return selectedTotal();
    },
    get hasAnySelected() {
      return hasAnySelected();
    },
    get canBatchDownload() {
      return canBatchDownload();
    },
    get canBatchDelete() {
      return canBatchDelete();
    },
    get favoriteActionLabel() {
      return favoriteActionLabel();
    },
    get allSelectedArchiveIsNew() {
      return allSelectedArchiveIsNew();
    },
    // Actions
    clearSelection,
    enterSelectionMode,
    exitSelectionMode,
    toggleArchiveSelect,
    toggleTankoubonSelect,
    openBatchEdit,
    loadMetadataPlugins,
    handleBatchDelete,
    handleBatchFavorite,
    handleBatchReadStatus,
    handleBatchDownload,
    applyBatchEdit,
  };
}
