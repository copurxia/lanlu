import { createMemo, createSignal, createTrackedEffect, For, onSettled } from 'solid-js';
import { ArchiveCard } from '@/components/archive/ArchiveCard';
import { TankoubonCard } from '@/components/tankoubon/TankoubonCard';
import { useVirtualMasonryLayout } from '@/components/ui/hooks/useVirtualMasonryLayout';
import type { Archive } from '@/types/archive';
import type { Tankoubon } from '@/types/tankoubon';

const ITEM_GAP_PX = 16;
const OVERSCAN_PX = 640;
const DEFAULT_ASPECT_RATIO = 3 / 4;
const DEFAULT_TEXT_HEIGHT = 88;
const EMPTY_SELECTED_IDS = new Set<string>();
const ENABLE_MEDIA_MASONRY_VIRTUALIZATION =
  process.env.NEXT_PUBLIC_HOME_MASONRY_VIRTUALIZATION !== 'false';

type MediaMasonryGridProps = {
  items: Array<Archive | Tankoubon>;
  selectionMode?: boolean;
  selectedArchiveIds?: ReadonlySet<string>;
  selectedTankoubonIds?: ReadonlySet<string>;
  onRequestEnterSelection?: () => void;
  onToggleArchiveSelect?: (id: string, selected: boolean) => void;
  onToggleTankoubonSelect?: (id: string, selected: boolean) => void;
  onFavoriteChange?: () => void;
  scrollContainerRef?: { current: HTMLElement | null };
  priorityCount?: number;
  virtualized?: boolean;
};

function isTankoubonItem(item: Archive | Tankoubon): item is Tankoubon {
  return 'tankoubon_id' in item;
}

function getItemKey(item: Archive | Tankoubon): string {
  return isTankoubonItem(item)
    ? `tankoubon:${item.tankoubon_id}`
    : `archive:${item.arcid}`;
}

function getColumnCount(containerWidth: number): number {
  if (containerWidth < 640) return 2;
  if (containerWidth < 768) return 3;
  if (containerWidth < 1024) return 4;
  if (containerWidth < 1280) return 5;
  if (containerWidth < 1400) return 6;
  if (containerWidth < 1920) return 7;
  if (containerWidth < 2560) return 8;
  if (containerWidth < 3200) return 10;
  return 11;
}

function MediaTankoubonMasonryCard(props: {
  index: number;
  onFavoriteChange?: () => void;
  onRequestEnterSelection: () => void;
  onToggleTankoubonSelect: (id: string, selected: boolean) => void;
  priorityCount: number;
  selectable: boolean;
  selectionMode: boolean;
  selected: boolean;
  tankoubon: Tankoubon;
}) {
  return (
    <TankoubonCard
      tankoubon={props.tankoubon}
      priority={props.index < props.priorityCount}
      selectable={props.selectable}
      selectionMode={props.selectionMode}
      selected={props.selected}
      onRequestEnterSelection={props.onRequestEnterSelection}
      onFavoriteChange={props.onFavoriteChange}
      onToggleSelect={(nextSelected) => props.onToggleTankoubonSelect(props.tankoubon.tankoubon_id, nextSelected)}
    />
  );
}

function MediaArchiveMasonryCard(props: {
  archive: Archive;
  index: number;
  onFavoriteChange?: () => void;
  onRequestEnterSelection: () => void;
  onToggleArchiveSelect: (id: string, selected: boolean) => void;
  priorityCount: number;
  selectable: boolean;
  selectionMode: boolean;
  selected: boolean;
}) {
  return (
    <ArchiveCard
      archive={props.archive}
      index={props.index}
      priority={props.index < props.priorityCount}
      selectable={props.selectable}
      selectionMode={props.selectionMode}
      selected={props.selected}
      onRequestEnterSelection={props.onRequestEnterSelection}
      onFavoriteChange={props.onFavoriteChange}
      onToggleSelect={(nextSelected) => props.onToggleArchiveSelect(props.archive.arcid, nextSelected)}
    />
  );
}

