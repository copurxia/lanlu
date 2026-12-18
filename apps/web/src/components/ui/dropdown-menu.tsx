import { omit, createContext, Show, useContext } from 'solid-js';
import { Portal } from '@solidjs/web';
import { Check, ChevronRight, Circle } from '@lucide/solid';
import { cn } from '@/lib/utils/utils';
import {
  createFloatingTriggerState,
  useFloatingPanel,
  type FloatingTriggerState,
} from '@/hooks/use-floating-panel';

type DropdownContextValue = FloatingTriggerState;

const DropdownContext = createContext<DropdownContextValue | null>(null);

export function DropdownMenu(props: Record<string, any>) {
  const rest = omit(props, 'open', 'defaultOpen', 'onOpenChange', 'children');
  const state = createFloatingTriggerState(props);
  return (
    <DropdownContext value={state}>
      <div style={{ display: 'contents' }} {...rest}>{props.children}</div>
    </DropdownContext>
  );
}

export function DropdownMenuTrigger(props: Record<string, any>) {
  const ctx = useContext(DropdownContext);
  const handleClick = (e: any) => {
    props.onClick?.(e);
    if (e?.defaultPrevented) return;
    ctx?.captureTrigger(e);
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

  const panel = useFloatingPanel({
    state: ctx,
    anchorPoint: () => props.anchorPoint,
    align: () => props.align ?? 'start',
    side: () => props.side ?? 'bottom',
    sideOffset: () => props.sideOffset ?? 4,
    margin: () => props.collisionPadding ?? 8,
    ref: () => props.ref,
  });

  const contentStyle = () => ({
    ...(props.style ?? {}),
    ...panel.style,
  });

  const placement = () => panel.position?.placement ?? 'bottom';
  const animationClass = () => {
    const top = placement() === 'top';
    if (panel.exiting()) return top ? 'animate-floating-out-top' : 'animate-floating-out-bottom';
    return top ? 'animate-floating-in-top' : 'animate-floating-in-bottom';
  };

  return (
    <Show when={panel.visible()}>
      <Portal>
        <div
          ref={(el) => panel.setContentRef(el)}
          role="menu"
          data-state={panel.exiting() ? 'closed' : 'open'}
          data-placement={placement()}
          class={cn(
            'fixed z-50 min-w-32 overflow-hidden rounded-md border bg-popover p-1 text-popover-foreground shadow-md motion-reduce:animate-none',
            placement() === 'top' ? 'origin-bottom' : 'origin-top',
            panel.exiting() ? 'pointer-events-none' : '',
            animationClass(),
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
        'relative flex cursor-default select-none items-center rounded-sm px-2 py-1.5 text-sm outline-hidden transition-colors duration-150 ease-out hover:bg-accent hover:text-accent-foreground active:bg-accent data-disabled:pointer-events-none data-disabled:opacity-50',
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
