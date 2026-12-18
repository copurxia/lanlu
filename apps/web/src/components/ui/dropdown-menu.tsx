import { omit, createContext, createSignal, onSettled, Show, useContext } from 'solid-js';
import { Portal } from '@solidjs/web';
import { Check, ChevronRight, Circle } from '@lucide/solid';
import { cn } from '@/lib/utils/utils';
import { applyRef } from '@/lib/utils/apply-ref';
import { useFloatingPosition } from '@/hooks/use-floating-position';
import type { FloatingAnchor } from '@/lib/utils/floating-position';

type DropdownContextValue = {
  open: () => boolean;
  setOpen: (open: boolean) => void;
  rect: () => DOMRect | undefined;
  setRect: (rect: DOMRect | undefined) => void;
  triggerEl: () => HTMLElement | undefined;
  setTriggerEl: (el: HTMLElement | undefined) => void;
};

const DropdownContext = createContext<DropdownContextValue | null>(null);

export function DropdownMenu(props: Record<string, any>) {
  const rest = omit(props, 'open', 'defaultOpen', 'onOpenChange', 'children');
  const [internal, setInternal] = createSignal(!!props.defaultOpen);
  const [rect, setRect] = createSignal<DOMRect | undefined>();
  const [triggerEl, setTriggerEl] = createSignal<HTMLElement | undefined>();
  const open = () => (props.open !== undefined ? !!props.open : internal());
  const setOpen = (next: boolean) => {
    if (props.open === undefined) setInternal(next);
    props.onOpenChange?.(next);
  };
  return (
    <DropdownContext value={{ open, setOpen, rect, setRect, triggerEl, setTriggerEl }}>
      <div style={{ display: 'contents' }} {...rest}>{props.children}</div>
    </DropdownContext>
  );
}

export function DropdownMenuTrigger(props: Record<string, any>) {
  const ctx = useContext(DropdownContext);
  const handleClick = (e: any) => {
    props.onClick?.(e);
    if (e?.defaultPrevented) return;
    const target = (e.currentTarget?.getBoundingClientRect?.().width ? e.currentTarget : e.target?.closest?.('button, [role="button"], a')) ?? e.target;
    ctx?.setTriggerEl(target ?? undefined);
    ctx?.setRect(target?.getBoundingClientRect?.() ?? e.currentTarget?.getBoundingClientRect?.());
    ctx?.setOpen(!ctx.open());
  };
  if (props.asChild) {
    return (
      <span style={{ display: 'contents' }} onClick={handleClick} onMouseDown={(e) => e.stopPropagation()}>
        {props.children}
      </span>
    );
  }
  return (
    <button type="button" class={props.class} onClick={handleClick} onMouseDown={(e) => e.stopPropagation()}>
      {props.children}
    </button>
  );
}

export function DropdownMenuGroup(props: Record<string, any>) {
  return <div role="group">{props.children}</div>;
}

export function DropdownMenuPortal(props: { children?: any }) {
  return <>{props.children}</>;
}

export function DropdownMenuContent(props: Record<string, any>) {
  const ctx = useContext(DropdownContext);
  const rest = omit(props, 'class', 'children', 'sideOffset', 'align', 'side', 'style', 'anchorPoint', 'collisionPadding', 'ref');
  let contentRef: HTMLDivElement | undefined;

  const anchor = (): FloatingAnchor | undefined => {
    const point = props.anchorPoint;
    if (point) return point;
    const triggerEl = ctx?.triggerEl();
    if (triggerEl && triggerEl.isConnected) {
      const rect = triggerEl.getBoundingClientRect();
      if (rect.width > 0 || rect.height > 0) return rect;
    }
    return ctx?.rect();
  };

  const floating = useFloatingPosition({
    open: () => !!ctx?.open(),
    anchor,
    align: () => props.align ?? 'start',
    side: () => props.side ?? 'bottom',
    sideOffset: () => props.sideOffset ?? 4,
    margin: () => props.collisionPadding ?? 8,
  });

  const setRef = (el: HTMLDivElement) => {
    contentRef = el;
    floating.setContentEl(el);
    applyRef(props.ref, el);
  };

  const contentStyle = () => ({
    ...(props.style ?? {}),
    ...floating.style,
  });

  onSettled(() => {
    const onDocMouseDown = (e: MouseEvent) => {
      if (!ctx?.open()) return;
      if (contentRef && e.target instanceof Node && contentRef.contains(e.target)) return;
      ctx?.setOpen(false);
    };
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key === 'Escape' && ctx?.open()) ctx.setOpen(false);
    };
    document.addEventListener('mousedown', onDocMouseDown);
    document.addEventListener('keydown', onKeyDown);
    return () => {
      document.removeEventListener('mousedown', onDocMouseDown);
      document.removeEventListener('keydown', onKeyDown);
    };
  });

  return (
    <Show when={ctx?.open()}>
      <Portal>
        <div
          ref={(el) => setRef(el)}
          role="menu"
          data-state="open"
          class={cn(
            'fixed z-50 min-w-32 overflow-hidden rounded-md border bg-popover p-1 text-popover-foreground shadow-md',
            props.class
          )}
          style={contentStyle()}
          {...rest}
        >
          {props.children}
        </div>
      </Portal>
    </Show>
  );
}

