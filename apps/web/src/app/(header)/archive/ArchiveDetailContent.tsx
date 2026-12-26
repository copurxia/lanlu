import { createMemo, createSignal, createTrackedEffect, Show } from 'solid-js';
import type { JSX } from '@solidjs/web';
import { useNavigate, useLocation } from '@solidjs/router';
import { clientOnly } from '@solidjs/web';
import { ArchiveService } from '@/lib/services/archive-service';
import { parseSourceId } from '@/lib/utils/source-id-utils';
import { FavoriteService } from '@/lib/services/favorite-service';
import { RecommendationService } from '@/lib/services/recommendation-service';
import { TagService } from '@/lib/services/tag-service';
import { Button } from '@/components/ui/button';
import { Badge } from '@/components/ui/badge';
import { Progress } from '@/components/ui/progress';
import { useLanguage } from '@/contexts/LanguageContext';
import { useAuth } from '@/contexts/AuthContext';
import { useToast } from '@/hooks/use-toast';
import { useConfirmContext } from '@/contexts/ConfirmProvider';
import { logger } from '@/lib/utils/logger';
import { useMounted } from '@/hooks/common-hooks';
import { getArchiveAssetId } from '@/lib/utils/archive-assets';
import { extractApiError } from '@/lib/utils/api-utils';
import { formatDate } from '@/lib/utils/utils';
import { loadChunkWithRecovery } from '@/lib/utils/chunk-load-recovery';

import { getTvMetaSummary, isTvArchiveMetadata } from '@/lib/utils/tv-media';
import { useArchiveMetadata } from './hooks/useArchiveMetadata';
import { useArchivePreview } from './hooks/useArchivePreview';
import { buildExactTagSearchQuery } from '@/lib/utils/tag-utils';
import { ArchiveMobileActions } from './components/ArchiveMobileActions';
import { useArchiveTankoubons } from './hooks/useArchiveTankoubons';
import { BaseMediaCardEditController } from '@/components/ui/base-media-card-edit-controller';
import { ArchiveSearchTagBadge } from '@/components/archive/ArchiveSearchTagBadge';
import { CategoryPickerDialog } from '@/components/source/CategoryPickerDialog';
import { SourceLibraryService } from '@/lib/services/source-library-service';
import { RecommendationCardRow } from '@/components/recommendations/RecommendationCardRow';
import { DetailHeroLayout } from '@/components/detail/DetailHeroLayout';
import { DetailContentGrid } from '@/components/detail/DetailContentGrid';
import { DetailSectionCard } from '@/components/detail/DetailSectionCard';
import { DetailActionPanel } from '@/components/detail/DetailActionPanel';
import { CollapsibleTagRow } from '@/components/detail/CollapsibleTagRow';
import { ArchiveBasicInfoCard } from './components/ArchiveBasicInfoCard';
import { ArchiveTagGroups } from './components/ArchiveTagGroups';
import type { Archive } from '@/types/archive';
import type { RecommendationItemType } from '@/types/recommendation';
import {
  BookOpen,
  Download,
  Edit,
  Heart,
  RotateCcw,
  CheckCircle,
  Trash2,
  FolderPlus,
} from '@lucide/solid';

const AddToTankoubonDialog = clientOnly(
  () => loadChunkWithRecovery(() => import('@/components/tankoubon/AddToTankoubonDialog')),
  { export: 'AddToTankoubonDialog', lazy: true }
);
const ArchivePreviewCard = clientOnly(
  () => loadChunkWithRecovery(() => import('./components/ArchivePreviewCard')),
  { export: 'ArchivePreviewCard', lazy: true }
);
const ArchiveCollectionsCard = clientOnly(
  () => loadChunkWithRecovery(() => import('./components/ArchiveCollectionsCard')),
  { export: 'ArchiveCollectionsCard', lazy: true }
);

