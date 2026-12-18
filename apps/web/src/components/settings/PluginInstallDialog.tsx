import { createEffect, createMemo, createSignal, For, Show } from 'solid-js';
import { Dialog, DialogBody, DialogContent, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { Spinner } from '@/components/ui/spinner';
import { Tabs, TabsContent, TabsList, TabsTrigger } from '@/components/ui/tabs';
import { useLanguage } from '@/contexts/LanguageContext';
import {
  PluginService,
  type PluginCatalogEntry,
  type PluginCatalogSource,
} from '@/lib/services/plugin-service';
import { Download, Package, RefreshCw, Search, Check, AlertTriangle } from '@lucide/solid';
import { extractApiError } from '@/lib/utils/api-utils';
import { Badge } from '@/components/ui/badge';

const PLUGIN_TYPE_COLORS: Record<string, string> = {
  metadata: 'bg-blue-100 text-blue-800 dark:bg-blue-900 dark:text-blue-200',
  download: 'bg-green-100 text-green-800 dark:bg-green-900 dark:text-green-200',
  login: 'bg-purple-100 text-purple-800 dark:bg-purple-900 dark:text-purple-200',
  script: 'bg-orange-100 text-orange-800 dark:bg-orange-900 dark:text-orange-200',
  source: 'bg-cyan-100 text-cyan-800 dark:bg-cyan-900 dark:text-cyan-200',
};

function pluginTypeColor(type?: string): string {
  const key = (type || '').trim().toLowerCase();
  return PLUGIN_TYPE_COLORS[key] || 'bg-gray-100 text-gray-800 dark:bg-gray-900 dark:text-gray-200';
}

interface PluginInstallDialogProps {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  onInstalled?: () => void;
}

type CatalogEntry = PluginCatalogEntry & { source_url: string };

function formatBytes(bytes?: number): string {
  if (!bytes || bytes <= 0) return '';
  const mb = bytes / (1024 * 1024);
  if (mb >= 1) return `${mb.toFixed(1)} MB`;
  return `${Math.max(1, Math.round(bytes / 1024))} KB`;
}

function entryName(entry: PluginCatalogEntry): string {
  return (entry.plugin || entry.artifact || '')
    .replace(/-wasip1\.wasm$/, '')
    .replace(/-wasip1$/, '');
}

/** release 资产名：优先用清单里的 asset，否则按 <plugin>.wasm 拼 */
function releaseAsset(entry: PluginCatalogEntry): string {
  if (entry.asset) return entry.asset;
  const base = entry.plugin || '';
  if (base) return base.toLowerCase().endsWith('.wasm') ? base : `${base}.wasm`;
  return entry.artifact || '';
}

function entryNamespace(entry: PluginCatalogEntry): string {
  return (entry.namespace || entryName(entry)).trim().toLowerCase();
}

function entryKey(entry: PluginCatalogEntry): string {
  return entryNamespace(entry) || releaseAsset(entry).toLowerCase();
}

/** 合并多源同名插件时优先保留元数据更完整的一条 */
function catalogRichness(entry: PluginCatalogEntry): number {
  return (entry.namespace ? 1 : 0)
    + (entry.name ? 1 : 0)
    + (entry.description ? 1 : 0)
    + (entry.icon ? 1 : 0)
    + ((entry.pre?.length ?? 0) > 0 ? 1 : 0);
}

function EntryIcon(props: {
  entry: CatalogEntry;
  size: 'sm' | 'lg';
  broken: boolean;
  onBroken: (key: string) => void;
}) {
  const key = () => entryKey(props.entry);
  const icon = () => (props.entry.icon || '').trim();
  const letter = () => (props.entry.name || entryName(props.entry) || '?').trim().charAt(0).toUpperCase();
  const box = () => (props.size === 'lg' ? 'h-12 w-12' : 'h-9 w-9');
  return (
    <Show
      when={icon() && !props.broken}
      fallback={
        <div class={`${box()} flex shrink-0 items-center justify-center rounded-md bg-muted text-base font-semibold text-muted-foreground`}>
          {letter() || <Package class="h-4 w-4" />}
        </div>
      }
    >
      <img
        src={icon()}
        alt=""
        class={`${box()} shrink-0 rounded-md border object-cover`}
        onError={() => props.onBroken(key())}
      />
    </Show>
  );
}

export function PluginInstallDialog(props: PluginInstallDialogProps) {
  const { t } = useLanguage();
  const [activeTab, setActiveTab] = createSignal('store');

  // 自定义安装（URL / 上传）
  const [url, setUrl] = createSignal('');
  const [installing, setInstalling] = createSignal(false);
  const [uploading, setUploading] = createSignal(false);
  const [dragging, setDragging] = createSignal(false);
  const [file, setFile] = createSignal<File | null>(null);
  const [error, setError] = createSignal('');
  let fileInputRef: HTMLInputElement | undefined;

  // 插件商店
  const [catalogLoading, setCatalogLoading] = createSignal(false);
  const [catalogError, setCatalogError] = createSignal('');
  const [sources, setSources] = createSignal<PluginCatalogSource[]>([]);
  const [failedSources, setFailedSources] = createSignal<PluginCatalogSource[]>([]);
  const [entries, setEntries] = createSignal<CatalogEntry[]>([]);
  const [sourceFilter, setSourceFilter] = createSignal('');
  const [query, setQuery] = createSignal('');
  const [installingKey, setInstallingKey] = createSignal('');
  const [installedNamespaces, setInstalledNamespaces] = createSignal<Set<string>>(new Set());
  const [installedAssets, setInstalledAssets] = createSignal<Record<string, boolean>>({});
  const [brokenIcons, setBrokenIcons] = createSignal<Record<string, boolean>>({});

  const loadCatalog = async () => {
    setCatalogLoading(true);
    setCatalogError('');
    try {
      const [catalogSources, installed] = await Promise.all([
        PluginService.getCatalog(),
        PluginService.getAllPlugins().catch(() => []),
      ]);
      const okSources = catalogSources.filter(
        (s) => s.ok && s.catalog && Array.isArray(s.catalog.plugins)
      );
      const failed = catalogSources.filter((s) => !s.ok);

      const merged: CatalogEntry[] = [];
      const indexByAsset = new Map<string, number>();
      for (const source of okSources) {
        for (const plugin of source.catalog!.plugins) {
          const assetKey = releaseAsset(plugin).toLowerCase();
          if (!assetKey) continue;
          const candidate: CatalogEntry = { ...plugin, source_url: source.url };
          const existingIndex = indexByAsset.get(assetKey);
          if (existingIndex === undefined) {
            indexByAsset.set(assetKey, merged.length);
            merged.push(candidate);
          } else if (catalogRichness(candidate) > catalogRichness(merged[existingIndex])) {
            merged[existingIndex] = candidate;
          }
        }
      }

      setSources(okSources);
      setFailedSources(failed);
      setEntries(merged);
      setSourceFilter('');
      setInstalledNamespaces(
        new Set(
          installed
            .filter((p) => p.installed !== false)
            .map((p) => (p.namespace || '').trim().toLowerCase())
            .filter((ns) => ns.length > 0)
        )
      );
      setInstalledAssets({});
      setBrokenIcons({});

      if (okSources.length === 0 && failed.length > 0) {
        setCatalogError(
          failed.map((s) => `${s.url}: ${s.error || 'failed'}`).join('\n')
        );
      }
    } catch (e) {
      setSources([]);
      setFailedSources([]);
      setEntries([]);
      setCatalogError(extractApiError(e, t('settings.pluginStoreLoadFailed')));
    } finally {
      setCatalogLoading(false);
    }
  };

  createEffect(
    () => props.open,
    (open) => {
      if (!open) return;
      setActiveTab('store');
      setUrl('');
      setFile(null);
      setError('');
      setQuery('');
      void loadCatalog();
    }
  );

  const byNamespace = createMemo(() => {
    const map = new Map<string, CatalogEntry>();
    for (const entry of entries()) {
      const ns = entryNamespace(entry);
      if (ns && !map.has(ns)) map.set(ns, entry);
    }
    return map;
  });

  const resolvePlan = (entry: CatalogEntry): { plan: CatalogEntry[]; missing: string[] } => {
    const plan: CatalogEntry[] = [];
    const missing: string[] = [];
    const visited = new Set<string>();
    const namespaces = byNamespace();
    const installed = installedNamespaces();
    const walk = (current: CatalogEntry, depth: number) => {
      if (depth > 5) return;
      const selfNs = entryNamespace(current);
      for (const raw of current.pre || []) {
        const ns = (raw || '').trim().toLowerCase();
        if (!ns || ns === selfNs || visited.has(ns)) continue;
        if (installed.has(ns)) continue;
        const dep = namespaces.get(ns);
        if (!dep) {
          if (!missing.includes(ns)) missing.push(ns);
          continue;
        }
        visited.add(ns);
        walk(dep, depth + 1);
        plan.push(dep);
      }
    };
    walk(entry, 0);
    return { plan, missing };
  };

  const filteredEntries = createMemo(() => {
    const q = query().trim().toLowerCase();
    const filter = sourceFilter();
    return entries().filter((entry) => {
      if (filter && entry.source_url !== filter) return false;
      if (!q) return true;
      return [entry.name, entry.namespace, entryName(entry), entry.description, entry.artifact]
        .filter(Boolean)
        .some((value) => String(value).toLowerCase().includes(q));
    });
  });

  const markInstalled = (entry: PluginCatalogEntry) => {
    const ns = entryNamespace(entry);
    if (ns) {
      setInstalledNamespaces((prev) => {
        const next = new Set(prev);
        next.add(ns);
        return next;
      });
    }
    const asset = releaseAsset(entry);
    if (asset) {
      setInstalledAssets((prev) => ({ ...prev, [asset]: true }));
    }
  };

  const handleCatalogInstall = async (entry: CatalogEntry) => {
    const asset = releaseAsset(entry);
    if (!entry.source_url || !asset) return;

    const { plan, missing } = resolvePlan(entry);
    if (missing.length > 0) {
      setCatalogError(`${t('settings.pluginStoreMissingDep')}: ${missing.join(', ')}`);
      return;
    }

    setInstallingKey(entryKey(entry));
    setCatalogError('');
    try {
      for (const dep of plan) {
        const depAsset = releaseAsset(dep);
        if (!dep.source_url || !depAsset) continue;
        await PluginService.installPlugin(`${dep.source_url}/${depAsset}`);
        markInstalled(dep);
      }
      await PluginService.installPlugin(`${entry.source_url}/${asset}`);
      markInstalled(entry);
      props.onInstalled?.();
    } catch (e) {
      setCatalogError(extractApiError(e, t('settings.pluginInstallFailed')));
    } finally {
      setInstallingKey('');
    }
  };

  const handleInstallFromUrl = async () => {
    const currentUrl = url();
    if (!currentUrl.trim()) {
      setError(t('settings.pluginInstallUrlRequired') || 'URL is required');
      return;
    }

    if (!currentUrl.toLowerCase().endsWith('.wasm')) {
      setError(t('settings.pluginInstallUrlInvalid') || 'URL must point to a .wasm file');
      return;
    }

    setInstalling(true);
    setError('');

    try {
      await PluginService.installPlugin(currentUrl);
      props.onOpenChange(false);
      setUrl('');
      setFile(null);
      props.onInstalled?.();
    } catch (e) {
      setError(extractApiError(e, t('settings.pluginInstallFailed')));
    } finally {
      setInstalling(false);
    }
  };

  const setSelectedFile = (next: File | null) => {
    setError('');
    if (!next) {
      setFile(null);
      return;
    }
    if (!next.name.toLowerCase().endsWith('.wasm')) {
      setError(t('settings.pluginUploadFileInvalid') || 'Please select a .wasm plugin file');
      setFile(null);
      return;
    }
    setFile(next);
  };

  const handleFileChange = (event: Event) => {
    const input = event.currentTarget as HTMLInputElement;
    const next = input.files?.[0] ?? null;
    input.value = '';
    setSelectedFile(next);
  };

  const handleDrop = (event: DragEvent) => {
    event.preventDefault();
    event.stopPropagation();
    setDragging(false);
    const next = event.dataTransfer?.files?.[0] ?? null;
    setSelectedFile(next);
  };

  const handleDragOver = (event: DragEvent) => {
    event.preventDefault();
    event.stopPropagation();
    setDragging(true);
  };

  const handleDragLeave = (event: DragEvent) => {
    event.preventDefault();
    event.stopPropagation();
    setDragging(false);
  };

  const handleUploadInstall = async () => {
    const currentFile = file();
    if (!currentFile) {
      setError(t('settings.pluginUploadFileInvalid') || 'Please select a .wasm plugin file');
      return;
    }
    setUploading(true);
    setError('');
    try {
      await PluginService.uploadPlugin(currentFile);
      props.onOpenChange(false);
      setUrl('');
      setFile(null);
      props.onInstalled?.();
    } catch (e) {
      setError(extractApiError(e, t('settings.pluginUploadFailed')));
    } finally {
      setUploading(false);
    }
  };

  const handleCancel = () => {
    setUrl('');
    setFile(null);
    setError('');
    props.onOpenChange(false);
  };

  return (
    <Dialog open={props.open} onOpenChange={props.onOpenChange}>
      <DialogContent size="xl" class="w-[min(92vw,72rem)]">
        <DialogHeader>
          <DialogTitle class="flex items-center space-x-2 text-base sm:text-lg">
            <Download class="w-5 h-5" />
            <span>{t('settings.pluginInstall')}</span>
          </DialogTitle>
        </DialogHeader>

        <DialogBody class="flex min-h-[60vh] flex-col">
          <Tabs value={activeTab()} onValueChange={setActiveTab} class="flex flex-1 flex-col">
            <TabsList class="grid w-full grid-cols-2">
              <TabsTrigger value="store">{t('settings.pluginStore')}</TabsTrigger>
              <TabsTrigger value="custom">{t('settings.pluginCustomInstall')}</TabsTrigger>
            </TabsList>

            <TabsContent value="store" class="mt-4 flex flex-1 flex-col gap-3">
              <div class="flex items-start justify-between gap-2">
                <div class="min-w-0 text-xs text-muted-foreground">
                  {sources().length === 1 ? (
                    <div class="truncate">
                      {t('settings.pluginStoreSource')}: {sources()[0].url}
                    </div>
                  ) : sources().length > 1 ? (
                    <div class="truncate">
                      {t('settings.pluginStoreSource')}: {sources().length}
                      {failedSources().length > 0 ? ` (+${failedSources().length} failed)` : ''}
                    </div>
                  ) : (
                    <div>{t('settings.pluginStoreSourceHint')}</div>
                  )}
                </div>
                <Button
                  type="button"
                  variant="outline"
                  size="sm"
                  onClick={() => void loadCatalog()}
                  disabled={catalogLoading()}
                >
                  <RefreshCw class={`mr-1 h-4 w-4 ${catalogLoading() ? 'animate-spin' : ''}`} />
                  {t('settings.pluginStoreRefresh')}
                </Button>
              </div>

              <div class="flex gap-2">
                <div class="relative flex-1">
                  <Search class="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-muted-foreground" />
                  <Input
                    value={query()}
                    onChange={(e: any) => setQuery(e.target.value)}
                    placeholder={t('settings.pluginStoreSearch')}
                    class="pl-9"
                  />
                </div>
                <Show when={sources().length > 1}>
                  <select
                    value={sourceFilter()}
                    onChange={(e: any) => setSourceFilter(e.target.value)}
                    class="h-9 max-w-[40%] rounded-md border border-input bg-background px-2 text-sm"
                  >
                    <option value="">{t('settings.pluginStoreSourceFilterAll')}</option>
                    <For each={sources()}>
                      {(source) => (
                        <option value={source.url}>
                          {source.url.replace(/^https?:\/\//, '').replace(/\/releases\/.*$/, '')}
                        </option>
                      )}
                    </For>
                  </select>
                </Show>
              </div>

              <Show when={failedSources().length > 0 && !catalogLoading()}>
                <div class="flex items-start gap-2 rounded-md border border-amber-500/40 bg-amber-500/5 p-3 text-xs text-amber-700 dark:text-amber-300">
                  <AlertTriangle class="mt-0.5 h-3.5 w-3.5 shrink-0" />
                  <div class="min-w-0">
                    <div class="font-medium">{t('settings.pluginStoreFailedSources')}</div>
                    <For each={failedSources()}>
                      {(source) => (
                        <div class="truncate">
                          {source.url}: {source.error || 'failed'}
                        </div>
                      )}
                    </For>
                  </div>
                </div>
              </Show>

              <Show when={catalogError() && !catalogLoading()}>
                <div class="space-y-1 rounded-md border border-dashed p-4 text-sm">
                  <p class="text-red-600 dark:text-red-400 whitespace-pre-line">{catalogError()}</p>
                  <Show when={entries().length === 0}>
                    <p class="text-muted-foreground">{t('settings.pluginStoreSourceHint')}</p>
                  </Show>
                </div>
              </Show>

              {catalogLoading() ? (
                <div class="flex h-56 items-center justify-center">
                  <Spinner size="lg" />
                </div>
              ) : filteredEntries().length === 0 ? (
                <div class="flex h-40 items-center justify-center text-sm text-muted-foreground">
                  {t('settings.pluginStoreEmpty')}
                </div>
              ) : (
                <div class="flex-1 overflow-y-auto pr-1">
                  <div class="grid grid-cols-1 gap-3 md:grid-cols-2">
                    <For each={filteredEntries()}>
                      {(entry) => {
                        const key = entryKey(entry);
                        const asset = releaseAsset(entry);
                        const ns = entryNamespace(entry);
                        const installed = () =>
                          !!installedAssets()[asset] || (!!ns && installedNamespaces().has(ns));
                        const isInstalling = () => installingKey() === key;
                        const planInfo = () => resolvePlan(entry);
                        const pre = (entry.pre || []).filter(Boolean);
                        const meta = [
                          entry.version ? `v${entry.version.replace(/^v/, '')}` : '',
                          formatBytes(entry.size_bytes),
                        ].filter(Boolean).join(' · ');

                        return (
                          <div class="flex flex-col rounded-lg border p-4 transition-colors hover:bg-muted/30">
                            <div class="flex items-start gap-3">
                              <EntryIcon
                                entry={entry}
                                size="lg"
                                broken={!!brokenIcons()[key]}
                                onBroken={(brokenKey) =>
                                  setBrokenIcons((prev) => ({ ...prev, [brokenKey]: true }))
                                }
                              />
                              <div class="min-w-0 flex-1">
                                <div class="truncate text-sm font-semibold">
                                  {entry.name || entryName(entry)}
                                </div>
                                <div class="mt-1 flex flex-wrap items-center gap-1.5">
                                  <Show when={entry.type}>
                                    <Badge class={`text-[10px] px-1.5 py-0 ${pluginTypeColor(entry.type)}`}>
                                      {entry.type}
                                    </Badge>
                                  </Show>
                                  <Show when={meta}>
                                    <span class="text-[11px] text-muted-foreground">{meta}</span>
                                  </Show>
                                </div>
                              </div>
                            </div>

                            {entry.description ? (
                              <p class="mt-2.5 line-clamp-2 min-h-[2rem] text-xs leading-5 text-muted-foreground">
                                {entry.description}
                              </p>
                            ) : (
                              <p class="mt-2.5 min-h-[2rem]" />
                            )}

                            <div class="mt-auto pt-2.5">
                              {pre.length > 0 ? (
                                <div
                                  class={`mb-2 text-[11px] leading-4 ${
                                    planInfo().missing.length > 0
                                      ? 'text-amber-600 dark:text-amber-400'
                                      : 'text-muted-foreground'
                                  }`}
                                >
                                  {t('settings.pluginStoreDepends')}: {pre.join(', ')}
                                  {planInfo().missing.length > 0
                                    ? ` · ${t('settings.pluginStoreMissingDep')}: ${planInfo().missing.join(', ')}`
                                    : ''}
                                  {planInfo().missing.length === 0 && planInfo().plan.length > 0
                                    ? ` · ${t('settings.pluginStoreWillInstallDeps')}: ${planInfo().plan.map((d) => entryName(d)).join(', ')}`
                                    : ''}
                                </div>
                              ) : (
                                <div class="mb-2" />
                              )}
                              <Button
                                type="button"
                                size="sm"
                                variant={installed() ? 'outline' : 'default'}
                                class="w-full"
                                disabled={installed() || isInstalling() || !asset || !entry.source_url}
                                onClick={() => void handleCatalogInstall(entry)}
                              >
                                {installed() ? (
                                  <>
                                    <Check class="mr-1 h-4 w-4" />
                                    {t('settings.pluginStoreInstalled')}
                                  </>
                                ) : isInstalling() ? (
                                  t('settings.pluginInstalling')
                                ) : (
                                  <>
                                    <Download class="mr-1 h-4 w-4" />
                                    {t('settings.pluginStoreInstall')}
                                  </>
                                )}
                              </Button>
                            </div>
                          </div>
                        );
                      }}
                    </For>
                  </div>
                </div>
              )}
            </TabsContent>

            <TabsContent value="custom" class="mt-4 mx-auto w-full max-w-lg space-y-4">
              <div class="space-y-2">
                <Label>{t('settings.pluginUpload')}</Label>
                <div
                  class={`rounded-md border border-dashed p-4 text-sm cursor-pointer transition-colors ${
                    dragging() ? 'border-primary bg-primary/5' : 'border-border'
                  }`}
                  onClick={() => fileInputRef?.click()}
                  onDrop={handleDrop}
                  onDragOver={handleDragOver}
                  onDragLeave={handleDragLeave}
                >
                  <input
                    ref={(el) => {
                      fileInputRef = el;
                    }}
                    type="file"
                    accept=".wasm,application/wasm"
                    class="hidden"
                    onChange={handleFileChange}
                  />
                  {file() ? (
                    <div class="flex items-center justify-between gap-3">
                      <span class="truncate">{file()!.name}</span>
                      <Button
                        type="button"
                        variant="outline"
                        size="sm"
                        onClick={(e: MouseEvent) => {
                          e.stopPropagation();
                          setFile(null);
                        }}
                      >
                        {t('common.clear') || 'Clear'}
                      </Button>
                    </div>
                  ) : (
                    <span>{t('settings.pluginUploadDropHint') || 'Drag and drop .wasm file here, or click to select'}</span>
                  )}
                </div>
                <Button
                  type="button"
                  onClick={handleUploadInstall}
                  disabled={uploading() || installing() || !file()}
                  class="w-full"
                >
                  {uploading() ? (t('settings.pluginUploading') || 'Uploading...') : (t('settings.pluginUpload') || 'Upload Plugin')}
                </Button>
              </div>

              <div class="text-center text-xs text-muted-foreground">{t('settings.pluginInstallOr') || 'OR'}</div>

              <div class="space-y-2">
                <Label for="plugin-url">{t('settings.pluginInstallUrl')}</Label>
                <Input
                  id="plugin-url"
                  value={url()}
                  onChange={(e: any) => setUrl(e.target.value)}
                  placeholder={t('settings.pluginInstallUrlPlaceholder')}
                />
              </div>

              <Button
                type="button"
                onClick={handleInstallFromUrl}
                disabled={installing() || uploading()}
                class="w-full"
              >
                {installing() ? t('settings.pluginInstalling') : t('settings.pluginInstall')}
              </Button>

              <Show when={error()}>
                <div class="text-sm text-red-600 dark:text-red-400">
                  {error()}
                </div>
              </Show>
            </TabsContent>
          </Tabs>
        </DialogBody>

        <DialogFooter>
          <Button variant="outline" onClick={handleCancel} disabled={installing() || uploading()}>
            {t('common.cancel')}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}
