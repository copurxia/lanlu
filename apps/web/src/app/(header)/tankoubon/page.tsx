import { createMemo, createSignal, createTrackedEffect, onSettled, Show } from 'solid-js';
import { useNavigate, useLocation } from '@solidjs/router';
import { HomeBatchActionBar, type BatchActionBarItem } from '@/components/home/HomeBatchActionBar';
import { Button } from '@/components/ui/button';
import { Badge } from '@/components/ui/badge';
import { Spinner } from '@/components/ui/spinner';
import { Progress } from '@/components/ui/progress';
import { ConfirmDialog } from '@/components/ui/confirm-dialog';
import { DetailHeroLayout } from '@/components/detail/DetailHeroLayout';
import { DetailContentGrid } from '@/components/detail/DetailContentGrid';
import { DetailSectionCard } from '@/components/detail/DetailSectionCard';
import { DetailActionPanel } from '@/components/detail/DetailActionPanel';
import { CollapsibleTagRow } from '@/components/detail/CollapsibleTagRow';
import { ArchiveTagGroups } from '@/app/(header)/archive/components/ArchiveTagGroups';
import { DetailInfoList } from '@/components/detail/DetailInfoList';
import { TankoubonMobileActions } from '@/components/tankoubon/TankoubonMobileActions';
import { TankoubonArchivesSection } from '@/components/tankoubon/TankoubonArchivesSection';
import { TankoubonRelatedSection } from '@/components/tankoubon/TankoubonRelatedSection';
import { TankoubonMetadataEditPanel } from '@/components/tankoubon/TankoubonMetadataEditPanel';
import { TankoubonAddArchiveDialog } from '@/components/tankoubon/TankoubonAddArchiveDialog';
import { TankoubonTagBadge } from '@/components/tankoubon/TankoubonTagBadge';
import {
  ARCHIVE_VIEW_MODE_STORAGE_KEY,
  MOBILE_BREAKPOINT_MEDIA_QUERY,
  applyBatchSummary,
  buildTagClickQuery,
  buildTagReverseMap,
  computeProgressPercent,
  extractTankoubonMemberIds,
  filterTankoubonArchives,
  mergeTags,
  normalizeTankoubonMetadata,
  resolveCanonicalTag,
  resolveInitialArchiveViewMode,
  type ArchiveViewMode,
} from '@/components/tankoubon/tankoubon-page-utils';
import {
  AlertDialog,
  AlertDialogAction,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
} from '@/components/ui/alert-dialog';
import { TankoubonService } from '@/lib/services/tankoubon-service';
import { ArchiveService } from '@/lib/services/archive-service';
import { FavoriteService } from '@/lib/services/favorite-service';
import { PluginService } from '@/lib/services/plugin-service';
import { RecommendationService } from '@/lib/services/recommendation-service';
import { TagService } from '@/lib/services/tag-service';
import { useAuth } from '@/contexts/AuthContext';
import { useLanguage } from '@/contexts/LanguageContext';
import { useConfirmContext } from '@/contexts/ConfirmProvider';
import { useToast } from '@/hooks/use-toast';
import { appEvents, AppEvents } from '@/lib/utils/events';
import { logger } from '@/lib/utils/logger';
import { getArchiveAssetId, getCoverAssetId } from '@/lib/utils/archive-assets';
import { BaseMediaCardEditController } from '@/components/ui/base-media-card-edit-controller';
import { ArrowLeft, Check, Download, Edit, RotateCcw, Trash2, Plus, BookOpen, Heart, Minus } from '@lucide/solid';
import type { Tankoubon, TankoubonMetadata } from '@/types/tankoubon';
import type { Archive } from '@/types/archive';
import type { BatchEditPayload } from '@/components/archive/BatchEditDialog';

