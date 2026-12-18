import { afterEach, describe, expect, it } from 'vitest';
import type { SourceItem } from '@/lib/services/source-plugin-service';
import type { ArchiveMetadata } from '@/types/archive';
import {
  buildMetadataFromSourceItem,
  clearSourceSnapshotCache,
  getSourceMetadataSnapshot,
  getSourceSnapshot,
  mergeMetadataWithSourceSnapshot,
  saveSourceMetadataSnapshot,
  saveSourceSnapshots,
  sourceIdFromSourceItem,
} from './source-snapshot-cache';

const item: SourceItem = {
  source_namespace: 'nhsource',
  remote_id: '706912',
  kind: 'archive',
  title: 'Example Title',
  description: 'Example description',
  tags: ['tag-a', 'tag-b'],
  cover: 'https://example.test/cover.webp',
  page_count: 33,
};

describe('source snapshot cache', () => {
  afterEach(() => {
    clearSourceSnapshotCache();
  });

  it('stores list snapshots and builds initial metadata', () => {
    saveSourceSnapshots([item]);
    const sourceId = sourceIdFromSourceItem(item);
    expect(getSourceSnapshot(sourceId)?.title).toBe('Example Title');

    const metadata = buildMetadataFromSourceItem(item);
    expect(metadata.arcid).toBe(sourceId);
    expect(metadata.cover_url).toBe('https://example.test/cover.webp');
    expect(metadata.pagecount).toBe(33);
    expect(metadata.tags).toEqual(['tag-a', 'tag-b']);
  });

  it('merges server metadata with snapshot fallbacks and keeps lite metadata cache', () => {
    saveSourceSnapshots([item]);
    const sourceId = sourceIdFromSourceItem(item);
    const serverMetadata: ArchiveMetadata = {
      arcid: sourceId,
      title: 'Server Title',
      description: '',
      tags: [],
      assets: {},
      pagecount: 0,
      cover_url: undefined,
      children: [{ entity_type: 'page', entity_id: sourceId + '#page:1', title: '1', path: '1' }],
    };
    const merged = mergeMetadataWithSourceSnapshot(sourceId, serverMetadata);
    expect(merged.title).toBe('Server Title');
    expect(merged.description).toBe('Example description');
    expect(merged.tags).toEqual(['tag-a', 'tag-b']);
    expect(merged.pagecount).toBe(33);
    expect(merged.cover_url).toBe('https://example.test/cover.webp');

    saveSourceMetadataSnapshot(merged);
    const cached = getSourceMetadataSnapshot(sourceId);
    expect(cached?.title).toBe('Server Title');
    expect(cached?.children).toEqual([]);
  });
});
