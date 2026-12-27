import { createEffect, createMemo, createSignal, createTrackedEffect, For, onSettled, Show } from 'solid-js';
import { useLocation, useNavigate } from '@solidjs/router';
import {
  Search,
  Globe,
  RefreshCw,
  ChevronLeft,
  ChevronRight,
  X,
  BookOpen,
  FolderPlus,
} from '@lucide/solid';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Badge } from '@/components/ui/badge';
import { Spinner } from '@/components/ui/spinner';
import { BaseMediaCard } from '@/components/ui/base-media-card';
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from '@/components/ui/select';
import { Skeleton } from '@/components/ui/skeleton';
import { useToast } from '@/hooks/use-toast';
import {
  SourcePluginService,
  type SourcePluginSummary,
  type SourceItem,
  type SourceBrowseResult,
  type SourceFilter,
} from '@/lib/services/source-plugin-service';
import { SourceSelectFilter } from '@/components/source/SourceSelectFilter';
import { CategoryPickerDialog } from '@/components/source/CategoryPickerDialog';
import { SourceLibraryService } from '@/lib/services/source-library-service';
import { saveSourceSnapshot, saveSourceSnapshots } from '@/lib/utils/source-snapshot-cache';

function SourceMediaCard(props: {
  item: SourceItem;
  onAddToCategory?: (item: SourceItem) => void;
  onToggleSelect?: (item: SourceItem, selected: boolean) => void;
  onRequestEnterSelection?: () => void;
  selectionMode?: boolean;
  selected?: boolean;
  index?: number;
}) {
  const itemKey = () => props.item.source_namespace + ':' + props.item.remote_id;
  const archiveId = () => 'source:' + props.item.source_namespace + ':' + props.item.remote_id;
  const detailPath = () =>
    props.item.kind === 'tankoubon'
      ? '/tankoubon?id=' + encodeURIComponent(archiveId())
      : '/archive?id=' + encodeURIComponent(archiveId());
  const firstChild = () =>
    props.item.kind === 'tankoubon'
      ? props.item.children?.find((child) => child.kind === 'archive')
      : undefined;
  const readerRemoteId = () => (props.item.kind === 'archive' ? props.item.remote_id : firstChild()?.remote_id);
  const readerNamespace = () =>
    props.item.kind === 'archive' ? props.item.source_namespace : firstChild()?.source_namespace;
  const readerPath = () => {
    const remoteId = readerRemoteId();
    const namespace = readerNamespace();
    return remoteId && namespace
      ? '/reader?id=source:' + encodeURIComponent(namespace) + ':' + encodeURIComponent(remoteId) +
          (props.item.kind === 'tankoubon' ? '&tankoubon=' + encodeURIComponent(props.item.remote_id) : '')
      : detailPath();
  };
  const coverUrl = () => (props.item.cover || '').trim();

  return (
    <BaseMediaCard
      id={itemKey()}
      title={props.item.title || props.item.remote_id}
      thumbnailId={readerRemoteId() || ''}
      thumbnailUrl={coverUrl() || undefined}
      tags={(props.item.tags || []).join(', ')}
      summary={props.item.description || props.item.subtitle || ''}
      pagecount={props.item.page_count || 0}
      progress={0}
      isnew={false}
      isfavorite={false}
      type={props.item.kind}
      index={props.index ?? 0}
      badge={props.item.kind === 'tankoubon' ? (
        <Badge class="bg-primary">
          <BookOpen class="w-3 h-3 mr-1" />
          合集
        </Badge>
      ) : undefined}
      extraBadge={props.item.kind === 'tankoubon' && props.item.children?.length ? (
        <Badge class="bg-black/70 text-white">
          {props.item.children.length} 档案
        </Badge>
      ) : undefined}
      detailsLabel="详情"
      pagesLabel={props.item.kind === 'tankoubon'
        ? (props.item.children?.length || 0) + ' 档案'
        : (props.item.page_count || 0) + ' 页'}
      detailPath={detailPath()}
      readerPath={readerPath()}
      onAddToCategory={props.onAddToCategory ? () => props.onAddToCategory?.(props.item) : undefined}
      hideDownloadAction
      disableFavorite
      disableEdit
      disableDelete
      disableReadStatus
      selectable={Boolean(props.onToggleSelect)}
      selectionMode={props.selectionMode}
      selected={props.selected}
      onToggleSelect={(nextSelected) => props.onToggleSelect?.(props.item, nextSelected)}
      onRequestEnterSelection={props.onRequestEnterSelection}
    />
  );
}

