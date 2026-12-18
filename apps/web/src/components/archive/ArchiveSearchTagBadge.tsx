import { Show } from 'solid-js';
import { ExternalLink } from '@lucide/solid';
import { Badge } from '@/components/ui/badge';
import { stripNamespace } from '@/lib/utils/tag-utils';
import { cn } from '@/lib/utils/utils';

interface ArchiveSearchTagBadgeProps {
  displayFullTag: string;
  canonicalFullTag?: string;
  onClick: () => void;
  class?: string;
}

export function ArchiveSearchTagBadge(props: ArchiveSearchTagBadgeProps) {
  const canonical = () => props.canonicalFullTag || props.displayFullTag;
  const namespace = () => {
    const colonIdx = canonical().indexOf(':');
    return colonIdx > 0 ? canonical().slice(0, colonIdx).trim().toLowerCase() : '';
  };
  const isSource = () => namespace() === 'source';
  const sourceValue = () => (isSource() ? stripNamespace(canonical()).trim() : '');
  const sourceUrl = () =>
    isSource() ? (sourceValue().startsWith('http') ? sourceValue() : `https://${sourceValue()}`) : '';

  return (
    <Badge
      variant="secondary"
      class={cn('cursor-pointer max-w-full', props.class)}
      title={props.displayFullTag}
      onClick={() => props.onClick()}
    >
      <span class="flex items-center gap-1 max-w-full">
        <span class="truncate">{stripNamespace(props.displayFullTag)}</span>
        <Show when={isSource() && sourceValue()}>
          <a
            href={sourceUrl()}
            target="_blank"
            rel="noopener noreferrer"
            class="hover:text-primary transition-colors shrink-0"
            title={sourceUrl()}
            onClick={(e) => e.stopPropagation()}
          >
            <ExternalLink class="w-3.5 h-3.5" />
          </a>
        </Show>
      </span>
    </Badge>
  );
}
