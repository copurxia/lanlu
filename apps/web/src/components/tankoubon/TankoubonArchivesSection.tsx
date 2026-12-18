import { createMemo, For, Show } from 'solid-js';
import { ArchiveCard } from '@/components/archive/ArchiveCard';
import { DetailSectionCard } from '@/components/detail/DetailSectionCard';
import { Badge } from '@/components/ui/badge';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Spinner } from '@/components/ui/spinner';
import { useLanguage } from '@/contexts/LanguageContext';
import { useGridRowCoverHeights } from '@/hooks/use-grid-row-cover-heights';
import { TankoubonMemberCard } from './TankoubonMemberCard';
import type { ArchiveViewMode } from './tankoubon-page-utils';
import type { Archive } from '@/types/archive';
import { LayoutGrid, List, Minus, Plus, Search } from '@lucide/solid';

export type TankoubonArchivesSectionProps = {
  archives: Archive[];
  filteredArchives: Archive[];
  archivesLoading: boolean;
  archiveFilter: string;
  onArchiveFilterChange: (value: string) => void;
  viewMode: ArchiveViewMode;
  onViewModeChange: (mode: ArchiveViewMode) => void;
  selectionMode: boolean;
  selectedArchiveIds: Set<string>;
  removingArcids: Set<string>;
  tankoubonId: string;
  onAddArchive: () => void;
  onRemoveArchive: (archive: Archive) => void;
  onEnterSelectionMode: () => void;
  onToggleArchiveCardSelection: (arcid: string, nextSelected?: boolean) => void;
};

