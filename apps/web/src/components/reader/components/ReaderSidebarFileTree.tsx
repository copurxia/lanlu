import { createSignal, createTrackedEffect, For } from 'solid-js';
import { ChevronDown, ChevronRight, FileText, Film, Folder, ImageIcon, Music } from '@lucide/solid';
import type { FileTreeNode, ReaderSidebarFileTree as ReaderSidebarFileTreeData } from '@/components/reader/utils/reader-sidebar-utils';

const FILE_TREE_ROW_LEFT_PADDING_PX = 6;
const FILE_TREE_DEPTH_INDENT_PX = 14;
const SIDEBAR_CONTENT_PADDING_CLASS = 'px-3 pb-2 pt-2';

export function ReaderSidebarFileTree(props: {
  tree: ReaderSidebarFileTreeData;
  currentPage: number;
  isOpen: boolean;
  onSelectPage: (pageIndex: number) => void;
  t: (key: string) => string;
}) {
  const [expandedFolderIds, setExpandedFolderIds] = createSignal<Set<string>>(new Set());
  const fileTreeScrollRef: { current: HTMLDivElement | null } = { current: null };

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

  createTrackedEffect(() => {
    const tree = props.tree;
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
    const currentPage = props.currentPage;
    void expandedFolderIds();
    if (!props.isOpen) return;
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

  return (
    <div
      ref={(el) => {
        fileTreeScrollRef.current = el;
      }}
      class={`flex-1 overflow-y-auto ${SIDEBAR_CONTENT_PADDING_CLASS}`}
    >
      {props.tree.nodes.length > 0 ? (
        <div class="space-y-0.5">
          <For each={props.tree.nodes}>
            {(node) => renderFileTreeNode(node, 0)}
          </For>
        </div>
      ) : (
        <p class="py-3 text-xs text-muted-foreground">{props.t('reader.fileTreeEmpty')}</p>
      )}
    </div>
  );
}
