import React, {useCallback, useEffect, useMemo, useRef, useState} from 'react';
import Animated, {
  cancelAnimation,
  Easing,
  useAnimatedStyle,
  useSharedValue,
  withRepeat,
  withSequence,
  withTiming,
} from 'react-native-reanimated';
import {
  Alert,
  FlatList,
  RefreshControl,
  ScrollView,
  StyleSheet,
  Text,
  TextInput,
  TouchableOpacity,
  View,
  type StyleProp,
  type ViewStyle,
} from 'react-native';
import type {NativeStackNavigationProp} from '@react-navigation/native-stack';
import {useFocusEffect, useNavigation} from '@react-navigation/native';
import DateTimePicker, {
  type DateTimePickerEvent,
} from '@react-native-community/datetimepicker';
import {useSafeAreaInsets} from 'react-native-safe-area-context';
import {Drawer} from '../components/Drawer';
import {CrossFadeView} from '../components/CrossFadeView';
import {FluentSwitch} from '../components/fluent';
import {
  CalendarDays,
  ChevronRight,
  Check,
  Download,
  Edit,
  Heart,
  Grid2X2,
  List,
  MessageCircle,
  MessageSquareText,
  Rows3,
  Search,
  SlidersHorizontal,
  Trash2,
  X,
} from 'lucide-react-native';

import {extractApiError, isNetworkError} from '../api/client';
import {fetchCategoriesShared, fetchSmartFiltersShared} from '../api/catalog';
import {SourceLibraryService, sourceLibraryItemToArchive} from '../api/source';
import {
  fetchDiscover,
  fetchTagAutocomplete,
  fetchTankoubonMetadata,
  isTankoubon,
  mediaItemId,
  searchArchives,
  setArchiveFavorite,
  setTankoubonFavorite,
  markArchiveAsRead,
  markArchiveAsNew,
  deleteArchive,
  deleteTankoubon,
  fetchArchiveDownloadParts,
  runMetadataPlugin,
  updateArchiveMetadata,
  updateTankoubonMetadata,
  type SmartFilter,
  type TagSuggestion,
} from '../api/lanlu';
import {useAuth} from '../auth/AuthContext';
import {ArchiveCard} from '../components/ArchiveCard';
import {HomeFeedCard} from '../components/HomeFeedCard';
import {ScreenState} from '../components/ScreenState';
import {BatchActionBar, type BatchAction} from '../components/BatchActionBar';
import {BatchEditDialog, type BatchEditPayload} from '../components/BatchEditDialog';
import {useI18n} from '../i18n';
import {reportDebug} from '../debug/errorBridge';
import {appendDiagnosticLog} from '../storage/diagnostics';
import {perfMark, perfNow, perfSince} from '../perf/perf';
import {useScrollPerf} from '../perf/useScrollPerf';
import {
  DEFAULT_HOME_VIEW_MODE,
  HomeViewMode,
  loadHomeViewMode,
  loadHomeViewModeSync,
  saveHomeViewMode,
} from '../storage/preferences';
import {spacing} from '../theme/colors';
import {useTheme} from '../theme/ThemeContext';
import {useOfflineFeedStore} from '../stores/offlineFeedStore';
import type {Category, MediaItem} from '../types/api';
import type {RootStackParamList} from '../navigation/types';

const PAGE_SIZE = 20;
const ROW_SIZE = 10;
const VIEW_MODES: HomeViewMode[] = [
  'category-rows',
  'masonry',
  'list',
  'tweet',
  'channel',
];

type Nav = NativeStackNavigationProp<RootStackParamList>;
type HomeRow = {
  key: string;
  title: string;
  icon?: string;
  category?: Category;
  items: MediaItem[];
  /** True while this row's content is still being fetched; renders a skeleton. */
  placeholder?: boolean;
};
type DatePickerTarget = 'from' | 'to';
type HomeViewSurface = 'archive-feed' | 'home-category-rows';

function viewModeLabel(mode: HomeViewMode, t: ReturnType<typeof useI18n>['t']) {
  switch (mode) {
    case 'category-rows':
      return t('home.rows');
    case 'masonry':
      return t('home.grid');
    case 'list':
      return t('home.list');
    case 'tweet':
      return t('home.feed');
    case 'channel':
      return t('home.channel');
  }
}

function ViewModeIcon({mode}: {mode: HomeViewMode}) {
  const {colors} = useTheme();
  const props = {color: colors.text, size: 18};
  if (mode === 'masonry') return <Grid2X2 {...props} />;
  if (mode === 'list') return <List {...props} />;
  if (mode === 'tweet') return <MessageSquareText {...props} />;
  if (mode === 'channel') return <MessageCircle {...props} />;
  return <Rows3 {...props} />;
}

function resolveSmartFilterDate(value?: string): string {
  const normalized = String(value || '').trim();
  if (!normalized) return '';
  const relativeDays = Number.parseInt(normalized, 10);
  if (!Number.isNaN(relativeDays) && String(relativeDays) === normalized) {
    const date = new Date();
    date.setDate(date.getDate() + relativeDays);
    return date.toISOString().split('T')[0] || '';
  }
  return normalized;
}

function parseDateInput(value: string): Date | null {
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(value.trim());
  if (!match) return null;
  const year = Number(match[1]);
  const month = Number(match[2]);
  const day = Number(match[3]);
  const date = new Date(year, month - 1, day);
  if (
    date.getFullYear() !== year ||
    date.getMonth() !== month - 1 ||
    date.getDate() !== day
  ) {
    return null;
  }
  return date;
}

function formatDateInput(date: Date): string {
  const year = date.getFullYear();
  const month = String(date.getMonth() + 1).padStart(2, '0');
  const day = String(date.getDate()).padStart(2, '0');
  return `${year}-${month}-${day}`;
}

function smartFilterName(filter: SmartFilter, language: string): string {
  if (language !== 'zh') {
    const translated = filter.translations?.[language]?.text?.trim();
    if (translated) return translated;
  }
  return filter.name;
}

function buildExactTagSearchQuery(tag: string) {
  const query = String(tag || '').trim();
  if (!query) return '';
  return query.endsWith('$') ? query : `${query}$`;
}

function resolveHomeViewSurface(mode: HomeViewMode, isRowsLanding: boolean): HomeViewSurface {
  if (mode === 'category-rows' && isRowsLanding) return 'home-category-rows';
  return 'archive-feed';
}

