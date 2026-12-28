import React, {useCallback, useEffect, useMemo, useRef, useState} from 'react';
import {
  ActivityIndicator,
  Alert,
  RefreshControl,
  ScrollView,
  StyleSheet,
  Text,
  TextInput,
  TouchableOpacity,
  View,
} from 'react-native';
import FastImage, {type Source as FastImageSource} from '@d11/react-native-fast-image';
import type {NativeStackScreenProps} from '@react-navigation/native-stack';
import {ArrowLeft, LayoutGrid, List, Search} from 'lucide-react-native';
import {useSafeAreaInsets} from 'react-native-safe-area-context';

import {
  archiveCoverAsset,
  deleteTankoubon,
  fetchTankoubonMetadata,
  fetchTankoubonRelated,
  readAssetId,
  searchArchives,
  setTankoubonFavorite,
} from '../api/lanlu';
import {
  buildAuthorizedAssetImageSource,
  buildAuthorizedImageSource,
  extractApiError,
  isNetworkError,
} from '../api/client';
import {parseSourceId} from '../api/source';
import {ArchiveCard} from '../components/ArchiveCard';
import {ScreenState} from '../components/ScreenState';
import {useI18n} from '../i18n';
import {getStoredStringSync, setStoredStringSync} from '../storage/mmkv';
import {useTheme} from '../theme/ThemeContext';
import {perfMark, perfNow} from '../perf/perf';
import {useScrollPerf} from '../perf/useScrollPerf';
import {useAuth} from '../auth/AuthContext';
import {useOfflineTankoubonStore} from '../stores/offlineTankoubonStore';
import {spacing} from '../theme/colors';
import type {Archive, Tankoubon, TankoubonMetadata} from '../types/api';
import type {RootStackParamList} from '../navigation/types';
import {TankoubonDetailHero} from './tankoubon-detail/TankoubonDetailHero';
import {TankoubonDetailActions} from './tankoubon-detail/TankoubonDetailActions';
import {AddArchiveDialog} from './tankoubon-detail/AddArchiveDialog';
import {TankoubonRelated} from './tankoubon-detail/TankoubonRelated';
import {ArchiveDescription} from './archive-detail/ArchiveDescription';
import {ArchiveTags} from './archive-detail/ArchiveTags';
import {TankoubonEditDialog} from './tankoubon-detail/TankoubonEditDialog';

const MEMBER_PAGE_SIZE = 200;

type ViewMode = 'grid' | 'list';
const TANKOUHON_VIEW_MODE_KEY = 'tankoubon_view_mode';

function loadViewMode(): ViewMode {
  const stored = getStoredStringSync(TANKOUHON_VIEW_MODE_KEY);
  return stored === 'grid' || stored === 'list' ? stored : 'list';
}

type Props = NativeStackScreenProps<RootStackParamList, 'TankoubonDetail'>;

