import { For, Show, createSignal } from 'solid-js';
import { Check, Eye, Heart, Square } from '@lucide/solid';
import { FeedPreviewPlaceholder } from '@/components/home/HomeFeedLoading';
import { HomeMediaItemMenu } from '@/components/home/HomeMediaItemMenu';
import { useArchivePreviewFeed } from '@/components/home/useArchivePreviewFeed';
import { Button } from '@/components/ui/button';
import { Spinner } from '@/components/ui/spinner';
import { useLanguage } from '@/contexts/LanguageContext';
import { ArchiveService, type PageInfo } from '@/lib/services/archive-service';
import { getArchiveAssetId, getCoverAssetId } from '@/lib/utils/archive-assets';
import { buildExactTagSearchQuery, parseTags, stripNamespace } from '@/lib/utils/tag-utils';
import { cn } from '@/lib/utils/utils';
import type { Archive } from '@/types/archive';
import type { Tankoubon } from '@/types/tankoubon';

const TWEET_PREVIEW_LIMIT = 9;
const TWEET_PREVIEW_SOURCE_SCAN_LIMIT = 24;
const TWEET_PREVIEW_FILE_PARAMS = {
  limit: TWEET_PREVIEW_SOURCE_SCAN_LIMIT,
  offset: 0,
  include_metadata: true,
} as const;

type HomeMediaTweetProps = {
  items: Array<Archive | Tankoubon>;
  selectionMode: boolean;
  selectedArchiveIds: Set<string>;
  selectedTankoubonIds: Set<string>;
  onRequestEnterSelection: () => void;
  onToggleArchiveSelect: (id: string, selected: boolean) => void;
  onToggleTankoubonSelect: (id: string, selected: boolean) => void;
};

type TweetTag = {
  canonical: string;
  label: string;
};

type TweetPreviewItem = {
  alt: string;
  id: string;
  src: string;
};

type TweetPreviewSource = {
  id: string;
  label: string;
  src: string;
};

type HomeMediaTweetCardProps = {
  description: string;
  detailPath: string;
  id: string;
  isFavorite: boolean;
  isNew?: boolean;
  progress?: number;
  rawTags: string;
  readerTargetId?: string;
  previewArchiveId?: string;
  contentMeta: string;
  selectionMode: boolean;
  selected: boolean;
  thumbnailAssetId?: number;
  coverPreviewUrl?: string;
  title: string;
  type: 'archive' | 'tankoubon';
  previewPriority?: boolean;
  onToggleSelected: (selected: boolean) => void;
  onRequestEnterSelection: () => void;
};

function isTankoubonItem(item: Archive | Tankoubon): item is Tankoubon {
  return 'tankoubon_id' in item;
}

function extractAuthor(tags: string, fallback: string): string {
  const artistTag = parseTags(tags).find((tag) => tag.trim().toLowerCase().startsWith('artist:'));
  if (!artistTag) return fallback;
  const label = stripNamespace(artistTag).trim();
  return label || fallback;
}

function buildTweetTags(rawTags: string): TweetTag[] {
  return parseTags(rawTags)
    .filter((tag) => {
      const namespace = tag.split(':', 1)[0]?.trim().toLowerCase() || '';
      return namespace !== 'artist';
    })
    .slice(0, 10)
    .map((tag) => ({
      canonical: tag,
      label: `#${stripNamespace(tag).replace(/\s+/g, '')}`,
    }));
}

function getAuthorInitial(author: string): string {
  const trimmed = author.trim();
  if (!trimmed) return '?';
  return Array.from(trimmed)[0]?.toUpperCase() || '?';
}

function getPagePreviewSrc(page: PageInfo): string {
  const pageMetadata = ArchiveService.getPageDisplayMetadata(page);
  const pageUrl = ArchiveService.getResolvedPageUrl(page);
  if (pageMetadata?.thumb?.trim()) return pageMetadata.thumb.trim();
  if (page.type === 'image' && pageUrl.trim()) return pageUrl.trim();
  return '';
}

