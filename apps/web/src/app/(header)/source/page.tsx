import { createEffect, createMemo, createSignal, createTrackedEffect, For, onSettled, Show } from 'solid-js';
import { useLocation, useNavigate } from '@solidjs/router';
import {
  Search,
  Globe,
  Download,
  RefreshCw,
  ChevronLeft,
  ChevronRight,
  X,
  BookOpen,
} from '@lucide/solid';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Badge } from '@/components/ui/badge';
import { Spinner } from '@/components/ui/spinner';
import { BaseMediaCard } from '@/components/ui/base-media-card';
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from '@/components/ui/select';
import {
  Dialog,
  DialogContent,
  DialogHeader,
  DialogTitle,
  DialogDescription,
} from '@/components/ui/dialog';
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
import { CategoryService, type Category } from '@/lib/services/category-service';
import { TaskPoolService } from '@/lib/services/taskpool-service';

function SourceMediaCard(props: {
  item: SourceItem;
  onDownload?: (item: SourceItem) => void;
  onToggleSelect?: (item: SourceItem, selected: boolean) => void;
  onRequestEnterSelection?: () => void;
  selectionMode?: boolean;
  selected?: boolean;
  index?: number;
}) {
	  const itemKey = () => `${props.item.source_namespace}:${props.item.remote_id}`;
	  const archiveId = () => `source:${props.item.source_namespace}:${props.item.remote_id}`;
	  const detailPath = () =>
	    props.item.kind === 'tankoubon'
	      ? `/tankoubon?id=${encodeURIComponent(archiveId())}`
	      : `/archive?id=${encodeURIComponent(archiveId())}`;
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
	      ? `/reader?id=source:${encodeURIComponent(namespace)}:${encodeURIComponent(remoteId)}${props.item.kind === 'tankoubon' ? `&tankoubon=${encodeURIComponent(props.item.remote_id)}` : ''}`
	      : detailPath();
	  };

	  let fetchRef = false;
	  const [cardEl, setCardEl] = createSignal<HTMLDivElement | undefined>(undefined);
	  const [coverVisible, setCoverVisible] = createSignal(false);
	  const [coverAssetId, setCoverAssetId] = createSignal<number | null>(null);
	  const [coverReady, setCoverReady] = createSignal(false);

	  // Covers that already point at a local asset (or inline data URL) need no placeholder resolution.
	  const coverIsLocalAsset = () => {
	    const cover = props.item.cover ?? '';
	    return cover.startsWith('/api/assets/') || cover.startsWith('data:');
	  };

	  // Lazy cover: fetch /cover to get asset ID, switch from raw URL to local asset
	  createTrackedEffect(() => {
	    if (!coverVisible() || !props.item.cover || coverIsLocalAsset()) return;
	    if (fetchRef) return; // guard against repeated fetches
	    fetchRef = true;
	    const sourceId = archiveId();
	    void fetch(`/api/archives/${encodeURIComponent(sourceId)}/cover`)
	      .then((res) => res.json())
	      .then((data) => {
	        if (data?.cover_asset_id > 0) {
	          setCoverAssetId(data.cover_asset_id);
	        }
	      })
	      .catch(() => {});
	  });

	  // Reset probe state when the asset id changes (e.g. remount / new card)
	  createTrackedEffect(() => {
	    coverAssetId();
	    setCoverReady(false);
	  });

	  // Probe placeholder asset until the file is installed.
	  // Backend returns 404 for the missing file; browsers don't cache 4xx,
	  // so each retry re-requests. Once installed, the 200 is cached and the
	  // <img> in BaseMediaCard hits that cache with the same URL.
	  createTrackedEffect(() => {
	    const assetId = coverAssetId();
	    const ready = coverReady();
	    if (!assetId || ready) return;
	    let cancelled = false;
	    let timer: ReturnType<typeof setTimeout> | null = null;
	    const probe = new Image();
	    let attempt = 1;
	    const maxAttempts = 20;
	    const tick = () => {
	      if (cancelled) return;
	      const url = `/api/assets/${assetId}`;
	      probe.onload = () => {
	        if (cancelled) return;
	        setCoverReady(true);
	      };
	      probe.onerror = () => {
	        if (cancelled || attempt >= maxAttempts) return;
	        attempt += 1;
	        timer = setTimeout(tick, 1500);
	      };
	      probe.src = url;
	    };
	    tick();
	    return () => {
	      cancelled = true;
	      if (timer) clearTimeout(timer);
	      probe.onload = null;
	      probe.onerror = null;
	      probe.src = '';
	    };
	  });

	  // Show local asset once the placeholder file is installed; otherwise raw URL fallback
	  const coverUrl = () =>
	    coverReady() && coverAssetId()
	      ? `/api/assets/${coverAssetId()}`
	      : (props.item.cover || '');

  // IntersectionObserver to trigger cover fetch
  createTrackedEffect(() => {
    const item = props.item;
    const element = cardEl();
    if (!item.cover) return;
    if (element === undefined) return;
    if (!element || typeof IntersectionObserver === 'undefined') {
      setCoverVisible(true);
      return;
    }
    const observer = new IntersectionObserver((entries) => {
      if (entries.some((entry) => entry.isIntersecting)) {
        setCoverVisible(true);
        observer.disconnect();
      }
    }, { rootMargin: '600px 0px' });
    observer.observe(element);
    return () => observer.disconnect();
  });

  return (
    <div ref={(node) => setCardEl(node)}>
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
        ? `${props.item.children?.length || 0} 档案`
        : `${props.item.page_count || 0} 页`}
      detailPath={detailPath()}
      readerPath={readerPath()}
      onDownload={props.onDownload ? () => props.onDownload?.(props.item) : undefined}
      canDownload={Boolean(props.onDownload)}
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
    </div>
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
  onDownload?: (item: SourceItem) => void;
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
            <p class="text-sm">{props.hasSearched ? '没有找到结果' : '请选择在线源插件并搜索'}</p>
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
                  onDownload={props.onDownload}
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

  const [downloadOpen, setDownloadOpen] = createSignal(false);
  const [downloadItem, setDownloadItem] = createSignal<SourceItem | null>(null);
  const [categories, setCategories] = createSignal<Category[]>([]);
  const [selectedCategory, setSelectedCategory] = createSignal<string>('');
  const [downloading, setDownloading] = createSignal(false);
  const [quickDownloadId, setQuickDownloadId] = createSignal<string>('');

  // Selection mode
  const [selectionMode, setSelectionMode] = createSignal(false);
  const [selectedIds, setSelectedIds] = createSignal<Set<string>>(new Set());

  const selectedItems = createMemo(() => {
    return items().filter((item) => selectedIds().has(`${item.source_namespace}:${item.remote_id}`));
  });

  // Active download tracking for completion toasts
  interface ActiveDownload {
    taskId: number;
    title: string;
    kind: 'archive' | 'tankoubon';
  }
  const [activeDownloads, setActiveDownloads] = createSignal<ActiveDownload[]>([]);
  const subscribedTaskIds = new Set<number>();

  createTrackedEffect(() => {
    const downloads = activeDownloads();
    const unsubscribes: (() => void)[] = [];
    for (const dl of downloads) {
      if (subscribedTaskIds.has(dl.taskId)) continue;
      subscribedTaskIds.add(dl.taskId);
      const unsub = TaskPoolService.subscribeTask(dl.taskId, {
        onDone: (task) => {
          setActiveDownloads((prev) => prev.filter((d) => d.taskId !== dl.taskId));
          subscribedTaskIds.delete(dl.taskId);
          if (task.status === 'completed') {
            let archiveId: string | undefined;
            let tankoubonId: string | undefined;
            try {
              const result = JSON.parse(task.result || '{}') as Record<string, unknown>;
              // 同时接受 string 和 number 类型的 ID，兼容不同序列化路径
              const rawAid = result.archive_id;
              if (typeof rawAid === 'string' && rawAid) archiveId = rawAid;
              else if (typeof rawAid === 'number' && rawAid > 0) archiveId = String(rawAid);
              const rawTid = result.tankoubon_id;
              if (typeof rawTid === 'string' && rawTid) tankoubonId = rawTid;
              else if (typeof rawTid === 'number' && rawTid > 0) tankoubonId = String(rawTid);
            } catch {
              // ignore parse errors
            }
            const localId = dl.kind === 'tankoubon' ? tankoubonId : archiveId;
            const openPath = dl.kind === 'tankoubon' && localId
              ? `/tankoubon?id=${encodeURIComponent(localId)}`
              : archiveId
                ? `/archive?id=${encodeURIComponent(archiveId)}`
                : undefined;
            toastSuccess(`"${dl.title}" 下载完成`, {
              action: openPath
                ? {
                    label: '打开',
                    onClick: () => navigate(openPath),
                  }
                : undefined,
            });
          } else if (task.status === 'failed') {
            toastError(`"${dl.title}" 下载失败：${task.message || '未知错误'}`);
          }
        },
        onError: () => {
          setActiveDownloads((prev) => prev.filter((d) => d.taskId !== dl.taskId));
          subscribedTaskIds.delete(dl.taskId);
        },
      });
      unsubscribes.push(unsub);
    }
    return () => {
      for (const unsub of unsubscribes) {
        unsub();
      }
    };
  });

  onSettled(() => {
    SourcePluginService.listSourcePlugins()
      .then((data) => {
        const enabled = data.filter((p) => p.enabled);
        setPlugins(enabled);
        if (!initialUrlState.plugin && enabled.length > 0) {
          setSelectedPlugin(enabled[0].namespace);
        }
      })
      .catch(() => toastError('加载在线源插件列表失败'))
      .finally(() => setLoadingPlugins(false));
  });

  const handleBrowseResult = (result: SourceBrowseResult) => {
    if (result.success && result.data?.items) {
      setItems(result.data.items);
      setHasNextPage(result.data.next_page != null);
    } else {
      setItems([]);
      setHasNextPage(false);
      if (result.error) {
        toastError(result.error);
      }
    }
  };

  const loadHome = async (page: number = 1) => {
    const plugin = selectedPlugin();
    if (!plugin) return;
    const sort = sortValue();
    const filters = filterValues();
    setLoadingItems(true);
    setHasSearched(true);
    const result = await SourcePluginService.home(plugin, { page, sort, ...filters });
    handleBrowseResult(result);
    setLoadingItems(false);
  };

  const handleSearch = async (page: number = 1) => {
    const plugin = selectedPlugin();
    const query = searchQuery().trim();
    if (!plugin || !query) return;
    const sort = sortValue();
    const filters = filterValues();
    setLoadingItems(true);
    setHasSearched(true);
    const result = await SourcePluginService.search(plugin, query, page, { sort, ...filters });
    handleBrowseResult(result);
    setLoadingItems(false);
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
    () => selectedPlugin(),
    (plugin) => {
      if (!plugin) return;
      if (prevPlugin !== plugin) {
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
        // Load filter schema for this plugin
        SourcePluginService.getFilters(plugin).then((res) => {
          if (res.success && res.filters && res.filters.length > 0) {
            setFilterSchema(res.filters);
          }
        }).catch(() => {});
        if (isInitialSelection && initialUrlState.query.trim()) {
          void handleSearch(initialUrlState.page);
        } else {
          void loadHome(isInitialSelection ? initialUrlState.page : 1);
        }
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
    const key = `${item.source_namespace}:${item.remote_id}`;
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
    setSelectedIds(new Set(items().map((i) => `${i.source_namespace}:${i.remote_id}`)));
  };

  const handleBatchDownload = async () => {
    const itemsToDownload = selectedItems();
    if (itemsToDownload.length === 0) return;
    setQuickDownloadId('batch');
    const failed: string[] = [];
    const newDownloads: ActiveDownload[] = [];

    // Auto-download with first enabled category
    let defaultCatId = 0;
    try {
      const cats = await CategoryService.getAllCategories();
      const enabledCats = cats.filter((c) => c.enabled !== false);
      if (enabledCats.length === 0) {
        toastError('没有可用的分类，请先在设置中启用一个分类');
        setQuickDownloadId('');
        return;
      }
      defaultCatId = enabledCats[0].id;
    } catch {
      // pass
    }

    for (const item of itemsToDownload) {
      try {
        const dlResult = await SourcePluginService.download(
          item.source_namespace,
          item.remote_id,
          defaultCatId,
          item.kind
        );
        if (dlResult.success && dlResult.task_id) {
          newDownloads.push({
            taskId: dlResult.task_id,
            title: item.title || item.remote_id,
            kind: item.kind,
          });
        } else {
          failed.push(item.remote_id);
        }
      } catch {
        failed.push(item.remote_id);
      }
    }

    if (newDownloads.length > 0) {
      setActiveDownloads((prev) => [...prev, ...newDownloads]);
    }

    const total = itemsToDownload.length;
    if (failed.length === 0) {
      toastSuccess(`已创建 ${total} 个下载任务`);
    } else {
      toastSuccess(`已创建 ${total - failed.length} 个任务，${failed.length} 个失败`);
    }
    setQuickDownloadId('');
    exitSelectionMode();
  };

  const openDownloadDialog = async (item: SourceItem) => {
    setDownloadItem(item);
    setDownloadOpen(true);
    setCategories([]);
    setSelectedCategory('');
    try {
      const cats = await CategoryService.getAllCategories();
      const enabledCats = cats.filter((c) => c.enabled !== false);
      setCategories(enabledCats);
      if (enabledCats.length === 1) {
        setSelectedCategory(String(enabledCats[0].id));
      }
    } catch {
      toastError('加载分类列表失败');
    }
  };

  const handleQuickDownload = async (item: SourceItem) => {
    if (!selectedPlugin() || quickDownloadId()) return;
    setQuickDownloadId(`${item.source_namespace}:${item.remote_id}`);
    await openDownloadDialog(item);
    setQuickDownloadId('');
  };

  const handleConfirmDownload = async () => {
    const item = downloadItem();
    const category = selectedCategory();
    if (!item || !category) return;
    setDownloading(true);
    const result = await SourcePluginService.download(
      item.source_namespace,
      item.remote_id,
      Number(category),
      item.kind
    );
    if (result.success && result.task_id) {
      toastSuccess('下载任务已创建');
      setActiveDownloads((prev) => [
        ...prev,
        {
          taskId: result.task_id!,
          title: item.title || item.remote_id,
          kind: item.kind,
        },
      ]);
      setDownloadOpen(false);
    } else {
      toastError(result.error || '创建下载任务失败');
    }
    setDownloading(false);
  };

  return (
    <div class="container mx-auto px-4 py-4 max-w-[1600px]">
      <div class="flex items-center justify-between mb-6">
        <div>
          <h1 class="text-2xl font-bold tracking-tight">在线源</h1>
          <p class="text-sm text-muted-foreground mt-1">浏览在线归档源并一键下载到服务器</p>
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
            <Button variant="outline" size="sm" onClick={() => void loadHome(currentPage())} disabled={loadingItems()}>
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
                  syncUrlParams(selectedPlugin(), searchQuery(), 1, sortValue(), filterValues());
                  void handleSearch(1);
                }
              }}
              class="flex-1"
            />
            <Button onClick={() => {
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
                  if (searchQuery().trim()) {
                    void handleSearch(1);
                  } else {
                    void loadHome(1);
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
        onDownload={handleQuickDownload}
        onToggleSelect={handleToggleSelect}
        onRequestEnterSelection={enterSelectionMode}
        selectionMode={selectionMode()}
        selectedIds={selectedIds()}
        hasSearched={hasSearched()}
      />

      {items().length > 0 && (
        <div class="flex items-center justify-center gap-3 mt-6">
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

      <Dialog open={downloadOpen()} onOpenChange={setDownloadOpen}>
        <DialogContent class="max-w-md p-0 gap-0">
          <DialogHeader class="p-6 pb-0">
            <DialogTitle>选择目标分类</DialogTitle>
            <DialogDescription>
              将 <span class="font-medium text-foreground">{downloadItem()?.title || '归档'}</span> 下载到本地
            </DialogDescription>
          </DialogHeader>

          <div class="p-6 space-y-6">
            <div class="space-y-2">
              <label class="text-sm font-medium">目标分类</label>
              <Select value={selectedCategory()} onValueChange={setSelectedCategory}>
                <SelectTrigger>
                  <SelectValue placeholder="选择分类..." />
                </SelectTrigger>
                <SelectContent>
                  <For each={categories().filter((c) => c.enabled !== false)}>
                    {(c) => (
                      <SelectItem value={String(c.id)}>
                        {c.name}
                      </SelectItem>
                    )}
                  </For>
                </SelectContent>
              </Select>
            </div>

            <div class="flex items-center justify-end gap-3">
              <Button variant="ghost" size="sm" onClick={() => setDownloadOpen(false)} disabled={downloading()}>
                取消
              </Button>
              <Button
                size="sm"
                onClick={handleConfirmDownload}
                disabled={downloading() || !selectedCategory()}
              >
                {downloading() ? <Spinner class="h-4 w-4 mr-2" /> : <Download class="h-4 w-4 mr-2" />}
                确认下载
              </Button>
            </div>
          </div>
        </DialogContent>
      </Dialog>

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
              disabled={selectedIds().size === 0 || quickDownloadId() === 'batch'}
              onClick={handleBatchDownload}
            >
              {quickDownloadId() === 'batch' ? (
                <Spinner class="h-3.5 w-3.5 mr-1.5" />
              ) : (
                <Download class="h-3.5 w-3.5 mr-1.5" />
              )}
              下载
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
