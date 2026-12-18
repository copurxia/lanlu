import { omit, createContext, createSignal, createTrackedEffect, Show, useContext } from 'solid-js';
import { Portal } from '@solidjs/web';
import { cn } from '@/lib/utils/utils';
import { isFloatingPoint, type FloatingAnchor } from '@/lib/utils/floating-position';
import {
  createFloatingTriggerState,
  useFloatingPanel,
  type FloatingTriggerState,
} from '@/hooks/use-floating-panel';

type PopoverContextValue = FloatingTriggerState;

const PopoverContext = createContext<PopoverContextValue | null>(null);

export function Popover(props: Record<string, any>) {
  const rest = omit(props, 'open', 'defaultOpen', 'onOpenChange', 'children');
  const state = createFloatingTriggerState(props);
  return (
    <PopoverContext value={state}>
      <div style={{ display: 'contents' }} {...rest}>{props.children}</div>
    </PopoverContext>
  );
}

export function PopoverTrigger(props: Record<string, any>) {
  const ctx = useContext(PopoverContext);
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

  const panel = useFloatingPanel({
    state: ctx,
    anchorPoint: () => props.anchorPoint as FloatingAnchor | undefined,
    align: () => props.align ?? 'start',
    side: () => props.side ?? 'bottom',
    sideOffset: () => props.sideOffset ?? 4,
    margin: () => props.collisionPadding ?? 8,
    ref: () => props.ref,
  });

  const contentStyle = () => {
    const anchorValue = panel.anchor;
    const anchorWidth = anchorValue && !isFloatingPoint(anchorValue) ? anchorValue.width : undefined;
    return {
      ...(props.style ?? {}),
      ...panel.style,
      ...(anchorWidth && anchorWidth > 0 ? { '--radix-popover-trigger-width': `${anchorWidth}px` } : {}),
    };
  };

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
          data-state={panel.exiting() ? 'closed' : 'open'}
          data-placement={placement()}
          class={cn(
            'fixed z-tooltip w-72 rounded-md border border-white/22 dark:border-white/12 bg-white/85 dark:bg-slate-950/85 backdrop-blur-xl p-4 text-popover-foreground shadow-[0_18px_45px_rgba(15,23,42,0.18)] outline-hidden motion-reduce:animate-none',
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
