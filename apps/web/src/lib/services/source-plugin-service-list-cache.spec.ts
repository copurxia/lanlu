import { afterEach, describe, expect, it, vi } from 'vitest';

const getMock = vi.fn();

vi.mock('../api', () => ({
  apiClient: {
    get: (...args: unknown[]) => getMock(...args),
    post: vi.fn(),
  },
}));

import { SourcePluginService } from './source-plugin-service';

describe('SourcePluginService.listSourcePlugins cache', () => {
  afterEach(() => {
    getMock.mockReset();
    vi.useRealTimers();
  });

  it('dedupes concurrent calls, reuses the TTL cache, and retries after failure', async () => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date('2026-01-01T00:00:00.000Z'));

    let resolveFirst!: (value: unknown) => void;
    getMock.mockImplementationOnce(
      () =>
        new Promise((resolve) => {
          resolveFirst = resolve;
        }),
    );

    const first = SourcePluginService.listSourcePlugins();
    const second = SourcePluginService.listSourcePlugins();
    expect(getMock).toHaveBeenCalledTimes(1);
    expect(getMock).toHaveBeenCalledWith('/api/admin/source-plugins');

    const payload = [{ namespace: 'demo', name: 'Demo' }];
    resolveFirst({ data: payload });
    await expect(Promise.all([first, second])).resolves.toEqual([payload, payload]);

    // Within the 2s TTL no new request is made.
    await expect(SourcePluginService.listSourcePlugins()).resolves.toEqual(payload);
    expect(getMock).toHaveBeenCalledTimes(1);

    // After the TTL expires the next call fetches again; a failure is not cached.
    vi.advanceTimersByTime(2_100);
    getMock.mockRejectedValueOnce(new Error('temporary failure'));
    await expect(SourcePluginService.listSourcePlugins()).rejects.toThrow('temporary failure');
    expect(getMock).toHaveBeenCalledTimes(2);

    getMock.mockResolvedValueOnce({ data: [{ namespace: 'demo2', name: 'Demo 2' }] });
    await expect(SourcePluginService.listSourcePlugins()).resolves.toEqual([
      { namespace: 'demo2', name: 'Demo 2' },
    ]);
    expect(getMock).toHaveBeenCalledTimes(3);
  });
});
