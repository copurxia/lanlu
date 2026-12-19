import { afterEach, describe, expect, it, vi } from 'vitest';
import { cleanup, render } from '@solidjs/testing-library';
import { createSignal, flush } from 'solid-js';
import { ReaderPreloadArea } from './ReaderPreloadArea';
import type { PageInfo } from '@/lib/services/archive-service';

afterEach(() => {
  cleanup();
  vi.unstubAllGlobals();
});

const makePage = (path: string, url: string): PageInfo =>
  ({
    id: path,
    path,
    type: 'image',
    defaultSource: { id: `src-${path}`, path, url, type: 'image' },
    sources: [{ id: `src-${path}`, path, url, type: 'image' }],
    metadata: {},
  }) as PageInfo;

describe('ReaderPreloadArea', () => {
  it('does not restart prefetch when cachedPages updates with the same resolved URL', () => {
    const pending = new Promise<never>(() => {});
    const fetchMock = vi.fn(() => pending);
    vi.stubGlobal('fetch', fetchMock);

    const pages = [
      makePage('1', '/api/page/1'),
      makePage('2', '/api/page/2'),
      makePage('3', '/api/page/3'),
    ];
    const [imagesLoading, setImagesLoading] = createSignal(new Set<number>([1]));
    const [cachedPages, setCachedPages] = createSignal<string[]>([]);

    const { container } = render(() => (
      <ReaderPreloadArea
        enabled
        imagesLoading={imagesLoading()}
        currentPage={0}
        doublePageMode={false}
        pages={pages}
        cachedPages={cachedPages()}
        onLoaded={() => {}}
        onError={() => {}}
        onCacheImage={() => {}}
      />
    ));

    expect(container.querySelector('.hidden')).not.toBeNull();
    expect(fetchMock).toHaveBeenCalledTimes(1);
    expect(fetchMock).toHaveBeenCalledWith('/api/page/2', expect.objectContaining({ credentials: 'include' }));

    // Simulate another page finishing and updating cachedPages with a new array.
    setCachedPages(['/api/page/1']);
    flush();
    expect(fetchMock).toHaveBeenCalledTimes(1);

    // Same URL for the prefetched page must not restart the in-flight fetch.
    setCachedPages(['/api/page/1', '/api/page/2']);
    flush();
    expect(fetchMock).toHaveBeenCalledTimes(1);

    // Adding a newly desired page starts exactly one additional prefetch.
    setImagesLoading(new Set<number>([1, 2]));
    flush();
    expect(fetchMock).toHaveBeenCalledTimes(2);
    expect(fetchMock).toHaveBeenLastCalledWith('/api/page/3', expect.objectContaining({ credentials: 'include' }));
  });

  it('falls back to cached page URL when source page has no direct url', () => {
    const pending = new Promise<never>(() => {});
    const fetchMock = vi.fn(() => pending);
    vi.stubGlobal('fetch', fetchMock);

    const pages = [makePage('1', ''), makePage('2', '')];
    const [cachedPages, setCachedPages] = createSignal<string[]>([]);

    render(() => (
      <ReaderPreloadArea
        enabled
        imagesLoading={new Set<number>([1])}
        currentPage={0}
        doublePageMode={false}
        pages={pages}
        cachedPages={cachedPages()}
        onLoaded={() => {}}
        onError={() => {}}
        onCacheImage={() => {}}
      />
    ));

    expect(fetchMock).not.toHaveBeenCalled();

    setCachedPages([undefined as unknown as string, '/api/resolved/2']);
    flush();
    expect(fetchMock).toHaveBeenCalledTimes(1);
    expect(fetchMock).toHaveBeenCalledWith('/api/resolved/2', expect.objectContaining({ credentials: 'include' }));
  });
});
