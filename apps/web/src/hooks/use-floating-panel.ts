import { createSignal, onSettled } from 'solid-js';
import { applyRef } from '@/lib/utils/apply-ref';
import {
  resolveFloatingAnchor,
  type FloatingAlign,
  type FloatingAnchor,
  type FloatingSide,
} from '@/lib/utils/floating-position';
import { useFloatingPosition } from '@/hooks/use-floating-position';
import { usePresence } from '@/hooks/use-presence';

export type FloatingTriggerState = {
  open: () => boolean;
  setOpen: (open: boolean) => void;
  rect: () => DOMRect | undefined;
  setRect: (rect: DOMRect | undefined) => void;
  triggerEl: () => HTMLElement | undefined;
  setTriggerEl: (el: HTMLElement | undefined) => void;
  captureTrigger: (event: any) => void;
};

export function getTriggerAnchorFromEvent(event: any): {
  element?: HTMLElement;
  rect?: DOMRect;
} {
  const currentTarget = event?.currentTarget as HTMLElement | undefined;
  const target =
    (currentTarget?.getBoundingClientRect?.().width
      ? currentTarget
      : event?.target?.closest?.('button, [role="button"], a')) ??
    event?.target ??
    currentTarget;
  return {
    element: target ?? undefined,
    rect: target?.getBoundingClientRect?.() ?? currentTarget?.getBoundingClientRect?.(),
  };
}

export function createFloatingTriggerState(props: Record<string, any>): FloatingTriggerState {
  const [internalOpen, setInternalOpen] = createSignal(!!props.defaultOpen);
  const [rect, setRect] = createSignal<DOMRect | undefined>();
  const [triggerEl, setTriggerEl] = createSignal<HTMLElement | undefined>();
  const open = () => (props.open !== undefined ? !!props.open : internalOpen());
  const setOpen = (next: boolean) => {
    if (props.open === undefined) setInternalOpen(next);
    props.onOpenChange?.(next);
  };
  const captureTrigger = (event: any) => {
    const anchor = getTriggerAnchorFromEvent(event);
    setTriggerEl(anchor.element);
    setRect(anchor.rect);
  };
  return { open, setOpen, rect, setRect, triggerEl, setTriggerEl, captureTrigger };
}

export function useFloatingDismiss(options: {
  open: () => boolean;
  content: () => HTMLElement | undefined;
  onDismiss: () => void;
}) {
  onSettled(() => {
    const onDocMouseDown = (e: MouseEvent) => {
      if (!options.open()) return;
      const content = options.content();
      if (content && e.target instanceof Node && content.contains(e.target)) return;
      options.onDismiss();
    };
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key === 'Escape' && options.open()) options.onDismiss();
    };
    document.addEventListener('mousedown', onDocMouseDown);
    document.addEventListener('keydown', onKeyDown);
    return () => {
      document.removeEventListener('mousedown', onDocMouseDown);
      document.removeEventListener('keydown', onKeyDown);
    };
  });
}

export type UseFloatingPanelOptions = {
  state: Pick<FloatingTriggerState, 'open' | 'setOpen' | 'rect' | 'triggerEl'> | null | undefined;
  anchorPoint?: () => FloatingAnchor | undefined;
  align?: () => FloatingAlign;
  side?: () => FloatingSide;
  sideOffset?: () => number;
  margin?: () => number;
  ref?: () => any;
  exitDuration?: number;
};

export function useFloatingPanel(options: UseFloatingPanelOptions) {
  const presence = usePresence(() => !!options.state?.open(), options.exitDuration ?? 140);
  const floating = useFloatingPosition({
    open: () => !!options.state?.open() || presence.visible(),
    anchor: () => resolveFloatingAnchor(options.state?.triggerEl(), options.state?.rect(), options.anchorPoint?.()),
    align: options.align,
    side: options.side,
    sideOffset: options.sideOffset,
    margin: options.margin,
  });

  useFloatingDismiss({
    open: () => !!options.state?.open(),
    content: () => floating.contentEl,
    onDismiss: () => options.state?.setOpen(false),
  });

  const setContentRef = (el: HTMLElement | undefined) => {
    floating.setContentEl(el);
    applyRef(options.ref?.(), el);
  };

  return {
    setContentRef,
    visible: presence.visible,
    exiting: presence.exiting,
    get contentEl() {
      return floating.contentEl;
    },
    get anchor() {
      return floating.anchor;
    },
    get panelSize() {
      return floating.panelSize;
    },
    get position() {
      return floating.position;
    },
    get style() {
      return floating.style;
    },
  };
}
