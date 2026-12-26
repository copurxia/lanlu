import { createMemo, createSignal, createTrackedEffect, For, onSettled, Show } from 'solid-js';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Spinner } from '@/components/ui/spinner';
import {
  Dialog,
  DialogBody,
  DialogContent,
  DialogFooter,
  DialogTrigger,
} from '@/components/ui/dialog';
import { TankoubonService } from '@/lib/services/tankoubon-service';
import { useLanguage } from '@/contexts/LanguageContext';
import { useConfirm } from '@/hooks/use-confirm';
import { useToast } from '@/hooks/use-toast';
import { BookOpen, Plus, Search } from '@lucide/solid';
import type { Tankoubon } from '@/types/tankoubon';

interface AddToTankoubonDialogProps {
  archiveId: string;
  onAdded?: () => void;
  trigger?: any;
  fullWidth?: boolean;
  open?: boolean;
  onOpenChange?: (open: boolean) => void;
}

export function AddToTankoubonDialog(props: AddToTankoubonDialogProps) {
  const { t } = useLanguage();
  const { confirm, ConfirmComponent } = useConfirm();
  const { error: showError, success: showSuccess } = useToast();
  const isControlled = () => typeof props.open === 'boolean';
  const [openInternal, setOpenInternal] = createSignal(false);
  const open = () => (isControlled() ? !!props.open : openInternal());
  const [tankoubons, setTankoubons] = createSignal<Tankoubon[]>([]);
  const [loading, setLoading] = createSignal(false);
  const [adding, setAdding] = createSignal<string | null>(null);
  const [removing, setRemoving] = createSignal<string | null>(null);
  const [creating, setCreating] = createSignal(false);
  const [newTankoubonName, setNewTankoubonName] = createSignal('');
  const [showCreateForm, setShowCreateForm] = createSignal(false);
  const [query, setQuery] = createSignal('');
  // 添加mounted状态以避免水合错误
  const [mounted, setMounted] = createSignal(false);

  // 设置mounted状态
  onSettled(() => {
    setMounted(true);
  });

  const filteredTankoubons = createMemo(() => {
    const q = query().trim().toLowerCase();
    if (!q) return tankoubons();
    return tankoubons().filter((tankoubon) => String(tankoubon.title || '').toLowerCase().includes(q));
  });

  function handleOpenChange(newOpen: boolean) {
    if (!mounted()) return;
    if (isControlled()) {
      props.onOpenChange?.(newOpen);
    } else {
      setOpenInternal(newOpen);
    }
    if (!newOpen) {
      setShowCreateForm(false);
      setNewTankoubonName('');
      setQuery('');
    }
  }

  // Fetch all tankoubons
  const fetchTankoubons = async () => {
    if (!mounted()) return;
    try {
      setLoading(true);
      const data = await TankoubonService.getAllTankoubons();
      setTankoubons(data);
    } catch (error) {
      console.error('Failed to fetch tankoubons:', error);
    } finally {
      setLoading(false);
    }
  };

  createTrackedEffect(() => {
    if (open() && mounted()) {
      void fetchTankoubons();
    }
  });

  // Add archive to existing tankoubon
  const handleAddToTankoubon = async (tankoubonId: string) => {
    if (!mounted()) return;
    try {
      setAdding(tankoubonId);
      const result = await TankoubonService.addArchiveToTankoubon(tankoubonId, props.archiveId);

      if (result.success) {
        handleOpenChange(false);
        props.onAdded?.();
        showSuccess(t('tankoubon.addSuccess'));
      } else {
        console.error('add to tankoubon failed:', result.error);
        showError(t('tankoubon.addFailed', { error: result.error || t('tankoubon.unknownError') }));
      }
    } catch (error) {
      console.error('Failed to add archive to tankoubon:', error);
      showError(t('tankoubon.addFailedNetwork'));
    } finally {
      setAdding(null);
    }
  };

  // Create new tankoubon and add archive
  const handleCreateAndAdd = async () => {
    const name = newTankoubonName().trim();
    if (!mounted() || !name) return;

    try {
      setCreating(true);
      const result = await TankoubonService.createTankoubon({ name });

      if (result.success && result.tankoubon_id) {
        const addResult = await TankoubonService.addArchiveToTankoubon(result.tankoubon_id, props.archiveId);

        if (addResult.success) {
          setNewTankoubonName('');
          setShowCreateForm(false);
          handleOpenChange(false);
          props.onAdded?.();
          showSuccess(t('tankoubon.createAndAddSuccess'));
        } else {
          console.error('add to tankoubon failed:', addResult.error);
          showError(t('tankoubon.addFailed', { error: addResult.error || t('tankoubon.unknownError') }));
        }
      }
    } catch (error) {
      console.error('Failed to create tankoubon:', error);
      showError(t('tankoubon.createFailedNetwork'));
    } finally {
      setCreating(false);
    }
  };

  // Remove archive from tankoubon with confirmation
  const handleRemoveFromTankoubon = async (tankoubonId: string) => {
    if (!mounted()) return;

    // Get tankoubon name for confirmation message
    const tankoubonName = tankoubons().find(t => t.tankoubon_id === tankoubonId)?.title || '';
    const confirmed = await confirm({
      title: t('tankoubon.removeConfirmTitle'),
      description: t('tankoubon.removeConfirmDescription', { name: tankoubonName }),
      confirmText: t('common.remove'),
      cancelText: t('common.cancel'),
      variant: 'destructive',
    });

    if (!confirmed) return;

    try {
      setRemoving(tankoubonId);
      await TankoubonService.removeArchiveFromTankoubon(tankoubonId, props.archiveId);

      // 刷新合集列表以更新UI
      await fetchTankoubons();
      showSuccess(t('tankoubon.removedSuccess'));
    } catch (error) {
      console.error('Failed to remove archive from tankoubon:', error);
      showError(t('tankoubon.removeFailedNetwork'));
    } finally {
      setRemoving(null);
    }
  };

  return (
    <Dialog open={open()} onOpenChange={handleOpenChange}>
      {/* When controlled, the parent may choose to render no trigger and toggle `open` itself. */}
      {!isControlled() ? (
        <DialogTrigger asChild>
          {props.trigger ?? (
            <Button variant="outline" size="sm" class={props.fullWidth ? 'w-full' : undefined}>
              <BookOpen class="w-4 h-4 mr-2" />
              {t('tankoubon.addToCollection')}
            </Button>
          )}
        </DialogTrigger>
      ) : props.trigger ? (
        <DialogTrigger asChild>{props.trigger}</DialogTrigger>
      ) : null}
      <DialogContent size="fluid">
        <DialogBody>
          <div class="space-y-4">
            <div class="relative">
              <Search class="absolute left-3 top-1/2 -translate-y-1/2 w-4 h-4 text-muted-foreground" />
              <Input
                value={query()}
                onChange={(e: any) => setQuery(e.target.value)}
                placeholder={t('tankoubon.searchCollectionsPlaceholder')}
                class="pl-9"
              />
            </div>

            <div class="rounded-lg border p-4">
              <div class="flex items-center justify-between gap-3">
                <div class="min-w-0">
                  <p class="text-sm font-medium">{t('tankoubon.createNew')}</p>
                  <p class="text-xs text-muted-foreground mt-1">{t('tankoubon.createNewAndAddHint')}</p>
                </div>
                <Button
                  type="button"
                  variant={showCreateForm() ? 'secondary' : 'outline'}
                  onClick={() => {
                    const next = !showCreateForm();
                    setShowCreateForm(next);
                    if (!next) setNewTankoubonName('');
                  }}
                  class="shrink-0"
                >
                  <Plus class="w-4 h-4 mr-2" />
                  {t('tankoubon.createNewCollection')}
                </Button>
              </div>

              {showCreateForm() ? (
                <div class="mt-4 space-y-3">
                  <Input
                    value={newTankoubonName()}
                    onChange={(e: any) => setNewTankoubonName(e.target.value)}
                    placeholder={t('tankoubon.namePlaceholder')}
                    onKeyDown={(e: KeyboardEvent) => e.key === 'Enter' && handleCreateAndAdd()}
                    disabled={creating()}
                  />
                  <div class="flex justify-end gap-2">
                    <Button
                      type="button"
                      variant="outline"
                      onClick={() => {
                        setShowCreateForm(false);
                        setNewTankoubonName('');
                      }}
                      disabled={creating()}
                    >
                      {t('common.cancel')}
                    </Button>
                    <Button
                      type="button"
                      onClick={handleCreateAndAdd}
                      disabled={creating() || !newTankoubonName().trim()}
                    >
                      {creating() ? <Spinner size="sm" class="mr-2" /> : <Plus class="w-4 h-4 mr-2" />}
                      {creating() ? t('common.creating') : t('tankoubon.create')}
                    </Button>
                  </div>
                </div>
              ) : null}
            </div>

            <div class="rounded-lg border overflow-hidden">
              <div class="flex items-center justify-between gap-2 px-4 py-3 bg-muted/30 border-b">
                <p class="text-sm font-medium">{t('tankoubon.existingCollections')}</p>
                <p class="text-xs text-muted-foreground tabular-nums">
                  {filteredTankoubons().length}/{tankoubons().length}
                </p>
              </div>

              {loading() ? (
                <div class="flex items-center justify-center py-14">
                  <Spinner />
                </div>
              ) : filteredTankoubons().length === 0 ? (
                <div class="py-14 text-center text-sm text-muted-foreground">
                  {tankoubons().length === 0 ? t('tankoubon.noCollectionsYet') : t('tankoubon.noCollectionsFound')}
                </div>
              ) : (
                <div class="max-h-[42vh] overflow-y-auto divide-y">
                  <For each={filteredTankoubons()}>
                    {(tankoubon) => {
                      const isInTankoubon = () => tankoubon.children?.includes(props.archiveId);
                      const count = () => tankoubon.archive_count || tankoubon.children?.length || 0;

                      return (
                        <div class="flex items-center justify-between gap-3 px-4 py-3">
                          <div class="min-w-0 flex-1">
                            <p class="font-medium truncate">{tankoubon.title}</p>
                            <p class="text-xs text-muted-foreground">
                              {count()} {t('tankoubon.archives')}
                            </p>
                          </div>

                          {isInTankoubon() ? (
                            <Button
                              type="button"
                              variant="destructive"
                              size="sm"
                              onClick={() => handleRemoveFromTankoubon(tankoubon.tankoubon_id)}
                              disabled={removing() === tankoubon.tankoubon_id}
                              class="shrink-0"
                            >
                              {removing() === tankoubon.tankoubon_id ? <Spinner size="sm" /> : t('common.remove')}
                            </Button>
                          ) : (
                            <Button
                              type="button"
                              size="sm"
                              onClick={() => handleAddToTankoubon(tankoubon.tankoubon_id)}
                              disabled={adding() === tankoubon.tankoubon_id}
                              class="shrink-0"
                            >
                              {adding() === tankoubon.tankoubon_id ? <Spinner size="sm" /> : t('common.add')}
                            </Button>
                          )}
                        </div>
                      );
                    }}
                  </For>
                </div>
              )}
            </div>
          </div>
        </DialogBody>

        <DialogFooter>
          <Button type="button" variant="outline" onClick={() => handleOpenChange(false)}>
            {t('common.close')}
          </Button>
        </DialogFooter>
      </DialogContent>
      <ConfirmComponent />
    </Dialog>
  );
}
