import { createSignal, createTrackedEffect, onSettled, untrack } from 'solid-js';
import type { PageInfo } from '@/lib/services/archive-service';

const INITIAL_SIDEBAR_PAGE_COUNT = 20;
const SIDEBAR_LOAD_MORE_STEP = 10;
const SIDEBAR_AUTO_EXPAND_AHEAD = 10;

type MaybeAccessor<T> = T | (() => T);

function readValue<T>(value: MaybeAccessor<T>): T {
  return typeof value === 'function' ? (value as () => T)() : value;
}

export function useReaderSidebar({
  pages,
  currentPage,
  resetKey,
  loading,
  onSelectPage,
  resetTransform,
}: {
  pages: MaybeAccessor<PageInfo[]>;
  currentPage: MaybeAccessor<number>;
  resetKey?: MaybeAccessor<string | null>;
  loading: MaybeAccessor<boolean>;
  onSelectPage: (pageIndex: number) => void;
  resetTransform: () => void;
}) {
  const [sidebarOpen, setSidebarOpen] = createSignal(false);
  const [sidebarDisplayPages, setSidebarDisplayPages] = createSignal<PageInfo[]>([]);
  const [sidebarLoadedCount, setSidebarLoadedCount] = createSignal(INITIAL_SIDEBAR_PAGE_COUNT);
  const [sidebarLoading, setSidebarLoading] = createSignal(false);
  const [isEpub, setIsEpub] = createSignal(false);
  const sidebarScrollRef: { current: HTMLDivElement | null } = { current: null };
  const previousResetKeyRef = { current: untrack(() => (resetKey !== undefined ? readValue(resetKey) : undefined as string | null | undefined)) };

  onSettled(() => {
    if (typeof window !== 'undefined') {
      const savedSidebarState = localStorage.getItem('reader_sidebar_open');
      if (savedSidebarState !== null) {
        setSidebarOpen(savedSidebarState === 'true');
      }
    }
  });

  createTrackedEffect(() => {
    const pageList = readValue(pages);
    setIsEpub(pageList.length > 0 && pageList[0]?.type === 'html');
  });

  createTrackedEffect(() => {
    if (typeof window !== 'undefined') {
      localStorage.setItem('reader_sidebar_open', sidebarOpen().toString());
    }
  });

  createTrackedEffect(() => {
    const currentResetKey = resetKey !== undefined ? readValue(resetKey) : undefined;
    const isLoading = readValue(loading);
    const pageList = readValue(pages);
    const displayPages = sidebarDisplayPages();
    const loadedCount = sidebarLoadedCount();

    if (previousResetKeyRef.current !== currentResetKey) {
      previousResetKeyRef.current = currentResetKey;
      setSidebarDisplayPages(() => []);
      setSidebarLoadedCount(INITIAL_SIDEBAR_PAGE_COUNT);
      setSidebarLoading(false);
      return;
    }

    if (isLoading) return;

    if (pageList.length > 0 && displayPages.length === 0) {
      const initialCount = Math.min(pageList.length, loadedCount);
      setSidebarDisplayPages(() => pageList.slice(0, initialCount));
      setSidebarLoading(false);
      return;
    }

    if (loadedCount > pageList.length) {
      setSidebarLoadedCount(pageList.length);
    }
    if (displayPages.length > pageList.length) {
      setSidebarDisplayPages((prev) => prev.slice(0, pageList.length));
    }
  });

  createTrackedEffect(() => {
    const isOpen = sidebarOpen();
    const isLoading = readValue(loading);
    const isSidebarLoading = sidebarLoading();
    const page = readValue(currentPage);
    const pageList = readValue(pages);
    const loadedCount = sidebarLoadedCount();
    if (!isOpen || isLoading || isSidebarLoading) return;
    if (page < loadedCount || loadedCount >= pageList.length) return;

    const targetCount = Math.min(pageList.length, page + SIDEBAR_AUTO_EXPAND_AHEAD);
    if (targetCount <= loadedCount) return;

    setSidebarDisplayPages(() => pageList.slice(0, targetCount));
    setSidebarLoadedCount(targetCount);
  });

  const handleSidebarPageSelect = (pageIndex: number) => {
    onSelectPage(pageIndex);
    resetTransform();

    if (typeof window !== 'undefined' && window.innerWidth < 768) {
      setSidebarOpen(false);
    }
  };

  const handleLoadMoreSidebarPages = () => {
    const pageList = readValue(pages);
    const loadedCount = sidebarLoadedCount();
    const scrollElement = sidebarScrollRef.current;
    const scrollTop = scrollElement?.scrollTop || 0;

    if (loadedCount >= pageList.length) return;

    setSidebarLoading(true);
    const newCount = Math.min(pageList.length, loadedCount + SIDEBAR_LOAD_MORE_STEP);
    setSidebarDisplayPages(() => pageList.slice(0, newCount));

    setSidebarLoadedCount(newCount);
    setSidebarLoading(false);

    requestAnimationFrame(() => {
      if (scrollElement) {
        scrollElement.scrollTop = scrollTop;
      }
    });
  };

  return {
    get sidebarOpen() {
      return sidebarOpen();
    },
    setSidebarOpen,
    sidebarScrollRef,
    get sidebarDisplayPages() {
      return sidebarDisplayPages();
    },
    get sidebarLoadedCount() {
      return sidebarLoadedCount();
    },
    get sidebarLoading() {
      return sidebarLoading();
    },
    get isEpub() {
      return isEpub();
    },
    handleSidebarPageSelect,
    handleLoadMoreSidebarPages,
  };
}