export function HomeScreen() {
  const {colors, effectiveScheme} = useTheme();
  const {language, t} = useI18n();
  const navigation = useNavigation<Nav>();
  const insets = useSafeAreaInsets();
  const {activeServer, isOffline} = useAuth();
  const serverId = activeServer?.id || '';
  const cacheFeed = useOfflineFeedStore(s => s.cacheFeed);
  const getCachedFeed = useOfflineFeedStore(s => s.getCachedFeed);
  const [viewMode, setViewMode] = useState<HomeViewMode>(() => loadHomeViewModeSync());
  const [items, setItems] = useState<MediaItem[]>([]);
  const [randomItems, setRandomItems] = useState<MediaItem[]>([]);
  const [categories, setCategories] = useState<Category[]>([]);
  const [smartFilters, setSmartFilters] = useState<SmartFilter[]>([]);
  const [categoryRows, setCategoryRows] = useState<Record<string, MediaItem[]>>({});
  const [filter, setFilter] = useState('');
  const [submittedFilter, setSubmittedFilter] = useState('');
  const [searchVersion, setSearchVersion] = useState(0);
  const [selectedCategory, setSelectedCategory] = useState<Category | null>(null);
  const [sortby, setSortby] = useState('created_at');
  const [sortOrder, setSortOrder] = useState<'asc' | 'desc'>('desc');
  const [dateFrom, setDateFrom] = useState('');
  const [dateTo, setDateTo] = useState('');
  const [newOnly, setNewOnly] = useState(false);
  const [untaggedOnly, setUntaggedOnly] = useState(false);
  const [favoriteOnly, setFavoriteOnly] = useState(false);
  const [groupByTanks, setGroupByTanks] = useState(true);
  const [draftSortby, setDraftSortby] = useState('created_at');
  const [draftSortOrder, setDraftSortOrder] = useState<'asc' | 'desc'>('desc');
  const [draftDateFrom, setDraftDateFrom] = useState('');
  const [draftDateTo, setDraftDateTo] = useState('');
  const [draftNewOnly, setDraftNewOnly] = useState(false);
  const [draftUntaggedOnly, setDraftUntaggedOnly] = useState(false);
  const [draftFavoriteOnly, setDraftFavoriteOnly] = useState(false);
  const [draftGroupByTanks, setDraftGroupByTanks] = useState(true);
  const [filtersOpen, setFiltersOpen] = useState(false);
  const [datePickerTarget, setDatePickerTarget] = useState<DatePickerTarget | null>(null);
  const [suggestions, setSuggestions] = useState<TagSuggestion[]>([]);
  const [suggestionsLoading, setSuggestionsLoading] = useState(false);
  const suppressAutocompleteRef = useRef(false);
  const [activeSmartFilterId, setActiveSmartFilterId] = useState<number | null>(null);
  const [page, setPage] = useState(1);
  const [total, setTotal] = useState(0);
  const [loading, setLoading] = useState(true);
  const [refreshing, setRefreshing] = useState(false);
  const [loadingMore, setLoadingMore] = useState(false);
  const [error, setError] = useState('');
  const requestIdRef = useRef(0);
  const homeMountedRef = useRef(false);
  if (!homeMountedRef.current) {
    homeMountedRef.current = true;
    perfMark('home.mount');
  }
  const rowsScrollPerf = useScrollPerf('home.rows');
  const feedScrollPerf = useScrollPerf('home.feed');

  // Selection / batch state
  const [selectionMode, setSelectionMode] = useState(false);
  const [selectedArchiveIds, setSelectedArchiveIds] = useState<Set<string>>(new Set());
  const [selectedTankoubonIds, setSelectedTankoubonIds] = useState<Set<string>>(new Set());
  const [batchEditOpen, setBatchEditOpen] = useState(false);
  const [batchApplying, setBatchApplying] = useState(false);
  const [batchActionRunning, setBatchActionRunning] = useState(false);

  const selectedArchiveCount = selectedArchiveIds.size;
  const selectedTankoubonCount = selectedTankoubonIds.size;
  const selectedTotal = selectedArchiveCount + selectedTankoubonCount;
  const hasAnySelected = selectedTotal > 0;

  const endSelectionSession = useCallback(() => {
    setSelectionMode(false);
    setSelectedArchiveIds(new Set());
    setSelectedTankoubonIds(new Set());
    setBatchEditOpen(false);
  }, []);

  const clearSelection = useCallback(() => {
    endSelectionSession();
  }, [endSelectionSession]);

  const enterSelectionMode = useCallback(() => {
    setSelectionMode(true);
  }, []);

  const exitSelectionMode = useCallback(() => {
    endSelectionSession();
  }, [endSelectionSession]);

  const setArchiveSelected = useCallback((archiveId: string, selected: boolean) => {
    setSelectedArchiveIds(prev => {
      const next = new Set(prev);
      if (selected) next.add(archiveId);
      else next.delete(archiveId);
      return next;
    });
  }, []);

  const setTankoubonSelected = useCallback((tankoubonId: string, selected: boolean) => {
    setSelectedTankoubonIds(prev => {
      const next = new Set(prev);
      if (selected) next.add(tankoubonId);
      else next.delete(tankoubonId);
      return next;
    });
  }, []);

  const handleCardLongPress = useCallback(
    (item: MediaItem) => {
      if (!selectionMode) {
        enterSelectionMode();
        if (isTankoubon(item)) {
          setSelectedTankoubonIds(new Set([item.tankoubon_id]));
          setSelectedArchiveIds(new Set());
        } else {
          setSelectedArchiveIds(new Set([item.arcid]));
          setSelectedTankoubonIds(new Set());
        }
        return;
      }
      if (isTankoubon(item)) {
        setSelectedTankoubonIds(prev => new Set(prev).add(item.tankoubon_id));
      } else {
        setSelectedArchiveIds(prev => new Set(prev).add(item.arcid));
      }
    },
    [enterSelectionMode, selectionMode],
  );

  const hasAdvancedFilters = Boolean(
    dateFrom || dateTo || newOnly || untaggedOnly || favoriteOnly || !groupByTanks,
  );
  const isRowsLanding = !submittedFilter && !selectedCategory && !hasAdvancedFilters;
  const showRows = viewMode === 'category-rows' && isRowsLanding;

  const openReader = useCallback(
    (item: MediaItem) => {
      if (isTankoubon(item)) {
        const firstArchive = item.children?.[0];
        if (firstArchive) {
      navigation.navigate('Reader', {
        archiveId: firstArchive,
        tankoubonId: item.tankoubon_id,
        children: item.children,
        childIndex: 0,
        resumeCollection: true,
      });
        }
        return;
      }
      const pagecount = Number(item.pagecount || 0);
      const progress = Number(item.progress || 0);
      const initialPage = progress > 0 ? Math.min(progress, pagecount || progress) : 1;
      navigation.navigate('Reader', {archiveId: item.arcid, initialPage});
    },
    [navigation],
  );

  const openDetail = useCallback(
    (item: MediaItem) => {
      if (isTankoubon(item)) {
        navigation.navigate('TankoubonDetail', {
          tankoubonId: item.tankoubon_id,
          tankoubon: item,
        });
        return;
      }
      navigation.navigate('ArchiveDetail', {archiveId: item.arcid, archive: item});
    },
    [navigation],
  );

  const loadFeed = useCallback(
    async (nextPage: number, mode: 'replace' | 'append' | 'refresh') => {
      const requestId = requestIdRef.current + 1;
      requestIdRef.current = requestId;
      const activeFilter = submittedFilter.trim();
      const cacheKey = activeFilter ? `search:${activeFilter}` : 'home';

      let hadCache = false;
      if (mode === 'replace' && serverId) {
        const cached = getCachedFeed(serverId, cacheKey);
        if (cached && cached.items.length) {
          setItems(cached.items);
          setTotal(cached.total);
          setPage(cached.page);
          setError('');
          setLoading(false);
          hadCache = true;
          perfMark('home.feed.cache', {items: cached.items.length});
        }
      }

      const params = {
        filter: activeFilter,
        page: nextPage,
        pageSize: PAGE_SIZE,
        sortby: activeFilter && sortby === 'created_at' ? 'relevance' : sortby,
        order: sortOrder,
        groupby_tanks: groupByTanks,
        category_id: selectedCategory?.catid,
        date_from: dateFrom,
        date_to: dateTo,
        newonly: newOnly,
        untaggedonly: untaggedOnly,
        favoriteonly: favoriteOnly,
        lang: language,
      };
      if (mode === 'append') setLoadingMore(true);
      else if (!refreshing && !hadCache && mode === 'replace') setLoading(true);
      setError('');
      try {
        await appendDiagnosticLog('home.feed.start', {requestId, mode, params});
        const result = await searchArchives(params);
        if (requestId !== requestIdRef.current) {
          await appendDiagnosticLog('home.feed.stale', {
            requestId,
            activeRequestId: requestIdRef.current,
            dataCount: result.data.length,
          });
          return;
        }
        const allowSourceLibraryMerge =
          nextPage === 1 &&
          !activeFilter &&
          !favoriteOnly &&
          !newOnly &&
          !untaggedOnly &&
          !dateFrom &&
          !dateTo &&
          Boolean(selectedCategory);
        let mergedSourceItems: MediaItem[] = [];
        if (allowSourceLibraryMerge && selectedCategory) {
          const libraryItems = await SourceLibraryService.list(
            selectedCategory.catid || selectedCategory.id,
          );
          if (requestId !== requestIdRef.current) return;
          mergedSourceItems = libraryItems
            .filter(item => item.kind === 'archive')
            .map(item => sourceLibraryItemToArchive(item));
        }
        const pageData: MediaItem[] = [...mergedSourceItems, ...result.data];
        setTotal(result.recordsFiltered || result.recordsTotal || 0);
        if (mode === 'refresh') {
          // Replace the first page in place so loaded pages and scroll position survive.
          const freshIds = new Set(pageData.map(mediaItemId));
          setItems(current =>
            current.length
              ? [...pageData, ...current.slice(PAGE_SIZE).filter(item => !freshIds.has(mediaItemId(item)))]
              : pageData,
          );
        } else {
          setPage(nextPage);
          setItems(current => (mode === 'append' ? [...current, ...pageData] : pageData));
        }
        if (serverId && (mode === 'replace' || mode === 'refresh')) {
          cacheFeed(serverId, cacheKey, {
            items: pageData,
            total: result.recordsFiltered || result.recordsTotal || 0,
            page: mode === 'refresh' ? 1 : nextPage,
          });
        }
        perfMark('home.feed.ready', {
          mode,
          dataCount: result.data.length,
          ms: perfNow(),
        });
        await appendDiagnosticLog('home.feed.done', {
          requestId,
          mode,
          dataCount: result.data.length,
          recordsFiltered: result.recordsFiltered,
          recordsTotal: result.recordsTotal,
        });
      } catch (err) {
        if (requestId !== requestIdRef.current) return;
        await appendDiagnosticLog('home.feed.error', {
          requestId,
          message: err instanceof Error ? err.message : String(err),
        });
        if (mode === 'refresh') {
          // Background refresh failed; keep the current list untouched.
        } else if (serverId && isNetworkError(err) && mode === 'replace') {
          const cached = getCachedFeed(serverId, cacheKey);
          if (cached && cached.items.length) {
            setItems(cached.items);
            setTotal(cached.total);
            setPage(cached.page);
            setError('');
          } else {
            setError(extractApiError(err));
          }
        } else {
          setError(extractApiError(err));
        }
      } finally {
        if (requestId !== requestIdRef.current) {
          // A newer load owns the UI state now; still release the pull spinner.
          setRefreshing(false);
          return;
        }
        setLoading(false);
        setRefreshing(false);
        setLoadingMore(false);
      }
    },
    [
      dateFrom,
      dateTo,
      favoriteOnly,
      groupByTanks,
      language,
      newOnly,
      refreshing,
      selectedCategory,
      sortOrder,
      sortby,
      submittedFilter,
      untaggedOnly,
      cacheFeed,
      getCachedFeed,
      serverId,
    ],
  );

  const loadRows = useCallback(async (mode: 'replace' | 'refresh' = 'replace') => {
    const requestId = requestIdRef.current + 1;
    requestIdRef.current = requestId;
    // 'replace' (startup / view switch): cached rows stay on screen and fresh
    // data only fills the gaps, so nothing the user is already looking at gets
    // swapped out. 'refresh' (pull-to-refresh / focus refresh): fetch everything
    // and swap visibly — the user asked for new content.
    const fillOnly = mode === 'replace';

    let hadCache = false;
    let cachedRows: Record<string, MediaItem[]> | null = null;
    if (serverId) {
      const cached = getCachedFeed(serverId, 'home');
      if (cached && (cached.items.length || cached.categories.length)) {
        // Categories and per-category rows come from cache so the page fills
        // immediately, but randomItems deliberately do NOT: showing yesterday's
        // random picks and then swapping them for fresh ones reads as a glitch.
        // The discover row renders a skeleton until the fresh list arrives.
        setCategories(cached.categories);
        setCategoryRows(cached.categoryRows);
        setError('');
        setLoading(false);
        hadCache = true;
        cachedRows = cached.categoryRows;
        perfMark('home.rows.cache', {
          categories: cached.categories.length,
          rows: Object.keys(cached.categoryRows).length,
        });
      }
    }
    if (isOffline && hadCache) {
      return;
    }

    setLoading(!hadCache);
    setError('');
    reportDebug('home.rows.start', {archiveId: serverId, hadCache});
    // The discover endpoint scans a heavy search view server-side and can take
    // far longer than a single request timeout when several calls race. A hard
    // guard keeps the screen from spinning forever on a slow backend.
    const rowsDeadline = new Promise<never>((_, reject) =>
      setTimeout(() => reject(new Error('rows load timeout')), 15000),
    );
    try {
      const [cats, discover] = await Promise.race([
        Promise.all([
          fetchCategoriesShared(),
          fetchDiscover(ROW_SIZE).catch(() => []),
        ]),
        rowsDeadline,
      ]);
      if (requestId !== requestIdRef.current) return;
      const enabled = cats.filter(category => category.enabled !== false);
      setCategories(enabled);
      setRandomItems(discover);

      // Header + random row can render while category rows are still loading.
      setLoading(false);
      perfMark('home.discover.ready', {categories: enabled.length, discover: discover.length});
      perfSince('home.discover.ms', 'home.mount');
      reportDebug('home.rows.discover_ready', {
        categories: enabled.length,
        discover: discover.length,
      });

      if (enabled.length) {
        const rows: Record<string, MediaItem[]> = {};
        for (const category of enabled) {
          rows[String(category.id)] = [];
          rows[category.catid] = [];
        }

        const categoryIds = enabled
          .map(category => String(category.id || '').trim())
          .filter(Boolean);
        if (categoryIds.length) {
          const result = await searchArchives({
            page: 1,
            pageSize: ROW_SIZE,
            sortby,
            order: sortOrder,
            groupby_tanks: groupByTanks,
            category_ids: categoryIds.join(','),
            aggregate_by: 'category',
            date_from: dateFrom,
            date_to: dateTo,
            newonly: newOnly,
            untaggedonly: untaggedOnly,
            favoriteonly: favoriteOnly,
            lang: language,
          });
          if (requestId !== requestIdRef.current) return;
          for (const group of result.groups || []) {
            if (!group.category_id) continue;
            rows[group.category_id] = group.data || [];
          }
        }
        const allowSourceMerge =
          !favoriteOnly && !newOnly && !untaggedOnly && !dateFrom && !dateTo;
        if (allowSourceMerge && categoryIds.length > 0) {
          const libraryItems = await SourceLibraryService.list(undefined);
          if (requestId !== requestIdRef.current) return;
          const sourceItemsByCategory = new Map<string, MediaItem[]>();
          for (const item of libraryItems) {
            if (item.kind !== 'archive') continue;
            const key = String(item.category_id);
            const list = sourceItemsByCategory.get(key) ?? [];
            list.push(sourceLibraryItemToArchive(item));
            sourceItemsByCategory.set(key, list);
          }
          for (const category of enabled) {
            const sourceItems =
              sourceItemsByCategory.get(String(category.id)) ||
              sourceItemsByCategory.get(String(category.catid));
            if (!sourceItems || sourceItems.length === 0) continue;
            const idKey = String(category.id);
            const catidKey = category.catid;
            rows[idKey] = [...sourceItems, ...(rows[idKey] || [])].slice(0, ROW_SIZE);
            if (catidKey) {
              rows[catidKey] = [...sourceItems, ...(rows[catidKey] || [])].slice(0, ROW_SIZE);
            }
          }
        }

        // In fillOnly mode, cached rows stay untouched: fresh data only fills
        // rows the cache left empty, so nothing on screen visibly swaps.
        const merged: Record<string, MediaItem[]> = {};
        for (const [key, value] of Object.entries(fillOnly && cachedRows ? cachedRows : rows)) {
          merged[key] = [...value];
        }
        for (const [key, value] of Object.entries(rows)) {
          const existing = merged[key];
          if (!fillOnly || !existing || !existing.length) {
            merged[key] = value;
          }
        }

        // Show aggregate rows immediately; fallbacks fill in row by row.
        setCategoryRows(merged);
        perfMark('home.aggregate.ready', {categories: enabled.length});

        const missing = enabled.filter(category => {
          const idItems = merged[String(category.id)] || [];
          const catidItems = merged[category.catid] || [];
          return idItems.length === 0 && catidItems.length === 0;
        });
        if (missing.length) {
          await Promise.all(
            missing.map(async category => {
              try {
                const result = await searchArchives({
                  page: 1,
                  pageSize: ROW_SIZE,
                  sortby,
                  order: sortOrder,
                  groupby_tanks: groupByTanks,
                  category_id: category.catid,
                  date_from: dateFrom,
                  date_to: dateTo,
                  newonly: newOnly,
                  untaggedonly: untaggedOnly,
                  favoriteonly: favoriteOnly,
                  lang: language,
                });
                if (requestId !== requestIdRef.current) return;
                rows[String(category.id)] = result.data;
                rows[category.catid] = result.data;
                merged[String(category.id)] = result.data;
                merged[category.catid] = result.data;
                setCategoryRows({...merged});
              } catch {
                // Missing category stays empty; other rows remain usable.
              }
            }),
          );
          if (requestId !== requestIdRef.current) return;
        }
        if (serverId) {
          cacheFeed(serverId, 'home', {
            items: discover,
            categories: enabled,
            categoryRows: rows,
            randomItems: discover,
          });
        }
        perfSince('home.rows.ready', 'home.mount', {categories: enabled.length});
      } else {
        setCategoryRows({});
      }
    } catch (err) {
      reportDebug('home.rows.error', {
        message: extractApiError(err),
        hadCache,
      });
      if (requestId !== requestIdRef.current) return;
      if (hadCache) {
        // Keep the cached rows visible; the refresh can retry later.
        setError('');
      } else if (serverId && isNetworkError(err)) {
        const cached = getCachedFeed(serverId, 'home');
        if (cached && (cached.items.length || cached.categories.length)) {
          setCategories(cached.categories);
          setCategoryRows(cached.categoryRows);
          setRandomItems(cached.randomItems);
          setError('');
        } else {
          setError(extractApiError(err));
        }
      } else {
        setError(extractApiError(err));
      }
    } finally {
      if (requestId !== requestIdRef.current) {
        // A newer load owns the UI state now. Clearing `refreshing` is still
        // safe: if no newer load ran (e.g. the surface switched away), the pull
        // spinner would otherwise hang forever.
        setRefreshing(false);
        return;
      }
      setLoading(false);
      setRefreshing(false);
    }
  }, [dateFrom, dateTo, favoriteOnly, groupByTanks, isOffline, language, newOnly, sortOrder, sortby, untaggedOnly, cacheFeed, getCachedFeed, serverId]);

  const load = useCallback(
    async (nextPage = 1, mode: 'replace' | 'append' | 'refresh' = 'replace') => {
      if (showRows) await loadRows(mode === 'refresh' ? 'refresh' : 'replace');
      else await loadFeed(nextPage, mode);
    },
    [loadFeed, loadRows, showRows],
  );

  useEffect(() => {
    loadHomeViewMode()
      .then(setViewMode)
      .catch(() => setViewMode(DEFAULT_HOME_VIEW_MODE));
  }, []);

  useEffect(() => {
    let cancelled = false;

    if (isOffline && serverId) {
      const cached = getCachedFeed(serverId, 'chips');
      if (cached) {
        setCategories(cached.categories.filter(c => c.enabled !== false));
        setSmartFilters(cached.smartFilters || []);
      }
      return;
    }

    Promise.all([fetchCategoriesShared(), fetchSmartFiltersShared()])
      .then(([nextCategories, nextSmartFilters]) => {
        if (cancelled) return;
        const enabled = nextCategories.filter(category => category.enabled !== false);
        setCategories(enabled);
        setSmartFilters(nextSmartFilters);
        if (serverId) {
          cacheFeed(serverId, 'chips', {
            items: [],
            categories: enabled,
            smartFilters: nextSmartFilters,
          });
        }
      })
      .catch(chipError => {
        if (cancelled) return;
        if (serverId && isNetworkError(chipError)) {
          const cached = getCachedFeed(serverId, 'chips');
          if (cached) {
            setCategories(cached.categories.filter(c => c.enabled !== false));
            setSmartFilters(cached.smartFilters || []);
          }
        }
        appendDiagnosticLog('home.chips.load.error', {
          message: chipError instanceof Error ? chipError.message : String(chipError),
        }).catch(() => undefined);
      });
    return () => {
      cancelled = true;
    };
  }, [isOffline, serverId, cacheFeed, getCachedFeed]);

  useEffect(() => {
    load(1, 'replace').catch(err => console.warn('Failed to load home:', err));
  }, [load, searchVersion]);

  const homeHasLoaded = useRef(false);
  const lastFocusRefreshAt = useRef(0);
  const loadRef = useRef(load);
  loadRef.current = load;
  useFocusEffect(
    useCallback(() => {
      if (!homeHasLoaded.current) {
        homeHasLoaded.current = true;
        lastFocusRefreshAt.current = Date.now();
        return;
      }
      const now = Date.now();
      if (now - lastFocusRefreshAt.current < 15_000) {
        return;
      }
      lastFocusRefreshAt.current = now;
      // Refresh the first page in place; never reset pagination or scroll.
      loadRef.current(1, 'refresh').catch(err => console.warn('Failed to refresh home:', err));
    }, []),
  );

  const refresh = useCallback(() => {
    setRefreshing(true);
    load(1, 'refresh').catch(err => console.warn('Failed to refresh home:', err));
  }, [load]);

  // ─── Batch action handlers ────────────────────────────────────────────────

  const handleBatchFavorite = useCallback(async () => {
    if (!hasAnySelected || batchActionRunning) return;
    setBatchActionRunning(true);
    try {
      const settled = await Promise.allSettled([
        ...Array.from(selectedArchiveIds).map(id => setArchiveFavorite({arcid: id} as any, true)),
        ...Array.from(selectedTankoubonIds).map(id => setTankoubonFavorite(id, true)),
      ]);
      const successCount = settled.filter(r => r.status === 'fulfilled').length;
      if (successCount > 0) refresh();
    } catch {
      // silent
    } finally {
      setBatchActionRunning(false);
      clearSelection();
    }
  }, [hasAnySelected, selectedArchiveIds, selectedTankoubonIds, batchActionRunning, refresh, clearSelection]);

  const handleBatchReadStatus = useCallback(
    async (toRead: boolean) => {
      if (!hasAnySelected || batchActionRunning || selectedArchiveCount === 0) return;
      setBatchActionRunning(true);
      try {
        const settled = await Promise.allSettled(
          Array.from(selectedArchiveIds).map(id =>
            toRead ? markArchiveAsRead(id) : markArchiveAsNew(id),
          ),
        );
        const successCount = settled.filter(r => r.status === 'fulfilled').length;
        if (successCount > 0) refresh();
      } catch {
        // silent
      } finally {
        setBatchActionRunning(false);
        clearSelection();
      }
    },
    [hasAnySelected, selectedArchiveIds, selectedArchiveCount, batchActionRunning, refresh, clearSelection],
  );

  const handleBatchDownload = useCallback(async () => {
    if (!hasAnySelected || selectedArchiveCount === 0) return;
    try {
      const settled = await Promise.allSettled(
        Array.from(selectedArchiveIds).map(async id => ({
          id,
          parts: await fetchArchiveDownloadParts(id),
        })),
      );
      const lines = settled.flatMap(result => {
        if (result.status === 'rejected') {
          return [extractApiError(result.reason)];
        }
        const {id, parts} = result.value;
        return parts.map(part => {
          const label = part.name || id;
          return parts.length > 1 ? `${label}\n${part.url}` : part.url;
        });
      });
      Alert.alert(t('archive.download'), lines.join('\n\n'));
    } catch (err) {
      Alert.alert(t('common.error'), extractApiError(err));
    }
  }, [hasAnySelected, selectedArchiveCount, selectedArchiveIds, t]);

  const handleBatchDelete = useCallback(() => {
    if (!hasAnySelected || batchActionRunning) return;
    Alert.alert(
      t('common.delete'),
      t('home.batchDeleteConfirm').replace('{count}', String(selectedTotal)),
      [
        {text: t('common.cancel'), style: 'cancel'},
        {
          text: t('common.delete'),
          style: 'destructive',
          onPress: async () => {
            setBatchActionRunning(true);
            try {
              const settled = await Promise.allSettled(
                [
                  ...Array.from(selectedArchiveIds).map(id => deleteArchive(id)),
                  ...Array.from(selectedTankoubonIds).map(id => deleteTankoubon(id)),
                ],
              );
              const successCount = settled.filter(r => r.status === 'fulfilled').length;
              if (successCount > 0) refresh();
            } catch {
              // silent
            } finally {
              setBatchActionRunning(false);
              clearSelection();
            }
          },
        },
      ],
    );
  }, [hasAnySelected, selectedArchiveIds, selectedTankoubonIds, selectedTotal, batchActionRunning, t, refresh, clearSelection]);

  const handleOpenBatchEdit = useCallback(async () => {
    setBatchEditOpen(true);
  }, []);

  function parseArchiveTags(rawTags: unknown): string[] {
    if (Array.isArray(rawTags)) return rawTags.map(tag => String(tag).trim()).filter(Boolean);
    if (!rawTags) return [];
    return String(rawTags).split(',').map(tag => tag.trim()).filter(Boolean);
  }

  const mergeTagsFn = useCallback(
    (source: string[], add: string[], remove: string[]) => {
      const current = source.map(tag => String(tag || '').trim()).filter(Boolean);
      const removeSet = new Set(remove.map(tag => String(tag || '').trim()).filter(Boolean));
      const next = current.filter(tag => !removeSet.has(tag));
      for (const tag of add.map(item => String(item || '').trim()).filter(Boolean)) {
        if (!next.includes(tag)) next.push(tag);
      }
      return next;
    },
    [],
  );

  const applySummaryFn = useCallback(
    (current: string, mode: BatchEditPayload['summaryMode'], value: string) => {
      const rawCurrent = String(current || '');
      const rawValue = String(value || '');
      if (mode === 'clear') return '';
      if (mode === 'replace') return rawValue.trim();
      return rawCurrent.trim() ? `${rawCurrent}\n${rawValue}`.trim() : rawValue.trim();
    },
    [],
  );

  const applyBatchEdit = useCallback(
    async (payload: BatchEditPayload): Promise<boolean> => {
      if (!hasAnySelected || batchApplying) return false;
      setBatchApplying(true);
      try {
        const applyToArchives = payload.scope !== 'tankoubon';
        const applyToTankoubons = payload.scope !== 'archive';
        const archiveIds = applyToArchives ? Array.from(selectedArchiveIds) : [];
        const tankoubonIds = applyToTankoubons ? Array.from(selectedTankoubonIds) : [];
        const jobs = [
          ...archiveIds.map(id => async () => {
            if (payload.runMetadataPlugin && payload.metadataPluginNamespace.trim()) {
              await runMetadataPlugin(
                'archive',
                id,
                payload.metadataPluginNamespace.trim(),
                payload.metadataPluginParam,
                {writeBack: true},
              );
            }
            if (payload.updateTitle || payload.updateSummary || payload.updateTags) {
              const result = await searchArchives({
                filter: id,
                page: 1,
                pageSize: 1,
              });
              const item = result.data.find(m => !isTankoubon(m) && (m as any).arcid === id);
              if (!item || isTankoubon(item)) return;
              const a = item as any;
              const baseTitle = String(a.title || '');
              const nextTitle = payload.updateTitle
                ? `${payload.titlePrefix}${baseTitle}${payload.titleSuffix}`.trim()
                : baseTitle;
              const baseSummary = String(a.description || '');
              const nextSummary = payload.updateSummary
                ? applySummaryFn(baseSummary, payload.summaryMode, payload.summaryValue)
                : baseSummary;
              const baseTags = parseArchiveTags(a.tags);
              const nextTags = payload.updateTags
                ? mergeTagsFn(baseTags, payload.tagsAdd, payload.tagsRemove)
                : baseTags;

              await updateArchiveMetadata(id, {
                title: nextTitle || baseTitle,
                type: 0,
                description: nextSummary,
                tags: nextTags,
              });
            }
          }),
          ...tankoubonIds.map(id => async () => {
            if (payload.runMetadataPlugin && payload.metadataPluginNamespace.trim()) {
              await runMetadataPlugin(
                'tankoubon',
                id,
                payload.metadataPluginNamespace.trim(),
                payload.metadataPluginParam,
                {writeBack: true},
              );
            }
            if (payload.updateTitle || payload.updateSummary || payload.updateTags) {
              const metadata = await fetchTankoubonMetadata(id, language);
              const baseTitle = String(metadata.title || '');
              const nextTitle = payload.updateTitle
                ? `${payload.titlePrefix}${baseTitle}${payload.titleSuffix}`.trim()
                : baseTitle;
              const baseSummary = String(metadata.description || '');
              const nextSummary = payload.updateSummary
                ? applySummaryFn(baseSummary, payload.summaryMode, payload.summaryValue)
                : baseSummary;
              const baseTags = Array.isArray(metadata.tags)
                ? metadata.tags.map(tag => String(tag || '').trim()).filter(Boolean)
                : [];
              const nextTags = payload.updateTags
                ? mergeTagsFn(baseTags, payload.tagsAdd, payload.tagsRemove)
                : baseTags;

              await updateTankoubonMetadata(id, {
                title: nextTitle || baseTitle,
                type: 1,
                description: nextSummary,
                tags: nextTags,
                assets: metadata.assets,
                children: metadata.children,
              });
            }
          }),
        ];

        if (jobs.length === 0) return false;

        const settled = await Promise.allSettled(jobs.map(job => job()));
        const successCount = settled.filter(r => r.status === 'fulfilled').length;
        const failedCount = settled.length - successCount;
        if (failedCount > 0) {
          Alert.alert(
            t('common.error'),
            `${successCount}/${settled.length} ${t('home.batchDoneWithFailures')}`,
          );
        }
        if (successCount > 0) refresh();
        return true;
      } catch {
        return false;
      } finally {
        setBatchApplying(false);
        clearSelection();
      }
    },
    [hasAnySelected, selectedArchiveIds, selectedTankoubonIds, batchApplying, t, refresh, clearSelection, mergeTagsFn, applySummaryFn, language],
  );

  const batchActions = useMemo<BatchAction[]>(
    () => {
      const icons = {
        edit: <Edit color={colors.text} size={16} />,
        favorite: <Heart color={colors.text} size={16} />,
        download: <Download color={colors.text} size={16} />,
        'mark-read': <Check color={colors.text} size={16} />,
        delete: <Trash2 color={colors.danger} size={16} />,
      };
      return [
        {
          id: 'edit',
          label: t('common.edit'),
          icon: icons.edit,
          disabled: !hasAnySelected || batchActionRunning || batchApplying,
          onPress: handleOpenBatchEdit,
        },
        {
          id: 'favorite',
          label: t('common.favorite'),
          icon: icons.favorite,
          disabled: !hasAnySelected || batchActionRunning,
          onPress: handleBatchFavorite,
        },
        {
          id: 'download',
          label: t('archive.download'),
          icon: icons.download,
          disabled: !hasAnySelected || batchActionRunning || selectedArchiveCount === 0,
          onPress: handleBatchDownload,
        },
        {
          id: 'mark-read',
          label: t('archive.markAsRead'),
          icon: icons['mark-read'],
          disabled: !hasAnySelected || batchActionRunning || selectedArchiveCount === 0,
          onPress: () => handleBatchReadStatus(true),
        },
        {
          id: 'delete',
          label: t('common.delete'),
          icon: icons.delete,
          destructive: true,
          disabled: !hasAnySelected || batchActionRunning,
          onPress: handleBatchDelete,
        },
      ];
    },
    [
      hasAnySelected,
      batchActionRunning,
      batchApplying,
      colors.danger,
      colors.text,
      handleOpenBatchEdit,
      handleBatchFavorite,
      handleBatchDownload,
      handleBatchReadStatus,
      handleBatchDelete,
      selectedArchiveCount,
      t,
    ],
  );

  useEffect(() => {
    if (suppressAutocompleteRef.current) {
      // Selection just submitted a search; do not reopen the dropdown for the
      // completed word.
      suppressAutocompleteRef.current = false;
      setSuggestions([]);
      setSuggestionsLoading(false);
      return;
    }
    const words = filter.trim().split(/\s+/).filter(Boolean);
    const lastWord = words[words.length - 1] || '';
    if (!lastWord) {
      setSuggestions([]);
      setSuggestionsLoading(false);
      return;
    }

    let cancelled = false;
    setSuggestionsLoading(true);
    const timer = setTimeout(() => {
      fetchTagAutocomplete(lastWord, language, 10)
        .then(result => {
          if (!cancelled) setSuggestions(result);
        })
        .catch(autocompleteError => {
          if (cancelled) return;
          setSuggestions([]);
          appendDiagnosticLog('home.search.autocomplete.error', {
            query: lastWord,
            message: autocompleteError instanceof Error ? autocompleteError.message : String(autocompleteError),
          }).catch(() => undefined);
        })
        .finally(() => {
          if (!cancelled) setSuggestionsLoading(false);
        });
    }, 220);

    return () => {
      cancelled = true;
      clearTimeout(timer);
    };
  }, [filter, language]);

  function selectSuggestion(suggestion: TagSuggestion) {
    const words = filter.trim().split(/\s+/).filter(Boolean);
    const nextWords = words.length ? words.slice(0, -1) : [];
    nextWords.push(suggestion.value);
    const nextFilter = nextWords.join(' ');
    // Keep a trailing space in the input so the user can refine further, but
    // run the search right away — tapping a suggestion is an explicit intent.
    // The filter change would re-trigger autocomplete for the completed word;
    // suppress that once so the dropdown does not pop over the results.
    suppressAutocompleteRef.current = true;
    setFilter(`${nextFilter} `);
    runSearch(nextFilter);
  }

  function submitSearch() {
    runSearch(filter.trim());
  }

  function runSearch(nextFilter: string) {
    clearSelection();
    setSuggestions([]);
    setSuggestionsLoading(false);
    requestIdRef.current += 1;
    appendDiagnosticLog('home.search.submit', {
      filter: nextFilter,
      previousFilter: submittedFilter,
      sortby,
      sortOrder,
      viewMode,
      selectedCategory: selectedCategory?.catid,
      dateFrom,
      dateTo,
      newOnly,
      untaggedOnly,
      favoriteOnly,
      groupByTanks,
      nextRequestSeed: requestIdRef.current,
    }).catch(logError => console.warn('Failed to log search submit:', logError));
    setItems([]);
    setPage(1);
    setTotal(0);
    setError('');
    setLoading(Boolean(nextFilter));
    setSubmittedFilter(nextFilter);
    setSelectedCategory(null);
    setSearchVersion(version => version + 1);
  }

  function applyFilters() {
    clearSelection();
    setSortby(draftSortby);
    setSortOrder(draftSortOrder);
    setDateFrom(draftDateFrom.trim());
    setDateTo(draftDateTo.trim());
    setNewOnly(draftNewOnly);
    setUntaggedOnly(draftUntaggedOnly);
    setFavoriteOnly(draftFavoriteOnly);
    setGroupByTanks(draftGroupByTanks);
    setFiltersOpen(false);
    setDatePickerTarget(null);
    setItems([]);
    setPage(1);
    setTotal(0);
    setSearchVersion(version => version + 1);
  }

  function openFilters() {
    setDraftSortby(sortby);
    setDraftSortOrder(sortOrder);
    setDraftDateFrom(dateFrom);
    setDraftDateTo(dateTo);
    setDraftNewOnly(newOnly);
    setDraftUntaggedOnly(untaggedOnly);
    setDraftFavoriteOnly(favoriteOnly);
    setDraftGroupByTanks(groupByTanks);
    setDatePickerTarget(null);
    setFiltersOpen(true);
  }

  function closeFilters() {
    setDatePickerTarget(null);
    setFiltersOpen(false);
  }

  function resetFilters() {
    setSortby('created_at');
    setSortOrder('desc');
    setDateFrom('');
    setDateTo('');
    setNewOnly(false);
    setUntaggedOnly(false);
    setFavoriteOnly(false);
    setGroupByTanks(true);
    setDraftSortby('created_at');
    setDraftSortOrder('desc');
    setDraftDateFrom('');
    setDraftDateTo('');
    setDraftNewOnly(false);
    setDraftUntaggedOnly(false);
    setDraftFavoriteOnly(false);
    setDraftGroupByTanks(true);
    setFiltersOpen(false);
    setDatePickerTarget(null);
    setItems([]);
    setPage(1);
    setTotal(0);
    setSearchVersion(version => version + 1);
  }

  function onDatePickerChange(event: DateTimePickerEvent, selectedDate?: Date) {
    const target = datePickerTarget;
    setDatePickerTarget(null);
    if (event.type === 'dismissed' || !selectedDate || !target) return;
    const nextValue = formatDateInput(selectedDate);
    if (target === 'from') {
      setDraftDateFrom(nextValue);
    } else {
      setDraftDateTo(nextValue);
    }
  }

  function datePickerValue(target: DatePickerTarget): Date {
    const draftValue = target === 'from' ? draftDateFrom : draftDateTo;
    return parseDateInput(draftValue) || new Date();
  }

  function cycleViewMode() {
    const currentIndex = VIEW_MODES.indexOf(viewMode);
    const next = VIEW_MODES[(currentIndex + 1) % VIEW_MODES.length];
    const previousSurface = resolveHomeViewSurface(viewMode, isRowsLanding);
    const nextSurface = resolveHomeViewSurface(next, isRowsLanding);
    if (previousSurface !== nextSurface) {
      setItems([]);
      setTotal(0);
      setLoading(nextSurface !== 'home-category-rows');
      setSearchVersion(version => version + 1);
    }
    setViewMode(next);
    saveHomeViewMode(next).catch(err => console.warn('Failed to save view mode:', err));
    setPage(1);
  }

  function openCategory(category: Category) {
    clearSelection();
    setSelectedCategory(category);
    setActiveSmartFilterId(null);
    setSubmittedFilter('');
    setFilter('');
    setItems([]);
    setTotal(0);
    setPage(1);
    setLoading(true);
  }

  function showAll() {
    clearSelection();
    setActiveSmartFilterId(null);
    setSelectedCategory(null);
    setFilter('');
    setSubmittedFilter('');
    setSortby('created_at');
    setSortOrder('desc');
    setDateFrom('');
    setDateTo('');
    setNewOnly(false);
    setUntaggedOnly(false);
    setFavoriteOnly(false);
    setGroupByTanks(true);
    setItems([]);
    setPage(1);
    setTotal(0);
    setSearchVersion(version => version + 1);
  }

  function applySmartFilter(filterItem: SmartFilter) {
    clearSelection();
    setActiveSmartFilterId(filterItem.id);
    setSelectedCategory(null);
    const nextQuery = String(filterItem.query || '').trim();
    setFilter(nextQuery);
    setSubmittedFilter(nextQuery);
    const nextSort = String(filterItem.sort_by || '').trim();
    setSortby(nextSort && nextSort !== '_default' ? nextSort : 'created_at');
    setSortOrder(filterItem.sort_order === 'asc' ? 'asc' : 'desc');
    setDateFrom(resolveSmartFilterDate(filterItem.date_from));
    setDateTo(resolveSmartFilterDate(filterItem.date_to));
    setNewOnly(Boolean(filterItem.newonly));
    setUntaggedOnly(Boolean(filterItem.untaggedonly));
    setFavoriteOnly(false);
    setGroupByTanks(true);
    setItems([]);
    setPage(1);
    setTotal(0);
    setSearchVersion(version => version + 1);
  }

  function applyTagSearch(tag: string) {
    clearSelection();
    const nextQuery = buildExactTagSearchQuery(tag);
    if (!nextQuery) return;
    setActiveSmartFilterId(null);
    setSelectedCategory(null);
    setFilter(nextQuery);
    setSubmittedFilter(nextQuery);
    setSortby('relevance');
    setSortOrder('desc');
    setDateFrom('');
    setDateTo('');
    setNewOnly(false);
    setUntaggedOnly(false);
    setFavoriteOnly(false);
    setGroupByTanks(true);
    setItems([]);
    setPage(1);
    setTotal(0);
    setLoading(true);
    setSearchVersion(version => version + 1);
  }

  function loadMore() {
    if (showRows || loading || loadingMore || items.length >= total) return;
    loadFeed(page + 1, 'append').catch(err => console.warn('Failed to load more:', err));
  }

  const itemVariant = useMemo(() => {
    if (viewMode === 'list') return 'list';
    if (viewMode === 'tweet') return 'tweet';
    if (viewMode === 'channel') return 'channel';
    return 'grid';
  }, [viewMode]);
  // Remount the list when the layout actually changes (column count or card
  // variant) so cells never render a stale variant mid-swap.
  const listLayoutKey = `feed:${itemVariant}`;

  const homeRows = useMemo<HomeRow[]>(() => {
    const rows: HomeRow[] = [];
    // Every row exists while loading so the layout does not jump when data
    // arrives; renderRow shows a skeleton for rows without content yet.
    if (randomItems.length || loading) {
      rows.push({
        key: 'discover',
        title: t('home.random'),
        items: randomItems,
        placeholder: loading && !randomItems.length,
      });
    }
    for (const category of categories) {
      const itemsForCategory =
        categoryRows[String(category.id)] ||
        categoryRows[category.catid] ||
        [];
      rows.push({
        key: `category:${category.catid || category.id}`,
        title: category.name,
        icon: category.icon,
        category,
        items: itemsForCategory,
        placeholder: loading && !itemsForCategory.length,
      });
    }
    // Categories themselves are still loading: keep a couple of anonymous
    // skeleton rows so the page height is roughly stable from the first frame.
    if (loading && !categories.length) {
      rows.push({key: 'skeleton:0', title: '', items: [], placeholder: true});
      rows.push({key: 'skeleton:1', title: '', items: [], placeholder: true});
    }
    return rows;
  }, [categories, categoryRows, loading, randomItems, t]);

  // Debug probe: lets the LAN log show whether the rows UI actually has data
  // when the user reports a stuck "loading recommendations" screen.
  const rowsRenderProbe = useRef('');
  useEffect(() => {
    if (!showRows) return;
    const probe = `${loading}:${randomItems.length}:${homeRows.length}`;
    if (rowsRenderProbe.current === probe) return;
    rowsRenderProbe.current = probe;
    reportDebug('home.rows.render', {
      loading,
      randomItems: randomItems.length,
      rows: homeRows.length,
      rowItems: homeRows.reduce((sum, row) => sum + row.items.length, 0),
    });
  }, [homeRows, loading, randomItems.length, showRows]);

  const styles = useMemo(
    () =>
      StyleSheet.create({
        screen: {
          backgroundColor: colors.background,
          flex: 1,
        },
        toolbar: {
          alignItems: 'center',
          flexDirection: 'row',
          gap: spacing.sm,
          paddingHorizontal: spacing.lg,
          paddingTop: spacing.md,
          paddingBottom: spacing.sm,
        },
        searchInput: {
          backgroundColor: colors.surface,
          borderColor: colors.border,
          borderRadius: 8,
          borderWidth: StyleSheet.hairlineWidth,
          color: colors.text,
          flex: 1,
          fontSize: 15,
          includeFontPadding: false,
          minHeight: 42,
          paddingHorizontal: 12,
          paddingVertical: 0,
          textAlignVertical: 'center',
        },
        searchButton: {
          alignItems: 'center',
          backgroundColor: colors.surface,
          borderColor: colors.border,
          borderRadius: 8,
          borderWidth: StyleSheet.hairlineWidth,
          height: 42,
          justifyContent: 'center',
          width: 42,
        },
        filterButtonActive: {
          backgroundColor: colors.primaryMuted,
          borderColor: colors.primary,
        },
        modeButton: {
          alignItems: 'center',
          backgroundColor: colors.surface,
          borderColor: colors.border,
          borderRadius: 8,
          borderWidth: StyleSheet.hairlineWidth,
          flexDirection: 'row',
          gap: 6,
          minHeight: 42,
          paddingHorizontal: 10,
        },
        modeButtonText: {
          color: colors.text,
          fontSize: 12,
          fontWeight: '800',
        },
        sortRow: {
          flexGrow: 0,
          minHeight: 42,
          paddingBottom: spacing.xs,
        },
        sortRowContent: {
          alignItems: 'center',
          flexDirection: 'row',
          gap: spacing.sm,
          minHeight: 38,
          paddingHorizontal: spacing.lg,
        },
        categoryChip: {
          alignItems: 'center',
          backgroundColor: colors.primaryMuted,
          borderColor: colors.primary,
          borderRadius: 999,
          borderWidth: StyleSheet.hairlineWidth,
          flexDirection: 'row',
          gap: spacing.xs,
          maxWidth: '100%',
          paddingHorizontal: 10,
          paddingVertical: 6,
        },
        categoryChipText: {
          color: colors.primary,
          fontSize: 12,
          fontWeight: '800',
          maxWidth: 220,
        },
        categoryChipClear: {
          color: colors.primary,
          fontSize: 12,
          fontWeight: '900',
        },
        sortChip: {
          backgroundColor: colors.surface,
          borderColor: colors.border,
          borderRadius: 999,
          borderWidth: StyleSheet.hairlineWidth,
          justifyContent: 'center',
          maxWidth: 180,
          minHeight: 32,
          paddingHorizontal: 10,
          paddingVertical: 7,
        },
        sortChipActive: {
          backgroundColor: colors.primaryMuted,
          borderColor: colors.primary,
        },
        sortChipText: {
          color: colors.textMuted,
          fontSize: 12,
          fontWeight: '700',
          lineHeight: 16,
          maxWidth: 160,
        },
        sortChipTextActive: {
          color: colors.primary,
        },
        suggestionsPanel: {
          // Floating dropdown anchored right under the 42dp toolbar row
          // (12 top padding + 42 content + 8 bottom padding): overlays the
          // chips row instead of pushing the whole page down while typing.
          position: 'absolute',
          top: 62,
          left: spacing.lg,
          right: spacing.lg,
          backgroundColor: colors.surface,
          borderColor: colors.border,
          borderRadius: 8,
          borderWidth: StyleSheet.hairlineWidth,
          overflow: 'hidden',
          zIndex: 20,
          elevation: 6,
          shadowColor: '#000',
          shadowOffset: {width: 0, height: 4},
          shadowOpacity: 0.18,
          shadowRadius: 8,
        },
        suggestionsTitle: {
          color: colors.textMuted,
          fontSize: 12,
          fontWeight: '800',
          paddingHorizontal: spacing.md,
          paddingTop: spacing.sm,
          paddingBottom: spacing.xs,
          textTransform: 'uppercase',
        },
        suggestionRow: {
          alignItems: 'center',
          borderTopColor: colors.border,
          borderTopWidth: StyleSheet.hairlineWidth,
          flexDirection: 'row',
          gap: spacing.sm,
          paddingHorizontal: spacing.md,
          paddingVertical: spacing.sm,
        },
        suggestionLabel: {
          color: colors.text,
          flexShrink: 1,
          fontSize: 14,
          fontWeight: '800',
        },
        suggestionValue: {
          color: colors.textMuted,
          flex: 1,
          fontSize: 12,
          textAlign: 'right',
        },
        inlineError: {
          color: colors.danger,
          fontSize: 13,
          paddingHorizontal: spacing.lg,
          paddingBottom: spacing.sm,
        },
        rowsContent: {
          paddingTop: spacing.xs,
          paddingBottom: spacing.lg + 56,
        },
        rowSection: {
          marginBottom: spacing.sm,
        },
        rowHeader: {
          alignItems: 'center',
          flexDirection: 'row',
          gap: spacing.sm,
          paddingHorizontal: spacing.lg,
          marginBottom: spacing.xs,
        },
        sectionIcon: {
          fontSize: 18,
        },
        sectionTitle: {
          color: colors.text,
          flex: 1,
          fontSize: 18,
          fontWeight: '800',
        },
        viewMoreButton: {
          alignItems: 'center',
          flexDirection: 'row',
          gap: 2,
          minHeight: 24,
          paddingLeft: spacing.sm,
        },
        viewMoreText: {
          color: colors.textMuted,
          fontSize: 13,
          fontWeight: '800',
        },
        rowScroller: {
          gap: spacing.md,
          paddingLeft: spacing.lg,
          paddingRight: spacing.lg,
        },
        rowSkeleton: {
          flexDirection: 'row',
          gap: spacing.md,
          paddingHorizontal: spacing.lg,
        },
        skeletonBase: {
          backgroundColor: colors.surfaceMuted,
        },
        skeletonHeaderLine: {
          borderRadius: 999,
          flex: 1,
          height: 16,
        },
        skeletonCard: {
          width: 136,
        },
        skeletonCover: {
          aspectRatio: 0.72,
          backgroundColor: colors.surfaceMuted,
          borderRadius: 8,
        },
        skeletonLine: {
          backgroundColor: colors.surfaceMuted,
          borderRadius: 999,
          height: 12,
          marginTop: spacing.sm,
        },
        skeletonLineShort: {
          width: '64%',
        },
        emptyRowText: {
          color: colors.textMuted,
          fontSize: 13,
          paddingHorizontal: spacing.lg,
        },
        emptyList: {
          flexGrow: 1,
        },
        listContent: {
          flexGrow: 1,
          paddingHorizontal: spacing.lg,
          paddingBottom: spacing.lg + 56,
        },
        column: {
          gap: spacing.md,
        },
        footerText: {
          color: colors.textMuted,
          padding: 16,
          textAlign: 'center',
        },
        sheetHeader: {
          alignItems: 'center',
          flexDirection: 'row',
          gap: spacing.md,
        },
        sheetTitle: {
          color: colors.text,
          flex: 1,
          fontSize: 18,
          fontWeight: '900',
        },
        sheetCloseButton: {
          alignItems: 'center',
          backgroundColor: colors.surfaceMuted,
          borderRadius: 18,
          height: 36,
          justifyContent: 'center',
          width: 36,
        },
        fieldLabel: {
          color: colors.textMuted,
          fontSize: 12,
          fontWeight: '800',
          textTransform: 'uppercase',
        },
        optionGrid: {
          flexDirection: 'row',
          flexWrap: 'wrap',
          gap: spacing.sm,
        },
        optionRow: {
          flexDirection: 'row',
          gap: spacing.sm,
        },
        sheetChip: {
          backgroundColor: colors.surface,
          borderColor: colors.border,
          borderRadius: 999,
          borderWidth: StyleSheet.hairlineWidth,
          paddingHorizontal: 12,
          paddingVertical: 8,
        },
        dateRow: {
          flexDirection: 'row',
          gap: spacing.sm,
        },
        dateField: {
          flex: 1,
          gap: spacing.xs,
        },
        dateInputRow: {
          alignItems: 'center',
          backgroundColor: colors.surfaceMuted,
          borderColor: colors.border,
          borderRadius: 8,
          borderWidth: StyleSheet.hairlineWidth,
          flexDirection: 'row',
          minHeight: 40,
          overflow: 'hidden',
        },
        dateInput: {
          color: colors.text,
          flex: 1,
          fontSize: 14,
          paddingHorizontal: 10,
          paddingVertical: 8,
        },
        datePickerButton: {
          alignItems: 'center',
          alignSelf: 'stretch',
          borderLeftColor: colors.border,
          borderLeftWidth: StyleSheet.hairlineWidth,
          justifyContent: 'center',
          width: 40,
        },
        switchList: {
          borderColor: colors.border,
          borderRadius: 8,
          borderWidth: StyleSheet.hairlineWidth,
          overflow: 'hidden',
        },
        sheetActions: {
          flexDirection: 'row',
          gap: spacing.sm,
          justifyContent: 'flex-end',
        },
        primaryAction: {
          alignItems: 'center',
          backgroundColor: colors.primary,
          borderRadius: 8,
          height: 40,
          justifyContent: 'center',
          paddingHorizontal: spacing.lg,
        },
        primaryActionText: {
          color: colors.white,
          fontSize: 14,
          fontWeight: '900',
        },
        secondaryAction: {
          alignItems: 'center',
          backgroundColor: colors.surface,
          borderColor: colors.borderStrong,
          borderRadius: 8,
          borderWidth: StyleSheet.hairlineWidth,
          height: 40,
          justifyContent: 'center',
          paddingHorizontal: spacing.lg,
        },
        secondaryActionText: {
          color: colors.text,
          fontSize: 14,
          fontWeight: '800',
        },
      }),
    [colors],
  );

  // No full-screen early return for view-mode switches (it would bypass the
  // cross-fade and blink). A submitted search is different: the user explicitly
  // asked for new results, so show an unambiguous full-screen loading instead
  // of leaving stale content on screen while the query runs.
  if (!showRows && loading && !refreshing && !items.length && submittedFilter) {
    return <ScreenState loading title={t('common.searching')} />;
  }

  if (error && !items.length && !showRows) {
    return (
      <ScreenState
        title={t('home.loadFailed')}
        message={error}
        actionLabel={t('common.retry')}
        onAction={() => load(1, 'replace').catch(() => undefined)}
      />
    );
  }

  const renderRow = (row: HomeRow) => {
    const showSkeleton = row.placeholder === true;
    return (
      <View key={row.key} style={styles.rowSection}>
        <View style={styles.rowHeader}>
          {showSkeleton ? (
            // Anonymous placeholder rows have no title yet: show a title bar.
            <SkeletonBlock style={styles.skeletonHeaderLine} />
          ) : (
            <>
              {row.icon ? <Text style={styles.sectionIcon}>{row.icon}</Text> : null}
              <Text numberOfLines={1} style={styles.sectionTitle}>{row.title}</Text>
              {row.category ? (
                <TouchableOpacity
                  accessibilityRole="button"
                  onPress={() => openCategory(row.category as Category)}
                  style={styles.viewMoreButton}>
                  <Text style={styles.viewMoreText}>{t('common.more')}</Text>
                  <ChevronRight color={colors.textMuted} size={16} />
                </TouchableOpacity>
              ) : null}
            </>
          )}
        </View>
        {row.items.length ? (
        <FlatList
          horizontal
          contentContainerStyle={styles.rowScroller}
          data={row.items}
          initialNumToRender={4}
          keyExtractor={item => mediaItemId(item)}
          maxToRenderPerBatch={4}
          renderItem={({item}) => (
            <ArchiveCard
              archive={item}
              variant="row"
              onOpenDetail={() => openDetail(item)}
              onOpenReader={() => openReader(item)}
              onPress={() => openReader(item)}
              onTagPress={applyTagSearch}
              selectable
              selectionMode={selectionMode}
              selected={isTankoubon(item) ? selectedTankoubonIds.has(item.tankoubon_id) : selectedArchiveIds.has(item.arcid)}
              onToggleSelect={(nextSelected) => (isTankoubon(item) ? setTankoubonSelected(item.tankoubon_id, nextSelected) : setArchiveSelected(item.arcid, nextSelected))}
              onLongPress={() => handleCardLongPress(item)}
            />
          )}
          showsHorizontalScrollIndicator={false}
          windowSize={3}
        />
        ) : showSkeleton ? (
          <View style={styles.rowSkeleton}>
            {Array.from({length: 4}).map((_, index) => (
              <View key={index} style={styles.skeletonCard}>
                <SkeletonBlock style={styles.skeletonCover} />
                <SkeletonBlock style={styles.skeletonLine} />
                <SkeletonBlock style={[styles.skeletonLine, styles.skeletonLineShort]} />
              </View>
            ))}
          </View>
        ) : (
          <Text style={styles.emptyRowText}>{t('home.noArchives')}</Text>
        )}
      </View>
    );
  };

  return (
    <View style={[styles.screen, {paddingTop: isOffline ? spacing.md : insets.top, paddingLeft: insets.left, paddingRight: insets.right}]}>
      {/* Anchor for the autocomplete dropdown: absolute positioning inside this
          wrapper keeps the chips row and list from being pushed down while
          typing. */}
      <View>
      <View style={styles.toolbar}>
        <TextInput
          autoCapitalize="none"
          autoCorrect={false}
          onChangeText={setFilter}
          onSubmitEditing={submitSearch}
          placeholder={t('common.search')}
          placeholderTextColor={colors.textMuted}
          returnKeyType="search"
          style={styles.searchInput}
          value={filter}
        />
        <TouchableOpacity
          accessibilityLabel={t('common.search')}
          accessibilityRole="button"
          onPress={submitSearch}
          style={styles.searchButton}>
          <Search color={colors.text} size={18} />
        </TouchableOpacity>
        <TouchableOpacity
          accessibilityLabel={t('common.filter')}
          accessibilityRole="button"
          onPress={openFilters}
          style={[styles.searchButton, hasAdvancedFilters && styles.filterButtonActive]}>
          <SlidersHorizontal color={hasAdvancedFilters ? colors.primary : colors.text} size={18} />
        </TouchableOpacity>
        <TouchableOpacity onPress={cycleViewMode} style={styles.modeButton}>
          <ViewModeIcon mode={viewMode} />
          <Text style={styles.modeButtonText}>{viewModeLabel(viewMode, t)}</Text>
        </TouchableOpacity>
      </View>

      {(suggestions.length > 0 || suggestionsLoading) && filter.trim() ? (
        <View style={styles.suggestionsPanel}>
          <Text style={styles.suggestionsTitle}>
            {suggestionsLoading ? t('common.loading') : t('search.suggestions')}
          </Text>
          {suggestions.map(suggestion => (
            <TouchableOpacity
              accessibilityRole="button"
              key={suggestion.value}
              onPress={() => selectSuggestion(suggestion)}
              style={styles.suggestionRow}>
              <Text numberOfLines={1} style={styles.suggestionLabel}>{suggestion.label}</Text>
              {suggestion.label !== suggestion.value ? (
                <Text numberOfLines={1} style={styles.suggestionValue}>{suggestion.value}</Text>
              ) : null}
            </TouchableOpacity>
          ))}
        </View>
      ) : null}
      </View>

      <ScrollView
        contentContainerStyle={styles.sortRowContent}
        horizontal
        showsHorizontalScrollIndicator={false}
        style={styles.sortRow}>
        <TouchableOpacity
          onPress={showAll}
          style={[
            styles.sortChip,
            !selectedCategory && activeSmartFilterId === null && !submittedFilter && !hasAdvancedFilters && styles.sortChipActive,
          ]}>
          <Text
            style={[
              styles.sortChipText,
              !selectedCategory && activeSmartFilterId === null && !submittedFilter && !hasAdvancedFilters && styles.sortChipTextActive,
            ]}>
            {t('common.all')}
          </Text>
        </TouchableOpacity>
        {smartFilters.map(filterItem => (
          <TouchableOpacity
            key={`smart:${filterItem.id}`}
            onPress={() => applySmartFilter(filterItem)}
            style={[styles.sortChip, activeSmartFilterId === filterItem.id && styles.sortChipActive]}>
            <Text
              numberOfLines={1}
              style={[styles.sortChipText, activeSmartFilterId === filterItem.id && styles.sortChipTextActive]}>
              {smartFilterName(filterItem, language)}
            </Text>
          </TouchableOpacity>
        ))}
        {categories.map(category => (
          <TouchableOpacity
            key={`category:${category.catid || category.id}`}
            onPress={() => openCategory(category)}
            style={[styles.sortChip, selectedCategory?.catid === category.catid && styles.sortChipActive]}>
            <Text
              numberOfLines={1}
              style={[styles.sortChipText, selectedCategory?.catid === category.catid && styles.sortChipTextActive]}>
              {category.icon ? `${category.icon} ` : ''}{category.name}
            </Text>
          </TouchableOpacity>
        ))}
      </ScrollView>

      {error ? <Text style={styles.inlineError}>{error}</Text> : null}

      <CrossFadeView identity={showRows ? 'rows' : 'feed'}>
      {showRows ? (
        <ScrollView
          {...rowsScrollPerf}
          refreshControl={<RefreshControl refreshing={refreshing} onRefresh={refresh} />}
          contentContainerStyle={styles.rowsContent}>
          {homeRows.map(renderRow)}
          {!loading && homeRows.length === 0 ? (
            <ScreenState title={t('home.noCategories')} message={t('home.useAnotherView')} />
          ) : null}
        </ScrollView>
      ) : (
        <FlatList
          {...feedScrollPerf}
          contentContainerStyle={[
            styles.listContent,
            items.length === 0 && styles.emptyList,
          ]}
          data={items}
          extraData={`${itemVariant}|${selectionMode}|${Array.from(selectedArchiveIds).join(',')}|${Array.from(selectedTankoubonIds).join(',')}`}
          key={listLayoutKey}
          keyExtractor={item => mediaItemId(item)}
          numColumns={itemVariant === 'grid' ? 2 : 1}
          columnWrapperStyle={itemVariant === 'grid' ? styles.column : undefined}
          onEndReached={loadMore}
          onEndReachedThreshold={0.5}
          refreshControl={<RefreshControl refreshing={refreshing} onRefresh={refresh} />}
          renderItem={({item}) => {
            const isArchive = !isTankoubon(item);
            const arcid = isArchive ? item.arcid : '';
            return (
            itemVariant === 'tweet' || itemVariant === 'channel' ? (
              <HomeFeedCard
                item={item}
                mode={itemVariant}
                isOffline={isOffline}
                onChanged={refresh}
                onDetailPress={() => openDetail(item)}
                onPress={() => openReader(item)}
                onTagPress={applyTagSearch}
              />
            ) : (
            <ArchiveCard
              archive={item}
              key={mediaItemId(item)}
              variant={itemVariant}
              onOpenDetail={() => openDetail(item)}
              onOpenReader={() => openReader(item)}
              onPress={() => openReader(item)}
              onTagPress={applyTagSearch}
              selectable
              selectionMode={selectionMode}
              selected={isArchive ? selectedArchiveIds.has(arcid) : selectedTankoubonIds.has(item.tankoubon_id)}
              onToggleSelect={(nextSelected) => (isArchive ? setArchiveSelected(arcid, nextSelected) : setTankoubonSelected(item.tankoubon_id, nextSelected))}
              onLongPress={() => handleCardLongPress(item)}
            />
          ));
          }}
          ListEmptyComponent={
            loading ? (
              <ScreenState loading title={t('common.loading')} />
            ) : (
              <ScreenState title={t('home.noArchives')} message={t('home.tryAnotherSearch')} />
            )
          }
          ListFooterComponent={
            loadingMore ? <Text style={styles.footerText}>{t('common.loading')}</Text> : undefined
          }
        />
      )}
      </CrossFadeView>

      {selectionMode ? (
        <BatchActionBar
          visible={selectionMode}
          selectedCount={selectedTotal}
          actions={batchActions}
          onExit={exitSelectionMode}
          t={t}
        />
      ) : null}

      <BatchEditDialog
        visible={batchEditOpen}
        onClose={() => setBatchEditOpen(false)}
        totalSelected={selectedTotal}
        selectedArchiveCount={selectedArchiveCount}
        selectedTankoubonCount={selectedTankoubonCount}
        applying={batchApplying}
        t={t}
        onApply={applyBatchEdit}
      />

      <Drawer
        open={filtersOpen}
        onClose={closeFilters}
        maxHeight="88%"
        showHandle={false}
        backdropColor={effectiveScheme === 'dark' ? 'rgba(0,0,0,0.7)' : 'rgba(255,255,255,0.7)'}
        style={{backgroundColor: colors.surface}}>
        <View style={{padding: spacing.lg, gap: spacing.md}}>
          <View style={styles.sheetHeader}>
            <Text style={styles.sheetTitle}>{t('common.filter')}</Text>
            <TouchableOpacity
              accessibilityLabel={t('common.close')}
              accessibilityRole="button"
              onPress={closeFilters}
              style={styles.sheetCloseButton}>
              <X color={colors.textMuted} size={18} />
            </TouchableOpacity>
          </View>

            <Text style={styles.fieldLabel}>{t('search.sortBy')}</Text>
            <View style={styles.optionGrid}>
              {[
                ['relevance', t('home.relevance')],
                ['lastread', t('home.lastRead')],
                ['created_at', t('home.created')],
                ['release_at', t('home.release')],
                ['updated_at', t('home.updated')],
                ['title', t('home.titleSort')],
                ['pagecount', t('home.pageCount')],
              ].map(([value, label]) => (
                <TouchableOpacity
                  accessibilityRole="button"
                  key={value}
                  onPress={() => setDraftSortby(value)}
                  style={[styles.sheetChip, draftSortby === value && styles.sortChipActive]}>
                  <Text style={[styles.sortChipText, draftSortby === value && styles.sortChipTextActive]}>
                    {label}
                  </Text>
                </TouchableOpacity>
              ))}
            </View>

            <Text style={styles.fieldLabel}>{t('search.sortOrder')}</Text>
            <View style={styles.optionRow}>
              {[
                ['desc', t('search.desc')],
                ['asc', t('search.asc')],
              ].map(([value, label]) => (
                <TouchableOpacity
                  accessibilityRole="button"
                  key={value}
                  onPress={() => setDraftSortOrder(value as 'asc' | 'desc')}
                  style={[styles.sheetChip, draftSortOrder === value && styles.sortChipActive]}>
                  <Text style={[styles.sortChipText, draftSortOrder === value && styles.sortChipTextActive]}>
                    {label}
                  </Text>
                </TouchableOpacity>
              ))}
            </View>

            <View style={styles.dateRow}>
              <View style={styles.dateField}>
                <Text style={styles.fieldLabel}>{t('search.dateFrom')}</Text>
                <View style={styles.dateInputRow}>
                  <TextInput
                    autoCapitalize="none"
                    keyboardType="numbers-and-punctuation"
                    onChangeText={setDraftDateFrom}
                    placeholder="YYYY-MM-DD"
                    placeholderTextColor={colors.textMuted}
                    style={styles.dateInput}
                    value={draftDateFrom}
                  />
                  <TouchableOpacity
                    accessibilityLabel={t('search.dateFrom')}
                    accessibilityRole="button"
                    onPress={() => setDatePickerTarget('from')}
                    style={styles.datePickerButton}>
                    <CalendarDays color={colors.textMuted} size={18} />
                  </TouchableOpacity>
                </View>
              </View>
              <View style={styles.dateField}>
                <Text style={styles.fieldLabel}>{t('search.dateTo')}</Text>
                <View style={styles.dateInputRow}>
                  <TextInput
                    autoCapitalize="none"
                    keyboardType="numbers-and-punctuation"
                    onChangeText={setDraftDateTo}
                    placeholder="YYYY-MM-DD"
                    placeholderTextColor={colors.textMuted}
                    style={styles.dateInput}
                    value={draftDateTo}
                  />
                  <TouchableOpacity
                    accessibilityLabel={t('search.dateTo')}
                    accessibilityRole="button"
                    onPress={() => setDatePickerTarget('to')}
                    style={styles.datePickerButton}>
                    <CalendarDays color={colors.textMuted} size={18} />
                  </TouchableOpacity>
                </View>
              </View>
            </View>

            <View style={styles.switchList}>
              <FilterSwitch label={t('search.newOnly')} value={draftNewOnly} onValueChange={setDraftNewOnly} />
              <FilterSwitch label={t('search.untaggedOnly')} value={draftUntaggedOnly} onValueChange={setDraftUntaggedOnly} />
              <FilterSwitch label={t('search.favoriteOnly')} value={draftFavoriteOnly} onValueChange={setDraftFavoriteOnly} />
              <FilterSwitch label={t('search.groupByTanks')} value={draftGroupByTanks} onValueChange={setDraftGroupByTanks} />
            </View>

            <View style={styles.sheetActions}>
              <TouchableOpacity onPress={resetFilters} style={styles.secondaryAction}>
                <Text style={styles.secondaryActionText}>{t('common.reset')}</Text>
              </TouchableOpacity>
              <TouchableOpacity onPress={applyFilters} style={styles.primaryAction}>
                <Text style={styles.primaryActionText}>{t('common.filter')}</Text>
              </TouchableOpacity>
            </View>
            {datePickerTarget ? (
              <DateTimePicker
                display="default"
                mode="date"
                onChange={onDatePickerChange}
                value={datePickerValue(datePickerTarget)}
              />
            ) : null}
          </View>
      </Drawer>
    </View>
  );
}

