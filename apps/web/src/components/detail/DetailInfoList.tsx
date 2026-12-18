import { For } from 'solid-js';
import type { JSX } from '@solidjs/web';
import { cn } from '@/lib/utils/utils';

export type DetailInfoItem = {
  label: JSX.Element;
  value: JSX.Element;
  title?: string;
};

type DetailInfoListProps = {
  items: DetailInfoItem[];
  class?: string;
};

export function DetailInfoList(props: DetailInfoListProps) {
  return (
    <dl class={cn('grid gap-3 text-sm', props.class)}>
      <For each={props.items}>
        {(item) => (
          <div
            class="flex items-start justify-between gap-4 pb-3 border-b border-border/50 last:border-0 last:pb-0"
            title={item.title}
          >
            <dt class="text-muted-foreground whitespace-nowrap shrink-0">{item.label}</dt>
            <dd class="text-right break-words">{item.value}</dd>
          </div>
        )}
      </For>
    </dl>
  );
}
