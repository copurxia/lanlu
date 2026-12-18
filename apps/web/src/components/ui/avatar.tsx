import { omit, createContext, createSignal, Show, useContext } from 'solid-js';
import { cn } from '@/lib/utils/utils';

const AvatarContext = createContext<{ loaded: () => boolean; setLoaded: (v: boolean) => void; failed: () => boolean; setFailed: (v: boolean) => void } | null>(null);

export function Avatar(props: Record<string, any>) {
  const rest = omit(props, 'class');
  const [loaded, setLoaded] = createSignal(false);
  const [failed, setFailed] = createSignal(false);
  return (
    <AvatarContext value={{ loaded, setLoaded, failed, setFailed }}>
      <span class={cn('relative flex h-10 w-10 shrink-0 overflow-hidden rounded-full', props.class)} {...rest}>
        {rest.children}
      </span>
    </AvatarContext>
  );
}

export function AvatarImage(props: Record<string, any>) {
  const ctx = useContext(AvatarContext);
  const rest = omit(props, 'class', 'src');
  return (
    <Show when={props.src}>
      <img
        class={cn('aspect-square h-full w-full', props.class)}
        onLoad={() => ctx?.setLoaded(true)}
        onError={() => ctx?.setFailed(true)}
        {...rest}
      />
    </Show>
  );
}

export function AvatarFallback(props: Record<string, any>) {
  const ctx = useContext(AvatarContext);
  const rest = omit(props, 'class');
  return (
    <Show when={!ctx?.loaded() || ctx?.failed()}>
      <span class={cn('flex h-full w-full items-center justify-center rounded-full bg-muted', props.class)} {...rest}>
        {rest.children}
      </span>
    </Show>
  );
}