async function loadTweetPreviewSources(archiveId: string): Promise<TweetPreviewSource[]> {
  const result = await ArchiveService.getFiles(archiveId, TWEET_PREVIEW_FILE_PARAMS);
  return result.pages
    .map((page, index) => {
      const src = getPagePreviewSrc(page);
      if (!src) return null;
      return {
        id: `${archiveId}:${ArchiveService.getPagePrimaryKey(page) || index}`,
        label: page.title || '',
        src,
      };
    })
    .filter((item): item is TweetPreviewSource => item !== null)
    .slice(0, TWEET_PREVIEW_LIMIT);
}

function TweetPreviewTile(props: {
  item: TweetPreviewItem;
  class?: string;
}) {
  return (
    <div class={cn('relative h-full w-full overflow-hidden bg-muted', props.class)}>
      <img
        src={props.item.src}
        alt={props.item.alt}
        class="absolute inset-0 h-full w-full object-cover"
        decoding="async"
      />
    </div>
  );
}

function TweetPreviewMedia(props: {
  emptyLabel: string;
  items: TweetPreviewItem[];
  loading: boolean;
  ready: boolean;
}) {
  return (
    <Show
      when={!(!props.ready && props.loading)}
      fallback={<FeedPreviewPlaceholder class="aspect-16/10 w-full rounded-none" label={props.emptyLabel} />}
    >
      {props.items.length === 0 ? (
        <div class="flex aspect-16/10 items-center justify-center bg-muted px-4 text-center text-sm text-muted-foreground">
          {props.loading ? <Spinner size="sm" /> : props.emptyLabel}
        </div>
      ) : props.items.length === 1 ? (
        <div class="feed-media-fade aspect-16/10 bg-border">
          <TweetPreviewTile item={props.items[0]} />
        </div>
      ) : props.items.length === 2 ? (
        <div class="feed-media-fade grid aspect-16/10 grid-cols-2 gap-px bg-border">
          <For each={props.items}>
            {(item) => (
              <TweetPreviewTile item={item} />
            )}
          </For>
        </div>
      ) : props.items.length === 3 ? (
        <div class="feed-media-fade grid aspect-16/10 grid-cols-2 grid-rows-2 gap-px bg-border">
          <TweetPreviewTile item={props.items[0]} class="row-span-2" />
          <TweetPreviewTile item={props.items[1]} />
          <TweetPreviewTile item={props.items[2]} />
        </div>
      ) : props.items.length === 4 ? (
        <div class="feed-media-fade grid aspect-16/10 grid-cols-2 grid-rows-2 gap-px bg-border">
          <For each={props.items}>
            {(item) => (
              <TweetPreviewTile item={item} />
            )}
          </For>
        </div>
      ) : props.items.length <= 6 ? (
        <div class="feed-media-fade grid aspect-3/2 grid-cols-3 grid-rows-2 gap-px bg-border">
          <For each={props.items}>
            {(item) => (
              <TweetPreviewTile item={item} />
            )}
          </For>
        </div>
      ) : (
        <div class="feed-media-fade grid aspect-square grid-cols-3 grid-rows-3 gap-px bg-border">
          <For each={props.items.slice(0, TWEET_PREVIEW_LIMIT)}>
            {(item) => (
              <TweetPreviewTile item={item} />
            )}
          </For>
        </div>
      )}
    </Show>
  );
}

