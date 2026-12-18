import { clientOnly } from '@solidjs/web';
import { loadChunkWithRecovery } from '@/lib/utils/chunk-load-recovery';
import { For } from 'solid-js';
import { Skeleton } from '@/components/ui/skeleton';
import { Spinner } from '@/components/ui/spinner';
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from '@/components/ui/select';
import { Pagination } from '@/components/ui/pagination';
import { ChannelFeedSkeleton, TweetFeedSkeleton } from '@/components/home/HomeFeedLoading';
import { cn } from '@/lib/utils/utils';
import type { HomeViewMode } from '@/lib/utils/constants';
import type { Archive } from '@/types/archive';
import type { Tankoubon } from '@/types/tankoubon';
import type { HomeSelection } from '@/hooks/use-home-selection';

const HomeMediaList = clientOnly(
  () => loadChunkWithRecovery(() => import('@/components/home/HomeMediaList')),
  {
    export: 'HomeMediaList',
    lazy: true,
  }
);

const HomeMediaMasonry = clientOnly(
  () => loadChunkWithRecovery(() => import('@/components/home/HomeMediaMasonry')),
  {
    export: 'HomeMediaMasonry',
    lazy: true,
  }
);

const HomeMediaChannel = clientOnly(
  () => loadChunkWithRecovery(() => import('@/components/home/HomeMediaChannel')),
  {
    export: 'HomeMediaChannel',
    lazy: true,
  }
);

const HomeMediaTweet = clientOnly(
  () => loadChunkWithRecovery(() => import('@/components/home/HomeMediaTweet')),
  {
    export: 'HomeMediaTweet',
    lazy: true,
  }
);