export function MediaMasonryGrid(props: MediaMasonryGridProps) {
  let containerEl: HTMLDivElement | undefined;
  let resizeObserver: ResizeObserver | null = null;
  const observedElements = new Map<string, HTMLElement>();
  const [containerWidth, setContainerWidth] = createSignal(0);
  const [containerOffsetTop, setContainerOffsetTop] = createSignal(0);
  const [scrollTop, setScrollTop] = createSignal(0);
  const [viewportHeight, setViewportHeight] = createSignal(0);
  const [viewportWidth, setViewportWidth] = createSignal(0);
  const [measuredHeights, setMeasuredHeights] = createSignal<Record<string, number>>({});

  const selectionMode = () => props.selectionMode ?? false;
  const selectedArchiveIds = () => props.selectedArchiveIds ?? EMPTY_SELECTED_IDS;
  const selectedTankoubonIds = () => props.selectedTankoubonIds ?? EMPTY_SELECTED_IDS;
  const priorityCount = () => props.priorityCount ?? 4;
  const virtualized = () => props.virtualized ?? ENABLE_MEDIA_MASONRY_VIRTUALIZATION;
  const selectable = () => Boolean(props.onRequestEnterSelection);
  const handleRequestEnterSelection = () => props.onRequestEnterSelection?.();
  const handleToggleArchiveSelect = (id: string, selected: boolean) => props.onToggleArchiveSelect?.(id, selected);
  const handleToggleTankoubonSelect = (id: string, selected: boolean) => props.onToggleTankoubonSelect?.(id, selected);
  const handleFavoriteChange = () => props.onFavoriteChange?.();

  const refreshViewportMetrics = () => {
    const container = containerEl;
    if (!container) return;
    setContainerWidth(container.clientWidth);
    setViewportWidth(window.innerWidth || 0);

    const scrollRoot = props.scrollContainerRef?.current;
    if (scrollRoot) {
      const containerRect = container.getBoundingClientRect();
      const rootRect = scrollRoot.getBoundingClientRect();
      setContainerOffsetTop(containerRect.top - rootRect.top + scrollRoot.scrollTop);
      setScrollTop(scrollRoot.scrollTop);
      setViewportHeight(scrollRoot.clientHeight);
      return;
    }

    const windowScrollTop = window.scrollY || 0;
    setContainerOffsetTop(container.getBoundingClientRect().top + windowScrollTop);
    setScrollTop(windowScrollTop);
    setViewportHeight(window.innerHeight || 0);
  };

  createTrackedEffect(() => {
    const scrollRoot = props.scrollContainerRef?.current;
    refreshViewportMetrics();

    const handleScroll = () => {
      if (scrollRoot) {
        setScrollTop(scrollRoot.scrollTop);
      } else {
        setScrollTop(window.scrollY || 0);
      }
    };

    const attachTarget: EventTarget = scrollRoot || window;
    attachTarget.addEventListener('scroll', handleScroll, { passive: true });
    window.addEventListener('resize', refreshViewportMetrics);

    let observer: ResizeObserver | undefined;
    if (typeof ResizeObserver !== 'undefined' && containerEl) {
      observer = new ResizeObserver(refreshViewportMetrics);
      observer.observe(containerEl);
      if (scrollRoot) observer.observe(scrollRoot);
    }

    return () => {
      attachTarget.removeEventListener('scroll', handleScroll);
      window.removeEventListener('resize', refreshViewportMetrics);
      observer?.disconnect();
    };
  });

  onSettled(() => {
    if (typeof ResizeObserver === 'undefined') return;
    const observer = new ResizeObserver((entries) => {
      setMeasuredHeights((prev) => {
        let changed = false;
        const next = { ...prev };
        for (const entry of entries) {
          const key = (entry.target as HTMLElement).dataset.masonryKey || '';
          if (!key) continue;
          const height = Math.max(1, Math.round(entry.contentRect.height));
          if (next[key] && Math.abs(next[key] - height) < 1) continue;
          next[key] = height;
          changed = true;
        }
        return changed ? next : prev;
      });
    });
    resizeObserver = observer;
    observedElements.forEach((element) => observer.observe(element));
    return () => {
      observer.disconnect();
      resizeObserver = null;
    };
  });

  const bindMeasureRef = (itemKey: string) => {
    return (node: HTMLDivElement | null | undefined) => {
      const prev = observedElements.get(itemKey);
      if (prev && resizeObserver) {
        resizeObserver.unobserve(prev);
      }
      if (!node) {
        observedElements.delete(itemKey);
        return;
      }
      node.dataset.masonryKey = itemKey;
      observedElements.set(itemKey, node);
      if (resizeObserver) {
        resizeObserver.observe(node);
      }
    };
  };

  const getEstimatedHeight = (item: Archive | Tankoubon, index: number, itemWidth: number) => {
    const key = getItemKey(item);
    const measured = measuredHeights()[key];
    if (measured) return measured;
    return Math.round(itemWidth / Math.max(DEFAULT_ASPECT_RATIO, 0.05)) + DEFAULT_TEXT_HEIGHT;
  };

  const relativeScrollTop = () => Math.max(0, scrollTop() - containerOffsetTop());
  const effectiveViewportWidth = () => (viewportWidth() > 0 ? viewportWidth() : containerWidth());
  const masonry = useVirtualMasonryLayout<Archive | Tankoubon>({
    items: () => props.items,
    containerWidth: () => containerWidth(),
    scrollTop: () => relativeScrollTop(),
    viewportHeight: () => viewportHeight(),
    gap: ITEM_GAP_PX,
    overscan: OVERSCAN_PX,
    getColumns: () => getColumnCount(effectiveViewportWidth()),
    getItemKey: (item) => getItemKey(item),
    getItemHeight: (item, index, itemWidth) => getEstimatedHeight(item, index, itemWidth),
  });

  const renderedItems = createMemo(() => {
    const source = virtualized() ? masonry.visibleItems : masonry.layoutItems;
    return [...source];
  });

  return (
    <div ref={(el) => { containerEl = el; }}>
      <div class="relative" style={{ height: `${masonry.totalHeight}px` }}>
        <For each={renderedItems()} keyed={(layoutItem) => layoutItem.key}>
          {(layoutItem) => {
            const itemKey = layoutItem().key;
            const initialItem = layoutItem().item;
            const style = () => ({
              top: `${layoutItem().top}px`,
              left: `${layoutItem().left}px`,
              width: `${layoutItem().width}px`,
            });
            if (isTankoubonItem(initialItem)) {
              return (
                <div ref={(el) => bindMeasureRef(itemKey)(el)} class="absolute" style={style()}>
                  <MediaTankoubonMasonryCard
                    index={layoutItem().index}
                    onRequestEnterSelection={handleRequestEnterSelection}
                    onFavoriteChange={handleFavoriteChange}
                    onToggleTankoubonSelect={handleToggleTankoubonSelect}
                    priorityCount={priorityCount()}
                    selectable={selectable()}
                    selectionMode={selectionMode()}
                    selected={selectedTankoubonIds().has((layoutItem().item as Tankoubon).tankoubon_id)}
                    tankoubon={layoutItem().item as Tankoubon}
                  />
                </div>
              );
            }

            return (
              <div ref={(el) => bindMeasureRef(itemKey)(el)} class="absolute" style={style()}>
                <MediaArchiveMasonryCard
                  archive={layoutItem().item as Archive}
                  index={layoutItem().index}
                  onRequestEnterSelection={handleRequestEnterSelection}
                  onFavoriteChange={handleFavoriteChange}
                  onToggleArchiveSelect={handleToggleArchiveSelect}
                  priorityCount={priorityCount()}
                  selectable={selectable()}
                  selectionMode={selectionMode()}
                  selected={selectedArchiveIds().has((layoutItem().item as Archive).arcid)}
                />
              </div>
            );
          }}
        </For>
      </div>
    </div>
  );
}
