import { createMemo, createSignal, createTrackedEffect, For, onSettled, Show } from 'solid-js';
import { Book, ChevronDown, ChevronRight, FileText, Film, Folder, ImageIcon, List, Music, Pencil } from '@lucide/solid';
import { Button } from '@/components/ui/button';
import { Sheet, SheetContent } from '@/components/ui/sheet';
import { Spinner } from '@/components/ui/spinner';
import { MemoizedImage } from '@/components/reader/components/MemoizedMedia';
import { ReaderSidebarThumb } from '@/components/reader/components/ReaderSidebarThumb';
import { useLocalStorage } from '@/hooks/common-hooks';
import { usePresence } from '@/hooks/use-presence';
import { ArchiveService, type PageInfo } from '@/lib/services/archive-service';
import { getPageReleaseAt } from '@/lib/utils/tv-media';
import { formatDate } from '@/lib/utils/utils';

const SIDEBAR_HORIZONTAL_PADDING_PX = 24;
const SIDEBAR_GRID_GAP_PX = 8;
const SIDEBAR_GRID_OVERSCAN_PX = 480;
const SIDEBAR_THUMB_DEFAULT_ASPECT_RATIO = 3 / 4;
const SIDEBAR_THUMB_CAPTION_HEIGHT_PX = 34;
const SIDEBAR_THUMB_IMAGE_CLASS = 'block h-auto w-full transition-opacity duration-200';
const SIDEBAR_CONTENT_PADDING_CLASS = 'px-3 pb-2 pt-2';
const FILE_TREE_ROW_LEFT_PADDING_PX = 6;
const FILE_TREE_DEPTH_INDENT_PX = 14;

type ThumbnailLayoutItem = {
  page: PageInfo;
  index: number;
  top: number;
  left: number;
  mediaHeight: number;
  cardHeight: number;
};

type FileTreeFileNode = {
  kind: 'file';
  id: string;
  name: string;
  pageIndex: number;
  pageType: PageInfo['type'];
};

type FileTreeFolderNode = {
  kind: 'folder';
  id: string;
  name: string;
  firstPageIndex: number;
  children: FileTreeNode[];
};

type FileTreeNode = FileTreeFolderNode | FileTreeFileNode;

type MutableFileTreeFolderNode = {
  id: string;
  name: string;
  firstPageIndex: number;
  folders: Map<string, MutableFileTreeFolderNode>;
  files: FileTreeFileNode[];
};

type SidebarTab = 'thumbnails' | 'list' | 'tree';

function isSidebarTab(value: unknown): value is SidebarTab {
  return value === 'thumbnails' || value === 'list' || value === 'tree';
}

function getPageArchiveId(page: PageInfo): string {
  const archiveId = (page as { archiveId?: string }).archiveId;
  return typeof archiveId === 'string' ? archiveId : '';
}

function getPagePathSegments(path: string): string[] {
  return String(path || '')
    .split('/')
    .map((segment) => segment.trim())
    .filter(Boolean);
}

function getPageDisplayTitle(page: PageInfo, pageIndex: number, t: (key: string) => string): string {
  const customTitle = ArchiveService.getPageDisplayTitle(page);
  if (customTitle) return customTitle;
  return t('reader.pageAlt').replace('{page}', String(pageIndex + 1));
}

function getPageDisplayDescription(page: PageInfo): string {
  const releaseAt = getPageReleaseAt(page);
  const description = ArchiveService.getPageDisplayMetadata(page)?.description?.trim() || '';
  if (!releaseAt) return description;
  const formattedReleaseAt = formatDate(releaseAt);
  return description ? `${formattedReleaseAt} · ${description}` : formattedReleaseAt;
}

