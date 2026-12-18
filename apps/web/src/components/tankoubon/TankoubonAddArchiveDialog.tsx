import { createSignal, For } from 'solid-js';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Spinner } from '@/components/ui/spinner';
import {
  Dialog,
  DialogBody,
  DialogContent,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from '@/components/ui/dialog';
import { useLanguage } from '@/contexts/LanguageContext';
import { ArchiveService } from '@/lib/services/archive-service';
import { TankoubonService } from '@/lib/services/tankoubon-service';
import { logger } from '@/lib/utils/logger';
import { filterAvailableArchiveItems } from './tankoubon-page-utils';

export type TankoubonAddArchiveDialogProps = {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  tankoubonId: string | null;
  existingMemberIds: string[];
  onAdded: () => void;
};

export function TankoubonAddArchiveDialog(props: TankoubonAddArchiveDialogProps) {
  const langCtx = useLanguage();
  const t = langCtx.t;
  const [availableArchives, setAvailableArchives] = createSignal<
    ReturnType<typeof filterAvailableArchiveItems>
  >([]);
  const [searchQuery, setSearchQuery] = createSignal('');
  const [searchLoading, setSearchLoading] = createSignal(false);
  const [selectedArchives, setSelectedArchives] = createSignal<Set<string>>(new Set<string>());
  const [addingArchives, setAddingArchives] = createSignal(false);

  const searchArchives = async () => {
    const query = searchQuery();
    try {
      setSearchLoading(true);
      const result = await ArchiveService.search({
        filter: query,
        page: 1,
        pageSize: 50,
        groupby_tanks: false,
        lang: langCtx.language,
      });
      setAvailableArchives(filterAvailableArchiveItems(result.data, props.existingMemberIds));
    } catch (error) {
      logger.apiError('search archives', error);
    } finally {
      setSearchLoading(false);
    }
  };

  const handleAddArchives = async () => {
    const tankoubonId = props.tankoubonId;
    const selected = selectedArchives();
    if (!tankoubonId || selected.size === 0) return;

    try {
      setAddingArchives(true);
      const promises = Array.from(selected).map((arcid) =>
        TankoubonService.addArchiveToTankoubon(tankoubonId, arcid)
      );
      await Promise.all(promises);
      props.onOpenChange(false);
      setSelectedArchives(new Set<string>());
      setAvailableArchives([]);
      setSearchQuery('');
      props.onAdded();
    } catch (error) {
      logger.operationFailed('add archives', error);
    } finally {
      setAddingArchives(false);
    }
  };

  const toggleArchiveSelection = (arcid: string) => {
    const newSelected = new Set(selectedArchives());
    if (newSelected.has(arcid)) {
      newSelected.delete(arcid);
    } else {
      newSelected.add(arcid);
    }
    setSelectedArchives(newSelected);
  };

  return (
    <Dialog open={props.open} onOpenChange={props.onOpenChange}>
      <DialogContent class="max-w-3xl max-h-[80vh]">
        <DialogHeader>
          <DialogTitle>{t('tankoubon.addArchive')}</DialogTitle>
        </DialogHeader>
        <DialogBody class="pt-0 space-y-4">
          <div class="flex gap-2">
            <Input
              value={searchQuery()}
              onChange={(e: any) => setSearchQuery(e.target.value)}
              placeholder={t('tankoubon.searchArchivesPlaceholder')}
              onKeyDown={(e: any) => e.key === 'Enter' && searchArchives()}
            />
            <Button onClick={searchArchives} disabled={searchLoading()}>
              {searchLoading() ? <Spinner size="sm" /> : t('common.search')}
            </Button>
          </div>

          {availableArchives().length > 0 && (
            <div class="border rounded-lg p-4">
              <p class="text-sm text-muted-foreground mb-3">
                {t('tankoubon.selectArchives')} ({selectedArchives().size} {t('common.selected')})
              </p>
              <div class="grid grid-cols-2 sm:grid-cols-3 gap-3 max-h-96 overflow-y-auto">
                <For each={availableArchives()}>
                  {(archive) => (
                    <div
                      class={`p-3 border rounded-lg cursor-pointer transition-colors ${
                        selectedArchives().has(archive.arcid)
                          ? 'border-primary bg-primary/10'
                          : 'hover:border-muted-foreground'
                      }`}
                      onClick={() => toggleArchiveSelection(archive.arcid)}
                    >
                      <p class="text-sm font-medium line-clamp-2">{archive.title}</p>
                      <p class="text-xs text-muted-foreground mt-1">
                        {archive.pagecount} {t('archive.pages').replace('{count}', '')}
                      </p>
                    </div>
                  )}
                </For>
              </div>
            </div>
          )}

          {availableArchives().length === 0 && searchQuery() && !searchLoading() && (
            <p class="text-center text-muted-foreground py-8">{t('tankoubon.noArchivesFound')}</p>
          )}
        </DialogBody>
        <DialogFooter>
          <Button variant="outline" onClick={() => props.onOpenChange(false)}>
            {t('common.cancel')}
          </Button>
          <Button
            onClick={handleAddArchives}
            disabled={addingArchives() || selectedArchives().size === 0}
          >
            {addingArchives() ? <Spinner size="sm" class="mr-2" /> : null}
            {t('tankoubon.addSelected')} ({selectedArchives().size})
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}
