import { ChevronDown, ChevronRight, FileText, Film, Folder, ImageIcon, List, Music } from '@lucide/solid';
import { createMemo, createSignal, createTrackedEffect, For, Show } from 'solid-js';
import { CardContent } from '@/components/ui/card';
import type { ArchiveMetadata } from '@/types/archive';
import { ArchiveService, type PageInfo } from '@/lib/services/archive-service';
import { MasonryThumbnailGrid } from '@/components/ui/masonry-thumbnail-grid';
import { MemoizedImage } from '@/components/reader/components/MemoizedMedia';
import { useLocalStorage } from '@/hooks/common-hooks';
import { getPageReleaseAt } from '@/lib/utils/tv-media';
import { formatDate } from '@/lib/utils/utils';

type ArchivePreviewViewMode = 'thumbnails' | 'list' | 'tree';

const ARCHIVE_PREVIEW_VIEW_MODE_STORAGE_KEY = 'archive_preview_view_mode';

function isArchivePreviewViewMode(value: unknown): value is ArchivePreviewViewMode {
  return value === 'thumbnails' || value === 'list' || value === 'tree';
}

function getPageDisplayTitle(page: PageInfo, pageIndex: number, t: (key: string) => string, archivetype: string): string {
  const customTitle = ArchiveService.getPageDisplayTitle(page);
  if (customTitle) return customTitle;
  if (archivetype === 'epub') {
    return `${t('archive.chapter')} ${pageIndex + 1}`;
  }
  return t('reader.pageAlt').replace('{page}', String(pageIndex + 1));
}

function getPageDisplayDescription(page: PageInfo): string {
  const releaseAt = getPageReleaseAt(page);
  const description = ArchiveService.getPageDisplayMetadata(page)?.description?.trim() || '';
  if (!releaseAt) return description;
  const formattedReleaseAt = formatDate(releaseAt);
  return description ? `${formattedReleaseAt} · ${description}` : formattedReleaseAt;
}

function getPagePathSegments(path: string): string[] {
  return String(path || '')
    .split('/')
    .map((segment) => segment.trim())
    .filter(Boolean);
}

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
  children: FileTreeNode[];
};

type FileTreeNode = FileTreeFolderNode | FileTreeFileNode;

type MutableFileTreeFolderNode = {
  id: string;
  name: string;
  folders: Map<string, MutableFileTreeFolderNode>;
  files: FileTreeFileNode[];
};

type Props = {
  metadata: ArchiveMetadata;
  t: (key: string) => string;
  previewLoading: boolean;
  previewError: string | null;
  pages: PageInfo[];
};

function PreviewFileTreeNode(props: {
  node: FileTreeNode;
  depth: number;
  expandedFolderIds: () => Set<string>;
  toggleFolder: (folderId: string) => void;
  metadata: ArchiveMetadata;
}) {
  const node = props.node;

  if (node.kind === 'folder') {
    const isExpanded = () => props.expandedFolderIds().has(node.id);
    return (
      <div>
        <button
          type="button"
          onClick={() => props.toggleFolder(node.id)}
          class="flex h-7 w-full items-center gap-1 rounded-md text-left text-xs transition-colors hover:bg-muted/70"
          style={{ 'padding-left': `${6 + (props.depth * 14)}px` }}
          title={node.name}
        >
          <Show
            when={isExpanded()}
            fallback={<ChevronRight class="h-3 w-3 shrink-0 text-muted-foreground" />}
          >
            <ChevronDown class="h-3 w-3 shrink-0 text-muted-foreground" />
          </Show>
          <Folder class="h-3.5 w-3.5 shrink-0 text-primary/80" />
          <span class="truncate">{node.name}</span>
        </button>
        <Show when={isExpanded()}>
          <div>
            <For each={node.children}>
              {(child) => (
                <PreviewFileTreeNode
                  node={child}
                  depth={props.depth + 1}
                  expandedFolderIds={props.expandedFolderIds}
                  toggleFolder={props.toggleFolder}
                  metadata={props.metadata}
                />
              )}
            </For>
          </div>
        </Show>
      </div>
    );
  }

  const pageIcon = () =>
    node.pageType === 'video'
      ? <Film class="h-3.5 w-3.5 shrink-0 text-muted-foreground" />
      : node.pageType === 'audio'
        ? <Music class="h-3.5 w-3.5 shrink-0 text-muted-foreground" />
        : node.pageType === 'html'
          ? <FileText class="h-3.5 w-3.5 shrink-0 text-muted-foreground" />
          : <ImageIcon class="h-3.5 w-3.5 shrink-0 text-muted-foreground" />;

  return (
    <a
      href={`/reader?id=${props.metadata.arcid}&page=${node.pageIndex + 1}`}
      class="flex h-7 w-full items-center gap-1.5 rounded-md text-left text-xs transition-colors hover:bg-muted/70"
      style={{ 'padding-left': `${6 + (props.depth * 14)}px` }}
      title={node.name}
    >
      {pageIcon()}
      <span class="min-w-0 flex-1 truncate">{node.name}</span>
      <span class="shrink-0 pr-1 text-[10px] text-muted-foreground">{node.pageIndex + 1}</span>
    </a>
  );
}

