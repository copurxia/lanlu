import { createMemo, createSignal, createTrackedEffect, For, onSettled, Show } from 'solid-js';
import { useNavigate, useLocation } from '@solidjs/router';
import { ArchiveCard } from '@/components/archive/ArchiveCard';
import { HomeBatchActionBar, type BatchActionBarItem } from '@/components/home/HomeBatchActionBar';
import { Button } from '@/components/ui/button';
import { Badge } from '@/components/ui/badge';
import { Spinner } from '@/components/ui/spinner';
import { Input } from '@/components/ui/input';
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
import {
  Dialog,
  DialogBody,
  DialogContent,
  DialogHeader,
  DialogTitle,
  DialogFooter,
} from '@/components/ui/dialog';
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
import { ChunkedUploadService } from '@/lib/services/chunked-upload-service';
import { TaskPoolService } from '@/lib/services/taskpool-service';
import { FavoriteService } from '@/lib/services/favorite-service';
import { PluginService, type Plugin } from '@/lib/services/plugin-service';
import { RecommendationService } from '@/lib/services/recommendation-service';
import { TagService } from '@/lib/services/tag-service';
import { useAuth } from '@/contexts/AuthContext';
import { useLanguage } from '@/contexts/LanguageContext';
import { useConfirmContext } from '@/contexts/ConfirmProvider';
import { useGridRowCoverHeights } from '@/hooks/use-grid-row-cover-heights';
import { useToast } from '@/hooks/use-toast';
import { appEvents, AppEvents } from '@/lib/utils/events';
import { logger } from '@/lib/utils/logger';
import { stripNamespace, parseTags } from '@/lib/utils/tag-utils';
import { getArchiveAssetId, getCoverAssetId } from '@/lib/utils/archive-assets';
import { buildMetadataAssetInputs, normalizeTankoubonMemberMetadataPatch } from '@/lib/utils/metadata';
import { applyAssetPreviewValue, parseMetadataPluginPreviewResult } from '@/lib/utils/metadata-plugin-preview';
import { buildReaderPath } from '@/lib/utils/reader';
import { parseSourceId } from '@/lib/utils/source-id-utils';
import { cn } from '@/lib/utils/utils';
import { ArchiveMetadataEditDialog } from '@/components/archive/ArchiveMetadataEditDialog';
import { BaseMediaCardEditController } from '@/components/ui/base-media-card-edit-controller';
import { RecommendationCardRow } from '@/components/recommendations/RecommendationCardRow';
import { ArrowLeft, Check, Download, Edit, RotateCcw, Trash2, Plus, BookOpen, Heart, Search, Square, ExternalLink, LayoutGrid, List, Eye, Minus } from '@lucide/solid';
import type { Tankoubon, TankoubonMemberMetadataPatch, TankoubonMetadata } from '@/types/tankoubon';
import type { Archive } from '@/types/archive';
import type { RecommendationItemType } from '@/types/recommendation';
import type { BatchEditPayload } from '@/components/archive/BatchEditDialog';

type ArchiveViewMode = 'grid' | 'list';

type RpcSelectOption = {
  index: number;
  label: string;
  description?: string;
  cover?: string;
};

type RpcSelectRequest = {
  request_id: string;
  title: string;
  message?: string;
  default_index?: number;
  timeout_seconds?: number;
  options: RpcSelectOption[];
};

function parseRpcSelectRequest(message: string): RpcSelectRequest | null {
  const prefix = '[RPC_SELECT]';
  if (!message?.startsWith(prefix)) return null;
  try {
    const parsed = JSON.parse(message.slice(prefix.length)) as RpcSelectRequest;
    if (!parsed?.request_id || !Array.isArray(parsed?.options) || parsed.options.length === 0) {
      return null;
    }
    return parsed;
  } catch {
    return null;
  }
}

const ARCHIVE_VIEW_MODE_STORAGE_KEY = 'tankoubon_archive_view_mode';
const MOBILE_BREAKPOINT_MEDIA_QUERY = '(max-width: 639px)';

type ArchiveListItemProps = {
  archive: Archive;
  isRemoving: boolean;
  onRemove: () => void;
  selectionMode?: boolean;
  selected?: boolean;
  onToggleSelect?: () => void;
  sourceParentRemoteId?: string | null;
  tankoubonId?: string;
};

