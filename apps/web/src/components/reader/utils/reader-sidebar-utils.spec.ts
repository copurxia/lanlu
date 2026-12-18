import { describe, expect, it } from 'vitest';
import type { PageInfo } from '@/lib/services/archive-service';
import { buildReaderSidebarFileTree, getPageDisplayTitle, getPagePathSegments } from './reader-sidebar-utils';

const t = (key: string) => {
  if (key === 'reader.pageAlt') return 'Page {page}';
  if (key === 'reader.unknownArchive') return 'Unknown Archive';
  return key;
};

function makePage(
  path: string,
  options: { archiveId?: string; title?: string; type?: PageInfo['type'] } = {}
): PageInfo {
  const type = options.type ?? 'image';
  const src = { id: path, path, url: '', type };
  const page: PageInfo & { archiveId?: string } = {
    id: path,
    path,
    type,
    title: options.title,
    defaultSource: src,
    sources: [src],
  };
  if (options.archiveId) page.archiveId = options.archiveId;
  return page;
}

describe('getPagePathSegments', () => {
  it('splits and trims path segments', () => {
    expect(getPagePathSegments('  vol1/ch 2/01.jpg ')).toEqual(['vol1', 'ch 2', '01.jpg']);
    expect(getPagePathSegments('')).toEqual([]);
  });
});

describe('getPageDisplayTitle', () => {
  it('prefers custom title then falls back to translated page number', () => {
    expect(getPageDisplayTitle(makePage('a.jpg', { title: 'Cover' }), 0, t)).toBe('Cover');
    expect(getPageDisplayTitle(makePage('a.jpg'), 4, t)).toBe('Page 5');
  });
});

describe('buildReaderSidebarFileTree', () => {
  it('builds nested folders with numeric sorting and page ancestors', () => {
    const tree = buildReaderSidebarFileTree(
      [
        makePage('vol10/b.jpg'),
        makePage('vol2/a.jpg'),
        makePage('vol2/sub/c.jpg'),
      ],
      t
    );

    expect(tree.nodes.map((node) => node.name)).toEqual(['vol2', 'vol10']);
    const vol2 = tree.nodes[0];
    expect(vol2.kind).toBe('folder');
    if (vol2.kind !== 'folder') return;
    expect(vol2.children.map((node) => node.name)).toEqual(['sub', 'a.jpg']);
    expect(tree.topLevelFolderIds).toEqual(['vol10', 'vol2']);
    expect(tree.allFolderIds).toEqual(expect.arrayContaining(['vol10', 'vol2', 'vol2/sub']));
    expect(tree.pageAncestors[0]).toEqual(['vol10']);
    expect(tree.pageAncestors[2]).toEqual(['vol2', 'vol2/sub']);
  });

  it('adds archive folder prefixes when pages come from multiple archives', () => {
    const tree = buildReaderSidebarFileTree(
      [
        makePage('a/1.jpg', { archiveId: 'arc1' }),
        makePage('b/2.jpg', { archiveId: 'arc2' }),
      ],
      t
    );
    expect(tree.nodes.map((node) => node.name)).toEqual(['arc1', 'arc2']);
    expect(tree.pageAncestors[0]).toEqual(['arc1', 'arc1/a']);
    expect(tree.pageAncestors[1]).toEqual(['arc2', 'arc2/b']);
  });

  it('uses the translated fallback filename when path is missing', () => {
    const page: PageInfo = { id: 'p1', path: '', type: 'image' };
    const tree = buildReaderSidebarFileTree([page], t);
    expect(tree.nodes[0]?.kind).toBe('file');
    expect(tree.nodes[0]?.name).toBe('Page 1');
  });
});
