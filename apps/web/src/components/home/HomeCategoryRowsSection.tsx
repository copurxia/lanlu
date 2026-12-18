import { For } from 'solid-js';
import { ChevronRight } from '@lucide/solid';
import { Button } from '@/components/ui/button';
import { Skeleton } from '@/components/ui/skeleton';
import { HomeScrollableCardRow } from '@/components/home/HomeScrollableCardRow';
import type { Archive } from '@/types/archive';
import type { Tankoubon } from '@/types/tankoubon';
import type { Category } from '@/lib/services/category-service';
import type { HomeSelection } from '@/hooks/use-home-selection';
import type { HomeSkeletonMetrics } from './home-page-utils';

export function HomeCategoryRowsSection(props: {
  categoriesLoading: boolean;
  categoryRowsLoading: boolean;
  categories: Category[];
  categoryRows: Record<string, Array<Archive | Tankoubon>>;
  selection: HomeSelection;
  metrics: HomeSkeletonMetrics;
  skeletonCount: number;
  buildCategoryUrl: (catid: string) => string;
  t: (key: string) => string;
}) {
  return (
    <section
      class="mb-10 space-y-8"
      style={
        props.categoriesLoading || props.categoryRowsLoading
          ? { 'min-height': props.metrics.categoryRowsPlaceholderMinHeight }
          : undefined
      }
    >
      {props.categoriesLoading || (props.categoryRowsLoading && props.categories.length === 0) ? (
        <div class="space-y-6">
          <For each={Array.from({ length: 3 })}>
            {() => (
              <div class="space-y-3" style={{ 'min-height': props.metrics.categoryRowPlaceholderMinHeight }}>
                <Skeleton class="h-6 w-32" />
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
              </div>
            )}
          </For>
        </div>
      ) : props.categories.length > 0 ? (
        <For each={props.categories}>
          {(category) => {
            const rowItems = () => props.categoryRows[String(category.id)] || [];
            const rowLoading = () => props.categoryRowsLoading && rowItems().length === 0;
            return (
              <div
                class="space-y-3"
                style={rowLoading() ? { 'min-height': props.metrics.categoryRowPlaceholderMinHeight } : undefined}
              >
                <div class="flex items-center justify-between gap-3">
                  <a href={props.buildCategoryUrl(category.catid)} class="flex items-center gap-2 text-lg font-semibold hover:text-foreground">
                    {category.icon ? <span class="text-lg">{category.icon}</span> : null}
                    <span class="truncate">{category.name}</span>
                    <ChevronRight class="h-4 w-4 text-muted-foreground" />
                  </a>
                  <Button variant="ghost" size="sm" class="gap-1" asChild>
                    <a href={props.buildCategoryUrl(category.catid)}>
                      {props.t('home.viewMore')}
                      <ChevronRight class="h-4 w-4" />
                    </a>
                  </Button>
                </div>
                {rowLoading() ? (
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
                ) : rowItems().length > 0 ? (
                  <HomeScrollableCardRow
                    items={rowItems()}
                    selectionMode={props.selection.selectionMode}
                    selectedArchiveIds={props.selection.selectedArchiveIds}
                    selectedTankoubonIds={props.selection.selectedTankoubonIds}
                    onRequestEnterSelection={props.selection.enterSelectionMode}
                    onToggleArchiveSelect={props.selection.toggleArchiveSelect}
                    onToggleTankoubonSelect={props.selection.toggleTankoubonSelect}
                  />
                ) : (
                  <div class="text-sm text-muted-foreground">{props.t('home.noArchives')}</div>
                )}
              </div>
            );
          }}
        </For>
      ) : (
        <div class="text-sm text-muted-foreground">{props.t('home.noCategories')}</div>
      )}
    </section>
  );
}
