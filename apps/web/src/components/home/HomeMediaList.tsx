import type { JSX } from '@solidjs/web';
import { For } from 'solid-js';
import { BookOpen, Check, Eye, Heart, Square } from '@lucide/solid';
import { HomeMediaItemMenu } from '@/components/home/HomeMediaItemMenu';
import { Badge } from '@/components/ui/badge';
import { Button } from '@/components/ui/button';
import { Spinner } from '@/components/ui/spinner';
import { useLanguage } from '@/contexts/LanguageContext';
import { getArchiveAssetId, getCoverAssetId } from '@/lib/utils/archive-assets';
import { cn } from '@/lib/utils/utils';
import { parseTags, stripNamespace } from '@/lib/utils/tag-utils';
import type { Archive } from '@/types/archive';
import type { Tankoubon } from '@/types/tankoubon';

type HomeMediaListProps = {
  items: Array<Archive | Tankoubon>;
  selectionMode: boolean;
  selectedArchiveIds: Set<string>;
  selectedTankoubonIds: Set<string>;
  onRequestEnterSelection: () => void;
  onToggleArchiveSelect: (id: string, selected: boolean) => void;
  onToggleTankoubonSelect: (id: string, selected: boolean) => void;
};

type HomeMediaListItemProps = {
  description: string;
  detailPath: string;
  id: string;
  coverSrc: string;
  coverAlt: string;
  infoText: string;
  rawTags: string;
  title: string;
  thumbnailAssetId?: number;
  type: 'archive' | 'tankoubon';
  isFavorite: boolean;
  isNew?: boolean;
  progress?: number;
  renderBadges?: (state: { isNew: boolean }) => JSX.Element | undefined;
  readerTargetId?: string;
  selectable: boolean;
  selectionMode: boolean;
  selected: boolean;
  onToggleSelected: (selected: boolean) => void;
  onRequestEnterSelection: () => void;
};

function isTankoubonItem(item: Archive | Tankoubon): item is Tankoubon {
  return 'tankoubon_id' in item;
}

function HomeMediaListItem(props: HomeMediaListItemProps) {
  const { t } = useLanguage();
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
      selectable={props.selectable}
      selectionMode={props.selectionMode}
      selected={props.selected}
      onToggleSelect={props.onToggleSelected}
      onRequestEnterSelection={props.onRequestEnterSelection}
    >
      {(state) => {
        const tags = () => parseTags(state.displayTags).map(stripNamespace);
        const badges = () => props.renderBadges?.({ isNew: state.isNew });

        return (
          <div
            class={cn(
              'relative rounded-lg border bg-card p-3 transition-shadow hover:shadow-xs sm:p-4',
              props.selectionMode && !props.selected && 'bg-card/70',
              props.selected && 'border-primary ring-1 ring-primary/30'
            )}
            role="button"
            tabindex={0}
            onClick={() => {
              if (props.selectionMode && props.selectable) {
                state.toggleSelected(!props.selected);
                return;
              }
              state.navigateToReader();
            }}
            onKeyDown={(e) => {
              if (e.key !== 'Enter' && e.key !== ' ') return;
              e.preventDefault();
              if (props.selectionMode && props.selectable) {
                state.toggleSelected(!props.selected);
                return;
              }
              state.navigateToReader();
            }}
            onContextMenu={state.handleContextMenu}
          >
            <div class="flex gap-3 sm:gap-4">
              <div class="relative h-24 w-16 shrink-0 overflow-hidden rounded-md bg-muted sm:h-28 sm:w-20">
                {props.coverSrc ? (
                  <img
                    src={props.coverSrc}
                    alt={props.coverAlt}
                    class="absolute inset-0 h-full w-full object-cover"
                    decoding="async"
                  />
                ) : (
                  <div class="absolute inset-0 flex items-center justify-center px-2 text-center text-[10px] text-muted-foreground">
                    {t('archive.noCover')}
                  </div>
                )}
              </div>

              <div class="min-w-0 flex-1 pr-24 sm:pr-28">
                <div class="flex items-start gap-2">
                  <h3 class="min-w-0 flex-1 font-semibold leading-tight line-clamp-2" title={state.displayTitle}>
                    {state.displayTitle}
                  </h3>
                  {badges() ? <div class="hidden shrink-0 items-center gap-1 sm:flex">{badges()}</div> : null}
                </div>

                <div class="mt-1 text-xs text-muted-foreground">{props.infoText}</div>

                {state.displayDescription ? (
                  <p class="mt-2 text-sm text-muted-foreground line-clamp-2" title={state.displayDescription}>
                    {state.displayDescription}
                  </p>
                ) : null}

                {tags().length > 0 ? (
                  <div class="mt-2 flex flex-wrap gap-1">
                    <For each={tags().slice(0, 8)}>
                      {(tag) => (
                        <Badge variant="secondary" class="max-w-full text-[10px] sm:text-xs" title={tag}>
                          <span class="truncate">{tag}</span>
                        </Badge>
                      )}
                    </For>
                  </div>
                ) : null}

                {badges() ? <div class="mt-2 flex items-center gap-1 sm:hidden">{badges()}</div> : null}
              </div>
            </div>

            <div class="absolute right-3 top-3 flex items-center gap-2">
              {props.selectable ? (
                <Button
                  type="button"
                  variant={props.selected ? 'default' : 'secondary'}
                  size="icon"
                  class="h-8 w-8"
                  aria-label={props.selected ? t('home.unselectItem') : t('home.selectItem')}
                  title={props.selected ? t('home.unselectItem') : t('home.selectItem')}
                  onClick={(event: MouseEvent) => {
                    event.stopPropagation();
                    state.toggleSelected(!props.selected);
                  }}
                >
                  {props.selected ? <Check class="h-4 w-4" /> : <Square class="h-4 w-4" />}
                </Button>
              ) : null}

              <Button
                asChild
                variant="secondary"
                size="icon"
                class="h-8 w-8"
                title={t('archive.details')}
                onClick={(event: MouseEvent) => event.stopPropagation()}
              >
                <a href={props.detailPath}>
                  <Eye class="h-4 w-4" />
                </a>
              </Button>

              <Button
                type="button"
                variant="secondary"
                size="icon"
                class={cn('h-8 w-8', state.isFavorite && 'text-red-500')}
                title={state.isFavorite ? t('common.unfavorite') : t('common.favorite')}
                disabled={state.favoriteLoading}
                onClick={(event: MouseEvent) => {
                  event.stopPropagation();
                  void state.toggleFavorite();
                }}
              >
                {state.favoriteLoading ? <Spinner size="sm" /> : <Heart class={cn('h-4 w-4', state.isFavorite && 'fill-current')} />}
              </Button>
            </div>
          </div>
        );
      }}
    </HomeMediaItemMenu>
  );
}

