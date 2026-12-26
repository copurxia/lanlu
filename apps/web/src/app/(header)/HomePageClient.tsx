import { clientOnly } from '@solidjs/web';
import { loadChunkWithRecovery } from '@/lib/utils/chunk-load-recovery';
import { For, Show, createMemo, createSignal, createTrackedEffect, onSettled, untrack } from 'solid-js';
import { Skeleton } from '@/components/ui/skeleton';
import { ArchiveService } from '@/lib/services/archive-service';
import { CategoryService, type Category } from '@/lib/services/category-service';
import { SourceLibraryService, sourceLibraryItemToArchive } from '@/lib/services/source-library-service';
import { RecommendationService } from '@/lib/services/recommendation-service';
import { Archive, type SearchParams } from '@/types/archive';
import { Tankoubon } from '@/types/tankoubon';
import { appEvents, AppEvents } from '@/lib/utils/events';
import {
  clearHomeRandomRecommendationsCache,
  getCachedHomeRandomRecommendations,
  getHomeRandomRecommendationsCacheGeneration,
  setCachedHomeRandomRecommendations,
} from '@/lib/utils/home-random-cache';
import { useLanguage } from '@/contexts/LanguageContext';
import { useGridColumnCount, useWindowSize } from '@/hooks/common-hooks';
import { useHomeSelection } from '@/hooks/use-home-selection';
import { useNavigate, useLocation } from '@solidjs/router';
import { logger } from '@/lib/utils/logger';
import {
  DEFAULT_HOME_VIEW_MODE,
  DEFAULT_SEARCH_SORT_BY,
  HOME_VIEW_MODE_STORAGE_KEY,
  type HomeViewMode,
  normalizeHomeViewMode,
  normalizeSearchSortBy,
} from '@/lib/utils/constants';
import type { RecommendationItemType } from '@/types/recommendation';
import { HomeFilterDialog, type HomeSearchFormParams } from '@/components/home/HomeFilterDialog';
import { HomeRandomSection } from '@/components/home/HomeRandomSection';
import { HomeCategoryRowsSection } from '@/components/home/HomeCategoryRowsSection';
import { HomeArchiveFeedSection } from '@/components/home/HomeArchiveFeedSection';
import {
  buildHomeUrl,
  computeHomeSkeletonMetrics,
  getStoredHomeViewMode,
  isAbortLikeError,
  mergeHomeArchiveItems,
  resolveHomeViewSurface,
  type HomeViewSurface,
} from '@/components/home/home-page-utils';

function HomeSidebarNavFallback() {
  return (
    <div class="space-y-6 px-4 pb-4">
      <For each={Array.from({ length: 8 })}>
        {() => (
          <div class="flex items-center gap-3 rounded-lg px-3 py-2">
            <Skeleton class="h-4 w-4 rounded-sm" />
            <Skeleton class="h-4 flex-1" />
          </div>
        )}
      </For>
    </div>
  );
}

const AppSidebarNav = clientOnly(
  () => loadChunkWithRecovery(() => import('@/components/layout/AppSidebarNav')),
  {
    export: 'AppSidebarNav',
    lazy: true,
  }
);

const HomeBatchActionBar = clientOnly(
  () => loadChunkWithRecovery(() => import('@/components/home/HomeBatchActionBar')),
  {
    export: 'HomeBatchActionBar',
    lazy: true,
  }
);

const MobileBottomNav = clientOnly(
  () => loadChunkWithRecovery(() => import('@/components/layout/MobileBottomNav')),
  {
    export: 'MobileBottomNav',
    lazy: true,
  }
);

type HomeFetchInput = {
  page: number;
  sortBy: string;
  sortOrder: string;
  searchQuery: string;
  newonly: boolean;
  untaggedonly: boolean;
  favoriteonly: boolean;
  dateFrom: string;
  dateTo: string;
  groupByTanks: boolean;
  categoryId: string;
  language: string;
};