export function HomeArchiveFeedSection(props: {
  archives: Array<Archive | Tankoubon>;
  loading: boolean;
  autoLoadingMore: boolean;
  homeViewMode: HomeViewMode;
  centeredFeedClassName: string;
  searchQuery: string;
  sortBy: string;
  onSortByChange: (value: string) => void;
  sortOrder: string;
  onSortOrderChange: (value: string) => void;
  selection: HomeSelection;
  statsText: string;
  currentPage: number;
  totalPages: number;
  onPageChange: (page: number) => void;
  continuous: boolean;
  hasMore: boolean;
  mainScrollRef: { current: HTMLElement | null };
  setSentinelEl: (el: HTMLDivElement | null) => void;
  t: (key: string) => string;
}) {
  return (
    <section>
      <div class="flex flex-col gap-3 mb-4">
        <div class="flex items-center justify-between gap-3">
          <h2 class="text-2xl font-semibold min-w-0 flex-1 truncate">
            {props.searchQuery ? props.t('home.searchResults') : props.t('home.allArchives')}
          </h2>
          <div class="flex items-center gap-2 shrink-0">
            <span class="hidden sm:inline text-sm text-muted-foreground">{props.t('home.sortBy')}</span>
            <Select value={props.sortBy} onValueChange={(value: string) => props.onSortByChange(value)}>
              <SelectTrigger class="w-[120px] sm:w-[140px] h-8">
                <SelectValue>
                  {props.sortBy === 'lastread' && props.t('home.lastRead')}
                  {props.sortBy === 'created_at' && props.t('home.createdAt')}
                  {props.sortBy === 'release_at' && props.t('home.releaseAt')}
                  {props.sortBy === 'updated_at' && props.t('home.updatedAt')}
                  {props.sortBy === 'title' && props.t('home.titleSort')}
                  {props.sortBy === 'relevance' && props.t('home.relevance')}
                  {props.sortBy === 'pagecount' && props.t('home.pageCount')}
                  {props.sortBy === '_default' && props.t('settings.smartFilterDefault')}
                </SelectValue>
              </SelectTrigger>
              <SelectContent>
                <SelectItem value="relevance">{props.t('home.relevance')}</SelectItem>
                <SelectItem value="lastread">{props.t('home.lastRead')}</SelectItem>
                <SelectItem value="created_at">{props.t('home.createdAt')}</SelectItem>
                <SelectItem value="release_at">{props.t('home.releaseAt')}</SelectItem>
                <SelectItem value="updated_at">{props.t('home.updatedAt')}</SelectItem>
                <SelectItem value="title">{props.t('home.titleSort')}</SelectItem>
                <SelectItem value="pagecount">{props.t('home.pageCount')}</SelectItem>
                <SelectItem value="_default">{props.t('settings.smartFilterDefault')}</SelectItem>
              </SelectContent>
            </Select>
            <Select value={props.sortOrder} onValueChange={(value: string) => props.onSortOrderChange(value)}>
              <SelectTrigger class="w-[88px] sm:w-[100px] h-8">
                <SelectValue>
                  {props.sortOrder === 'asc' && props.t('common.asc')}
                  {props.sortOrder === 'desc' && props.t('common.desc')}
                </SelectValue>
              </SelectTrigger>
              <SelectContent>
                <SelectItem value="asc">{props.t('common.asc')}</SelectItem>
                <SelectItem value="desc">{props.t('common.desc')}</SelectItem>
              </SelectContent>
            </Select>
          </div>
        </div>
      </div>

      {props.loading && props.archives.length > 0 && (
        <div class="flex items-center gap-2 mb-3 text-sm text-muted-foreground">
          <Spinner size="sm" />
          <span>{props.t('common.loading')}</span>
        </div>
      )}

      {props.archives.length > 0 ? (
        <>
          <div class={props.centeredFeedClassName || undefined}>
            {props.homeViewMode === 'list' ? (
              <HomeMediaList
                items={props.archives}
                selectionMode={props.selection.selectionMode}
                selectedArchiveIds={props.selection.selectedArchiveIds}
                selectedTankoubonIds={props.selection.selectedTankoubonIds}
                onRequestEnterSelection={props.selection.enterSelectionMode}
                onToggleArchiveSelect={props.selection.toggleArchiveSelect}
                onToggleTankoubonSelect={props.selection.toggleTankoubonSelect}
              />
            ) : props.homeViewMode === 'tweet' ? (
              <HomeMediaTweet
                fallback={<TweetFeedSkeleton />}
                items={props.archives}
                selectionMode={props.selection.selectionMode}
                selectedArchiveIds={props.selection.selectedArchiveIds}
                selectedTankoubonIds={props.selection.selectedTankoubonIds}
                onRequestEnterSelection={props.selection.enterSelectionMode}
                onToggleArchiveSelect={props.selection.toggleArchiveSelect}
                onToggleTankoubonSelect={props.selection.toggleTankoubonSelect}
              />
            ) : props.homeViewMode === 'channel' ? (
              <HomeMediaChannel
                fallback={<ChannelFeedSkeleton />}
                items={props.archives}
                selectionMode={props.selection.selectionMode}
                selectedArchiveIds={props.selection.selectedArchiveIds}
                selectedTankoubonIds={props.selection.selectedTankoubonIds}
                onRequestEnterSelection={props.selection.enterSelectionMode}
                onToggleArchiveSelect={props.selection.toggleArchiveSelect}
                onToggleTankoubonSelect={props.selection.toggleTankoubonSelect}
              />
            ) : (
              <HomeMediaMasonry
                items={props.archives}
                scrollContainerRef={props.mainScrollRef}
                selectionMode={props.selection.selectionMode}
                selectedArchiveIds={props.selection.selectedArchiveIds}
                selectedTankoubonIds={props.selection.selectedTankoubonIds}
                onRequestEnterSelection={props.selection.enterSelectionMode}
                onToggleArchiveSelect={props.selection.toggleArchiveSelect}
                onToggleTankoubonSelect={props.selection.toggleTankoubonSelect}
              />
            )}
          </div>
          <div class={cn('mt-4 flex items-center justify-between gap-3', props.centeredFeedClassName)}>
            <div class="text-xs sm:text-sm text-muted-foreground min-w-0 flex-1 truncate" title={props.statsText}>
              {props.statsText}
            </div>
            {!props.continuous && props.totalPages > 1 && (
              <Pagination
                currentPage={props.currentPage}
                totalPages={props.totalPages}
                onPageChange={props.onPageChange}
                {...({ class: 'justify-end py-0' } as any)}
              />
            )}
          </div>
          {props.continuous && props.hasMore && (
            <div class={cn('mt-6 flex flex-col items-center justify-center gap-3', props.centeredFeedClassName)}>
              <div ref={(node) => props.setSentinelEl(node)} class="h-1 w-full" />
              {props.homeViewMode === 'tweet' && (props.loading || props.autoLoadingMore) ? (
                <TweetFeedSkeleton count={2} append />
              ) : props.homeViewMode === 'channel' && (props.loading || props.autoLoadingMore) ? (
                <ChannelFeedSkeleton count={2} append />
              ) : (props.loading || props.autoLoadingMore) && (
                <div class="flex items-center gap-2 text-sm text-muted-foreground">
                  <Spinner size="sm" />
                  <span>{props.t('common.loading')}</span>
                </div>
              )}
            </div>
          )}
        </>
      ) : !props.loading ? (
        <div class="text-center py-12">
          <p class="text-muted-foreground">
            {props.searchQuery ? props.t('home.noMatchingArchives') : props.t('home.noArchives')}
          </p>
        </div>
      ) : props.homeViewMode === 'tweet' ? (
        <div class={props.centeredFeedClassName || undefined}><TweetFeedSkeleton /></div>
      ) : props.homeViewMode === 'channel' ? (
        <div class={props.centeredFeedClassName || undefined}><ChannelFeedSkeleton /></div>
      ) : props.homeViewMode === 'list' ? (
        <div class={cn('space-y-3', props.centeredFeedClassName)}>
          <For each={Array.from({ length: 4 })}>
            {() => (
              <div class="rounded-lg border bg-card p-3 sm:p-4">
                <div class="flex gap-3 sm:gap-4">
                  <Skeleton class="h-24 w-16 shrink-0 rounded-md sm:h-28 sm:w-20" />
                  <div class="min-w-0 flex-1 space-y-2">
                    <Skeleton class="h-5 w-2/3" />
                    <Skeleton class="h-4 w-1/3" />
                    <Skeleton class="h-4 w-full" />
                    <Skeleton class="h-4 w-5/6" />
                  </div>
                </div>
              </div>
            )}
          </For>
        </div>
      ) : (
        <div class="columns-2 gap-4 sm:columns-3 md:columns-4 lg:columns-5 xl:columns-6 2xl:columns-7 3xl:columns-8 4xl:columns-10 5xl:columns-11">
          <For each={Array.from({ length: 10 })}>
            {() => (
              <div class="mb-4 break-inside-avoid">
                <Skeleton class="aspect-3/4 w-full rounded-lg" />
              </div>
            )}
          </For>
        </div>
      )}
    </section>
  );
}