function FilterSwitch({
  label,
  onValueChange,
  value,
}: {
  label: string;
  onValueChange: (value: boolean) => void;
  value: boolean;
}) {
  const {colors} = useTheme();
  const styles = useMemo(
    () =>
      StyleSheet.create({
        switchRow: {
          alignItems: 'center',
          backgroundColor: colors.surface,
          borderBottomColor: colors.border,
          borderBottomWidth: StyleSheet.hairlineWidth,
          flexDirection: 'row',
          minHeight: 48,
          paddingHorizontal: spacing.md,
        },
        switchLabel: {
          color: colors.text,
          flex: 1,
          fontSize: 15,
          fontWeight: '800',
        },
      }),
    [colors],
  );

  return (
    <View style={styles.switchRow}>
      <Text style={styles.switchLabel}>{label}</Text>
      <FluentSwitch
        onValueChange={onValueChange}
        value={value}
      />
    </View>
  );
}

/** One grey block of a loading placeholder, pulsing softly. */
function SkeletonBlock({style}: {style?: StyleProp<ViewStyle>}) {
  const opacity = useSharedValue(0.45);
  useEffect(() => {
    opacity.value = withRepeat(
      withSequence(
        withTiming(0.9, {duration: 700, easing: Easing.inOut(Easing.quad)}),
        withTiming(0.45, {duration: 700, easing: Easing.inOut(Easing.quad)}),
      ),
      -1,
    );
    return () => cancelAnimation(opacity);
  }, [opacity]);
  const animatedStyle = useAnimatedStyle(() => ({opacity: opacity.value}));
  return <Animated.View style={[skeletonStyles.base, style, animatedStyle]} />;
}

const skeletonStyles = StyleSheet.create({
  base: {
    backgroundColor: 'rgba(128,128,128,0.24)',
  },
});
