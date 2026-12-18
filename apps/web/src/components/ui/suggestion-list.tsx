import { For, Show } from 'solid-js';
import { cn } from '@/lib/utils/utils';
import type { TagSuggestion } from '@/hooks/use-autocomplete';

type SuggestionLabelKey = 'label' | 'display';

export function SuggestionList(props: {
  suggestions: TagSuggestion[];
  selectedIndex: number;
  labelKey?: SuggestionLabelKey;
  onSelect: (suggestion: TagSuggestion) => void;
  onHover?: (index: number) => void;
}) {
  const labelKey = () => props.labelKey ?? 'label';
  return (
    <For each={props.suggestions}>
      {(suggestion, index) => (
        <div
          class={cn(
            'px-3 py-2 cursor-pointer text-sm',
            index() === props.selectedIndex
              ? 'bg-accent text-accent-foreground'
              : 'hover:bg-accent hover:text-accent-foreground'
          )}
          onMouseDown={(e) => { e.preventDefault(); props.onSelect(suggestion); }}
          onMouseEnter={() => props.onHover?.(index())}
        >
          <span class="font-medium">{suggestion[labelKey()]}</span>
          <Show when={suggestion[labelKey()] !== suggestion.value}>
            <span class="ml-2 text-muted-foreground text-xs">({suggestion.value})</span>
          </Show>
        </div>
      )}
    </For>
  );
}
