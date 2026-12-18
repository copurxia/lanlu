import { clientOnly } from '@solidjs/web';
import { For, createMemo, createSignal, createTrackedEffect, onSettled, untrack } from 'solid-js';
import { HomeScrollableCardRow } from '@/components/home/HomeScrollableCardRow';
import { Pagination } from '@/components/ui/pagination';
import { Skeleton } from '@/components/ui/skeleton';
import { Spinner } from '@/components/ui/spinner';
import { Button } from '@/components/ui/button';
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from '@/components/ui/select';
import { Dialog, DialogBody, DialogContent, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { ChannelFeedSkeleton, TweetFeedSkeleton } from '@/components/home/HomeFeedLoading';
import { ArchiveService } from '@/lib/services/archive-service';
import { CategoryService, type Category } from '@/lib/services/category-service';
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
import { ChevronRight, RefreshCw } from '@lucide/solid';
import { useLanguage } from '@/contexts/LanguageContext';
import { useGridColumnCount, useWindowSize } from '@/hooks/common-hooks';
import { useHomeSelection } from '@/hooks/use-home-selection';
import {
  DEFAULT_SCROLLABLE_CARD_COVER_ASPECT_RATIO,
  getScrollableCardWidth,
} from '@/hooks/use-scrollable-card-cover-height';
import { useNavigate, useLocation } from '@solidjs/router';
import { logger } from '@/lib/utils/logger';
import { cn } from '@/lib/utils/utils';
import {
  DEFAULT_HOME_VIEW_MODE,
  DEFAULT_SEARCH_SORT_BY,
  HOME_VIEW_MODE_STORAGE_KEY,
  type HomeViewMode,
  normalizeHomeViewMode,
  normalizeSearchSortBy,
} from '@/lib/utils/constants';
import type { RecommendationItemType } from '@/types/recommendation';

function isAbortLikeError(err: unknown) {
  if (typeof err !== 'object' || err === null) {
    return false;
  }

  const record = err as { name?: unknown; code?: unknown; message?: unknown };
  return (
    record.name === 'AbortError' ||
    record.name === 'CanceledError' ||
    record.code === 'ERR_CANCELED' ||
    record.message === 'canceled'
  );
}

type HomeViewSurface = 'archive-feed-continuous' | 'archive-feed-paged' | 'home-category-rows';

function resolveHomeViewSurface(mode: HomeViewMode, isHomeLanding: boolean): HomeViewSurface {
  if (mode === 'category-rows' && isHomeLanding) return 'home-category-rows';
  if (mode === 'masonry' || mode === 'tweet' || mode === 'channel') return 'archive-feed-continuous';
  return 'archive-feed-paged';
}

function getStoredHomeViewMode(): HomeViewMode {
  if (typeof window === 'undefined') {
    return DEFAULT_HOME_VIEW_MODE;
  }

  return normalizeHomeViewMode(window.localStorage.getItem(HOME_VIEW_MODE_STORAGE_KEY));
}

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

function SearchSidebarFallback() {
  return (
    <div class="space-y-4 p-4">
      <Skeleton class="h-10 w-full" />
      <Skeleton class="h-10 w-full" />
      <Skeleton class="h-24 w-full" />
    </div>
  );
}

const AppSidebarNav = clientOnly(() => import('@/components/layout/AppSidebarNav'), {
  export: 'AppSidebarNav',
  lazy: true,
});

const SearchSidebar = clientOnly(() => import('@/components/layout/SearchSidebar'), {
  export: 'SearchSidebar',
  lazy: true,
});

const HomeBatchActionBar = clientOnly(() => import('@/components/home/HomeBatchActionBar'), {
  export: 'HomeBatchActionBar',
  lazy: true,
});

const HomeMediaList = clientOnly(() => import('@/components/home/HomeMediaList'), {
  export: 'HomeMediaList',
  lazy: true,
});

const HomeMediaMasonry = clientOnly(() => import('@/components/home/HomeMediaMasonry'), {
  export: 'HomeMediaMasonry',
  lazy: true,
});

const HomeMediaChannel = clientOnly(() => import('@/components/home/HomeMediaChannel'), {
  export: 'HomeMediaChannel',
  lazy: true,
});

const HomeMediaTweet = clientOnly(() => import('@/components/home/HomeMediaTweet'), {
  export: 'HomeMediaTweet',
  lazy: true,
});

const MobileBottomNav = clientOnly(() => import('@/components/layout/MobileBottomNav'), {
  export: 'MobileBottomNav',
  lazy: true,
});

const CATEGORY_ROWS_PLACEHOLDER_COUNT = 3;
const CARD_TEXT_PLACEHOLDER_HEIGHT = 52;
const CATEGORY_ROW_HEADER_HEIGHT = 40;
const RANDOM_SECTION_HEADER_HEIGHT = 56;
const ROW_SECTION_GAP_HEIGHT = 24;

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
      const data: (Archive | Tankoubon)[] = [...result.data];
      const totalRecordsAdjusted = result.recordsTotal;

      if (requestId !== archivesRequestId) return;
      setArchives((current) => {
        if (!append) return data;
        const merged = [...current];
        const keySet = new Set(
          current.map((item) => (
            item && 'tankoubon_id' in item
              ? `tankoubon:${item.tankoubon_id}`
              : `archive:${item.arcid}`
          ))
        );
        for (const item of data) {
          const key = item && 'tankoubon_id' in item
            ? `tankoubon:${item.tankoubon_id}`
            : `archive:${item.arcid}`;
          if (keySet.has(key)) continue;
          keySet.add(key);
          merged.push(item);
        }
        return merged;
      });
      setTotalRecords(totalRecordsAdjusted);
      setTotalPages(Math.ceil(totalRecordsAdjusted / pageSize));
    } catch (error) {
      if (isAbortLikeError(error)) return;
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
          archivesAbortController?.abort();
          setArchives([]);
          setCurrentPage(0);
          setLoading(false);
        } else {
          setLoading(true);
          setArchives([]);
          setCurrentPage(nextSurface === 'archive-feed-paged' && normalized === 'list' ? urlPage() : 0);
        }
      }

      if (typeof window !== 'undefined') {
        window.localStorage.setItem(HOME_VIEW_MODE_STORAGE_KEY, normalized);
      }
    };
    appEvents.on(AppEvents.HOME_VIEW_MODE_CHANGE, handleHomeViewModeChange);
    return () => appEvents.off(AppEvents.HOME_VIEW_MODE_CHANGE, handleHomeViewModeChange);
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

    const params = new URLSearchParams();
    if (query) params.set('q', query);
    if (sortByValue !== DEFAULT_SEARCH_SORT_BY) params.set('sortby', sortByValue);
    if (sortOrderValue !== 'desc') params.set('order', sortOrderValue);
    if (newonlyValue) params.set('newonly', 'true');
    if (untaggedonlyValue) params.set('untaggedonly', 'true');
    if (favoriteonlyValue) params.set('favoriteonly', 'true');
    if (dateFromValue) params.set('date_from', dateFromValue);
    if (dateToValue) params.set('date_to', dateToValue);
    if (!query && categoryIdValue && categoryIdValue !== 'all') params.set('category_id', categoryIdValue);
    params.set('groupby_tanks', groupByTanksValue ? 'true' : 'false');
    if (!continuous && pageValue > 0) params.set('page', pageValue.toString());

    const queryString = params.toString();
    const newUrl = queryString ? `/?${queryString}` : '/';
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
    if (typeof window !== 'undefined' && initialized && showFeed) {
      fetchArchives(input, {
        append: continuous && input.page > 0,
      });
    }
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
          fetchArchives({ ...input, page: 0 }, { append: false });
        }
      } else {
        fetchArchives(input, { append: false });
      }
    } else {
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

  const handleSearch = (params: {
    query?: string;
    sortBy?: string;
    sortOrder?: string;
    dateFrom?: string;
    dateTo?: string;
    newonly?: boolean;
    untaggedonly?: boolean;
    favoriteonly?: boolean;
    groupby_tanks?: boolean;
    category_id?: string;
  }) => {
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
      return;
    }
    const requestId = (categoryRowsRequestId += 1);
    let cancelled = false;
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
    void categoryRowsRefreshKey();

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
      } catch (error) {
        logger.apiError('fetch category rows aggregate', error);
      }
      if (cancelled || requestId !== categoryRowsRequestId) return;
      setCategoryRows(rowData);
      setCategoryRowsLoading(false);
    };
    loadCategoryRows();
    return () => { cancelled = true; };
  });

  const buildCategoryUrl = (nextCategoryId: string) => {
    const params = new URLSearchParams();
    const query = searchQuery();
    const sortByValue = sortBy();
    const sortOrderValue = sortOrder();
    const newonlyValue = newonly();
    const untaggedonlyValue = untaggedonly();
    const favoriteonlyValue = favoriteonly();
    const dateFromValue = dateFrom();
    const dateToValue = dateTo();
    const groupByTanksValue = groupByTanks();
    if (query) params.set('q', query);
    if (sortByValue !== DEFAULT_SEARCH_SORT_BY) params.set('sortby', sortByValue);
    if (sortOrderValue !== 'desc') params.set('order', sortOrderValue);
    if (newonlyValue) params.set('newonly', 'true');
    if (untaggedonlyValue) params.set('untaggedonly', 'true');
    if (favoriteonlyValue) params.set('favoriteonly', 'true');
    if (dateFromValue) params.set('date_from', dateFromValue);
    if (dateToValue) params.set('date_to', dateToValue);
    if (!query && nextCategoryId && nextCategoryId !== 'all') params.set('category_id', nextCategoryId);
    params.set('groupby_tanks', groupByTanksValue ? 'true' : 'false');
    const queryString = params.toString();
    return queryString ? `/?${queryString}` : '/';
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
  const skeletonCardWidth = createMemo(() => getScrollableCardWidth(windowSize.width || 1280));
  const skeletonCoverHeight = createMemo(() => Math.round(skeletonCardWidth() / DEFAULT_SCROLLABLE_CARD_COVER_ASPECT_RATIO));
  const skeletonRowHeight = createMemo(() => skeletonCoverHeight() + CARD_TEXT_PLACEHOLDER_HEIGHT);
  const categoryRowPlaceholderMinHeight = createMemo(() => `${CATEGORY_ROW_HEADER_HEIGHT + skeletonRowHeight()}px`);
  const categoryRowsPlaceholderMinHeight = createMemo(() => `${CATEGORY_ROWS_PLACEHOLDER_COUNT * (CATEGORY_ROW_HEADER_HEIGHT + skeletonRowHeight() + ROW_SECTION_GAP_HEIGHT)}px`);
  const randomRecommendationsPlaceholderMinHeight = createMemo(() => `${RANDOM_SECTION_HEADER_HEIGHT + skeletonRowHeight()}px`);

  // Infinite scroll observer
  createTrackedEffect(() => {
    const continuous = isContinuousFeed();
    const loadingValue = loading();
    const autoLoading = autoLoadingMore();
    const pageValue = currentPage();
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
          {showCategoryRowsView() && (
          <section
            class="mb-8"
            style={randomLoading() && randomArchives().length === 0 ? { 'min-height': randomRecommendationsPlaceholderMinHeight() } : undefined}
          >
            <div class="flex items-center justify-between mb-4">
              <h2 class="text-2xl font-semibold">{t('home.randomRecommendations')}</h2>
              <div class="flex items-center gap-2">
                <Button
                  variant="outline"
                  size="sm"
                  onClick={() => fetchRandomArchives({ force: true })}
                  disabled={randomLoading()}
                  class="border-border bg-background hover:bg-accent hover:text-accent-foreground"
                >
                  <RefreshCw class={`w-4 h-4 mr-2 ${randomLoading() ? 'animate-spin' : ''}`} />
                  {t('common.refresh')}
                </Button>
              </div>
            </div>
            {randomArchives().length > 0 ? (
              <HomeScrollableCardRow
                items={randomArchives()}
                selectionMode={selection.selectionMode}
                selectedArchiveIds={selection.selectedArchiveIds}
                selectedTankoubonIds={selection.selectedTankoubonIds}
                onRequestEnterSelection={selection.enterSelectionMode}
                onToggleArchiveSelect={selection.toggleArchiveSelect}
                onToggleTankoubonSelect={selection.toggleTankoubonSelect}
                onRecommendationOpenReader={trackDiscoverOpenReader}
                onRecommendationFavorite={trackDiscoverFavorite}
              />
            ) : randomLoading() ? (
              <div
                class="flex items-start gap-4 overflow-x-auto pb-2 pr-2"
                style={{ 'min-height': `${skeletonRowHeight()}px` }}
              >
                <For each={Array.from({ length: categoryRowSkeletonCount() })}>
                  {() => (
                    <div class="w-32 sm:w-36 md:w-40 lg:w-44 xl:w-48 shrink-0 space-y-2">
                      <Skeleton class="aspect-3/4 w-full" />
                      <Skeleton class="h-4 w-full" />
                      <Skeleton class="h-4 w-2/3" />
                    </div>
                  )}
                </For>
              </div>
            ) : !randomLoading() ? (
              <div class="text-center py-12">
                <p class="text-muted-foreground">{t('home.noRecommendations')}</p>
              </div>
            ) : null}
          </section>
          )}

          {/* Filter dialog */}
          <Dialog open={filterDialogOpen()} onOpenChange={(open) => setFilterDialogOpen(open)}>
            <DialogContent class="w-full">
              <DialogHeader class="px-4 py-3 border-b">
                <DialogTitle>{t('home.advancedFilter')}</DialogTitle>
              </DialogHeader>
              <DialogBody>
                {filterDialogOpen() ? (
                  <SearchSidebar
                    fallback={<SearchSidebarFallback />}
                    noPadding
                    onSearch={handleSearch}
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
                  />
                ) : null}
              </DialogBody>
            </DialogContent>
          </Dialog>

          {/* Category rows view */}
          {showCategoryRowsView() && (
            <section
              class="mb-10 space-y-8"
              style={categoriesLoading() || categoryRowsLoading() ? { 'min-height': categoryRowsPlaceholderMinHeight() } : undefined}
            >
              {categoriesLoading() || (categoryRowsLoading() && enabledCategories().length === 0) ? (
                <div class="space-y-6">
                  <For each={Array.from({ length: CATEGORY_ROWS_PLACEHOLDER_COUNT })}>
                    {() => (
                      <div class="space-y-3" style={{ 'min-height': categoryRowPlaceholderMinHeight() }}>
                        <Skeleton class="h-6 w-32" />
                        <div
                          class="flex items-start gap-4 overflow-x-auto pb-2 pr-2"
                          style={{ 'min-height': `${skeletonRowHeight()}px` }}
                        >
                          <For each={Array.from({ length: categoryRowSkeletonCount() })}>
                            {() => (
                              <div class="w-32 sm:w-36 md:w-40 lg:w-44 xl:w-48 shrink-0 space-y-2">
                                <Skeleton class="aspect-3/4 w-full" />
                                <Skeleton class="h-4 w-full" />
                                <Skeleton class="h-4 w-2/3" />
                              </div>
                            )}
                          </For>
                        </div>
                      </div>
                    )}
                  </For>
                </div>
              ) : enabledCategories().length > 0 ? (
                <For each={enabledCategories()}>
                  {(category) => {
                    const rowItems = () => categoryRows()[String(category.id)] || [];
                    const rowLoading = () => categoryRowsLoading() && rowItems().length === 0;
                    return (
                      <div
                        class="space-y-3"
                        style={rowLoading() ? { 'min-height': categoryRowPlaceholderMinHeight() } : undefined}
                      >
                        <div class="flex items-center justify-between gap-3">
                          <a href={buildCategoryUrl(category.catid)} class="flex items-center gap-2 text-lg font-semibold hover:text-foreground">
                            {category.icon ? <span class="text-lg">{category.icon}</span> : null}
                            <span class="truncate">{category.name}</span>
                            <ChevronRight class="h-4 w-4 text-muted-foreground" />
                          </a>
                          <Button variant="ghost" size="sm" class="gap-1" asChild>
                            <a href={buildCategoryUrl(category.catid)}>
                              {t('home.viewMore')}
                              <ChevronRight class="h-4 w-4" />
                            </a>
                          </Button>
                        </div>
                        {rowLoading() ? (
                          <div
                            class="flex items-start gap-4 overflow-x-auto pb-2 pr-2"
                            style={{ 'min-height': `${skeletonRowHeight()}px` }}
                          >
                            <For each={Array.from({ length: categoryRowSkeletonCount() })}>
                              {() => (
                                <div class="w-32 sm:w-36 md:w-40 lg:w-44 xl:w-48 shrink-0 space-y-2">
                                  <Skeleton class="aspect-3/4 w-full" />
                                  <Skeleton class="h-4 w-full" />
                                  <Skeleton class="h-4 w-2/3" />
                                </div>
                              )}
                            </For>
                          </div>
                        ) : rowItems().length > 0 ? (
                          <HomeScrollableCardRow
                            items={rowItems()}
                            selectionMode={selection.selectionMode}
                            selectedArchiveIds={selection.selectedArchiveIds}
                            selectedTankoubonIds={selection.selectedTankoubonIds}
                            onRequestEnterSelection={selection.enterSelectionMode}
                            onToggleArchiveSelect={selection.toggleArchiveSelect}
                            onToggleTankoubonSelect={selection.toggleTankoubonSelect}
                          />
                        ) : (
                          <div class="text-sm text-muted-foreground">{t('home.noArchives')}</div>
                        )}
                      </div>
                    );
                  }}
                </For>
              ) : (
                <div class="text-sm text-muted-foreground">{t('home.noCategories')}</div>
              )}
            </section>
          )}

          {/* Archive feed (search/filter mode) */}
          {showArchiveFeed() && (
            <section>
              <div class="flex flex-col gap-3 mb-4">
                <div class="flex items-center justify-between gap-3">
                  <h2 class="text-2xl font-semibold min-w-0 flex-1 truncate">
                    {searchQuery() ? t('home.searchResults') : t('home.allArchives')}
                  </h2>
                  <div class="flex items-center gap-2 shrink-0">
                    <span class="hidden sm:inline text-sm text-muted-foreground">{t('home.sortBy')}</span>
                    <Select value={sortBy()} onValueChange={(value: string) => setSortBy(value)}>
                      <SelectTrigger class="w-[120px] sm:w-[140px] h-8">
                        <SelectValue>
                          {sortBy() === 'lastread' && t('home.lastRead')}
                          {sortBy() === 'created_at' && t('home.createdAt')}
                          {sortBy() === 'release_at' && t('home.releaseAt')}
                          {sortBy() === 'updated_at' && t('home.updatedAt')}
                          {sortBy() === 'title' && t('home.titleSort')}
                          {sortBy() === 'relevance' && t('home.relevance')}
                          {sortBy() === 'pagecount' && t('home.pageCount')}
                          {sortBy() === '_default' && t('settings.smartFilterDefault')}
                        </SelectValue>
                      </SelectTrigger>
                      <SelectContent>
                        <SelectItem value="relevance">{t('home.relevance')}</SelectItem>
                        <SelectItem value="lastread">{t('home.lastRead')}</SelectItem>
                        <SelectItem value="created_at">{t('home.createdAt')}</SelectItem>
                        <SelectItem value="release_at">{t('home.releaseAt')}</SelectItem>
                        <SelectItem value="updated_at">{t('home.updatedAt')}</SelectItem>
                        <SelectItem value="title">{t('home.titleSort')}</SelectItem>
                        <SelectItem value="pagecount">{t('home.pageCount')}</SelectItem>
                        <SelectItem value="_default">{t('settings.smartFilterDefault')}</SelectItem>
                      </SelectContent>
                    </Select>
                    <Select value={sortOrder()} onValueChange={(value: string) => setSortOrder(value)}>
                      <SelectTrigger class="w-[88px] sm:w-[100px] h-8">
                        <SelectValue>
                          {sortOrder() === 'asc' && t('common.asc')}
                          {sortOrder() === 'desc' && t('common.desc')}
                        </SelectValue>
                      </SelectTrigger>
                      <SelectContent>
                        <SelectItem value="asc">{t('common.asc')}</SelectItem>
                        <SelectItem value="desc">{t('common.desc')}</SelectItem>
                      </SelectContent>
                    </Select>
                  </div>
                </div>
              </div>

              {loading() && archives().length > 0 && (
                <div class="flex items-center gap-2 mb-3 text-sm text-muted-foreground">
                  <Spinner size="sm" />
                  <span>{t('common.loading')}</span>
                </div>
              )}

              {archives().length > 0 ? (
                <>
                  <div class={centeredFeedClassName() || undefined}>
                    {homeViewMode() === 'list' ? (
                      <HomeMediaList
                        items={archives()}
                        selectionMode={selection.selectionMode}
                        selectedArchiveIds={selection.selectedArchiveIds}
                        selectedTankoubonIds={selection.selectedTankoubonIds}
                        onRequestEnterSelection={selection.enterSelectionMode}
                        onToggleArchiveSelect={selection.toggleArchiveSelect}
                        onToggleTankoubonSelect={selection.toggleTankoubonSelect}
                      />
                    ) : homeViewMode() === 'tweet' ? (
                      <HomeMediaTweet
                        fallback={<TweetFeedSkeleton />}
                        items={archives()}
                        selectionMode={selection.selectionMode}
                        selectedArchiveIds={selection.selectedArchiveIds}
                        selectedTankoubonIds={selection.selectedTankoubonIds}
                        onRequestEnterSelection={selection.enterSelectionMode}
                        onToggleArchiveSelect={selection.toggleArchiveSelect}
                        onToggleTankoubonSelect={selection.toggleTankoubonSelect}
                      />
                    ) : homeViewMode() === 'channel' ? (
                      <HomeMediaChannel
                        fallback={<ChannelFeedSkeleton />}
                        items={archives()}
                        selectionMode={selection.selectionMode}
                        selectedArchiveIds={selection.selectedArchiveIds}
                        selectedTankoubonIds={selection.selectedTankoubonIds}
                        onRequestEnterSelection={selection.enterSelectionMode}
                        onToggleArchiveSelect={selection.toggleArchiveSelect}
                        onToggleTankoubonSelect={selection.toggleTankoubonSelect}
                      />
                    ) : (
                      <HomeMediaMasonry
                        items={archives()}
                        scrollContainerRef={mainScrollRef}
                        selectionMode={selection.selectionMode}
                        selectedArchiveIds={selection.selectedArchiveIds}
                        selectedTankoubonIds={selection.selectedTankoubonIds}
                        onRequestEnterSelection={selection.enterSelectionMode}
                        onToggleArchiveSelect={selection.toggleArchiveSelect}
                        onToggleTankoubonSelect={selection.toggleTankoubonSelect}
                      />
                    )}
                  </div>
                  <div class={cn('mt-4 flex items-center justify-between gap-3', centeredFeedClassName())}>
                    <div class="text-xs sm:text-sm text-muted-foreground min-w-0 flex-1 truncate" title={statsText()}>
                      {statsText()}
                    </div>
                    {showArchiveFeed() && !isContinuousFeed() && totalPages() > 1 && (
                      <Pagination
                        currentPage={currentPage()}
                        totalPages={totalPages()}
                        onPageChange={(page) => setCurrentPage(page)}
                        {...({ class: 'justify-end py-0' } as any)}
                      />
                    )}
                  </div>
                  {isContinuousFeed() && hasMoreFeedPages() && (
                    <div class={cn('mt-6 flex flex-col items-center justify-center gap-3', centeredFeedClassName())}>
                      <div ref={(node) => setMasonrySentinelEl(node)} class="h-1 w-full" />
                      {homeViewMode() === 'tweet' && (loading() || autoLoadingMore()) ? (
                        <TweetFeedSkeleton count={2} append />
                      ) : homeViewMode() === 'channel' && (loading() || autoLoadingMore()) ? (
                        <ChannelFeedSkeleton count={2} append />
                      ) : (loading() || autoLoadingMore()) && (
                        <div class="flex items-center gap-2 text-sm text-muted-foreground">
                          <Spinner size="sm" />
                          <span>{t('common.loading')}</span>
                        </div>
                      )}
                    </div>
                  )}
                </>
              ) : !loading() ? (
                <div class="text-center py-12">
                  <p class="text-muted-foreground">
                    {searchQuery() ? t('home.noMatchingArchives') : t('home.noArchives')}
                  </p>
                </div>
              ) : homeViewMode() === 'tweet' ? (
                <div class={centeredFeedClassName() || undefined}><TweetFeedSkeleton /></div>
              ) : homeViewMode() === 'channel' ? (
                <div class={centeredFeedClassName() || undefined}><ChannelFeedSkeleton /></div>
              ) : homeViewMode() === 'list' ? (
                <div class={cn('space-y-3', centeredFeedClassName())}>
                  <For each={Array.from({ length: 4 })}>
                    {() => (
                      <div class="rounded-lg border bg-card p-3 sm:p-4">
                        <div class="flex gap-3 sm:gap-4">
                          <Skeleton class="h-24 w-16 shrink-0 rounded-md sm:h-28 sm:w-20" />
                          <div class="min-w-0 flex-1 space-y-2">
                            <Skeleton class="h-5 w-2/3" />
                            <Skeleton class="h-4 w-1/3" />
                            <Skeleton class="h-4 w-full" />
                            <Skeleton class="h-4 w-5/6" />
                          </div>
                        </div>
                      </div>
                    )}
                  </For>
                </div>
              ) : (
                <div class="columns-2 gap-4 sm:columns-3 md:columns-4 lg:columns-5 xl:columns-6 2xl:columns-7 3xl:columns-8 4xl:columns-10 5xl:columns-11">
                  <For each={Array.from({ length: 10 })}>
                    {() => (
                      <div class="mb-4 break-inside-avoid">
                        <Skeleton class="aspect-3/4 w-full rounded-lg" />
                      </div>
                    )}
                  </For>
                </div>
              )}
            </section>
          )}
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