function HomeMediaTweetCard(props: HomeMediaTweetCardProps) {
  const { t } = useLanguage();
  const [contentExpanded, setContentExpanded] = createSignal(false);
  const {
    items: previewSources,
    loading: previewLoading,
    ready: previewReady,
    targetRef: previewRef,
  } = useArchivePreviewFeed<TweetPreviewSource, HTMLButtonElement>({
    get archiveId() {
      return props.previewArchiveId;
    },
    get eager() {
      return props.previewPriority ?? false;
    },
    get enabled() {
      return Boolean(props.previewArchiveId);
    },
    loaderKey: 'tweet-preview',
    loadItems: loadTweetPreviewSources,
  });

  return (
    <HomeMediaItemMenu
      id={props.id}
      type={props.type}
      title={props.title}
      description={props.description}
      tags={props.rawTags}
      thumbnailAssetId={props.thumbnailAssetId}
      readerTargetId={props.readerTargetId}
      isFavorite={props.isFavorite}
      isNew={props.isNew ?? false}
      progress={props.progress}
      selectable
      selectionMode={props.selectionMode}
      selected={props.selected}
      onToggleSelect={props.onToggleSelected}
      onRequestEnterSelection={props.onRequestEnterSelection}
      children={(state) => {
        const author = () => extractAuthor(state.displayTags, props.type === 'archive' ? t('home.unknownArtist') : t('tankoubon.collection'));
        const tags = () => buildTweetTags(state.displayTags);
        const contentText = () => [state.displayTitle.trim(), state.displayDescription.trim()].filter(Boolean).join('\n\n');
        const canToggleContent = () => {
          const text = contentText();
          return text.length > 180 || text.includes('\n');
        };
        const coverPreviewItem = (): TweetPreviewItem | null => {
          const src = props.coverPreviewUrl?.trim() || '';
          return src ? { alt: props.title, id: `${props.id}:cover`, src } : null;
        };
        const hasCoverPreview = () => Boolean(coverPreviewItem());
        const previewItems = () => {
          if (!props.previewArchiveId) {
            const cover = coverPreviewItem();
            return cover ? [cover] : [];
          }
          return previewSources().map((item, index) => ({
            alt: item.label || `${state.displayTitle || author()} ${index + 1}`,
            id: item.id,
            src: item.src,
          }));
        };

        return (
          <article
            class={cn(
              'feed-card-enter rounded-2xl border bg-card px-4 py-4 shadow-xs transition-colors hover:bg-card/95 sm:px-5',
              props.selected && 'border-primary ring-1 ring-primary/30'
            )}
            style={{
              'content-visibility': 'auto',
              'contain-intrinsic-size': '340px 620px',
            }}
            onContextMenu={state.handleContextMenu}
          >
            <div class="flex items-start gap-3">
              <div class="flex h-11 w-11 shrink-0 items-center justify-center rounded-full bg-sky-100 text-sm font-semibold text-sky-700 dark:bg-sky-950/60 dark:text-sky-300">
                {getAuthorInitial(author())}
              </div>

              <div class="min-w-0 flex-1">
                <div class="flex items-start justify-between gap-3">
                  <div class="min-w-0">
                    <div class="truncate text-sm font-semibold text-foreground">{author()}</div>
                    <div class="text-xs text-muted-foreground">{props.contentMeta}</div>
                  </div>

                  <div class="flex items-center gap-2">
                    <Button
                      asChild
                      variant="ghost"
                      size="icon"
                      class="h-8 w-8 rounded-full text-muted-foreground"
                      title={t('archive.details')}
                    >
                      <a href={props.detailPath} onClick={(event: MouseEvent) => event.stopPropagation()}>
                        <Eye class="h-4 w-4" />
                      </a>
                    </Button>

                    <Button
                      type="button"
                      variant="ghost"
                      size="icon"
                      class={cn('h-8 w-8 rounded-full text-muted-foreground', state.isFavorite && 'text-red-500')}
                      title={state.isFavorite ? t('common.unfavorite') : t('common.favorite')}
                      disabled={state.favoriteLoading}
                      onClick={(event: MouseEvent) => {
                        event.stopPropagation();
                        void state.toggleFavorite();
                      }}
                    >
                      {state.favoriteLoading ? <Spinner size="sm" /> : <Heart class={cn('h-4 w-4', state.isFavorite && 'fill-current')} />}
                    </Button>

                    <Button
                      type="button"
                      variant={props.selected ? 'default' : 'ghost'}
                      size="icon"
                      class="h-8 w-8 rounded-full"
                      aria-label={props.selected ? t('home.unselectItem') : t('home.selectItem')}
                      title={props.selected ? t('home.unselectItem') : t('home.selectItem')}
                      onClick={(event: MouseEvent) => {
                        event.stopPropagation();
                        state.toggleSelected(!props.selected);
                      }}
                    >
                      {props.selected ? <Check class="h-4 w-4" /> : <Square class="h-4 w-4" />}
                    </Button>
                  </div>
                </div>

                {contentText() ? (
                  <div class="mt-3">
                    <div
                      class={cn(
                        'whitespace-pre-wrap wrap-break-word text-[15px] leading-6 text-foreground',
                        !contentExpanded() && canToggleContent() && 'line-clamp-5'
                      )}
                    >
                      {contentText()}
                    </div>
                    {canToggleContent() ? (
                      <button
                        type="button"
                        class="mt-2 text-sm font-medium text-sky-600 transition-colors hover:text-sky-500 hover:underline dark:text-sky-400 dark:hover:text-sky-300"
                        onClick={(event) => {
                          event.stopPropagation();
                          setContentExpanded((current) => !current);
                        }}
                      >
                        {contentExpanded() ? t('common.collapse') : t('common.expand')}
                      </button>
                    ) : null}
                  </div>
                ) : null}

                {tags().length > 0 ? (
                  <div class="mt-3 flex flex-wrap gap-x-3 gap-y-1 text-sm">
                    <For each={tags()}>
                      {(tag) => {
                        const exactQuery = buildExactTagSearchQuery(tag.canonical);
                        const href = exactQuery ? `/?q=${encodeURIComponent(exactQuery)}` : '/';
                        return (
                          <a
                            href={href}
                            class="font-medium text-sky-600 transition-colors hover:text-sky-500 hover:underline dark:text-sky-400 dark:hover:text-sky-300"
                          >
                            {tag.label}
                          </a>
                        );
                      }}
                    </For>
                  </div>
                ) : null}

                <button
                  type="button"
                  ref={previewRef}
                  class="mt-4 block w-full overflow-hidden rounded-2xl border bg-muted/40 text-left transition hover:border-sky-300 hover:bg-muted/55"
                  onClick={() => {
                    if (props.selectionMode) {
                      state.toggleSelected(!props.selected);
                      return;
                    }
                    state.navigateToReader();
                  }}
                >
                  <TweetPreviewMedia
                    items={previewItems()}
                    loading={previewLoading()}
                    ready={previewReady() || hasCoverPreview()}
                    emptyLabel={state.displayTitle || author()}
                  />
                  <div class="flex items-center justify-between gap-3 px-4 py-3">
                    <div class="min-w-0">
                      <div class="truncate text-sm font-medium text-foreground">{state.displayTitle || author()}</div>
                      <div class="truncate text-xs text-muted-foreground">{props.contentMeta}</div>
                    </div>
                    <span class="shrink-0 text-sm font-medium text-sky-600 dark:text-sky-400">
                      {t('archive.startReading')}
                    </span>
                  </div>
                </button>
              </div>
            </div>
          </article>
        );
      }}
    />
  );
}