function SkeletonGrid() {
  return (
    <div class="grid grid-cols-3 sm:grid-cols-4 md:grid-cols-5 lg:grid-cols-6 xl:grid-cols-7 2xl:grid-cols-7 3xl:grid-cols-8 4xl:grid-cols-9 5xl:grid-cols-10 gap-4">
      <For each={Array.from({ length: 12 })}>
        {() => (
          <div class="space-y-2">
            <Skeleton class="aspect-[2/3] rounded-lg" />
            <Skeleton class="h-4 w-3/4" />
          </div>
        )}
      </For>
    </div>
  );
}

function SourceHomeGrid(props: {
  items: SourceItem[];
  loading: boolean;
  error?: string;
  onRetry?: () => void;
  onAddToCategory?: (item: SourceItem) => void;
  onToggleSelect?: (item: SourceItem, selected: boolean) => void;
  onRequestEnterSelection?: () => void;
  selectionMode?: boolean;
  selectedIds?: Set<string>;
  hasSearched: boolean;
}) {
  return (
    <Show when={!props.loading} fallback={<SkeletonGrid />}>
      <Show
        when={props.items.length > 0}
        fallback={
          <div class="flex flex-col items-center justify-center py-20 text-center text-muted-foreground">
            <Globe class="h-12 w-12 mb-4 opacity-40" />
            <p class="text-sm">{props.error || (props.hasSearched ? '没有找到结果' : '请选择在线源插件并搜索')}</p>
            <Show when={props.error && props.onRetry}>
              <Button variant="outline" size="sm" class="mt-4" onClick={() => props.onRetry?.()}>
                <RefreshCw class="h-4 w-4 mr-1" />
                重试
              </Button>
            </Show>
          </div>
        }
      >
        <div class="grid grid-cols-3 sm:grid-cols-4 md:grid-cols-5 lg:grid-cols-6 xl:grid-cols-7 2xl:grid-cols-7 3xl:grid-cols-8 4xl:grid-cols-9 5xl:grid-cols-10 gap-4">
          <For each={props.items}>
            {(item, idx) => {
              const itemKey = `${item.source_namespace}:${item.remote_id}`;
              return (
                <SourceMediaCard
                  item={item}
                  onAddToCategory={props.onAddToCategory}
                  onToggleSelect={props.onToggleSelect}
                  onRequestEnterSelection={props.onRequestEnterSelection}
                  selectionMode={props.selectionMode}
                  selected={props.selectedIds?.has(itemKey)}
                  index={idx()}
                />
              );
            }}
          </For>
        </div>
      </Show>
    </Show>
  );
}

function readInitialSourceUrlState(search: string): {
  plugin: string;
  query: string;
  page: number;
  sort: string;
  filters: Record<string, unknown>;
} {
  const params = new URLSearchParams(search);
  const page = Number.parseInt(params.get('page') || '1', 10);
  const filters: Record<string, unknown> = {};
  params.forEach((value, key) => {
    if (key.startsWith('f_')) {
      filters[key.slice(2)] = value;
    }
  });
  return {
    plugin: params.get('plugin') || '',
    query: params.get('q') || '',
    page: Number.isNaN(page) ? 1 : page,
    sort: params.get('sort') || 'date',
    filters,
  };
}

