import { describe, expect, it } from 'vitest';
import {
  buildMetadataCacheKey,
  computeOverallDownloadProgress,
  extractPathFromPageUrl,
  getLyricsAttachments,
  getPageAttachments,
  getPageDefaultSource,
  getPageDisplayMetadata,
  getPageDisplayTitle,
  getPageMediaType,
  getPagePath,
  getPagePrimaryKey,
  getPageSource,
  getPreferredLyricsAttachment,
  getResolvedPageUrl,
  getSubtitleAttachments,
  isCacheEntryFresh,
  normalizeArchivePage,
  normalizeArchivePages,
  normalizeMixedSearchItems,
  normalizePageAttachments,
  normalizePageMetadata,
  normalizeSearchResponsePayload,
  parseCallbackTaskId,
  parseDownloadTaskOutput,
  parseProgressUpdateResponse,
} from './archive-service-utils';
import type { MetadataPageAttachment } from '@/types/archive';

const tokenUrl = (url: string) => `/tok${url}`;

describe('extractPathFromPageUrl', () => {
  it('reads path from query or fallback marker', () => {
    expect(extractPathFromPageUrl('/api/page?p=1&path=a%2Fb.jpg', 'http://x')).toBe('a/b.jpg');
    expect(extractPathFromPageUrl('https://host/x?path=a%20b&z=1')).toBe('a b');
    expect(extractPathFromPageUrl('path=raw%2Fpath')).toBe('raw/path');
    expect(extractPathFromPageUrl('')).toBe('');
    expect(extractPathFromPageUrl('no-marker')).toBe('');
  });
});

describe('normalizePageAttachments', () => {
  it('keeps valid attachments and normalizes fields', () => {
    const result = normalizePageAttachments([
      { slot: ' Lyrics ', name: ' a.lrc ', asset_id: 5, mime_type: ' text/plain ', kind: ' SUB ', language: ' ZH ', order_index: '2.9' },
      { slot: '', name: 'x', asset_id: 1 },
      { slot: 'lyrics', name: '', asset_id: 1 },
      { slot: 'lyrics', name: 'b', asset_id: 0 },
      'bad',
    ]);
    expect(result).toEqual([
      {
        slot: 'lyrics',
        name: 'a.lrc',
        asset_id: 5,
        mime_type: 'text/plain',
        kind: 'sub',
        language: 'zh',
        order_index: 2,
      },
    ]);
    expect(normalizePageAttachments(null)).toBeUndefined();
    expect(normalizePageAttachments([])).toBeUndefined();
  });
});

describe('normalizePageMetadata', () => {
  it('builds thumb URLs and release fields', () => {
    expect(normalizePageMetadata(null, tokenUrl)).toBeUndefined();
    const withAsset = normalizePageMetadata(
      { thumb_asset_id: '9', thumb: 'legacy', release_at: ' 2024 ', extra: 1 },
      tokenUrl
    );
    expect(withAsset).toEqual({
      thumb_asset_id: 9,
      thumb: '/tok/api/assets/9',
      attachments: undefined,
      release_at: '2024',
      extra: 1,
    });
    const legacy = normalizePageMetadata({ thumb: '/legacy.png', release_at: '   ' }, tokenUrl);
    expect(legacy).toMatchObject({ thumb_asset_id: undefined, thumb: '/tok/legacy.png', release_at: undefined });
  });
});

describe('normalizeArchivePage', () => {
  const ctx = {
    archiveId: 'arc-1',
    addTokenToUrl: tokenUrl,
    getPageUrl: (id: string, path: string) => `/api/archives/${id}/page?path=${encodeURIComponent(path)}`,
  };

  it('normalizes sources, default source and metadata', () => {
    const page = normalizeArchivePage(
      {
        id: ' page-1 ',
        group_key: ' group ',
        type: 'html',
        title: ' Chapter ',
        url: '/raw?path=fallback%2Fpage.jpg',
        default_source_index: '5',
        sources: [
          { path: 'a', url: '', type: 'image', title: ' A ', metadata: { title: 'meta-a' } },
          { id: ' src-2 ', path: 'b', url: '/direct/b', type: 'video' },
        ],
        metadata: { title: 'page-meta' },
      },
      ctx
    );
    expect(page.id).toBe('page-1');
    expect(page.groupKey).toBe('group');
    expect(page.type).toBe('html');
    expect(page.title).toBe('Chapter');
    expect(page.defaultSourceIndex).toBe(5);
    expect(page.sourceCount).toBe(2);
    expect(page.sources?.[0]).toMatchObject({
      id: 'a',
      path: 'a',
      url: '/tok/api/archives/arc-1/page?path=a',
      type: 'image',
      title: 'A',
    });
    expect(page.sources?.[1]).toMatchObject({
      id: 'src-2',
      path: 'b',
      url: '/tok/direct/b',
      type: 'video',
    });
    expect(page.defaultSource?.id).toBe('src-2');
    expect(page.metadata?.title).toBe('page-meta');
  });

  it('builds fallback default source and falls back ids', () => {
    const page = normalizeArchivePage(
      { url: '/x?path=p%2Fq.jpg', type: 'audio', title: ' T ', metadata: { description: 'd' } },
      ctx
    );
    expect(page.id).toBe('p/q.jpg');
    expect(page.type).toBe('audio');
    expect(page.title).toBe('T');
    expect(page.sources).toBeUndefined();
    expect(page.defaultSourceIndex).toBe(0);
    expect(page.defaultSource).toMatchObject({
      id: 'p/q.jpg',
      path: 'p/q.jpg',
      url: '/tok/x?path=p%2Fq.jpg',
      type: 'audio',
      title: 'T',
    });
    expect(page.sources).toBeUndefined();
    expect(normalizeArchivePages('bad', ctx)).toEqual([]);
    expect(normalizeArchivePages([{ path: 'a' }], ctx)[0].id).toBe('a');
  });
});