function HomeArchiveTweetRow(props: {
  archive: Archive;
  selectionMode: boolean;
  selected: boolean;
  onRequestEnterSelection: () => void;
  onToggleArchiveSelect: (id: string, selected: boolean) => void;
  previewPriority: boolean;
}) {
  const { t } = useLanguage();
  const contentMeta = () => `${t('archive.pages').replace('{count}', String(props.archive.pagecount))}${props.archive.progress > 0 && props.archive.pagecount > 0 ? ` · ${Math.round((props.archive.progress / props.archive.pagecount) * 100)}% ${t('common.read')}` : ''}`;
  const coverAssetId = () => getArchiveAssetId(props.archive, 'cover');
  const isSourceItem = () => props.archive.arcid.startsWith('source:');
  const coverPreviewUrl = () => (isSourceItem() ? props.archive.cover_url?.trim() || '' : '');

  return (
    <HomeMediaTweetCard
      id={props.archive.arcid}
      type="archive"
      title={props.archive.title}
      description={props.archive.description}
      rawTags={props.archive.tags}
      detailPath={`/archive?id=${props.archive.arcid}`}
      readerTargetId={props.archive.arcid}
      previewArchiveId={isSourceItem() ? undefined : props.archive.arcid}
      coverPreviewUrl={coverPreviewUrl() || undefined}
      contentMeta={contentMeta()}
      selectionMode={props.selectionMode}
      selected={props.selected}
      isFavorite={Boolean(props.archive.isfavorite)}
      isNew={props.archive.isnew}
      progress={props.archive.progress}
      thumbnailAssetId={coverAssetId()}
      previewPriority={props.previewPriority}
      onToggleSelected={(nextSelected) => props.onToggleArchiveSelect(props.archive.arcid, nextSelected)}
      onRequestEnterSelection={props.onRequestEnterSelection}
    />
  );
}