function PreviewPageListItem(props: {
  page: PageInfo;
  index: number;
  metadata: ArchiveMetadata;
  t: (key: string) => string;
}) {
  const displayTitle = () =>
    getPageDisplayTitle(props.page, props.index, props.t, String(props.metadata.archivetype || ''));
  const description = () => getPageDisplayDescription(props.page);
  const metadataThumb = () => ArchiveService.getPageDisplayMetadata(props.page)?.thumb?.trim() || '';
  const pageUrl = () => ArchiveService.getResolvedPageUrl(props.page);
  const thumbSrc = () => metadataThumb() || (props.page.type === 'image' ? pageUrl() : '');
  const pagePathSegments = () => getPagePathSegments(ArchiveService.getPagePath(props.page));
  const fileName = () => pagePathSegments()[pagePathSegments().length - 1] || '';
  const subtitle = () => (fileName() && fileName() !== displayTitle() ? fileName() : '');
  const pageIcon = () =>
    props.page.type === 'video'
      ? <Film class="w-4 h-4 text-muted-foreground shrink-0" />
      : props.page.type === 'audio'
        ? <Music class="w-4 h-4 text-muted-foreground shrink-0" />
        : props.page.type === 'html'
          ? <FileText class="w-4 h-4 text-muted-foreground shrink-0" />
          : <ImageIcon class="w-4 h-4 text-muted-foreground shrink-0" />;

  return (
    <a
      href={`/reader?id=${props.metadata.arcid}&page=${props.index + 1}`}
      class="relative rounded-lg border-none bg-transparent p-3 sm:p-4 flex items-start gap-3 sm:gap-4 cursor-pointer transition-shadow hover:shadow-xs"
    >
      <Show
        when={thumbSrc()}
        fallback={
          <span class="flex h-24 w-16 shrink-0 items-center justify-center rounded-md bg-muted text-muted-foreground">
            {pageIcon()}
          </span>
        }
      >
        <MemoizedImage
          src={thumbSrc()}
          alt={displayTitle()}
          class="h-24 w-16 shrink-0 overflow-hidden rounded-md bg-muted object-cover"
          decoding="async"
          loading="lazy"
          draggable={false}
        />
      </Show>

      <div class="min-w-0 flex-1">
        <h3 class="font-semibold leading-tight line-clamp-2 hover:text-primary transition-colors" title={displayTitle()}>
          {displayTitle()}
        </h3>
        <div class="mt-1 text-xs text-muted-foreground">
          {props.t('reader.pageAlt').replace('{page}', String(props.index + 1))}
        </div>

        <Show
          when={description()}
          fallback={
            <Show when={subtitle()}>
              <p class="mt-2 text-sm text-muted-foreground line-clamp-2" title={subtitle()}>
                {subtitle()}
              </p>
            </Show>
          }
        >
          <p class="mt-2 text-sm text-muted-foreground line-clamp-2" title={description()}>
            {description()}
          </p>
        </Show>
      </div>

      <span class="shrink-0 mt-1 opacity-60">{pageIcon()}</span>
    </a>
  );
}

