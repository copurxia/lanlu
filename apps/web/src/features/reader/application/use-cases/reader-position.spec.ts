import { describe, expect, it } from 'vitest';
import { computeProgressPage } from './compute-progress-page';
import { resolveReaderInitialPage } from './resolve-reader-initial-page';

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
});
