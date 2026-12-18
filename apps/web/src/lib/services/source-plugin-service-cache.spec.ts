import { afterEach, describe, expect, it, vi } from 'vitest';
import { clearAllClientCache } from '@/lib/utils/source-client-cache';

const postMock = vi.fn();
const getMock = vi.fn();

vi.mock('../api', () => ({
  apiClient: {
    post: (...args: unknown[]) => postMock(...args),
    get: (...args: unknown[]) => getMock(...args),
  },
}));

import { SourcePluginService } from './source-plugin-service';

describe('SourcePluginService cache', () => {
  afterEach(() => {
    postMock.mockReset();
    getMock.mockReset();
    clearAllClientCache();
    if (typeof window !== 'undefined') {
      window.sessionStorage.clear();
    }
  });

  it('reuses successful browse results until bypassCache is requested', async () => {
    postMock.mockResolvedValue({
      data: {
        success: true,
        data: {
          items: [
            {
              source_namespace: 'demo',
              remote_id: 'item-1',
              kind: 'archive',
              title: 'Item 1',
              cover: 'https://example.test/1.webp',
              page_count: 3,
            },
          ],
          next_page: 2,
        },
      },
    });

    const first = await SourcePluginService.home('demo', { page: 1 });
    expect(first.success).toBe(true);
    expect(first.data?.items[0]?.title).toBe('Item 1');
    expect(postMock).toHaveBeenCalledTimes(1);

    const second = await SourcePluginService.home('demo', { page: 1 });
    expect(second.success).toBe(true);
    expect(postMock).toHaveBeenCalledTimes(1);

    await SourcePluginService.home('demo', { page: 1 }, { bypassCache: true });
    expect(postMock).toHaveBeenCalledTimes(2);
  });

  it('does not cache failed browse responses', async () => {
    postMock.mockResolvedValue({
      data: { success: false, error: 'remote failed' },
    });

    const first = await SourcePluginService.home('demo', { page: 2 });
    expect(first.success).toBe(false);
    const second = await SourcePluginService.home('demo', { page: 2 });
    expect(second.success).toBe(false);
    expect(postMock).toHaveBeenCalledTimes(2);
  });
});
