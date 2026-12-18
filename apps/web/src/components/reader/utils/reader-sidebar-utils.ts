import { ArchiveService, type PageInfo } from '@/lib/services/archive-service';
import { getPageReleaseAt } from '@/lib/utils/tv-media';
import { formatDate } from '@/lib/utils/utils';

export type FileTreeFileNode = {
  kind: 'file';
  id: string;
  name: string;
  pageIndex: number;
  pageType: PageInfo['type'];
};

export type FileTreeFolderNode = {
  kind: 'folder';
  id: string;
  name: string;
  firstPageIndex: number;
  children: FileTreeNode[];
};

export type FileTreeNode = FileTreeFolderNode | FileTreeFileNode;

type MutableFileTreeFolderNode = {
  id: string;
  name: string;
  firstPageIndex: number;
  folders: Map<string, MutableFileTreeFolderNode>;
  files: FileTreeFileNode[];
};

export type ReaderSidebarFileTree = {
  nodes: FileTreeNode[];
  allFolderIds: string[];
  topLevelFolderIds: string[];
  pageAncestors: Record<number, string[]>;
};

export function getPageArchiveId(page: PageInfo): string {
  const archiveId = (page as { archiveId?: string }).archiveId;
  return typeof archiveId === 'string' ? archiveId : '';
}

export function getPagePathSegments(path: string): string[] {
  return String(path || '')
    .split('/')
    .map((segment) => segment.trim())
    .filter(Boolean);
}

export function getPageDisplayTitle(page: PageInfo, pageIndex: number, t: (key: string) => string): string {
  const customTitle = ArchiveService.getPageDisplayTitle(page);
  if (customTitle) return customTitle;
  return t('reader.pageAlt').replace('{page}', String(pageIndex + 1));
}

export function getPageDisplayDescription(page: PageInfo): string {
  const releaseAt = getPageReleaseAt(page);
  const description = ArchiveService.getPageDisplayMetadata(page)?.description?.trim() || '';
  if (!releaseAt) return description;
  const formattedReleaseAt = formatDate(releaseAt);
  return description ? `${formattedReleaseAt} · ${description}` : formattedReleaseAt;
}

export function buildReaderSidebarFileTree(
  allPages: PageInfo[],
  t: (key: string) => string
): ReaderSidebarFileTree {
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
}
