import { Badge } from '@/components/ui/badge';
import { displayTagText } from './tankoubon-page-utils';
import { ExternalLink } from '@lucide/solid';

export type TankoubonTagBadgeProps = {
  tag: string;
  onTagClick: (tag: string) => void;
};

export function TankoubonTagBadge(props: TankoubonTagBadgeProps) {
  const key = () => String(props.tag || '').trim();
  const displayTag = () => displayTagText(key());
  const sourceInfo = () => {
    const raw = key();
    const idx = raw.indexOf(':');
    const namespace = idx > 0 ? raw.slice(0, idx).trim().toLowerCase() : '';
    const isSource = namespace === 'source';
    const sourceValue = isSource ? displayTagText(raw).trim() : '';
    const hasScheme = sourceValue.startsWith('http://') || sourceValue.startsWith('https://');
    const sourceUrl = isSource && sourceValue
      ? (hasScheme ? sourceValue : `https://${sourceValue}`)
      : '';
    return { isSource, sourceValue, sourceUrl };
  };

  return (
    <Badge
      variant="secondary"
      class="max-w-full cursor-pointer"
      title={props.tag}
      onClick={() => props.onTagClick(props.tag)}
    >
      <span class="flex items-center gap-1 max-w-full">
        <span class="truncate">{displayTag()}</span>
        {sourceInfo().isSource && sourceInfo().sourceValue && (
          <a
            href={sourceInfo().sourceUrl}
            target="_blank"
            rel="noopener noreferrer"
            class="hover:text-primary transition-colors shrink-0"
            title={sourceInfo().sourceUrl}
            onClick={(e: MouseEvent) => e.stopPropagation()}
          >
            <ExternalLink class="w-3.5 h-3.5" />
          </a>
        )}
      </span>
    </Badge>
  );
}