function ArchiveListItem(props: ArchiveListItemProps) {
  const navigate = useNavigate();
  const langCtx = useLanguage();
  const t = langCtx.t;
  const coverAssetId = () => getArchiveAssetId(props.archive, 'cover');
  const canSelect = () => Boolean(props.onToggleSelect);
  const selectionMode = () => props.selectionMode ?? false;
  const selected = () => props.selected ?? false;
  const [isFavorite, setIsFavorite] = createSignal<boolean>(() => props.archive.isfavorite || false);
  const [favoriteLoading, setFavoriteLoading] = createSignal(false);
  const parsedTags = createMemo(() => parseTags(props.archive.tags).map(stripNamespace).slice(0, 8));

  createTrackedEffect(() => {
    setIsFavorite(props.archive.isfavorite || false);
  });

  const handleFavoriteClick = async (e: MouseEvent) => {
    e.stopPropagation();
    if (favoriteLoading()) return;
    setFavoriteLoading(true);
    try {
      const nextFavorite = !isFavorite();
      const success = await FavoriteService.setFavorite('archive', props.archive.arcid, nextFavorite);
      if (success) setIsFavorite(nextFavorite);
    } catch (error) {
      logger.operationFailed('toggle archive favorite', error);
    } finally {
      setFavoriteLoading(false);
    }
  };

  const handleNavigateToReader = () => {
    if (props.archive.arcid.startsWith('source:')) {
      navigate(buildReaderPath(props.archive.arcid, props.archive.progress, props.tankoubonId));
      return;
    }
    navigate(buildReaderPath(props.archive.arcid, props.archive.progress, props.tankoubonId));
  };

  const handleNavigateToDetails = () => {
    if (props.archive.arcid.startsWith('source:')) {
      navigate(`/archive?id=${encodeURIComponent(props.archive.arcid)}`);
      return;
    }
    navigate(`/archive?id=${props.archive.arcid}`);
  };

  const handleActivate = () => {
    if (selectionMode()) {
      props.onToggleSelect?.();
      return;
    }
    handleNavigateToReader();
  };

  return (
    <div
      class={cn(
        'relative rounded-lg border-none bg-transparent p-3 sm:p-4 cursor-pointer transition-shadow hover:shadow-xs',
        selectionMode() && selected() && 'bg-primary/5 ring-1 ring-primary/30',
        selectionMode() && !selected() && 'bg-muted/20',
      )}
      role="button"
      tabindex={0}
      onClick={handleActivate}
      onKeyDown={(e) => {
        if (e.key === 'Enter' || e.key === ' ') {
          e.preventDefault();
          handleActivate();
        }
      }}
    >
      {canSelect() ? (
        <button
          type="button"
          class={[
            'absolute left-3 top-3 z-10 inline-flex h-7 w-7 items-center justify-center rounded-full border transition-colors',
            selected()
              ? 'bg-primary text-primary-foreground border-primary/60 shadow-xs'
              : selectionMode()
                ? 'bg-background/95 text-foreground border-border shadow-xs hover:bg-background'
                : 'bg-background/90 text-muted-foreground border-border/80 shadow-xs hover:bg-background hover:text-foreground',
          ].join(' ')}
          onClick={(e: MouseEvent) => {
            e.stopPropagation();
            props.onToggleSelect?.();
          }}
          aria-label={selected() ? t('home.unselectItem') : t('home.selectItem')}
          title={selected() ? t('home.unselectItem') : t('home.selectItem')}
        >
          {selected() ? <Check class="h-4 w-4" /> : <Square class="h-4 w-4" />}
        </button>
      ) : null}

      {!selectionMode() ? (
        <div class="absolute right-3 top-3 flex items-center gap-2">
          <Button
            variant="secondary"
            size="icon"
            class="h-8 w-8"
            title={t('archive.details')}
            onClick={(e: MouseEvent) => {
              e.stopPropagation();
              handleNavigateToDetails();
            }}
          >
            <Eye class="h-4 w-4" />
          </Button>
          {TankoubonService.isLocallyStoredTankoubon(props.archive.arcid) && (
            <>
              <Button
                type="button"
                variant="secondary"
                size="icon"
                class={`h-8 w-8 ${isFavorite() ? 'text-red-500' : ''}`}
                title={isFavorite() ? t('common.unfavorite') : t('common.favorite')}
                disabled={favoriteLoading()}
                onClick={handleFavoriteClick}
              >
                {favoriteLoading() ? <Spinner size="sm" /> : <Heart class={`h-4 w-4 ${isFavorite() ? 'fill-current' : ''}`} />}
              </Button>
              <Button
                type="button"
                variant="secondary"
                size="icon"
                class="h-8 w-8"
                title={t('tankoubon.removeArchive')}
                disabled={props.isRemoving}
                onClick={(e: MouseEvent) => {
                  e.stopPropagation();
                  props.onRemove();
                }}
              >
                {props.isRemoving ? <Spinner size="sm" /> : <Minus class="h-4 w-4" />}
              </Button>
            </>
          )}
        </div>
      ) : null}

      <div class={cn('flex gap-3 sm:gap-4', canSelect() && 'pl-10')}>
        <div class="relative h-24 w-16 shrink-0 overflow-hidden rounded-md bg-muted">
          {coverAssetId() ? (
            <img
              src={`/api/assets/${coverAssetId()}`}
              alt={props.archive.title}
              class="absolute inset-0 h-full w-full object-cover"
              decoding="async"
            />
          ) : (
            <div class="absolute inset-0 flex items-center justify-center text-[10px] text-muted-foreground">
              {t('archive.noCover')}
            </div>
          )}
        </div>

        <div class={cn('min-w-0 flex-1', !selectionMode() && 'pr-28')}>
          <h3 class="font-semibold leading-tight line-clamp-2 hover:text-primary transition-colors" title={props.archive.title}>
            {props.archive.title}
          </h3>
          <div class="mt-1 text-xs text-muted-foreground">
            {t('archive.pages').replace('{count}', String(props.archive.pagecount))}
            {props.archive.progress > 0 && props.archive.pagecount > 0
              ? ` • ${Math.round((props.archive.progress / props.archive.pagecount) * 100)}% ${t('common.read')}`
              : ''}
          </div>

          {props.archive.description && (
            <p class="mt-2 text-sm text-muted-foreground line-clamp-2" title={props.archive.description}>
              {props.archive.description}
            </p>
          )}

          {parsedTags().length > 0 && (
            <div class="mt-2 flex flex-wrap gap-1">
              <For each={parsedTags()}>
                {(tag) => (
                  <Badge variant="secondary" class="max-w-full text-[10px] sm:text-xs" title={tag}>
                    <span class="truncate">{tag}</span>
                  </Badge>
                )}
              </For>
            </div>
          )}
        </div>
      </div>
    </div>
  );
}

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
  const sourceParsed = () => {
    const id = tankoubonId();
    return id ? parseSourceId(id) : null;
  };
  const isSourceMode = () => sourceParsed() !== null;
  const remoteId = () => sourceParsed()?.remoteId ?? null;

  const [tankoubon, setTankoubon] = createSignal<TankoubonMetadata | null>(null);
  const [archives, setArchives] = createSignal<Archive[]>([]);
  const [loading, setLoading] = createSignal(true);
  const [archivesLoading, setArchivesLoading] = createSignal(false);
  const [relatedTankoubons, setRelatedTankoubons] = createSignal<Tankoubon[]>([]);
  const [relatedLoading, setRelatedLoading] = createSignal(false);
  const [isFavorite, setIsFavorite] = createSignal(false);
  const [favoriteLoading, setFavoriteLoading] = createSignal(false);

  // Edit dialog state
  const [editDialogOpen, setEditDialogOpen] = createSignal(false);
  const [editName, setEditName] = createSignal('');
  const [editSummary, setEditSummary] = createSignal('');
  const [editTags, setEditTags] = createSignal<string[]>([]);
  const [editCover, setEditCover] = createSignal('');
  const [editBackdrop, setEditBackdrop] = createSignal('');
  const [editClearlogo, setEditClearlogo] = createSignal('');
  const [editAssetCoverId, setEditAssetCoverId] = createSignal('');
  const [editAssetBackdropId, setEditAssetBackdropId] = createSignal('');
  const [editAssetClearlogoId, setEditAssetClearlogoId] = createSignal('');
  const [coverUploading, setCoverUploading] = createSignal(false);
  const [backdropUploading, setBackdropUploading] = createSignal(false);
  const [clearlogoUploading, setClearlogoUploading] = createSignal(false);
  const [saving, setSaving] = createSignal(false);

  // Metadata plugin state (preview mode: fill edit form without DB write-back)
  const [metadataPlugins, setMetadataPlugins] = createSignal<Plugin[]>([]);
  const [selectedMetadataPlugin, setSelectedMetadataPlugin] = createSignal<string>('');
  const [metadataPluginParam, setMetadataPluginParam] = createSignal<string>('');
  const [isMetadataPluginRunning, setIsMetadataPluginRunning] = createSignal(false);
  const [metadataPluginProgress, setMetadataPluginProgress] = createSignal<number | null>(null);
  const [metadataPluginMessage, setMetadataPluginMessage] = createSignal<string>('');
  const [rpcSelectTaskId, setRpcSelectTaskId] = createSignal<number | null>(null);
  const [rpcSelectRequest, setRpcSelectRequest] = createSignal<RpcSelectRequest | null>(null);
  const [rpcSelectSelectedIndex, setRpcSelectSelectedIndex] = createSignal<number | null>(null);
  const [rpcSelectRemainingSeconds, setRpcSelectRemainingSeconds] = createSignal<number | null>(null);
  const [tagTranslationMap, setTagTranslationMap] = createSignal<Record<string, string>>({});
  const resolvedRpcSelectRequestIds = new Set<string>();

  createTrackedEffect(() => {
    const request = rpcSelectRequest();
    const remaining = rpcSelectRemainingSeconds();
    if (!request || remaining == null) return;
    if (remaining <= 0) {
      setRpcSelectRequest(null);
      setRpcSelectTaskId(null);
      setRpcSelectSelectedIndex(null);
      setRpcSelectRemainingSeconds(null);
      return;
    }

    const timer = window.setTimeout(() => {
      setRpcSelectRemainingSeconds((current) => {
        if (current == null) return null;
        return Math.max(0, current - 1);
      });
    }, 1000);

    return () => window.clearTimeout(timer);
  });

  const [metadataArchivePatches, setMetadataArchivePatches] = createSignal<TankoubonMemberMetadataPatch[]>([]);

  // Delete dialog state
  const [deleteDialogOpen, setDeleteDialogOpen] = createSignal(false);
  const [deleting, setDeleting] = createSignal(false);

  // Remove archive state
  const [removeDialogOpen, setRemoveDialogOpen] = createSignal(false);
  const [removeTarget, setRemoveTarget] = createSignal<Archive | null>(null);
  const [removingArcids, setRemovingArcids] = createSignal<Set<string>>(new Set<string>());

  // Edit archive state (from collection edit sidebar)
  const [editingArchive, setEditingArchive] = createSignal<Archive | null>(null);

  // Add archive dialog state
  const [addArchiveDialogOpen, setAddArchiveDialogOpen] = createSignal(false);
  const [availableArchives, setAvailableArchives] = createSignal<Archive[]>([]);
  const [searchQuery, setSearchQuery] = createSignal('');
  const [searchLoading, setSearchLoading] = createSignal(false);
  const [selectedArchives, setSelectedArchives] = createSignal<Set<string>>(new Set<string>());
  const [addingArchives, setAddingArchives] = createSignal(false);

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
    if (saved === 'grid' || saved === 'list') {
      setArchiveViewMode(saved);
      return;
    }

    const mobileDefault = typeof window.matchMedia === 'function'
      ? window.matchMedia(MOBILE_BREAKPOINT_MEDIA_QUERY).matches
      : false;
    setArchiveViewMode(mobileDefault ? 'list' : 'grid');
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

  const tagReverseMap = createMemo(() => {
    const rev: Record<string, string> = {};
    for (const [canonical, translated] of Object.entries(tagTranslationMap() || {})) {
      const text = (translated || '').trim();
      if (!text) continue;
      const idx = canonical.indexOf(':');
      if (idx > 0) {
        const ns = canonical.slice(0, idx);
        rev[`${ns}:${text}`] = canonical;
      } else {
        rev[text] = canonical;
      }
    }
    return rev;
  });

  const toCanonicalTag = (tag: string): string => {
    const key = String(tag || '').trim();
    return tagReverseMap()[key] || key;
  };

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
      const normalizedName = data.title || '';
      const normalizedSummary = data.description || '';
      const normalizedTags = Array.isArray(data.tags) ? data.tags.map((tag) => String(tag || '').trim()).filter(Boolean) : [];
      const memberMetadata = Array.isArray(data.children) ? data.children : [];
      const nextData: TankoubonMetadata = {
        ...data,
        tankoubon_id: data.tankoubon_id || id,
        title: normalizedName,
        description: normalizedSummary,
        tags: normalizedTags,
        children: memberMetadata,
        archive_count: typeof data.archive_count === 'number' ? data.archive_count : memberMetadata.length,
      };

      setTankoubon(nextData);
      setMetadataArchivePatches(memberMetadata.map((item) => normalizeTankoubonMemberMetadataPatch(item)));
      setIsFavorite(Boolean(nextData.isfavorite));
      setEditName(normalizedName);
      setEditSummary(normalizedSummary);
      setEditTags(normalizedTags.map(toCanonicalTag));
      setEditCover('');
      setEditBackdrop('');
      setEditClearlogo('');
      setEditAssetCoverId(String(getCoverAssetId(nextData) || ''));
      setEditAssetBackdropId(String(getArchiveAssetId(nextData, 'backdrop') || ''));
      setEditAssetClearlogoId(String(getArchiveAssetId(nextData, 'clearlogo') || ''));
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
        if (!cancelled) {
          setRelatedTankoubons([]);
        }
      })
      .finally(() => {
        if (!cancelled) {
          setRelatedLoading(false);
        }
      });

    return () => {
      cancelled = true;
    };
  });

  const trackRelatedInteraction = async (
    interactionType: 'click' | 'open_reader' | 'favorite',
    itemType: RecommendationItemType,
    itemId: string
  ) => {
    const id = tankoubonId();
    if (!id) return;

    try {
      await RecommendationService.recordInteraction({
        scene: 'tankoubon_related',
        seed_entity_type: 'tankoubon',
        seed_entity_id: id,
        item_type: itemType,
        item_id: itemId,
        interaction_type: interactionType,
      });
    } catch (error) {
      logger.apiError(`track tankoubon related ${interactionType}`, error);
    }
  };

  // Helper function to display translated tag
  const displayTag = (tag: string): string => {
    const key = String(tag || '').trim();
    if (!key) return '';
    const idx = key.indexOf(':');
    return idx > 0 ? key.slice(idx + 1) : key;
  };

  const handleTagClick = (tag: string) => {
    const canonical = toCanonicalTag(tag);
    if (!canonical) return;
    const q = canonical.includes(':') ? canonical : displayTag(canonical);
    const trimmed = q.trim();
    if (!trimmed) return;
    const exactQuery = trimmed.endsWith('$') ? trimmed : `${trimmed}$`;
    navigate(`/?q=${encodeURIComponent(exactQuery)}`);
  };

  const renderTagBadge = (tag: string) => {
    const key = String(tag || '').trim();
    const idx = key.indexOf(':');
    const namespace = idx > 0 ? key.slice(0, idx).trim().toLowerCase() : '';
    const isSource = namespace === 'source';
    const sourceValue = isSource ? displayTag(key).trim() : '';
    const hasScheme = sourceValue.startsWith('http://') || sourceValue.startsWith('https://');
    const sourceUrl = isSource && sourceValue ? (hasScheme ? sourceValue : `https://${sourceValue}`) : '';

    return (
      <Badge
        variant="secondary"
        class="max-w-full cursor-pointer"
        title={tag}
        onClick={() => handleTagClick(tag)}
      >
        <span class="flex items-center gap-1 max-w-full">
          <span class="truncate">{displayTag(tag)}</span>
          {isSource && sourceValue && (
            <a
              href={sourceUrl}
              target="_blank"
              rel="noopener noreferrer"
              class="hover:text-primary transition-colors shrink-0"
              title={sourceUrl}
              onClick={(e: MouseEvent) => e.stopPropagation()}
            >
              <ExternalLink class="w-3.5 h-3.5" />
            </a>
          )}
        </span>
      </Badge>
    );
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

  // Handle edit
  const handleEdit = async () => {
    const current = tankoubon();
    if (!current) return;

    try {
      setSaving(true);
      const parseAssetId = (raw: string): number | undefined => {
        const value = Number(String(raw || '').trim());
        if (!Number.isFinite(value)) return undefined;
        const id = Math.trunc(value);
        return id > 0 ? id : undefined;
      };
      const assetIds = {
        cover: parseAssetId(editAssetCoverId()),
        backdrop: parseAssetId(editAssetBackdropId()),
        clearlogo: parseAssetId(editAssetClearlogoId()),
      };
      const childrenPayload = metadataArchivePatches().map((item) => ({
        title: item.title || '',
        type: 0,
        description: item.description || '',
        tags: Array.isArray(item.tags)
          ? item.tags
          : String(item.tags || '')
              .split(',')
              .map((tag) => tag.trim())
              .filter(Boolean),
        assets: buildMetadataAssetInputs(
          {
            cover: item.cover || undefined,
            backdrop: item.backdrop || undefined,
            clearlogo: item.clearlogo || undefined,
          },
        ),
        entity_id: item.entity_id,
        entity_type: item.entity_type || 'archive',
        volume_no: item.volume_no,
        order_index: item.order_index,
        locator: item.locator,
        updated_at: item.updated_at,
        pages: item.pages,
      }));
      await TankoubonService.updateMetadata(current.tankoubon_id, {
        title: editName(),
        type: 1,
        description: editSummary(),
        tags: editTags(),
        assets: buildMetadataAssetInputs(
          {
            cover: editCover() || undefined,
            backdrop: editBackdrop() || undefined,
            clearlogo: editClearlogo() || undefined,
          },
          assetIds,
        ),
        metadata_namespace: selectedMetadataPlugin() || undefined,
        children: childrenPayload,
      });
      setEditDialogOpen(false);
      setMetadataArchivePatches([]);
      void fetchTankoubon();
    } catch (error) {
      logger.operationFailed('update tankoubon', error);
    } finally {
      setSaving(false);
    }
  };

  const uploadMetadataAsset = (slot: 'cover' | 'backdrop' | 'clearlogo') => {
    if (saving() || isMetadataPluginRunning()) return;

    const input = document.createElement('input');
    input.type = 'file';
    input.accept = 'image/*';
    input.style.display = 'none';

    const setUploading = (next: boolean) => {
      if (slot === 'cover') {
        setCoverUploading(next);
        return;
      }
      if (slot === 'backdrop') {
        setBackdropUploading(next);
        return;
      }
      setClearlogoUploading(next);
    };

    input.onchange = async () => {
      const file = input.files?.[0];
      if (!file) {
        document.body.removeChild(input);
        return;
      }

      setUploading(true);
      try {
        const result = await ChunkedUploadService.uploadWithChunks(
          file,
          {
            targetType: 'metadata_asset',
            overwrite: true,
            contentType: file.type || 'application/octet-stream',
          },
          {
            onProgress: () => {},
            onChunkComplete: () => {},
            onError: () => {},
          }
        );
        if (!result.success) {
          throw new Error(result.error || t('archive.assetUploadFailed'));
        }

        const assetId = Number(result.data?.assetId ?? 0);
        if (!Number.isFinite(assetId) || assetId <= 0) {
          throw new Error(t('archive.assetUploadFailed'));
        }
        const normalizedAssetId = String(Math.trunc(assetId));

        if (slot === 'cover') {
          setEditAssetCoverId(normalizedAssetId);
          setEditCover('');
        } else if (slot === 'backdrop') {
          setEditAssetBackdropId(normalizedAssetId);
          setEditBackdrop('');
        } else {
          setEditAssetClearlogoId(normalizedAssetId);
          setEditClearlogo('');
        }

        success(t('archive.assetUploadSuccess'));
      } catch (error: any) {
        logger.operationFailed('upload tankoubon metadata asset', error, { slot });
        showError(error?.response?.data?.message || error?.message || t('archive.assetUploadFailed'));
      } finally {
        setUploading(false);
        document.body.removeChild(input);
      }
    };

    document.body.appendChild(input);
    input.click();
  };

  // Load metadata plugins when opening the edit dialog
  createTrackedEffect(() => {
    if (!editDialogOpen()) return;
    const currentSelected = selectedMetadataPlugin();
    let cancelled = false;
    void (async () => {
      try {
        const metas = await PluginService.getMetadataPlugins();
        if (cancelled) return;
        setMetadataPlugins(metas);
        if (!currentSelected && metas.length > 0) {
          setSelectedMetadataPlugin(metas[0].namespace);
        }
      } catch (e) {
        logger.apiError('load metadata plugins', e);
      }
    })();
    return () => {
      cancelled = true;
    };
  });

  const submitRpcSelect = async () => {
    const taskId = rpcSelectTaskId();
    const request = rpcSelectRequest();
    const selectedIndex = rpcSelectSelectedIndex();
    if (taskId == null || !request || selectedIndex == null) return;
    const requestId = request.request_id;
    const ok = await TaskPoolService.respondRpcSelect(taskId, requestId, selectedIndex);
    resolvedRpcSelectRequestIds.add(requestId);
    if (!ok) {
      logger.operationFailed('respond metadata rpc select (tankoubon)', new Error('rpc select response failed'));
      setRpcSelectRequest(null);
      setRpcSelectTaskId(null);
      setRpcSelectSelectedIndex(null);
      setRpcSelectRemainingSeconds(null);
      return;
    }
    setRpcSelectRequest(null);
    setRpcSelectTaskId(null);
    setRpcSelectSelectedIndex(null);
    setRpcSelectRemainingSeconds(null);
  };

  const abortRpcSelect = async () => {
    const taskId = rpcSelectTaskId();
    const request = rpcSelectRequest();
    if (taskId == null || !request) return;
    const requestId = request.request_id;
    const ok = await TaskPoolService.abortRpcSelect(taskId, requestId);
    resolvedRpcSelectRequestIds.add(requestId);
    if (!ok) {
      logger.operationFailed('abort metadata rpc select (tankoubon)', new Error('rpc select abort failed'));
      setRpcSelectRequest(null);
      setRpcSelectTaskId(null);
      setRpcSelectSelectedIndex(null);
      setRpcSelectRemainingSeconds(null);
      return;
    }
    setRpcSelectRequest(null);
    setRpcSelectTaskId(null);
    setRpcSelectSelectedIndex(null);
    setRpcSelectRemainingSeconds(null);
  };

  const runMetadataPlugin = async () => {
    const current = tankoubon();
    const plugin = selectedMetadataPlugin();
    if (!current) return;
    if (!plugin) return;

    resolvedRpcSelectRequestIds.clear();
    setIsMetadataPluginRunning(true);
    setMetadataPluginProgress(0);
    setMetadataPluginMessage(t('archive.metadataPluginEnqueued'));
    setRpcSelectRequest(null);
    setRpcSelectTaskId(null);
    setRpcSelectSelectedIndex(null);
    setRpcSelectRemainingSeconds(null);

    try {
      const metadataTags = editTags().map((tag) => tag.trim()).filter(Boolean);
      const rootAssets = buildMetadataAssetInputs(
        {
          cover: editCover() || undefined,
          backdrop: editBackdrop() || undefined,
          clearlogo: editClearlogo() || undefined,
        },
        {
          cover: /^\d+$/.test(editAssetCoverId().trim()) ? Number.parseInt(editAssetCoverId().trim(), 10) : undefined,
          backdrop: /^\d+$/.test(editAssetBackdropId().trim()) ? Number.parseInt(editAssetBackdropId().trim(), 10) : undefined,
          clearlogo: /^\d+$/.test(editAssetClearlogoId().trim()) ? Number.parseInt(editAssetClearlogoId().trim(), 10) : undefined,
        },
      ) || [];
      const archiveMembers = metadataArchivePatches().map((item) => ({
        title: item.title || '',
        type: 0,
        description: item.description || '',
        tags: Array.isArray(item.tags)
          ? item.tags
          : String(item.tags || '')
              .split(',')
              .map((tag) => tag.trim())
              .filter(Boolean),
        assets: buildMetadataAssetInputs(
          {
            cover: item.cover || undefined,
            backdrop: item.backdrop || undefined,
            clearlogo: item.clearlogo || undefined,
          },
        ),
        children: [],
        entity_id: item.entity_id,
        entity_type: item.entity_type || 'archive',
        volume_no: item.volume_no,
        order_index: item.order_index,
        locator: item.locator,
        updated_at: item.updated_at,
        pages: item.pages,
      }));
      const finalTask = await ArchiveService.runMetadataPluginForTarget(
        'tankoubon',
        current.tankoubon_id,
        plugin,
        metadataPluginParam(),
        {
          onUpdate: (task) => {
            setMetadataPluginProgress(typeof task.progress === 'number' ? task.progress : 0);
            setMetadataPluginMessage(task.message || '');

            const req = parseRpcSelectRequest(task.message || '');
            if (req) {
              if (resolvedRpcSelectRequestIds.has(req.request_id)) return;
              setRpcSelectTaskId(task.id);
              const currentReq = rpcSelectRequest();
              if (currentReq?.request_id === req.request_id) return;
              const defaultIndex = typeof req.default_index === 'number' ? req.default_index : 0;
              setRpcSelectSelectedIndex(defaultIndex >= 0 && defaultIndex < req.options.length ? defaultIndex : 0);
              const timeout = typeof req.timeout_seconds === 'number' && req.timeout_seconds > 0 ? Math.floor(req.timeout_seconds) : 90;
              setRpcSelectRemainingSeconds(timeout);
              setRpcSelectRequest(req);
            }
          },
        },
        {
          writeBack: false,
          metadata: {
            title: editName(),
            type: 1,
            description: editSummary(),
            tags: metadataTags,
            assets: rootAssets,
            children: archiveMembers,
          },
        }
      );

      if (finalTask.status !== 'completed') {
        const err = finalTask.result || finalTask.message || t('archive.metadataPluginFailed');
        logger.operationFailed('run metadata plugin (tankoubon)', new Error(err));
        return;
      }

      // Preview mode: parse plugin output and fill the edit form (no DB write-back).
      const previewResult = parseMetadataPluginPreviewResult(finalTask.result);
      if (!previewResult.ok) {
        if (!previewResult.parseFailed) {
          const err = previewResult.error || finalTask.result || finalTask.message || t('archive.metadataPluginFailed');
          logger.operationFailed('run metadata plugin (tankoubon)', new Error(err));
          return;
        }
      } else {
        const nextData = previewResult.data;
        if (nextData.title.trim()) setEditName(nextData.title);
        setEditSummary(nextData.summary);
        setEditTags(nextData.tags);
        applyAssetPreviewValue(nextData.cover, setEditCover, setEditAssetCoverId);
        applyAssetPreviewValue(nextData.backdrop, setEditBackdrop, setEditAssetBackdropId);
        applyAssetPreviewValue(nextData.clearlogo, setEditClearlogo, setEditAssetClearlogoId);
        setMetadataArchivePatches(
          nextData.children
            .map((item: unknown) => normalizeTankoubonMemberMetadataPatch(item))
            .filter((item: TankoubonMemberMetadataPatch) => item.entity_id || item.volume_no)
        );
      }

      setMetadataPluginMessage(t('archive.metadataPluginCompleted'));
      setMetadataPluginProgress(100);
    } catch (e) {
      logger.operationFailed('run metadata plugin (tankoubon)', e);
    } finally {
      setIsMetadataPluginRunning(false);
      setRpcSelectRequest(null);
      setRpcSelectTaskId(null);
      setRpcSelectSelectedIndex(null);
      setRpcSelectRemainingSeconds(null);
    }
  };

  // Handle delete
  const handleDelete = async () => {
    const current = tankoubon();
    if (!current) return;

    try {
      setDeleting(true);
      await TankoubonService.deleteTankoubon(current.tankoubon_id);
      navigate('/');
    } catch (error) {
      logger.operationFailed('delete tankoubon', error);
      setDeleting(false);
    }
  };

  // Handle remove archive from tankoubon
  const handleRemoveArchive = async (arcid: string) => {
    const current = tankoubon();
    if (!current) return;

    try {
      setRemovingArcids((prev) => new Set(prev).add(arcid));
      await TankoubonService.removeArchiveFromTankoubon(current.tankoubon_id, arcid);
      void fetchTankoubon();
    } catch (error) {
      logger.operationFailed('remove archive', error);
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
    await handleRemoveArchive(target.arcid);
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

  // Search for archives to add
  const searchArchives = async () => {
    const query = searchQuery();
    const current = tankoubon();
    const language = langCtx.language;
    try {
      setSearchLoading(true);
      const result = await ArchiveService.search({
        filter: query,
        page: 1,
        pageSize: 50,
        groupby_tanks: false, // Don't group by tanks when searching for archives to add
        lang: language,
      });

      // Filter out archives already in this tankoubon
      const existingArcids = new Set(
        (current?.children || [])
          .map((item) => String(item.entity_id || '').trim())
          .filter(Boolean)
      );
      const filtered = result.data
        .filter((item): item is Archive => Boolean(item) && typeof item === 'object' && 'arcid' in item)
        .filter((a) => !existingArcids.has(a.arcid));
      setAvailableArchives(filtered);
    } catch (error) {
      logger.apiError('search archives', error);
    } finally {
      setSearchLoading(false);
    }
  };

  // Handle add archives
  const handleAddArchives = async () => {
    const current = tankoubon();
    const selected = selectedArchives();
    if (!current || selected.size === 0) return;

    try {
      setAddingArchives(true);
      const promises = Array.from(selected).map((arcid) =>
        TankoubonService.addArchiveToTankoubon(current.tankoubon_id, arcid)
      );
      await Promise.all(promises);
      setAddArchiveDialogOpen(false);
      setSelectedArchives(new Set<string>());
      setAvailableArchives([]);
      setSearchQuery('');
      void fetchTankoubon();
    } catch (error) {
      logger.operationFailed('add archives', error);
    } finally {
      setAddingArchives(false);
    }
  };

  // Toggle archive selection
  const toggleArchiveSelection = (arcid: string) => {
    const newSelected = new Set(selectedArchives());
    if (newSelected.has(arcid)) {
      newSelected.delete(arcid);
    } else {
      newSelected.add(arcid);
    }
    setSelectedArchives(newSelected);
  };

  const filteredArchives = createMemo(() => {
    const q = archiveFilter().trim().toLowerCase();
    if (!q) return archives();
    return archives().filter((a) => {
      const title = String(a.title || '').toLowerCase();
      const tags = String(a.tags || '').toLowerCase();
      return title.includes(q) || tags.includes(q);
    });
  });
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
      title: t('common.delete'),
      description: t('home.batchDeleteConfirm').replace('{count}', String(count)),
      confirmText: t('common.delete'),
      cancelText: t('common.cancel'),
      variant: 'destructive',
    });
    if (!confirmed) return;

    const jobs: Array<() => Promise<void>> = ids.map((id) => () => ArchiveService.deleteArchive(id));
    await runBatchAction(t('common.delete'), jobs);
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
                ? applySummary(baseSummary, payload.summaryMode, payload.summaryValue)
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
      id: 'delete',
      label: t('common.delete'),
      title: t('common.delete'),
      icon: <Trash2 class="mr-1 h-4 w-4" />,
      disabled: !canBatchDelete() || batchActionRunning() || batchEditApplying() || batchRemovingArchives(),
      destructive: true,
      onClick: () => void handleBatchDelete(),
    },
    {
      id: 'remove-selected',
      label: t('tankoubon.removeSelected'),
      title: t('tankoubon.removeSelected'),
      icon: batchRemovingArchives()
        ? <Spinner size="sm" class="mr-1" />
        : <Minus class="mr-1 h-4 w-4" />,
      disabled: !hasAnySelected() || batchActionRunning() || batchEditApplying() || batchRemovingArchives(),
      onClick: () => { setRemoveSelectedDialogOpen(true); },
    },
  ]);
  const filteredArchiveKeys = createMemo(
    () => filteredArchives().map((archive) => `tankoubon-archive:${archive.arcid}`)
  );
  const archiveGrid = useGridRowCoverHeights(filteredArchiveKeys);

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
  const progressPercent = () => {
    const pages = totalPages();
    const progress = totalProgress();
    return pages > 0 && progress > 0
      ? Math.max(0, Math.min(100, Math.round((progress / pages) * 100)))
      : 0;
  };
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
          tags={allTags().length > 0 ? <CollapsibleTagRow items={allTags().map((tag) => renderTagBadge(tag))} /> : undefined}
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
              <DetailSectionCard
                title={
                  <div class="flex w-full flex-wrap items-center gap-2">
                    <span class="text-base font-semibold lg:text-lg">{t('tankoubon.archivesTitle')}</span>
                    <Badge variant="secondary" class="tabular-nums">
                      {archiveFilter().trim() ? `${filteredArchives().length}/${archives().length}` : String(archives().length)}
                    </Badge>
                    <div class="inline-flex items-center gap-0.5 rounded-lg border border-border/60 bg-background/55 backdrop-blur-sm p-0.5">
                      <button
                        type="button"
                        onClick={() => handleArchiveViewModeChange('grid')}
                        title={t('tankoubon.switchToGridView')}
                        aria-label={t('tankoubon.switchToGridView')}
                        aria-pressed={archiveViewMode() === 'grid' ? 'true' : 'false'}
                        class={`inline-flex h-8 w-8 items-center justify-center rounded-md transition-colors ${
                          archiveViewMode() === 'grid'
                            ? 'bg-primary/20 text-primary ring-1 ring-primary/55 shadow-xs shadow-primary/20'
                            : 'text-muted-foreground/80 hover:bg-background/35 hover:text-foreground'
                        }`}
                      >
                        <LayoutGrid class={`h-4 w-4 ${archiveViewMode() === 'grid' ? 'opacity-100' : 'opacity-70'}`} />
                      </button>
                      <button
                        type="button"
                        onClick={() => handleArchiveViewModeChange('list')}
                        title={t('tankoubon.switchToListView')}
                        aria-label={t('tankoubon.switchToListView')}
                        aria-pressed={archiveViewMode() === 'list' ? 'true' : 'false'}
                        class={`inline-flex h-8 w-8 items-center justify-center rounded-md transition-colors ${
                          archiveViewMode() === 'list'
                            ? 'bg-primary/20 text-primary ring-1 ring-primary/55 shadow-xs shadow-primary/20'
                            : 'text-muted-foreground/80 hover:bg-background/35 hover:text-foreground'
                        }`}
                      >
                        <List class={`h-4 w-4 ${archiveViewMode() === 'list' ? 'opacity-100' : 'opacity-70'}`} />
                      </button>
                    </div>
                    <div class="relative w-48 sm:w-60 ml-auto">
                      <Search class="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-muted-foreground" />
                      <Input
                        value={archiveFilter()}
                        onChange={(e: any) => setArchiveFilter(e.target.value)}
                        placeholder={t('tankoubon.filterPlaceholder')}
                        class="h-9 pl-9 text-sm w-full"
                      />
                    </div>
                  </div>
                }
                variant="transparent"
                headerClassName="!border-b-0"
              >

        {archivesLoading() ? (
          <div class="flex justify-center items-center h-32">
            <Spinner />
          </div>
        ) : archives().length === 0 ? (
          <div class="text-center py-0 rounded-lg border-none bg-transparent shadow-none dark:bg-transparent">
            <p class="text-muted-foreground mb-4">{t('tankoubon.noArchives')}</p>
            <Button onClick={() => setAddArchiveDialogOpen(true)}>
              <Plus class="w-4 h-4 mr-2" />
              {t('tankoubon.addArchive')}
            </Button>
          </div>
        ) : filteredArchives().length === 0 ? (
          <div class="text-center py-0 rounded-lg border-none bg-transparent shadow-none dark:bg-transparent">
            <p class="text-muted-foreground mb-1">{t('tankoubon.noMatchingArchives')}</p>
            <Button variant="ghost" onClick={() => setArchiveFilter('')}>
              {t('common.reset')}
            </Button>
          </div>
        ) : archiveViewMode() === 'grid' ? (
          <div class="space-y-4">
            <div
              ref={(node) => { archiveGrid.containerRef(node); }}
              class="grid grid-cols-2 sm:grid-cols-2 md:grid-cols-3 lg:grid-cols-3 xl:grid-cols-4 2xl:grid-cols-4 3xl:grid-cols-5 gap-4"
            >
              <For each={filteredArchives()}>
                {(archive, index) => {
                  const isRemoving = () => removingArcids().has(archive.arcid);
                  const itemKey = `tankoubon-archive:${archive.arcid}`;
                  return (
                    <div class="relative group">
                      <ArchiveCard
                        archive={archive}
                        index={index()}
                        coverHeight={archiveGrid.coverHeights[itemKey]}
                        surfaceClassName="border-none shadow-none bg-transparent"
                        detailPath={archive.arcid.startsWith('source:')
                          ? `/archive?id=${encodeURIComponent(archive.arcid)}`
                          : undefined}
                        readerPath={archive.arcid.startsWith('source:')
                          ? `/reader?id=${encodeURIComponent(archive.arcid)}`
                          : undefined}
                        selectable
                        selectionMode={selectionMode()}
                        selected={selectedArchiveIds().has(archive.arcid)}
                        onToggleSelect={(selected) => toggleArchiveCardSelection(archive.arcid, selected)}
                        onRequestEnterSelection={enterSelectionMode}
                        extraMenuItems={[
                          {
                            id: `remove-from-tankoubon:${archive.arcid}`,
                            label: t('tankoubon.removeArchive'),
                            icon: Minus,
                            group: 'management',
                            disabled: isRemoving(),
                            onClick: () => {
                              setRemoveTarget(archive);
                              setRemoveDialogOpen(true);
                            },
                          },
                        ]}
                        onCoverAspectRatioChange={(aspectRatio) => archiveGrid.reportCoverAspectRatio(itemKey, aspectRatio)}
                      />
                      {!selectionMode() ? (
                        <Button
                          type="button"
                          variant="secondary"
                          size="icon"
                          class="absolute right-2 top-2 h-8 w-8 rounded-full opacity-0 shadow-xs transition-opacity group-hover:opacity-100 focus:opacity-100"
                          title={t('tankoubon.removeArchive')}
                          disabled={isRemoving()}
                          onClick={() => {
                            setRemoveTarget(archive);
                            setRemoveDialogOpen(true);
                          }}
                        >
                          {isRemoving() ? <Spinner size="sm" /> : <Minus class="h-4 w-4" />}
                        </Button>
                      ) : null}
                    </div>
                  );
                }}
              </For>
            </div>
          </div>
        ) : (
          <div class="space-y-3 h-full flex flex-col">
            <For each={filteredArchives()}>
              {(archive) => {
                const isRemoving = () => removingArcids().has(archive.arcid);
                return (
                  <ArchiveListItem
                    archive={archive}
                    isRemoving={isRemoving()}
                    selectionMode={selectionMode()}
                    selected={selectedArchiveIds().has(archive.arcid)}
                    sourceParentRemoteId={isSourceMode() ? remoteId() : null}
                    tankoubonId={tb().tankoubon_id}
                    onToggleSelect={() => {
                      if (!selectionMode()) {
                        enterSelectionMode();
                      }
                      toggleArchiveCardSelection(archive.arcid);
                    }}
                    onRemove={() => {
                      setRemoveTarget(archive);
                      setRemoveDialogOpen(true);
                    }}
                  />
                );
              }}
            </For>
          </div>
        )}
              </DetailSectionCard>

              {(relatedLoading() || relatedTankoubons().length > 0) ? (
          <section class="mt-8 rounded-2xl border-none bg-transparent p-0 shadow-none dark:bg-transparent min-w-0">
            <div class="mb-4">
              <h2 class="text-lg font-semibold">{t('tankoubon.relatedTitle')}</h2>
              <p class="text-sm text-muted-foreground">{t('tankoubon.relatedDescription')}</p>
            </div>

            {relatedLoading() ? (
              <div class="flex min-h-32 items-center justify-center">
                <p class="text-sm text-muted-foreground">{t('common.loading')}</p>
              </div>
            ) : relatedTankoubons().length > 0 ? (
              <RecommendationCardRow
                items={relatedTankoubons()}
                scene="tankoubon_related"
                seedEntityType="tankoubon"
                seedEntityId={tb().tankoubon_id}
                cardSurfaceClassName="border-none shadow-none bg-transparent"
                onOpenReader={(itemType, itemId) => {
                  void trackRelatedInteraction('open_reader', itemType, itemId);
                }}
                onOpenDetails={(itemType, itemId) => {
                  void trackRelatedInteraction('click', itemType, itemId);
                }}
                onFavorite={(itemType, itemId) => {
                  void trackRelatedInteraction('favorite', itemType, itemId);
                }}
              />
            ) : (
              <p class="text-sm text-muted-foreground">{t('tankoubon.noRelated')}</p>
            )}
          </section>
        ) : null}
            </>
          }
          side={
            <>
              {allTags().length > 0 ? (
                <DetailSectionCard title={t('archive.tagsAndMetadata') || '标签与元数据'} variant="glass">
                  <ArchiveTagGroups tags={allTags()} renderTag={(tag) => renderTagBadge(tag)} />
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

        <ArchiveMetadataEditDialog
          open={editDialogOpen()}
          onOpenChange={setEditDialogOpen}
          t={t}
          titleLabel={t('tankoubon.name')}
          summaryLabel={t('tankoubon.summary')}
          tagsLabel={t('tankoubon.tags')}
          summaryPlaceholder={t('tankoubon.summaryPlaceholder')}
          tagsPlaceholder={t('tankoubon.tagsPlaceholder')}
          title={editName()}
          onTitleChange={setEditName}
          summary={editSummary()}
          onSummaryChange={setEditSummary}
          assetCoverId={editAssetCoverId()}
          onAssetCoverIdChange={setEditAssetCoverId}
          assetBackdropId={editAssetBackdropId()}
          onAssetBackdropIdChange={setEditAssetBackdropId}
          assetClearlogoId={editAssetClearlogoId()}
          onAssetClearlogoIdChange={setEditAssetClearlogoId}
          assetCoverValue={editCover()}
          assetBackdropValue={editBackdrop()}
          assetClearlogoValue={editClearlogo()}
          onUploadAssetCover={() => uploadMetadataAsset('cover')}
          onUploadAssetBackdrop={() => uploadMetadataAsset('backdrop')}
          onUploadAssetClearlogo={() => uploadMetadataAsset('clearlogo')}
          uploadingAssetCover={coverUploading()}
          uploadingAssetBackdrop={backdropUploading()}
          uploadingAssetClearlogo={clearlogoUploading()}
          tags={editTags()}
          onTagsChange={setEditTags}
          isSaving={saving()}
          saveDisabled={!editName().trim()}
          onSave={handleEdit}
          showMetadataPlugin
          metadataPlugins={metadataPlugins()}
          selectedMetadataPlugin={selectedMetadataPlugin()}
          onSelectedMetadataPluginChange={setSelectedMetadataPlugin}
          metadataPluginParam={metadataPluginParam()}
          onMetadataPluginParamChange={setMetadataPluginParam}
          isMetadataPluginRunning={isMetadataPluginRunning()}
          metadataPluginProgress={metadataPluginProgress()}
          metadataPluginMessage={metadataPluginMessage()}
          onRunMetadataPlugin={runMetadataPlugin}
          rpcSelect={{
            request: rpcSelectRequest(),
            selectedIndex: rpcSelectSelectedIndex(),
            remainingSeconds: rpcSelectRemainingSeconds(),
            onSelectIndex: setRpcSelectSelectedIndex,
            onAbort: abortRpcSelect,
            onSubmit: submitRpcSelect,
          }}
          archives={archives()}
          onArchiveEdit={setEditingArchive}
          onArchiveRemove={(archive) => {
            setRemoveTarget(archive);
            setRemoveDialogOpen(true);
          }}
          isRemovingArchiveId={removingArcids().size > 0 ? Array.from(removingArcids())[0] : null}
          archiveMetadataPatches={metadataArchivePatches()}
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
                if (!open) setEditingArchive(null);
              }}
              onSaved={() => {
                setEditingArchive(null);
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

        {/* Add Archive Dialog */}
        <Dialog open={addArchiveDialogOpen()} onOpenChange={setAddArchiveDialogOpen}>
          <DialogContent class="max-w-3xl max-h-[80vh]">
            <DialogHeader>
              <DialogTitle>{t('tankoubon.addArchive')}</DialogTitle>
            </DialogHeader>
            <DialogBody class="pt-0 space-y-4">
              <div class="flex gap-2">
                <Input
                  value={searchQuery()}
                  onChange={(e: any) => setSearchQuery(e.target.value)}
                  placeholder={t('tankoubon.searchArchivesPlaceholder')}
                  onKeyDown={(e: any) => e.key === 'Enter' && searchArchives()}
                />
                <Button onClick={searchArchives} disabled={searchLoading()}>
                  {searchLoading() ? <Spinner size="sm" /> : t('common.search')}
                </Button>
              </div>

              {availableArchives().length > 0 && (
                <div class="border rounded-lg p-4">
                  <p class="text-sm text-muted-foreground mb-3">
                    {t('tankoubon.selectArchives')} ({selectedArchives().size} {t('common.selected')})
                  </p>
                  <div class="grid grid-cols-2 sm:grid-cols-3 gap-3 max-h-96 overflow-y-auto">
                    <For each={availableArchives()}>
                      {(archive) => (
                        <div
                          class={`p-3 border rounded-lg cursor-pointer transition-colors ${
                            selectedArchives().has(archive.arcid)
                              ? 'border-primary bg-primary/10'
                              : 'hover:border-muted-foreground'
                          }`}
                          onClick={() => toggleArchiveSelection(archive.arcid)}
                        >
                          <p class="text-sm font-medium line-clamp-2">{archive.title}</p>
                          <p class="text-xs text-muted-foreground mt-1">
                            {archive.pagecount} {t('archive.pages').replace('{count}', '')}
                          </p>
                        </div>
                      )}
                    </For>
                  </div>
                </div>
              )}

              {availableArchives().length === 0 && searchQuery() && !searchLoading() && (
                <p class="text-center text-muted-foreground py-8">{t('tankoubon.noArchivesFound')}</p>
              )}
            </DialogBody>
            <DialogFooter>
              <Button variant="outline" onClick={() => setAddArchiveDialogOpen(false)}>
                {t('common.cancel')}
              </Button>
              <Button
                onClick={handleAddArchives}
                disabled={addingArchives() || selectedArchives().size === 0}
              >
                {addingArchives() ? <Spinner size="sm" class="mr-2" /> : null}
                {t('tankoubon.addSelected')} ({selectedArchives().size})
              </Button>
            </DialogFooter>
          </DialogContent>
        </Dialog>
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
