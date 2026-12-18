import { describe, expect, it } from 'vitest';
import {
  getArchiveAssetId,
  normalizeArchiveAssets,
  normalizeArchivePayload,
  resolveArchiveAssetUrl,
} from './archive-assets';

describe('archive-assets normalization', () => {
  it('normalizes object assets with numeric strings and API asset paths', () => {
    expect(
      normalizeArchiveAssets({
        cover: '9',
        backdrop: '/api/assets/12',
        clearlogo: ' 7 ',
        invalid: 'not-an-asset',
      })
    ).toEqual({ cover: 9, backdrop: 12, clearlogo: 7 });
  });

  it('normalizes metadata array assets used by metadata and recommendation payloads', () => {
    expect(
      normalizeArchiveAssets([
        { key: 'Cover', value: 13 },
        { key: 'backdrop', value: '/api/assets/14' },
        { key: 'bad', value: 'https://example.com/cover.jpg' },
      ])
    ).toEqual({ cover: 13, backdrop: 14 });

    const payload = normalizeArchivePayload({
      arcid: 'a1',
      assets: [{ key: 'cover', value: 21 }],
    });
    expect(payload.assets).toEqual({ cover: 21 });
  });

  it('resolves cover ids from normalized, array and string fallback fields', () => {
    expect(getArchiveAssetId({ assets: { cover: 6 } }, 'cover')).toBe(6);
    expect(getArchiveAssetId({ assets: [{ key: 'cover', value: 9 }] }, 'cover')).toBe(9);
    expect(getArchiveAssetId({ assets: {}, cover: '/api/assets/15' }, 'cover')).toBe(15);
    expect(getArchiveAssetId({ assets: {}, cover: '16' }, 'cover')).toBe(16);
    expect(getArchiveAssetId({ assets: {}, cover: 'https://example.com/cover.jpg' }, 'cover')).toBeUndefined();
  });

  it('builds cover URLs for numeric ids and passes through string URLs', () => {
    expect(resolveArchiveAssetUrl({ assets: [{ key: 'cover', value: 9 }] }, 'cover')).toBe('/api/assets/9');
    expect(
      resolveArchiveAssetUrl({ assets: {} }, 'cover', 'https://cdn.example.com/cover.jpg')
    ).toBe('https://cdn.example.com/cover.jpg');
  });
});
