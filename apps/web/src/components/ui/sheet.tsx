import { omit, createContext, createSignal, createTrackedEffect, onSettled, Show, useContext } from 'solid-js';
import { Portal } from '@solidjs/web';
import { X } from '@lucide/solid';
import { cva, type VariantProps } from 'class-variance-authority';
import { cn } from '@/lib/utils/utils';
import { usePresence } from '@/hooks/use-presence';
import { activateFocusTrap } from '@/lib/utils/focus-trap';

const SheetContext = createContext<{ open: () => boolean; setOpen: (open: boolean) => void } | null>(null);

export function Sheet(props: Record<string, any>) {
  const rest = omit(props, 'open', 'defaultOpen', 'onOpenChange', 'children');
  const [internal, setInternal] = createSignal(!!props.defaultOpen);
  const open = () => (props.open !== undefined ? !!props.open : internal());
  const setOpen = (next: boolean) => {
    if (props.open === undefined) setInternal(next);
    props.onOpenChange?.(next);
  };
  return (
    <SheetContext value={{ open, setOpen }}>
      <div style={{ display: 'contents' }} {...rest}>{props.children}</div>
    </SheetContext>
  );
}

export function SheetTrigger(props: Record<string, any>) {
  const ctx = useContext(SheetContext);
  const handleClick = (e: any) => {
    props.onClick?.(e);
    if (!e?.defaultPrevented) ctx?.setOpen(true);
  };
  if (props.asChild) {
    return <span style={{ display: 'contents' }} onClick={handleClick}>{props.children}</span>;
  }
  return <button type="button" class={props.class} onClick={handleClick}>{props.children}</button>;
}

export function SheetClose(props: Record<string, any>) {
  const ctx = useContext(SheetContext);
  const handleClick = (e: any) => {
    props.onClick?.(e);
    if (!e?.defaultPrevented) ctx?.setOpen(false);
  };
  if (props.asChild) {
    return <span style={{ display: 'contents' }} onClick={handleClick}>{props.children}</span>;
  }
  return <button type="button" class={props.class} onClick={handleClick}>{props.children}</button>;
}

export function SheetPortal(props: { children?: any }) {
  return <>{props.children}</>;
}

export function SheetOverlay(props: Record<string, any>) {
  const ctx = useContext(SheetContext);
  const rest = omit(props, 'class');
  return (
    <Show when={ctx?.open()}>
      <div
        class={cn(
          'fixed inset-0 z-50 bg-white/55 dark:bg-black/55 backdrop-blur-sm motion-reduce:animate-none motion-safe:animate-overlay-in',
          props.class
        )}
        onClick={() => ctx?.setOpen(false)}
        {...rest}
      />
    </Show>
  );
}

const sheetVariants = cva(
  'fixed z-50 gap-4 bg-white/85 dark:bg-slate-950/85 backdrop-blur-xl border-white/22 dark:border-white/12 p-6 shadow-[0_18px_45px_rgba(15,23,42,0.18)] will-change-transform motion-reduce:animate-none max-h-dvh overflow-y-auto overscroll-contain touch-pan-y',
  {
    variants: {
      side: {
        top: 'inset-x-0 top-0 border-b',
        bottom: 'inset-x-0 bottom-0 border-t',
        left: 'inset-y-0 left-0 h-full w-3/4 border-r sm:max-w-sm',
        right: 'inset-y-0 right-0 h-full w-3/4 border-l',
      },
    },
    defaultVariants: { side: 'right' },
  }
);

export function SheetContent(props: Record<string, any> & VariantProps<typeof sheetVariants> & { showCloseButton?: boolean; closeLabel?: string }) {
  const ctx = useContext(SheetContext);
  const presence = usePresence(() => !!ctx?.open(), 240);
  const rest = omit(props, 'side', 'class', 'children', 'showCloseButton', 'closeLabel');
  const [sheetEl, setSheetEl] = createSignal<HTMLDivElement | null>(null);

  createTrackedEffect(() => {
    const open = !!ctx?.open();
    const el = sheetEl();
    if (!open || !el) return;
    return activateFocusTrap(el);
  });
  const side = () => props.side ?? 'right';
  const animationClass = () => {
    const classes = {
      left: presence.exiting() ? 'animate-sheet-left-out' : 'animate-sheet-left-in',
      right: presence.exiting() ? 'animate-sheet-right-out' : 'animate-sheet-right-in',
      top: presence.exiting() ? 'animate-sheet-top-out' : 'animate-sheet-top-in',
      bottom: presence.exiting() ? 'animate-sheet-bottom-out' : 'animate-sheet-bottom-in',
    } as const;
    return classes[side() as keyof typeof classes] ?? classes.right;
  };

  onSettled(() => {
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key === 'Escape' && ctx?.open()) ctx.setOpen(false);
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  });

  return (
    <Show when={presence.visible()}>
      <Portal>
        <div
          class={cn(
            'fixed inset-0 z-50 bg-white/55 dark:bg-black/55 backdrop-blur-sm motion-reduce:animate-none',
            presence.exiting() ? 'animate-sheet-overlay-out' : 'animate-sheet-overlay-in',
            presence.exiting() ? 'pointer-events-none' : ''
          )}
          onClick={() => ctx?.setOpen(false)}
        />
        <div
          ref={(el) => setSheetEl(el)}
          role="dialog"
          aria-modal="true"
          data-reader-overlay="true"
          data-state={presence.exiting() ? 'closed' : 'open'}
          class={cn(
            sheetVariants({ side: side() }),
            'motion-reduce:animate-none',
            presence.exiting() ? 'pointer-events-none' : '',
            animationClass(),
            props.class
          )}
          {...rest}
        >
          {props.children}
          {props.showCloseButton !== false ? (
            <button
              type="button"
              aria-label={props.closeLabel ?? 'Close'}
              class="absolute right-4 top-4 rounded-sm opacity-70 ring-offset-background transition-opacity hover:opacity-100 focus:outline-hidden focus:ring-2 focus:ring-ring focus:ring-offset-2"
              onClick={() => ctx?.setOpen(false)}
            >
              <X class="h-4 w-4" />
              <span class="sr-only">{props.closeLabel ?? 'Close'}</span>
            </button>
          ) : null}
        </div>
      </Portal>
    </Show>
  );
}

export function SheetHeader(props: Record<string, any>) {
  const rest = omit(props, 'class', 'children');
  return <div class={cn('flex flex-col space-y-2 text-center sm:text-left', props.class)} {...rest}>{props.children}</div>;
}

export function SheetFooter(props: Record<string, any>) {
  const rest = omit(props, 'class', 'children');
  return <div class={cn('flex flex-col-reverse sm:flex-row sm:justify-end sm:space-x-2', props.class)} {...rest}>{props.children}</div>;
}

export function SheetTitle(props: Record<string, any>) {
  const rest = omit(props, 'class', 'children');
  return <h2 class={cn('text-lg font-semibold text-foreground', props.class)} {...rest}>{props.children}</h2>;
}

export function SheetDescription(props: Record<string, any>) {
  const rest = omit(props, 'class', 'children');
  return <p class={cn('text-sm text-muted-foreground', props.class)} {...rest}>{props.children}</p>;
}