export function TankoubonDetailScreen({route, navigation}: Props) {
  const {language, t} = useI18n();
  const {colors} = useTheme();
  const insets = useSafeAreaInsets();
  const {activeServer, isOffline} = useAuth();
  const serverId = activeServer?.id || '';
  const cacheTankoubon = useOfflineTankoubonStore(s => s.cacheTankoubon);
  const getCachedTankoubon = useOfflineTankoubonStore(s => s.getCachedTankoubon);
  const {tankoubonId, tankoubon} = route.params;
  const sourceParsed = useMemo(() => parseSourceId(tankoubonId), [tankoubonId]);
  const isSourceMode = sourceParsed !== null;

  const [metadata, setMetadata] = useState<TankoubonMetadata | null>(null);
  const [cover, setCover] = useState<FastImageSource | null>(null);
  const [backdrop, setBackdrop] = useState<FastImageSource | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');
  const [favorite, setFavorite] = useState(Boolean(tankoubon?.isfavorite));

  // Archive list
  const [archives, setArchives] = useState<Archive[]>([]);
  const [archivesLoading, setArchivesLoading] = useState(false);
  const [archivesLoadingMore, setArchivesLoadingMore] = useState(false);
  const [preparingReader, setPreparingReader] = useState(false);
  const [archivesPage, setArchivesPage] = useState(0);
  const [archivesTotal, setArchivesTotal] = useState(0);
  const [archiveFilter, setArchiveFilter] = useState('');
  const [visibleCount, setVisibleCount] = useState(60);
  const allArchiveIdsRef = useRef<string[] | null>(null);
  const scrollPerf = useScrollPerf('tankoubon.members');

  // View mode
  const [viewMode, setViewMode] = useState<ViewMode>(loadViewMode);

  const [addDialogOpen, setAddDialogOpen] = useState(false);
  const [editDialogOpen, setEditDialogOpen] = useState(false);

  // Related
  const [related, setRelated] = useState<Tankoubon[]>([]);
  const [relatedLoading, setRelatedLoading] = useState(false);
  const [refreshing, setRefreshing] = useState(false);

  const loadMetadata = useCallback(async (showLoading = true) => {
    if (showLoading) setLoading(true);
    setError('');

    if (isOffline && serverId) {
      const cached = getCachedTankoubon(serverId, tankoubonId);
      if (cached && cached.metadata.tankoubon_id) {
        setMetadata(cached.metadata);
        setFavorite(Boolean(cached.metadata.isfavorite));
        const coverAsset = archiveCoverAsset(cached.metadata) || archiveCoverAsset(tankoubon);
        const cachedCoverUrl = cached.metadata.cover_url || tankoubon?.cover_url;
        if (coverAsset) {
          buildAuthorizedAssetImageSource(coverAsset, {priority: FastImage.priority.high})
            .then(src => { if (src) setCover(src); });
        } else if (cachedCoverUrl) {
          buildAuthorizedImageSource(cachedCoverUrl)
            .then(src => { if (src) setCover(src); });
        }
        buildAuthorizedAssetImageSource(cached.metadata.assets?.backdrop, {priority: FastImage.priority.low})
          .then(src => { if (src) setBackdrop(src); });
        if (showLoading) setLoading(false);
        return;
      }
    }

    try {
      const result = await fetchTankoubonMetadata(tankoubonId, language);
      setMetadata(result);
      setFavorite(Boolean(result.isfavorite));
      if (serverId) {
        cacheTankoubon(serverId, tankoubonId, {metadata: result});
      }

      const coverAsset = archiveCoverAsset(result) || archiveCoverAsset(tankoubon);
      const coverUrl = result.cover_url || tankoubon?.cover_url;
      if (coverAsset) {
        setCover(
          await buildAuthorizedAssetImageSource(coverAsset, {
            priority: FastImage.priority.high,
          }),
        );
      } else if (coverUrl) {
        setCover(await buildAuthorizedImageSource(coverUrl));
      } else {
        setCover(null);
      }

      setBackdrop(
        await buildAuthorizedAssetImageSource(result.assets?.backdrop, {
          priority: FastImage.priority.low,
        }),
      );
    } catch (err) {
      if (serverId && isNetworkError(err)) {
        const cached = getCachedTankoubon(serverId, tankoubonId);
        if (cached && cached.metadata.tankoubon_id) {
          setMetadata(cached.metadata);
          setFavorite(Boolean(cached.metadata.isfavorite));
          setError('');
        } else {
          setError(extractApiError(err));
        }
      } else {
        setError(extractApiError(err));
      }
    } finally {
      if (showLoading) setLoading(false);
    }
  }, [language, tankoubon, tankoubonId, isOffline, serverId, cacheTankoubon, getCachedTankoubon]);

  const loadArchives = useCallback(
    async (page = 1, mode: 'replace' | 'append' = 'replace') => {
      if (!tankoubonId) return;
      if (isSourceMode) {
        setArchivesLoading(false);
        return;
      }
      if (mode === 'replace') setArchivesLoading(true);
      else setArchivesLoadingMore(true);

      if (mode === 'replace' && serverId) {
        const cached = getCachedTankoubon(serverId, tankoubonId);
        if (cached?.archives.length) {
          setArchives(cached.archives.slice(0, MEMBER_PAGE_SIZE));
          setArchivesPage(1);
          setArchivesTotal(cached.archives.length);
          allArchiveIdsRef.current = null;
          if (isOffline) {
            setArchivesLoading(false);
            return;
          }
        }
      }

      try {
        const result = await searchArchives({
          tankoubon_id: tankoubonId,
          sortby: 'tank_order',
          order: 'asc',
          page,
          pageSize: MEMBER_PAGE_SIZE,
          lang: language,
        });
        const items = result.data
          .filter((item): item is Archive => 'arcid' in item)
          .map(item => item as Archive);
        if (mode === 'append') {
          setArchives(current => {
            const seen = new Set(current.map(item => item.arcid));
            return [...current, ...items.filter(item => !seen.has(item.arcid))];
          });
        } else {
          setArchives(items);
          allArchiveIdsRef.current = null;
        }
        setArchivesPage(page);
        setArchivesTotal(result.recordsFiltered || result.recordsTotal || items.length);
        perfMark('tankoubon.members.ready', {
          page,
          mode,
          items: items.length,
          ms: perfNow(),
        });
        if (serverId && page === 1 && mode === 'replace' && items.length <= 1000) {
          cacheTankoubon(serverId, tankoubonId, {archives: items});
        }
      } catch (err) {
        if (mode === 'replace' && serverId && isNetworkError(err)) {
          const cached = getCachedTankoubon(serverId, tankoubonId);
          if (cached?.archives.length) {
            setArchives(cached.archives.slice(0, MEMBER_PAGE_SIZE));
            setArchivesPage(1);
            setArchivesTotal(cached.archives.length);
            allArchiveIdsRef.current = null;
          }
        } else if (mode === 'replace') {
          setArchives([]);
        }
      } finally {
        setArchivesLoading(false);
        setArchivesLoadingMore(false);
      }
    },
    [language, tankoubonId, isOffline, serverId, cacheTankoubon, getCachedTankoubon, isSourceMode],
  );

  const ensureAllArchiveIds = useCallback(async () => {
    if (allArchiveIdsRef.current) {
      return allArchiveIdsRef.current;
    }
    const loadedIds = archives.map(item => item.arcid);
    if (isSourceMode) {
      allArchiveIdsRef.current = loadedIds;
      return loadedIds;
    }
    const total = archivesTotal || loadedIds.length;
    if (!tankoubonId || loadedIds.length >= total) {
      allArchiveIdsRef.current = loadedIds;
      return loadedIds;
    }

    // Only collection reader/detail navigation needs the full ordered list.
    // Fetch it on demand instead of blocking the initial member grid.
    const result = await searchArchives({
      tankoubon_id: tankoubonId,
      sortby: 'tank_order',
      order: 'asc',
      page: 1,
      pageSize: Math.max(1000, total),
      lang: language,
    });
    const ids = result.data
      .filter((item): item is Archive => 'arcid' in item)
      .map(item => item.arcid);
    allArchiveIdsRef.current = ids.length ? ids : loadedIds;
    return allArchiveIdsRef.current;
  }, [archives, archivesTotal, language, tankoubonId, isSourceMode]);

  const loadRelated = useCallback(async () => {
    if (!tankoubonId) return;
    setRelatedLoading(true);

    if (isOffline && serverId) {
      const cached = getCachedTankoubon(serverId, tankoubonId);
      if (cached?.related.length) {
        setRelated(cached.related);
        setRelatedLoading(false);
        return;
      }
    }

    try {
      const items = await fetchTankoubonRelated(tankoubonId, 8);
      setRelated(items);
      if (serverId) {
        cacheTankoubon(serverId, tankoubonId, {related: items});
      }
    } catch (err) {
      if (serverId && isNetworkError(err)) {
        const cached = getCachedTankoubon(serverId, tankoubonId);
        if (cached?.related.length) {
          setRelated(cached.related);
        } else {
          setRelated([]);
        }
      } else {
        setRelated([]);
      }
    } finally {
      setRelatedLoading(false);
    }
  }, [tankoubonId, isOffline, serverId, cacheTankoubon, getCachedTankoubon]);

  useEffect(() => {
    loadMetadata().catch(err => console.warn('Failed to load tankoubon:', err));
  }, [loadMetadata]);

  useEffect(() => {
    loadArchives().catch(err => console.warn('Failed to load archives:', err));
  }, [loadArchives]);

  useEffect(() => {
    if (!isSourceMode || !sourceParsed) return;
    const rawChildren = (metadata as {children?: unknown} | null)?.children;
    const children = Array.isArray(rawChildren) ? rawChildren : [];
    const mapped: Archive[] = [];
    for (const raw of children) {
      if (typeof raw === 'string') {
        const arcid = raw.startsWith('source:') ? raw : `source:${sourceParsed.namespace}:${raw}`;
        mapped.push({
          arcid,
          title: raw,
          filename: '',
          description: '',
          tags: '',
          pagecount: 0,
          progress: 0,
          isnew: false,
          archivetype: 'image',
          lastreadtime: 0,
          size: 0,
          assets: {},
        });
        continue;
      }
      if (!raw || typeof raw !== 'object') continue;
      const child = raw as Record<string, unknown>;
      const rawId = String(child.remote_id ?? child.entity_id ?? child.arcid ?? '').trim();
      if (!rawId) continue;
      const arcid = rawId.startsWith('source:')
        ? rawId
        : `source:${sourceParsed.namespace}:${rawId}`;
      const rawTags = child.tags;
      const tags = Array.isArray(rawTags)
        ? rawTags.map(tag => String(tag ?? '').trim()).filter(Boolean).join(', ')
        : typeof rawTags === 'string'
          ? rawTags
          : '';
      mapped.push({
        arcid,
        title: String(child.title ?? rawId),
        filename: '',
        description: String(child.description ?? child.subtitle ?? ''),
        tags,
        pagecount: Number(child.page_count ?? child.pagecount ?? 0) || 0,
        progress: 0,
        isnew: Boolean(child.isnew),
        archivetype: 'image',
        lastreadtime: 0,
        size: 0,
        assets: child.assets as Archive['assets'],
        cover_url: String(child.cover_url ?? child.cover ?? '') || undefined,
      });
    }
    setArchives(mapped);
    setArchivesTotal(mapped.length);
    allArchiveIdsRef.current = mapped.map(item => item.arcid);
  }, [isSourceMode, metadata, sourceParsed]);

  useEffect(() => {
    setVisibleCount(60);
  }, [archiveFilter, tankoubonId, viewMode]);

  useEffect(() => {
    loadRelated().catch(err => console.warn('Failed to load related:', err));
  }, [loadRelated]);

  const refresh = useCallback(() => {
    setRefreshing(true);
    Promise.all([loadMetadata(false), loadArchives(), loadRelated()])
      .catch(err => console.warn('Failed to refresh tankoubon:', err))
      .finally(() => setRefreshing(false));
  }, [loadArchives, loadMetadata, loadRelated]);

  const merged = useMemo<TankoubonMetadata>(
    () => ({
      tankoubon_id: tankoubonId,
      title: tankoubon?.title,
      description: tankoubon?.description,
      assets: tankoubon?.assets,
      children: tankoubon?.children,
      pagecount: tankoubon?.pagecount,
      progress: tankoubon?.progress,
      isfavorite: tankoubon?.isfavorite,
      cover_url: tankoubon?.cover_url,
      ...metadata,
    }),
    [metadata, tankoubon, tankoubonId],
  );
  const handleStartReading = useCallback(async () => {
    const first = archives[0];
    if (!first || preparingReader) return;
    setPreparingReader(true);
    let children = archives.map(item => item.arcid);
    try {
      children = await ensureAllArchiveIds();
    } catch {
      // Fall back to the already loaded members.
    } finally {
      setPreparingReader(false);
    }
    const archiveId = children[0] || first.arcid;
    navigation.push('Reader', {
      archiveId,
      tankoubonId,
      children,
      childIndex: 0,
    });
  }, [archives, ensureAllArchiveIds, navigation, preparingReader, tankoubonId]);

  const handleFavoriteToggle = useCallback(async () => {
    const next = !favorite;
    setFavorite(next);
    try {
      await setTankoubonFavorite(tankoubonId, next);
    } catch {
      setFavorite(!next);
    }
  }, [favorite, tankoubonId]);

  const handleDelete = useCallback(() => {
    Alert.alert(
      t('tankoubon.deleteConfirmTitle'),
      t('tankoubon.deleteConfirmMessage'),
      [
        {text: t('common.cancel'), style: 'cancel'},
        {
          text: t('common.delete'),
          style: 'destructive',
          onPress: async () => {
            try {
              await deleteTankoubon(tankoubonId);
              navigation.goBack();
            } catch (err) {
              setError(extractApiError(err));
            }
          },
        },
      ],
    );
  }, [tankoubonId, navigation, t]);

  const handleTagPress = useCallback(
    (tag: string) => {
      (navigation as any).navigate('Main', {
        screen: 'Home',
        params: {q: tag},
      });
    },
    [navigation],
  );

  const handleArchivePress = useCallback(
    (item: Archive) => {
      // Open immediately; use the already loaded adjacent members. The full
      // ordered list is only fetched when starting the whole collection.
      const children = archives.map(entry => entry.arcid);
      navigation.push('ArchiveDetail', {
        archiveId: item.arcid,
        archive: item,
        tankoubonId,
        children,
        childIndex: Math.max(0, children.indexOf(item.arcid)),
      });
    },
    [archives, navigation, tankoubonId],
  );

  const filteredArchives = useMemo(() => {
    const q = archiveFilter.trim().toLowerCase();
    if (!q) return archives;
    return archives.filter(
      a =>
        String(a.title || '').toLowerCase().includes(q) ||
        String(a.filename || '').toLowerCase().includes(q),
    );
  }, [archives, archiveFilter]);
  const visibleArchives = useMemo(
    () => filteredArchives.slice(0, visibleCount),
    [filteredArchives, visibleCount],
  );

  const hasServerMore = archivesTotal > archives.length;
  const handleLoadMoreMembers = useCallback(() => {
    if (visibleCount < filteredArchives.length) {
      setVisibleCount(count => count + 60);
      return;
    }
    if (hasServerMore && !archivesLoadingMore) {
      loadArchives(archivesPage + 1, 'append')
        .then(() => setVisibleCount(count => count + 60))
        .catch(() => undefined);
    }
  }, [
    archivesLoadingMore,
    archivesPage,
    filteredArchives.length,
    hasServerMore,
    loadArchives,
    visibleCount,
  ]);
  const tags = useMemo(() => {
    return Array.isArray(merged.tags)
      ? merged.tags.map(tag => String(tag || '').trim()).filter(Boolean)
      : [];
  }, [merged.tags]);

  const existingArcids = useMemo(
    () => new Set(archives.map(a => a.arcid)),
    [archives],
  );

  const styles = useMemo(
    () =>
      StyleSheet.create({
        screen: {
          backgroundColor: colors.background,
          flex: 1,
        },
        content: {
          padding: 16,
          paddingBottom: 40,
        },
        backButton: {
          alignItems: 'center',
          backgroundColor: colors.surface,
          borderColor: colors.border,
          borderRadius: 20,
          borderWidth: StyleSheet.hairlineWidth,
          height: 40,
          justifyContent: 'center',
          marginBottom: 14,
          width: 40,
        },
        error: {
          color: colors.danger,
          marginTop: 14,
        },
        archiveSection: {
          marginTop: 24,
        },
        archiveSectionHeader: {
          alignItems: 'center',
          flexDirection: 'row',
          justifyContent: 'space-between',
          marginBottom: 10,
        },
        archiveSectionTitleRow: {
          alignItems: 'center',
          flexDirection: 'row',
          gap: 8,
        },
        archiveSectionTitle: {
          color: colors.text,
          fontSize: 16,
          fontWeight: '800',
        },
        archiveCount: {
          backgroundColor: colors.surfaceMuted,
          borderRadius: 10,
          paddingHorizontal: 8,
          paddingVertical: 2,
        },
        archiveCountText: {
          color: colors.textMuted,
          fontSize: 12,
          fontWeight: '600',
        },
        archiveControls: {
          flexDirection: 'row',
          gap: 8,
        },
        viewModeButton: {
          padding: 6,
        },
        filterRow: {
          alignItems: 'center',
          backgroundColor: colors.surface,
          borderColor: colors.border,
          borderRadius: 8,
          borderWidth: StyleSheet.hairlineWidth,
          flexDirection: 'row',
          minHeight: 42,
          marginBottom: 12,
          paddingHorizontal: 10,
        },
        filterIcon: {
          marginRight: 6,
        },
        filterInput: {
          color: colors.text,
          flex: 1,
          fontSize: 14,
          includeFontPadding: false,
          minHeight: 40,
          paddingVertical: 0,
          textAlignVertical: 'center',
        },
        loading: {
          paddingVertical: 24,
        },
        emptyState: {
          alignItems: 'center',
          paddingVertical: 24,
        },
        emptyText: {
          color: colors.textMuted,
          fontSize: 14,
          textAlign: 'center',
        },
        resetText: {
          color: colors.primary,
          fontSize: 14,
          fontWeight: '600',
          marginTop: 8,
        },
        loadMoreButton: {
          alignItems: 'center',
          paddingVertical: 16,
        },
        loadMoreText: {
          color: colors.primary,
          fontSize: 14,
          fontWeight: '600',
        },
        grid: {
          flexDirection: 'row',
          flexWrap: 'wrap',
          gap: spacing.md,
        },
        listContainer: {
          gap: 8,
        },
      }),
    [colors],
  );

  if (loading && !metadata && !tankoubon) {
    return <ScreenState loading title={t('tankoubon.loading')} />;
  }

  if (error && !metadata && !tankoubon) {
    return (
      <ScreenState
        title={t('tankoubon.loadFailed')}
        message={error}
        actionLabel={t('common.retry')}
        onAction={() => {
          loadMetadata().catch(err => console.warn('Failed to load:', err));
        }}
      />
    );
  }

  return (
    <View style={styles.screen}>
      <ScrollView
        {...scrollPerf}
        contentContainerStyle={[styles.content, {paddingTop: 12 + (isOffline ? 0 : insets.top)}]}
        showsVerticalScrollIndicator={false}
        refreshControl={
          <RefreshControl
            refreshing={refreshing}
            onRefresh={refresh}
            tintColor={colors.primary}
            colors={[colors.primary]}
          />
        }>
        <TouchableOpacity
          accessibilityRole="button"
          onPress={() => navigation.goBack()}
          style={styles.backButton}>
          <ArrowLeft color={colors.text} size={22} />
        </TouchableOpacity>

        <TankoubonDetailHero tankoubon={merged} cover={cover} backdrop={backdrop} t={t} />

        {error ? <Text style={styles.error}>{error}</Text> : null}

        <TankoubonDetailActions
          progress={merged.progress}
          favorite={favorite}
          favoriteLoading={isSourceMode}
          onStartReading={handleStartReading}
          startReadingLoading={preparingReader}
          onToggleFavorite={handleFavoriteToggle}
          onEdit={isSourceMode ? undefined : () => setEditDialogOpen(true)}
          onDelete={isSourceMode ? undefined : handleDelete}
          onAddArchive={isSourceMode ? undefined : () => setAddDialogOpen(true)}
          t={t}
        />

        <ArchiveDescription description={merged.description} t={t} />
        <ArchiveTags tags={tags} onTagPress={handleTagPress} t={t} />

        {/* Archive list section */}
        <View style={styles.archiveSection}>
          <View style={styles.archiveSectionHeader}>
            <View style={styles.archiveSectionTitleRow}>
              <Text style={styles.archiveSectionTitle}>
                {t('tankoubon.archivesTitle')}
              </Text>
              <View style={styles.archiveCount}>
                <Text style={styles.archiveCountText}>
                  {archiveFilter.trim()
                    ? `${filteredArchives.length}/${archives.length}`
                    : String(archivesTotal || archives.length)}
                </Text>
              </View>
            </View>

            <View style={styles.archiveControls}>
              <TouchableOpacity
                accessibilityRole="button"
                accessibilityLabel={viewMode === 'grid' ? t('home.list') : t('home.grid')}
                style={styles.viewModeButton}
                onPress={() => {
                  const next = viewMode === 'grid' ? 'list' : 'grid';
                  setViewMode(next);
                  setStoredStringSync(TANKOUHON_VIEW_MODE_KEY, next);
                }}>
                {viewMode === 'grid' ? (
                  <List color={colors.textMuted} size={18} />
                ) : (
                  <LayoutGrid color={colors.textMuted} size={18} />
                )}
              </TouchableOpacity>
            </View>
          </View>

          <View style={styles.filterRow}>
            <Search color={colors.textMuted} size={16} style={styles.filterIcon} />
            <TextInput
              style={styles.filterInput}
              value={archiveFilter}
              onChangeText={setArchiveFilter}
              placeholder={t('tankoubon.filterPlaceholder')}
              placeholderTextColor={colors.textMuted}
            />
          </View>

          {archivesLoading ? (
            <ActivityIndicator color={colors.primary} style={styles.loading} />
          ) : archives.length === 0 ? (
            <View style={styles.emptyState}>
              <Text style={styles.emptyText}>{t('tankoubon.noArchives')}</Text>
            </View>
          ) : filteredArchives.length === 0 ? (
            <View style={styles.emptyState}>
              <Text style={styles.emptyText}>{t('tankoubon.noMatchingArchives')}</Text>
              <TouchableOpacity onPress={() => setArchiveFilter('')}>
                <Text style={styles.resetText}>{t('common.reset')}</Text>
              </TouchableOpacity>
            </View>
          ) : viewMode === 'grid' ? (
            <View style={styles.grid}>
              {visibleArchives.map(item => (
                <ArchiveCard
                  key={`${item.arcid}-${viewMode}`}
                  archive={item}
                  variant="grid"
                  onPress={() => handleArchivePress(item)}
                  onChanged={() => loadArchives()}
                  onTagPress={handleTagPress}
                />
              ))}
            </View>
          ) : (
            <View style={styles.listContainer}>
              {visibleArchives.map(item => (
                <ArchiveCard
                  key={`${item.arcid}-${viewMode}`}
                  archive={item}
                  variant="list"
                  onPress={() => handleArchivePress(item)}
                  onChanged={() => loadArchives()}
                  onTagPress={handleTagPress}
                />
              ))}
            </View>
          )}

          {visibleCount < filteredArchives.length || hasServerMore ? (
            <TouchableOpacity
              style={styles.loadMoreButton}
              disabled={archivesLoadingMore}
              onPress={handleLoadMoreMembers}>
              <Text style={styles.loadMoreText}>
                {archivesLoadingMore
                  ? t('common.loading')
                  : `${t('common.loadMore')} (${Math.max(
                      0,
                      filteredArchives.length - visibleCount,
                    ) + Math.max(0, archivesTotal - archives.length)})`}
              </Text>
            </TouchableOpacity>
          ) : null}
        </View>

        <TankoubonRelated
          related={related}
          loading={relatedLoading}
          t={t}
          onPress={item =>
            navigation.push('TankoubonDetail', {
              tankoubonId: item.tankoubon_id,
              tankoubon: item,
            })
          }
        />
      </ScrollView>

      <AddArchiveDialog
        visible={addDialogOpen}
        tankoubonId={tankoubonId}
        existingArcids={existingArcids}
        onClose={() => {
          setAddDialogOpen(false);
          loadArchives().catch(() => {});
        }}
        onAdded={() => {
          loadArchives().catch(() => {});
        }}
        t={t}
      />

      <TankoubonEditDialog
        visible={editDialogOpen}
        onClose={() => setEditDialogOpen(false)}
        onSaved={() => {
          loadMetadata().catch(err => console.warn('Failed to reload tankoubon:', err));
        }}
        tankoubonId={tankoubonId}
        initialTitle={merged.title || ''}
        initialSummary={merged.description || ''}
        initialTags={tags}
        initialAssetCoverId={String(readAssetId(merged.assets, 'cover') || '')}
        initialAssetBackdropId={String(readAssetId(merged.assets, 'backdrop') || '')}
        initialAssetClearlogoId={String(readAssetId(merged.assets, 'clearlogo') || '')}
        t={t}
      />
    </View>
  );
}
