import type { JSX } from '@solidjs/web';
import { cn } from '@/lib/utils/utils';

type DetailContentGridProps = {
  main: JSX.Element;
  side: JSX.Element;
  class?: string;
  mainClassName?: string;
  sideClassName?: string;
};

export function DetailContentGrid(props: DetailContentGridProps) {
  return (
    <div class={cn('detail-content-grid', props.class)}>
      <div class={cn('grid grid-cols-1 gap-7 min-w-0', props.mainClassName)}>{props.main}</div>
      <aside
        class={cn(
          'grid gap-6 content-start',
          'lg:sticky lg:top-[calc(var(--app-header-height)+1rem)]',
          props.sideClassName
        )}
      >
        {props.side}
      </aside>
    </div>
  );
}
