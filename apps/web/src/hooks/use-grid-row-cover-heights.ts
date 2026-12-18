import { createMemo, createSignal, createTrackedEffect, onSettled, type Accessor } from 'solid-js';
import { useGridColumnCount } from '@/hooks/common-hooks';

const DEFAULT_COVER_ASPECT_RATIO = 3 / 4;
const GRID_GAP_PX = 16;

function normalizeAspectRatio(value?: number): number {
  if (!Number.isFinite(value) || (value ?? 0) <= 0) {
    return DEFAULT_COVER_ASPECT_RATIO;
  }
  return value as number;
}

export function useGridRowCoverHeights(itemKeys: string[] | Accessor<string[]>) {
  const columnCount = useGridColumnCount();
  const [containerWidth, setContainerWidth] = createSignal(0);
  const [aspectRatios, setAspectRatios] = createSignal<Record<string, number>>({});
  const keys = createMemo(() => (typeof itemKeys === 'function' ? itemKeys() : itemKeys));

  let containerElement: HTMLDivElement | null = null;
  let observer: ResizeObserver | null = null;

  const updateWidth = () => {
    const element = containerElement;
    if (!element) return;

    const nextWidth = element.getBoundingClientRect().width;
    setContainerWidth((current) => (Math.abs(current - nextWidth) < 0.5 ? current : nextWidth));
  };

  const observeElement = () => {
    if (!containerElement) return;
    updateWidth();
    if (typeof ResizeObserver === 'undefined') return;
    observer?.disconnect();
    observer = new ResizeObserver(() => {
      updateWidth();
    });
    observer.observe(containerElement);
  };

  const containerRef = (element: HTMLDivElement | null | undefined) => {
    if (containerElement === (element ?? null)) return;
    observer?.disconnect();
    observer = null;
    containerElement = element ?? null;
    if (containerElement) observeElement();
  };

  onSettled(() => {
    if (containerElement && !observer) observeElement();
    return () => {
      observer?.disconnect();
      observer = null;
    };
  });

  createTrackedEffect(() => {
    const currentKeys = keys();
    setAspectRatios((current) => {
      const next: Record<string, number> = {};

      for (const key of currentKeys) {
        if (current[key] != null) {
          next[key] = current[key];
        }
      }

      const currentKeysList = Object.keys(current);
      const nextKeys = Object.keys(next);
      if (currentKeysList.length !== nextKeys.length) {
        return next;
      }

      for (const key of currentKeysList) {
        if (!(key in next)) {
          return next;
        }
      }

      return current;
    });
  });

  const reportCoverAspectRatio = (key: string, aspectRatio: number) => {
    const normalized = normalizeAspectRatio(aspectRatio);
    setAspectRatios((current) => {
      if (Math.abs((current[key] ?? DEFAULT_COVER_ASPECT_RATIO) - normalized) < 0.001) {
        return current;
      }
      return {
        ...current,
        [key]: normalized,
      };
    });
  };

  const coverHeights = createMemo(() => {
    const currentKeys = keys();
    const width = containerWidth();
    const columns = columnCount();
    const ratios = aspectRatios();

    if (currentKeys.length === 0 || width <= 0 || columns <= 0) {
      return {} as Record<string, number>;
    }

    const totalGapWidth = GRID_GAP_PX * Math.max(columns - 1, 0);
    const itemWidth = Math.max((width - totalGapWidth) / columns, 0);
    if (itemWidth <= 0) {
      return {} as Record<string, number>;
    }

    const nextHeights: Record<string, number> = {};

    for (let start = 0; start < currentKeys.length; start += columns) {
      const rowKeys = currentKeys.slice(start, start + columns);
      let rowMaxHeight = 0;

      for (const key of rowKeys) {
        const ratio = normalizeAspectRatio(ratios[key]);
        rowMaxHeight = Math.max(rowMaxHeight, itemWidth / ratio);
      }

      const normalizedHeight = Math.round(rowMaxHeight);
      for (const key of rowKeys) {
        nextHeights[key] = normalizedHeight;
      }
    }

    return nextHeights;
  });

  const coverHeightsProxy = new Proxy({} as Record<string, number>, {
    get(_target, prop) {
      if (typeof prop !== 'string') return undefined;
      return coverHeights()[prop];
    },
    has(_target, prop) {
      return typeof prop === 'string' && prop in coverHeights();
    },
    ownKeys() {
      return Reflect.ownKeys(coverHeights());
    },
    getOwnPropertyDescriptor(_target, prop) {
      if (typeof prop !== 'string') return undefined;
      const value = coverHeights()[prop];
      if (value === undefined) return undefined;
      return { configurable: true, enumerable: true, value, writable: false };
    },
  });

  return {
    get containerRef() {
      return containerRef;
    },
    get coverHeights() {
      return coverHeightsProxy;
    },
    reportCoverAspectRatio,
  };
}
