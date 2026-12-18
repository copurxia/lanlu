import { For, Show } from 'solid-js';
import type { JSX } from '@solidjs/web';
import { Button } from '@/components/ui/button';
import { cn } from '@/lib/utils/utils';

export type DetailAction = {
  id: string;
  icon?: JSX.Element;
  title: string;
  onClick?: () => void;
  disabled?: boolean;
  destructive?: boolean;
  class?: string;
  dialog?: JSX.Element;
};

type DetailActionPanelProps = {
  primary: {
    label: JSX.Element;
    icon?: JSX.Element;
    onClick?: () => void;
    href?: string;
    disabled?: boolean;
    class?: string;
  };
  actions: DetailAction[];
  class?: string;
};

export function DetailActionPanel(props: DetailActionPanelProps) {
  const primaryButton = () => (
    <Button
      size="sm"
      class={cn('h-10 w-full gap-2 rounded-xl font-semibold', props.primary.class)}
      disabled={props.primary.disabled}
      onClick={props.primary.onClick}
    >
      {props.primary.icon}
      {props.primary.label}
    </Button>
  );

  return (
    <div
      class={cn(
        'glass-card p-3.5',
        'flex flex-col gap-2.5',
        props.class
      )}
    >
      <Show when={props.primary.href} fallback={primaryButton()}>
        <a href={props.primary.href!} class="w-full">
          {primaryButton()}
        </a>
      </Show>

      <div class="grid grid-cols-4 gap-2">
        <For each={props.actions}>
          {(action) => (
            <Show
              when={action.dialog}
              fallback={
                <Button
                  type="button"
                  variant="outline"
                  size="icon"
                  class={cn(
                    'h-10 w-full rounded-xl',
                    action.destructive && 'text-destructive hover:text-destructive',
                    action.class
                  )}
                  title={action.title}
                  disabled={action.disabled}
                  onClick={action.onClick}
                >
                  {action.icon}
                </Button>
              }
            >
              <div class="contents">{action.dialog}</div>
            </Show>
          )}
        </For>
      </div>
    </div>
  );
}
