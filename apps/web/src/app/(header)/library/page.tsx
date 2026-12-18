import { createMemo, createSignal, createTrackedEffect, For, Show, untrack } from 'solid-js';
import { useNavigate, useLocation } from '@solidjs/router';
import { AlertTriangle, BookOpen, Heart, RefreshCw, Search, History } from '@lucide/solid';

import { LibrarySidebarNav } from '@/components/library/LibrarySidebarNav';
import { PageSidebarLayout } from '@/components/layout/PageSidebarLayout';
import { Alert, AlertDescription, AlertTitle } from '@/components/ui/alert';
import { Badge } from '@/components/ui/badge';
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Skeleton } from '@/components/ui/skeleton';
import { Tabs, TabsContent, TabsList, TabsTrigger } from '@/components/ui/tabs';
import { MediaMasonryGrid } from '@/components/media/MediaMasonryGrid';

import { useLanguage } from '@/contexts/LanguageContext';
import { useAuth } from '@/contexts/AuthContext';
import { logger } from '@/lib/utils/logger';
import { groupArchivesByTime } from '@/lib/utils/time-group';
import { ArchiveService } from '@/lib/services/archive-service';
import type { Archive } from '@/types/archive';
import type { Tankoubon } from '@/types/tankoubon';

type ActiveTab = 'favorites' | 'history';
type FavoriteItem = Archive | Tankoubon;

function getItemTitle(item: FavoriteItem): string {
  return 'arcid' in item ? item.title : item.title;
}

