import { describe, expect, it } from 'vitest';
import {
  applyBatchSummary,
  buildTagClickQuery,
  buildTagReverseMap,
  buildTankoubonMemberPayload,
  computeProgressPercent,
  deriveTankoubonEditFormState,
  displayTagText,
  extractTankoubonMemberIds,
  filterAvailableArchiveItems,
  filterTankoubonArchives,
  mergeTags,
  normalizeTankoubonMetadata,
  parseMetadataAssetId,
  parseRpcSelectRequest,
  resolveCanonicalTag,
  resolveInitialArchiveViewMode,
} from './tankoubon-page-utils';
import type { Archive } from '@/types/archive';
import type { TankoubonMetadata } from '@/types/tankoubon';

const makeArchive = (id: string, patch: Partial<Archive> = {}): Archive =>
  ({
    arcid: id,
    title: id,
    filename: id,
    description: '',
    tags: '',
    pagecount: 0,
    progress: 0,
    isnew: false,
    archivetype: 'zip',
    lastreadtime: 0,
    size: 0,
    ...patch,
  }) as Archive;

describe('resolveInitialArchiveViewMode', () => {
  it('prefers stored mode and falls back to viewport default', () => {
    expect(resolveInitialArchiveViewMode('list', false)).toBe('list');
    expect(resolveInitialArchiveViewMode('grid', true)).toBe('grid');
    expect(resolveInitialArchiveViewMode(null, true)).toBe('list');
    expect(resolveInitialArchiveViewMode('bogus', false)).toBe('grid');
  });
});

describe('parseRpcSelectRequest', () => {
  it('parses valid requests and rejects malformed payloads', () => {
    const request = {
      request_id: 'r1',
      title: 'Pick',
      options: [{ index: 0, label: 'A' }],
    };
    expect(parseRpcSelectRequest(`[RPC_SELECT]${JSON.stringify(request)}`)).toEqual(request);
    expect(parseRpcSelectRequest('[RPC_SELECT]{')).toBeNull();
    expect(parseRpcSelectRequest('[RPC_SELECT]{"request_id":"r1","options":[]}')).toBeNull();
    expect(parseRpcSelectRequest('plain')).toBeNull();
    expect(parseRpcSelectRequest('')).toBeNull();
  });
});

describe('normalizeTankoubonMetadata', () => {
  it('fills defaults and trims tags', () => {
    const normalized = normalizeTankoubonMetadata(
      {
        tankoubon_id: '',
        title: undefined as unknown as string,
        description: undefined as unknown as string,
        tags: [' a:1 ', '', 'b:2'] as unknown as string[],
        children: undefined as unknown as TankoubonMetadata['children'],
      },
      'tb-1'
    );
    expect(normalized.tankoubon_id).toBe('tb-1');
    expect(normalized.title).toBe('');
    expect(normalized.description).toBe('');
    expect(normalized.tags).toEqual(['a:1', 'b:2']);
    expect(normalized.children).toEqual([]);
    expect(normalized.archive_count).toBe(0);
  });
});

describe('deriveTankoubonEditFormState', () => {
  it('maps metadata fields and asset ids', () => {
    const state = deriveTankoubonEditFormState(
      {
        tankoubon_id: 'tb1',
        title: 'Collection',
        description: 'Desc',
        tags: ['ns:value'],
        children: [],
        assets: { cover: 12, backdrop: 34, clearlogo: 56 },
      },
      (tag) => `canonical:${tag}`
    );
    expect(state).toEqual({
      name: 'Collection',
      summary: 'Desc',
      tags: ['canonical:ns:value'],
      assetCoverId: '12',
      assetBackdropId: '34',
      assetClearlogoId: '56',
    });
  });
});

describe('filterTankoubonArchives', () => {
  it('matches title and tags case-insensitively', () => {
    const items = [
      makeArchive('a', { title: 'Alpha', tags: 'genre:Action' }),
      makeArchive('b', { title: 'Beta', tags: 'x' }),
    ];
    expect(filterTankoubonArchives(items, '')).toHaveLength(2);
    expect(filterTankoubonArchives(items, ' ALP ').map((item) => item.arcid)).toEqual(['a']);
    expect(filterTankoubonArchives(items, 'action').map((item) => item.arcid)).toEqual(['a']);
    expect(filterTankoubonArchives(items, 'missing')).toEqual([]);
  });
});

