import { beforeEach, describe, expect, it, vi } from 'vitest';
import { isChunkLoadError, loadChunkWithRecovery, recoverFromChunkLoadError } from './chunk-load-recovery';

describe('chunk load recovery', () => {
  beforeEach(() => {
    window.sessionStorage.clear();
  });

  it('recognizes dynamic import failures across browsers', () => {
    expect(
      isChunkLoadError(new TypeError('Failed to fetch dynamically imported module: /assets/page-old.js'))
    ).toBe(true);
    expect(isChunkLoadError(new TypeError('error loading dynamically imported module'))).toBe(true);
    expect(isChunkLoadError(new TypeError('Importing a module script failed.'))).toBe(true);
    expect(isChunkLoadError(new Error('Unable to preload CSS for /assets/old.css'))).toBe(true);
    expect(isChunkLoadError({ name: 'ChunkLoadError', message: 'Loading chunk 1 failed' })).toBe(true);
    expect(isChunkLoadError(new Error('Network request failed'))).toBe(false);
    expect(isChunkLoadError(null)).toBe(false);
  });

  it('returns the loaded module and rethrows unrelated errors', async () => {
    const loaded = await loadChunkWithRecovery(async () => ({ value: 42 }));
    expect(loaded).toEqual({ value: 42 });

    const failure = new Error('regular failure');
    await expect(loadChunkWithRecovery(async () => { throw failure; })).rejects.toBe(failure);
  });

  it('reloads once for a missing chunk and records the reload time', () => {
    const reload = vi.fn();
    const error = new TypeError('Failed to fetch dynamically imported module: /assets/page-old.js');
    expect(recoverFromChunkLoadError(error, { now: 200_000, reload })).toBe(true);
    expect(reload).toHaveBeenCalledTimes(1);
    expect(window.sessionStorage.getItem('lanlu:chunk-reload-at')).toBe('200000');

    expect(recoverFromChunkLoadError(error, { now: 201_000, reload })).toBe(true);
    expect(reload).toHaveBeenCalledTimes(1);
  });

  it('does not loop when a reload just failed within the cooldown window', async () => {
    vi.resetModules();
    const fresh = await import('./chunk-load-recovery');
    window.sessionStorage.setItem('lanlu:chunk-reload-at', '200000');
    const reload = vi.fn();
    const error = new TypeError('Failed to fetch dynamically imported module: /assets/page-old.js');
    expect(fresh.recoverFromChunkLoadError(error, { now: 205_000, reload })).toBe(false);
    expect(reload).not.toHaveBeenCalled();
  });
});