function LibraryPageContent() {
  const langCtx = useLanguage();
  const t = langCtx.t;
  const auth = useAuth();
  const navigate = useNavigate();
  const location = useLocation();
  const searchParams = () => new URLSearchParams(location.search);

  const tabFromUrl = () => (searchParams().get('tab') ?? '').toLowerCase();
  const initialTab: ActiveTab = untrack(() => tabFromUrl()) === 'history' ? 'history' : 'favorites';

  const [activeTab, setActiveTab] = createSignal<ActiveTab>(initialTab);
  const [favoritesLoading, setFavoritesLoading] = createSignal(true);
  const [favoriteItems, setFavoriteItems] = createSignal<FavoriteItem[]>([]);
  const [favoritesError, setFavoritesError] = createSignal<string | null>(null);
  const [historyLoading, setHistoryLoading] = createSignal(false);
  const [historyArchives, setHistoryArchives] = createSignal<Archive[]>([]);
  const [historyError, setHistoryError] = createSignal<string | null>(null);
  const [historyLoadedLanguage, setHistoryLoadedLanguage] = createSignal<string | null>(null);
  const [query, setQuery] = createSignal('');
  const [refreshing, setRefreshing] = createSignal(false);

  let favoritesRequestId = 0;
  let historyRequestId = 0;

  const loadFavorites = async (silent = false) => {
    const token = auth.token;
    const language = langCtx.language;
    const requestId = ++favoritesRequestId;
    if (!token) {
      setFavoriteItems([]);
      setFavoritesError(null);
      setFavoritesLoading(false);
      return;
    }
    try {
      if (!silent) setFavoritesLoading(true);
      setFavoritesError(null);

      const response = await ArchiveService.search({
        favoriteonly: true,
        groupby_tanks: true,
        sortby: 'created_at',
        order: 'desc',
        page: 1,
        pageSize: 1000,
        lang: language,
      });

      if (requestId !== favoritesRequestId) return;
      setFavoriteItems((response.data as FavoriteItem[]) ?? []);
    } catch (err) {
      if (requestId !== favoritesRequestId) return;
      logger.apiError('加载收藏列表失败:', err);
      setFavoritesError(t('favorites.loadError'));
    } finally {
      if (!silent && requestId === favoritesRequestId) setFavoritesLoading(false);
    }
  };

  const loadReadingHistory = async (silent = false) => {
    const token = auth.token;
    const language = langCtx.language;
    const requestId = ++historyRequestId;
    if (!token) {
      setHistoryArchives([]);
      setHistoryError(null);
      setHistoryLoadedLanguage(null);
      setHistoryLoading(false);
      return;
    }
    try {
      if (!silent) setHistoryLoading(true);
      setHistoryError(null);

      const response = await ArchiveService.search({
        sortby: 'lastread',
        order: 'desc',
        page: 1,
        pageSize: 1000,
        lang: language,
      });

      if (requestId !== historyRequestId) return;
      const archiveData = response.data as Archive[];
      setHistoryArchives(archiveData);
      setHistoryLoadedLanguage(language);
    } catch (err) {
      if (requestId !== historyRequestId) return;
      logger.apiError('readingHistory.loadError', err);
      setHistoryError(t('readingHistory.loadError'));
    } finally {
      if (!silent && requestId === historyRequestId) setHistoryLoading(false);
    }
  };

  createTrackedEffect(() => {
    void loadFavorites();
  });

  createTrackedEffect(() => {
    const tab = activeTab();
    const language = langCtx.language;
    const loaded = historyLoadedLanguage();
    const loading = historyLoading();
    if (tab === 'history' && loaded !== language && !loading) {
      void loadReadingHistory();
    }
  });

  createTrackedEffect(() => {
    const tab = activeTab();
    const current = (searchParams().get('tab') ?? '').toLowerCase();
    if (
      (tab === 'favorites' && current !== 'favorites') ||
      (tab === 'history' && current !== 'history')
    ) {
      navigate(`/library?tab=${tab}`, { replace: true });
    }
  });

  const activeError = () => (activeTab() === 'favorites' ? favoritesError() : historyError());
  const normalizedQuery = createMemo(() => query().trim().toLowerCase());

  const filteredFavoriteItems = createMemo(() => {
    const q = normalizedQuery();
    if (!q) return favoriteItems();
    return favoriteItems().filter((item) => getItemTitle(item).toLowerCase().includes(q));
  });

  const filteredFavoritesGrouped = createMemo(() =>
    groupArchivesByTime(filteredFavoriteItems(), 'favoritetime', t)
  );

  const filteredHistoryItems = createMemo(() => {
    const q = normalizedQuery();
    if (!q) return historyArchives();
    return historyArchives().filter((a) => a.title.toLowerCase().includes(q));
  });

  const filteredHistoryGrouped = createMemo(() =>
    groupArchivesByTime(filteredHistoryItems(), 'lastreadtime', t)
  );

  const onRefresh = async () => {
    if (!auth.token) return;
    if (refreshing() || favoritesLoading() || historyLoading()) return;
    try {
      setRefreshing(true);
      if (activeTab() === 'favorites') await loadFavorites(true);
      else await loadReadingHistory(true);
    } finally {
      setRefreshing(false);
    }
  };

  const historyCountLabel = () =>
    historyLoadedLanguage() === langCtx.language ? String(historyArchives().length) : '...';

  const handleFavoriteChange = () => {
    if (activeTab() === 'favorites') {
      void loadFavorites(true);
    }
  };

  const renderSkeletons = () => (
    <div class="grid grid-cols-2 sm:grid-cols-3 md:grid-cols-4 lg:grid-cols-5 xl:grid-cols-6 2xl:grid-cols-7 3xl:grid-cols-8 4xl:grid-cols-10 5xl:grid-cols-11 gap-4">
      <For each={Array.from({ length: 10 })}>
        {() => (
          <div class="space-y-2">
            <Skeleton class="aspect-3/4 w-full" />
            <Skeleton class="h-4 w-full" />
            <Skeleton class="h-4 w-2/3" />
          </div>
        )}
      </For>
    </div>
  );

  return (
    <Tabs value={activeTab()} onValueChange={(value: string) => setActiveTab(value as ActiveTab)}>
      <PageSidebarLayout
        sidebar={
          <LibrarySidebarNav
            favoriteCount={favoriteItems().length}
            historyCountLabel={historyCountLabel()}
          />
        }
        contentClassName="pb-6"
      >
        <Show
          when={auth.token}
          fallback={
            <div class="mx-auto max-w-xl pt-6 lg:pt-12">
              <Card class="overflow-hidden">
                <CardHeader class="space-y-2">
                  <div class="flex items-center gap-2">
                    <Heart class="h-5 w-5" />
                    <CardTitle class="text-xl">{t('library.title')}</CardTitle>
                  </div>
                  <p class="text-sm text-muted-foreground">{t('library.loginRequired')}</p>
                </CardHeader>
                <CardContent class="flex items-center justify-between gap-4">
                  <Button onClick={() => navigate('/login')}>{t('auth.login')}</Button>
                  <div class="text-xs text-muted-foreground">{t('favorites.noFavoritesHint')}</div>
                </CardContent>
              </Card>
            </div>
          }
        >
          <div class="space-y-4">
            <div class="flex flex-col gap-3 md:flex-row md:items-center md:justify-between">
              <div class="flex flex-wrap items-center gap-x-3 gap-y-1">
                <div class="flex items-center gap-2">
                  <Heart class="h-5 w-5 text-primary" />
                  <h1 class="text-lg font-semibold tracking-tight md:text-xl">{t('library.title')}</h1>
                </div>
                <div class="text-sm text-muted-foreground">
                  {activeTab() === 'favorites'
                    ? t('favorites.count').replace('{count}', String(filteredFavoriteItems().length))
                    : t('readingHistory.count').replace('{count}', String(filteredHistoryItems().length))}
                  {normalizedQuery() && (
                    <span class="ml-2 text-xs text-muted-foreground">
                      (
                      {activeTab() === 'favorites'
                        ? `${filteredFavoriteItems().length}/${favoriteItems().length}`
                        : `${filteredHistoryItems().length}/${historyArchives().length}`}
                    </span>
                  )}
                </div>
              </div>

              <div class="flex w-full items-center gap-2 md:w-auto">
                <div class="relative w-full md:w-[360px]">
                  <Search class="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-muted-foreground" />
                  <Input
                    value={query()}
                    onChange={(e: any) => setQuery(e.target.value)}
                    placeholder={t('search.placeholder')}
                    class="h-9 pl-9"
                  />
                </div>
                <Button
                  variant="secondary"
                  size="icon"
                  onClick={onRefresh}
                  disabled={refreshing() || favoritesLoading() || historyLoading()}
                  class="h-9 w-9 shrink-0"
                  aria-label={t('common.refresh')}
                  title={t('common.refresh')}
                >
                  <RefreshCw class={refreshing() ? 'h-4 w-4 animate-spin' : 'h-4 w-4'} />
                </Button>
              </div>
            </div>

            {activeError() && (
              <Alert variant="destructive">
                <AlertTriangle class="h-4 w-4" />
                <AlertTitle>{t('common.error')}</AlertTitle>
                <AlertDescription>{activeError()}</AlertDescription>
              </Alert>
            )}

            <div class="lg:hidden">
              <TabsList class="grid w-full grid-cols-2 mb-4">
                <TabsTrigger value="favorites" class="gap-2">
                  <Heart class="h-4 w-4" />
                  {t('library.tabs.favorites')}
                </TabsTrigger>
                <TabsTrigger value="history" class="gap-2">
                  <History class="h-4 w-4" />
                  {t('library.tabs.history')}
                </TabsTrigger>
              </TabsList>
            </div>

            <TabsContent value="favorites" class="mt-0">
              {favoritesLoading() ? (
                renderSkeletons()
              ) : filteredFavoritesGrouped().length === 0 ? (
                <Card class="border-dashed">
                  <CardContent class="text-center py-12">
                    <Heart class="h-16 w-16 mx-auto mb-4 text-muted-foreground" />
                    <p class="text-lg text-muted-foreground">
                      {normalizedQuery() ? t('archive.noMatchingArchives') : t('favorites.noFavorites')}
                    </p>
                    {!normalizedQuery() && (
                      <p class="text-sm text-muted-foreground mt-2">{t('favorites.noFavoritesHint')}</p>
                    )}
                  </CardContent>
                </Card>
              ) : (
                <div class="space-y-8">
                  <For each={filteredFavoritesGrouped()}>
                    {(group) => (
                      <div class="space-y-3">
                        <div class="flex items-center justify-between gap-3">
                          <h3 class="text-base font-semibold md:text-lg">{group.label}</h3>
                          <Badge variant="secondary">{group.archives.length}</Badge>
                        </div>
                        <MediaMasonryGrid
                          items={group.archives}
                          virtualized={false}
                          onFavoriteChange={handleFavoriteChange}
                        />
                      </div>
                    )}
                  </For>
                </div>
              )}
            </TabsContent>

            <TabsContent value="history" class="mt-0">
              {historyLoading() ? (
                renderSkeletons()
              ) : filteredHistoryGrouped().length === 0 ? (
                <Card class="border-dashed">
                  <CardContent class="text-center py-12">
                    <BookOpen class="h-16 w-16 mx-auto mb-4 text-muted-foreground" />
                    <p class="text-lg text-muted-foreground">
                      {normalizedQuery() ? t('archive.noMatchingArchives') : t('readingHistory.noHistory')}
                    </p>
                    {!normalizedQuery() && (
                      <p class="text-sm text-muted-foreground mt-2">{t('readingHistory.noHistoryHint')}</p>
                    )}
                  </CardContent>
                </Card>
              ) : (
                <div class="space-y-8">
                  <For each={filteredHistoryGrouped()}>
                    {(group) => (
                      <div class="space-y-3">
                        <div class="flex items-center justify-between gap-3">
                          <h3 class="text-base font-semibold md:text-lg">{group.label}</h3>
                          <Badge variant="secondary">{group.archives.length}</Badge>
                        </div>
                        <MediaMasonryGrid
                          items={group.archives}
                          virtualized={false}
                          onFavoriteChange={handleFavoriteChange}
                        />
                      </div>
                    )}
                  </For>
                </div>
              )}
            </TabsContent>
          </div>
        </Show>
      </PageSidebarLayout>
    </Tabs>
  );
}

export default function LibraryPage() {
  return <LibraryPageContent />;
}
