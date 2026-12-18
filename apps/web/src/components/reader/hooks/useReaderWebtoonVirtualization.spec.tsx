import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { cleanup, render } from '@solidjs/testing-library';
import { createSignal, flush, untrack } from 'solid-js';
import type { PageInfo } from '@/lib/services/archive-service';
import { useReaderWebtoonVirtualization } from './useReaderWebtoonVirtualization';

class FakeResizeObserver {
  static instances: FakeResizeObserver[] = [];
  callback: ResizeObserverCallback;
  observed = new Set<Element>();

  constructor(callback: ResizeObserverCallback) {
    this.callback = callback;
    FakeResizeObserver.instances.push(this);
  }

  observe(el: Element) {
    this.observed.add(el);
  }

  unobserve(el: Element) {
    this.observed.delete(el);
  }

  disconnect() {
    this.observed.clear();
  }

  trigger(el: Element) {
    this.callback([{ target: el } as ResizeObserverEntry], this as unknown as ResizeObserver);
  }
}

function createFakeElement(initialHeight: number) {
  const el = document.createElement('div');
  let height = initialHeight;
  el.getBoundingClientRect = () =>
    ({
      x: 0,
      y: 0,
      top: 0,
      left: 0,
      right: 768,
      bottom: height,
      width: 768,
      height,
      toJSON: () => ({}),
    }) as DOMRect;
  return {
    el,
    setHeight(next: number) {
      height = next;
    },
  };
}

