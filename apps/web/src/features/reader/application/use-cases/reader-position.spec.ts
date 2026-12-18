import { describe, expect, it } from 'vitest';
import { computeProgressPage } from './compute-progress-page';
import { resolveReaderInitialPage } from './resolve-reader-initial-page';
import { buildReaderPath } from '@/lib/utils/reader';

function resolve(progressIndex: number, doublePageMode: boolean, splitCoverMode: boolean) {
  return resolveReaderInitialPage({
    pageParam: String(progressIndex + 1),
    pagesLength: 10,
    doublePageMode,
    splitCoverMode,
    initialPageType: 'image',
  }).initialPage;
}

describe('computeProgressPage', () => {
  it('reports the right-most page in double-page spreads', () => {
    expect(
      computeProgressPage({
        currentPage: 0,
        pagesLength: 10,
        doublePageMode: true,
        splitCoverMode: false,
        currentItemType: 'image',
      })
    ).toBe(1);
    expect(
      computeProgressPage({
        currentPage: 4,
        pagesLength: 10,
        doublePageMode: true,
        splitCoverMode: false,
        currentItemType: 'image',
      })
    ).toBe(5);
    expect(
      computeProgressPage({
        currentPage: 9,
        pagesLength: 10,
        doublePageMode: true,
        splitCoverMode: false,
        currentItemType: 'image',
      })
    ).toBe(9);
  });

  it('maps split-cover display indexes to single-page progress', () => {
    expect(
      computeProgressPage({
        currentPage: 0,
        pagesLength: 10,
        doublePageMode: true,
        splitCoverMode: true,
        currentItemType: 'image',
      })
    ).toBe(0);
    expect(
      computeProgressPage({
        currentPage: 1,
        pagesLength: 10,
        doublePageMode: true,
        splitCoverMode: true,
        currentItemType: 'image',
      })
    ).toBe(2);
    expect(
      computeProgressPage({
        currentPage: 3,
        pagesLength: 10,
        doublePageMode: true,
        splitCoverMode: true,
        currentItemType: 'image',
      })
    ).toBe(4);
  });

  it('does not adjust html pages', () => {
    expect(
      computeProgressPage({
        currentPage: 3,
        pagesLength: 10,
        doublePageMode: true,
        splitCoverMode: true,
        currentItemType: 'html',
      })
    ).toBe(3);
  });
});

describe('resolveReaderInitialPage', () => {
  it('snaps double-page progress to the spread start', () => {
    expect(resolve(1, true, false)).toBe(0);
    expect(resolve(2, true, false)).toBe(2);
    expect(resolve(3, true, false)).toBe(2);
  });

  it('round-trips split-cover progress', () => {
    for (const displayPage of [0, 1, 3, 5, 7]) {
      const progress = computeProgressPage({
        currentPage: displayPage,
        pagesLength: 10,
        doublePageMode: true,
        splitCoverMode: true,
        currentItemType: 'image',
      });
      expect(resolve(progress, true, true)).toBe(displayPage);
    }
  });

  it('round-trips regular double-page progress', () => {
    for (const displayPage of [0, 2, 4, 6]) {
      const progress = computeProgressPage({
        currentPage: displayPage,
        pagesLength: 10,
        doublePageMode: true,
        splitCoverMode: false,
        currentItemType: 'image',
      });
      expect(resolve(progress, true, false)).toBe(displayPage);
    }
  });

  it('ignores invalid, zero and negative page params', () => {
    for (const pageParam of [null, undefined, '', 'abc', '0', '-3']) {
      expect(
        resolveReaderInitialPage({
          pageParam,
          pagesLength: 10,
          doublePageMode: false,
          splitCoverMode: false,
          initialPageType: 'image',
        })
      ).toEqual({
        initialPage: 0,
        pendingUrlPageRaw: null,
        pendingUrlPageIndex: null,
        pendingWebtoonScrollEdge: null,
      });
    }
  });

  it('uses the leading integer of a decimal page param', () => {
    expect(
      resolveReaderInitialPage({
        pageParam: '3.9',
        pagesLength: 10,
        doublePageMode: false,
        splitCoverMode: false,
        initialPageType: 'image',
      })
    ).toEqual({
      initialPage: 2,
      pendingUrlPageRaw: 3,
      pendingUrlPageIndex: 2,
      pendingWebtoonScrollEdge: null,
    });
  });

  it('clamps out-of-range pages to the last page and requests bottom scroll', () => {
    expect(
      resolveReaderInitialPage({
        pageParam: '25',
        pagesLength: 10,
        doublePageMode: false,
        splitCoverMode: false,
        initialPageType: 'image',
      })
    ).toEqual({
      initialPage: 9,
      pendingUrlPageRaw: 25,
      pendingUrlPageIndex: 24,
      pendingWebtoonScrollEdge: 'bottom',
    });
    expect(
      resolveReaderInitialPage({
        pageParam: '1',
        pagesLength: 0,
        doublePageMode: false,
        splitCoverMode: false,
        initialPageType: 'image',
      })
    ).toEqual({
      initialPage: 0,
      pendingUrlPageRaw: 1,
      pendingUrlPageIndex: 0,
      pendingWebtoonScrollEdge: 'bottom',
    });
  });
});

describe('buildReaderPath', () => {
  it('omits non-positive or invalid pages and truncates fractions', () => {
    expect(buildReaderPath('')).toBe('/reader');
    expect(buildReaderPath('a1')).toBe('/reader?id=a1');
    expect(buildReaderPath('a1', 0)).toBe('/reader?id=a1');
    expect(buildReaderPath('a1', -4)).toBe('/reader?id=a1');
    expect(buildReaderPath('a1', Number.NaN)).toBe('/reader?id=a1');
    expect(buildReaderPath('a1', Number.POSITIVE_INFINITY)).toBe('/reader?id=a1');
    expect(buildReaderPath('a1', 3.9)).toBe('/reader?id=a1&page=3');
  });

  it('encodes the tankoubon parameter', () => {
    expect(buildReaderPath(' source:abc ', 2, 'tank/1 & two')).toBe(
      '/reader?id=source:abc&page=2&tankoubon=tank%2F1%20%26%20two'
    );
  });
});