describe('member id helpers', () => {
  it('extracts trimmed ids and filters existing members', () => {
    const ids = extractTankoubonMemberIds([
      { entity_id: ' a ' },
      { entity_id: '' },
      {},
    ]);
    expect(ids).toEqual(['a']);
    const filtered = filterAvailableArchiveItems(
      [makeArchive('a'), makeArchive('b'), null, { title: 'no-id' }],
      ids
    );
    expect(filtered.map((item) => item.arcid)).toEqual(['b']);
  });
});

describe('tag helpers', () => {
  it('builds reverse map and canonicalizes tags', () => {
    const reverse = buildTagReverseMap({
      'genre:Action': '动作',
      '作者': 'Author',
      'empty:key': '  ',
    });
    expect(reverse).toEqual({
      'genre:动作': 'genre:Action',
      'Author': '作者',
    });
    expect(resolveCanonicalTag('genre:动作', reverse)).toBe('genre:Action');
    expect(resolveCanonicalTag(' raw ', reverse)).toBe('raw');
    expect(displayTagText('genre:Action')).toBe('Action');
    expect(displayTagText('plain')).toBe('plain');
    expect(displayTagText('')).toBe('');
  });

  it('builds exact search queries', () => {
    const reverse = buildTagReverseMap({ 'genre:Action': '动作' });
    expect(buildTagClickQuery('genre:动作', reverse)).toBe('genre:Action$');
    expect(buildTagClickQuery('plain', reverse)).toBe('plain$');
    expect(buildTagClickQuery('plain$', reverse)).toBe('plain$');
    expect(buildTagClickQuery('', reverse)).toBe('');
  });
});

describe('batch edit helpers', () => {
  it('merges tags while preserving order', () => {
    expect(mergeTags(['a', ' b '], ['b', 'c'], ['a'])).toEqual(['b', 'c']);
    expect(mergeTags(['a'], [], ['a'])).toEqual([]);
  });

  it('applies summary modes', () => {
    expect(applyBatchSummary('old', 'clear', 'new')).toBe('');
    expect(applyBatchSummary('old', 'replace', ' new ')).toBe('new');
    expect(applyBatchSummary('old', 'append', 'new')).toBe('old\nnew');
    expect(applyBatchSummary('', 'append', 'new')).toBe('new');
  });

  it('computes bounded progress percent', () => {
    expect(computeProgressPercent(50, 200)).toBe(25);
    expect(computeProgressPercent(0, 200)).toBe(0);
    expect(computeProgressPercent(300, 200)).toBe(100);
    expect(computeProgressPercent(10, 0)).toBe(0);
  });
});

describe('member payload helpers', () => {
  it('parses positive asset ids only', () => {
    expect(parseMetadataAssetId('12.9')).toBe(12);
    expect(parseMetadataAssetId('0')).toBeUndefined();
    expect(parseMetadataAssetId('abc')).toBeUndefined();
  });

  it('normalizes tags and builds member payloads', () => {
    const payload = buildTankoubonMemberPayload(
      {
        entity_id: 'arc1',
        title: 'Title',
        description: 'Desc',
        tags: ['a', ' b ', ''],
        cover: 'cover-ref',
      },
      { includeChildren: true }
    );
    expect(payload.title).toBe('Title');
    expect(payload.type).toBe(0);
    expect(payload.tags).toEqual(['a', 'b']);
    expect(payload.entity_type).toBe('archive');
    expect(payload.children).toEqual([]);
    expect(payload.assets).toBeDefined();
  });

  it('keeps omitted member fields absent instead of sending empty overrides', () => {
    const payload = buildTankoubonMemberPayload({
      entity_id: 'arc1',
      entity_type: 'archive',
      volume_no: 1,
      order_index: 1,
    });
    expect('title' in payload).toBe(false);
    expect('description' in payload).toBe(false);
    expect('tags' in payload).toBe(false);
    expect('assets' in payload).toBe(false);
    expect(payload).toMatchObject({
      entity_id: 'arc1',
      entity_type: 'archive',
      volume_no: 1,
      order_index: 1,
    });
  });
});
