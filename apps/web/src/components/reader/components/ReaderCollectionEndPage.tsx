import { Show } from 'solid-js';
import { Button } from '@/components/ui/button';
import { ArchiveService } from '@/lib/services/archive-service';

export function ReaderCollectionEndPage(props: {
  enabled: boolean;
  mode?: 'overlay' | 'inline';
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
  t: (key: string) => string;
}) {
  const mode = () => props.mode ?? 'overlay';
  const nextMode = () => props.nextMode ?? 'chapter';
  const finishedCoverUrl = () => props.finishedCoverUrl || ArchiveService.getAssetUrl(props.finishedCoverAssetId);
  const nextCoverUrl = () => props.nextCoverUrl || ArchiveService.getAssetUrl(props.nextCoverAssetId);
  const finishedHeading = () => props.finishedTitle || '';
  const nextHeading = () =>
    props.nextTitle
      ? (nextMode() === 'related'
          ? props.t('reader.relatedNext').replace('{title}', props.nextTitle)
          : props.t('reader.nextChapter').replace('{title}', props.nextTitle))
      : props.t('reader.noNextChapter').replace('{title}', props.finishedTitle || '');
  const nextLabel = () => (nextMode() === 'related' ? props.t('reader.relatedNextLabel') : props.t('reader.nextChapterLabel'));

  return (
    <Show when={props.enabled}>
      <div
        class={
          mode() === 'overlay'
            ? 'absolute inset-0 flex items-center justify-center bg-background text-foreground'
            : 'w-full flex items-center justify-center bg-background text-foreground'
        }
      >
        <div class="w-full max-w-2xl px-6 py-8 motion-safe:animate-content-in">
          <div class="rounded-xl border border-border bg-background/95 shadow-lg overflow-hidden">
            <div class="p-5 sm:p-6">
              <div class="text-base sm:text-lg font-semibold leading-snug line-clamp-2">
                {props.t('reader.finishedReading').replace('{title}', props.finishedTitle || '')}
              </div>

              <div class="mt-5 grid grid-cols-2 gap-4 sm:gap-6 items-start">
                <div class="flex flex-col">
                  <div class="min-h-13">
                    <div class="text-xs text-muted-foreground">{props.t('common.details')}</div>
                    <div class="mt-1 text-sm font-medium leading-snug line-clamp-2">{finishedHeading()}</div>
                  </div>

                  <a
                    href={props.finishedId ? `/archive?id=${props.finishedId}` : '#'}
                    class={`group block mt-2 ${props.finishedId ? '' : 'pointer-events-none opacity-60'}`}
                  >
                    <div class="relative aspect-3/4 rounded-lg bg-muted overflow-hidden transition-transform duration-300 ease-out group-hover:scale-[1.02]">
                      {finishedCoverUrl() ? (
                        <Show when={finishedCoverUrl()}>{(url) => (
                          <img
                            src={url()}
                            alt={props.finishedTitle}
                            class="absolute inset-0 h-full w-full object-cover"
                            decoding="async"
                          />
                        )}</Show>
                      ) : (
                        <div class="absolute inset-0 flex items-center justify-center text-xs text-muted-foreground">
                          {props.t('archive.noCover')}
                        </div>
                      )}
                    </div>
                  </a>

                  {props.finishedId ? (
                    <div class="mt-3">
                      <Button asChild variant="outline" size="sm" class="w-full">
                        <a href={`/archive?id=${props.finishedId}`}>
                          {props.t('common.details')}
                        </a>
                      </Button>
                    </div>
                  ) : null}
                </div>

                <div class="flex flex-col">
                  <div class="min-h-13">
                    <div class="text-xs text-muted-foreground">{nextLabel()}</div>
                    <div class="mt-1 text-sm font-medium leading-snug line-clamp-2">{nextHeading()}</div>
                  </div>

                  <a
                    href={props.nextId ? `/archive?id=${props.nextId}` : '#'}
                    class={`group block mt-2 ${props.nextId ? '' : 'pointer-events-none opacity-60'}`}
                    onClick={props.nextId ? props.onOpenNextDetails : undefined}
                  >
                    <div class="relative aspect-3/4 rounded-lg bg-muted overflow-hidden transition-transform duration-300 ease-out group-hover:scale-[1.02]">
                      {nextCoverUrl() ? (
                        <Show when={nextCoverUrl()}>{(url) => (
                          <img
                            src={url()}
                            alt={props.nextTitle || ''}
                            class="absolute inset-0 h-full w-full object-cover"
                            decoding="async"
                          />
                        )}</Show>
                      ) : (
                        <div class="absolute inset-0 flex items-center justify-center text-xs text-muted-foreground">
                          {props.t('archive.noCover')}
                        </div>
                      )}
                    </div>
                  </a>

                  <div class="mt-3 flex gap-2">
                    {props.nextId ? (
                      <Button asChild variant="outline" size="sm" class="flex-1">
                        <a href={`/archive?id=${props.nextId}`} onClick={props.onOpenNextDetails}>
                          {props.t('common.details')}
                        </a>
                      </Button>
                    ) : null}
                    {props.nextId ? (
                      <Button asChild size="sm" class="flex-1">
                        <a href={`/reader?id=${props.nextId}&page=1`} onClick={props.onOpenNextReader}>
                          {props.t('common.read')}
                        </a>
                      </Button>
                    ) : null}
                  </div>
                </div>
              </div>
            </div>
          </div>
        </div>
      </div>
    </Show>
  );
}
