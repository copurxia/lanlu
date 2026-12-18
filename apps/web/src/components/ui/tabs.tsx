import { omit, createContext, createSignal, Show, useContext } from 'solid-js';
import { cn } from '@/lib/utils/utils';

const TabsContext = createContext<{
  value: () => string | undefined;
  setValue: (value: string) => void;
} | null>(null);

export function Tabs(props: Record<string, any>) {
  const rest = omit(props, 'class', 'value', 'defaultValue', 'onValueChange');
  const [internal, setInternal] = createSignal<string | undefined>(props.defaultValue);
  const value = () => (props.value !== undefined ? props.value : internal());
  const setValue = (next: string) => {
    if (props.value === undefined) setInternal(next);
    props.onValueChange?.(next);
  };
  return (
    <TabsContext value={{ value, setValue }}>
      <div class={cn(props.class)} {...rest}>{rest.children}</div>
    </TabsContext>
  );
}

export function TabsList(props: Record<string, any>) {
  const rest = omit(props, 'class');
  return (
    <div
      role="tablist"
      class={cn('inline-flex h-10 items-center justify-center rounded-md bg-muted p-1 text-muted-foreground', props.class)}
      {...rest}
    />
  );
}

export function TabsTrigger(props: Record<string, any>) {
  const ctx = useContext(TabsContext);
  const rest = omit(props, 'class', 'value');
  const active = () => ctx?.value() === props.value;
  return (
    <button
      type="button"
      role="tab"
      aria-selected={active() ? 'true' : 'false'}
      data-state={active() ? 'active' : 'inactive'}
      class={cn(
        'inline-flex items-center justify-center whitespace-nowrap rounded-sm px-3 py-1.5 text-sm font-medium ring-offset-background transition-[color,background-color,box-shadow,transform] duration-200 ease-out active:scale-[0.98] focus-visible:outline-hidden focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2 disabled:pointer-events-none disabled:opacity-50 data-[state=active]:bg-background data-[state=active]:text-foreground data-[state=active]:shadow-xs',
        props.class
      )}
      onClick={() => ctx?.setValue(props.value)}
      {...rest}
    >
      {rest.children}
    </button>
  );
}

export function TabsContent(props: Record<string, any>) {
  const ctx = useContext(TabsContext);
  const rest = omit(props, 'class', 'value');
  return (
    <Show when={ctx?.value() === props.value}>
      <div
        role="tabpanel"
        data-state="active"
        class={cn('mt-2 ring-offset-background motion-safe:animate-content-in motion-reduce:animate-none focus-visible:outline-hidden focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2', props.class)}
        {...rest}
      />
    </Show>
  );
}