function menuItem(props: Record<string, any>, opts?: { closeOnSelect?: boolean; role?: string }) {
  const ctx = useContext(DropdownContext);
  const rest = omit(props, 'class', 'children', 'inset', 'asChild', 'onClick', 'onSelect', 'disabled');
  return (
    <div
      role={(opts?.role ?? 'menuitem') as any}
      data-disabled={props.disabled ? '' : undefined}
      class={cn(
        'relative flex cursor-default select-none items-center rounded-sm px-2 py-1.5 text-sm outline-hidden transition-colors hover:bg-accent hover:text-accent-foreground data-disabled:pointer-events-none data-disabled:opacity-50',
        props.inset && 'pl-8',
        props.class
      )}
      onMouseDown={(e) => e.stopPropagation()}
      onClick={(e) => {
        if (props.disabled) return;
        props.onClick?.(e);
        props.onSelect?.(e);
        if (opts?.closeOnSelect !== false && !e.defaultPrevented) ctx?.setOpen(false);
      }}
      {...rest}
    >
      {props.children}
    </div>
  );
}

export function DropdownMenuItem(props: Record<string, any>) {
  return menuItem(props);
}

export function DropdownMenuCheckboxItem(props: Record<string, any>) {
  const ctx = useContext(DropdownContext);
  const rest = omit(props, 'class', 'children', 'checked', 'onCheckedChange', 'onSelect', 'disabled');
  return (
    <div
      role="menuitemcheckbox"
      aria-checked={props.checked ? 'true' : 'false'}
      data-state={props.checked ? 'checked' : 'unchecked'}
      data-disabled={props.disabled ? '' : undefined}
      class={cn(
        'relative flex cursor-default select-none items-center rounded-sm py-1.5 pl-8 pr-2 text-sm outline-hidden transition-colors hover:bg-accent hover:text-accent-foreground data-disabled:pointer-events-none data-disabled:opacity-50',
        props.class
      )}
      onClick={(e) => {
        if (props.disabled) return;
        props.onCheckedChange?.(!props.checked);
        props.onSelect?.(e);
      }}
      {...rest}
    >
      <span class="absolute left-2 flex h-3.5 w-3.5 items-center justify-center">
        {props.checked && <Check class="h-4 w-4" />}
      </span>
      {props.children}
    </div>
  );
}

export function DropdownMenuRadioItem(props: Record<string, any>) {
  const ctx = useContext(DropdownContext);
  return (
    <div
      role="menuitemradio"
      class={cn(
        'relative flex cursor-default select-none items-center rounded-sm py-1.5 pl-8 pr-2 text-sm outline-hidden transition-colors hover:bg-accent hover:text-accent-foreground',
        props.class
      )}
      onClick={(e) => {
        props.onClick?.(e);
        props.onSelect?.(e);
        ctx?.setOpen(false);
      }}
    >
      <span class="absolute left-2 flex h-3.5 w-3.5 items-center justify-center">
        <Circle class="h-2 w-2 fill-current" />
      </span>
      {props.children}
    </div>
  );
}

export function DropdownMenuLabel(props: Record<string, any>) {
  const rest = omit(props, 'class', 'children', 'inset');
  return <div class={cn('px-2 py-1.5 text-sm font-semibold', props.inset && 'pl-8', props.class)} {...rest}>{props.children}</div>;
}

export function DropdownMenuSeparator(props: Record<string, any>) {
  const rest = omit(props, 'class');
  return <div class={cn('-mx-1 my-1 h-px bg-muted', props.class)} {...rest} />;
}

export function DropdownMenuShortcut(props: Record<string, any>) {
  const rest = omit(props, 'class');
  return <span class={cn('ml-auto text-xs tracking-widest opacity-60', props.class)} {...rest} />;
}

export function DropdownMenuSub(props: Record<string, any>) {
  return <div>{props.children}</div>;
}

export function DropdownMenuSubTrigger(props: Record<string, any>) {
  const rest = omit(props, 'class', 'children', 'inset');
  return (
    <div class={cn('flex cursor-default select-none items-center rounded-sm px-2 py-1.5 text-sm outline-hidden hover:bg-accent', props.inset && 'pl-8', props.class)} {...rest}>
      {props.children}
      <ChevronRight class="ml-auto h-4 w-4" />
    </div>
  );
}

export function DropdownMenuSubContent(props: Record<string, any>) {
  const rest = omit(props, 'class', 'children');
  return <div class={cn('min-w-32 rounded-md border bg-popover p-1 text-popover-foreground shadow-lg', props.class)} {...rest}>{props.children}</div>;
}

export function DropdownMenuRadioGroup(props: Record<string, any>) {
  return <div role="group" {...props}>{props.children}</div>;
}