describe('page accessors', () => {
  const attachments: MetadataPageAttachment[] = [
    { slot: 'lyrics', name: 'b.lrc', asset_id: 2, order_index: 2 },
    { slot: 'lyrics', name: 'a.lrc', asset_id: 1, order_index: 1 },
    { slot: 'lyrics', name: 'c.lrc', asset_id: 3, order_index: 1 },
    { slot: 'subtitle', name: 's2.vtt', asset_id: 5, order_index: 1 },
    { slot: 'subtitle', name: 's1.vtt', asset_id: 4, order_index: 0 },
  ];
  const page = {
    id: 'p1',
    path: 'p1.jpg',
    type: 'image' as const,
    title: 'Page',
    defaultSourceIndex: 1,
    sources: [
      { id: 's0', path: 's0.jpg', url: 'u0', type: 'image' as const, title: 'Zero' },
      {
        id: 's1',
        path: 's1.jpg',
        url: 'u1',
        type: 'video' as const,
        title: 'One',
        metadata: { title: 'Meta One', attachments },
      },
    ],
    metadata: { title: 'Page Meta', attachments },
  };

  it('resolves default and indexed sources', () => {
    expect(getPageDefaultSource(null)).toBeUndefined();
    expect(getPageDefaultSource({ sources: [], defaultSourceIndex: 0 })).toBeUndefined();
    expect(getPageDefaultSource(page)?.id).toBe('s1');
    expect(getPageSource(page, 99)?.id).toBe('s1');
    expect(getPageSource(page, -5)?.id).toBe('s0');
    expect(getPageSource(page)?.id).toBe('s1');
    expect(getPageSource(undefined)).toBeUndefined();
    expect(getPagePath(page, 0)).toBe('s0.jpg');
    expect(getPagePath(null, 0)).toBe('');
    expect(getResolvedPageUrl(page, 1)).toBe('u1');
    expect(getResolvedPageUrl(null, 1)).toBe('');
    expect(getPageMediaType(page)).toBe('video');
    expect(getPageMediaType(page, 0)).toBe('image');
    expect(getPageMediaType({ id: 'x', path: 'x', type: 'audio' }, 3)).toBe('audio');
    expect(getPageMediaType(null)).toBe('');
    expect(getPagePrimaryKey(page)).toBe('p1');
    expect(getPagePrimaryKey({ ...page, id: '' })).toBe('s1');
    expect(getPagePrimaryKey({ id: '', sources: [{ id: '', path: 'only-path', url: '', type: 'image' }] })).toBe('only-path');
    expect(getPagePrimaryKey(null)).toBe('');
    expect(getPageDisplayTitle(page)).toBe('Meta One');
    expect(getPageDisplayTitle(page, 0)).toBe('Page Meta');
    expect(
      getPageDisplayTitle({
        id: 'x',
        path: 'x',
        type: 'image',
        sources: [{ id: 's', path: 'p', url: 'u', type: 'image', title: 'Source Only' }],
      })
    ).toBe('Source Only');
    expect(getPageDisplayTitle({ id: 'x', path: 'x', type: 'image', title: 'T' })).toBe('T');
    expect(getPageDisplayMetadata(page, 0)).toEqual(page.metadata);
    expect(getPageDisplayMetadata(page)).toEqual(page.sources[1].metadata);
  });

  it('filters and sorts attachments', () => {
    expect(getPageAttachments({ attachments })).toHaveLength(5);
    expect(getPageAttachments({ attachments }, ' lyrics ')).toHaveLength(3);
    expect(getPageAttachments(null)).toEqual([]);
    expect(getLyricsAttachments({ attachments }).map((a) => a.name)).toEqual(['a.lrc', 'c.lrc', 'b.lrc']);
    expect(getPreferredLyricsAttachment({ attachments })?.name).toBe('a.lrc');
    expect(getPreferredLyricsAttachment(null)).toBeUndefined();
    expect(getSubtitleAttachments({ attachments }).map((a) => a.name)).toEqual(['s1.vtt', 's2.vtt']);
  });
});

