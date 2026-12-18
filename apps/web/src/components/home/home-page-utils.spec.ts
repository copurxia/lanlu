import { describe, expect, it } from 'vitest';
import {
  buildHomeUrl,
  computeHomeSkeletonMetrics,
  isAbortLikeError,
  mergeHomeArchiveItems,
  resolveHomeViewSurface,
} from './home-page-utils';
import type { Archive } from '@/types/archive';
import type { Tankoubon } from '@/types/tankoubon';

describe('resolveHomeViewSurface', () => {
  it('maps category-rows landing and feed modes', () => {
    expect(resolveHomeViewSurface('category-rows', true)).toBe('home-category-rows');
    expect(resolveHomeViewSurface('category-rows', false)).toBe('archive-feed-paged');
    expect(resolveHomeViewSurface('masonry', true)).toBe('archive-feed-continuous');
    expect(resolveHomeViewSurface('tweet', false)).toBe('archive-feed-continuous');
    expect(resolveHomeViewSurface('list', true)).toBe('archive-feed-paged');
  });
});

describe('isAbortLikeError', () => {
  it('recognizes abort/cancel shapes', () => {
    expect(isAbortLikeError({ name: 'AbortError' })).toBe(true);
    expect(isAbortLikeError({ code: 'ERR_CANCELED' })).toBe(true);
    expect(isAbortLikeError({ message: 'canceled' })).toBe(true);
    expect(isAbortLikeError(new Error('boom'))).toBe(false);
    expect(isAbortLikeError(null)).toBe(false);
  });
});

describe('mergeHomeArchiveItems', () => {
  it('appends only unseen archive and tankoubon keys', () => {
    const archive = (id: string) => ({ arcid: id }) as Archive;
    const tankoubon = (id: number) => ({ tankoubon_id: id }) as unknown as Tankoubon;
    const merged = mergeHomeArchiveItems(
      [archive('a1'), tankoubon(1)],
      [archive('a1'), archive('a2'), tankoubon(1), tankoubon(2)]
    );
    expect(merged).toHaveLength(4);
    expect(merged.map((item) => ('tankoubon_id' in item ? `t:${item.tankoubon_id}` : `a:${item.arcid}`))).toEqual([
      'a:a1',
      't:1',
      'a:a2',
      't:2',
    ]);
  });
});

describe('buildHomeUrl', () => {
  const base = {
    query: '',
    sortBy: 'created_at',
    sortOrder: 'desc',
    newonly: false,
    untaggedonly: false,
    favoriteonly: false,
    dateFrom: '',
    dateTo: '',
    groupByTanks: true,
    categoryId: 'all',
    page: 0,
    continuous: false,
  };

  it('omits default params and returns root path', () => {
    expect(buildHomeUrl(base)).toBe('/?groupby_tanks=true');
  });

  it('serializes filters, category override and paging', () => {
    expect(
      buildHomeUrl(
        {
          ...base,
          sortBy: 'title',
          sortOrder: 'asc',
          newonly: true,
          favoriteonly: true,
          dateFrom: '2024-01-01',
          dateTo: '2024-12-31',
          groupByTanks: false,
          categoryId: '2',
          page: 3,
        }
      )
    ).toBe('/?sortby=title&order=asc&newonly=true&favoriteonly=true&date_from=2024-01-01&date_to=2024-12-31&category_id=2&groupby_tanks=false&page=3');

    expect(buildHomeUrl({ ...base, query: 'abc', categoryId: '2' }, '9')).toBe(
      '/?q=abc&groupby_tanks=true'
    );
    expect(buildHomeUrl({ ...base, page: 2, continuous: true })).toBe('/?groupby_tanks=true');
    expect(buildHomeUrl(base, '5')).toBe('/?category_id=5&groupby_tanks=true');
  });
});

describe('computeHomeSkeletonMetrics', () => {
  it('derives consistent pixel metrics', () => {
    const metrics = computeHomeSkeletonMetrics(1280);
    expect(metrics.skeletonRowHeight).toBeGreaterThan(52);
    expect(metrics.categoryRowPlaceholderMinHeight).toBe(`${40 + metrics.skeletonRowHeight}px`);
    expect(metrics.categoryRowsPlaceholderMinHeight).toBe(`${3 * (40 + metrics.skeletonRowHeight + 24)}px`);
    expect(metrics.randomRecommendationsPlaceholderMinHeight).toBe(`${56 + metrics.skeletonRowHeight}px`);
  });
});