function HomeTankoubonTweetRow(props: {
  tankoubon: Tankoubon;
  selectionMode: boolean;
  selected: boolean;
  onRequestEnterSelection: () => void;
  onToggleTankoubonSelect: (id: string, selected: boolean) => void;
  previewPriority: boolean;
}) {
  const { t } = useLanguage();
  const firstArchiveId = () => typeof props.tankoubon.children?.[0] === 'string' ? props.tankoubon.children[0] : '';
  const pageCount = () => typeof props.tankoubon.pagecount === 'number' ? props.tankoubon.pagecount : 0;
  const archiveCount = () => typeof props.tankoubon.archive_count === 'number' ? props.tankoubon.archive_count : 0;
  const coverAssetId = () => getCoverAssetId(props.tankoubon);
  const contentMeta = () => `${archiveCount()} ${t('tankoubon.archives')} · ${t('tankoubon.totalPages').replace('{count}', String(pageCount()))}`;
  return (
    <HomeMediaTweetCard
      id={props.tankoubon.tankoubon_id}
      type="tankoubon"
      title={props.tankoubon.title}
      description={props.tankoubon.description}
      rawTags={props.tankoubon.tags}
      detailPath={`/tankoubon?id=${props.tankoubon.tankoubon_id}`}
      readerTargetId={firstArchiveId() || undefined}
      previewArchiveId={firstArchiveId() || undefined}
      contentMeta={contentMeta()}
      selectionMode={props.selectionMode}
      selected={props.selected}
      isFavorite={Boolean(props.tankoubon.isfavorite)}
      isNew={Boolean(props.tankoubon.isnew)}
      thumbnailAssetId={coverAssetId()}
      previewPriority={props.previewPriority}
      onToggleSelected={(nextSelected) => props.onToggleTankoubonSelect(props.tankoubon.tankoubon_id, nextSelected)}
      onRequestEnterSelection={props.onRequestEnterSelection}
    />
  );
}

export function HomeMediaTweet(props: HomeMediaTweetProps) {
  return (
    <div class="space-y-4">
      <For each={props.items}>
        {(item, index) => {
          if (isTankoubonItem(item)) {
            return (
              <HomeTankoubonTweetRow
                tankoubon={item}
                previewPriority={index() < 2}
                selectionMode={props.selectionMode}
                selected={props.selectedTankoubonIds.has(item.tankoubon_id)}
                onRequestEnterSelection={props.onRequestEnterSelection}
                onToggleTankoubonSelect={props.onToggleTankoubonSelect}
              />
            );
          }

          return (
            <HomeArchiveTweetRow
              archive={item}
              previewPriority={index() < 2}
              selectionMode={props.selectionMode}
              selected={props.selectedArchiveIds.has(item.arcid)}
              onRequestEnterSelection={props.onRequestEnterSelection}
              onToggleArchiveSelect={props.onToggleArchiveSelect}
            />
          );
        }}
      </For>
    </div>
  );
}
