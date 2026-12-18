import { createSignal, For, Show } from 'solid-js';
import type { JSX } from '@solidjs/web';
import { ChevronDown, ChevronUp } from '@lucide/solid';
import { Button } from '@/components/ui/button';
import { cn } from '@/lib/utils/utils';

type CollapsibleTagRowProps = {
  items: JSX.Element[];
  /** Number of tags to show before collapsing. Default 12 */
  limit?: number;
  class?: string;
};

export function CollapsibleTagRow(props: CollapsibleTagRowProps) {
  const [expanded, setExpanded] = createSignal(false);
  const limit = () => props.limit ?? 12;
  const needsCollapse = () => props.items.length > limit();
  const visible = () => ((expanded() || !needsCollapse()) ? props.items : props.items.slice(0, limit()));
  const hiddenCount = () => props.items.length - limit();

  return (
    <Show when={props.items.length > 0}>
      <div class={cn('flex flex-wrap items-center gap-2', props.class)}>
        <For each={visible()}>{(item) => item}</For>
        <Show when={needsCollapse()}>
          <Button
            type="button"
            variant="ghost"
            size="sm"
            class="h-6 px-2 text-xs text-muted-foreground"
            onClick={() => setExpanded((v) => !v)}
            aria-expanded={expanded() ? 'true' : 'false'}
            title={expanded() ? '收起' : `展开 ${hiddenCount()} 个`}
          >
            <Show
              when={expanded()}
              fallback={
                <>
                  ...
                  <ChevronDown class="h-3.5 w-3.5" />
                </>
              }
            >
              <ChevronUp class="h-3.5 w-3.5" />
            </Show>
          </Button>
        </Show>
      </div>
    </Show>
  );
}
