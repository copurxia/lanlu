import { For } from 'solid-js';
import { RefreshCw } from '@lucide/solid';
import { Button } from '@/components/ui/button';
import { Skeleton } from '@/components/ui/skeleton';
import { HomeScrollableCardRow } from '@/components/home/HomeScrollableCardRow';
import type { Archive } from '@/types/archive';
import type { Tankoubon } from '@/types/tankoubon';
import type { HomeSelection } from '@/hooks/use-home-selection';
import type { HomeSkeletonMetrics } from './home-page-utils';
import type { RecommendationItemType } from '@/types/recommendation';

export function HomeRandomSection(props: {
  randomArchives: Array<Archive | Tankoubon>;
  randomLoading: boolean;
  onRefresh: () => void;
  selection: HomeSelection;
  onRecommendationOpenReader: (itemType: RecommendationItemType, itemId: string) => void;
  onRecommendationFavorite: (itemType: RecommendationItemType, itemId: string) => void;
  metrics: HomeSkeletonMetrics;
  skeletonCount: number;
  t: (key: string) => string;
}) {
  return (
    <section
      class="mb-8"
      style={
        props.randomLoading && props.randomArchives.length === 0
          ? { 'min-height': props.metrics.randomRecommendationsPlaceholderMinHeight }
          : undefined
      }
    >
      <div class="flex items-center justify-between mb-4">
        <h2 class="text-2xl font-semibold">{props.t('home.randomRecommendations')}</h2>
        <div class="flex items-center gap-2">
          <Button
            variant="outline"
            size="sm"
            onClick={props.onRefresh}
            disabled={props.randomLoading}
            class="border-border bg-background hover:bg-accent hover:text-accent-foreground"
          >
            <RefreshCw class={`w-4 h-4 mr-2 ${props.randomLoading ? 'animate-spin' : ''}`} />
            {props.t('common.refresh')}
          </Button>
        </div>
      </div>
      {props.randomArchives.length > 0 ? (
        <HomeScrollableCardRow
          items={props.randomArchives}
          selectionMode={props.selection.selectionMode}
          selectedArchiveIds={props.selection.selectedArchiveIds}
          selectedTankoubonIds={props.selection.selectedTankoubonIds}
          onRequestEnterSelection={props.selection.enterSelectionMode}
          onToggleArchiveSelect={props.selection.toggleArchiveSelect}
          onToggleTankoubonSelect={props.selection.toggleTankoubonSelect}
          onRecommendationOpenReader={props.onRecommendationOpenReader}
          onRecommendationFavorite={props.onRecommendationFavorite}
        />
      ) : props.randomLoading ? (
        <div
          class="flex items-start gap-4 overflow-x-auto pb-2 pr-2"
          style={{ 'min-height': `${props.metrics.skeletonRowHeight}px` }}
        >
          <For each={Array.from({ length: props.skeletonCount })}>
            {() => (
              <div class="w-32 sm:w-36 md:w-40 lg:w-44 xl:w-48 shrink-0 space-y-2">
                <Skeleton class="aspect-3/4 w-full" />
                <Skeleton class="h-4 w-full" />
                <Skeleton class="h-4 w-2/3" />
              </div>
            )}
          </For>
        </div>
      ) : !props.randomLoading ? (
        <div class="text-center py-12">
          <p class="text-muted-foreground">{props.t('home.noRecommendations')}</p>
        </div>
      ) : null}
    </section>
  );
}