export function ArchivePreviewCard(props: Props) {
  const [storedPreviewViewMode, setStoredPreviewViewMode] = useLocalStorage<ArchivePreviewViewMode>(
    ARCHIVE_PREVIEW_VIEW_MODE_STORAGE_KEY,
    'thumbnails'
  );
  const previewViewMode = () => {
    const stored = storedPreviewViewMode();
    return isArchivePreviewViewMode(stored) ? stored : 'thumbnails';
  };
  let treeScrollRef: HTMLDivElement | undefined;
  const [expandedFolderIds, setExpandedFolderIds] = createSignal<Set<string>>(new Set());

  createTrackedEffect(() => {
    const stored = storedPreviewViewMode();
    if (stored !== previewViewMode()) {
      setStoredPreviewViewMode(previewViewMode());
    }
  });

  const setPreviewViewMode = (nextMode: ArchivePreviewViewMode) => {
    setStoredPreviewViewMode(nextMode);
  };

  const fileTree = createMemo(() => {
    const pages = props.pages;
    const t = props.t;
    const archivetype = String(props.metadata.archivetype || '');
    const root: MutableFileTreeFolderNode = {
      id: '',
      name: '',
      folders: new Map(),
      files: [],
    };
    const collator = new Intl.Collator(undefined, { numeric: true, sensitivity: 'base' });

    pages.forEach((page, pageIndex) => {
      const pathSegments = getPagePathSegments(ArchiveService.getPagePath(page));
      const fallbackName = getPageDisplayTitle(page, pageIndex, t, archivetype);
      const segments = pathSegments.length > 0 ? [...pathSegments] : [fallbackName];
      const fileName = segments[segments.length - 1] || fallbackName;
      const folderSegments = segments.slice(0, -1);

      let folder = root;
      let folderPath = '';

      folderSegments.forEach((segment) => {
        const folderId = folderPath ? `${folderPath}/${segment}` : segment;
        let next = folder.folders.get(segment);
        if (!next) {
          next = {
            id: folderId,
            name: segment,
            folders: new Map(),
            files: [],
          };
          folder.folders.set(segment, next);
        }
        folder = next;
        folderPath = folderId;
      });

      const fileIdBase = folderPath ? `${folderPath}/${fileName}` : fileName;
      folder.files.push({
        kind: 'file',
        id: `${fileIdBase}#${pageIndex}`,
        name: fileName,
        pageIndex,
        pageType: page.type,
      });
    });

    const convertTree = (folder: MutableFileTreeFolderNode): FileTreeNode[] => {
      const folders = [...folder.folders.values()]
        .sort((a, b) => collator.compare(a.name, b.name))
        .map<FileTreeFolderNode>((child) => ({
          kind: 'folder',
          id: child.id,
          name: child.name,
          children: convertTree(child),
        }));
      const files = [...folder.files].sort((a, b) => collator.compare(a.name, b.name));
      return [...folders, ...files];
    };

    return { nodes: convertTree(root) };
  });

  createTrackedEffect(() => {
    const tree = fileTree();
    const validFolderIds = new Set<string>();
    const walk = (nodes: FileTreeNode[]) => {
      nodes.forEach((node) => {
        if (node.kind === 'folder') {
          validFolderIds.add(node.id);
          walk(node.children);
        }
      });
    };
    walk(tree.nodes);

    setExpandedFolderIds((prev) => {
      const next = new Set<string>();
      prev.forEach((folderId) => {
        if (validFolderIds.has(folderId)) next.add(folderId);
      });

      if (next.size === 0) {
        tree.nodes.forEach((node) => {
          if (node.kind === 'folder') next.add(node.id);
        });
      }

      if (next.size === prev.size) {
        let identical = true;
        prev.forEach((folderId) => {
          if (!next.has(folderId)) identical = false;
        });
        if (identical) return prev;
      }

      return next;
    });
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

  return (
    <div class="min-w-0 overflow-hidden">
      {/* View mode toggles positioned inline */}
      <div class="mb-3 flex items-center gap-2">
        <span class="text-sm text-muted-foreground">{props.t('archive.paginationInfo')}</span>
        <div class="inline-flex items-center gap-1 rounded-lg border border-border/60 bg-background/55 backdrop-blur-sm p-0.5">
          <button
            type="button"
            onClick={() => setPreviewViewMode('thumbnails')}
            title={props.t('archive.switchToThumbnailsView')}
            aria-label={props.t('archive.switchToThumbnailsView')}
            aria-pressed={previewViewMode() === 'thumbnails' ? 'true' : 'false'}
            class={`inline-flex h-7 w-7 items-center justify-center rounded-md transition-colors ${
              previewViewMode() === 'thumbnails'
                ? 'bg-primary/20 text-primary ring-1 ring-primary/55 shadow-xs shadow-primary/20'
                : 'text-muted-foreground/80 hover:bg-background/35 hover:text-foreground'
            }`}
          >
            <ImageIcon class={`h-3.5 w-3.5 ${previewViewMode() === 'thumbnails' ? 'opacity-100' : 'opacity-70'}`} />
          </button>
          <button
            type="button"
            onClick={() => setPreviewViewMode('list')}
            title={props.t('archive.switchToListView')}
            aria-label={props.t('archive.switchToListView')}
            aria-pressed={previewViewMode() === 'list' ? 'true' : 'false'}
            class={`inline-flex h-7 w-7 items-center justify-center rounded-md transition-colors ${
              previewViewMode() === 'list'
                ? 'bg-primary/20 text-primary ring-1 ring-primary/55 shadow-xs shadow-primary/20'
                : 'text-muted-foreground/80 hover:bg-background/35 hover:text-foreground'
            }`}
          >
            <List class={`h-3.5 w-3.5 ${previewViewMode() === 'list' ? 'opacity-100' : 'opacity-70'}`} />
          </button>
          <button
            type="button"
            onClick={() => setPreviewViewMode('tree')}
            title={props.t('archive.switchToTreeView')}
            aria-label={props.t('archive.switchToTreeView')}
            aria-pressed={previewViewMode() === 'tree' ? 'true' : 'false'}
            class={`inline-flex h-7 w-7 items-center justify-center rounded-md transition-colors ${
              previewViewMode() === 'tree'
                ? 'bg-primary/20 text-primary ring-1 ring-primary/55 shadow-xs shadow-primary/20'
                : 'text-muted-foreground/80 hover:bg-background/35 hover:text-foreground'
            }`}
          >
            <Folder class={`h-3.5 w-3.5 ${previewViewMode() === 'tree' ? 'opacity-100' : 'opacity-70'}`} />
          </button>
        </div>
      </div>

      <CardContent class="!p-0 space-y-4 min-w-0">
        <Show
          when={!props.previewLoading}
          fallback={
            <div class="flex items-center justify-center py-0">
              <p class="text-muted-foreground">{props.t('common.loading')}</p>
            </div>
          }
        >
          <Show
            when={!props.previewError}
            fallback={
              <div class="flex items-center justify-center py-0">
                <p class="text-red-500">{props.previewError}</p>
              </div>
            }
          >
            <Show
              when={props.pages.length > 0}
              fallback={
                <div class="flex items-center justify-center py-0">
                  <p class="text-muted-foreground">{props.t('archive.noPreviewPages')}</p>
                </div>
              }
            >
              <div class="space-y-4 min-w-0">
                <Show when={previewViewMode() === 'thumbnails'}>
                  <MasonryThumbnailGrid
                    pages={props.pages}
                    archiveId={props.metadata.arcid}
                    isLink={true}
                    t={props.t}
                    class="h-[500px]"
                    contentClassName="p-0"
                  />
                </Show>
                <Show when={previewViewMode() === 'tree'}>
                  <div ref={(el) => { treeScrollRef = el; }} class="max-h-[500px] space-y-0.5 overflow-y-auto pr-1">
                    <Show
                      when={fileTree().nodes.length > 0}
                      fallback={<p class="py-3 text-xs text-muted-foreground">{props.t('reader.fileTreeEmpty')}</p>}
                    >
                      <div class="space-y-0.5">
                        <For each={fileTree().nodes}>
                          {(node) => (
                            <PreviewFileTreeNode
                              node={node}
                              depth={0}
                              expandedFolderIds={expandedFolderIds}
                              toggleFolder={toggleFolder}
                              metadata={props.metadata}
                            />
                          )}
                        </For>
                      </div>
                    </Show>
                  </div>
                </Show>
                <Show when={previewViewMode() === 'list'}>
                  <div class="max-h-[500px] space-y-1 overflow-y-auto pr-1">
                    <For each={props.pages}>
                      {(page, index) => (
                        <PreviewPageListItem
                          page={page}
                          index={index()}
                          metadata={props.metadata}
                          t={props.t}
                        />
                      )}
                    </For>
                  </div>
                </Show>
              </div>
            </Show>
          </Show>
        </Show>
      </CardContent>
    </div>
  );
}