describe('search normalization', () => {
  it('normalizes archives and tankoubons', () => {
    const items = normalizeMixedSearchItems([
      {
        arcid: 'a1',
        title: ' T ',
        description: ' D ',
        assets: { cover: '5', bad: 'x' },
      },
      {
        tankoubon_id: 't1',
        title: ' TB ',
        description: ' desc ',
        children: [' a ', '', 5, null],
        assets: { cover: '7' },
      },
      null,
    ]);
    expect(items[0]).toMatchObject({ arcid: 'a1', title: ' T ', description: 'D', assets: { cover: 5 } });
    expect(items[1]).toMatchObject({
      tankoubon_id: 't1',
      title: 'TB',
      description: 'desc',
      children: ['a', '5'],
      assets: { cover: 7 },
    });
    expect(items).toHaveLength(2);
  });

  it('normalizes search payloads and groups', () => {
    const result = normalizeSearchResponsePayload({
      data: [{ arcid: 'a1' }],
      groups: [
        {
          category_id: ' 9 ',
          data: [{ tankoubon_id: 't1', title: 'T' }],
          recordsFiltered: '2',
          recordsTotal: null,
        },
      ],
    });
    expect(result.data).toHaveLength(1);
    expect(result.groups?.[0]).toMatchObject({
      category_id: '9',
      recordsFiltered: 2,
      recordsTotal: 0,
    });
    expect(result.groups?.[0].data).toHaveLength(1);
    expect(normalizeSearchResponsePayload({})).toEqual({ data: [], groups: undefined });
  });
});

describe('task output parsing', () => {
  it('parses archives list and single outputs', () => {
    expect(parseDownloadTaskOutput('', true)).toEqual({ success: true, archives: [] });
    expect(parseDownloadTaskOutput('{', false)).toEqual({ success: false, archives: [] });
    expect(
      parseDownloadTaskOutput(
        JSON.stringify({
          success: 1,
          archives: [{ relative_path: 'a.zip', plugin_relative_path: 'p/a.zip', filename: 'a.zip' }],
        }),
        true
      )
    ).toEqual({
      success: true,
      archives: [{ relativePath: 'a.zip', pluginRelativePath: 'p/a.zip', filename: 'a.zip' }],
    });
    expect(
      parseDownloadTaskOutput(
        JSON.stringify({ success: false, error: 'bad', id: 'x', filename: 'f', relative_path: 'r', plugin_relative_path: 'pr' }),
        true
      )
    ).toEqual({
      success: false,
      id: 'x',
      error: 'bad',
      filename: 'f',
      relativePath: 'r',
      pluginRelativePath: 'pr',
      archives: [],
    });
  });

  it('parses callback task ids', () => {
    expect(parseCallbackTaskId(undefined)).toBeUndefined();
    expect(parseCallbackTaskId('bad')).toBeUndefined();
    expect(parseCallbackTaskId('{}')).toBeUndefined();
    expect(parseCallbackTaskId('{"callback_task_id":12}')).toBe(12);
    expect(parseCallbackTaskId('{"callbackTaskId":"7"}')).toBe(7);
    expect(parseCallbackTaskId('{"callbackTaskId":"x"}')).toBeUndefined();
    expect(parseCallbackTaskId('{"callback_task_id":true}')).toBeUndefined();
  });

  it('parses progress update responses', () => {
    expect(parseProgressUpdateResponse({ operation: 'update_progress', progress: 5, completed: false, success: 1 })).toEqual({
      progress: 5,
      completed: false,
    });
    expect(parseProgressUpdateResponse({ progress: 10, completed: true, success: 1 })).toEqual({
      progress: 10,
      completed: true,
    });
    expect(parseProgressUpdateResponse({ progress: '7.9', completed: 1 })).toEqual({ progress: 7, completed: false });
    expect(parseProgressUpdateResponse({ progress: -3, completed: true })).toEqual({ progress: 0, completed: true });
    expect(parseProgressUpdateResponse(null)).toEqual({ progress: 0, completed: false });
  });

  it('computes overall download progress and cache helpers', () => {
    expect(computeOverallDownloadProgress(0, 50, 2)).toBe(25);
    expect(computeOverallDownloadProgress(1, 100, 2)).toBe(100);
    expect(computeOverallDownloadProgress(0, 50, 0)).toBe(0);
    expect(buildMetadataCacheKey('id')).toBe('id||meta');
    expect(buildMetadataCacheKey('id', 'zh', { includePages: true })).toBe('id|zh|pages');
    expect(isCacheEntryFresh(10, 9)).toBe(true);
    expect(isCacheEntryFresh(10, 10)).toBe(false);
  });
});
