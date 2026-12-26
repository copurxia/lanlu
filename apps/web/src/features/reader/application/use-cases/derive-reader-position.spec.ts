import { describe, expect, it } from 'vitest';
import { deriveReaderPosition } from './derive-reader-position';

function makePosition(currentPage: number) {
  const streamPages = [
    { type: 'image', archiveId: 'a', streamSegmentIndex: 0, streamLocalPage: 0, streamRealPage: 0 },
    { type: 'image', archiveId: 'a', streamSegmentIndex: 0, streamLocalPage: 1, streamRealPage: 1 },
    { type: 'virtual-end', archiveId: 'a', streamSegmentIndex: 0 },
  ];
  return deriveReaderPosition({
    currentPage,
    pages: [{ type: 'image' }, { type: 'image' }] as any,
    streamPages: streamPages as any,
    effectiveSegments: [{ archiveId: 'a', start: 0, count: 2, title: '' }],
    sourceArchiveId: 'a',
    readingMode: 'single-ltr',
    doublePageMode: false,
    seamlessEnabled: false,
  });
}

describe('deriveReaderPosition', () => {
  it('excludes the synthetic collection end page from the page count', () => {
    const first = makePosition(0);
    expect(first.sliderCurrentPage).toBe(0);
    expect(first.sliderTotalPages).toBe(2);

    const end = makePosition(2);
    expect(end.isCollectionEndPage).toBe(true);
    expect(end.sliderCurrentPage).toBe(1);
    expect(end.sliderTotalPages).toBe(2);
  });
});
