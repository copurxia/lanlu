import type { JSX } from '@solidjs/web';
import { For, Show, createMemo } from 'solid-js';
import { Button } from '@/components/ui/button';
import { Check, Download, Heart, Pencil, RotateCcw, Trash2, X } from '@lucide/solid';
import { BatchEditDialog } from '@/components/archive/BatchEditDialog';
import type { BatchEditPayload } from '@/components/archive/BatchEditDialog';
type TranslationParams = Record<string, string | number | boolean | null | undefined>;

export interface BatchActionBarItem {
  id: string;
  label: string;
  title?: string;
  icon: JSX.Element;
  disabled?: boolean;
  destructive?: boolean;
  dividerBefore?: boolean;
  onClick: () => void | Promise<void>;
}

interface HomeBatchActionBarProps {
  visible: boolean;
  selectedTotal: number;
  selectedArchiveCount?: number;
  selectedTankoubonCount?: number;
  hasAnySelected: boolean;
  canBatchDownload?: boolean;
  canBatchDelete?: boolean;
  batchActionRunning?: boolean;
  batchEditApplying?: boolean;
  favoriteActionLabel?: string;
  allSelectedArchiveIsNew?: boolean;
  batchEditOpen?: boolean;
  setBatchEditOpen?: (open: boolean) => void;
  metadataPlugins?: Array<{ namespace: string; name: string }>;
  actions?: BatchActionBarItem[];
  showBatchEditDialog?: boolean;
  onExit: () => void;
  onEdit?: () => void;
  onFavorite?: () => void;
  onDownload?: () => void;
  onReadStatus?: () => void;
  onDelete?: () => void;
  onApplyBatchEdit?: (payload: BatchEditPayload) => Promise<boolean>;
  t: (key: string, params?: TranslationParams) => string;
}

export function HomeBatchActionBar(props: HomeBatchActionBarProps) {
  const selectedArchiveCount = () => props.selectedArchiveCount ?? 0;
  const selectedTankoubonCount = () => props.selectedTankoubonCount ?? 0;
  const canBatchDownload = () => props.canBatchDownload ?? false;
  const canBatchDelete = () => props.canBatchDelete ?? false;
  const batchActionRunning = () => props.batchActionRunning ?? false;
  const batchEditApplying = () => props.batchEditApplying ?? false;
  const allSelectedArchiveIsNew = () => props.allSelectedArchiveIsNew ?? false;
  const batchEditOpen = () => props.batchEditOpen ?? false;
  const metadataPlugins = () => props.metadataPlugins ?? [];

  const resolvedActions = createMemo<BatchActionBarItem[]>(() => props.actions ?? [
    {
      id: 'edit',
      label: props.t('common.edit'),
      title: props.t('common.edit'),
      icon: <Pencil class="mr-1 h-4 w-4" />,
      disabled: !props.hasAnySelected || batchActionRunning() || batchEditApplying(),
      onClick: () => props.onEdit?.(),
    },
    {
      id: 'favorite',
      label: props.favoriteActionLabel || props.t('common.favorite'),
      title: props.favoriteActionLabel || props.t('common.favorite'),
      icon: <Heart class="mr-1 h-4 w-4" />,
      disabled: !props.hasAnySelected || batchActionRunning(),
      onClick: () => void props.onFavorite?.(),
    },
    {
      id: 'download',
      label: props.t('archive.download'),
      title: props.t('archive.download'),
      icon: <Download class="mr-1 h-4 w-4" />,
      disabled: !canBatchDownload() || batchActionRunning(),
      onClick: () => props.onDownload?.(),
    },
    {
      id: 'read-status',
      label: allSelectedArchiveIsNew() ? props.t('archive.markAsRead') : props.t('archive.markAsNew'),
      title: allSelectedArchiveIsNew() ? props.t('archive.markAsRead') : props.t('archive.markAsNew'),
      icon: allSelectedArchiveIsNew()
        ? <Check class="mr-1 h-4 w-4" />
        : <RotateCcw class="mr-1 h-4 w-4" />,
      disabled: !canBatchDownload() || batchActionRunning(),
      onClick: () => void props.onReadStatus?.(),
    },
    {
      id: 'delete',
      label: props.t('common.delete'),
      title: props.t('common.delete'),
      icon: <Trash2 class="mr-1 h-4 w-4" />,
      disabled: !canBatchDelete() || batchActionRunning(),
      destructive: true,
      onClick: () => void props.onDelete?.(),
    },
  ]);
  const shouldShowBatchEditDialog = () => props.showBatchEditDialog ?? !props.actions;

  return (
    <>
      <div
        class={[
          "fixed left-1/2 z-50 flex -translate-x-1/2 items-center gap-2 transition-all duration-250 ease-out",
          "bottom-[calc(env(safe-area-inset-bottom)+4.25rem)] lg:bottom-6",
          props.visible ? "opacity-100 translate-y-0 pointer-events-auto" : "opacity-0 translate-y-4 pointer-events-none",
        ].join(" ")}
      >
        <div class="bg-background/95 backdrop-blur-xs border border-border rounded-full px-3 py-2 shadow-lg flex items-center gap-2">
          <span class="text-xs sm:text-sm whitespace-nowrap font-medium text-foreground px-1">
            {props.t('common.selected')}: {props.selectedTotal}
          </span>
        </div>

        <div class="bg-background/95 backdrop-blur-xs border border-border rounded-full p-1 shadow-lg flex items-center gap-1">
          <For each={resolvedActions()}>
            {(action) => (
              <>
                <Show when={action.dividerBefore}>
                  <span class="mx-0.5 h-6 w-px bg-border" aria-hidden="true" />
                </Show>
                <Button
                  variant="ghost"
                  size="sm"
                  class={[
                    'h-9 rounded-full px-3',
                    action.destructive ? 'text-destructive hover:text-destructive' : '',
                  ].join(' ').trim()}
                  disabled={action.disabled}
                  onClick={() => void action.onClick()}
                  title={action.title || action.label}
                  aria-label={action.label}
                >
                  {action.icon}
                  <span class="hidden sm:inline">{action.label}</span>
                </Button>
              </>
            )}
          </For>
        </div>

        <div class="bg-background/95 backdrop-blur-xs border border-border rounded-full p-1 shadow-lg">
          <Button
            variant="ghost"
            size="sm"
            class="h-9 w-9 rounded-full p-0"
            onClick={props.onExit}
            title={props.t('home.exitMultiSelect')}
            aria-label={props.t('home.exitMultiSelect')}
          >
            <X class="h-4 w-4" />
          </Button>
        </div>
      </div>

      {shouldShowBatchEditDialog() && props.setBatchEditOpen && props.onApplyBatchEdit ? (
        <BatchEditDialog
          open={batchEditOpen()}
          onOpenChange={props.setBatchEditOpen}
          totalSelected={props.selectedTotal}
          selectedArchiveCount={selectedArchiveCount()}
          selectedTankoubonCount={selectedTankoubonCount()}
          metadataPluginOptions={metadataPlugins()}
          applying={batchEditApplying()}
          t={props.t}
          onApply={props.onApplyBatchEdit}
        />
      ) : null}
    </>
  );
}
