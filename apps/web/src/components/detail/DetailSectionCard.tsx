import { Show } from 'solid-js';
import type { JSX } from '@solidjs/web';
import { cn } from '@/lib/utils/utils';

type DetailSectionCardProps = {
  title: JSX.Element;
  subtitle?: JSX.Element;
  children: JSX.Element;
  variant?: 'transparent' | 'glass';
  class?: string;
  headerClassName?: string;
  titleClassName?: string;
};

export function DetailSectionCard(props: DetailSectionCardProps) {
  const isGlass = () => (props.variant ?? 'transparent') === 'glass';

  return (
    <article
      class={cn(
        isGlass()
          ? 'glass-card'
          : 'border-none bg-transparent shadow-none dark:bg-transparent',
        props.class
      )}
    >
      <header
        class={cn(
          'flex items-start justify-between gap-3',
          isGlass() ? 'mx-4 mt-4 pb-3' : 'pb-3',
          'border-b border-border/50',
          props.headerClassName
        )}
      >
        <div class="flex-1 min-w-0">
          <h2
            class={cn(
              'text-base font-semibold tracking-tight lg:text-lg',
              props.titleClassName
            )}
          >
            {props.title}
          </h2>
          <Show when={props.subtitle}>
            <p class="mt-1 text-sm text-muted-foreground">{props.subtitle}</p>
          </Show>
        </div>
      </header>
      <div class={cn('pt-4', isGlass() && 'px-4 pb-4')}>{props.children}</div>
    </article>
  );
}
