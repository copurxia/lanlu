import { createMemo, createSignal, createTrackedEffect, For } from 'solid-js';
import { useNavigate } from '@solidjs/router';
import { Button } from '@/components/ui/button';
import { Badge } from '@/components/ui/badge';
import { Spinner } from '@/components/ui/spinner';
import { useLanguage } from '@/contexts/LanguageContext';
import { FavoriteService } from '@/lib/services/favorite-service';
import { TankoubonService } from '@/lib/services/tankoubon-service';
import { logger } from '@/lib/utils/logger';
import { getArchiveAssetId } from '@/lib/utils/archive-assets';
import { buildReaderPath } from '@/lib/utils/reader';
import { parseTags, stripNamespace } from '@/lib/utils/tag-utils';
import { cn } from '@/lib/utils/utils';
import { Check, Eye, Heart, Minus, Square } from '@lucide/solid';
import type { Archive } from '@/types/archive';

export type TankoubonMemberCardProps = {
  archive: Archive;
  isRemoving: boolean;
  onRemove: () => void;
  selectionMode?: boolean;
  selected?: boolean;
  onToggleSelect?: () => void;
  tankoubonId?: string;
};

export function TankoubonMemberCard(props: TankoubonMemberCardProps) {
  const navigate = useNavigate();
  const langCtx = useLanguage();
  const t = langCtx.t;
  const coverAssetId = () => getArchiveAssetId(props.archive, 'cover');
  const canSelect = () => Boolean(props.onToggleSelect);
  const selectionMode = () => props.selectionMode ?? false;
  const selected = () => props.selected ?? false;
  const [isFavorite, setIsFavorite] = createSignal<boolean>(() => props.archive.isfavorite || false);
  const [favoriteLoading, setFavoriteLoading] = createSignal(false);
  const parsedTags = createMemo(() =>
    parseTags(props.archive.tags).map(stripNamespace).slice(0, 8)
  );

  createTrackedEffect(() => {
    setIsFavorite(props.archive.isfavorite || false);
  });

  const handleFavoriteClick = async (e: MouseEvent) => {
    e.stopPropagation();
    if (favoriteLoading()) return;
    setFavoriteLoading(true);
    try {
      const nextFavorite = !isFavorite();
      const success = await FavoriteService.setFavorite('archive', props.archive.arcid, nextFavorite);
      if (success) setIsFavorite(nextFavorite);
    } catch (error) {
      logger.operationFailed('toggle archive favorite', error);
    } finally {
      setFavoriteLoading(false);
    }
  };

  const handleNavigateToReader = () => {
    navigate(buildReaderPath(props.archive.arcid, props.archive.progress, props.tankoubonId));
  };

  const handleNavigateToDetails = () => {
    if (props.archive.arcid.startsWith('source:')) {
      navigate(`/archive?id=${encodeURIComponent(props.archive.arcid)}`);
      return;
    }
    navigate(`/archive?id=${props.archive.arcid}`);
  };

  const handleActivate = () => {
    if (selectionMode()) {
      props.onToggleSelect?.();
      return;
    }
    handleNavigateToReader();
  };

  return (
    <div
      class={cn(
        'relative rounded-lg border-none bg-transparent p-3 sm:p-4 cursor-pointer transition-shadow hover:shadow-xs',
        selectionMode() && selected() && 'bg-primary/5 ring-1 ring-primary/30',
        selectionMode() && !selected() && 'bg-muted/20',
      )}
      role="button"
      tabindex={0}
      onClick={handleActivate}
      onKeyDown={(e) => {
        if (e.key === 'Enter' || e.key === ' ') {
          e.preventDefault();
          handleActivate();
        }
      }}
    >
      {canSelect() ? (
        <button
          type="button"
          class={[
            'absolute left-3 top-3 z-10 inline-flex h-7 w-7 items-center justify-center rounded-full border transition-colors',
            selected()
              ? 'bg-primary text-primary-foreground border-primary/60 shadow-xs'
              : selectionMode()
                ? 'bg-background/95 text-foreground border-border shadow-xs hover:bg-background'
                : 'bg-background/90 text-muted-foreground border-border/80 shadow-xs hover:bg-background hover:text-foreground',
          ].join(' ')}
          onClick={(e: MouseEvent) => {
            e.stopPropagation();
            props.onToggleSelect?.();
          }}
          aria-label={selected() ? t('home.unselectItem') : t('home.selectItem')}
          title={selected() ? t('home.unselectItem') : t('home.selectItem')}
        >
          {selected() ? <Check class="h-4 w-4" /> : <Square class="h-4 w-4" />}
        </button>
      ) : null}

      {!selectionMode() ? (
        <div class="absolute right-3 top-3 flex items-center gap-2">
          <Button
            variant="secondary"
            size="icon"
            class="h-8 w-8"
            title={t('archive.details')}
            onClick={(e: MouseEvent) => {
              e.stopPropagation();
              handleNavigateToDetails();
            }}
          >
            <Eye class="h-4 w-4" />
          </Button>
          {TankoubonService.isLocallyStoredTankoubon(props.archive.arcid) && (
            <>
              <Button
                type="button"
                variant="secondary"
                size="icon"
                class={`h-8 w-8 ${isFavorite() ? 'text-red-500' : ''}`}
                title={isFavorite() ? t('common.unfavorite') : t('common.favorite')}
                disabled={favoriteLoading()}
                onClick={handleFavoriteClick}
              >
                {favoriteLoading() ? (
                  <Spinner size="sm" />
                ) : (
                  <Heart class={`h-4 w-4 ${isFavorite() ? 'fill-current' : ''}`} />
                )}
              </Button>
              <Button
                type="button"
                variant="secondary"
                size="icon"
                class="h-8 w-8"
                title={t('tankoubon.removeArchive')}
                disabled={props.isRemoving}
                onClick={(e: MouseEvent) => {
                  e.stopPropagation();
                  props.onRemove();
                }}
              >
                {props.isRemoving ? <Spinner size="sm" /> : <Minus class="h-4 w-4" />}
              </Button>
            </>
          )}
        </div>
      ) : null}

      <div class={cn('flex gap-3 sm:gap-4', canSelect() && 'pl-10')}>
        <div class="relative h-24 w-16 shrink-0 overflow-hidden rounded-md bg-muted">
          {coverAssetId() ? (
            <img
              src={`/api/assets/${coverAssetId()}`}
              alt={props.archive.title}
              class="absolute inset-0 h-full w-full object-cover"
              decoding="async"
            />
          ) : (
            <div class="absolute inset-0 flex items-center justify-center text-[10px] text-muted-foreground">
              {t('archive.noCover')}
            </div>
          )}
        </div>

        <div class={cn('min-w-0 flex-1', !selectionMode() && 'pr-28')}>
          <h3 class="font-semibold leading-tight line-clamp-2 hover:text-primary transition-colors" title={props.archive.title}>
            {props.archive.title}
          </h3>
          <div class="mt-1 text-xs text-muted-foreground">
            {t('archive.pages').replace('{count}', String(props.archive.pagecount))}
            {props.archive.progress > 0 && props.archive.pagecount > 0
              ? ` • ${Math.round((props.archive.progress / props.archive.pagecount) * 100)}% ${t('common.read')}`
              : ''}
          </div>

          {props.archive.description && (
            <p class="mt-2 text-sm text-muted-foreground line-clamp-2" title={props.archive.description}>
              {props.archive.description}
            </p>
          )}

          {parsedTags().length > 0 && (
            <div class="mt-2 flex flex-wrap gap-1">
              <For each={parsedTags()}>
                {(tag) => (
                  <Badge variant="secondary" class="max-w-full text-[10px] sm:text-xs" title={tag}>
                    <span class="truncate">{tag}</span>
                  </Badge>
                )}
              </For>
            </div>
          )}
        </div>
      </div>
    </div>
  );
}
