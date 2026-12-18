import { For } from 'solid-js';
import { Skeleton } from '@/components/ui/skeleton';
import { cn } from '@/lib/utils/utils';

function FeedMediaPlaceholder(props: {
  class?: string;
  label?: string;
}) {
  return (
    <div class={cn('feed-shimmer relative overflow-hidden bg-muted/80', props.class)}>
      <div class="absolute inset-0 bg-linear-to-br from-background/10 via-transparent to-foreground/5" />
      {props.label ? (
        <div class="absolute inset-x-4 bottom-4 rounded-full bg-background/75 px-3 py-1 text-xs text-muted-foreground shadow-xs backdrop-blur-sm">
          {props.label}
        </div>
      ) : null}
    </div>
  );
}

function FeedLoadingLine(props: {
  class?: string;
}) {
  return <Skeleton class={cn('feed-shimmer h-4 rounded-full', props.class)} />;
}

export function TweetFeedSkeleton(props: {
  count?: number;
  append?: boolean;
}) {
  const count = () => props.count ?? 4;
  const append = () => props.append ?? false;
  return (
    <div class={cn('space-y-4', append() && 'pt-2')}>
      <For each={Array.from({ length: count() })}>
        {() => (
        <div
          class="feed-card-enter rounded-2xl border bg-card px-4 py-4 shadow-xs sm:px-5"
        >
          <div class="flex items-start gap-3">
            <Skeleton class="feed-shimmer h-11 w-11 shrink-0 rounded-full" />
            <div class="min-w-0 flex-1 space-y-3">
              <div class="flex items-start justify-between gap-4">
                <div class="min-w-0 flex-1 space-y-2">
                  <FeedLoadingLine class="w-36 max-w-[60%]" />
                  <FeedLoadingLine class="h-3 w-24 max-w-[35%]" />
                </div>
                <div class="flex items-center gap-2">
                  <Skeleton class="feed-shimmer h-8 w-8 rounded-full" />
                  <Skeleton class="feed-shimmer h-8 w-8 rounded-full" />
                  <Skeleton class="feed-shimmer h-8 w-8 rounded-full" />
                </div>
              </div>
              <div class="space-y-2">
                <FeedLoadingLine class="w-full" />
                <FeedLoadingLine class="w-[92%]" />
                <FeedLoadingLine class="w-[68%]" />
              </div>
              <div class="flex flex-wrap gap-2">
                <Skeleton class="feed-shimmer h-6 w-16 rounded-full" />
                <Skeleton class="feed-shimmer h-6 w-20 rounded-full" />
                <Skeleton class="feed-shimmer h-6 w-14 rounded-full" />
              </div>
              <FeedMediaPlaceholder class="aspect-16/10 w-full rounded-2xl" />
            </div>
          </div>
        </div>
      )}
      </For>
    </div>
  );
}

export function ChannelFeedSkeleton(props: {
  count?: number;
  append?: boolean;
}) {
  const count = () => props.count ?? 3;
  const append = () => props.append ?? false;
  return (
    <div class={cn('space-y-4', append() && 'pt-2')}>
      <For each={Array.from({ length: count() })}>
        {() => (
        <div class="feed-card-enter px-1 py-2">
          <div class="flex items-end gap-3">
            <Skeleton class="feed-shimmer h-10 w-10 shrink-0 rounded-full" />
            <div class="min-w-0 flex-1 overflow-hidden rounded-[1.75rem] rounded-bl-md border border-border/70 bg-card/95 shadow-[0_16px_40px_hsl(var(--foreground)/0.08)] backdrop-blur-sm dark:bg-card/88 dark:shadow-[0_20px_48px_hsl(220_40%_2%/0.35)]">
              <FeedMediaPlaceholder class="aspect-16/10 w-full" />
              <div class="space-y-3 px-4 py-3 sm:px-5">
                <div class="space-y-2">
                  <FeedLoadingLine class="w-full" />
                  <FeedLoadingLine class="w-[88%]" />
                  <FeedLoadingLine class="w-[58%]" />
                </div>
                <div class="flex flex-wrap gap-2">
                  <Skeleton class="feed-shimmer h-6 w-16 rounded-full" />
                  <Skeleton class="feed-shimmer h-6 w-20 rounded-full" />
                  <Skeleton class="feed-shimmer h-6 w-14 rounded-full" />
                </div>
                <div class="flex justify-end">
                  <FeedLoadingLine class="h-3 w-28" />
                </div>
              </div>
            </div>
          </div>
        </div>
      )}
      </For>
    </div>
  );
}

export function FeedPreviewPlaceholder(props: {
  class?: string;
  label?: string;
}) {
  return <FeedMediaPlaceholder class={props.class} label={props.label} />;
}
