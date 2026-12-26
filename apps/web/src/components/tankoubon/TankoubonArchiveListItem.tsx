import { createMemo, For } from 'solid-js';
import { Button } from '@/components/ui/button';
import { Badge } from '@/components/ui/badge';
import { Spinner } from '@/components/ui/spinner';
import { useLanguage } from '@/contexts/LanguageContext';
import { getArchiveAssetId } from '@/lib/utils/archive-assets';
import { parseTags, stripNamespace } from '@/lib/utils/tag-utils';
import { cn } from '@/lib/utils/utils';
import { Edit, Trash2 } from '@lucide/solid';
import type { Archive } from '@/types/archive';

type TankoubonArchiveListItemProps = {
  archive: Archive;
  isRemoving?: boolean;
  onEdit: (archive: Archive) => void;
  onRemove: (archive: Archive) => void;
};

export function TankoubonArchiveListItem(props: TankoubonArchiveListItemProps) {
  const { t } = useLanguage();
  const coverAssetId = createMemo(() => getArchiveAssetId(props.archive, 'cover'));
  const parsedTags = createMemo(() =>
    parseTags(props.archive.tags).map(stripNamespace).slice(0, 4)
  );

  return (
    <div
      class={cn(
        'flex items-start gap-2.5 rounded-md border border-border/40 px-2.5 py-2 transition-colors',
        'hover:border-border hover:bg-muted/40'
      )}
    >
      <div class="relative h-16 w-11 shrink-0 overflow-hidden rounded bg-muted">
        {coverAssetId() ? (
          <img
            src={`/api/assets/${coverAssetId()}`}
            alt={props.archive.title}
            class="absolute inset-0 h-full w-full object-cover"
            decoding="async"
          />
        ) : (
          <div class="absolute inset-0 flex items-center justify-center text-[9px] text-muted-foreground">
            {t('archive.noCover')}
          </div>
        )}
      </div>

      <div class="min-w-0 flex-1">
        <h3
          class="text-sm font-medium leading-tight line-clamp-2"
          title={props.archive.title}
        >
          {props.archive.title}
        </h3>

        {props.archive.description ? (
          <p
            class="mt-0.5 text-xs text-muted-foreground line-clamp-2"
            title={props.archive.description}
          >
            {props.archive.description}
          </p>
        ) : null}

        {parsedTags().length > 0 && (
          <div class="mt-1.5 flex flex-wrap gap-1">
            <For each={parsedTags()}>
              {(tag) => (
                <Badge
                  variant="secondary"
                  class="max-w-full text-[10px]"
                  title={tag}
                >
                  <span class="truncate">{tag}</span>
                </Badge>
              )}
            </For>
          </div>
        )}
      </div>

      <div class="flex shrink-0 flex-col items-center gap-1">
        <Button
          type="button"
          variant="ghost"
          size="icon"
          class="h-7 w-7 text-muted-foreground hover:text-foreground"
          title={`${t('common.edit')} ${props.archive.title}`}
          aria-label={`${t('common.edit')} ${props.archive.title}`}
          onClick={() => props.onEdit(props.archive)}
        >
          <Edit class="h-3.5 w-3.5" />
        </Button>
        <Button
          type="button"
          variant="ghost"
          size="icon"
          class="h-7 w-7 text-muted-foreground hover:text-destructive"
          title={`${t('tankoubon.removeArchive')} ${props.archive.title}`}
          aria-label={`${t('tankoubon.removeArchive')} ${props.archive.title}`}
          disabled={!!props.isRemoving}
          onClick={() => props.onRemove(props.archive)}
        >
          {props.isRemoving ? <Spinner size="sm" /> : <Trash2 class="h-3.5 w-3.5" />}
        </Button>
      </div>
    </div>
  );
}