describe('useReaderWebtoonVirtualization HTML height measurement', () => {
  let frames: Map<number, FrameRequestCallback>;
  let nextFrameId: number;

  const runFrames = () => {
    const pending = [...frames.values()];
    frames.clear();
    pending.forEach((cb) => cb(0));
  };

  beforeEach(() => {
    FakeResizeObserver.instances = [];
    frames = new Map();
    nextFrameId = 0;
    vi.stubGlobal('ResizeObserver', FakeResizeObserver);
    vi.stubGlobal('requestAnimationFrame', (cb: FrameRequestCallback) => {
      const id = ++nextFrameId;
      frames.set(id, cb);
      return id;
    });
    vi.stubGlobal('cancelAnimationFrame', (id: number) => {
      frames.delete(id);
    });
  });

  afterEach(() => {
    cleanup();
    vi.unstubAllGlobals();
  });

  it('waits for HTML content, keeps measuring resize changes, and ignores placeholders', () => {
    const first = createFakeElement(1411);
    const second = createFakeElement(900);
    const refs: { current: (HTMLDivElement | null)[] } = { current: [first.el, second.el] };
    const imageRefs: { current: (HTMLImageElement | null)[] } = { current: [] };
    const pages = [
      { type: 'html' } as unknown as PageInfo,
      { type: 'html' } as unknown as PageInfo,
    ];
    const [readingMode] = createSignal<'webtoon' | 'single-ltr'>('webtoon');
    const [pageList] = createSignal(pages);
    const [contentWidth] = createSignal(768);
    const [htmlContents, setHtmlContents] = createSignal<Record<number, string>>({});
    const [currentPage, setCurrentPage] = createSignal(0);
    let virtualization: ReturnType<typeof useReaderWebtoonVirtualization> | null = null;

    function Probe() {
      virtualization = useReaderWebtoonVirtualization({
        readingMode,
        pages: pageList,
        currentPage,
        setCurrentPage,
        resetKey: () => 'archive-1',
        contentWidth,
        getImageHeight: (w, h) => Math.round((768 * h) / w),
        webtoonPageElementRefs: refs,
        imageRefs,
        htmlContents,
      });
      return <div />;
    }

    render(() => <Probe />);
    flush();
    runFrames();
    flush();

    const initialHeight = virtualization!.imageHeights[0];
    expect(initialHeight).toBeGreaterThan(0);
    expect(initialHeight).not.toBe(1411);

    setHtmlContents({ 0: '<p>chapter one</p>' });
    flush();
    runFrames();
    flush();

    expect(virtualization!.imageHeights[0]).toBe(1411);
    expect(virtualization!.imageHeights[1]).toBe(initialHeight);
    expect(FakeResizeObserver.instances.at(-1)?.observed.has(first.el)).toBe(true);
    expect(FakeResizeObserver.instances.at(-1)?.observed.has(second.el)).toBe(false);

    first.setHeight(1760);
    FakeResizeObserver.instances.at(-1)?.trigger(first.el);
    flush();
    expect(virtualization!.imageHeights[0]).toBe(1760);
  });

  it('ignores transient shrink while the HTML content is still mounted', () => {
    const page = createFakeElement(1411);
    const refs: { current: (HTMLDivElement | null)[] } = { current: [page.el] };
    const imageRefs: { current: (HTMLImageElement | null)[] } = { current: [] };
    const [readingMode] = createSignal<'webtoon' | 'single-ltr'>('webtoon');
    const [pageList] = createSignal([{ type: 'html' } as unknown as PageInfo]);
    const [contentWidth] = createSignal(768);
    const [htmlContents] = createSignal<Record<number, string>>({ 0: '<p>loaded</p>' });
    const [currentPage, setCurrentPage] = createSignal(0);
    let virtualization: ReturnType<typeof useReaderWebtoonVirtualization> | null = null;

    function Probe() {
      virtualization = useReaderWebtoonVirtualization({
        readingMode,
        pages: pageList,
        currentPage,
        setCurrentPage,
        resetKey: () => 'archive-2',
        contentWidth,
        getImageHeight: (w, h) => Math.round((768 * h) / w),
        webtoonPageElementRefs: refs,
        imageRefs,
        htmlContents,
      });
      return <div />;
    }

    render(() => <Probe />);
    flush();
    runFrames();
    flush();
    expect(virtualization!.imageHeights[0]).toBe(1411);

    page.setHeight(0);
    FakeResizeObserver.instances.at(-1)?.trigger(page.el);
    flush();
    expect(virtualization!.imageHeights[0]).toBe(1411);
  });

  it('keeps the target page during programmatic scroll and maps once the user scrolls', () => {
    const pageEls = [createFakeElement(600), createFakeElement(600)];
    const refs: { current: (HTMLDivElement | null)[] } = {
      current: [pageEls[0].el, pageEls[1].el],
    };
    const imageRefs: { current: (HTMLImageElement | null)[] } = { current: [] };
    const pages = [
      { type: 'html' } as unknown as PageInfo,
      { type: 'html' } as unknown as PageInfo,
    ];
    const [readingMode] = createSignal<'webtoon' | 'single-ltr'>('webtoon');
    const [pageList] = createSignal(pages);
    const [contentWidth] = createSignal(768);
    const [htmlContents] = createSignal<Record<number, string>>({ 0: 'a', 1: 'b' });
    const [currentPage, setCurrentPage] = createSignal(0);
    let pendingTarget = true;
    let virtualization: ReturnType<typeof useReaderWebtoonVirtualization> | null = null;

    function Probe() {
      virtualization = useReaderWebtoonVirtualization({
        readingMode,
        pages: pageList,
        currentPage,
        setCurrentPage,
        resetKey: () => 'archive-3',
        contentWidth,
        getImageHeight: (w, h) => Math.round((768 * h) / w),
        webtoonPageElementRefs: refs,
        imageRefs,
        htmlContents,
        isProgrammaticScrollPending: () => pendingTarget,
      });
      return <div />;
    }

    render(() => <Probe />);
    flush();
    runFrames();
    flush();

    const scroller = document.createElement('div');
    Object.defineProperty(scroller, 'scrollTop', { value: 1200, writable: true });
    Object.defineProperty(scroller, 'clientHeight', { value: 800, writable: true });

    virtualization!.handleWebtoonScroll({ currentTarget: scroller });
    runFrames();
    flush();
    expect(untrack(currentPage)).toBe(0);

    pendingTarget = false;
    virtualization!.handleWebtoonScroll({ currentTarget: scroller });
    runFrames();
    flush();
    expect(untrack(currentPage)).toBe(1);

    expect(virtualization!.getIndexAtOffset(10)).toBe(0);
    expect(virtualization!.getIndexAtOffset(99999)).toBe(1);
  });
});
