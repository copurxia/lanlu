import { afterEach, describe, expect, it } from 'vitest';
import { cleanup, render } from '@solidjs/testing-library';
import { createSignal, flush } from 'solid-js';
import { ReaderCollectionEndPage } from './ReaderCollectionEndPage';

afterEach(() => cleanup());

const t = (key: string) => key;

describe('ReaderCollectionEndPage cover rendering', () => {
  it('updates the next cover when the asset id resolves after mount', () => {
    const [nextCover, setNextCover] = createSignal<number | undefined>(undefined);
    const { container } = render(() => (
      <ReaderCollectionEndPage
        enabled
        finishedId="a1"
        finishedTitle="Finished One"
        finishedCoverAssetId={6}
        nextId="a2"
        nextTitle="Next Two"
        nextCoverAssetId={nextCover()}
        t={t}
      />
    ));

    expect(container.querySelector('img[alt="Next Two"]')).toBeNull();
    setNextCover(9);
    flush();
    const img = container.querySelector('img[alt="Next Two"]') as HTMLImageElement | null;
    expect(img?.getAttribute('src')).toBe('/api/assets/9');
  });

  it('uses explicit cover URLs when provided and keeps both covers visible', () => {
    const { container } = render(() => (
      <ReaderCollectionEndPage
        enabled
        finishedId="a1"
        finishedTitle="Finished One"
        finishedCoverAssetId={6}
        finishedCoverUrl="/api/assets/6"
        nextId="a2"
        nextTitle="Next Two"
        nextCoverUrl="https://cdn.example.com/next.jpg"
        t={t}
      />
    ));

    expect(container.querySelector('img[alt="Finished One"]')?.getAttribute('src')).toBe('/api/assets/6');
    expect(container.querySelector('img[alt="Next Two"]')?.getAttribute('src')).toBe(
      'https://cdn.example.com/next.jpg'
    );
  });
});
