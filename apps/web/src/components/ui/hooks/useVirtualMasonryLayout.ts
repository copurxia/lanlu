import { createMemo, type Accessor } from 'solid-js';

export type VirtualMasonryLayoutItem<T> = {
  item: T;
  index: number;
  key: string;
  top: number;
  left: number;
  width: number;
  height: number;
};

type MaybeAccessor<T> = T | Accessor<T>;

function readValue<T>(value: MaybeAccessor<T>): T {
  return typeof value === 'function' ? (value as Accessor<T>)() : value;
}

type BuildVirtualMasonryLayoutInput<T> = {
  items: T[];
  containerWidth: number;
  gap: number;
  getColumns: (containerWidth: number) => number;
  getItemKey: (item: T, index: number) => string;
  getItemHeight: (item: T, index: number, itemWidth: number) => number;
};

type BuildVirtualMasonryLayoutOutput<T> = {
  layoutItems: VirtualMasonryLayoutItem<T>[];
  totalHeight: number;
  columns: number;
  itemWidth: number;
};

type BuildVisibleItemsInput<T> = {
  layoutItems: VirtualMasonryLayoutItem<T>[];
  scrollTop: number;
  viewportHeight: number;
  overscan: number;
};

export function buildVirtualMasonryLayout<T>(
  input: BuildVirtualMasonryLayoutInput<T>,
): BuildVirtualMasonryLayoutOutput<T> {
  const { items, containerWidth, gap, getColumns, getItemKey, getItemHeight } = input;
  const columns = Math.max(1, getColumns(containerWidth));
  const totalGaps = gap * Math.max(0, columns - 1);
  const itemWidth = Math.max(0, Math.floor((containerWidth - totalGaps) / columns));
  if (!items.length || itemWidth <= 0) {
    return { layoutItems: [], totalHeight: 0, columns, itemWidth };
  }

  const columnHeights = Array.from({ length: columns }, () => 0);
  const layoutItems: VirtualMasonryLayoutItem<T>[] = [];

  for (let index = 0; index < items.length; index += 1) {
    const item = items[index];
    let column = 0;
    for (let i = 1; i < columnHeights.length; i += 1) {
      if (columnHeights[i] < columnHeights[column]) column = i;
    }

    const height = Math.max(1, Math.round(getItemHeight(item, index, itemWidth)));
    const top = columnHeights[column];
    const left = column * (itemWidth + gap);
    const key = getItemKey(item, index);
    layoutItems.push({ item, index, key, top, left, width: itemWidth, height });
    columnHeights[column] += height + gap;
  }

  const totalHeight = Math.max(0, ...columnHeights) - gap;
  return { layoutItems, totalHeight, columns, itemWidth };
}

export function buildVisibleMasonryItems<T>(
  input: BuildVisibleItemsInput<T>,
): VirtualMasonryLayoutItem<T>[] {
  const { layoutItems, scrollTop, viewportHeight, overscan } = input;
  if (!layoutItems.length) return [];
  if (viewportHeight <= 0) return layoutItems;

  const minTop = Math.max(0, scrollTop - overscan);
  const maxBottom = scrollTop + viewportHeight + overscan;
  return layoutItems.filter(
    (item) => item.top + item.height >= minTop && item.top <= maxBottom,
  );
}

type UseVirtualMasonryLayoutInput<T> = {
  items: MaybeAccessor<T[]>;
  containerWidth: MaybeAccessor<number>;
  scrollTop: MaybeAccessor<number>;
  viewportHeight: MaybeAccessor<number>;
  gap?: MaybeAccessor<number>;
  overscan?: MaybeAccessor<number>;
  getColumns: (containerWidth: number) => number;
  getItemKey: (item: T, index: number) => string;
  getItemHeight: (item: T, index: number, itemWidth: number) => number;
};

type UseVirtualMasonryLayoutOutput<T> = BuildVirtualMasonryLayoutOutput<T> & {
  visibleItems: VirtualMasonryLayoutItem<T>[];
};

/**
 * Wraps a reactive array source in a stable proxy so that indexing/iteration
 * remains reactive even if the returned reference is captured early.
 */
function createReactiveArray<T>(source: () => T[]): T[] {
  const target: T[] = [];
  return new Proxy(target, {
    get(_target, prop) {
      const current = source();
      const value = Reflect.get(current as any, prop, current);
      return typeof value === 'function' ? value.bind(current) : value;
    },
  });
}

export function useVirtualMasonryLayout<T>(
  input: UseVirtualMasonryLayoutInput<T>,
): UseVirtualMasonryLayoutOutput<T> {
  const layout = createMemo(() =>
    buildVirtualMasonryLayout({
      items: readValue(input.items),
      containerWidth: readValue(input.containerWidth),
      gap: input.gap === undefined ? 8 : readValue(input.gap),
      getColumns: input.getColumns,
      getItemKey: input.getItemKey,
      getItemHeight: input.getItemHeight,
    }),
  );

  const visibleItems = createMemo(() =>
    buildVisibleMasonryItems({
      layoutItems: layout().layoutItems,
      scrollTop: readValue(input.scrollTop),
      viewportHeight: readValue(input.viewportHeight),
      overscan: input.overscan === undefined ? 480 : readValue(input.overscan),
    }),
  );

  const layoutItemsProxy = createReactiveArray(() => layout().layoutItems);
  const visibleItemsProxy = createReactiveArray(() => visibleItems());

  return {
    get layoutItems() {
      return layoutItemsProxy;
    },
    get totalHeight() {
      return layout().totalHeight;
    },
    get columns() {
      return layout().columns;
    },
    get itemWidth() {
      return layout().itemWidth;
    },
    get visibleItems() {
      return visibleItemsProxy;
    },
  };
}
