import { omit, createContext, createSignal, createTrackedEffect, onSettled, Show, useContext } from 'solid-js';
import { Portal } from '@solidjs/web';
import { cn } from '@/lib/utils/utils';
import { applyRef } from '@/lib/utils/apply-ref';
import { useFloatingPosition } from '@/hooks/use-floating-position';
import { isFloatingPoint, type FloatingAnchor } from '@/lib/utils/floating-position';

type PopoverContextValue = {
  open: () => boolean;
  setOpen: (open: boolean) => void;
  rect: () => DOMRect | undefined;
  setRect: (rect: DOMRect | undefined) => void;
  triggerEl: () => HTMLElement | undefined;
  setTriggerEl: (el: HTMLElement | undefined) => void;
};

const PopoverContext = createContext<PopoverContextValue | null>(null);

export function Popover(props: Record<string, any>) {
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
    <PopoverContext value={{ open, setOpen, rect, setRect, triggerEl, setTriggerEl }}>
      <div style={{ display: 'contents' }} {...rest}>{props.children}</div>
    </PopoverContext>
  );
}

export function PopoverTrigger(props: Record<string, any>) {
  const ctx = useContext(PopoverContext);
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

export function PopoverAnchor(props: Record<string, any>) {
  const ctx = useContext(PopoverContext);
  const [anchorEl, setAnchorEl] = createSignal<HTMLElement | null>(null);

  createTrackedEffect(() => {
    if (!ctx?.open()) return;
    const el = anchorEl();
    if (!el) return;
    const measure = () => {
      const target = (el.firstElementChild as HTMLElement | null) ?? el;
      ctx?.setTriggerEl(target);
      const rect = target.getBoundingClientRect();
      if (rect.width > 0 || rect.height > 0) ctx.setRect(rect);
    };
    measure();
    window.addEventListener('resize', measure);
    window.addEventListener('scroll', measure, true);
    return () => {
      window.removeEventListener('resize', measure);
      window.removeEventListener('scroll', measure, true);
    };
  });

  return (
    <div ref={setAnchorEl} style={{ display: 'contents' }}>
      {props.children}
    </div>
  );
}

export function PopoverContent(props: Record<string, any>) {
  const ctx = useContext(PopoverContext);
  const rest = omit(props, 'class', 'children', 'align', 'side', 'sideOffset', 'style', 'anchorPoint', 'collisionPadding', 'ref');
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

  const contentStyle = () => {
    const anchorValue = floating.anchor;
    const anchorWidth = anchorValue && !isFloatingPoint(anchorValue) ? anchorValue.width : undefined;
    return {
      ...(props.style ?? {}),
      ...floating.style,
      ...(anchorWidth && anchorWidth > 0 ? { '--radix-popover-trigger-width': `${anchorWidth}px` } : {}),
    };
  };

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
          data-state="open"
          class={cn(
            'fixed z-tooltip w-72 rounded-md border border-white/22 dark:border-white/12 bg-white/85 dark:bg-slate-950/85 backdrop-blur-xl p-4 text-popover-foreground shadow-[0_18px_45px_rgba(15,23,42,0.18)] outline-hidden',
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
