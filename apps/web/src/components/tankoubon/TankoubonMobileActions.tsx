import { createSignal, onSettled } from 'solid-js';
import { Edit, Heart, MoreHorizontal, Plus, Trash2, X } from '@lucide/solid';
import { Sheet, SheetContent, SheetHeader, SheetTitle } from '@/components/ui/sheet';
import { Button } from '@/components/ui/button';
import type { TankoubonMetadata } from '@/types/tankoubon';

type Props = {
  tankoubon: TankoubonMetadata;
  t: (key: string) => string;
  isAuthenticated: boolean;
  isAdmin: boolean;
  isFavorite: boolean;
  favoriteLoading: boolean;
  deleteLoading: boolean;
  onFavoriteClick: () => Promise<void> | void;
  onEdit: () => void;
  onDelete: () => Promise<void> | void;
  onAddArchive: () => void;
};

export function TankoubonMobileActions(props: Props) {
  const [open, setOpen] = createSignal(false);
  const [ready, setReady] = createSignal(true);
  let readyTimer: number | null = null;

  onSettled(() => {
    return () => {
      if (readyTimer) window.clearTimeout(readyTimer);
    };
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

  const t = (key: string) => props.t(key);

  return (
    <div class="lg:hidden fixed inset-x-0 bottom-0 z-40 border-t border-border bg-background/82 backdrop-blur-lg">
      <div class="mx-auto max-w-[1400px] px-4 py-3 pb-[calc(env(safe-area-inset-bottom)+0.75rem)]">
        <div class="flex items-center gap-2.5">
          <Button class="flex-1 h-11 rounded-xl" onClick={() => props.onAddArchive()}>
            <Plus class="w-4 h-4 mr-2" />
            {t('tankoubon.addArchive')}
          </Button>
          <Button
            variant="outline"
            class="shrink-0 h-11 w-11 rounded-xl p-0"
            aria-label={t('common.actions')}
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
            <SheetTitle>{t('common.actions')}</SheetTitle>
            <div class="text-sm text-muted-foreground line-clamp-2">{props.tankoubon.title}</div>
          </SheetHeader>

          <div class="space-y-2">
            <Button
              variant="outline"
              class={`w-full justify-start ${props.isFavorite ? 'text-red-500 border-red-500' : ''}`}
              onClick={async () => {
                await props.onFavoriteClick();
                setOpen(false);
              }}
              disabled={!ready() || props.favoriteLoading}
            >
              <Heart class={`w-4 h-4 mr-2 ${props.isFavorite ? 'fill-current' : ''}`} />
              {props.favoriteLoading ? t('common.loading') : props.isFavorite ? t('common.unfavorite') : t('common.favorite')}
            </Button>

            <Button
              variant="outline"
              class="w-full justify-start"
              onClick={() => {
                props.onEdit();
                setOpen(false);
              }}
              disabled={!ready()}
            >
              <Edit class="w-4 h-4 mr-2" />
              {t('common.edit')}
            </Button>

            {props.isAdmin && (
              <Button
                variant="destructive"
                class="w-full justify-start"
                onClick={async () => {
                  await props.onDelete();
                  setOpen(false);
                }}
                disabled={!ready() || props.deleteLoading}
              >
                <Trash2 class="w-4 h-4 mr-2" />
                {props.deleteLoading ? t('common.loading') : t('common.delete')}
              </Button>
            )}

            <Button variant="outline" class="w-full justify-start" onClick={() => setOpen(false)}>
              <X class="w-4 h-4 mr-2" />
              {t('common.close')}
            </Button>
          </div>
        </SheetContent>
      </Sheet>
    </div>
  );
}
