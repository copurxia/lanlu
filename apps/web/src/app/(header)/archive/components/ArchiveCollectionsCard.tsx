import { createMemo, For, Show } from 'solid-js';
import { FolderOpen } from '@lucide/solid';
import type { Tankoubon } from '@/types/tankoubon';
import type { Archive } from '@/types/archive';
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card';
import { Button } from '@/components/ui/button';
import { ArchiveCard } from '@/components/archive/ArchiveCard';
import { useGridRowCoverHeights } from '@/hooks/use-grid-row-cover-heights';

type Props = {
  t: (key: string) => string;
  currentArchiveId: string;
  tankoubons: Tankoubon[];
  previewArchivesByTankoubonId: Record<string, Archive[]>;
  loading: boolean;
};

function CollectionPreviewGrid(props: {
  tankoubonId: string;
  archives: Archive[];
  currentArchiveId: string;
}) {
  const itemKeys = createMemo(() => props.archives.map((archive) => `${props.tankoubonId}:${archive.arcid}`));
  const grid = useGridRowCoverHeights(itemKeys);

  return (
    <div
      ref={(el) => grid.containerRef(el)}
      class="grid grid-cols-2 sm:grid-cols-3 md:grid-cols-4 lg:grid-cols-5 xl:grid-cols-6 2xl:grid-cols-7 3xl:grid-cols-8 4xl:grid-cols-10 5xl:grid-cols-11 gap-4"
    >
      <For each={props.archives}>
        {(archive, index) => {
          const itemKey = `${props.tankoubonId}:${archive.arcid}`;
          return (
            <div
              class={archive.arcid === props.currentArchiveId ? 'opacity-90' : undefined}
            >
              <ArchiveCard
                archive={archive}
                index={index()}
                coverHeight={grid.coverHeights[itemKey]}
                surfaceClassName="border-none shadow-none bg-transparent"
                onCoverAspectRatioChange={(aspectRatio) => grid.reportCoverAspectRatio(itemKey, aspectRatio)}
              />
            </div>
          );
        }}
      </For>
    </div>
  );
}

export function ArchiveCollectionsCard(props: Props) {
  return (
    <Card class="border-none bg-transparent shadow-none dark:bg-transparent">
      <CardHeader class="!p-0">
        <CardTitle class="flex items-center text-base lg:text-lg">
          <FolderOpen class="w-4 h-4 mr-2" />
          {props.t('archive.collectionsTitle')}
        </CardTitle>
      </CardHeader>
      <CardContent class="!p-0 space-y-6">
        <Show
          when={!props.loading}
          fallback={
            <div class="py-0 text-center text-muted-foreground">{props.t('common.loading')}</div>
          }
        >
          <For each={props.tankoubons}>
            {(tank) => {
              const archives = () => props.previewArchivesByTankoubonId[tank.tankoubon_id] || [];
              const total = () => tank.children?.length ?? tank.archive_count ?? 0;

              return (
                <div class="space-y-3">
                  <div class="flex items-start justify-between gap-3">
                    <div class="min-w-0">
                      <div class="font-medium truncate">{tank.title}</div>
                      <div class="text-xs text-muted-foreground">
                        {total()} {props.t('tankoubon.archives')}
                      </div>
                    </div>
                    <Button asChild size="sm" variant="outline">
                      <a href={`/tankoubon?id=${tank.tankoubon_id}`}>{props.t('tankoubon.viewCollection')}</a>
                    </Button>
                  </div>

                  <CollectionPreviewGrid
                    tankoubonId={tank.tankoubon_id}
                    archives={archives()}
                    currentArchiveId={props.currentArchiveId}
                  />
                </div>
              );
            }}
          </For>
        </Show>
      </CardContent>
    </Card>
  );
}