export default function SourcePage() {
  const { success: toastSuccess, error: toastError } = useToast();
  const navigate = useNavigate();
  const location = useLocation();
  // Keep the route path canonical: window.location may still hold the previous
  // route while the router mounts this lazily loaded page.
  const pathname = '/source';
  const initialUrlState = readInitialSourceUrlState(location.search || '');

  const [plugins, setPlugins] = createSignal<SourcePluginSummary[]>([]);
  const [selectedPlugin, setSelectedPlugin] = createSignal<string>(initialUrlState.plugin);
  const [loadingPlugins, setLoadingPlugins] = createSignal(true);

  const [items, setItems] = createSignal<SourceItem[]>([]);
  const [loadingItems, setLoadingItems] = createSignal(false);
  const [hasSearched, setHasSearched] = createSignal(false);
  const [browseError, setBrowseError] = createSignal('');
  const [searchQuery, setSearchQuery] = createSignal(initialUrlState.query);
  const [currentPage, setCurrentPage] = createSignal(initialUrlState.page);
  const [hasNextPage, setHasNextPage] = createSignal(false);
  const [sortValue, setSortValue] = createSignal<string>(initialUrlState.sort);

  // Dynamic filter schema from plugin
  const [filterSchema, setFilterSchema] = createSignal<SourceFilter[] | null>(null);
  const [filterValues, setFilterValues] = createSignal<Record<string, unknown>>(initialUrlState.filters);

  // Sync URL params when state changes
  const syncUrlParams = (plugin: string, q: string, page: number, sort: string, filters: Record<string, unknown>) => {
    if (typeof window === 'undefined') return;
    const params = new URLSearchParams();
    if (plugin) params.set('plugin', plugin);
    if (q.trim()) params.set('q', q.trim());
    if (page > 1) params.set('page', String(page));
    if (sort && sort !== 'date') params.set('sort', sort);
    for (const [key, value] of Object.entries(filters)) {
      if (value !== undefined && value !== null && value !== '') {
        params.set(`f_${key}`, String(value));
      }
    }
    const qs = params.toString();
    const newUrl = qs ? `${pathname}?${qs}` : pathname;
    navigate(newUrl, { replace: true, scroll: false });
  };

  const [libraryDialogOpen, setLibraryDialogOpen] = createSignal(false);
  const [libraryDialogItems, setLibraryDialogItems] = createSignal<SourceItem[]>([]);
  const [libraryDialogCategoryId, setLibraryDialogCategoryId] = createSignal<number | undefined>(undefined);
  const [librarySubmitting, setLibrarySubmitting] = createSignal(false);

  // Selection mode
  const [selectionMode, setSelectionMode] = createSignal(false);
  const [selectedIds, setSelectedIds] = createSignal<Set<string>>(new Set());

  const selectedItems = createMemo(() => {
    return items().filter((item) => selectedIds().has(`${item.source_namespace}:${item.remote_id}`));
  });

  let browseRequestId = 0;
  let browseAbortController: AbortController | null = null;
  let filtersRequestId = 0;
  let prefetchAbortController: AbortController | null = null;
  type SourcePrefetchPlan = {
    plugin: string;
    query: string;
    page: number;
    nextPage: number;
    sort: string;
    filters: Record<string, unknown>;
  };
  const [prefetchPlan, setPrefetchPlan] = createSignal<SourcePrefetchPlan | null>(null);
  const [paginationEl, setPaginationEl] = createSignal<HTMLDivElement | null>(null);

  const clearPrefetch = () => {
    setPrefetchPlan(null);
    prefetchAbortController?.abort();
    prefetchAbortController = null;
  };

  onSettled(() => {
    return () => {
      browseAbortController?.abort();
      prefetchAbortController?.abort();
    };
  });

  createTrackedEffect(() => {
    const plan = prefetchPlan();
    const anchor = paginationEl();
    if (!plan || !anchor) return;
    const runPrefetch = () => {
      setPrefetchPlan(null);
      if (selectedPlugin() !== plan.plugin || currentPage() !== plan.page || searchQuery().trim() !== plan.query) {
        return;
      }
      const controller = new AbortController();
      prefetchAbortController = controller;
      const options = { signal: controller.signal };
      const request = plan.query
        ? SourcePluginService.search(plan.plugin, plan.query, plan.nextPage, { sort: plan.sort, ...plan.filters }, options)
        : SourcePluginService.home(plan.plugin, { page: plan.nextPage, sort: plan.sort, ...plan.filters }, options);
      void request
        .catch(() => {})
        .finally(() => {
          if (prefetchAbortController === controller) prefetchAbortController = null;
        });
    };
    if (typeof IntersectionObserver === 'undefined') {
      runPrefetch();
      return;
    }
    const observer = new IntersectionObserver(
      (entries) => {
        if (!entries.some((entry) => entry.isIntersecting)) return;
        observer.disconnect();
        runPrefetch();
      },
      { rootMargin: '240px 0px', threshold: 0.01 }
    );
    observer.observe(anchor);
    return () => observer.disconnect();
  });

  onSettled(() => {
    SourcePluginService.listSourcePlugins()
      .then((data) => {
        const enabled = data.filter((p) => p.enabled);
        setPlugins(enabled);
        if (enabled.length > 0) {
          const initialPlugin = initialUrlState.plugin;
          const hasInitialPlugin = Boolean(initialPlugin) && enabled.some((p) => p.namespace === initialPlugin);
          if (!hasInitialPlugin) {
            setSelectedPlugin(enabled[0].namespace);
          }
        }
      })
      .catch(() => toastError('加载在线源插件列表失败'))
      .finally(() => setLoadingPlugins(false));
  });

  const handleBrowseResult = (result: SourceBrowseResult) => {
    if (result.success && result.data?.items) {
      setItems(result.data.items);
      setHasNextPage(result.data.next_page != null);
      setBrowseError('');
      saveSourceSnapshots(result.data.items);
    } else {
      setItems([]);
      setHasNextPage(false);
      setBrowseError('加载在线源内容失败，请稍后重试');
      if (result.error) {
        toastError(result.error);
      }
    }
  };

  const schedulePrefetch = (
    plugin: string,
    query: string,
    page: number,
    nextPage: number,
    sort: string,
    filters: Record<string, unknown>
  ) => {
    clearPrefetch();
    setPrefetchPlan({
      plugin,
      query,
      page,
      nextPage,
      sort,
      filters: { ...filters },
    });
  };

  const performBrowse = async (
    plugin: string,
    query: string,
    page: number,
    options?: { bypassCache?: boolean; sort?: string; filters?: Record<string, unknown> }
  ) => {
    const sort = options?.sort ?? sortValue();
    const filters = { ...(options?.filters ?? filterValues()) };
    const requestId = (browseRequestId += 1);
    browseAbortController?.abort();
    clearPrefetch();
    const controller = new AbortController();
    browseAbortController = controller;
    setLoadingItems(true);
    setHasSearched(true);
    setBrowseError('');
    const requestOptions = { bypassCache: options?.bypassCache, signal: controller.signal };
    const trimmedQuery = query.trim();
    const result = trimmedQuery
      ? await SourcePluginService.search(plugin, trimmedQuery, page, { sort, ...filters }, requestOptions)
      : await SourcePluginService.home(plugin, { page, sort, ...filters }, requestOptions);
    if (requestId !== browseRequestId) return;
    if (browseAbortController === controller) browseAbortController = null;
    handleBrowseResult(result);
    setLoadingItems(false);
    const nextPage = result.data?.next_page;
    if (result.success && nextPage != null && nextPage > page) {
      schedulePrefetch(plugin, trimmedQuery, page, nextPage, sort, filters);
    }
  };

  const loadHome = async (page: number = 1, options?: { bypassCache?: boolean }) => {
    const plugin = selectedPlugin();
    if (!plugin) return;
    await performBrowse(plugin, '', page, options);
  };

  const handleSearch = async (page: number = 1, options?: { bypassCache?: boolean }) => {
    const plugin = selectedPlugin();
    if (!plugin) return;
    const query = searchQuery().trim();
    await performBrowse(plugin, query, page, options);
  };

  const retryCurrentBrowse = () => {
    if (searchQuery().trim()) {
      void handleSearch(currentPage(), { bypassCache: true });
    } else {
      void loadHome(currentPage(), { bypassCache: true });
    }
  };

  const handleNextPage = () => {
    const next = currentPage() + 1;
    const plugin = selectedPlugin();
    const query = searchQuery();
    const sort = sortValue();
    const filters = filterValues();
    setCurrentPage(next);
    syncUrlParams(plugin, query, next, sort, filters);
    if (query.trim()) {
      void handleSearch(next);
    } else {
      void loadHome(next);
    }
  };

  const handlePrevPage = () => {
    const current = currentPage();
    if (current <= 1) return;
    const prev = current - 1;
    const plugin = selectedPlugin();
    const query = searchQuery();
    const sort = sortValue();
    const filters = filterValues();
    setCurrentPage(prev);
    syncUrlParams(plugin, query, prev, sort, filters);
    if (query.trim()) {
      void handleSearch(prev);
    } else {
      void loadHome(prev);
    }
  };

  let prevPlugin = '';
  let initialPluginApplied = false;

  createEffect(
    () => ({ plugin: selectedPlugin(), loading: loadingPlugins() }),
    ({ plugin, loading }) => {
      if (!plugin || loading) return;
      if (prevPlugin === plugin) return;
      prevPlugin = plugin;
      const isInitialSelection = !initialPluginApplied;
      initialPluginApplied = true;
      if (!isInitialSelection) {
        setCurrentPage(1);
        setHasNextPage(false);
        setItems([]);
        setSearchQuery('');
        setSortValue('date');
        setFilterValues({});
        setSelectionMode(false);
        setSelectedIds(new Set<string>());
        syncUrlParams(plugin, '', 1, 'date', {});
      } else {
        syncUrlParams(
          plugin,
          initialUrlState.query,
          initialUrlState.page,
          initialUrlState.sort,
          initialUrlState.filters
        );
      }
      setFilterSchema(null);
      const filterRequestId = (filtersRequestId += 1);
      const filterPlugin = plugin;
      SourcePluginService.getFilters(filterPlugin)
        .then((res) => {
          if (filterRequestId !== filtersRequestId || selectedPlugin() !== filterPlugin) return;
          if (res.success && res.filters && res.filters.length > 0) {
            setFilterSchema(res.filters);
          } else {
            setFilterSchema([]);
          }
        })
        .catch(() => {});
      if (isInitialSelection) {
        void performBrowse(plugin, initialUrlState.query.trim(), initialUrlState.page, {
          sort: initialUrlState.sort,
          filters: initialUrlState.filters,
        });
      } else {
        void performBrowse(plugin, '', 1, { sort: 'date', filters: {} });
      }
    }
  );

  const enterSelectionMode = () => {
    setSelectionMode(true);
    setSelectedIds(new Set<string>());
  };

  const exitSelectionMode = () => {
    setSelectionMode(false);
    setSelectedIds(new Set<string>());
  };

  const handleToggleSelect = (item: SourceItem, forceSelected?: boolean) => {
    const key = item.source_namespace + ':' + item.remote_id;
    setSelectedIds((prev) => {
      const next = new Set(prev);
      if (forceSelected === true) {
        next.add(key);
      } else if (forceSelected === false) {
        next.delete(key);
      } else if (next.has(key)) {
        next.delete(key);
      } else {
        next.add(key);
      }
      return next;
    });
  };

  const handleSelectAll = () => {
    setSelectedIds(new Set(items().map((item) => item.source_namespace + ':' + item.remote_id)));
  };

  const openCategoryDialogForItems = async (targets: SourceItem[]) => {
    if (targets.length === 0 || librarySubmitting()) return;
    setLibraryDialogItems(targets);
    setLibraryDialogCategoryId(undefined);
    if (targets.length === 1) {
      const item = targets[0];
      const sourceId = 'source:' + item.source_namespace + ':' + item.remote_id;
      const existing = await SourceLibraryService.getBySourceId(sourceId);
      if (existing) setLibraryDialogCategoryId(existing.category_id);
    }
    setLibraryDialogOpen(true);
  };

  const handleQuickAdd = (item: SourceItem) => {
    if (librarySubmitting()) return;
    void openCategoryDialogForItems([item]);
  };

  const handleBatchAdd = async () => {
    const targets = selectedItems();
    if (targets.length === 0) return;
    await openCategoryDialogForItems(targets);
  };

  const handleConfirmAddToCategory = async (categoryId: number) => {
    const targets = libraryDialogItems();
    if (targets.length === 0 || librarySubmitting()) return;
    setLibrarySubmitting(true);
    let successCount = 0;
    let lastError = '';
    for (const item of targets) {
      const result = await SourceLibraryService.upsert({
        source_namespace: item.source_namespace,
        remote_id: item.remote_id,
        kind: item.kind,
        category_id: categoryId,
        title: item.title || item.remote_id,
        description: item.description || item.subtitle || '',
        tags: item.tags || [],
        cover: item.cover || '',
        page_count: item.page_count || 0,
      });
      if (result.success) {
        successCount += 1;
        saveSourceSnapshot(item);
      } else if (!lastError) {
        lastError = result.error || '';
      }
    }
    if (successCount > 0) {
      if (targets.length === 1) {
        const title = targets[0].title || targets[0].remote_id;
        toastSuccess('"' + title + '" 已添加到分类');
      } else {
        toastSuccess('已添加 ' + successCount + ' 个在线条目到分类');
      }
    }
    if (successCount < targets.length) {
      toastError(lastError || (targets.length - successCount) + ' 个条目添加失败');
    }
    if (successCount > 0) {
      setLibraryDialogOpen(false);
      exitSelectionMode();
    }
    setLibrarySubmitting(false);
  };

  const libraryDialogDescription = () => {
    const targets = libraryDialogItems();
    if (targets.length > 1) return '将选中的 ' + targets.length + ' 个在线条目添加到现有分类';
    const item = targets[0];
    return item ? '将 "' + (item.title || item.remote_id) + '" 添加到现有分类' : '';
  };

  return (
    <div class="container mx-auto px-4 py-4 max-w-[1600px]">
      <div class="flex items-center justify-between mb-6">
        <div>
          <h1 class="text-2xl font-bold tracking-tight">在线源</h1>
          <p class="text-sm text-muted-foreground mt-1">浏览在线源，添加到现有分类后可按站内一致方式在线预览与阅读</p>
        </div>
        {hasSearched() && (
          <div class="flex items-center gap-2">
            {!selectionMode() ? (
              <Button variant="outline" size="sm" onClick={enterSelectionMode} disabled={loadingItems() || items().length === 0}>
                多选
              </Button>
            ) : (
              <Button variant="ghost" size="sm" onClick={exitSelectionMode}>
                <X class="h-4 w-4 mr-1" />
                取消
              </Button>
            )}
            <Button
              variant="outline"
              size="sm"
              onClick={() => {
                if (searchQuery().trim()) {
                  void handleSearch(currentPage(), { bypassCache: true });
                } else {
                  void loadHome(currentPage(), { bypassCache: true });
                }
              }}
              disabled={loadingItems()}
            >
              <RefreshCw class={`h-4 w-4 mr-2 ${loadingItems() ? 'animate-spin' : ''}`} />
              刷新
            </Button>
          </div>
        )}
      </div>

      <div class="flex flex-col gap-3 mb-6">
        <div class="flex flex-col sm:flex-row gap-3">
          <Select value={selectedPlugin()} onValueChange={setSelectedPlugin} disabled={loadingPlugins()}>
            <SelectTrigger class="w-full sm:w-[240px]">
              <SelectValue placeholder={loadingPlugins() ? '加载中...' : '选择在线源'} />
            </SelectTrigger>
            <SelectContent>
              <For each={plugins()}>
                {(p) => (
                  <SelectItem value={p.namespace}>
                    {p.name}
                  </SelectItem>
                )}
              </For>
            </SelectContent>
          </Select>

          <div class="flex-1 flex gap-2">
            <Input
              placeholder="搜索在线归档..."
              value={searchQuery()}
              onChange={(e: any) => {
                setSearchQuery(e.target.value);
                syncUrlParams(selectedPlugin(), e.target.value, currentPage(), sortValue(), filterValues());
              }}
              onKeyDown={(e: any) => {
                if (e.key === 'Enter') {
                  setCurrentPage(1);
                  syncUrlParams(selectedPlugin(), searchQuery(), 1, sortValue(), filterValues());
                  void handleSearch(1);
                }
              }}
              class="flex-1"
            />
            <Button onClick={() => {
              setCurrentPage(1);
              syncUrlParams(selectedPlugin(), searchQuery(), 1, sortValue(), filterValues());
              void handleSearch(1);
            }} disabled={loadingItems() || !selectedPlugin()}>
              <Search class="h-4 w-4 mr-2" />
              搜索
            </Button>
          </div>
        </div>

        {/* Dynamic filter bar */}
        {filterSchema() && filterSchema()!.length > 0 && (
          <div class="flex flex-wrap gap-2 items-center">
            <For each={filterSchema() ?? []}>
              {(filter) => {
                const val = () => filterValues()[filter.key];
                const applyFilter = (next: Record<string, unknown>) => {
                  setFilterValues(next);
                  syncUrlParams(selectedPlugin(), searchQuery(), 1, sortValue(), next);
                  setCurrentPage(1);
                  const plugin = selectedPlugin();
                  if (plugin) {
                    void performBrowse(plugin, searchQuery().trim(), 1, { sort: sortValue(), filters: next });
                  }
                };
                if (filter.type === 'tabs') {
                  const current = () => String(val() ?? '');
                  return (
                    <div class="flex items-center gap-1">
                      <span class="text-xs text-muted-foreground mr-1">{filter.label}</span>
                      <Button
                        variant={current() === '' ? 'default' : 'outline'}
                        size="sm"
                        onClick={() => applyFilter({ ...filterValues(), [filter.key]: '' })}
                      >
                        全部
                      </Button>
                      <For each={filter.options ?? []}>
                        {(opt) => (
                          <Button
                            variant={current() === opt.value ? 'default' : 'outline'}
                            size="sm"
                            onClick={() => applyFilter({ ...filterValues(), [filter.key]: opt.value })}
                          >
                            {opt.label}
                          </Button>
                        )}
                      </For>
                    </div>
                  );
                }
                if (filter.type === 'select') {
                  return (
                    <SourceSelectFilter
                      filter={filter}
                      value={val()}
                      onValueChange={(v) => applyFilter({ ...filterValues(), [filter.key]: v })}
                    />
                  );
                }
                if (filter.type === 'multi-select') {
                  const currentSet = () =>
                    new Set(typeof val() === 'string' && (val() as string).trim() !== '' ? (val() as string).split(',') : []);
                  return (
                    <div class="flex items-center gap-1 flex-wrap">
                      <span class="text-xs text-muted-foreground mr-1">{filter.label}</span>
                      <For each={filter.options ?? []}>
                        {(opt) => {
                          const active = () => currentSet().has(opt.value);
                          return (
                            <Button
                              variant={active() ? 'default' : 'outline'}
                              size="sm"
                              onClick={() => {
                                const nextSet = new Set(currentSet());
                                if (active()) {
                                  nextSet.delete(opt.value);
                                } else {
                                  nextSet.add(opt.value);
                                }
                                const nextVal = Array.from(nextSet).join(',');
                                applyFilter({ ...filterValues(), [filter.key]: nextVal });
                              }}
                            >
                              {opt.label}
                            </Button>
                          );
                        }}
                      </For>
                    </div>
                  );
                }
                if (filter.type === 'toggle') {
                  const active = () => Boolean(val());
                  return (
                    <Button
                      variant={active() ? 'default' : 'outline'}
                      size="sm"
                      onClick={() => applyFilter({ ...filterValues(), [filter.key]: active() ? '' : '1' })}
                    >
                      {filter.label}
                    </Button>
                  );
                }
                if (filter.type === 'text') {
                  return (
                    <Input
                      placeholder={filter.label}
                      value={String(val() ?? '')}
                      onChange={(e: any) => {
                        const next = { ...filterValues(), [filter.key]: e.target.value };
                        setFilterValues(next);
                        syncUrlParams(selectedPlugin(), searchQuery(), currentPage(), sortValue(), next);
                      }}
                      onKeyDown={(e: any) => {
                        if (e.key === 'Enter') {
                          const next = { ...filterValues(), [filter.key]: e.currentTarget.value };
                          applyFilter(next);
                        }
                      }}
                      class="w-[180px]"
                    />
                  );
                }
                if (filter.type === 'range') {
                  const rangeParts = () => {
                    const current = val();
                    const [min = '', max = ''] = typeof current === 'string' ? current.split(',') : [];
                    return { min, max };
                  };
                  return (
                    <div class="flex items-center gap-1">
                      <span class="text-xs text-muted-foreground">{filter.label}</span>
                      <Input
                        type="number"
                        placeholder="最小"
                        value={rangeParts().min}
                        onChange={(e: any) => {
                          const next = { ...filterValues(), [filter.key]: `${e.target.value},${rangeParts().max}` };
                          setFilterValues(next);
                          syncUrlParams(selectedPlugin(), searchQuery(), currentPage(), sortValue(), next);
                        }}
                        onKeyDown={(e: any) => {
                          if (e.key === 'Enter') {
                            const next = { ...filterValues(), [filter.key]: `${e.currentTarget.value},${rangeParts().max}` };
                            applyFilter(next);
                          }
                        }}
                        class="w-[80px]"
                      />
                      <span class="text-muted-foreground">-</span>
                      <Input
                        type="number"
                        placeholder="最大"
                        value={rangeParts().max}
                        onChange={(e: any) => {
                          const next = { ...filterValues(), [filter.key]: `${rangeParts().min},${e.target.value}` };
                          setFilterValues(next);
                          syncUrlParams(selectedPlugin(), searchQuery(), currentPage(), sortValue(), next);
                        }}
                        onKeyDown={(e: any) => {
                          if (e.key === 'Enter') {
                            const next = { ...filterValues(), [filter.key]: `${rangeParts().min},${e.currentTarget.value}` };
                            applyFilter(next);
                          }
                        }}
                        class="w-[80px]"
                      />
                    </div>
                  );
                }
                return null;
              }}
            </For>
          </div>
        )}
      </div>

      <SourceHomeGrid
        items={items()}
        loading={loadingItems()}
        error={browseError()}
        onRetry={retryCurrentBrowse}
        onAddToCategory={handleQuickAdd}
        onToggleSelect={handleToggleSelect}
        onRequestEnterSelection={enterSelectionMode}
        selectionMode={selectionMode()}
        selectedIds={selectedIds()}
        hasSearched={hasSearched()}
      />

      {items().length > 0 && (
        <div ref={(node) => setPaginationEl(node ?? null)} class="flex items-center justify-center gap-3 mt-6">
          <Button
            variant="outline"
            size="sm"
            disabled={currentPage() <= 1 || loadingItems()}
            onClick={handlePrevPage}
          >
            <ChevronLeft class="h-4 w-4 mr-1" />
            上一页
          </Button>
          <span class="text-sm text-muted-foreground min-w-[3rem] text-center">
            第 {currentPage()} 页
          </span>
          <Button
            variant="outline"
            size="sm"
            disabled={!hasNextPage() || loadingItems()}
            onClick={handleNextPage}
          >
            下一页
            <ChevronRight class="h-4 w-4 ml-1" />
          </Button>
        </div>
      )}

      <CategoryPickerDialog
        open={libraryDialogOpen()}
        onOpenChange={setLibraryDialogOpen}
        title={libraryDialogItems().length > 1 ? '批量添加到分类' : '添加到分类'}
        description={libraryDialogDescription()}
        confirmLabel="确认添加"
        initialCategoryId={libraryDialogCategoryId()}
        loading={librarySubmitting()}
        onConfirm={handleConfirmAddToCategory}
      />

      {/* Selection toolbar */}
      {selectionMode() && (
        <div class="fixed bottom-6 left-1/2 z-50 -translate-x-1/2">
          <div class="flex items-center gap-3 rounded-full border bg-background/95 px-5 py-2.5 shadow-lg backdrop-blur-sm">
            <span class="text-sm font-medium min-w-[4rem] text-center">
              已选 {selectedIds().size}
            </span>
            <div class="h-5 w-px bg-border" />
            <Button
              variant="ghost"
              size="sm"
              class="h-8 px-3 text-xs"
              onClick={handleSelectAll}
            >
              全选
            </Button>
            <Button
              variant="secondary"
              size="sm"
              class="h-8 px-4 text-xs"
              disabled={selectedIds().size === 0 || librarySubmitting()}
              onClick={handleBatchAdd}
            >
              {librarySubmitting() ? (
                <Spinner class="h-3.5 w-3.5 mr-1.5" />
              ) : (
                <FolderPlus class="h-3.5 w-3.5 mr-1.5" />
              )}
              添加到分类
            </Button>
            <div class="h-5 w-px bg-border" />
            <Button variant="ghost" size="sm" class="h-8 px-3 text-xs" onClick={exitSelectionMode}>
              <X class="h-3.5 w-3.5 mr-1" />
              取消
            </Button>
          </div>
        </div>
      )}
    </div>
  );
}