export function TankoubonArchivesSection(props: TankoubonArchivesSectionProps) {
  const langCtx = useLanguage();
  const t = langCtx.t;
  const filteredArchiveKeys = createMemo(() =>
    props.filteredArchives.map((archive) => `tankoubon-archive:${archive.arcid}`)
  );
  const archiveGrid = useGridRowCoverHeights(filteredArchiveKeys);

  return (
    <DetailSectionCard
      title={
        <div class="flex w-full flex-wrap items-center gap-2">
          <span class="text-base font-semibold lg:text-lg">{t('tankoubon.archivesTitle')}</span>
          <Badge variant="secondary" class="tabular-nums">
            {props.archiveFilter.trim()
              ? `${props.filteredArchives.length}/${props.archives.length}`
              : String(props.archives.length)}
          </Badge>
          <div class="inline-flex items-center gap-0.5 rounded-lg border border-border/60 bg-background/55 backdrop-blur-sm p-0.5">
            <button
              type="button"
              onClick={() => props.onViewModeChange('grid')}
              title={t('tankoubon.switchToGridView')}
              aria-label={t('tankoubon.switchToGridView')}
              aria-pressed={props.viewMode === 'grid' ? 'true' : 'false'}
              class={`inline-flex h-8 w-8 items-center justify-center rounded-md transition-colors ${
                props.viewMode === 'grid'
                  ? 'bg-primary/20 text-primary ring-1 ring-primary/55 shadow-xs shadow-primary/20'
                  : 'text-muted-foreground/80 hover:bg-background/35 hover:text-foreground'
              }`}
            >
              <LayoutGrid class={`h-4 w-4 ${props.viewMode === 'grid' ? 'opacity-100' : 'opacity-70'}`} />
            </button>
            <button
              type="button"
              onClick={() => props.onViewModeChange('list')}
              title={t('tankoubon.switchToListView')}
              aria-label={t('tankoubon.switchToListView')}
              aria-pressed={props.viewMode === 'list' ? 'true' : 'false'}
              class={`inline-flex h-8 w-8 items-center justify-center rounded-md transition-colors ${
                props.viewMode === 'list'
                  ? 'bg-primary/20 text-primary ring-1 ring-primary/55 shadow-xs shadow-primary/20'
                  : 'text-muted-foreground/80 hover:bg-background/35 hover:text-foreground'
              }`}
            >
              <List class={`h-4 w-4 ${props.viewMode === 'list' ? 'opacity-100' : 'opacity-70'}`} />
            </button>
          </div>
          <div class="relative w-48 sm:w-60 ml-auto">
            <Search class="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-muted-foreground" />
            <Input
              value={props.archiveFilter}
              onChange={(e: any) => props.onArchiveFilterChange(e.target.value)}
              placeholder={t('tankoubon.filterPlaceholder')}
              class="h-9 pl-9 text-sm w-full"
            />
          </div>
        </div>
      }
      variant="transparent"
      headerClassName="!border-b-0"
    >
      <Show
        when={!props.archivesLoading}
        fallback={
          <div class="flex justify-center items-center h-32">
            <Spinner />
          </div>
        }
      >
        <Show
          when={props.archives.length > 0}
          fallback={
            <div class="text-center py-0 rounded-lg border-none bg-transparent shadow-none dark:bg-transparent">
              <p class="text-muted-foreground mb-4">{t('tankoubon.noArchives')}</p>
              <Button onClick={props.onAddArchive}>
                <Plus class="w-4 h-4 mr-2" />
                {t('tankoubon.addArchive')}
              </Button>
            </div>
          }
        >
          <Show
            when={props.filteredArchives.length > 0}
            fallback={
              <div class="text-center py-0 rounded-lg border-none bg-transparent shadow-none dark:bg-transparent">
                <p class="text-muted-foreground mb-1">{t('tankoubon.noMatchingArchives')}</p>
                <Button variant="ghost" onClick={() => props.onArchiveFilterChange('')}>
                  {t('common.reset')}
                </Button>
              </div>
            }
          >
            {props.viewMode === 'grid' ? (
              <div class="space-y-4">
                <div
                  ref={(node) => {
                    archiveGrid.containerRef(node);
                  }}
                  class="grid grid-cols-2 sm:grid-cols-2 md:grid-cols-3 lg:grid-cols-3 xl:grid-cols-4 2xl:grid-cols-4 3xl:grid-cols-5 gap-4"
                >
                  <For each={props.filteredArchives}>
                    {(archive, index) => {
                      const isRemoving = () => props.removingArcids.has(archive.arcid);
                      const itemKey = `tankoubon-archive:${archive.arcid}`;
                      return (
                        <div class="relative group">
                          <ArchiveCard
                            archive={archive}
                            index={index()}
                            coverHeight={archiveGrid.coverHeights[itemKey]}
                            surfaceClassName="border-none shadow-none bg-transparent"
                            detailPath={
                              archive.arcid.startsWith('source:')
                                ? `/archive?id=${encodeURIComponent(archive.arcid)}`
                                : undefined
                            }
                            readerPath={
                              archive.arcid.startsWith('source:')
                                ? `/reader?id=${encodeURIComponent(archive.arcid)}`
                                : undefined
                            }
                            selectable
                            selectionMode={props.selectionMode}
                            selected={props.selectedArchiveIds.has(archive.arcid)}
                            onToggleSelect={(selected) =>
                              props.onToggleArchiveCardSelection(archive.arcid, selected)
                            }
                            onRequestEnterSelection={props.onEnterSelectionMode}
                            extraMenuItems={[
                              {
                                id: `remove-from-tankoubon:${archive.arcid}`,
                                label: t('tankoubon.removeArchive'),
                                icon: Minus,
                                group: 'management',
                                disabled: isRemoving(),
                                onClick: () => props.onRemoveArchive(archive),
                              },
                            ]}
                            onCoverAspectRatioChange={(aspectRatio) =>
                              archiveGrid.reportCoverAspectRatio(itemKey, aspectRatio)
                            }
                          />
                          {!props.selectionMode ? (
                            <Button
                              type="button"
                              variant="secondary"
                              size="icon"
                              class="absolute right-2 top-2 h-8 w-8 rounded-full opacity-0 shadow-xs transition-opacity group-hover:opacity-100 focus:opacity-100"
                              title={t('tankoubon.removeArchive')}
                              disabled={isRemoving()}
                              onClick={() => props.onRemoveArchive(archive)}
                            >
                              {isRemoving() ? <Spinner size="sm" /> : <Minus class="h-4 w-4" />}
                            </Button>
                          ) : null}
                        </div>
                      );
                    }}
                  </For>
                </div>
              </div>
            ) : (
              <div class="space-y-3 h-full flex flex-col">
                <For each={props.filteredArchives}>
                  {(archive) => {
                    const isRemoving = () => props.removingArcids.has(archive.arcid);
                    return (
                      <TankoubonMemberCard
                        archive={archive}
                        isRemoving={isRemoving()}
                        selectionMode={props.selectionMode}
                        selected={props.selectedArchiveIds.has(archive.arcid)}
                        tankoubonId={props.tankoubonId}
                        onToggleSelect={() => {
                          if (!props.selectionMode) {
                            props.onEnterSelectionMode();
                          }
                          props.onToggleArchiveCardSelection(archive.arcid);
                        }}
                        onRemove={() => props.onRemoveArchive(archive)}
                      />
                    );
                  }}
                </For>
              </div>
            )}
          </Show>
        </Show>
      </Show>
    </DetailSectionCard>
  );
}
