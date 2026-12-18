import { omit, createContext, createSignal, Show, useContext } from 'solid-js';
import { cn } from '@/lib/utils/utils';

const CollapsibleContext = createContext<{ open: () => boolean; setOpen: (v: boolean) => void } | null>(null);

export function Collapsible(props: Record<string, any>) {
  const rest = omit(props, 'class', 'open', 'defaultOpen', 'onOpenChange', 'children');
  const [internal, setInternal] = createSignal(!!props.defaultOpen);
  const open = () => (props.open !== undefined ? !!props.open : internal());
  const setOpen = (next: boolean) => {
    if (props.open === undefined) setInternal(next);
    props.onOpenChange?.(next);
  };
  return (
    <CollapsibleContext value={{ open, setOpen }}>
      <div class={cn(props.class)} {...rest}>{props.children}</div>
    </CollapsibleContext>
  );
}

export function CollapsibleTrigger(props: Record<string, any>) {
  const ctx = useContext(CollapsibleContext);
  const handleClick = (e: MouseEvent) => {
    props.onClick?.(e);
    if (!e.defaultPrevented) ctx?.setOpen(!ctx.open());
  };
  if (props.asChild) {
    return <span style={{ display: 'contents' }} onClick={handleClick}>{props.children}</span>;
  }
  return (
    <button type="button" class={props.class} onClick={handleClick} {...props}>
      {props.children}
    </button>
  );
}

export function CollapsibleContent(props: Record<string, any>) {
  const ctx = useContext(CollapsibleContext);
  const rest = omit(props, 'class', 'children');
  return (
    <Show when={ctx?.open()}>
      <div class={cn('motion-safe:animate-content-in motion-reduce:animate-none', props.class)} {...rest}>{props.children}</div>
    </Show>
  );
}
