import { createMemo, createTrackedEffect, For, Show } from 'solid-js';
import { ArchiveService, type PageInfo } from '@/lib/services/archive-service';

/**
 * 预加载图片时只消费响应流，不进入图片解码器。
 *
 * 旧实现用 <img width=1 height=1> 预加载：HTML 的 width/height 只影响布局，
 * 浏览器仍按原图分辨率解码（6336x9504 的页面约 230MB/张），一次预加载 6 张
 * 就是 ~1.4GB，弱网/低内存设备上表现为部分图片加载失败、显示错乱甚至崩溃。
 * 这里改用 fetch 把响应写入 HTTP 缓存（响应带 private, max-age=3600），
 * 并逐块读取后丢弃，既不把整张图片字节驻留在 JS 堆里，也不创建 Image/Bitmap，
 * 后续真正显示时 <img> 直接命中缓存。
 */

async function consumeResponseBody(response: Response): Promise<void> {
  const body = response.body;
  if (!body) {
    await response.arrayBuffer();
    return;
  }
  const reader = body.getReader();
  try {
    while (true) {
      const { done } = await reader.read();
      if (done) break;
    }
  } finally {
    reader.releaseLock();
  }
}

function PreloadImageFetch(props: {
  src: string;
  onLoaded: () => void;
  onError: () => void;
}) {
  createTrackedEffect(() => {
    const src = props.src;
    if (!src) return;
    const controller = new AbortController();
    let cancelled = false;
    fetch(src, { credentials: 'include', signal: controller.signal })
      .then((response) => {
        if (!response.ok) {
          throw new Error(`preload failed: ${response.status}`);
        }
        // 逐块消费 body 以便浏览器完成缓存写入；不缓存整图字节、不创建 Image/Bitmap
        return consumeResponseBody(response);
      })
      .then(() => {
        if (!cancelled) props.onLoaded();
      })
      .catch(() => {
        if (!cancelled && !controller.signal.aborted) props.onError();
      });
    return () => {
      cancelled = true;
      controller.abort();
    };
    // onLoaded/onError 由调用方按 index 生成，随 src 变化即可
  });

  return null;
}

export function ReaderPreloadArea(props: {
  enabled: boolean;
  imagesLoading: Set<number>;
  currentPage: number;
  doublePageMode: boolean;
  pages: PageInfo[];
  cachedPages: string[];
  onLoaded: (pageIndex: number) => void;
  onError: (pageIndex: number) => void;
  onCacheImage: (url: string, pageIndex: number) => void;
}) {
  return (
    <Show when={props.enabled}>
      <div class="hidden">
        <For each={Array.from(props.imagesLoading)}>
          {(pageIndex) => {
            const page = createMemo(() => props.pages[pageIndex]);
            // 源页面可能不直接带 url，由 useReaderImageLoading 通过 path 解析后写入 cachedPages。
            // 必须用 memo 做值比较：cachedPages 每次更新都会换新数组引用，若直接读取
            // 会让其余页面的预加载 effect 重跑，中断并重发所有在途请求。
            const pageUrl = createMemo(() => {
              const cached = props.cachedPages[pageIndex];
              if (cached) return cached;
              const p = page();
              return p ? ArchiveService.getResolvedPageUrl(p) : '';
            });
            const visible = () => {
              if (pageIndex === props.currentPage) return false;
              if (props.doublePageMode && pageIndex === props.currentPage + 1) return false;
              const p = page();
              if (!p) return false;
              // HTML pages (e.g. EPUB) are fetched by useReaderHtmlPages; don't try to preload with <img>.
              if (p.type === 'html') return false;
              return true;
            };
            return (
              <Show when={visible()}>
                {page()?.type === 'video' ? (
                  <video
                    src={pageUrl()}
                    preload="metadata"
                    onLoadedData={() => props.onLoaded(pageIndex)}
                    onError={() => props.onError(pageIndex)}
                  />
                ) : page()?.type === 'audio' ? (
                  <audio
                    src={pageUrl()}
                    preload="metadata"
                    onLoadedData={() => props.onLoaded(pageIndex)}
                    onError={() => props.onError(pageIndex)}
                  />
                ) : (
                  <PreloadImageFetch
                    src={pageUrl()}
                    onLoaded={() => {
                      props.onLoaded(pageIndex);
                      if (!props.cachedPages[pageIndex] && pageUrl()) {
                        props.onCacheImage(pageUrl(), pageIndex);
                      }
                    }}
                    onError={() => props.onError(pageIndex)}
                  />
                )}
              </Show>
            );
          }}
        </For>
      </div>
    </Show>
  );
}
