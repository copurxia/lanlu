import { createMemo, createSignal, createTrackedEffect } from 'solid-js';
import {
  computeFloatingPosition,
  floatingPositionStyle,
  getViewportSize,
  type FloatingAlign,
  type FloatingAnchor,
  type FloatingPosition,
  type FloatingSide,
  type FloatingSize,
  type FloatingViewport,
} from '@/lib/utils/floating-position';

export type UseFloatingPositionOptions = {
  open: () => boolean;
  anchor: () => FloatingAnchor | undefined;
  align?: () => FloatingAlign;
  side?: () => FloatingSide;
  sideOffset?: () => number;
  margin?: () => number;
};

export function useFloatingPosition(options: UseFloatingPositionOptions) {
  const [contentEl, setContentEl] = createSignal<HTMLElement | undefined>();
  const [panelSize, setPanelSize] = createSignal<FloatingSize>({ width: 0, height: 0 });
  const [viewport, setViewport] = createSignal<FloatingViewport>(() => getViewportSize());
  const [revision, setRevision] = createSignal(0);
  const bump = () => setRevision((value) => value + 1);

  const isOpen = () => !!options.open();

  // Reset measurements when closed so re-opening never starts from stale constraints.
  createTrackedEffect(() => {
    if (isOpen()) return;
    setPanelSize((prev) => (prev.width === 0 && prev.height === 0 ? prev : { width: 0, height: 0 }));
  });

  createTrackedEffect(() => {
    if (!isOpen()) return;
    const el = contentEl();
    if (!el) return;

    let baseMaxHeight: number | null = null;

    const measure = () => {
      const rect = el.getBoundingClientRect();
      if (baseMaxHeight === null) {
        const computed = window.getComputedStyle(el);
        const parsed = parseFloat(computed.maxHeight);
        baseMaxHeight = Number.isFinite(parsed) ? parsed : Number.POSITIVE_INFINITY;
      }
      const naturalHeight = Math.max(rect.height, Math.min(el.scrollHeight || 0, baseMaxHeight));
      const next = { width: rect.width, height: naturalHeight };
      setPanelSize((prev) =>
        Math.abs(prev.width - next.width) < 0.5 && Math.abs(prev.height - next.height) < 0.5 ? prev : next
      );
    };

    measure();

    let resizeObserver: ResizeObserver | undefined;
    if (typeof ResizeObserver !== 'undefined') {
      resizeObserver = new ResizeObserver(measure);
      resizeObserver.observe(el);
    }
    let mutationObserver: MutationObserver | undefined;
    if (typeof MutationObserver !== 'undefined') {
      mutationObserver = new MutationObserver(measure);
      mutationObserver.observe(el, { childList: true, subtree: true, characterData: true });
    }

    const onViewportChange = () => {
      setViewport(getViewportSize());
      bump();
    };
    window.addEventListener('resize', onViewportChange);
    window.addEventListener('scroll', bump, true);

    return () => {
      resizeObserver?.disconnect();
      mutationObserver?.disconnect();
      window.removeEventListener('resize', onViewportChange);
      window.removeEventListener('scroll', bump, true);
    };
  });

  const currentAnchor = createMemo(() => {
    if (!isOpen()) return undefined;
    revision();
    viewport();
    return options.anchor();
  });

  const position = createMemo<FloatingPosition | undefined>(() => {
    const anchor = currentAnchor();
    if (!anchor) return undefined;
    return computeFloatingPosition({
      anchor,
      panel: panelSize(),
      viewport: viewport(),
      align: options.align?.() ?? 'start',
      side: options.side?.() ?? 'bottom',
      sideOffset: options.sideOffset?.() ?? 4,
      margin: options.margin?.() ?? 8,
    });
  });

  return {
    setContentEl,
    get contentEl() {
      return contentEl();
    },
    get anchor() {
      return currentAnchor();
    },
    get panelSize() {
      return panelSize();
    },
    get position() {
      return position();
    },
    get style() {
      return floatingPositionStyle(position());
    },
  };
}
