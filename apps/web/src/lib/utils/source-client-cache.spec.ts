import { afterEach, describe, expect, it, vi } from 'vitest';
import {
  buildStableCacheKey,
  clearAllClientCache,
  clearClientCachePrefix,
  readClientCache,
  removeClientCache,
  writeClientCache,
} from './source-client-cache';

describe('source client cache', () => {
  afterEach(() => {
    clearAllClientCache();
    if (typeof window !== 'undefined') {
      window.sessionStorage.clear();
    }
  });

  it('stores and reads values with a stable cache key', () => {
    const keyA = buildStableCacheKey({ b: 2, a: { d: 4, c: 3 } });
    const keyB = buildStableCacheKey({ a: { c: 3, d: 4 }, b: 2 });
    expect(keyA).toBe(keyB);

    writeClientCache(keyA, { items: [1, 2] }, 60_000);
    expect(readClientCache<{ items: number[] }>(keyA)).toEqual({ items: [1, 2] });
  });

  it('expires entries and supports prefix invalidation', () => {
    vi.useFakeTimers({ toFake: ['Date'] });
    vi.setSystemTime(new Date('2026-01-01T00:00:00.000Z'));
    try {
      writeClientCache('test:expired', 'old', 1);
      expect(readClientCache<string>('test:expired')).toBe('old');

      vi.setSystemTime(Date.now() + 10_000);
      expect(readClientCache<string>('test:expired')).toBeUndefined();

      writeClientCache('prefix:a', 1, 60_000);
      writeClientCache('prefix:b', 2, 60_000);
      writeClientCache('other:c', 3, 60_000);
      clearClientCachePrefix('prefix:');
      expect(readClientCache<number>('prefix:a')).toBeUndefined();
      expect(readClientCache<number>('prefix:b')).toBeUndefined();
      expect(readClientCache<number>('other:c')).toBe(3);
      removeClientCache('other:c');
      expect(readClientCache<number>('other:c')).toBeUndefined();
    } finally {
      vi.useRealTimers();
    }
  });
});
