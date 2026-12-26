import { createMemo, createSignal, createUniqueId, For, Show } from 'solid-js';
import { Play } from '@lucide/solid';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Textarea } from '@/components/ui/textarea';
import { TagInput } from '@/components/ui/tag-input';
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from '@/components/ui/select';
import { Tabs, TabsList, TabsTrigger } from '@/components/ui/tabs';
import { Dialog, DialogBody, DialogContent, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { MetadataAssetsEditor } from '@/components/archive/MetadataAssetsEditor';
import { RawImage } from '@/components/ui/raw-image';
import { TankoubonArchiveListItem } from '@/components/tankoubon/TankoubonArchiveListItem';
import { PageListItem } from '@/components/archive/PageListItem';
import { useMediaQuery } from '@/components/ui/unified-menu/hooks/use-media-query';
import type { Plugin } from '@/lib/services/plugin-service';
import type { RpcSelectRequest } from '@/types/metadata-plugin';
import type { Archive } from '@/types/archive';
import type { MetadataPagePatch } from '@/types/archive';
import type { TankoubonMemberMetadataPatch } from '@/types/tankoubon';
export type { RpcSelectOption, RpcSelectRequest } from '@/types/metadata-plugin';

type RpcSelectState = {
  request: RpcSelectRequest | null;
  selectedIndex: number | null;
  remainingSeconds: number | null;
  onSelectIndex: (index: number) => void;
  onAbort: () => void | Promise<void>;
  onSubmit: () => void | Promise<void>;
};

type Props = {
  open: boolean;
  onOpenChange: (next: boolean) => void;
  t: (key: string) => string;
  titleLabel?: string;
  summaryLabel?: string;
  tagsLabel?: string;
  summaryPlaceholder?: string;
  tagsPlaceholder?: string;
  title: string;
  onTitleChange: (next: string) => void;
  summary: string;
  onSummaryChange: (next: string) => void;
  assetCoverId?: string;
  onAssetCoverIdChange?: (next: string) => void;
  assetBackdropId?: string;
  onAssetBackdropIdChange?: (next: string) => void;
  assetClearlogoId?: string;
  onAssetClearlogoIdChange?: (next: string) => void;
  assetCoverValue?: string;
  assetBackdropValue?: string;
  assetClearlogoValue?: string;
  onUploadAssetCover?: () => void | Promise<void>;
  onUploadAssetBackdrop?: () => void | Promise<void>;
  onUploadAssetClearlogo?: () => void | Promise<void>;
  uploadingAssetCover?: boolean;
  uploadingAssetBackdrop?: boolean;
  uploadingAssetClearlogo?: boolean;
  showAssetFields?: boolean;
  tags: string[];
  onTagsChange: (next: string[]) => void;
  isSaving: boolean;
  saveDisabled?: boolean;
  saveDisabledReason?: string;
  onSave: () => void | Promise<void>;
  showMetadataPlugin?: boolean;
  metadataPlugins?: Plugin[];
  selectedMetadataPlugin?: string;
  onSelectedMetadataPluginChange?: (next: string) => void;
  metadataPluginParam?: string;
  onMetadataPluginParamChange?: (next: string) => void;
  isMetadataPluginRunning?: boolean;
  metadataPluginProgress?: number | null;
  metadataPluginMessage?: string;
  onRunMetadataPlugin?: () => void | Promise<void>;
  rpcSelect?: RpcSelectState;
  archives?: Archive[];
  onArchiveEdit?: (archive: Archive) => void;
  onArchiveRemove?: (archive: Archive) => void;
  isRemovingArchiveId?: string | null;
  archiveMetadataPatches?: TankoubonMemberMetadataPatch[];
  pages?: MetadataPagePatch[];
  previewPages?: MetadataPagePatch[];
  onPageEdit?: (page: MetadataPagePatch) => void;
  onPageRemove?: (page: MetadataPagePatch) => void;
};

const MOBILE_BREAKPOINT = '(max-width: 767px)';

export function ArchiveMetadataEditDialog(props: Props) {
  const fieldId = createUniqueId();
  const isMobile = useMediaQuery(MOBILE_BREAKPOINT);
  const [mobileView, setMobileView] = createSignal<'list' | 'form'>('form');
  const assetCoverId = () => props.assetCoverId ?? '';
  const assetBackdropId = () => props.assetBackdropId ?? '';
  const assetClearlogoId = () => props.assetClearlogoId ?? '';
  const assetCoverValue = () => props.assetCoverValue ?? '';
  const assetBackdropValue = () => props.assetBackdropValue ?? '';
  const assetClearlogoValue = () => props.assetClearlogoValue ?? '';
  const uploadingAssetCover = () => props.uploadingAssetCover ?? false;
  const uploadingAssetBackdrop = () => props.uploadingAssetBackdrop ?? false;
  const uploadingAssetClearlogo = () => props.uploadingAssetClearlogo ?? false;
  const showAssetFields = () => props.showAssetFields ?? true;
  const saveDisabled = () => props.saveDisabled ?? false;
  const showMetadataPlugin = () => props.showMetadataPlugin ?? true;
  const metadataPlugins = () => props.metadataPlugins ?? [];
  const selectedMetadataPlugin = () => props.selectedMetadataPlugin ?? '';
  const metadataPluginParam = () => props.metadataPluginParam ?? '';
  const isMetadataPluginRunning = () => props.isMetadataPluginRunning ?? false;
  const metadataPluginProgress = () => props.metadataPluginProgress ?? null;
  const metadataPluginMessage = () => props.metadataPluginMessage ?? '';
  const archiveMetadataPatches = () => props.archiveMetadataPatches ?? [];
  const showArchiveSidebar = () => Boolean(
    props.archives && props.archives.length > 0 && (props.onArchiveEdit || props.onArchiveRemove)
  );
  const showPagesSidebar = () => Boolean(props.pages && props.pages.length > 0 && !props.archives);
  const showSidebar = () => showArchiveSidebar() || showPagesSidebar();

  const displayedArchives = createMemo(() => {
    const archives = props.archives;
    if (!archives || archives.length === 0) return archives;
    const patches = archiveMetadataPatches();
    if (!patches || patches.length === 0) return archives;

    const patchMap = new Map(
      patches
        .filter((patch) => patch.entity_id)
        .map((patch) => [patch.entity_id!, patch])
    );

    return archives.map((archive) => {
      const patch = patchMap.get(archive.arcid);
      if (!patch) return archive;

      const patchedTags = Array.isArray(patch.tags)
        ? patch.tags.join(',')
        : typeof patch.tags === 'string'
          ? patch.tags
          : archive.tags;

      const merged: Archive = {
        ...archive,
        title: patch.title || archive.title,
        description: patch.description || archive.description,
        tags: patchedTags,
      };

      if (patch.assets && !Array.isArray(patch.assets)) {
        merged.assets = { ...archive.assets, ...patch.assets };
      }

      return merged;
    });
  });
  const dialogSize = () => (showSidebar() ? 'xl' : 'md');

  const sidebarPages = createMemo(() => {
    const pages = props.pages;
    if (!pages) return [] as MetadataPagePatch[];
    const previewPages = props.previewPages;
    const source = previewPages && previewPages.length > 0 ? previewPages : pages;
    return [...source].sort((a, b) => {
      const aOrder = typeof a.order_index === 'number' ? a.order_index : 999999;
      const bOrder = typeof b.order_index === 'number' ? b.order_index : 999999;
      if (aOrder !== bOrder) return aOrder - bOrder;
      const aNum = typeof a.page_number === 'number' ? a.page_number : 999999;
      const bNum = typeof b.page_number === 'number' ? b.page_number : 999999;
      return aNum - bNum;
    });
  });

  const archiveSidebarContent = () => (
    <div class="flex h-full flex-col">
      <div class="border-b px-4 py-3">
        <h3 class="font-semibold">{props.t('tankoubon.archiveList')}</h3>
        <p class="text-xs text-muted-foreground">
          {props.t('tankoubon.archiveCount')}: {(displayedArchives() ?? []).length}
        </p>
      </div>
      <div class="flex-1 overflow-y-auto p-2">
        <div class="space-y-1">
          <For each={displayedArchives() ?? []}>
            {(archive) => (
              <TankoubonArchiveListItem
                archive={archive}
                isRemoving={props.isRemovingArchiveId === archive.arcid}
                onEdit={props.onArchiveEdit!}
                onRemove={props.onArchiveRemove!}
              />
            )}
          </For>
        </div>
      </div>
    </div>
  );

  const pageSidebarContent = () => (
    <div class="flex h-full flex-col">
      <div class="border-b px-4 py-3">
        <h3 class="font-semibold">{props.t('archive.pageMetadata')}</h3>
        <p class="text-xs text-muted-foreground">
          {(props.pages ?? []).length} {props.t('archive.pages').replace('{count}', '')}
        </p>
      </div>
      <div class="flex-1 overflow-y-auto p-2">
        <div class="space-y-1">
          <For each={sidebarPages()}>
            {(page, index) => (
              <PageListItem page={page} index={index()} onEdit={props.onPageEdit} onRemove={props.onPageRemove} />
            )}
          </For>
        </div>
      </div>
    </div>
  );

  const sidebarContent = () => (showArchiveSidebar() ? archiveSidebarContent() : pageSidebarContent());
  const sidebarLabel = () => (showArchiveSidebar() ? props.t('tankoubon.archiveList') : props.t('archive.pageMetadata'));

  const mobileToggle = () => (
    <Tabs
      value={mobileView()}
      onValueChange={(v: any) => setMobileView(v as 'list' | 'form')}
      class="w-full border-b"
    >
      <TabsList class="mx-3 my-2 h-9 w-full gap-0 rounded-md bg-muted p-0.5">
        <TabsTrigger
          value="list"
          class="h-full flex-1 rounded-sm px-4 text-xs font-medium data-[state=active]:bg-background data-[state=active]:shadow-xs"
        >
          {sidebarLabel()}
        </TabsTrigger>
        <TabsTrigger
          value="form"
          class="h-full flex-1 rounded-sm px-4 text-xs font-medium data-[state=active]:bg-background data-[state=active]:shadow-xs"
        >
          {props.t('common.edit')}
        </TabsTrigger>
      </TabsList>
    </Tabs>
  );

  const formContent = () => (
    <div class="space-y-4">
      <Show when={showAssetFields()}>
        <MetadataAssetsEditor
          t={props.t}
          title={props.title}
          disabled={props.isSaving || isMetadataPluginRunning()}
          coverAssetId={assetCoverId()}
          onCoverAssetIdChange={props.onAssetCoverIdChange}
          backdropAssetId={assetBackdropId()}
          onBackdropAssetIdChange={props.onAssetBackdropIdChange}
          clearlogoAssetId={assetClearlogoId()}
          onClearlogoAssetIdChange={props.onAssetClearlogoIdChange}
          coverValue={assetCoverValue()}
          backdropValue={assetBackdropValue()}
          clearlogoValue={assetClearlogoValue()}
          onUploadCover={() => {
            void props.onUploadAssetCover?.();
          }}
          onUploadBackdrop={() => {
            void props.onUploadAssetBackdrop?.();
          }}
          onUploadClearlogo={() => {
            void props.onUploadAssetClearlogo?.();
          }}
          uploadingCover={uploadingAssetCover()}
          uploadingBackdrop={uploadingAssetBackdrop()}
          uploadingClearlogo={uploadingAssetClearlogo()}
        />
      </Show>
      <div>
        <label for={`${fieldId}-title`} class="text-sm font-medium">{props.titleLabel || props.t('archive.titleField')}</label>
        <Input id={`${fieldId}-title`} value={props.title} onChange={(e: any) => props.onTitleChange(e.target.value)} disabled={props.isSaving} />
        <Show when={saveDisabled() && props.saveDisabledReason}>
          <p class="mt-1.5 text-xs text-destructive" role="alert">{props.saveDisabledReason}</p>
        </Show>
      </div>
      <div>
        <label for={`${fieldId}-summary`} class="text-sm font-medium">{props.summaryLabel || props.t('archive.summary')}</label>
        <Textarea
          id={`${fieldId}-summary`}
          value={props.summary}
          onChange={(e: any) => props.onSummaryChange(e.target.value)}
          placeholder={props.summaryPlaceholder || props.t('archive.summaryPlaceholder')}
          rows={3}
          disabled={props.isSaving}
        />
      </div>
      <Show when={showMetadataPlugin()}>
        <div>
          <label for={`${fieldId}-plugin-param`} class="text-sm font-medium">{props.t('tankoubon.metadataPluginLabel')}</label>
          <div class="mt-2 flex flex-col gap-2">
            <div class="flex flex-col sm:flex-row gap-2">
              <div class="sm:w-[220px]">
                <Select value={selectedMetadataPlugin()} onValueChange={(next: any) => props.onSelectedMetadataPluginChange?.(next)}>
                  <SelectTrigger
                    aria-label={props.t('archive.metadataPluginSelectPlaceholder')}
                    disabled={props.isSaving || isMetadataPluginRunning() || metadataPlugins().length === 0}
                  >
                    <SelectValue placeholder={props.t('archive.metadataPluginSelectPlaceholder')} />
                  </SelectTrigger>
                  <SelectContent>
                    <For each={metadataPlugins()}>
                      {(p) => (
                        <SelectItem value={p.namespace}>
                          {p.name} ({p.namespace})
                        </SelectItem>
                      )}
                    </For>
                  </SelectContent>
                </Select>
              </div>
              <Input
                id={`${fieldId}-plugin-param`}
                value={metadataPluginParam()}
                onChange={(e: any) => props.onMetadataPluginParamChange?.(e.target.value)}
                disabled={props.isSaving || isMetadataPluginRunning()}
                placeholder={props.t('archive.metadataPluginParamPlaceholder')}
              />
              <Button
                type="button"
                onClick={() => {
                  void props.onRunMetadataPlugin?.();
                }}
                disabled={
                  props.isSaving || isMetadataPluginRunning() || metadataPlugins().length === 0 || !selectedMetadataPlugin() || !props.onRunMetadataPlugin
                }
              >
                <Play class="w-4 h-4 mr-2" />
                {isMetadataPluginRunning() ? props.t('archive.metadataPluginRunning') : props.t('archive.metadataPluginRun')}
              </Button>
            </div>
            <Show when={metadataPluginProgress() !== null || metadataPluginMessage()}>
              <div class="text-xs text-muted-foreground flex items-center justify-between gap-2">
                <span class="truncate" title={metadataPluginMessage()}>
                  {metadataPluginMessage() || ''}
                </span>
                <Show when={metadataPluginProgress() !== null}>
                  <span class="tabular-nums">{Math.max(0, Math.min(100, metadataPluginProgress()!))}%</span>
                </Show>
              </div>
            </Show>
            <Show when={metadataPlugins().length === 0}>
              <div class="text-xs text-muted-foreground">{props.t('archive.metadataPluginNoPlugins')}</div>
            </Show>
          </div>
        </div>
      </Show>
      <div>
        <label for={`${fieldId}-tags`} class="text-sm font-medium">{props.tagsLabel || props.t('archive.tags')}</label>
        <TagInput id={`${fieldId}-tags`} value={props.tags} onChange={props.onTagsChange} placeholder={props.tagsPlaceholder || props.t('archive.tagsPlaceholder')} disabled={props.isSaving} />
      </div>
    </div>
  );

  return (
    <>
      <Dialog open={props.open} onOpenChange={props.onOpenChange}>
        <DialogContent
          size={dialogSize()}
          style={showSidebar() ? { width: 'min(94vw, 1080px)', maxWidth: '1080px', height: '82vh' } : undefined}
        >
          <Show when={showSidebar() && !isMobile()}>
            <DialogBody class="h-full min-h-0 flex-1 overflow-hidden p-0">
              <div class="flex h-full max-h-full min-h-0 gap-0 overflow-hidden">
                <div class="h-full max-h-full min-h-0 min-w-0 flex-1 overflow-y-scroll px-0 py-5">
                  {formContent()}
                </div>
                <aside class="h-full max-h-full min-h-0 w-80 shrink-0 overflow-y-scroll border-l">
                  {sidebarContent()}
                </aside>
              </div>
            </DialogBody>
          </Show>
          <Show when={showSidebar() && isMobile()}>
            <DialogBody class="p-0 overflow-hidden">
              <div class="flex h-full min-h-0 flex-col">
                {mobileToggle()}
                <div class="flex-1 min-h-0 overflow-y-auto">
                  <Show when={mobileView() === 'list'} fallback={<div class="px-5 py-5">{formContent()}</div>}>
                    {sidebarContent()}
                  </Show>
                </div>
              </div>
            </DialogBody>
          </Show>
          <Show when={!showSidebar()}>
            <DialogBody class="pt-0 space-y-4">
              {formContent()}
            </DialogBody>
          </Show>
          <DialogFooter>
            <Button variant="outline" onClick={() => props.onOpenChange(false)} disabled={props.isSaving}>
              {props.t('common.cancel')}
            </Button>
            <Button
              onClick={() => {
                void props.onSave();
              }}
              disabled={saveDisabled() || props.isSaving || isMetadataPluginRunning()}
            >
              {props.isSaving ? props.t('common.saving') : props.t('common.save')}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>

      <Show when={props.rpcSelect}>
        {(rpcSelect) => (
          <Dialog open={!!rpcSelect().request} onOpenChange={() => {}}>
            <DialogContent class="max-w-4xl h-[75vh] flex flex-col">
              <DialogHeader>
                <DialogTitle>{rpcSelect().request?.title || '请选择元数据匹配项'}</DialogTitle>
              </DialogHeader>
              <DialogBody class="pt-0">
                <div
                  class="space-y-3 h-full flex flex-col"
                  onKeyDown={(e) => {
                    const current = rpcSelect();
                    if (e.key === 'Enter' && current.selectedIndex != null && (current.remainingSeconds ?? 1) > 0) {
                      e.preventDefault();
                      void current.onSubmit();
                    }
                  }}
                >
                  <Show when={rpcSelect().request?.message}>
                    <p class="text-sm text-muted-foreground">{rpcSelect().request?.message}</p>
                  </Show>
                  <div class="flex-1 min-h-0 overflow-y-auto space-y-2">
                    <For each={rpcSelect().request?.options || []}>
                      {(opt) => (
                        <Button
                          type="button"
                          variant={rpcSelect().selectedIndex === opt.index ? 'default' : 'outline'}
                          class="w-full h-auto py-3 px-3 flex-col items-start gap-1 text-left whitespace-normal"
                          onClick={() => rpcSelect().onSelectIndex(opt.index)}
                        >
                          <div class="flex w-full items-start gap-3">
                            <Show when={opt.cover}>
                              <RawImage
                                src={opt.cover || ''}
                                alt={opt.label || `候选 ${opt.index + 1}`}
                                class="w-20 h-28 shrink-0 object-cover rounded border"
                                loading="lazy"
                              />
                            </Show>
                            <div class="min-w-0 flex-1 text-left">
                              <div class="font-medium whitespace-normal wrap-break-word">{opt.label || `候选 ${opt.index + 1}`}</div>
                              <Show when={opt.description}>
                                <div class="text-xs text-muted-foreground whitespace-normal">{opt.description}</div>
                              </Show>
                            </div>
                          </div>
                        </Button>
                      )}
                    </For>
                  </div>
                  <p class="text-xs text-muted-foreground">
                    如果长时间不选择，本次预览任务会超时失败。
                    {rpcSelect().remainingSeconds != null ? ` 剩余 ${Math.max(0, rpcSelect().remainingSeconds!)} 秒。` : ''}
                  </p>
                  <div class="flex justify-end gap-2">
                    <Button type="button" variant="outline" onClick={() => void rpcSelect().onAbort()}>
                      放弃
                    </Button>
                    <Button
                      type="button"
                      disabled={rpcSelect().selectedIndex == null || (rpcSelect().remainingSeconds ?? 1) <= 0}
                      onClick={() => void rpcSelect().onSubmit()}
                    >
                      选择并提交
                    </Button>
                  </div>
                </div>
              </DialogBody>
            </DialogContent>
          </Dialog>
        )}
      </Show>
    </>
  );
}
