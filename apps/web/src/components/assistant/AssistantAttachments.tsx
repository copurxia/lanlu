import { For, Show } from 'solid-js';
import { useNavigate } from '@solidjs/router';
import { BookOpen } from '@lucide/solid';
import { useLanguage } from '@/contexts/LanguageContext';
import { ArchiveService } from '@/lib/services/archive-service';
import type { AssistantAttachment } from '@/lib/services/assistant-service';
import { parseTags, stripNamespace } from '@/lib/utils/tag-utils';

function ArchiveAttachmentCard(props: { item: AssistantAttachment }) {
  const { t } = useLanguage();
  const navigate = useNavigate();
  const coverUrl = () => ArchiveService.getAssetUrl(props.item.coverAssetId);
  const tags = () =>
    parseTags(props.item.tags)
      .map(stripNamespace)
      .filter((tag) => tag.length > 0)
      .slice(0, 3);
  const detailHref = () => `/archive?id=${encodeURIComponent(props.item.id)}`;

  return (
    <a
      href={detailHref()}
      class="group flex gap-3 rounded-xl border border-border/60 bg-muted/25 p-2.5 text-left transition-colors hover:border-border hover:bg-muted/50"
      title={props.item.title}
      onClick={(event) => {
        if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey || event.button !== 0) {
          return;
        }
        event.preventDefault();
        navigate(detailHref());
      }}
    >
      <div class="relative flex h-[92px] w-[68px] shrink-0 items-center justify-center overflow-hidden rounded-lg bg-muted">
        <Show
          when={coverUrl()}
          fallback={<BookOpen class="h-5 w-5 text-muted-foreground" />}
        >
          <img
            src={coverUrl()}
            alt={props.item.title}
            class="h-full w-full object-cover transition-transform duration-300 group-hover:scale-105"
            loading="lazy"
            decoding="async"
          />
        </Show>
      </div>
      <div class="min-w-0 flex-1">
        <div class="truncate text-[13px] font-semibold text-foreground">
          {props.item.title || props.item.id}
        </div>
        <Show when={props.item.summary}>
          <div class="mt-0.5 line-clamp-2 text-xs leading-snug text-muted-foreground">
            {props.item.summary}
          </div>
        </Show>
        <div class="mt-1.5 flex flex-wrap items-center gap-1">
          <Show when={props.item.pagecount > 0}>
            <span class="rounded bg-muted px-1.5 py-0.5 text-[10px] text-muted-foreground">
              {t('archive.pages').replace('{count}', String(props.item.pagecount))}
            </span>
          </Show>
          <For each={tags()}>
            {(tag) => (
              <span class="max-w-[88px] truncate rounded bg-primary/10 px-1.5 py-0.5 text-[10px] text-primary">
                {tag}
              </span>
            )}
          </For>
        </div>
      </div>
    </a>
  );
}

export function AssistantAttachments(props: { attachments: AssistantAttachment[] }) {
  const { t } = useLanguage();
  const archives = () => props.attachments.filter((item) => item.kind === 'archive');

  return (
    <Show when={archives().length > 0}>
      <div class="space-y-2">
        <div class="flex items-center gap-1.5 text-xs font-medium text-muted-foreground">
          <BookOpen class="h-3 w-3" />
          <span>
            {t('assistant.attachmentsTitle', { count: String(archives().length) })}
          </span>
        </div>
        <div class="space-y-2">
          <For each={archives()}>
            {(item) => <ArchiveAttachmentCard item={item} />}
          </For>
        </div>
      </div>
    </Show>
  );
}
