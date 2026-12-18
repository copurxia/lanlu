import { Show } from 'solid-js';
import type { JSX } from '@solidjs/web';
import { cn } from '@/lib/utils/utils';

type DetailHeroLayoutProps = {
  cover: JSX.Element;
  badges?: JSX.Element;
  title: JSX.Element;
  meta?: JSX.Element;
  description?: JSX.Element;
  tags?: JSX.Element;
  actions?: JSX.Element;
  /** URL for the clearlogo shown above the title (prototype pattern) */
  clearlogoUrl?: string;
  clearlogoAlt?: string;
  class?: string;
};

export function DetailHeroLayout(props: DetailHeroLayoutProps) {
  const bodyContent = () => (
    <>
      <Show when={props.badges}>
        <div class="flex flex-wrap items-center gap-2">{props.badges}</div>
      </Show>

      <Show when={props.clearlogoUrl}>
        <img
          src={props.clearlogoUrl}
          alt={props.clearlogoAlt || (typeof props.title === 'string' ? props.title : '') || ''}
          width={360}
          height={72}
          class="mt-4 mb-1 max-h-[72px] w-auto max-w-[min(360px,100%)] object-contain object-left drop-shadow-[0_14px_22px_rgba(0,0,0,0.42)]"
        />
      </Show>

      <h1 class="mt-3 text-2xl font-bold tracking-tight wrap-break-word sm:text-3xl lg:text-4xl">
        {props.title}
      </h1>

      <Show when={props.meta}>
        <div class="mt-2">{props.meta}</div>
      </Show>
      <Show when={props.description || props.tags}>
        <div class="mt-4 hidden sm:block">
          <Show when={props.description}>
            <p class="text-sm text-muted-foreground max-w-3xl line-clamp-3">{props.description}</p>
          </Show>
          <Show when={props.tags}>
            <div class="mt-3">{props.tags}</div>
          </Show>
        </div>
      </Show>
    </>
  );

  return (
    <section class={cn('detail-hero-grid', props.class)}>
      <div class="relative aspect-[2/3] w-full overflow-hidden rounded-2xl border border-border/60 bg-muted shadow-lg">
        {props.cover}
      </div>

      <div class="min-w-0 pb-1">{bodyContent()}</div>

      <Show when={props.actions}>
        <aside class="self-center">{props.actions}</aside>
      </Show>

      {/* Mobile: summary and tags span full width */}
      <div class="col-span-full sm:hidden">
        <Show when={props.description}>
          <p class="text-sm text-muted-foreground max-w-3xl line-clamp-3">{props.description}</p>
        </Show>
        <Show when={props.tags}>
          <div class="mt-3">{props.tags}</div>
        </Show>
      </div>
    </section>
  );
}
