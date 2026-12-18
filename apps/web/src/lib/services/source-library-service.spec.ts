import { describe, expect, it, vi } from 'vitest';

const getMock = vi.fn();
const postMock = vi.fn();
const deleteMock = vi.fn();

vi.mock('../api', () => ({
  apiClient: {
    get: (...args: unknown[]) => getMock(...args),
    post: (...args: unknown[]) => postMock(...args),
    delete: (...args: unknown[]) => deleteMock(...args),
  },
}));

import { sourceLibraryItemToArchive } from './source-library-service';

describe('SourceLibraryService helpers', () => {
  it('converts library items into archive cards with source cover fallback', () => {
    const archive = sourceLibraryItemToArchive({
      id: 1,
      source_id: 'source:demo:item-1',
      source_namespace: 'demo',
      remote_id: 'item-1',
      kind: 'archive',
      category_id: 3,
      title: 'Demo Title',
      description: 'Demo description',
      tags: ['sci-fi', 'adventure'],
      cover: 'https://example.test/cover.webp',
      page_count: 12,
      progress: 4,
      isnew: false,
      isfavorite: true,
    });
    expect(archive.arcid).toBe('source:demo:item-1');
    expect(archive.tags).toBe('sci-fi, adventure');
    expect(archive.cover_url).toBe('https://example.test/cover.webp');
    expect(archive.pagecount).toBe(12);
    expect(archive.progress).toBe(4);
    expect(archive.isnew).toBe(false);
    expect(archive.isfavorite).toBe(true);
  });
});