function HomePageContent() {
  const languageContext = useLanguage();
  const { t } = languageContext;
  const location = useLocation();
  const searchParams = () => new URLSearchParams(location.search);
  const navigate = useNavigate();
  const gridColumnCount = useGridColumnCount();
  const windowSize = useWindowSize();
  const pageSize = 20;
  const language = () => languageContext.language;
  const categoryRowSize = createMemo(() => Math.max(8, gridColumnCount() * 2));
  const initialRandomKey = untrack(() => `${categoryRowSize()}:${language()}`);
  const randomKey = createMemo(() => `${categoryRowSize()}:${language()}`);
  const mainScrollRef = { current: null as HTMLElement | null };
  const [scrollRootEl, setScrollRootEl] = createSignal<HTMLElement | null>(null);
  const [masonrySentinelEl, setMasonrySentinelEl] = createSignal<HTMLDivElement | null>(null);
  let lastPage: number | null = null;
  let lastRandomKey: string | null = null;
  let archivesAbortController: AbortController | null = null;
  let archivesRequestId = 0;
  let categoryRowsRequestId = 0;
  let randomRequestId = 0;

  // --- URL params ---
  const urlQuery = createMemo(() => searchParams().get('q') || '');
  const urlSortBy = createMemo(() => normalizeSearchSortBy(searchParams().get('sortby'), urlQuery() ? 'relevance' : DEFAULT_SEARCH_SORT_BY));
  const urlSortOrder = createMemo(() => searchParams().get('order') || 'desc');
  const urlNewonly = createMemo(() => searchParams().get('newonly') === 'true');
  const urlUntaggedonly = createMemo(() => searchParams().get('untaggedonly') === 'true');
  const urlFavoriteonly = createMemo(() => searchParams().get('favoriteonly') === 'true');
  const urlDateFrom = createMemo(() => searchParams().get('date_from') || '');
  const urlDateTo = createMemo(() => searchParams().get('date_to') || '');
  const urlGroupByTanks = createMemo(() => searchParams().get('groupby_tanks') !== 'false');
  const urlCategoryId = createMemo(() => searchParams().get('category_id') || 'all');
  const urlPage = createMemo(() => parseInt(searchParams().get('page') || '0', 10));

  // --- Filter state ---
  const [homeViewMode, setHomeViewMode] = createSignal<HomeViewMode>(DEFAULT_HOME_VIEW_MODE);
  const [isInitialized, setIsInitialized] = createSignal(false);
  const [filterDialogOpen, setFilterDialogOpen] = createSignal(false);
  const [searchQuery, setSearchQuery] = createSignal('');
  const [sortBy, setSortBy] = createSignal(DEFAULT_SEARCH_SORT_BY);
  const [sortOrder, setSortOrder] = createSignal('desc');
  const [newonly, setNewonly] = createSignal(false);
  const [untaggedonly, setUntaggedonly] = createSignal(false);
  const [favoriteonly, setFavoriteonly] = createSignal(false);
  const [dateFrom, setDateFrom] = createSignal('');
  const [dateTo, setDateTo] = createSignal('');
  const [groupByTanks, setGroupByTanks] = createSignal(true);
  const [categoryId, setCategoryId] = createSignal<string>('all');

  // --- Data state ---
  const [archives, setArchives] = createSignal<Array<Archive | Tankoubon>>([]);
  const cachedRandomArchives =
    typeof window !== 'undefined' ? getCachedHomeRandomRecommendations(initialRandomKey) : undefined;
  const [randomArchives, setRandomArchives] = createSignal<Array<Archive | Tankoubon>>(cachedRandomArchives ?? []);
  const [loading, setLoading] = createSignal(true);
  const [autoLoadingMore, setAutoLoadingMore] = createSignal(false);
  const [randomLoading, setRandomLoading] = createSignal(!cachedRandomArchives);
  const [currentPage, setCurrentPage] = createSignal(0);
  const [totalPages, setTotalPages] = createSignal(0);
  const [totalRecords, setTotalRecords] = createSignal(0);
  const [categories, setCategories] = createSignal<Category[]>([]);
  const [categoriesLoading, setCategoriesLoading] = createSignal(true);
  const [categoryRows, setCategoryRows] = createSignal<Record<string, (Archive | Tankoubon)[]>>({});
  const [categoryRowsLoading, setCategoryRowsLoading] = createSignal(true);
  const [categoryRowsRefreshKey, setCategoryRowsRefreshKey] = createSignal(0);

  // --- Selection (extracted hook) ---
  const selection = useHomeSelection({
    get archives() {
      return archives();
    },
    get randomArchives() {
      return randomArchives();
    },
    get categoryRows() {
      return categoryRows();
    },
  });
  const { clearSelection, loadMetadataPlugins } = selection;

  // Derived filter values
  const effectiveCategoryId = createMemo(() => searchQuery() ? 'all' : categoryId());
  const centeredFeedClassName = createMemo(() =>
    homeViewMode() === 'tweet' || homeViewMode() === 'channel'
      ? 'mx-auto w-full max-w-2xl'
      : homeViewMode() === 'list'
        ? 'mx-auto w-full max-w-6xl'
        : '',
  );

  const fetchInput = createMemo<HomeFetchInput>(() => ({
    page: currentPage(),
    sortBy: sortBy(),
    sortOrder: sortOrder(),
    searchQuery: searchQuery(),
    newonly: newonly(),
    untaggedonly: untaggedonly(),
    favoriteonly: favoriteonly(),
    dateFrom: dateFrom(),
    dateTo: dateTo(),
    groupByTanks: groupByTanks(),
    categoryId: effectiveCategoryId(),
    language: language(),
  }));
  const debouncedFetchInput = fetchInput;
  const buildFeedFetchKey = (input: HomeFetchInput) => JSON.stringify(input);
  let lastFeedFetchKey: string | null = null;

  const isSearchMode = createMemo(() => Boolean(searchQuery()));
  const isHomeLanding = createMemo(() => !isSearchMode() && categoryId() === 'all');
  const homeViewSurface = createMemo<HomeViewSurface>(() => isSearchMode() ? 'archive-feed-continuous' : resolveHomeViewSurface(homeViewMode(), isHomeLanding()));
  const showCategoryRowsView = createMemo(() => isHomeLanding() && homeViewMode() === 'category-rows');
  const showArchiveFeed = createMemo(() => !showCategoryRowsView());
  const isContinuousFeed = createMemo(() => homeViewSurface() === 'archive-feed-continuous');
  const hasMoreFeedPages = createMemo(() => totalPages() > 0 && currentPage() + 1 < totalPages());

  // --- Data fetching ---
  const fetchArchives = async (
    input: HomeFetchInput,
    options?: { append?: boolean }
  ) => {
    const requestId = (archivesRequestId += 1);
    archivesAbortController?.abort();
    const controller = new AbortController();
    archivesAbortController = controller;
    const append = options?.append === true;

    try {
      setLoading(true);
      const params: SearchParams = {
        page: input.page + 1,
        pageSize,
        sortby: input.sortBy,
        order: input.sortOrder,
        groupby_tanks: input.groupByTanks,
        lang: input.language,
      };
      if (input.searchQuery) params.filter = input.searchQuery;
      if (input.newonly) params.newonly = true;
      if (input.untaggedonly) params.untaggedonly = true;
      if (input.favoriteonly) params.favoriteonly = true;
      if (input.dateFrom) params.date_from = input.dateFrom;
      if (input.dateTo) params.date_to = input.dateTo;
      if (input.categoryId && input.categoryId !== 'all') params.category_id = input.categoryId;

      const result = await ArchiveService.search(params, { signal: controller.signal });
      if (requestId !== archivesRequestId) return;
      const allowSourceLibraryMerge =
        input.page === 0 &&
        !input.searchQuery &&
        !input.favoriteonly &&
        !input.newonly &&
        !input.untaggedonly &&
        !input.dateFrom &&
        !input.dateTo &&
        Boolean(input.categoryId) &&
        input.categoryId !== 'all';
      let mergedSourceItems: Archive[] = [];
      if (allowSourceLibraryMerge) {
        const libraryItems = await SourceLibraryService.list(input.categoryId, { signal: controller.signal });
        if (requestId !== archivesRequestId) return;
        mergedSourceItems = libraryItems
          .filter((item) => item.kind === 'archive')
          .map((item) => sourceLibraryItemToArchive(item));
      }
      if (requestId !== archivesRequestId) return;
      const data: (Archive | Tankoubon)[] = [...mergedSourceItems, ...result.data];
      const totalRecordsAdjusted = result.recordsTotal;

      if (requestId !== archivesRequestId) return;
      setArchives((current) => (append ? mergeHomeArchiveItems(current, data) : data));
      setTotalRecords(totalRecordsAdjusted);
      setTotalPages(Math.ceil(totalRecordsAdjusted / pageSize));
    } catch (error) {
      if (isAbortLikeError(error)) return;
      lastFeedFetchKey = null;
      logger.apiError('fetch archives', error);
    } finally {
      if (requestId === archivesRequestId) {
        setLoading(false);
        setAutoLoadingMore(false);
      }
    }
  };

  const fetchRandomArchives = async (options?: { force?: boolean }) => {
    const key = randomKey();
    const rowSize = categoryRowSize();
    const langValue = language();
    if (typeof window !== 'undefined' && !options?.force) {
      const cached = getCachedHomeRandomRecommendations(key);
      if (cached) {
        setRandomArchives(cached);
        setRandomLoading(false);
        return;
      }
    }
    const requestId = (randomRequestId += 1);
    const cacheGeneration = getHomeRandomRecommendationsCacheGeneration();
    try {
      setRandomLoading(true);
      const discovered = await RecommendationService.getDiscover({ count: rowSize, lang: langValue });
      if (requestId !== randomRequestId) return;
      setRandomArchives(discovered);
      if (typeof window !== 'undefined' && cacheGeneration === getHomeRandomRecommendationsCacheGeneration()) {
        setCachedHomeRandomRecommendations(key, discovered);
      }
    } catch (error) {
      logger.apiError('fetch random archives', error);
      if (requestId !== randomRequestId) return;
      setRandomArchives([]);
    } finally {
      if (requestId === randomRequestId) setRandomLoading(false);
    }
  };

  const trackDiscoverOpenReader = async (itemType: RecommendationItemType, itemId: string) => {
    try {
      await RecommendationService.recordInteraction({ scene: 'discover', item_type: itemType, item_id: itemId, interaction_type: 'open_reader' });
    } catch (error) {
      logger.apiError('track discover open_reader', error);
    }
  };

  const trackDiscoverFavorite = async (itemType: RecommendationItemType, itemId: string) => {
    try {
      await RecommendationService.recordInteraction({ scene: 'discover', item_type: itemType, item_id: itemId, interaction_type: 'favorite' });
    } catch (error) {
      logger.apiError('track discover favorite', error);
    }
  };

  // Cancel in-flight list request on unmount.
  onSettled(() => {
    return () => archivesAbortController?.abort();
  });

  // Init from URL params
  createTrackedEffect(() => {
    const query = urlQuery();
    const sortByValue = urlSortBy();
    const sortOrderValue = urlSortOrder();
    const newonlyValue = urlNewonly();
    const untaggedonlyValue = urlUntaggedonly();
    const favoriteonlyValue = urlFavoriteonly();
    const dateFromValue = urlDateFrom();
    const dateToValue = urlDateTo();
    const groupByTanksValue = urlGroupByTanks();
    const categoryIdValue = urlCategoryId();
    const pageValue = urlPage();

    setSearchQuery(query);
    if (sortByValue) setSortBy(sortByValue);
    if (sortOrderValue) setSortOrder(sortOrderValue);
    setNewonly(newonlyValue);
    setUntaggedonly(untaggedonlyValue);
    setFavoriteonly(favoriteonlyValue);
    setDateFrom(dateFromValue);
    setDateTo(dateToValue);
    setGroupByTanks(groupByTanksValue);
    setCategoryId(query ? 'all' : categoryIdValue);
    setCurrentPage(Number.isFinite(pageValue) && pageValue > 0 ? pageValue : 0);
    setIsInitialized(true);
  });

  onSettled(() => {
    setHomeViewMode(getStoredHomeViewMode());
  });

  createTrackedEffect(() => {
    if (!isInitialized()) return;
    if (!showArchiveFeed() || isContinuousFeed()) return;
    const pageValue = urlPage();
    setCurrentPage(Number.isFinite(pageValue) && pageValue > 0 ? pageValue : 0);
  });

  // Home view mode change listener
  onSettled(() => {
    const handleHomeViewModeChange = (nextMode?: HomeViewMode) => {
      const normalized = normalizeHomeViewMode(nextMode);
      const previousSurface = homeViewSurface();
      const nextSurface = resolveHomeViewSurface(normalized, isHomeLanding());

      setHomeViewMode(normalized);
      setAutoLoadingMore(false);

      if (previousSurface !== nextSurface) {
        if (nextSurface === 'home-category-rows') {
          if (loading()) {
            archivesAbortController?.abort();
            setArchives([]);
            lastFeedFetchKey = null;
          }
          setCurrentPage(0);
          setLoading(false);
        } else {
          const nextPage = nextSurface === 'archive-feed-paged' && normalized === 'list' ? urlPage() : 0;
          const canReuseFirstPage =
            currentPage() === 0 &&
            nextPage === 0 &&
            archives().length > 0 &&
            lastFeedFetchKey === buildFeedFetchKey(fetchInput());
          if (canReuseFirstPage) {
            // Switching between feed layouts reuses the loaded first page;
            // no need to clear data or issue another identical request.
            setLoading(false);
          } else {
            setLoading(true);
            setArchives([]);
            setCurrentPage(nextPage);
            lastFeedFetchKey = null;
          }
        }
      }

      if (typeof window !== 'undefined') {
        window.localStorage.setItem(HOME_VIEW_MODE_STORAGE_KEY, normalized);
      }
    };
    appEvents.on(AppEvents.HOME_VIEW_MODE_CHANGE, handleHomeViewModeChange);
    return () => appEvents.off(AppEvents.HOME_VIEW_MODE_CHANGE, handleHomeViewModeChange);
  });

  // Online source library changes refresh category rows / active category feed.
  onSettled(() => {
    const handleSourceLibraryChanged = () => {
      setCategoryRowsRefreshKey((prev) => prev + 1);
      if (!showArchiveFeed()) {
        lastFeedFetchKey = null;
        return;
      }
      if (
        !searchQuery() &&
        categoryId() !== 'all' &&
        currentPage() === 0
      ) {
        const nextInput = { ...fetchInput(), page: 0 };
        lastFeedFetchKey = buildFeedFetchKey(nextInput);
        void fetchArchives(nextInput, { append: false });
      }
    };
    appEvents.on(AppEvents.SOURCE_LIBRARY_CHANGED, handleSourceLibraryChanged);
    return () => appEvents.off(AppEvents.SOURCE_LIBRARY_CHANGED, handleSourceLibraryChanged);
  });

  // Sync state to URL
  createTrackedEffect(() => {
    if (!isInitialized()) return;
    const query = searchQuery();
    const sortByValue = sortBy();
    const sortOrderValue = sortOrder();
    const newonlyValue = newonly();
    const untaggedonlyValue = untaggedonly();
    const favoriteonlyValue = favoriteonly();
    const dateFromValue = dateFrom();
    const dateToValue = dateTo();
    const groupByTanksValue = groupByTanks();
    const categoryIdValue = categoryId();
    const pageValue = currentPage();
    const continuous = isContinuousFeed();
    const {
      query: urlQueryValue,
      sortBy: urlSortByValue,
      sortOrder: urlSortOrderValue,
      newonly: urlNewonlyValue,
      untaggedonly: urlUntaggedonlyValue,
      favoriteonly: urlFavoriteonlyValue,
      dateFrom: urlDateFromValue,
      dateTo: urlDateToValue,
      groupByTanks: urlGroupByTanksValue,
      categoryId: urlCategoryIdValue,
      page: urlPageValue,
    } = untrack(() => ({
      query: urlQuery(),
      sortBy: urlSortBy(),
      sortOrder: urlSortOrder(),
      newonly: urlNewonly(),
      untaggedonly: urlUntaggedonly(),
      favoriteonly: urlFavoriteonly(),
      dateFrom: urlDateFrom(),
      dateTo: urlDateTo(),
      groupByTanks: urlGroupByTanks(),
      categoryId: urlCategoryId(),
      page: urlPage(),
    }));

    const urlStateSynced =
      query === urlQueryValue &&
      sortByValue === urlSortByValue &&
      sortOrderValue === urlSortOrderValue &&
      newonlyValue === urlNewonlyValue &&
      untaggedonlyValue === urlUntaggedonlyValue &&
      favoriteonlyValue === urlFavoriteonlyValue &&
      dateFromValue === urlDateFromValue &&
      dateToValue === urlDateToValue &&
      groupByTanksValue === urlGroupByTanksValue &&
      (query ? 'all' : categoryIdValue) === (urlQueryValue ? 'all' : urlCategoryIdValue) &&
      pageValue === urlPageValue;
    if (urlStateSynced) return;

    const newUrl = buildHomeUrl({
      query,
      sortBy: sortByValue,
      sortOrder: sortOrderValue,
      newonly: newonlyValue,
      untaggedonly: untaggedonlyValue,
      favoriteonly: favoriteonlyValue,
      dateFrom: dateFromValue,
      dateTo: dateToValue,
      groupByTanks: groupByTanksValue,
      categoryId: categoryIdValue,
      page: pageValue,
      continuous,
    });
    if (typeof window !== 'undefined') {
      const currentUrl = `${window.location.pathname}${window.location.search}`;
      if (currentUrl !== newUrl) navigate(newUrl, { replace: true });
      return;
    }
    navigate(newUrl, { replace: true });
  });

  // Fetch archives on filter change
  createTrackedEffect(() => {
    const input = debouncedFetchInput();
    const initialized = isInitialized();
    const showFeed = showArchiveFeed();
    const continuous = isContinuousFeed();
    if (typeof window === 'undefined' || !initialized || !showFeed) return;
    const key = buildFeedFetchKey(input);
    if (key === lastFeedFetchKey) return;
    lastFeedFetchKey = key;
    fetchArchives(input, {
      append: continuous && input.page > 0,
    });
  });

  createTrackedEffect(() => {
    if (!isInitialized()) return;
    if (!showArchiveFeed()) setLoading(false);
  });

  // Load metadata plugins when batch edit opens
  createTrackedEffect(() => {
    if (!selection.batchEditOpen) return;
    loadMetadataPlugins();
  });

  // Random recommendations for category-rows view
  createTrackedEffect(() => {
    if (typeof window === 'undefined' || !isInitialized()) return;
    if (!showCategoryRowsView()) return;
    const key = randomKey();
    if (lastRandomKey === key) return;
    lastRandomKey = key;
    const cached = getCachedHomeRandomRecommendations(key);
    if (cached) {
      setRandomArchives(cached);
      setRandomLoading(false);
      return;
    }
    setRandomArchives([]);
    fetchRandomArchives();
  });

  // Event listeners: upload completed, archives refresh, search reset
  const refreshAllData = () => {
    const input = fetchInput();
    if (showArchiveFeed()) {
      if (isContinuousFeed()) {
        setAutoLoadingMore(false);
        setArchives([]);
        setCurrentPage(0);
        if (input.page === 0) {
          const nextInput = { ...input, page: 0 };
          lastFeedFetchKey = buildFeedFetchKey(nextInput);
          fetchArchives(nextInput, { append: false });
        }
      } else {
        lastFeedFetchKey = buildFeedFetchKey(input);
        fetchArchives(input, { append: false });
      }
    } else {
      lastFeedFetchKey = null;
      setArchives([]);
      setCategoryRowsRefreshKey((prev) => prev + 1);
    }
    if (!searchQuery() && homeViewMode() === 'category-rows') fetchRandomArchives({ force: true });
  };

  onSettled(() => {
    const handleSearchReset = () => {
      setSearchQuery('');
      setSortBy(DEFAULT_SEARCH_SORT_BY);
      setSortOrder('desc');
      setNewonly(false);
      setUntaggedonly(false);
      setFavoriteonly(false);
      setDateFrom('');
      setDateTo('');
      setGroupByTanks(true);
      setCurrentPage(0);
    };
    appEvents.on(AppEvents.UPLOAD_COMPLETED, refreshAllData);
    appEvents.on(AppEvents.ARCHIVES_REFRESH, refreshAllData);
    appEvents.on(AppEvents.SEARCH_RESET, handleSearchReset);
    return () => {
      appEvents.off(AppEvents.UPLOAD_COMPLETED, refreshAllData);
      appEvents.off(AppEvents.ARCHIVES_REFRESH, refreshAllData);
      appEvents.off(AppEvents.SEARCH_RESET, handleSearchReset);
    };
  });

  // Load categories
  let categoriesRequestId = 0;
  const loadCategories = async () => {
    if (typeof window === 'undefined') return;
    const requestId = (categoriesRequestId += 1);
    try {
      setCategoriesLoading(true);
      const cats = await CategoryService.getAllCategories();
      if (requestId !== categoriesRequestId) return;
      setCategories(cats);
    } catch (error) {
      if (requestId === categoriesRequestId) logger.apiError('fetch categories', error);
    } finally {
      if (requestId === categoriesRequestId) setCategoriesLoading(false);
    }
  };
  onSettled(() => {
    void loadCategories();
  });

  // Category mutations invalidate cached recommendations and home rows.
  onSettled(() => {
    const handleCategoriesChanged = () => {
      clearHomeRandomRecommendationsCache();
      lastRandomKey = null;
      lastFeedFetchKey = null;
      void loadCategories();
      setCategoryRowsRefreshKey((prev) => prev + 1);
      if (!searchQuery() && homeViewMode() === 'category-rows') {
        void fetchRandomArchives({ force: true });
      }
    };
    appEvents.on(AppEvents.CATEGORIES_CHANGED, handleCategoriesChanged);
    return () => appEvents.off(AppEvents.CATEGORIES_CHANGED, handleCategoriesChanged);
  });

  // Filter dialog
  onSettled(() => {
    const handleFilterOpen = () => setFilterDialogOpen(true);
    appEvents.on(AppEvents.FILTER_OPEN, handleFilterOpen);
    return () => appEvents.off(AppEvents.FILTER_OPEN, handleFilterOpen);
  });

  const handleSearch = (params: HomeSearchFormParams) => {
    const hasQueryParam = typeof params.query === 'string';
    if (hasQueryParam) {
      setSearchQuery(params.query ?? '');
      if (params.query) setCategoryId('all');
    }
    if (params.sortBy) {
      setSortBy(normalizeSearchSortBy(params.sortBy, DEFAULT_SEARCH_SORT_BY));
    } else if (params.query) {
      setSortBy('relevance');
    }
    if (params.sortOrder) setSortOrder(params.sortOrder);
    if (typeof params.dateFrom === 'string') setDateFrom(params.dateFrom);
    if (typeof params.dateTo === 'string') setDateTo(params.dateTo);
    if (typeof params.newonly === 'boolean') setNewonly(params.newonly);
    if (typeof params.untaggedonly === 'boolean') setUntaggedonly(params.untaggedonly);
    if (typeof params.favoriteonly === 'boolean') setFavoriteonly(params.favoriteonly);
    if (typeof params.groupby_tanks === 'boolean') setGroupByTanks(params.groupby_tanks);
    if (!params.query && 'category_id' in params) setCategoryId(params.category_id || 'all');
    setCurrentPage(0);
    setFilterDialogOpen(false);
  };

  const enabledCategories = createMemo(() => {
    return categories()
      .filter((category) => category.enabled)
      .sort((a, b) => {
        if (a.sort_order !== b.sort_order) return a.sort_order - b.sort_order;
        return a.name.localeCompare(b.name);
      });
  });

  // Category rows
  let lastCategoryRowsKey: string | null = null;
  createTrackedEffect(() => {
    if (!showCategoryRowsView()) {
      setCategoryRowsLoading(false);
      return;
    }
    if (categoriesLoading()) {
      setCategoryRowsLoading(true);
      return;
    }
    const activeCategories = enabledCategories();
    if (activeCategories.length === 0) {
      setCategoryRows({});
      setCategoryRowsLoading(false);
      lastCategoryRowsKey = null;
      return;
    }
    const rowSize = categoryRowSize();
    const sortByValue = sortBy();
    const sortOrderValue = sortOrder();
    const groupByTanksValue = groupByTanks();
    const langValue = language();
    const newonlyValue = newonly();
    const untaggedonlyValue = untaggedonly();
    const favoriteonlyValue = favoriteonly();
    const dateFromValue = dateFrom();
    const dateToValue = dateTo();
    const refreshKey = categoryRowsRefreshKey();
    const categoryIds = activeCategories.map((c) => String(c.id || '').trim()).filter(Boolean);
    const rowsKey = JSON.stringify({
      categoryIds,
      rowSize,
      sortByValue,
      sortOrderValue,
      groupByTanksValue,
      langValue,
      newonlyValue,
      untaggedonlyValue,
      favoriteonlyValue,
      dateFromValue,
      dateToValue,
      refreshKey,
    });
    if (rowsKey === lastCategoryRowsKey) {
      setCategoryRowsLoading(false);
      return;
    }
    lastCategoryRowsKey = rowsKey;

    const requestId = (categoryRowsRequestId += 1);
    let cancelled = false;
    let completed = false;

    const loadCategoryRows = async () => {
      setCategoryRowsLoading(true);
      const rowData: Record<string, (Archive | Tankoubon)[]> = {};
      const categoryIds = activeCategories.map((c) => String(c.id || '').trim()).filter(Boolean);
      try {
        for (const cid of categoryIds) rowData[cid] = [];
        if (categoryIds.length > 0) {
          const params: SearchParams = {
            page: 1, pageSize: rowSize, sortby: sortByValue, order: sortOrderValue,
            groupby_tanks: groupByTanksValue, lang: langValue, category_ids: categoryIds.join(','), aggregate_by: 'category',
          };
          if (newonlyValue) params.newonly = true;
          if (untaggedonlyValue) params.untaggedonly = true;
          if (favoriteonlyValue) params.favoriteonly = true;
          if (dateFromValue) params.date_from = dateFromValue;
          if (dateToValue) params.date_to = dateToValue;
          const result = await ArchiveService.search(params);
          for (const group of result.groups ?? []) {
            if (!group.category_id) continue;
            rowData[group.category_id] = group.data || [];
          }
        }
        const allowSourceMerge =
          !favoriteonlyValue &&
          !newonlyValue &&
          !untaggedonlyValue &&
          !dateFromValue &&
          !dateToValue;
        if (allowSourceMerge && categoryIds.length > 0) {
          const libraryItems = await SourceLibraryService.list(undefined);
          if (cancelled || requestId !== categoryRowsRequestId) return;
          const sourceItemsByCategory = new Map<string, Archive[]>();
          for (const item of libraryItems) {
            if (item.kind !== 'archive') continue;
            const key = String(item.category_id);
            const list = sourceItemsByCategory.get(key) ?? [];
            list.push(sourceLibraryItemToArchive(item));
            sourceItemsByCategory.set(key, list);
          }
          for (const cid of categoryIds) {
            const sourceItems = sourceItemsByCategory.get(cid);
            if (sourceItems && sourceItems.length > 0) {
              rowData[cid] = [...sourceItems, ...(rowData[cid] || [])].slice(0, rowSize);
            }
          }
        }
      } catch (error) {
        logger.apiError('fetch category rows aggregate', error);
        if (!cancelled && requestId === categoryRowsRequestId) {
          lastCategoryRowsKey = null;
        }
      }
      if (cancelled || requestId !== categoryRowsRequestId) return;
      setCategoryRows(rowData);
      setCategoryRowsLoading(false);
      completed = true;
    };
    loadCategoryRows();
    return () => {
      cancelled = true;
      if (!completed && requestId === categoryRowsRequestId) {
        lastCategoryRowsKey = null;
      }
    };
  });

  const buildCategoryUrl = (nextCategoryId: string) => {
    return buildHomeUrl(
      {
        query: searchQuery(),
        sortBy: sortBy(),
        sortOrder: sortOrder(),
        newonly: newonly(),
        untaggedonly: untaggedonly(),
        favoriteonly: favoriteonly(),
        dateFrom: dateFrom(),
        dateTo: dateTo(),
        groupByTanks: groupByTanks(),
        categoryId: categoryId(),
        page: 0,
        continuous: false,
      },
      nextCategoryId
    );
  };

  // Clear selection on filter/view change
  createTrackedEffect(() => {
    void [
      categoryId(),
      searchQuery(),
      sortBy(),
      sortOrder(),
      newonly(),
      untaggedonly(),
      favoriteonly(),
      dateFrom(),
      dateTo(),
      groupByTanks(),
      homeViewMode(),
    ];
    clearSelection();
  });

  createTrackedEffect(() => {
    const continuous = isContinuousFeed();
    void currentPage();
    if (continuous) return;
    clearSelection();
  });

  // Scroll to top on page change
  createTrackedEffect(() => {
    const pageValue = currentPage();
    const continuous = isContinuousFeed();
    if (!isInitialized() || continuous) return;
    const prev = lastPage;
    lastPage = pageValue;
    if (prev === null || prev === pageValue) return;
    const reduceMotion =
      typeof window !== 'undefined' &&
      typeof window.matchMedia === 'function' &&
      window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    mainScrollRef.current?.scrollTo({ top: 0, behavior: reduceMotion ? 'auto' : 'smooth' });
  });

  const statsText = createMemo(() => t('home.archivesCount')
    .replace('{count}', String(totalRecords()))
    .replace('{page}', String(currentPage() + 1))
    .replace('{totalPages}', String(totalPages())));
  const categoryRowSkeletonCount = createMemo(() => Math.min(6, categoryRowSize()));
  const skeletonMetrics = createMemo(() => computeHomeSkeletonMetrics(windowSize.width || 1280));

  // Infinite scroll observer
  createTrackedEffect(() => {
    const continuous = isContinuousFeed();
    const loadingValue = loading();
    const autoLoading = autoLoadingMore();
    void currentPage();
    const hasMore = hasMoreFeedPages();
    if (!continuous) return;
    const sentinel = masonrySentinelEl();
    const root = scrollRootEl();
    if (!sentinel || !root) return;
    if (loadingValue || autoLoading) return;
    if (!hasMore) return;

    const observer = new IntersectionObserver(
      (entries) => {
        if (!entries.some((entry) => entry.isIntersecting)) return;
        setAutoLoadingMore(true);
        setCurrentPage((page) => page + 1);
      },
      { root, rootMargin: '0px 0px 640px 0px', threshold: 0 },
    );
    observer.observe(sentinel);
    return () => observer.disconnect();
  });

  return (
    <div class="bg-background h-[calc(100dvh-var(--app-header-height,4rem))] overflow-hidden">
      <div class="flex h-full min-h-0">
        <aside class="hidden lg:block shrink-0 border-r border-border w-72 min-h-0 pt-4">
          <AppSidebarNav
            fallback={<HomeSidebarNavFallback />}
            mode="home"
            categories={categories()}
            categoriesLoading={categoriesLoading()}
            activeCategoryId={categoryId()}
          />
        </aside>

        <main
          ref={(node) => {
            mainScrollRef.current = node;
            setScrollRootEl(node);
          }}
          class="flex-1 min-w-0 min-h-0 overflow-y-auto pb-[calc(env(safe-area-inset-bottom)+3.75rem)] lg:pb-2"
        >
          <div class="px-4 pt-4 pb-2">

          {/* Random recommendations */}
          <Show when={showCategoryRowsView()}>
            <HomeRandomSection
              randomArchives={randomArchives()}
              randomLoading={randomLoading()}
              onRefresh={() => fetchRandomArchives({ force: true })}
              selection={selection}
              onRecommendationOpenReader={trackDiscoverOpenReader}
              onRecommendationFavorite={trackDiscoverFavorite}
              metrics={skeletonMetrics()}
              skeletonCount={categoryRowSkeletonCount()}
              t={t}
            />
          </Show>

          {/* Filter dialog */}
          <HomeFilterDialog
            open={filterDialogOpen()}
            onOpenChange={(open) => setFilterDialogOpen(open)}
            loading={loading()}
            filters={{
              sortBy: sortBy(),
              sortOrder: sortOrder(),
              dateFrom: dateFrom(),
              dateTo: dateTo(),
              newonly: newonly(),
              untaggedonly: untaggedonly(),
              favoriteonly: favoriteonly(),
              groupByTanks: groupByTanks(),
              categoryId: categoryId(),
            }}
            onSearch={handleSearch}
            t={t}
          />

          {/* Category rows view */}
          <Show when={showCategoryRowsView()}>
            <HomeCategoryRowsSection
              categoriesLoading={categoriesLoading()}
              categoryRowsLoading={categoryRowsLoading()}
              categories={enabledCategories()}
              categoryRows={categoryRows()}
              selection={selection}
              metrics={skeletonMetrics()}
              skeletonCount={categoryRowSkeletonCount()}
              buildCategoryUrl={buildCategoryUrl}
              t={t}
            />
          </Show>

          {/* Archive feed (search/filter mode) */}
          <Show when={showArchiveFeed()}>
            <HomeArchiveFeedSection
              archives={archives()}
              loading={loading()}
              autoLoadingMore={autoLoadingMore()}
              homeViewMode={homeViewMode()}
              centeredFeedClassName={centeredFeedClassName()}
              searchQuery={searchQuery()}
              sortBy={sortBy()}
              onSortByChange={setSortBy}
              sortOrder={sortOrder()}
              onSortOrderChange={setSortOrder}
              selection={selection}
              statsText={statsText()}
              currentPage={currentPage()}
              totalPages={totalPages()}
              onPageChange={(page) => setCurrentPage(page)}
              continuous={isContinuousFeed()}
              hasMore={hasMoreFeedPages()}
              mainScrollRef={mainScrollRef}
              setSentinelEl={setMasonrySentinelEl}
              t={t}
            />
          </Show>
          </div>
        </main>
      </div>

      {(selection.selectionMode || selection.batchEditOpen) ? (
        <HomeBatchActionBar
          visible={selection.selectionMode}
          selectedTotal={selection.selectedTotal}
          selectedArchiveCount={selection.selectedArchiveCount}
          selectedTankoubonCount={selection.selectedTankoubonCount}
          hasAnySelected={selection.hasAnySelected}
          canBatchDownload={selection.canBatchDownload}
          canBatchDelete={selection.canBatchDelete}
          batchActionRunning={selection.batchActionRunning}
          batchEditApplying={selection.batchEditApplying}
          favoriteActionLabel={selection.favoriteActionLabel}
          allSelectedArchiveIsNew={selection.allSelectedArchiveIsNew}
          batchEditOpen={selection.batchEditOpen}
          setBatchEditOpen={selection.setBatchEditOpen}
          metadataPlugins={selection.metadataPlugins}
          onExit={selection.exitSelectionMode}
          onEdit={selection.openBatchEdit}
          onFavorite={selection.handleBatchFavorite}
          onDownload={selection.handleBatchDownload}
          onReadStatus={selection.handleBatchReadStatus}
          onDelete={selection.handleBatchDelete}
          onApplyBatchEdit={selection.applyBatchEdit}
          t={t}
        />
      ) : null}

      <MobileBottomNav />
    </div>
  );
}

export default function HomePage() {
  return <HomePageContent />;
}
