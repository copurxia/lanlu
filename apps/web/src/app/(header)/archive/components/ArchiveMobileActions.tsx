import { createSignal, createTrackedEffect, onSettled, Show } from 'solid-js';
import { BookOpen, CheckCircle, Download, Edit, FolderPlus, Heart, MoreHorizontal, RotateCcw, Trash2, X } from '@lucide/solid';
import { Sheet, SheetContent, SheetHeader, SheetTitle } from '@/components/ui/sheet';
import { Button } from '@/components/ui/button';
import { AddToTankoubonDialog } from '@/components/tankoubon/AddToTankoubonDialog';
import type { ArchiveMetadata } from '@/types/archive';
import { ArchiveService } from '@/lib/services/archive-service';
import { SourcePluginService } from '@/lib/services/source-plugin-service';
import { CategoryService } from '@/lib/services/category-service';
import { buildReaderPath } from '@/lib/utils/reader';
import { useToast } from '@/hooks/use-toast';
import { useNavigate } from '@solidjs/router';

type Props = {
  metadata: ArchiveMetadata;
  t: (key: string) => string;
  isEditing: boolean;
  isAuthenticated: boolean;
  isAdmin: boolean;
  isFavorite: boolean;
  favoriteLoading: boolean;
  isNewStatusLoading: boolean;
  deleteLoading: boolean;
  isSourceMode?: boolean;
  sourceNamespace?: string | null;
  remoteId?: string | null;
  onFavoriteClick: () => Promise<void> | void;
  onMarkAsRead: () => Promise<void> | void;
  onMarkAsNew: () => Promise<void> | void;
  onStartEdit: () => void;
  onDeleteArchive: () => Promise<void> | void;
};

