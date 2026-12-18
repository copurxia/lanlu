import { createContext, createSignal, createTrackedEffect, createUniqueId, onSettled, Show, useContext } from 'solid-js';
import { Portal } from '@solidjs/web';
import { cn } from '@/lib/utils/utils';
import { usePresence } from '@/hooks/use-presence';
import { activateFocusTrap } from '@/lib/utils/focus-trap';

interface DialogProps {
  open?: boolean;
  onOpenChange?: (open: boolean) => void;
  children?: any;
}

type DialogSize = 'sm' | 'md' | 'lg' | 'xl' | 'fluid';

type DialogContextValue = {
  open: () => boolean;
  onOpenChange?: (open: boolean) => void;
  titleId: string;
  descriptionId: string;
};

const DialogContext = createContext<DialogContextValue | null>(null);

export function useDialogContext() {
  const ctx = useContext(DialogContext);
  if (!ctx) throw new Error('Dialog components must be used within <Dialog />');
  return ctx;
}

export function Dialog(props: DialogProps) {
  const titleId = createUniqueId();
  const descriptionId = createUniqueId();
  const contextValue: DialogContextValue = {
    open: () => !!props.open,
    get onOpenChange() {
      return props.onOpenChange;
    },
    titleId,
    descriptionId,
  };
  return (
    <DialogContext value={contextValue}>
      {props.children}
    </DialogContext>
  );
}

export function DialogHeader(props: { class?: string; children?: any }) {
  return (
    <div class={cn('flex flex-col gap-1.5 text-center sm:text-left px-4 sm:px-6 pt-4 sm:pt-6 pb-4', props.class)}>
      {props.children}
    </div>
  );
}

export function DialogTitle(props: { class?: string; children?: any }) {
  const { titleId } = useDialogContext();
  return (
    <h2 id={titleId} class={cn('text-lg font-semibold leading-none tracking-tight', props.class)}>
      {props.children}
    </h2>
  );
}

export function DialogDescription(props: { class?: string; children?: any }) {
  const { descriptionId } = useDialogContext();
  return (
    <p id={descriptionId} class={cn('text-sm text-muted-foreground', props.class)}>
      {props.children}
    </p>
  );
}

export function DialogContent(props: {
  class?: string;
  children?: any;
  size?: DialogSize;
  overlayClassName?: string;
  showOverlay?: boolean;
  style?: any;
}) {
  const ctx = useDialogContext();
  const presence = usePresence(() => ctx.open(), 160);
  const [isMobile, setIsMobile] = createSignal(false);
  const [dialogEl, setDialogEl] = createSignal<HTMLDivElement | null>(null);

  createTrackedEffect(() => {
    const open = ctx.open();
    const el = dialogEl();
    if (!open || !el) return;
    return activateFocusTrap(el);
  });

  onSettled(() => {
    const mql = window.matchMedia('(max-width: 639px)');
    const onChange = (e: MediaQueryListEvent) => setIsMobile(e.matches);
    setIsMobile(mql.matches);
    mql.addEventListener('change', onChange);
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key === 'Escape' && ctx.open()) ctx.onOpenChange?.(false);
    };
    window.addEventListener('keydown', onKeyDown);
    return () => {
      mql.removeEventListener('change', onChange);
      window.removeEventListener('keydown', onKeyDown);
    };
  });

  const sizeClasses: Record<DialogSize, string> = {
    sm: 'max-w-modal-sm',
    md: 'max-w-modal-md',
    lg: 'max-w-modal-lg',
    xl: 'max-w-modal-xl',
    fluid: 'w-[92vw] max-w-modal-xl',
  };
  const size = () => props.size ?? 'md';

  return (
    <Show when={presence.visible()}>
      <Portal>
        <div
          class={cn(
            'fixed inset-0 z-modal-overlay flex',
            presence.exiting() ? 'pointer-events-none' : '',
            isMobile() ? 'items-end justify-center' : 'items-center justify-center p-4'
          )}
          onWheel={(e) => e.stopPropagation()}
        >
          {props.showOverlay !== false ? (
            <div
              class={cn(
                'fixed inset-0 bg-white/55 dark:bg-black/55 backdrop-blur-sm motion-reduce:animate-none',
                presence.exiting() ? 'animate-overlay-out' : 'animate-overlay-in',
                props.overlayClassName
              )}
              onClick={() => ctx.onOpenChange?.(false)}
              onWheel={(e) => e.stopPropagation()}
            />
          ) : null}
          <div
            ref={(el) => setDialogEl(el)}
            role="dialog"
            aria-modal="true"
            aria-labelledby={ctx.titleId}
            aria-describedby={ctx.descriptionId}
            data-state={presence.exiting() ? 'closed' : 'open'}
            style={props.style}
            class={cn(
              'relative z-modal-content w-full border border-white/22 dark:border-white/12 bg-white/85 dark:bg-slate-950/85 backdrop-blur-xl shadow-[0_18px_45px_rgba(15,23,42,0.18)] overflow-hidden flex flex-col will-change-transform motion-reduce:animate-none',
              isMobile()
                ? cn(
                    'max-h-[85vh] rounded-t-xl rounded-b-none border-x-0',
                    presence.exiting() ? 'animate-dialog-mobile-out' : 'animate-dialog-mobile-in'
                  )
                : cn(
                    'max-h-[90vh] rounded-lg',
                    sizeClasses[size()],
                    presence.exiting() ? 'animate-dialog-out' : 'animate-dialog-in'
                  ),
              props.class
            )}
            onClick={(e) => e.stopPropagation()}
            onWheel={(e) => e.stopPropagation()}
          >
            {isMobile() && <div class="mx-auto mt-2 h-1.5 w-12 rounded-full bg-muted" />}
            {props.children}
          </div>
        </div>
      </Portal>
    </Show>
  );
}

export function DialogBody(props: { class?: string; children?: any }) {
  return (
    <div class={cn('flex-1 min-h-0 overflow-y-auto px-4 sm:px-6 py-5', props.class)}>
      {props.children}
    </div>
  );
}

export function DialogFooter(props: { class?: string; children?: any }) {
  return (
    <div
      class={cn(
        'mt-auto flex flex-col-reverse gap-2 sm:flex-row sm:justify-end px-4 sm:px-6 pt-4 pb-6 border-t',
        props.class
      )}
    >
      {props.children}
    </div>
  );
}

export function DialogTrigger(props: { class?: string; children?: any; asChild?: boolean; onClick?: (e: any) => void }) {
  const ctx = useDialogContext();
  const handleClick = (e: any) => {
    props.onClick?.(e);
    if (!e?.defaultPrevented) ctx.onOpenChange?.(true);
  };
  if (props.asChild) {
    return (
      <span style={{ display: 'contents' }} onClick={handleClick}>
        {props.children}
      </span>
    );
  }
  return (
    <button type="button" class={cn(props.class)} onClick={handleClick}>
      {props.children}
    </button>
  );
}
