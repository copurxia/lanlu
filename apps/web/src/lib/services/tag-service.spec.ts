import { afterEach, describe, expect, it, vi } from 'vitest';

const getMock = vi.fn();

vi.mock('../api', () => ({
  apiClient: {
    get: (...args: unknown[]) => getMock(...args),
  },
  uploadClient: {},
}));

import { TagService } from './tag-service';

describe('TagService translation request dedupe', () => {
  afterEach(() => {
    getMock.mockReset();
  });

  it('merges concurrent identical requests and retries after completion', async () => {
    let resolveRequest!: (value: unknown) => void;
    getMock.mockImplementationOnce(
      () =>
        new Promise((resolve) => {
          resolveRequest = resolve;
        }),
    );

    const first = TagService.getTranslations('zh', 'arc-1');
    const second = TagService.getTranslations('zh', 'arc-1');
    expect(getMock).toHaveBeenCalledTimes(1);
    expect(getMock).toHaveBeenCalledWith('/api/tags/translations', {
      params: { lang: 'zh', arcid: 'arc-1' },
    });

    resolveRequest({ data: { data: { map: { 'tag:a': 'A' } } } });
    await expect(Promise.all([first, second])).resolves.toEqual([
      { 'tag:a': 'A' },
      { 'tag:a': 'A' },
    ]);

    // In-flight dedupe only; once settled a later call fetches again.
    getMock.mockResolvedValueOnce({ data: { data: { map: {} } } });
    await TagService.getTranslations('zh', 'arc-1');
    expect(getMock).toHaveBeenCalledTimes(2);
  });

  it('keeps different parameter combinations separate', async () => {
    getMock.mockImplementation(async (_url: string, options: any) => ({
      data: { data: { map: { lang: options.params.lang } } },
    }));

    const [zh, en, tank] = await Promise.all([
      TagService.getTranslations('zh', 'arc-1'),
      TagService.getTranslations('en', 'arc-1'),
      TagService.getTranslations('zh', undefined, 'tank-1'),
    ]);

    expect(getMock).toHaveBeenCalledTimes(3);
    expect(zh).toEqual({ lang: 'zh' });
    expect(en).toEqual({ lang: 'en' });
    expect(tank).toEqual({ lang: 'zh' });
  });

  it('clears the in-flight entry after a failed request so a retry can run', async () => {
    getMock.mockRejectedValueOnce(new Error('network down'));
    await expect(TagService.getTranslations('en', 'arc-2')).rejects.toThrow('network down');
    expect(getMock).toHaveBeenCalledTimes(1);

    getMock.mockResolvedValueOnce({ data: { data: { map: { ok: 'yes' } } } });
    await expect(TagService.getTranslations('en', 'arc-2')).resolves.toEqual({ ok: 'yes' });
    expect(getMock).toHaveBeenCalledTimes(2);
  });
});