export function ArchiveDetailContent() {
  const navigate = useNavigate();
  const location = useLocation();
  const searchParams = () => new URLSearchParams(location.search);
  const id = createMemo(() => searchParams().get('id') ?? null);
  const sourceParsed = createMemo(() => {
    const currentId = id();
    return currentId ? parseSourceId(currentId) : null;
  });
  const isSourceMode = () => sourceParsed() !== null;
  const sourceNamespace = () => sourceParsed()?.namespace ?? null;
  const remoteId = () => sourceParsed()?.remoteId ?? null;
  const languageCtx = useLanguage();
  const t = languageCtx.t;
  const auth = useAuth();
  const isAdmin = () => auth.user?.isAdmin === true;
  const { success, error: showError } = useToast();
  const { confirm } = useConfirmContext();
  const mounted = useMounted();

  const archiveMetadata = useArchiveMetadata({
    get id() {
      return id();
    },
    get language() {
      return languageCtx.language;
    },
    t,
  });

  const [previewVisible, setPreviewVisible] = createSignal(false);
  const [previewAnchorEl, setPreviewAnchorEl] = createSignal<HTMLDivElement | null>(null);
  createTrackedEffect(() => {
    const element = previewAnchorEl();
    if (!element) return;
    if (typeof IntersectionObserver === 'undefined') {
      setPreviewVisible(true);
      return;
    }
    const observer = new IntersectionObserver(
      (entries) => {
        if (entries.some((entry) => entry.isIntersecting)) {
          setPreviewVisible(true);
          observer.disconnect();
        }
      },
      { rootMargin: '320px 0px' }
    );
    observer.observe(element);
    return () => observer.disconnect();
  });
  const [relatedArchives, setRelatedArchives] = createSignal<Archive[]>([]);
  const [relatedLoading, setRelatedLoading] = createSignal(false);
  const [previewRefreshToken] = createSignal(0);
  const preview = useArchivePreview({
    get id() {
      return id();
    },
    get showPreview() {
      return previewVisible();
    },
    t,
    get refreshToken() {
      return previewRefreshToken();
    },
  });

  const pages = () => preview.displayPages;

  const archiveTankoubons = useArchiveTankoubons({
    get archiveId() {
      return isSourceMode() ? null : id();
    },
  });

  const metadataTags = createMemo(() => archiveMetadata.metadata?.tags);
  const metadataArcid = () => archiveMetadata.metadata?.arcid;

  const tags = createMemo(() => {
    const currentTags = metadataTags();
    return Array.isArray(currentTags)
      ? currentTags.map((tag) => String(tag || '').trim()).filter(Boolean)
      : [];
  });

  const progressPercent = createMemo(() => {
    const current = archiveMetadata.metadata;
    const pageCount = typeof current?.pagecount === 'number' ? current.pagecount : 0;
    const progress = typeof current?.progress === 'number' ? current.progress : 0;
    if (!pageCount || !progress) return 0;
    return Math.max(0, Math.min(100, Math.round((progress / pageCount) * 100)));
  });
  const isTvArchive = createMemo(() => isTvArchiveMetadata(archiveMetadata.metadata));
  const tvMetaSummary = createMemo(() => getTvMetaSummary(metadataTags()));

  // metadata.tags can be translated by backend (via ?lang=).
  // Build a reverse map so hover/click can still target the canonical tag stored in DB.
  const [tagTranslationMap, setTagTranslationMap] = createSignal<Record<string, string>>({});
  createTrackedEffect(() => {
    const currentId = id();
    const language = languageCtx.language;
    if (!currentId || isSourceMode()) {
      setTagTranslationMap({});
      return;
    }
    let cancelled = false;
    void TagService.getTranslations(language, currentId)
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
      const translatedValue = (translated || '').trim();
      if (!translatedValue) continue;
      const idx = canonical.indexOf(':');
      if (idx > 0) {
        const ns = canonical.slice(0, idx);
        rev[`${ns}:${translatedValue}`] = canonical;
      } else {
        rev[translatedValue] = canonical;
      }
    }
    return rev;
  });

  const toCanonicalTag = (displayFullTag: string) => {
    return tagReverseMap()[displayFullTag] || displayFullTag;
  };

  const handleTagClick = (fullTag: string) => {
    const canonical = toCanonicalTag(fullTag);
    const exactQuery = buildExactTagSearchQuery(canonical);
    if (!exactQuery) return;
    navigate(`/?q=${encodeURIComponent(exactQuery)}`);
  };

  const renderTagBadge = (displayFullTag: string) => (
    <ArchiveSearchTagBadge
      displayFullTag={displayFullTag}
      canonicalFullTag={toCanonicalTag(displayFullTag)}
      onClick={() => handleTagClick(displayFullTag)}
    />
  );

  const [favoriteLoading, setFavoriteLoading] = createSignal(false);
  const handleFavoriteClick = async () => {
    const currentId = id();
    if (!currentId || favoriteLoading()) return;

    const currentFavorite = archiveMetadata.isFavorite;
    setFavoriteLoading(true);
    try {
      const ok = await FavoriteService.setFavorite('archive', currentId, !currentFavorite);
      if (ok) archiveMetadata.setIsFavorite(!currentFavorite);
    } catch (err) {
      logger.operationFailed('toggle favorite', err);
    } finally {
      setFavoriteLoading(false);
    }
  };

  createTrackedEffect(() => {
    const arcid = metadataArcid();
    const language = languageCtx.language;
    if (!arcid || isSourceMode()) {
      setRelatedArchives([]);
      setRelatedLoading(false);
      return;
    }

    let cancelled = false;
    setRelatedLoading(true);

    void RecommendationService.getArchiveRelated(arcid, { count: 12, lang: language })
      .then((items) => {
        if (!cancelled) {
          setRelatedArchives(items);
        }
      })
      .catch((err) => {
        logger.apiError('fetch archive related recommendations', err);
        if (!cancelled) {
          setRelatedArchives([]);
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
    const arcid = metadataArcid();
    if (!arcid) return;

    try {
      await RecommendationService.recordInteraction({
        scene: 'archive_related',
        seed_entity_type: 'archive',
        seed_entity_id: arcid,
        item_type: itemType,
        item_id: itemId,
        interaction_type: interactionType,
      });
    } catch (err) {
      logger.apiError(`track archive related ${interactionType}`, err);
    }
  };

  const [editDialogOpen, setEditDialogOpen] = createSignal(false);

  const openEditDialog = () => {
    if (!auth.isAuthenticated) return;
    setEditDialogOpen(true);
  };

  const [isNewStatusLoading, setIsNewStatusLoading] = createSignal(false);
  const handleMarkAsRead = async () => {
    const current = archiveMetadata.metadata;
    if (!current) return;
    setIsNewStatusLoading(true);
    try {
      await ArchiveService.clearIsNew(current.arcid);
      await archiveMetadata.refetch();
    } catch (err) {
      logger.operationFailed('mark as read', err);
      showError(t('archive.markAsReadFailed'));
    } finally {
      setIsNewStatusLoading(false);
    }
  };

  const handleMarkAsNew = async () => {
    const current = archiveMetadata.metadata;
    if (!current) return;
    setIsNewStatusLoading(true);
    try {
      await ArchiveService.setIsNew(current.arcid);
      await archiveMetadata.refetch();
    } catch (err) {
      logger.operationFailed('mark as new', err);
      showError(t('archive.markAsNewFailed'));
    } finally {
      setIsNewStatusLoading(false);
    }
  };

  const [deleteLoading, setDeleteLoading] = createSignal(false);
  const handleDeleteArchive = async () => {
    const current = archiveMetadata.metadata;
    if (!current) return;
    if (!isAdmin()) {
      showError(t('archive.deleteAdminOnly'));
      return;
    }

    const confirmed = await confirm({
      title: t('archive.deleteConfirmTitle'),
      description: t('archive.deleteConfirmMessage', { title: current.title }),
      confirmText: t('common.delete'),
      cancelText: t('common.cancel'),
      variant: 'destructive',
    });

    if (!confirmed) return;

    setDeleteLoading(true);
    try {
      await ArchiveService.deleteArchive(current.arcid);
      success(t('archive.deleteSuccess'));
      navigate('/');
    } catch (err) {
      logger.operationFailed('delete archive', err);
      const errorMessage = extractApiError(err, t('archive.deleteFailed'));
      showError(`${t('archive.deleteFailed')}: ${errorMessage}`);
    } finally {
      setDeleteLoading(false);
    }
  };

  const md = () => archiveMetadata.metadata!;
  const initialTags = () => {
    const currentTags = md().tags;
    return Array.isArray(currentTags) ? currentTags.join(', ') : (currentTags || '');
  };
  const coverAssetId = () => getArchiveAssetId(md(), 'cover');
  const coverUrl = () => md().cover_url?.trim() || '';
  const coverImageUrl = () => (coverAssetId() ? `/api/assets/${coverAssetId()}` : coverUrl());
  const backdropAssetId = () => getArchiveAssetId(md(), 'backdrop');
  const backdropUrl = () => (backdropAssetId() ? `/api/assets/${backdropAssetId()}` : '');
  const clearlogoAssetId = () => getArchiveAssetId(md(), 'clearlogo');
  const clearlogoUrl = () => (clearlogoAssetId() ? `/api/assets/${clearlogoAssetId()}` : '');
  const readerHref = () => {
    const sourceNs = sourceNamespace();
    const remote = remoteId();
    return isSourceMode() && sourceNs && remote
      ? `/reader?id=${encodeURIComponent(`source:${sourceNs}:${remote}`)}`
      : `/reader?id=${encodeURIComponent(id() ?? md().arcid)}`;
  };

  const [libraryDialogOpen, setLibraryDialogOpen] = createSignal(false);
  const [libraryInitialCategoryId, setLibraryInitialCategoryId] = createSignal<number | undefined>(undefined);
  const [librarySaving, setLibrarySaving] = createSignal(false);

  const openSourceLibraryDialog = async () => {
    const current = archiveMetadata.metadata;
    if (!current) return;
    const existing = await SourceLibraryService.getBySourceId(current.arcid);
    setLibraryInitialCategoryId(existing?.category_id);
    setLibraryDialogOpen(true);
  };

  const handleConfirmAddToLibrary = async (categoryId: number) => {
    const current = archiveMetadata.metadata;
    const sourceNs = sourceNamespace();
    const remote = remoteId();
    if (!current || !sourceNs || !remote) return;
    setLibrarySaving(true);
    const cover = current.cover_url || (coverAssetId() ? `/api/assets/${coverAssetId()}` : '');
    const result = await SourceLibraryService.upsert({
      source_namespace: sourceNs,
      remote_id: remote,
      kind: 'archive',
      category_id: categoryId,
      title: current.title || remote,
      description: current.description || '',
      tags: Array.isArray(current.tags) ? current.tags : [],
      cover,
      page_count: current.pagecount || 0,
    });
    setLibrarySaving(false);
    if (result.success) {
      success('已添加到分类');
      setLibraryDialogOpen(false);
    } else {
      showError(result.error || '添加到分类失败');
    }
  };

  const badges = () => (
    <>
      <Badge class="bg-primary text-primary-foreground hover:bg-primary/90">
        <BookOpen class="w-3 h-3 mr-1" />
        {t('archive.archiveLabel')}
      </Badge>
      <Show when={isTvArchive() && tvMetaSummary().season}>
        <Badge variant="secondary">S{tvMetaSummary().season!.padStart(2, '0')}</Badge>
      </Show>
      <Show when={isTvArchive() && tvMetaSummary().status}>
        <Badge variant="outline" class="capitalize">
          {tvMetaSummary().status}
        </Badge>
      </Show>
      <Show when={isTvArchive() && tvMetaSummary().year}>
        <Badge variant="outline">{tvMetaSummary().year}</Badge>
      </Show>
    </>
  );

  const metaRow = () => (
    <div class="flex flex-wrap items-center gap-x-3 gap-y-1 text-xs text-muted-foreground">
      <span class="tabular-nums">
        {isTvArchive() ? t('archive.episodeCount') : t('archive.pageCount')} {md().pagecount}
      </span>
      <span class="text-muted-foreground/60">•</span>
      <span class="tabular-nums truncate" title={md().release_at}>
        {t('archive.releaseAt')} {md().release_at ? formatDate(md().release_at!) : t('archive.unknown')}
      </span>
      <span class="text-muted-foreground/60">•</span>
      <span class="tabular-nums truncate" title={md().updated_at}>
        {t('archive.updatedAt')} {md().updated_at ? formatDate(md().updated_at!) : t('archive.unknown')}
      </span>
      <span class="text-muted-foreground/60">•</span>
      <span class="tabular-nums">{t('archive.progress')} {progressPercent()}%</span>
      <Show when={progressPercent() > 0}>
        <div class="w-full">
          <Progress class="mt-2 h-1.5" value={progressPercent()} />
        </div>
      </Show>
    </div>
  );

  const iconActions = () => [
    !isSourceMode()
      ? {
          id: 'add-to-tankoubon',
          icon: <FolderPlus class="w-4 h-4" />,
          title: t('tankoubon.addToCollection'),
          dialog: (
            <AddToTankoubonDialog
              archiveId={md().arcid}
              trigger={
                <Button
                  type="button"
                  variant="outline"
                  size="icon"
                  class="h-10 w-full rounded-xl"
                  title={t('tankoubon.addToCollection')}
                >
                  <FolderPlus class="w-4 h-4" />
                </Button>
              }
            />
          ),
        }
      : null,
    isSourceMode()
      ? {
          id: 'add-to-category',
          icon: <FolderPlus class="w-4 h-4" />,
          title: t('archive.addToCategory'),
          onClick: () => {
            void openSourceLibraryDialog();
          },
          disabled: !auth.isAuthenticated,
        }
      : null,
    {
      id: 'favorite',
      icon: <Heart class={`w-4 h-4 ${archiveMetadata.isFavorite ? 'fill-current' : ''}`} />,
      title: archiveMetadata.isFavorite ? t('common.unfavorite') : t('common.favorite'),
      onClick: handleFavoriteClick,
      disabled: !auth.isAuthenticated || favoriteLoading() || isSourceMode(),
      class: archiveMetadata.isFavorite ? 'text-red-500 border-red-500' : '',
    },
    !isSourceMode()
      ? {
          id: 'download',
          icon: <Download class="w-4 h-4" />,
          title: t('archive.download'),
          onClick: () => {
            void ArchiveService.downloadArchive(md().arcid);
          },
        }
      : null,
    !isSourceMode()
      ? {
          id: 'read-status',
          icon: md().isnew ? (
            <CheckCircle class="w-4 h-4" />
          ) : (
            <RotateCcw class="w-4 h-4" />
          ),
          title: md().isnew ? t('archive.markAsRead') : t('archive.markAsNew'),
          onClick: md().isnew ? handleMarkAsRead : handleMarkAsNew,
          disabled: !auth.isAuthenticated || isNewStatusLoading(),
        }
      : null,
    !isSourceMode()
      ? {
          id: 'edit',
          icon: <Edit class="w-4 h-4" />,
          title: t('common.edit'),
          onClick: openEditDialog,
          disabled: !auth.isAuthenticated,
        }
      : null,
    !isSourceMode() && isAdmin()
      ? {
          id: 'delete',
          icon: <Trash2 class="w-4 h-4" />,
          title: t('common.delete'),
          onClick: handleDeleteArchive,
          disabled: deleteLoading(),
          destructive: true,
        }
      : null,
  ].filter(Boolean) as {
    id: string;
    icon: JSX.Element;
    title: string;
    dialog?: JSX.Element;
    onClick?: () => void;
    disabled?: boolean;
    destructive?: boolean;
    class?: string;
  }[];

  return (
    <Show
      when={mounted && !archiveMetadata.loading}
      fallback={
        <div class="min-h-dvh">
          <div class="mx-auto w-full max-w-[1400px] px-4 py-8">
            <div class="text-center py-12">
              <p class="text-muted-foreground">{t('common.loading')}</p>
            </div>
          </div>
        </div>
      }
    >
      <Show
        when={archiveMetadata.metadata && !archiveMetadata.error}
        fallback={
          <div class="min-h-dvh">
            <div class="mx-auto w-full max-w-[1400px] px-4 py-8">
              <div class="text-center py-12">
                <p class="text-red-500 mb-4">{archiveMetadata.error || t('archive.notFound')}</p>
                <a href="/">
                  <Button variant="outline">{t('archive.backToHome')}</Button>
                </a>
              </div>
            </div>
          </div>
        }
      >
        <div class="relative min-h-dvh bg-background overflow-hidden pb-[calc(env(safe-area-inset-bottom)+4rem)] lg:pb-0">
          {/* Top-only backdrop, fading into the page background (mirrors the prototype).
              Falls back to the cover image when no backdrop is available. */}
          <Show when={backdropUrl() || coverImageUrl()}>
            <div class="detail-backdrop" aria-hidden="true">
              <img
                src={backdropUrl() || coverImageUrl()}
                alt=""
                class="absolute inset-0 h-full w-full object-cover saturate-110"
                style={{ filter: 'blur(1px)' }}
              />
              <div class="detail-backdrop-overlay" />
            </div>
          </Show>

          <main class="relative z-10 mx-auto w-full max-w-[1400px] px-4 pt-6 pb-2 sm:pb-6">
            <div class="space-y-8">
              <DetailHeroLayout
                cover={
                  coverImageUrl() ? (
                    <img
                      src={coverImageUrl()}
                      alt={md().title || ''}
                      class="absolute inset-0 h-full w-full object-cover"
                    />
                  ) : (
                    <div class="absolute inset-0 flex items-center justify-center text-xs text-muted-foreground">
                      {t('archive.noCover')}
                    </div>
                  )
                }
                badges={badges()}
                title={md().title}
                meta={metaRow()}
                description={md().description || undefined}
                tags={tags().length > 0 ? <CollapsibleTagRow items={tags().map(renderTagBadge)} /> : undefined}
                clearlogoUrl={clearlogoUrl() || undefined}
                clearlogoAlt={md().title || ''}
                actions={
                  <DetailActionPanel
                    primary={{
                      label: t('archive.startReading'),
                      icon: <BookOpen class="w-4 h-4" />,
                      href: readerHref(),
                    }}
                    actions={iconActions()}
                  />
                }
              />

              <Show when={editDialogOpen() && md()}>
                <BaseMediaCardEditController
                  id={md().arcid}
                  type="archive"
                  initialTitle={md().title || ''}
                  initialSummary={md().description || ''}
                  initialTags={initialTags()}
                  thumbnailAssetId={md().assets?.cover}
                  onOpenChange={setEditDialogOpen}
                  onSaved={() => {
                    setEditDialogOpen(false);
                    void archiveMetadata.refetch();
                  }}
                />
              </Show>

              <DetailContentGrid
                main={
                  <>
                    <div ref={(el: HTMLDivElement) => setPreviewAnchorEl(el)}>
                      <ArchivePreviewCard
                        metadata={md()}
                        t={t}
                        previewLoading={preview.previewLoading}
                        previewError={preview.previewError}
                        pages={pages()}
                      />
                    </div>

                    <Show when={archiveTankoubons.loading || archiveTankoubons.tankoubons.length > 0}>
                      <ArchiveCollectionsCard
                        t={t}
                        currentArchiveId={md().arcid}
                        tankoubons={archiveTankoubons.tankoubons}
                        previewArchivesByTankoubonId={archiveTankoubons.tankoubonPreviewArchives}
                        loading={archiveTankoubons.loading}
                      />
                    </Show>

                    <Show when={relatedLoading() || relatedArchives().length > 0}>
                      <section class="rounded-2xl border-none bg-transparent p-0 shadow-none dark:bg-transparent min-w-0">
                        <div class="mb-4">
                          <h2 class="text-lg font-semibold">{t('archive.relatedTitle')}</h2>
                          <p class="text-sm text-muted-foreground">{t('archive.relatedDescription')}</p>
                        </div>

                        <Show
                          when={!relatedLoading()}
                          fallback={
                            <div class="flex min-h-32 items-center justify-center">
                              <p class="text-sm text-muted-foreground">{t('common.loading')}</p>
                            </div>
                          }
                        >
                          <Show
                            when={relatedArchives().length > 0}
                            fallback={<p class="text-sm text-muted-foreground">{t('archive.noRelated')}</p>}
                          >
                            <RecommendationCardRow
                              items={relatedArchives()}
                              scene="archive_related"
                              seedEntityType="archive"
                              seedEntityId={md().arcid}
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
                          </Show>
                        </Show>
                      </section>
                    </Show>
                  </>
                }
                side={
                  <>
                    <Show when={tags().length > 0}>
                      <DetailSectionCard title={t('archive.tagsAndMetadata') || '标签与元数据'} variant="glass">
                        <ArchiveTagGroups tags={tags()} renderTag={renderTagBadge} />
                      </DetailSectionCard>
                    </Show>
                    <ArchiveBasicInfoCard metadata={md()} t={t} />
                  </>
                }
              />
            </div>
          </main>

          <ArchiveMobileActions
            metadata={md()}
            t={t}
            isEditing={false}
            isAuthenticated={auth.isAuthenticated}
            isAdmin={isAdmin()}
            isFavorite={archiveMetadata.isFavorite}
            favoriteLoading={favoriteLoading()}
            isNewStatusLoading={isNewStatusLoading()}
            deleteLoading={deleteLoading()}
            isSourceMode={isSourceMode()}
            sourceNamespace={sourceNamespace()}
            remoteId={remoteId()}
            onAddToCategory={isSourceMode() ? () => { void openSourceLibraryDialog(); } : undefined}
            onFavoriteClick={handleFavoriteClick}
            onMarkAsRead={handleMarkAsRead}
            onMarkAsNew={handleMarkAsNew}
            onStartEdit={openEditDialog}
            onDeleteArchive={handleDeleteArchive}
          />

          <CategoryPickerDialog
            open={libraryDialogOpen()}
            onOpenChange={setLibraryDialogOpen}
            title={t('archive.addToCategory')}
            description={t('archive.addToCategoryDescription', { title: md().title || '' })}
            confirmLabel={t('archive.addToCategoryConfirm')}
            initialCategoryId={libraryInitialCategoryId()}
            loading={librarySaving()}
            onConfirm={handleConfirmAddToLibrary}
          />
        </div>
      </Show>
    </Show>
  );
}
