import { createSignal, createTrackedEffect } from 'solid-js';

type PreviewStatus = 'idle' | 'loading' | 'ready' | 'error';

type UseArchivePreviewFeedOptions<TItem> = {
  archiveId?: string;
  eager?: boolean;
  enabled?: boolean;
  loaderKey: string;
  loadItems: (archiveId: string) => Promise<TItem[]>;
  rootMargin?: string;
};

const MAX_CONCURRENT_PREVIEW_REQUESTS = 4;
const previewCache = new Map<string, unknown[]>();
const previewInflight = new Map<string, Promise<unknown[]>>();
const previewQueue: Array<() => void> = [];
let activePreviewRequests = 0;

function buildPreviewCacheKey(loaderKey: string, archiveId: string): string {
  return `${loaderKey}:${archiveId}`;
}

function dequeuePreviewRequest(): void {
  while (activePreviewRequests < MAX_CONCURRENT_PREVIEW_REQUESTS && previewQueue.length > 0) {
    const nextTask = previewQueue.shift();
    nextTask?.();
  }
}

function enqueuePreviewRequest<TItem>(cacheKey: string, loadItems: () => Promise<TItem[]>): Promise<TItem[]> {
  const cachedPromise = previewInflight.get(cacheKey) as Promise<TItem[]> | undefined;
  if (cachedPromise) return cachedPromise;

  const request = new Promise<TItem[]>((resolve, reject) => {
    const run = () => {
      activePreviewRequests += 1;
      loadItems()
        .then((items) => {
          previewCache.set(cacheKey, items);
          resolve(items);
        })
        .catch(reject)
        .finally(() => {
          activePreviewRequests = Math.max(0, activePreviewRequests - 1);
          previewInflight.delete(cacheKey);
          dequeuePreviewRequest();
        });
    };

    if (activePreviewRequests < MAX_CONCURRENT_PREVIEW_REQUESTS) {
      run();
      return;
    }

    previewQueue.push(run);
  });

  previewInflight.set(cacheKey, request as Promise<unknown[]>);
  return request;
}

export function useArchivePreviewFeed<TItem, TElement extends HTMLElement = HTMLDivElement>(
  options: UseArchivePreviewFeedOptions<TItem>,
) {
  const [targetEl, setTargetEl] = createSignal<TElement | null>(null);
  const [shouldLoad, setShouldLoad] = createSignal(Boolean(options.eager));
  const [items, setItems] = createSignal<TItem[]>([]);
  const [status, setStatus] = createSignal<PreviewStatus>('idle');

  const enabled = () => options.enabled ?? true;
  const eager = () => options.eager ?? false;
  const archiveId = () => options.archiveId;
  const loaderKey = () => options.loaderKey;
  const rootMargin = () => options.rootMargin ?? '320px 0px';

  const targetRef = (node: TElement | null | undefined) => {
    setTargetEl(() => node ?? null);
  };

  createTrackedEffect(() => {
    const isEnabled = enabled();
    const id = archiveId();
    const eagerMode = eager();
    const key = loaderKey();
    if (!isEnabled || !id) {
      setItems([]);
      setStatus('idle');
      setShouldLoad(eagerMode);
      return;
    }

    const cacheKey = buildPreviewCacheKey(key, id);
    const cachedItems = previewCache.get(cacheKey) as TItem[] | undefined;
    setItems(cachedItems ?? []);
    setStatus(cachedItems ? 'ready' : eagerMode ? 'loading' : 'idle');
    setShouldLoad(Boolean(eagerMode || cachedItems));
  });

  createTrackedEffect(() => {
    if (!enabled() || !archiveId() || shouldLoad()) return;
    const target = targetEl();
    if (!target) return;

    const observer = new IntersectionObserver(
      (entries) => {
        if (!entries.some((entry) => entry.isIntersecting)) return;
        setShouldLoad(true);
      },
      {
        rootMargin: rootMargin(),
        threshold: 0.01,
      },
    );

    observer.observe(target);
    return () => observer.disconnect();
  });

  createTrackedEffect(() => {
    const isEnabled = enabled();
    const id = archiveId();
    const load = shouldLoad();
    const key = loaderKey();
    const loadItems = options.loadItems;
    if (!isEnabled || !id || !load) return;

    const cacheKey = buildPreviewCacheKey(key, id);
    const cachedItems = previewCache.get(cacheKey) as TItem[] | undefined;
    if (cachedItems) {
      setItems(cachedItems);
      setStatus('ready');
      return;
    }

    let cancelled = false;
    setStatus('loading');

    void enqueuePreviewRequest(cacheKey, () => loadItems(id))
      .then((nextItems) => {
        if (cancelled) return;
        setItems(nextItems);
        setStatus('ready');
      })
      .catch(() => {
        if (cancelled) return;
        setItems([]);
        setStatus('error');
      });

    return () => {
      cancelled = true;
    };
  });

  return {
    items,
    loading: () => status() === 'loading',
    ready: () => status() === 'ready',
    shouldLoad,
    targetRef,
  };
}