function HomeArchiveListRow(props: {
  archive: Archive;
  selectionMode: boolean;
  selected: boolean;
  onRequestEnterSelection: () => void;
  onToggleArchiveSelect: (id: string, selected: boolean) => void;
}) {
  const { t } = useLanguage();
  const progressText = () => props.archive.progress > 0 && props.archive.pagecount > 0
    ? ` • ${Math.round((props.archive.progress / props.archive.pagecount) * 100)}% ${t('common.read')}`
    : '';
  const infoText = () => `${t('archive.pages').replace('{count}', String(props.archive.pagecount))}${progressText()}`;
  const coverAssetId = () => getArchiveAssetId(props.archive, 'cover');
  const coverSrc = () => {
    const assetId = coverAssetId();
    return assetId ? `/api/assets/${assetId}` : '';
  };

  return (
    <HomeMediaListItem
      id={props.archive.arcid}
      type="archive"
      title={props.archive.title}
      description={props.archive.description}
      rawTags={props.archive.tags}
      coverSrc={coverSrc()}
      coverAlt={props.archive.title}
      thumbnailAssetId={coverAssetId()}
      detailPath={`/archive?id=${props.archive.arcid}`}
      readerTargetId={props.archive.arcid}
      infoText={infoText()}
      renderBadges={({ isNew }) => (isNew ? <Badge class="bg-red-500">{t('archive.new')}</Badge> : undefined)}
      selectable
      selectionMode={props.selectionMode}
      selected={props.selected}
      isFavorite={Boolean(props.archive.isfavorite)}
      isNew={props.archive.isnew}
      progress={props.archive.progress}
      onToggleSelected={(nextSelected) => props.onToggleArchiveSelect(props.archive.arcid, nextSelected)}
      onRequestEnterSelection={props.onRequestEnterSelection}
    />
  );
}

function HomeTankoubonListRow(props: {
  tankoubon: Tankoubon;
  selectionMode: boolean;
  selected: boolean;
  onRequestEnterSelection: () => void;
  onToggleTankoubonSelect: (id: string, selected: boolean) => void;
}) {
  const { t } = useLanguage();
  const archiveCount = () => typeof props.tankoubon.archive_count === 'number' ? props.tankoubon.archive_count : 0;
  const pageCount = () => typeof props.tankoubon.pagecount === 'number' ? props.tankoubon.pagecount : 0;
  const infoText = () => [
    `${archiveCount()} ${t('tankoubon.archives')}`,
    t('tankoubon.totalPages').replace('{count}', String(pageCount())),
  ].join(' • ');
  const coverAssetId = () => getCoverAssetId(props.tankoubon);
  const firstArchiveId = () => typeof props.tankoubon.children?.[0] === 'string' ? props.tankoubon.children[0] : '';

  return (
    <HomeMediaListItem
      id={props.tankoubon.tankoubon_id}
      type="tankoubon"
      title={props.tankoubon.title}
      description={props.tankoubon.description}
      rawTags={props.tankoubon.tags}
      coverSrc={coverAssetId() ? `/api/assets/${coverAssetId()}` : ''}
      coverAlt={props.tankoubon.title}
      thumbnailAssetId={coverAssetId()}
      detailPath={`/tankoubon?id=${props.tankoubon.tankoubon_id}`}
      readerTargetId={firstArchiveId() || undefined}
      infoText={infoText()}
      renderBadges={() => (
        <>
          <Badge class="bg-primary">
            <BookOpen class="mr-1 h-3 w-3" />
            {t('tankoubon.collection')}
          </Badge>
          <Badge variant="secondary">{archiveCount()}</Badge>
        </>
      )}
      selectable
      selectionMode={props.selectionMode}
      selected={props.selected}
      isFavorite={Boolean(props.tankoubon.isfavorite)}
      isNew={Boolean(props.tankoubon.isnew)}
      onToggleSelected={(nextSelected) => props.onToggleTankoubonSelect(props.tankoubon.tankoubon_id, nextSelected)}
      onRequestEnterSelection={props.onRequestEnterSelection}
    />
  );
}

export function HomeMediaList(props: HomeMediaListProps) {
  return (
    <div class="space-y-3">
      <For each={props.items}>
        {(item) => {
          if (isTankoubonItem(item)) {
            return (
              <HomeTankoubonListRow
                tankoubon={item}
                selectionMode={props.selectionMode}
                selected={props.selectedTankoubonIds.has(item.tankoubon_id)}
                onRequestEnterSelection={props.onRequestEnterSelection}
                onToggleTankoubonSelect={props.onToggleTankoubonSelect}
              />
            );
          }

          return (
            <HomeArchiveListRow
              archive={item}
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