export function ArchiveMobileActions(props: Props) {
  const navigate = useNavigate();
  const { success, error: showError } = useToast();
  const [open, setOpen] = createSignal(false);
  const [ready, setReady] = createSignal(true);
  const [addDialogOpen, setAddDialogOpen] = createSignal(false);
  const [pendingAddDialog, setPendingAddDialog] = createSignal(false);
  let readyTimer: number | null = null;
  const isSourceMode = () => props.isSourceMode ?? false;

  onSettled(() => {
    return () => {
      if (readyTimer) window.clearTimeout(readyTimer);
    };
  });

  // Open the add-to-collection dialog only after the actions sheet closes.
  createTrackedEffect(() => {
    const isOpen = open();
    const pending = pendingAddDialog();
    // If the sheet is reopened, cancel any pending open.
    if (isOpen) {
      if (pending) setPendingAddDialog(false);
      return;
    }
    if (!pending) return;
    setPendingAddDialog(false);
    setAddDialogOpen(true);
  });

  const handleOpenChange = (nextOpen: boolean) => {
    setOpen(nextOpen);
    if (readyTimer) window.clearTimeout(readyTimer);
    if (!nextOpen) {
      setReady(true);
      return;
    }
    setReady(false);
    readyTimer = window.setTimeout(() => setReady(true), 350);
  };

  return (
    <Show when={!props.isEditing}>
      <div class="sm:hidden fixed inset-x-0 bottom-0 z-40 border-t border-border bg-background/82 backdrop-blur-lg">
        <div class="mx-auto max-w-[1400px] px-4 py-3 pb-[calc(env(safe-area-inset-bottom)+0.75rem)]">
          <div class="flex items-center gap-2.5">
            <a
              href={isSourceMode() && props.sourceNamespace && props.remoteId
                ? `/reader?source=${encodeURIComponent(props.sourceNamespace)}&remote_id=${encodeURIComponent(props.remoteId)}`
                : buildReaderPath(props.metadata.arcid, props.metadata.progress)
              }
              class="flex-1"
            >
              <Button class="w-full h-11 rounded-xl">
                <BookOpen class="w-4 h-4 mr-2" />
                {props.t('archive.startReading')}
              </Button>
            </a>
            <Button
              variant="outline"
              class="shrink-0 h-11 w-11 rounded-xl p-0"
              aria-label={props.t('common.actions')}
              onClick={() => handleOpenChange(true)}
            >
              <MoreHorizontal class="w-4 h-4" />
            </Button>
          </div>
        </div>

        <Sheet open={open()} onOpenChange={handleOpenChange}>
          <SheetContent
            side="bottom"
            class="px-4 pt-3 pb-[calc(env(safe-area-inset-bottom)+1rem)] max-h-[85vh] overflow-y-auto rounded-t-xl"
          >
            <div class="mx-auto mb-3 h-1.5 w-12 rounded-full bg-muted" />
            <SheetHeader class="mb-3">
              <SheetTitle>{props.t('common.actions')}</SheetTitle>
              <div class="text-sm text-muted-foreground line-clamp-2">{props.metadata.title}</div>
            </SheetHeader>

            <div class="space-y-2">
              <Button
                variant="outline"
                class="w-full justify-start"
                onClick={async () => {
                  if (isSourceMode() && props.sourceNamespace && props.remoteId) {
                    try {
                      const sourceId = `source:${props.sourceNamespace}:${props.remoteId}`;
                      await ArchiveService.downloadArchive(sourceId);
                      success('下载任务已创建');
                      navigate('/settings/tasks');
                    } catch {
                      showError('创建下载任务失败');
                    }
                    setOpen(false);
                    return;
                  }
                  void ArchiveService.downloadArchive(props.metadata.arcid);
                  setOpen(false);
                }}
                disabled={!ready()}
              >
                <Download class="w-4 h-4 mr-2" />
                {props.t('archive.download')}
              </Button>

              <Button
                variant="outline"
                class={`w-full justify-start ${props.isFavorite ? 'text-red-500 border-red-500' : ''}`}
                onClick={async () => {
                  await props.onFavoriteClick();
                  setOpen(false);
                }}
                disabled={!ready() || props.favoriteLoading || isSourceMode()}
              >
                <Heart class={`w-4 h-4 mr-2 ${props.isFavorite ? 'fill-current' : ''}`} />
                {props.favoriteLoading ? props.t('common.loading') : props.isFavorite ? props.t('common.unfavorite') : props.t('common.favorite')}
              </Button>

              <Show when={!isSourceMode()}>
                <Show
                  when={props.metadata.isnew}
                  fallback={
                    <Button
                      variant="outline"
                      class="w-full justify-start"
                      onClick={async () => {
                        await props.onMarkAsNew();
                        setOpen(false);
                      }}
                      disabled={!ready() || props.isNewStatusLoading}
                    >
                      <RotateCcw class="w-4 h-4 mr-2" />
                      {props.isNewStatusLoading ? props.t('common.loading') : props.t('archive.markAsNew')}
                    </Button>
                  }
                >
                  <Button
                    variant="outline"
                    class="w-full justify-start"
                    onClick={async () => {
                      await props.onMarkAsRead();
                      setOpen(false);
                    }}
                    disabled={!ready() || props.isNewStatusLoading}
                  >
                    <CheckCircle class="w-4 h-4 mr-2" />
                    {props.isNewStatusLoading ? props.t('common.loading') : props.t('archive.markAsRead')}
                  </Button>
                </Show>
              </Show>

              <Show when={!isSourceMode()}>
                <Button
                  variant="outline"
                  class="w-full justify-start"
                  disabled={!ready()}
                  onClick={() => {
                    setPendingAddDialog(true);
                    setOpen(false);
                  }}
                >
                  <FolderPlus class="w-4 h-4 mr-2" />
                  {props.t('tankoubon.addToCollection')}
                </Button>
              </Show>

              <Show when={!isSourceMode()}>
                <Show
                  when={props.isAuthenticated}
                  fallback={
                    <Button variant="outline" class="w-full justify-start" disabled title="需要登录才能编辑">
                      <Edit class="w-4 h-4 mr-2" />
                      {props.t('common.edit')}
                    </Button>
                  }
                >
                  <Button
                    variant="outline"
                    class="w-full justify-start"
                    onClick={() => {
                      props.onStartEdit();
                      setOpen(false);
                    }}
                    disabled={!ready()}
                  >
                    <Edit class="w-4 h-4 mr-2" />
                    {props.t('common.edit')}
                  </Button>
                </Show>
              </Show>

              <Show when={!isSourceMode() && props.isAdmin}>
                <Button
                  variant="destructive"
                  class="w-full justify-start"
                  onClick={async () => {
                    await props.onDeleteArchive();
                    setOpen(false);
                  }}
                  disabled={!ready() || props.deleteLoading}
                >
                  <Trash2 class="w-4 h-4 mr-2" />
                  {props.deleteLoading ? props.t('common.loading') : props.t('common.delete')}
                </Button>
              </Show>

              <Button variant="outline" class="w-full justify-start" onClick={() => setOpen(false)}>
                <X class="w-4 h-4 mr-2" />
                {props.t('common.close')}
              </Button>
            </div>
          </SheetContent>
        </Sheet>

        {/* Render outside the Sheet so it doesn't unmount during close animation. */}
        <Show when={!isSourceMode()}>
          <AddToTankoubonDialog
            archiveId={props.metadata.arcid}
            open={addDialogOpen()}
            onOpenChange={setAddDialogOpen}
            onAdded={() => setAddDialogOpen(false)}
          />
        </Show>
      </div>
    </Show>
  );
}
