import { Show } from 'solid-js';
import { Button } from '@/components/ui/button';
import { RawImage } from '@/components/ui/raw-image';
import { useLanguage } from '@/contexts/LanguageContext';
import { cn } from '@/lib/utils/utils';
import { Edit, FileText, Trash2 } from '@lucide/solid';
import type { MetadataPagePatch } from '@/types/archive';

type PageListItemProps = {
  page: MetadataPagePatch;
  index: number;
  onEdit?: (page: MetadataPagePatch) => void;
  onRemove?: (page: MetadataPagePatch) => void;
};

export function PageListItem(props: PageListItemProps) {
  const { t } = useLanguage();
  const pageNum = () => props.page.page_number ?? props.index + 1;
  const pageTitle = () => props.page.title || `#${pageNum()}`;
  const hasActions = () => Boolean(props.onEdit || props.onRemove);

  return (
    <div
      class={cn(
        'flex items-start gap-2.5 rounded-md border border-border/40 px-2.5 py-2 transition-colors',
        'hover:border-border hover:bg-muted/40'
      )}
    >
      <Show
        when={props.page.thumb}
        fallback={
          <div class="flex h-10 w-7 shrink-0 items-center justify-center rounded bg-muted">
            <FileText class="h-4 w-4 text-muted-foreground" />
          </div>
        }
      >
        <div class="relative h-10 w-7 shrink-0 overflow-hidden rounded bg-muted">
          <RawImage
            src={props.page.thumb || ''}
            alt={pageTitle()}
            class="h-full w-full object-cover"
          />
        </div>
      </Show>

      <div class={cn('min-w-0', hasActions() ? 'flex-1 pr-1' : 'flex-1')}>
        <span
          class="text-xs font-medium leading-tight line-clamp-1"
          title={pageTitle()}
        >
          {pageTitle()}
        </span>
        <Show when={props.page.description}>
          <p
            class="text-[11px] text-muted-foreground line-clamp-1"
            title={props.page.description}
          >
            {props.page.description}
          </p>
        </Show>
      </div>

      <Show when={hasActions()}>
        <div class="flex shrink-0 flex-col items-center gap-1">
          <Show when={props.onEdit}>
            <Button
              type="button"
              variant="ghost"
              size="icon"
              class="h-6 w-6 text-muted-foreground hover:text-foreground"
              title={t('common.edit')}
              onClick={() => props.onEdit?.(props.page)}
            >
              <Edit class="h-3.5 w-3.5" />
            </Button>
          </Show>
          <Show when={props.onRemove}>
            <Button
              type="button"
              variant="ghost"
              size="icon"
              class="h-6 w-6 text-muted-foreground hover:text-destructive"
              title={t('common.delete')}
              onClick={() => props.onRemove?.(props.page)}
            >
              <Trash2 class="h-3.5 w-3.5" />
            </Button>
          </Show>
        </div>
      </Show>
    </div>
  );
}
