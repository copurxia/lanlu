import { createMemo, For, Show } from 'solid-js';
import { HtmlRenderer } from '@/components/ui/html-renderer';
import { Spinner } from '@/components/ui/spinner';
import { MemoizedImage } from '@/components/reader/components/MemoizedMedia';
import { ReaderAudioStage } from '@/components/reader/components/ReaderAudioStage';
import { ReaderCollectionEndPage } from '@/components/reader/components/ReaderCollectionEndPage';
import { ReaderVideoStage } from '@/components/reader/components/ReaderVideoStage';
import { ArchiveService, type PageInfo } from '@/lib/services/archive-service';

type ReaderVirtualEndPage = {
  type: 'virtual-end';
  archiveId: string;
};

type ReaderWebtoonPage = PageInfo | ReaderVirtualEndPage;

type ReaderWebtoonZoomState = {
  pageIndex: number;
  scale: number;
  originX: number;
  originY: number;
};

export function ReaderWebtoonModeView(props: {
  enabled: boolean;
  webtoonContainerRef: { current: HTMLDivElement | null };
  contentContainerRef?: (el: HTMLDivElement | null) => void;
  sidebarOpen: boolean;
  onScroll: (e: Event & { currentTarget: HTMLDivElement }) => void;
  pages: ReaderWebtoonPage[];
  currentSubtitleIndexByPageIndex: Record<number, number[]>;
  currentLyricsIndexByPageIndex: Record<number, number[]>;
  finishedId: string | null;
  finishedTitle: string;
  finishedCoverAssetId?: number;
  finishedCoverUrl?: string;
  nextId: string | null;
  nextTitle: string | null;
  nextCoverAssetId?: number;
  nextCoverUrl?: string;
  nextMode?: 'chapter' | 'related';
  onOpenNextDetails?: () => void;
  onOpenNextReader?: () => void;
  cachedPages: string[];
  visibleRange: { start: number; end: number };
  imageHeights: number[];
  containerHeight: number;
  prefixHeights: number[];
  totalHeight: number;
  imagesLoading: Set<number>;
  loadedImages: Set<number>;
  doubleTapZoom: boolean;
  webtoonZoom: ReaderWebtoonZoomState | null;
  htmlContents: Record<number, string>;
  webtoonPageElementRefs: { current: (HTMLDivElement | null)[] };
  imageRefs: { current: (HTMLImageElement | null)[] };
  videoRefs: { current: (HTMLMediaElement | null)[] };
  htmlContainerRefs: { current: (HTMLDivElement | null)[] };
  imageRequestUrls: { current: (string | null)[] };
  onImageLoaded: (pageIndex: number) => void;
  onImageError: (pageIndex: number) => void;
  onCacheImage: (url: string, pageIndex: number) => void;
  onMeasureImageHeight?: (pageIndex: number, naturalWidth: number, naturalHeight: number) => void;
  onDoubleClick: (e: MouseEvent) => void;
  onImageDragStart: (e: DragEvent) => void;
  onVideoClick?: () => void;
  onVideoEnded?: (pageIndex: number) => void;
  showToolbar?: boolean;
  t: (key: string) => string;
}) {
  const estimatedTotalHeight = () =>
    props.totalHeight || props.pages.length * (props.containerHeight || window.innerHeight * 0.7);
  const topSpacerHeight = () => props.prefixHeights[props.visibleRange.start] || 0;
  const afterEndOffset = () => props.prefixHeights[props.visibleRange.end + 1] ?? estimatedTotalHeight();
  const bottomSpacerHeight = () => Math.max(0, estimatedTotalHeight() - afterEndOffset());

  const visibleIndices = createMemo(() => {
    const indices: number[] = [];
    for (let i = props.visibleRange.start; i <= props.visibleRange.end; i += 1) {
      if (props.pages[i]) indices.push(i);
    }
    return indices;
  });

  return (
    <Show when={props.enabled}>
      <div
        ref={(el) => {
          props.webtoonContainerRef.current = el;
        }}
        class={`h-full overflow-y-auto overflow-x-hidden transition-all duration-250 ease-out ${
          props.sidebarOpen ? 'pl-0 md:pl-[280px] lg:pl-[320px]' : 'pl-0'
        }`}
        onScroll={props.onScroll}
      >
        <div
          ref={(el) => {
            props.contentContainerRef?.(el);
          }}
          class="flex flex-col items-center mx-auto relative motion-safe:animate-content-in"
          style={{
            height: `${estimatedTotalHeight()}px`,
            'max-width': window.innerWidth >= 1024 ? '800px' : '1200px',
            width: '100%',
            padding: window.innerWidth >= 1024 ? '0 1rem' : '0',
            'box-sizing': 'border-box',
          }}
        >
          {props.visibleRange.start > 0 && (
            <div
              style={{
                height: `${topSpacerHeight()}px`,
                'min-height': '1px',
              }}
              class="w-full"
            />
          )}

          <For each={visibleIndices()}>
            {(actualIndex) => {
              const page = () => props.pages[actualIndex];
              const currentPage = () => {
                const p = page();
                return p && p.type !== 'virtual-end' ? (p as PageInfo) : null;
              };
              const imageHeight = () =>
                props.imageHeights[actualIndex] || props.containerHeight || window.innerHeight * 0.7;
              const isZoomedImage = () => props.webtoonZoom?.pageIndex === actualIndex;
              const pageUrl = () => {
                const p = currentPage();
                return p ? ArchiveService.getResolvedPageUrl(p) : '';
              };
              const pageMetadata = () => {
                const p = currentPage();
                return p ? ArchiveService.getPageDisplayMetadata(p) : undefined;
              };
              const subtitleAttachments = () => ArchiveService.getSubtitleAttachments(pageMetadata());
              const activeSubtitleAttachments = () => {
                const attachments = subtitleAttachments();
                const subtitleIndexes = props.currentSubtitleIndexByPageIndex[actualIndex] ?? [];
                return subtitleIndexes
                  .filter((idx) => idx >= 0 && idx < attachments.length)
                  .map((idx) => attachments[idx]);
              };
              const pageTitle = () => {
                const p = currentPage();
                return (
                  (p ? ArchiveService.getPageDisplayTitle(p) : '') ||
                  props.t('reader.pageAlt').replace('{page}', String(actualIndex + 1))
                );
              };
              const lyricsAttachmentAssetId = () => {
                const allAttachments = ArchiveService.getLyricsAttachments(pageMetadata());
                const lyricsIndexes = props.currentLyricsIndexByPageIndex[actualIndex] ?? [];
                const firstIndex = lyricsIndexes.find((idx) => idx >= 0 && idx < allAttachments.length);
                if (firstIndex === undefined) return undefined;
                return allAttachments[firstIndex]?.asset_id;
              };

              return (
                <Show
                  when={page()?.type === 'virtual-end'}
                  fallback={
                    <div class={`relative w-full ${isZoomedImage() ? 'z-20' : ''}`}>
                      {props.imagesLoading.has(actualIndex) && !props.loadedImages.has(actualIndex) && (
                        <div
                          class="absolute inset-0 flex items-center justify-center z-20 pointer-events-none"
                          style={{
                            height: `${imageHeight()}px`,
                            'min-height': '100px',
                          }}
                        >
                          <Spinner size="lg" class="drop-shadow-md" />
                        </div>
                      )}

                      <div
                        class="relative flex justify-center w-full"
                        ref={(el) => {
                          props.webtoonPageElementRefs.current[actualIndex] = el;
                        }}
                        style={
                          currentPage()?.type === 'html'
                            ? { 'min-height': '100px' }
                            : {
                                height: `${imageHeight()}px`,
                                'min-height': '100px',
                              }
                        }
                      >
                        <div class="relative w-full h-full flex justify-center">
                          {currentPage()?.type === 'video' ? (
                            <ReaderVideoStage
                              src={pageUrl()}
                              videoRef={(el) => {
                                props.videoRefs.current[actualIndex] = el;
                              }}
                              subtitleAssetIds={activeSubtitleAttachments().map((att) => att.asset_id).filter((id): id is number => id !== undefined)}
                              subtitleKinds={activeSubtitleAttachments().map((att) => att.kind).filter((kind): kind is string => kind !== undefined)}
                              showToolbar={props.showToolbar}
                              class="object-contain select-none"
                              style={{
                                'max-width': '100%',
                                'max-height': '100%',
                                width: 'auto',
                                height: 'auto',
                                display: 'block',
                                margin: '0 auto',
                                opacity: 1,
                              }}
                              onLoadedData={() => props.onImageLoaded(actualIndex)}
                              onError={() => props.onImageError(actualIndex)}
                              onVideoClick={props.onVideoClick}
                              onEnded={() => props.onVideoEnded?.(actualIndex)}
                            />
                          ) : currentPage()?.type === 'audio' ? (
                            <ReaderAudioStage
                              title={pageTitle()}
                              description={pageMetadata()?.description}
                              thumb={pageMetadata()?.thumb}
                              lyricsAttachmentAssetId={lyricsAttachmentAssetId()}
                              subtitleAttachmentAssetId={activeSubtitleAttachments()[0]?.asset_id}
                              audioUrl={pageUrl()}
                              audioRef={(el) => {
                                props.videoRefs.current[actualIndex] = el;
                              }}
                              onLoadedData={() => props.onImageLoaded(actualIndex)}
                              onError={() => props.onImageError(actualIndex)}
                              t={props.t}
                            />
                          ) : currentPage()?.type === 'html' ? (
                            <div
                              ref={(el) => {
                                props.htmlContainerRefs.current[actualIndex] = el;
                              }}
                              class="w-full bg-white"
                            >
                              {props.htmlContents[actualIndex] ? (
                                <HtmlRenderer
                                  html={props.htmlContents[actualIndex]}
                                  class="max-w-4xl mx-auto p-4"
                                  scrollable={false}
                                />
                              ) : (
                                <div class="p-6 flex items-center justify-center">
                                  <Spinner />
                                </div>
                              )}
                            </div>
                          ) : (
                            <MemoizedImage
                              ref={(el) => {
                                props.imageRefs.current[actualIndex] = el;
                              }}
                              src={props.cachedPages[actualIndex] || pageUrl()}
                              alt={props.t('reader.pageAlt').replace('{page}', String(actualIndex + 1))}
                              decoding="async"
                              loading="lazy"
                              class="absolute inset-0 object-contain select-none w-full h-full transition-opacity duration-300 ease-out"
                              data-reader-page-index={actualIndex}
                              style={{
                                opacity: props.loadedImages.has(actualIndex) ? 1 : 0,
                                transform: isZoomedImage()
                                  ? `scale(${props.webtoonZoom!.scale})`
                                  : undefined,
                                'transform-origin': isZoomedImage()
                                  ? `${props.webtoonZoom!.originX}% ${props.webtoonZoom!.originY}%`
                                  : '50% 50%',
                                transition: 'transform 0.18s ease-out',
                                cursor: props.doubleTapZoom ? (isZoomedImage() ? 'zoom-out' : 'zoom-in') : 'default',
                                'will-change': isZoomedImage() ? 'transform' : undefined,
                              }}
                              onLoad={(e: Event & { currentTarget: HTMLImageElement }) => {
                                const img = e.currentTarget;
                                props.imageRequestUrls.current[actualIndex] = img.currentSrc || img.src;
                                if (img.naturalWidth > 0 && img.naturalHeight > 0) {
                                  props.onMeasureImageHeight?.(actualIndex, img.naturalWidth, img.naturalHeight);
                                }
                                props.onImageLoaded(actualIndex);
                                if (!props.cachedPages[actualIndex] && pageUrl()) {
                                  props.onCacheImage(pageUrl(), actualIndex);
                                }
                              }}
                              onError={() => props.onImageError(actualIndex)}
                              onDoubleClick={props.onDoubleClick}
                              onDragStart={props.onImageDragStart}
                              draggable={false}
                            />
                          )}
                        </div>
                      </div>
                    </div>
                  }
                >
                  <div
                    ref={(el) => {
                      props.webtoonPageElementRefs.current[actualIndex] = el;
                    }}
                    class="w-full flex items-center justify-center bg-background text-foreground"
                    style={{ height: `${imageHeight()}px`, 'min-height': '160px' }}
                  >
                    <ReaderCollectionEndPage
                      enabled
                      mode="inline"
                      finishedId={props.finishedId}
                      finishedTitle={props.finishedTitle}
                      finishedCoverAssetId={props.finishedCoverAssetId}
                      finishedCoverUrl={props.finishedCoverUrl}
                      nextId={props.nextId}
                      nextTitle={props.nextTitle}
                      nextCoverAssetId={props.nextCoverAssetId}
                      nextCoverUrl={props.nextCoverUrl}
                      nextMode={props.nextMode ?? 'chapter'}
                      onOpenNextDetails={props.onOpenNextDetails}
                      onOpenNextReader={props.onOpenNextReader}
                      t={props.t}
                    />
                  </div>
                </Show>
              );
            }}
          </For>

          {props.visibleRange.end < props.pages.length - 1 && (
            <div
              style={{
                height: `${bottomSpacerHeight()}px`,
                'min-height': '1px',
              }}
              class="w-full"
            />
          )}
        </div>
      </div>
    </Show>
  );
}