export function ReaderSidebar(props: {
  open: boolean;
  allPages: PageInfo[];
  sidebarScrollRef: { current: HTMLDivElement | null };
  sidebarLoading: boolean;
  isEpub: boolean;
  sidebarDisplayPages: PageInfo[];
  currentPage: number;
  pagesLength: number;
  canLoadMore: boolean;
  onSelectPage: (pageIndex: number) => void;
  onLoadMore: () => void;
  onOpenChange: (nextOpen: boolean) => void;
  onEditPage?: (pageIndex: number) => void;
  t: (key: string) => string;
}) {
  const [sidebarScrollTop, setSidebarScrollTop] = createSignal(0);
  const [sidebarViewportHeight, setSidebarViewportHeight] = createSignal(0);
  const [sidebarContentWidth, setSidebarContentWidth] = createSignal(0);
  const [isMobileViewport, setIsMobileViewport] = createSignal(false);
  const [storedActiveTab, setStoredActiveTab] = useLocalStorage<SidebarTab>('reader-sidebar-tab', 'thumbnails');
  const presence = usePresence(() => props.open, 200);
  const [expandedFolderIds, setExpandedFolderIds] = createSignal<Set<string>>(new Set());
  const [thumbAspectRatios, setThumbAspectRatios] = createSignal<Record<string, number>>({});
  const fileTreeScrollRef: { current: HTMLDivElement | null } = { current: null };
  const wasOpenRef = { current: false };
  const previousCurrentPageRef = { current: props.currentPage };
  const previousActiveTabRef: { current: SidebarTab | null } = { current: null };
  const pendingAutoScrollPageRef: { current: number | null } = { current: null };
  const programmaticSidebarScrollRef = { current: false };
  const activeTab = (): SidebarTab => (isSidebarTab(storedActiveTab()) ? storedActiveTab() : 'thumbnails');

  const setActiveTab = (nextTab: SidebarTab) => {
    setStoredActiveTab(nextTab);
  };

  createTrackedEffect(() => {
    const stored = storedActiveTab();
    const tab = activeTab();
    if (stored !== tab) {
      setStoredActiveTab(tab);
    }
  });

  const getThumbLayoutKey = (page: PageInfo, index: number) => {
    const pageKey = ArchiveService.getPagePrimaryKey(page);
    if (pageKey) return pageKey;
    return `page-${index}`;
  };

  const handleThumbImageLoad = (page: PageInfo, index: number, image: HTMLImageElement) => {
    const naturalWidth = image.naturalWidth || image.width;
    const naturalHeight = image.naturalHeight || image.height;
    if (!naturalWidth || !naturalHeight) return;

    const nextRatio = naturalWidth / naturalHeight;
    if (!Number.isFinite(nextRatio) || nextRatio <= 0) return;

    const key = getThumbLayoutKey(page, index);
    setThumbAspectRatios((prev) => {
      const prevRatio = prev[key];
      if (prevRatio && Math.abs(prevRatio - nextRatio) < 0.01) {
        return prev;
      }
      return {
        ...prev,
        [key]: nextRatio,
      };
    });
  };

  onSettled(() => {
    if (typeof window === 'undefined') return;

    const mediaQuery = window.matchMedia('(max-width: 767px)');
    const updateViewport = () => setIsMobileViewport(mediaQuery.matches);
    updateViewport();

    if (typeof mediaQuery.addEventListener === 'function') {
      mediaQuery.addEventListener('change', updateViewport);
      return () => mediaQuery.removeEventListener('change', updateViewport);
    }

    mediaQuery.addListener(updateViewport);
    return () => mediaQuery.removeListener(updateViewport);
  });

  const updateSidebarViewport = () => {
    const sidebarElement = props.sidebarScrollRef.current;
    if (!sidebarElement) return;

    setSidebarViewportHeight(sidebarElement.clientHeight);
    setSidebarContentWidth(Math.max(0, sidebarElement.clientWidth - SIDEBAR_HORIZONTAL_PADDING_PX));
  };

  createTrackedEffect(() => {
    const open = props.open;
    const epub = props.isEpub;
    const tab = activeTab();
    if (!open || epub || tab !== 'thumbnails') return;

    const sidebarElement = props.sidebarScrollRef.current;
    if (!sidebarElement) return;

    updateSidebarViewport();
    setSidebarScrollTop(sidebarElement.scrollTop);

    if (typeof ResizeObserver === 'undefined') {
      window.addEventListener('resize', updateSidebarViewport);
      return () => {
        window.removeEventListener('resize', updateSidebarViewport);
      };
    }

    const observer = new ResizeObserver(updateSidebarViewport);
    observer.observe(sidebarElement);
    window.addEventListener('resize', updateSidebarViewport);
    return () => {
      observer.disconnect();
      window.removeEventListener('resize', updateSidebarViewport);
    };
  });

  const sidebarColumns = createMemo(() => {
    const width = sidebarContentWidth();
    if (width < 400) return 2;
    if (width < 600) return 3;
    if (width < 900) return 4;
    if (width < 1200) return 5;
    if (width < 1600) return 6;
    return 7;
  });

  const thumbWidth = createMemo(() => {
    const columns = sidebarColumns();
    if (columns <= 0) return 0;
    const totalGaps = SIDEBAR_GRID_GAP_PX * (columns - 1);
    const width = Math.floor((sidebarContentWidth() - totalGaps) / columns);
    return Math.max(0, width);
  });

  const thumbGridLayout = createMemo(() => {
    const columns = sidebarColumns();
    const width = thumbWidth();
    if (columns <= 0 || width <= 0) {
      return { items: [] as ThumbnailLayoutItem[], totalHeight: 0 };
    }

    const columnHeights = Array.from({ length: columns }, () => 0);
    const items: ThumbnailLayoutItem[] = [];
    const ratios = thumbAspectRatios();

    props.sidebarDisplayPages.forEach((page, index) => {
      const key = getThumbLayoutKey(page, index);
      const aspectRatio = ratios[key] || SIDEBAR_THUMB_DEFAULT_ASPECT_RATIO;
      const mediaHeight = Math.max(64, Math.round(width / Math.max(aspectRatio, 0.05)));
      const cardHeight = mediaHeight + SIDEBAR_THUMB_CAPTION_HEIGHT_PX;

      let column = 0;
      for (let i = 1; i < columnHeights.length; i += 1) {
        if (columnHeights[i] < columnHeights[column]) {
          column = i;
        }
      }

      const top = columnHeights[column];
      const left = column * (width + SIDEBAR_GRID_GAP_PX);
      columnHeights[column] += cardHeight + SIDEBAR_GRID_GAP_PX;

      items.push({
        page,
        index,
        top,
        left,
        mediaHeight,
        cardHeight,
      });
    });

    const totalHeight = Math.max(0, ...columnHeights) - (items.length > 0 ? SIDEBAR_GRID_GAP_PX : 0);
    return { items, totalHeight };
  });

  const canVirtualizeGrid = () => !props.isEpub && thumbWidth() > 0 && sidebarViewportHeight() > 0;

  const visibleThumbs = createMemo(() => {
    const layout = thumbGridLayout();
    if (!layout.items.length) return [] as ThumbnailLayoutItem[];
    if (!canVirtualizeGrid()) return layout.items;

    const scrollTop = sidebarScrollTop();
    const viewportHeight = sidebarViewportHeight();
    const minTop = Math.max(0, scrollTop - SIDEBAR_GRID_OVERSCAN_PX);
    const maxBottom = scrollTop + viewportHeight + SIDEBAR_GRID_OVERSCAN_PX;

    return layout.items.filter((item) => item.top + item.cardHeight >= minTop && item.top <= maxBottom);
  });

  const fileTree = createMemo(() => {
    const allPages = props.allPages;
    const t = props.t;
    const defaultPageLabel = (pageIndex: number) =>
      t('reader.pageAlt').replace('{page}', String(pageIndex + 1));

    const parsedPages = allPages.map((page, pageIndex) => {
      const pathSegments = getPagePathSegments(ArchiveService.getPagePath(page));
      const fallbackName = getPageDisplayTitle(page, pageIndex, t) || defaultPageLabel(pageIndex);
      return {
        archiveId: getPageArchiveId(page),
        pageIndex,
        pageType: page.type,
        segments: pathSegments,
        fileName: pathSegments[pathSegments.length - 1] || fallbackName,
      };
    });

    const hasMultipleArchives = new Set(parsedPages.map((page) => page.archiveId).filter(Boolean)).size > 1;
    const root: MutableFileTreeFolderNode = {
      id: '',
      name: '',
      firstPageIndex: 0,
      folders: new Map(),
      files: [],
    };
    const pageAncestors: Record<number, string[]> = {};
    const topLevelFolderIds = new Set<string>();
    const allFolderIds = new Set<string>();

    parsedPages.forEach((page) => {
      const segments = page.segments.length > 0 ? [...page.segments] : [page.fileName];
      if (hasMultipleArchives) {
        segments.unshift(page.archiveId || t('reader.unknownArchive'));
      }

      const fileName = segments[segments.length - 1] || page.fileName;
      const folderSegments = segments.slice(0, -1);

      let folder = root;
      let folderPath = '';
      const ancestors: string[] = [];

      folderSegments.forEach((segment, depth) => {
        const folderId = folderPath ? `${folderPath}/${segment}` : segment;
        let next = folder.folders.get(segment);
        if (!next) {
          next = {
            id: folderId,
            name: segment,
            firstPageIndex: page.pageIndex,
            folders: new Map(),
            files: [],
          };
          folder.folders.set(segment, next);
          allFolderIds.add(folderId);
          if (depth === 0) {
            topLevelFolderIds.add(folderId);
          }
        } else if (page.pageIndex < next.firstPageIndex) {
          next.firstPageIndex = page.pageIndex;
        }

        folder = next;
        folderPath = folderId;
        ancestors.push(folderId);
      });

      const fileIdBase = folderPath ? `${folderPath}/${fileName}` : fileName;
      folder.files.push({
        kind: 'file',
        id: `${fileIdBase}#${page.pageIndex}`,
        name: fileName,
        pageIndex: page.pageIndex,
        pageType: page.pageType,
      });
      pageAncestors[page.pageIndex] = ancestors;
    });

    const collator = new Intl.Collator(undefined, { numeric: true, sensitivity: 'base' });
    const convertTree = (folder: MutableFileTreeFolderNode): FileTreeNode[] => {
      const folders = [...folder.folders.values()]
        .sort((a, b) => collator.compare(a.name, b.name))
        .map<FileTreeFolderNode>((child) => ({
          kind: 'folder',
          id: child.id,
          name: child.name,
          firstPageIndex: child.firstPageIndex,
          children: convertTree(child),
        }));

      const files = [...folder.files].sort((a, b) => collator.compare(a.name, b.name));
      return [...folders, ...files];
    };

    return {
      nodes: convertTree(root),
      allFolderIds: [...allFolderIds],
      topLevelFolderIds: [...topLevelFolderIds],
      pageAncestors,
    };
  });

  const toggleFolder = (folderId: string) => {
    setExpandedFolderIds((prev) => {
      const next = new Set(prev);
      if (next.has(folderId)) {
        next.delete(folderId);
      } else {
        next.add(folderId);
      }
      return next;
    });
  };

  const handleScrollableSidebarScroll = (event: Event & { currentTarget: HTMLDivElement }) => {
    setSidebarScrollTop(event.currentTarget.scrollTop);

    if (programmaticSidebarScrollRef.current) return;
    pendingAutoScrollPageRef.current = null;
  };

  const handleLoadMoreClick = () => {
    pendingAutoScrollPageRef.current = null;
    props.onLoadMore();
  };

  createTrackedEffect(() => {
    const tree = fileTree();
    const currentPage = props.currentPage;
    const validFolders = new Set(tree.allFolderIds);
    if (validFolders.size === 0) {
      setExpandedFolderIds((prev) => (prev.size === 0 ? prev : new Set<string>()));
      return;
    }

    setExpandedFolderIds((prev) => {
      const next = new Set<string>();
      prev.forEach((folderId) => {
        if (validFolders.has(folderId)) {
          next.add(folderId);
        }
      });

      if (next.size === 0) {
        tree.topLevelFolderIds.forEach((folderId) => next.add(folderId));
      }

      const activeAncestors = tree.pageAncestors[currentPage] || [];
      activeAncestors.forEach((folderId) => {
        if (validFolders.has(folderId)) {
          next.add(folderId);
        }
      });

      if (next.size === prev.size) {
        let identical = true;
        prev.forEach((folderId) => {
          if (!next.has(folderId)) {
            identical = false;
          }
        });
        if (identical) return prev;
      }
      return next;
    });
  });

  createTrackedEffect(() => {
    const tab = activeTab();
    const open = props.open;
    const currentPage = props.currentPage;
    void expandedFolderIds();
    if (!open || tab !== 'tree') return;
    const scrollElement = fileTreeScrollRef.current;
    if (!scrollElement) return;

    const activeElement = scrollElement.querySelector(`[data-file-tree-page-index="${currentPage}"]`) as HTMLElement | null;
    if (!activeElement) return;

    const elementTop = activeElement.offsetTop;
    const elementBottom = elementTop + activeElement.offsetHeight;
    const viewTop = scrollElement.scrollTop;
    const viewBottom = viewTop + scrollElement.clientHeight;

    if (elementTop >= viewTop + 20 && elementBottom <= viewBottom - 20) return;

    scrollElement.scrollTop = Math.max(
      0,
      elementTop - Math.max(0, (scrollElement.clientHeight - activeElement.offsetHeight) / 2)
    );
  });

  const renderFileTreeNode = (node: FileTreeNode, depth: number) => {
    if (node.kind === 'folder') {
      const isExpanded = () => expandedFolderIds().has(node.id);
      return (
        <div>
          <button
            type="button"
            onClick={() => toggleFolder(node.id)}
            class="w-full h-7 rounded-md hover:bg-muted/70 transition-colors flex items-center gap-1 text-xs text-left"
            style={{ 'padding-left': `${FILE_TREE_ROW_LEFT_PADDING_PX + (depth * FILE_TREE_DEPTH_INDENT_PX)}px` }}
            title={node.name}
          >
            {isExpanded() ? <ChevronDown class="w-3 h-3 text-muted-foreground" /> : <ChevronRight class="w-3 h-3 text-muted-foreground" />}
            <Folder class="w-3.5 h-3.5 text-primary/80 shrink-0" />
            <span class="truncate">{node.name}</span>
          </button>
          {isExpanded() ? (
            <div>
              <For each={node.children}>
                {(child) => renderFileTreeNode(child, depth + 1)}
              </For>
            </div>
          ) : null}
        </div>
      );
    }

    const isActive = () => node.pageIndex === props.currentPage;
    const fileIcon = node.pageType === 'video'
      ? <Film class="w-3.5 h-3.5 text-muted-foreground shrink-0" />
      : node.pageType === 'audio'
        ? <Music class="w-3.5 h-3.5 text-muted-foreground shrink-0" />
      : node.pageType === 'html'
        ? <FileText class="w-3.5 h-3.5 text-muted-foreground shrink-0" />
        : <ImageIcon class="w-3.5 h-3.5 text-muted-foreground shrink-0" />;

    return (
      <button
        type="button"
        data-file-tree-page-index={node.pageIndex}
        onClick={() => props.onSelectPage(node.pageIndex)}
        class={`w-full h-7 rounded-md transition-colors flex items-center gap-1.5 text-xs text-left ${
          isActive() ? 'bg-accent text-accent-foreground' : 'hover:bg-muted/70'
        }`}
        style={{ 'padding-left': `${FILE_TREE_ROW_LEFT_PADDING_PX + (depth * FILE_TREE_DEPTH_INDENT_PX)}px` }}
        title={node.name}
      >
        {fileIcon}
        <span class="truncate flex-1">{node.name}</span>
        <span class="text-[10px] text-muted-foreground shrink-0 pr-1">{node.pageIndex + 1}</span>
      </button>
    );
  };

  createTrackedEffect(() => {
    const tab = activeTab();
    const open = props.open;
    const currentPage = props.currentPage;
    const isScrollableSidebarTab = tab === 'thumbnails' || tab === 'list';
    if (!open || !isScrollableSidebarTab) {
      wasOpenRef.current = false;
      pendingAutoScrollPageRef.current = null;
      return;
    }

    const openingNow = !wasOpenRef.current;
    const pageChanged = previousCurrentPageRef.current !== currentPage;
    const tabChanged = previousActiveTabRef.current !== tab;

    previousCurrentPageRef.current = currentPage;
    previousActiveTabRef.current = tab;
    wasOpenRef.current = true;

    if (!openingNow && !pageChanged && !tabChanged) return;
    pendingAutoScrollPageRef.current = currentPage;
  });

  createTrackedEffect(() => {
    const tab = activeTab();
    const open = props.open;
    const currentPage = props.currentPage;
    const epub = props.isEpub;
    const canVirt = canVirtualizeGrid();
    const layout = thumbGridLayout();
    const pagesLength = props.sidebarDisplayPages.length;
    const sidebarScrollRef = props.sidebarScrollRef;
    const isScrollableSidebarTab = tab === 'thumbnails' || tab === 'list';
    if (!open || !isScrollableSidebarTab) return;
    if (pendingAutoScrollPageRef.current !== currentPage) return;
    if (currentPage < 0 || currentPage >= pagesLength) return;

    const rafId = requestAnimationFrame(() => {
      const container = sidebarScrollRef.current;
      if (!container) return;
      if (pendingAutoScrollPageRef.current !== currentPage) return;

      const viewTop = container.scrollTop;
      const viewBottom = viewTop + container.clientHeight;
      const maxScrollTop = Math.max(0, container.scrollHeight - container.clientHeight);

      let itemTop = 0;
      let itemHeight = 0;

      if (tab === 'thumbnails' && !epub && canVirt) {
        const layoutItem = layout.items[currentPage];
        if (!layoutItem) return;
        itemTop = layoutItem.top;
        itemHeight = layoutItem.cardHeight || 1;
      } else {
        const itemEl = container.querySelector(`[data-sidebar-item-index="${currentPage}"]`) as HTMLElement | null;
        if (!itemEl) return;
        itemTop = itemEl.offsetTop;
        itemHeight = itemEl.offsetHeight || 1;
      }

      const itemBottom = itemTop + itemHeight;
      const keepVisiblePadding = epub ? 96 : Math.max(64, Math.round(itemHeight * 0.35));
      const outsideViewport =
        itemTop < viewTop + keepVisiblePadding ||
        itemBottom > viewBottom - keepVisiblePadding;

      if (!outsideViewport) {
        pendingAutoScrollPageRef.current = null;
        return;
      }

      const targetScrollTop = Math.max(
        0,
        Math.min(maxScrollTop, itemTop - Math.max(0, (container.clientHeight - itemHeight) / 2))
      );

      pendingAutoScrollPageRef.current = null;
      if (Math.abs(targetScrollTop - viewTop) <= 2) return;

      programmaticSidebarScrollRef.current = true;
      container.scrollTop = targetScrollTop;
      setSidebarScrollTop(targetScrollTop);
      requestAnimationFrame(() => {
        programmaticSidebarScrollRef.current = false;
      });
    });

    return () => cancelAnimationFrame(rafId);
  });

  const renderListItem = (page: PageInfo, index: number) => {
    const displayTitle = () => getPageDisplayTitle(page, index, props.t);
    const description = () => getPageDisplayDescription(page);
    const metadataThumb = () => ArchiveService.getPageDisplayMetadata(page)?.thumb?.trim() || '';
    const pagePathSegments = getPagePathSegments(ArchiveService.getPagePath(page));
    const fileName = pagePathSegments[pagePathSegments.length - 1] || '';
    const subtitle = () => (fileName && fileName !== displayTitle() ? fileName : '');
    const isCurrent = () => props.currentPage === index;
    const pageIcon = page.type === 'video'
      ? <Film class="w-3.5 h-3.5 text-muted-foreground shrink-0" />
      : page.type === 'audio'
        ? <Music class="w-3.5 h-3.5 text-muted-foreground shrink-0" />
      : page.type === 'html'
        ? <FileText class="w-3.5 h-3.5 text-muted-foreground shrink-0" />
        : <ImageIcon class="w-3.5 h-3.5 text-muted-foreground shrink-0" />;

    return (
      <div
        data-sidebar-item-index={index}
        class={`group flex items-center gap-2 p-2 rounded-lg transition-colors ${
          isCurrent() ? 'bg-accent text-accent-foreground' : 'hover:bg-muted'
        }`}
      >
        <button
          onClick={() => props.onSelectPage(index)}
          class="flex items-center gap-2 min-w-0 flex-1 text-left"
        >
          {metadataThumb() ? (
            <MemoizedImage
              src={metadataThumb()}
              alt={displayTitle()}
              class="w-14 h-10 rounded-md object-cover bg-muted shrink-0"
              decoding="async"
              loading="lazy"
              draggable={false}
            />
          ) : (
            <span class="shrink-0 w-7 h-7 rounded-full bg-primary/10 text-primary flex items-center justify-center text-xs font-medium">
              {index + 1}
            </span>
          )}
          <span class="min-w-0 flex-1">
            <span class="block truncate text-xs sm:text-sm">{displayTitle()}</span>
            {description() ? (
              <span class="block truncate text-[11px] text-muted-foreground">
                {description()}
              </span>
            ) : subtitle() ? (
              <span class="block truncate text-[11px] text-muted-foreground">
                {subtitle()}
              </span>
            ) : null}
          </span>
        </button>
        <span class="shrink-0 opacity-80 flex items-center gap-1">
          {pageIcon}
          {props.onEditPage ? (
            <button
              type="button"
              onClick={(e) => {
                e.stopPropagation();
                props.onEditPage?.(index);
              }}
              class="ml-1 opacity-0 group-hover:opacity-100 transition-opacity p-1 rounded-md hover:bg-background/80 text-muted-foreground hover:text-foreground"
              title={props.t('common.edit')}
            >
              <Pencil class="w-3.5 h-3.5" />
            </button>
          ) : null}
        </span>
      </div>
    );
  };

  const renderThumbnailItem = (item: ThumbnailLayoutItem) => {
    const { page, index, top, left, mediaHeight, cardHeight } = item;
    const isCurrentPage = () => props.currentPage === index;
    const metadataThumb = () => ArchiveService.getPageDisplayMetadata(page)?.thumb?.trim() || '';
    const showVideoPreview = () => page.type === 'video' && !metadataThumb();
    const pageUrl = () => ArchiveService.getResolvedPageUrl(page);
    const thumbSrc = () => metadataThumb() || (page.type === 'image' ? pageUrl() : '');
    const showImageThumb = () => Boolean(thumbSrc());
    const displayTitle = () => getPageDisplayTitle(page, index, props.t);
    const hasCustomTitle = () => ArchiveService.getPageDisplayTitle(page).length > 0;
    const captionText = () => (hasCustomTitle() ? displayTitle() : String(index + 1));

    return (
      <button
        type="button"
        data-sidebar-item-index={index}
        onClick={() => props.onSelectPage(index)}
        class={`group absolute overflow-hidden rounded-lg bg-muted shadow-xs hover:ring-2 hover:ring-primary transition-all duration-200 ${
          isCurrentPage() ? 'ring-2 ring-primary' : ''
        }`}
        style={{
          top: `${top}px`,
          left: `${left}px`,
          width: `${thumbWidth()}px`,
          height: `${cardHeight}px`,
        }}
      >
        {isCurrentPage() ? <div class="pointer-events-none absolute inset-0 z-10 bg-primary/10" /> : null}

        <div class="pointer-events-none absolute right-2 top-2 z-20 inline-flex items-center gap-1 rounded-full bg-black/65 px-2 py-1 text-[11px] font-medium text-white shadow-xs backdrop-blur-xs">
          <span>{index + 1}</span>
          {page.type === 'video' ? <Film class="h-3 w-3" /> : null}
          {page.type === 'audio' ? <Music class="h-3 w-3" /> : null}
          {page.type === 'html' ? <FileText class="h-3 w-3" /> : null}
        </div>

        <div class="w-full overflow-hidden bg-muted/70" style={{ height: `${mediaHeight}px` }}>
          {showVideoPreview() ? (
            <video
              src={pageUrl()}
              class="block h-full w-full object-cover"
              muted
              loop
              playsinline
              onMouseEnter={(e) => {
                const video = e.currentTarget;
                video.play().catch(() => {});
              }}
              onMouseLeave={(e) => {
                const video = e.currentTarget;
                video.pause();
                video.currentTime = 0;
              }}
            />
          ) : showImageThumb() ? (
            <ReaderSidebarThumb
              src={thumbSrc()}
              alt={displayTitle() || props.t('archive.previewPage').replace('{current}', String(index + 1)).replace('{total}', String(props.pagesLength))}
              widthPx={thumbWidth()}
              class={SIDEBAR_THUMB_IMAGE_CLASS}
              draggable={false}
              onThumbLoaded={(image) => handleThumbImageLoad(page, index, image)}
            />
          ) : (
            <div class="flex h-full w-full items-center justify-center text-muted-foreground/80">
              {page.type === 'audio' ? <Music class="h-7 w-7" /> : <FileText class="h-7 w-7" />}
            </div>
          )}
        </div>

        <div class="flex min-h-[34px] items-center justify-center border-t border-black/5 bg-background/84 px-2 py-1 text-center backdrop-blur-xs">
          <span class={`block max-w-full text-[11px] leading-snug tracking-tight ${hasCustomTitle() ? 'line-clamp-2 font-normal text-foreground/80' : 'truncate text-[10px] text-muted-foreground/80'}`}>
            {captionText()}
          </span>
        </div>
      </button>
    );
  };

  const showListMode = () => activeTab() === 'list' || props.isEpub;

  const renderSidebarHeader = () => (
    <div class="px-3 pt-2 pb-2">
      <div class="flex items-center justify-between gap-3 rounded-lg border border-border/60 bg-background/55 px-2 py-1.5 backdrop-blur-md shadow-xs shadow-black/10">
        <div class="min-w-0 text-xs text-muted-foreground font-medium truncate">
          {props.t('reader.sidebarItemsCount').replace('{count}', String(props.allPages.length))}
        </div>
        <div class="inline-flex items-center gap-1 rounded-md bg-muted/60 p-0.5">
          <button
            type="button"
            onClick={() => setActiveTab('thumbnails')}
            title={props.t('reader.sidebarThumbnails')}
            aria-label={props.t('reader.sidebarThumbnails')}
            aria-pressed={activeTab() === 'thumbnails' ? 'true' : 'false'}
            class={`h-9 w-9 sm:h-7 sm:w-7 rounded-md transition-colors flex items-center justify-center touch-manipulation ${
              activeTab() === 'thumbnails'
                ? 'bg-primary/20 text-primary ring-1 ring-primary/55 shadow-xs shadow-primary/20'
                : 'text-muted-foreground/80 hover:text-foreground hover:bg-background/35'
            }`}
          >
            <ImageIcon class={`w-3.5 h-3.5 ${activeTab() === 'thumbnails' ? 'opacity-100' : 'opacity-70'}`} />
          </button>
          <button
            type="button"
            onClick={() => setActiveTab('list')}
            title={props.t('reader.sidebarList')}
            aria-label={props.t('reader.sidebarList')}
            aria-pressed={activeTab() === 'list' ? 'true' : 'false'}
            class={`h-9 w-9 sm:h-7 sm:w-7 rounded-md transition-colors flex items-center justify-center touch-manipulation ${
              activeTab() === 'list'
                ? 'bg-primary/20 text-primary ring-1 ring-primary/55 shadow-xs shadow-primary/20'
                : 'text-muted-foreground/80 hover:text-foreground hover:bg-background/35'
            }`}
          >
            <List class={`w-3.5 h-3.5 ${activeTab() === 'list' ? 'opacity-100' : 'opacity-70'}`} />
          </button>
          <button
            type="button"
            onClick={() => setActiveTab('tree')}
            title={props.t('reader.fileTree')}
            aria-label={props.t('reader.fileTree')}
            aria-pressed={activeTab() === 'tree' ? 'true' : 'false'}
            class={`h-9 w-9 sm:h-7 sm:w-7 rounded-md transition-colors flex items-center justify-center touch-manipulation ${
              activeTab() === 'tree'
                ? 'bg-primary/20 text-primary ring-1 ring-primary/55 shadow-xs shadow-primary/20'
                : 'text-muted-foreground/80 hover:text-foreground hover:bg-background/35'
            }`}
          >
            <Folder class={`w-3.5 h-3.5 ${activeTab() === 'tree' ? 'opacity-100' : 'opacity-70'}`} />
          </button>
        </div>
      </div>
    </div>
  );

  const renderSidebarMainContent = () => (
    <Show
      when={activeTab() === 'tree'}
      fallback={
        <div
          ref={(el) => {
            props.sidebarScrollRef.current = el;
          }}
          class="flex-1 overflow-y-auto"
          onScroll={handleScrollableSidebarScroll}
        >
          <div class={SIDEBAR_CONTENT_PADDING_CLASS}>
            {props.sidebarLoading ? (
              <div class="flex items-center justify-center py-12">
                <Spinner />
              </div>
            ) : showListMode() ? (
              <div class="space-y-1">
                <For each={props.sidebarDisplayPages}>
                  {(page, index) => (
                    <Show
                      when={props.isEpub}
                      fallback={renderListItem(page, index())}
                    >
                      <button
                        type="button"
                        data-sidebar-item-index={index()}
                        onClick={() => props.onSelectPage(index())}
                        class={`w-full flex items-center gap-3 p-3 rounded-lg hover:bg-muted transition-colors group text-left ${
                          props.currentPage === index() ? 'bg-accent text-accent-foreground' : ''
                        }`}
                      >
                        <span class="shrink-0 w-8 h-8 rounded-full bg-primary/10 text-primary flex items-center justify-center text-sm font-medium">
                          {index() + 1}
                        </span>
                        <span class="flex-1 truncate text-sm group-hover:text-primary transition-colors">
                          {ArchiveService.getPageDisplayTitle(page) || `${props.t('archive.chapter')} ${index() + 1}`}
                        </span>
                        <Book class="w-4 h-4 text-muted-foreground group-hover:text-primary transition-colors" />
                      </button>
                    </Show>
                  )}
                </For>
              </div>
            ) : (
              <>
                <div class="relative" style={{ height: `${thumbGridLayout().totalHeight}px` }}>
                  <For each={visibleThumbs()}>
                    {(item) => renderThumbnailItem(item)}
                  </For>
                </div>
              </>
            )}

            {!props.isEpub && props.canLoadMore && (
              <div class="mt-3 text-center">
                <Button variant="outline" onClick={handleLoadMoreClick} disabled={props.sidebarLoading} class="w-full">
                  {props.sidebarLoading ? <Spinner class="mr-2" /> : null}
                  {props.t('archive.loadMore')}
                </Button>
              </div>
            )}
          </div>
        </div>
      }
    >
      <div
        ref={(el) => {
          fileTreeScrollRef.current = el;
        }}
        class={`flex-1 overflow-y-auto ${SIDEBAR_CONTENT_PADDING_CLASS}`}
      >
        {fileTree().nodes.length > 0 ? (
          <div class="space-y-0.5">
            <For each={fileTree().nodes}>
              {(node) => renderFileTreeNode(node, 0)}
            </For>
          </div>
        ) : (
          <p class="py-3 text-xs text-muted-foreground">{props.t('reader.fileTreeEmpty')}</p>
        )}
      </div>
    </Show>
  );

  const mobileSidebar = () => (
    <Sheet open={props.open} onOpenChange={props.onOpenChange}>
      <SheetContent
        side="bottom"
        showCloseButton={false}
        class="h-[82dvh] p-0 rounded-t-2xl border-t border-border/70 bg-background"
      >
        <div class="h-full flex flex-col" onWheel={(e) => e.stopPropagation()}>
          <div class="flex justify-center pt-2">
            <div class="h-1.5 w-10 rounded-full bg-muted-foreground/40" />
          </div>
          {renderSidebarHeader()}
          {renderSidebarMainContent()}
        </div>
      </SheetContent>
    </Sheet>
  );

  const desktopSidebar = (exiting: boolean) => (
    <div
      data-state={exiting ? 'closed' : 'open'}
      class={`absolute left-0 top-0 bottom-0 hidden md:flex w-[280px] lg:w-[320px] bg-background/95 backdrop-blur-xs border-r border-border z-40 flex-col motion-reduce:animate-none ${
        exiting ? 'motion-safe:animate-sheet-left-out pointer-events-none' : 'motion-safe:animate-sheet-left-in'
      }`}
      onWheel={(e) => e.stopPropagation()}
    >
      {renderSidebarHeader()}
      {renderSidebarMainContent()}
    </div>
  );

  return (
    <>
      <Show when={isMobileViewport()}>{mobileSidebar()}</Show>
      <Show when={!isMobileViewport() && presence.visible()}>{desktopSidebar(presence.exiting())}</Show>
    </>
  );
}