function TankoubonDetailContent() {
  const langCtx = useLanguage();
  const t = langCtx.t;
  const { success, error: showError } = useToast();
  const { confirm } = useConfirmContext();
  const auth = useAuth();
  const isAdmin = () => auth.user?.isAdmin === true;
  const location = useLocation();
  const searchParams = () => new URLSearchParams(location.search);
  const navigate = useNavigate();
  const tankoubonId = () => searchParams().get('id') ?? null;
  const [tankoubon, setTankoubon] = createSignal<TankoubonMetadata | null>(null);
  const [tankoubonSyncVersion, setTankoubonSyncVersion] = createSignal(0);
  const [archives, setArchives] = createSignal<Archive[]>([]);
  const [loading, setLoading] = createSignal(true);
  const [archivesLoading, setArchivesLoading] = createSignal(false);
  const [relatedTankoubons, setRelatedTankoubons] = createSignal<Tankoubon[]>([]);
  const [relatedLoading, setRelatedLoading] = createSignal(false);
  const [isFavorite, setIsFavorite] = createSignal(false);
  const [favoriteLoading, setFavoriteLoading] = createSignal(false);

  const [editDialogOpen, setEditDialogOpen] = createSignal(false);
  const [tagTranslationMap, setTagTranslationMap] = createSignal<Record<string, string>>({});

  // Delete dialog state
  const [deleteDialogOpen, setDeleteDialogOpen] = createSignal(false);
  const [deleting, setDeleting] = createSignal(false);

  // Remove archive state
  const [removeDialogOpen, setRemoveDialogOpen] = createSignal(false);
  const [removeTarget, setRemoveTarget] = createSignal<Archive | null>(null);
  const [removingArcids, setRemovingArcids] = createSignal<Set<string>>(new Set<string>());

  // Edit archive state (from collection edit sidebar)
  const [editingArchive, setEditingArchive] = createSignal<Archive | null>(null);
  const [reopenEditAfterMemberEdit, setReopenEditAfterMemberEdit] = createSignal(false);

  // Add archive dialog state
  const [addArchiveDialogOpen, setAddArchiveDialogOpen] = createSignal(false);

  // Archive filter (within this collection)
  const [archiveFilter, setArchiveFilter] = createSignal('');
  const [archiveViewMode, setArchiveViewMode] = createSignal<ArchiveViewMode>('grid');
  const [selectionMode, setSelectionMode] = createSignal(false);
  const [selectedArchiveIds, setSelectedArchiveIds] = createSignal<Set<string>>(new Set<string>());
  const [batchEditOpen, setBatchEditOpen] = createSignal(false);
  const [batchEditApplying, setBatchEditApplying] = createSignal(false);
  const [batchMetadataPlugins, setBatchMetadataPlugins] = createSignal<Array<{ namespace: string; name: string }>>([]);
  const [batchActionRunning, setBatchActionRunning] = createSignal(false);
  const [removeSelectedDialogOpen, setRemoveSelectedDialogOpen] = createSignal(false);
  const [batchRemovingArchives, setBatchRemovingArchives] = createSignal(false);

  onSettled(() => {
    if (typeof window === 'undefined') return;

    const saved = window.localStorage.getItem(ARCHIVE_VIEW_MODE_STORAGE_KEY);
    const mobileDefault = typeof window.matchMedia === 'function'
      ? window.matchMedia(MOBILE_BREAKPOINT_MEDIA_QUERY).matches
      : false;
    setArchiveViewMode(resolveInitialArchiveViewMode(saved, mobileDefault));
  });

  const handleArchiveViewModeChange = (mode: ArchiveViewMode) => {
    setArchiveViewMode(mode);
    if (typeof window !== 'undefined') {
      window.localStorage.setItem(ARCHIVE_VIEW_MODE_STORAGE_KEY, mode);
    }
  };

  const enterSelectionMode = () => {
    setSelectionMode(true);
  };

  const exitSelectionMode = () => {
    setSelectionMode(false);
    setBatchEditOpen(false);
    setSelectedArchiveIds(new Set<string>());
  };

  const toggleArchiveCardSelection = (arcid: string, nextSelected?: boolean) => {
    setSelectedArchiveIds((prev) => {
      const next = new Set(prev);
      const shouldSelect = typeof nextSelected === 'boolean' ? nextSelected : !next.has(arcid);
      if (shouldSelect) next.add(arcid);
      else next.delete(arcid);
      return next;
    });
  };

  createTrackedEffect(() => {
    const id = tankoubonId();
    const language = langCtx.language;
    if (!id) return;
    let cancelled = false;

    void TagService.getTranslations(language, undefined, id)
      .then((map) => {
        if (!cancelled) setTagTranslationMap(map || {});
      })
      .catch(() => {
        if (!cancelled) setTagTranslationMap({});
      });

    return () => {
      cancelled = true;
    };
  });

  const tagReverseMap = createMemo(() => buildTagReverseMap(tagTranslationMap()));

  const toCanonicalTag = (tag: string): string => resolveCanonicalTag(tag, tagReverseMap());

  // Fetch tankoubon details
  const fetchTankoubon = async () => {
    const id = tankoubonId();
    if (!id) {
      setTankoubon(null);
      setLoading(false);
      return;
    }
    const language = langCtx.language;

    try {
      setLoading(true);
      const data = await TankoubonService.getMetadata(id, { lang: language });
      const nextData = normalizeTankoubonMetadata(data, id);
      setTankoubon(nextData);
      setTankoubonSyncVersion((version) => version + 1);
      setIsFavorite(Boolean(nextData.isfavorite));
    } catch (error) {
      logger.apiError('fetch tankoubon', error);
    } finally {
      setLoading(false);
    }
  };

  // Fetch archives in tankoubon
  const currentTankoubonId = () => tankoubon()?.tankoubon_id ?? null;

  const fetchArchives = async () => {
    const tbId = currentTankoubonId();
    if (!tbId) {
      setArchives([]);
      return;
    }
    const language = langCtx.language;

    try {
      setArchivesLoading(true);
      const result = await ArchiveService.search({
        tankoubon_id: tbId,
        sortby: 'tank_order',
        order: 'asc',
        page: 1,
        pageSize: 10000,
        groupby_tanks: false,
        lang: language,
      });
      const archiveItems = result.data.filter(
        (item): item is Archive => Boolean(item) && typeof item === 'object' && 'arcid' in item
      );
      setArchives(archiveItems || []);
    } catch (error) {
      logger.apiError('fetch archives', error);
    } finally {
      setArchivesLoading(false);
    }
  };

  createTrackedEffect(() => {
    tankoubonId();
    void langCtx.language;
    tagTranslationMap();
    void fetchTankoubon();
  });

  createTrackedEffect(() => {
    if (!tankoubon()) return;
    void fetchArchives();
  });

  onSettled(() => {
    const handleArchivesRefresh = () => {
      void fetchTankoubon();
    };
    appEvents.on(AppEvents.ARCHIVES_REFRESH, handleArchivesRefresh);
    return () => {
      appEvents.off(AppEvents.ARCHIVES_REFRESH, handleArchivesRefresh);
    };
  });

  createTrackedEffect(() => {
    const list = archives();
    setSelectedArchiveIds((prev) => {
      if (prev.size === 0) return prev;
      const availableIds = new Set(list.map((archive) => archive.arcid));
      let changed = false;
      const next = new Set<string>();
      prev.forEach((id) => {
        if (availableIds.has(id)) {
          next.add(id);
        } else {
          changed = true;
        }
      });
      return changed ? next : prev;
    });
  });

  createTrackedEffect(() => {
    if (!batchEditOpen()) return;
    let cancelled = false;

    void (async () => {
      try {
        const metas = await PluginService.getMetadataPlugins();
        if (cancelled) return;
        setBatchMetadataPlugins(
          metas
            .filter((plugin) => plugin.enabled)
            .map((plugin) => ({ namespace: plugin.namespace, name: plugin.name || plugin.namespace }))
        );
      } catch {
        if (!cancelled) setBatchMetadataPlugins([]);
      }
    })();

    return () => {
      cancelled = true;
    };
  });

  createTrackedEffect(() => {
    const id = tankoubonId();
    const language = langCtx.language;
    if (!id) {
      setRelatedTankoubons([]);
      setRelatedLoading(false);
      return;
    }
    let cancelled = false;
    setRelatedLoading(true);

    void RecommendationService.getTankoubonRelated(id, { count: 12, lang: language })
      .then((items) => {
        if (!cancelled) {
          setRelatedTankoubons(items);
        }
      })
      .catch((error) => {
        logger.apiError('fetch tankoubon related recommendations', error);
        if (!cancelled) setRelatedTankoubons([]);
      })
      .finally(() => {
        if (!cancelled) setRelatedLoading(false);
      });

    return () => {
      cancelled = true;
    };
  });

  const handleTagClick = (tag: string) => {
    const q = buildTagClickQuery(tag, tagReverseMap());
    if (!q) return;
    navigate(`/?q=${encodeURIComponent(q)}`);
  };

  const handleFavoriteClick = async () => {
    const current = tankoubon();
    if (!current || favoriteLoading()) return;
    setFavoriteLoading(true);
    const nextFavorite = !isFavorite();
    try {
      const success = await FavoriteService.setFavorite('tankoubon', current.tankoubon_id, nextFavorite);
      if (success) {
        setIsFavorite(nextFavorite);
        setTankoubon({ ...current, isfavorite: nextFavorite });
      }
    } catch (error) {
      logger.operationFailed('toggle tankoubon favorite', error);
    } finally {
      setFavoriteLoading(false);
    }
  };

  // Handle delete
  const handleDelete = async () => {
    const current = tankoubon();
    if (!current) return;

    try {
      setDeleting(true);
      await TankoubonService.deleteTankoubon(current.tankoubon_id);
      success(t('tankoubon.deleteSuccess'));
      navigate('/');
    } catch (error) {
      logger.operationFailed('delete tankoubon', error);
      showError(t('tankoubon.deleteFailed'));
      setDeleting(false);
    }
  };

  // Handle remove archive from tankoubon
  const handleRemoveArchive = async (arcid: string, title?: string) => {
    const current = tankoubon();
    if (!current) return;

    try {
      setRemovingArcids((prev) => new Set(prev).add(arcid));
      await TankoubonService.removeArchiveFromTankoubon(current.tankoubon_id, arcid);
      success(t('tankoubon.removeArchiveSuccess').replace('{title}', title || arcid));
      void fetchTankoubon();
    } catch (error) {
      logger.operationFailed('remove archive', error);
      showError(t('tankoubon.removeArchiveFailed'));
    } finally {
      setRemovingArcids((prev) => {
        const next = new Set(prev);
        next.delete(arcid);
        return next;
      });
    }
  };

  const confirmRemoveArchive = async () => {
    const target = removeTarget();
    if (!target) return;
    await handleRemoveArchive(target.arcid, target.title);
    setRemoveDialogOpen(false);
    setRemoveTarget(null);
  };

  const handleRemoveSelectedArchives = async () => {
    const current = tankoubon();
    const selected = selectedArchiveIds();
    if (!current || selected.size === 0 || batchRemovingArchives()) return;

    const arcids = Array.from(selected);

    try {
      setBatchRemovingArchives(true);
      setRemovingArcids((prev) => {
        const next = new Set(prev);
        arcids.forEach((arcid) => next.add(arcid));
        return next;
      });

      const settled = await Promise.allSettled(
        arcids.map((arcid) => TankoubonService.removeArchiveFromTankoubon(current.tankoubon_id, arcid))
      );
      const successCount = settled.filter((item) => item.status === 'fulfilled').length;
      const failedCount = settled.length - successCount;

      if (failedCount > 0) {
        showError(
          successCount > 0
            ? t('tankoubon.removeSelectedPartial')
                .replace('{success}', String(successCount))
                .replace('{count}', String(arcids.length))
            : t('tankoubon.removeSelectedFailed')
        );
      } else {
        success(
          t('tankoubon.removeSelectedSuccess')
            .replace('{count}', String(successCount))
        );
      }

      setRemoveSelectedDialogOpen(false);
      exitSelectionMode();
      await fetchTankoubon();
    } catch (error) {
      logger.operationFailed('remove selected archives', error, { tankoubonId: current.tankoubon_id });
      showError(t('tankoubon.removeSelectedFailed'));
    } finally {
      setBatchRemovingArchives(false);
      setRemovingArcids((prev) => {
        const next = new Set(prev);
        arcids.forEach((arcid) => next.delete(arcid));
        return next;
      });
    }
  };

  const filteredArchives = createMemo(() => filterTankoubonArchives(archives(), archiveFilter()));
  const selectedArchiveCount = () => selectedArchiveIds().size;
  const archiveItemMap = createMemo(
    () => new Map<string, Archive>(archives().map((archive) => [archive.arcid, archive] as const))
  );
  const selectedArchiveItems = createMemo(
    () => Array.from(selectedArchiveIds())
      .map((id) => archiveItemMap().get(id))
      .filter((item): item is Archive => Boolean(item))
  );
  const hasAnySelected = () => selectedArchiveCount() > 0;
  const canBatchDownload = () => selectedArchiveCount() > 0;
  const allSelectedArchiveFavorited =
    () => selectedArchiveCount() > 0 && selectedArchiveItems().every((item) => Boolean(item.isfavorite));
  const nextFavoriteState = () => !allSelectedArchiveFavorited();
  const favoriteActionLabel = () => nextFavoriteState() ? t('common.favorite') : t('common.unfavorite');
  const allSelectedArchiveIsNew =
    () => selectedArchiveCount() > 0 && selectedArchiveItems().every((item) => Boolean(item.isnew));
  const canBatchDelete = () => selectedArchiveCount() > 0 && isAdmin();

  const runBatchAction = async (title: string, jobs: Array<() => Promise<void>>) => {
    if (jobs.length === 0 || batchActionRunning()) return;

    setBatchActionRunning(true);
    const settled = await Promise.allSettled(jobs.map((job) => job()));
    const successCount = settled.filter((item) => item.status === 'fulfilled').length;
    const failedCount = settled.length - successCount;

    if (failedCount > 0) {
      showError(`${title}: ${successCount}/${settled.length} ${t('home.batchDoneWithFailures')}`);
    } else {
      success(`${title}: ${successCount}/${settled.length}`);
    }

    appEvents.emit(AppEvents.ARCHIVES_REFRESH);
    setBatchActionRunning(false);
  };

  const handleBatchFavorite = async () => {
    if (!hasAnySelected() || batchActionRunning() || batchEditApplying() || batchRemovingArchives()) return;
    const shouldFavorite = nextFavoriteState();
    const jobs: Array<() => Promise<void>> = Array.from(selectedArchiveIds()).map((id) => async () => {
      const ok = await FavoriteService.setFavorite('archive', id, shouldFavorite);
      if (!ok) throw new Error(`favorite archive failed: ${id}`);
    });
    await runBatchAction(favoriteActionLabel(), jobs);
  };

  const handleBatchReadStatus = async () => {
    if (!canBatchDownload() || batchActionRunning() || batchEditApplying() || batchRemovingArchives()) return;
    const toRead = allSelectedArchiveIsNew();
    const title = toRead ? t('archive.markAsRead') : t('archive.markAsNew');
    const jobs: Array<() => Promise<void>> = Array.from(selectedArchiveIds()).map((id) => {
      return () => (toRead ? ArchiveService.clearIsNew(id) : ArchiveService.setIsNew(id));
    });
    await runBatchAction(title, jobs);
  };

  const handleBatchDownload = async () => {
    if (!canBatchDownload() || batchActionRunning() || batchEditApplying() || batchRemovingArchives()) return;
    const ids = Array.from(selectedArchiveIds());
    await Promise.all(ids.map((id) => ArchiveService.downloadArchive(id)));
    success(
      t('home.batchDownloadStarted').replace('{count}', String(ids.length))
    );
  };

  const handleBatchDelete = async () => {
    if (!hasAnySelected() || batchActionRunning() || batchEditApplying() || batchRemovingArchives()) return;
    if (!canBatchDelete()) {
      showError(t('common.accessDenied'));
      return;
    }
    const count = selectedArchiveCount();
    const ids = Array.from(selectedArchiveIds());

    const confirmed = await confirm({
      title: t('home.batchDeleteArchives'),
      description: t('home.batchDeleteArchivesConfirm').replace('{count}', String(count)),
      confirmText: t('home.batchDeleteArchives'),
      cancelText: t('common.cancel'),
      variant: 'destructive',
    });
    if (!confirmed) return;

    const jobs: Array<() => Promise<void>> = ids.map((id) => () => ArchiveService.deleteArchive(id));
    await runBatchAction(t('home.batchDeleteArchives'), jobs);
    exitSelectionMode();
    await fetchTankoubon();
  };

  const applyBatchEdit = async (payload: BatchEditPayload): Promise<boolean> => {
    if (!hasAnySelected() || batchEditApplying()) return false;
    if (payload.runMetadataPlugin && !payload.metadataPluginNamespace.trim()) {
      showError(t('archive.metadataPluginSelectRequired'));
      return false;
    }

    const applyToArchives = payload.scope !== 'tankoubon';
    const ids = applyToArchives ? Array.from(selectedArchiveIds()) : [];
    const pluginArchiveCount = ids.length;

    if (payload.runMetadataPlugin && pluginArchiveCount > 0) {
      const pluginDisplay = payload.metadataPluginNamespace.trim();
      const confirmed = await confirm({
        title: t('home.batchMetadataPluginConfirmTitle'),
        description: t('home.batchMetadataPluginConfirmDescription')
          .replace('{plugin}', pluginDisplay)
          .replace('{count}', String(pluginArchiveCount))
          .replace('{archives}', String(pluginArchiveCount))
          .replace('{tankoubons}', '0'),
        confirmText: t('common.confirm'),
        cancelText: t('common.cancel'),
      });
      if (!confirmed) return false;
    }

    setBatchEditApplying(true);
    try {
      const archiveJobs: Array<() => Promise<void>> = applyToArchives
        ? ids.map((id) => async () => {
            if (payload.updateTitle || payload.updateSummary || payload.updateTags) {
              const metadata = await ArchiveService.getMetadata(id);
              const baseTitle = String(metadata.title || '');
              const nextTitle = payload.updateTitle
                ? `${payload.titlePrefix}${baseTitle}${payload.titleSuffix}`.trim()
                : baseTitle;
              const baseSummary = String(metadata.description || '');
              const nextSummary = payload.updateSummary
                ? applyBatchSummary(baseSummary, payload.summaryMode, payload.summaryValue)
                : baseSummary;
              const baseTags = Array.isArray(metadata.tags) ? metadata.tags : [];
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

      const settled = await Promise.allSettled(archiveJobs.map((job) => job()));
      const successCount = settled.filter((item) => item.status === 'fulfilled').length;
      const failedCount = settled.length - successCount;
      if (failedCount > 0) {
        showError(`${t('home.batchEditApplyResult')}: ${successCount}/${settled.length} ${t('home.batchDoneWithFailures')}`);
      } else {
        success(`${t('home.batchEditApplyResult')}: ${successCount}/${settled.length}`);
      }
      appEvents.emit(AppEvents.ARCHIVES_REFRESH);
      setSelectedArchiveIds(new Set<string>());
      return true;
    } finally {
      setBatchEditApplying(false);
    }
  };

  const batchActions = createMemo<BatchActionBarItem[]>(() => [
    {
      id: 'edit',
      label: t('common.edit'),
      title: t('common.edit'),
      icon: <Edit class="mr-1 h-4 w-4" />,
      disabled: !hasAnySelected() || batchActionRunning() || batchEditApplying() || batchRemovingArchives(),
      onClick: () => { setBatchEditOpen(true); },
    },
    {
      id: 'favorite',
      label: favoriteActionLabel(),
      title: favoriteActionLabel(),
      icon: <Heart class="mr-1 h-4 w-4" />,
      disabled: !hasAnySelected() || batchActionRunning() || batchEditApplying() || batchRemovingArchives(),
      onClick: () => void handleBatchFavorite(),
    },
    {
      id: 'download',
      label: t('archive.download'),
      title: t('archive.download'),
      icon: <Download class="mr-1 h-4 w-4" />,
      disabled: !canBatchDownload() || batchActionRunning() || batchEditApplying() || batchRemovingArchives(),
      onClick: () => void handleBatchDownload(),
    },
    {
      id: 'read-status',
      label: allSelectedArchiveIsNew() ? t('archive.markAsRead') : t('archive.markAsNew'),
      title: allSelectedArchiveIsNew() ? t('archive.markAsRead') : t('archive.markAsNew'),
      icon: allSelectedArchiveIsNew()
        ? <Check class="mr-1 h-4 w-4" />
        : <RotateCcw class="mr-1 h-4 w-4" />,
      disabled: !canBatchDownload() || batchActionRunning() || batchEditApplying() || batchRemovingArchives(),
      onClick: () => void handleBatchReadStatus(),
    },
    {
      id: 'remove-selected',
      label: t('tankoubon.removeSelected'),
      title: t('tankoubon.removeSelectedHint'),
      icon: batchRemovingArchives()
        ? <Spinner size="sm" class="mr-1" />
        : <Minus class="mr-1 h-4 w-4" />,
      disabled: !hasAnySelected() || batchActionRunning() || batchEditApplying() || batchRemovingArchives(),
      onClick: () => { setRemoveSelectedDialogOpen(true); },
    },
    {
      id: 'delete',
      label: t('home.batchDeleteArchives'),
      title: t('home.batchDeleteArchives'),
      icon: <Trash2 class="mr-1 h-4 w-4" />,
      disabled: !canBatchDelete() || batchActionRunning() || batchEditApplying() || batchRemovingArchives(),
      destructive: true,
      dividerBefore: true,
      onClick: () => void handleBatchDelete(),
    },
  ]);

  const allTags = createMemo(() => {
    const tb = tankoubon();
    return tb && Array.isArray(tb.tags)
      ? tb.tags.map((tag) => String(tag || '').trim()).filter(Boolean)
      : [];
  });

  const archiveCount = () => {
    const tb = tankoubon();
    if (!tb) return 0;
    return typeof tb.archive_count === 'number' ? tb.archive_count : archives().length;
  };
  const totalPages = () => {
    const tb = tankoubon();
    return tb && typeof tb.pagecount === 'number' ? tb.pagecount : 0;
  };
  const totalProgress = () => {
    const tb = tankoubon();
    return tb && typeof tb.progress === 'number' ? tb.progress : 0;
  };
  const progressPercent = () => computeProgressPercent(totalProgress(), totalPages());
  const coverAssetId = () => {
    const tb = tankoubon();
    return tb ? getCoverAssetId(tb) ?? 0 : 0;
  };
  const backdropAssetId = () => {
    const tb = tankoubon();
    return tb ? getArchiveAssetId(tb, 'backdrop') : undefined;
  };
  const coverUrl = () => (coverAssetId() > 0 ? `/api/assets/${coverAssetId()}` : '');
  const backdropUrl = () => (backdropAssetId() ? `/api/assets/${backdropAssetId()}` : '');
  const clearlogoAssetId = () => {
    const tb = tankoubon();
    return tb ? getArchiveAssetId(tb, 'clearlogo') : undefined;
  };
  const clearlogoUrl = () => (clearlogoAssetId() ? `/api/assets/${clearlogoAssetId()}` : '');

  return (
    <Show
      when={!loading()}
      fallback={
        <div class="min-h-screen bg-background">
          <main class="mx-auto w-full max-w-[1400px] px-4 py-8">
            <div class="flex justify-center items-center h-64">
              <Spinner size="lg" />
            </div>
          </main>
        </div>
      }
    >
      <Show
        when={tankoubon()}
        fallback={
          <div class="min-h-screen bg-background">
            <main class="mx-auto w-full max-w-[1400px] px-4 py-8">
              <div class="text-center py-12">
                <p class="text-muted-foreground">{t('tankoubon.notFound')}</p>
                <Button onClick={() => navigate('/')} class="mt-4">
                  <ArrowLeft class="w-4 h-4 mr-2" />
                  {t('common.back')}
                </Button>
              </div>
            </main>
          </div>
        }
      >
        {(tb) => (
          <div class="relative min-h-dvh bg-background pb-20 lg:pb-0">
      {/* Top-only backdrop, fading into the page background (mirrors the prototype).
          Falls back to the cover image when no backdrop is available. */}
      {backdropUrl() || coverUrl() ? (
        <div class="detail-backdrop" aria-hidden="true">
          <img
            src={backdropUrl() || coverUrl()}
            alt=""
            class="absolute inset-0 h-full w-full object-cover saturate-110"
            style={{ filter: 'blur(1px)' }}
          />
          <div class="detail-backdrop-overlay" />
        </div>
      ) : null}
      <main class="relative z-10 mx-auto w-full max-w-[1400px] px-4 pt-6 pb-4 sm:pb-6">
        <DetailHeroLayout
          class="mb-8"
          cover={
            coverUrl() ? (
              <img
                src={coverUrl()}
                alt={tb().title || ''}
                class="absolute inset-0 h-full w-full object-cover"
              />
            ) : (
              <div class="absolute inset-0 flex items-center justify-center text-xs text-muted-foreground">
                {t('archive.noCover')}
              </div>
            )
          }
          badges={
            <Badge class="bg-primary text-primary-foreground hover:bg-primary/90">
              <BookOpen class="w-3 h-3 mr-1" />
              {t('tankoubon.collection')}
            </Badge>
          }
          title={tb().title}
          meta={
            <div class="flex flex-wrap items-center gap-x-3 gap-y-1 text-xs text-muted-foreground">
              <span class="tabular-nums">
                {t('tankoubon.archiveCount')} {archiveCount()}
              </span>
              <span class="text-muted-foreground/60">•</span>
              <span class="tabular-nums">
                {t('tankoubon.totalPagesLabel')} {totalPages()}
              </span>
              <span class="text-muted-foreground/60">•</span>
              <span class="tabular-nums">
                {t('tankoubon.progress')} {progressPercent()}%
              </span>
              {progressPercent() > 0 ? (
                <div class="w-full">
                  <Progress class="mt-2 h-1.5" value={progressPercent()} />
                </div>
              ) : null}
            </div>
          }
          description={tb().description || undefined}
          tags={allTags().length > 0 ? <CollapsibleTagRow items={allTags().map((tag) => <TankoubonTagBadge tag={tag} onTagClick={handleTagClick} />)} /> : undefined}
          clearlogoUrl={clearlogoUrl() || undefined}
          clearlogoAlt={tb().title || ''}
          actions={
            <DetailActionPanel
              primary={{
                label: t('tankoubon.addArchive'),
                icon: <Plus class="w-4 h-4" />,
                onClick: () => setAddArchiveDialogOpen(true),
              }}
              actions={[
                {
                  id: 'favorite',
                  icon: <Heart class={`w-4 h-4 ${isFavorite() ? 'fill-current' : ''}`} />,
                  title: isFavorite() ? t('common.unfavorite') : t('common.favorite'),
                  onClick: handleFavoriteClick,
                  disabled: favoriteLoading(),
                  class: isFavorite() ? 'text-red-500 border-red-500' : '',
                },
                {
                  id: 'edit',
                  icon: <Edit class="w-4 h-4" />,
                  title: t('common.edit'),
                  onClick: () => setEditDialogOpen(true),
                },
                {
                  id: 'delete',
                  icon: <Trash2 class="w-4 h-4" />,
                  title: t('common.delete'),
                  onClick: () => setDeleteDialogOpen(true),
                  destructive: true,
                },
              ]}
            />
          }
        />

        <DetailContentGrid
          main={
            <>
              <TankoubonArchivesSection
                archives={archives()}
                filteredArchives={filteredArchives()}
                archivesLoading={archivesLoading()}
                archiveFilter={archiveFilter()}
                onArchiveFilterChange={setArchiveFilter}
                viewMode={archiveViewMode()}
                onViewModeChange={handleArchiveViewModeChange}
                selectionMode={selectionMode()}
                selectedArchiveIds={selectedArchiveIds()}
                removingArcids={removingArcids()}
                tankoubonId={tb().tankoubon_id}
                onAddArchive={() => setAddArchiveDialogOpen(true)}
                onRemoveArchive={(archive) => {
                  setRemoveTarget(archive);
                  setRemoveDialogOpen(true);
                }}
                onEnterSelectionMode={enterSelectionMode}
                onToggleArchiveCardSelection={toggleArchiveCardSelection}
              />

              <TankoubonRelatedSection
                tankoubonId={tb().tankoubon_id}
                relatedLoading={relatedLoading()}
                relatedTankoubons={relatedTankoubons()}
              />
            </>
          }
          side={
            <>
              {allTags().length > 0 ? (
                <DetailSectionCard title={t('archive.tagsAndMetadata') || '标签与元数据'} variant="glass">
                  <ArchiveTagGroups
                    tags={allTags()}
                    renderTag={(tag) => <TankoubonTagBadge tag={tag} onTagClick={handleTagClick} />}
                  />
                </DetailSectionCard>
              ) : null}
              <DetailSectionCard title={t('archive.basicInfo')} variant="glass">
                <DetailInfoList
                  items={[
                    { label: t('tankoubon.name'), value: tb().title },
                    { label: t('tankoubon.archiveCount'), value: archiveCount() },
                    { label: t('tankoubon.totalPagesLabel'), value: totalPages() },
                    {
                      label: t('archive.createdAt'),
                      value: tb().created_at
                        ? new Date(tb().created_at!).toLocaleDateString()
                        : t('archive.unknown'),
                    },
                    {
                      label: t('archive.updatedAt'),
                      value: tb().updated_at
                        ? new Date(tb().updated_at!).toLocaleDateString()
                        : t('archive.unknown'),
                    },
                  ]}
                />
              </DetailSectionCard>
            </>
          }
        />

        <ConfirmDialog
          open={removeDialogOpen()}
          onOpenChange={(open) => {
            setRemoveDialogOpen(open);
            if (!open) setRemoveTarget(null);
          }}
          title={t('tankoubon.removeArchiveConfirmTitle')}
          description={t('tankoubon.removeArchiveConfirmMessage').replace('{title}', removeTarget()?.title ?? '')}
          onConfirm={confirmRemoveArchive}
          confirmText={t('common.remove')}
          cancelText={t('common.cancel')}
        />

        <ConfirmDialog
          open={removeSelectedDialogOpen()}
          onOpenChange={setRemoveSelectedDialogOpen}
          title={t('tankoubon.removeSelectedConfirmTitle')}
          description={t('tankoubon.removeSelectedConfirmMessage').replace('{count}', String(selectedArchiveCount()))}
          onConfirm={handleRemoveSelectedArchives}
          confirmText={t('common.remove')}
          cancelText={t('common.cancel')}
        />

        <TankoubonMetadataEditPanel
          open={editDialogOpen()}
          onOpenChange={setEditDialogOpen}
          tankoubon={tankoubon()}
          syncVersion={tankoubonSyncVersion()}
          archives={archives()}
          removingArcids={removingArcids()}
          canonicalizeTag={toCanonicalTag}
          onArchiveEdit={(archive) => {
            setReopenEditAfterMemberEdit(true);
            setEditDialogOpen(false);
            setEditingArchive(archive);
          }}
          onArchiveRemove={(archive) => {
            setRemoveTarget(archive);
            setRemoveDialogOpen(true);
          }}
          onSaved={() => {
            void fetchTankoubon();
          }}
        />

        <Show when={editingArchive()}>
          {(archive) => (
            <BaseMediaCardEditController
              id={archive().arcid}
              type="archive"
              initialTitle={archive().title}
              initialSummary={archive().description}
              initialTags={archive().tags}
              thumbnailAssetId={getCoverAssetId(archive())}
              onOpenChange={(open) => {
                if (open) return;
                setEditingArchive(null);
                void fetchArchives();
                if (!reopenEditAfterMemberEdit()) return;
                setReopenEditAfterMemberEdit(false);
                setEditDialogOpen(true);
              }}
              onSaved={() => {
                void fetchArchives();
              }}
            />
          )}
        </Show>

        {/* Delete Confirmation Dialog */}
        <AlertDialog open={deleteDialogOpen()} onOpenChange={setDeleteDialogOpen}>
          <AlertDialogContent>
            <AlertDialogHeader>
              <AlertDialogTitle>{t('tankoubon.deleteConfirmTitle')}</AlertDialogTitle>
              <AlertDialogDescription>
                {t('tankoubon.deleteConfirmMessage')}
              </AlertDialogDescription>
            </AlertDialogHeader>
            <AlertDialogFooter>
              <AlertDialogCancel>{t('common.cancel')}</AlertDialogCancel>
              <AlertDialogAction
                onClick={handleDelete}
                class="bg-destructive text-destructive-foreground"
                disabled={deleting()}
              >
                {deleting() ? <Spinner size="sm" class="mr-2" /> : null}
                {t('common.delete')}
              </AlertDialogAction>
            </AlertDialogFooter>
          </AlertDialogContent>
        </AlertDialog>

        <TankoubonAddArchiveDialog
          open={addArchiveDialogOpen()}
          onOpenChange={setAddArchiveDialogOpen}
          tankoubonId={tb().tankoubon_id}
          existingMemberIds={extractTankoubonMemberIds(tb().children)}
          onAdded={() => {
            void fetchTankoubon();
          }}
        />
      </main>

      {selectionMode() ? (
        <HomeBatchActionBar
          visible={selectionMode()}
          selectedTotal={selectedArchiveCount()}
          hasAnySelected={selectedArchiveCount() > 0}
          selectedArchiveCount={selectedArchiveCount()}
          selectedTankoubonCount={0}
          batchActionRunning={batchActionRunning()}
          batchEditApplying={batchEditApplying()}
          batchEditOpen={batchEditOpen()}
          setBatchEditOpen={setBatchEditOpen}
          metadataPlugins={batchMetadataPlugins()}
          actions={batchActions()}
          showBatchEditDialog
          onApplyBatchEdit={applyBatchEdit}
          onExit={exitSelectionMode}
          t={t}
        />
      ) : null}

      <TankoubonMobileActions
        tankoubon={tb()}
        t={t}
        isAuthenticated={auth.isAuthenticated}
        isAdmin={isAdmin()}
        isFavorite={isFavorite()}
        favoriteLoading={favoriteLoading()}
        deleteLoading={deleting()}
        onFavoriteClick={handleFavoriteClick}
        onEdit={() => setEditDialogOpen(true)}
        onDelete={handleDelete}
        onAddArchive={() => setAddArchiveDialogOpen(true)}
      />
    </div>
        )}
      </Show>
    </Show>
  );
}

export default function TankoubonDetailPage() {
  return <TankoubonDetailContent />;
}
