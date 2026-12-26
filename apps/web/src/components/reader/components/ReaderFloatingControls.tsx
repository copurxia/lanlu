import { createMemo, createSignal, createTrackedEffect, For, onSettled, Show } from 'solid-js';
import { Button } from '@/components/ui/button';
import { Popover, PopoverContent, PopoverTrigger } from '@/components/ui/popover';
import { Sheet, SheetContent, SheetHeader, SheetTitle } from '@/components/ui/sheet';
import { Slider } from '@/components/ui/slider';
import { cn } from '@/lib/utils/utils';
import { Heart, Pause, Play, Rewind, FastForward, ChevronLeft, ChevronRight, Volume2, VolumeX, SlidersHorizontal, Book, ListVideo, Captions, Music2, Check } from '@lucide/solid';
import { ReaderSettingsSheet, type ReaderMediaSourceOption, type ReaderSettingButton, type ReaderZoomControls } from '@/components/reader/components/ReaderSettingsSheet';
import type { ArchiveMetadata } from '@/types/archive';

export type ReaderProgressLane = {
  id: string;
  kind: 'book' | 'video' | 'audio';
  icon: any;
  label: string;
  value: number;
  min?: number;
  max: number;
  step?: number;
  valueText?: string;
  onChange: (value: number) => void;
  isPlaying?: boolean;
  isMuted?: boolean;
  volume?: number;
  /** 已缓冲比例（0~1） */
  buffered?: number;
  onTogglePlay?: () => void;
  onSeekRelative?: (deltaSeconds: number) => void;
  onToggleMute?: () => void;
  onVolumeChange?: (value: number) => void;
  sourceOptions?: ReaderMediaSourceOption[];
  activeSourceIndex?: number;
  onSourceChange?: (value: number) => void;
  subtitleOptions?: ReaderMediaSourceOption[];
  activeSubtitleIndexes?: number[];
  onSubtitleChange?: (value: number) => void;
  lyricsOptions?: ReaderMediaSourceOption[];
  activeLyricsIndexes?: number[];
  onLyricsChange?: (value: number) => void;
};

const floatingSurfaceClass = 'bg-[hsl(var(--background)/0.55)] backdrop-blur-xl border border-[hsl(var(--border)/0.8)] shadow-lg';
const desktopIconButtonClass =
  'rounded-full h-11 w-11 p-1 transition-all duration-150 ease-out hover:scale-110 active:scale-95 text-foreground/70 hover:text-foreground hover:bg-white/30 hover:border hover:border-white/60 dark:hover:bg-[hsl(var(--background)/0.28)] dark:hover:border-[hsl(var(--border)/0.8)] will-change-transform';
const mobileActionButtonClass =
  'rounded-full h-11 w-11 p-0 text-foreground/80 hover:bg-white/20 hover:text-foreground active:scale-95';
const laneToggleButtonClass =
  'rounded-full h-9 w-9 p-0 border border-white/[0.28] bg-white/6 text-foreground/70 transition-all duration-150 ease-out hover:bg-white/20 hover:border-white/[0.55] hover:text-foreground dark:border-[hsl(var(--border)/0.7)] dark:bg-[hsl(var(--background)/0.24)] dark:hover:bg-[hsl(var(--background)/0.36)] dark:hover:border-[hsl(var(--border)/0.85)]';
const mobileLaneToggleButtonClass =
  'rounded-full h-9 w-9 p-0 border border-[hsl(var(--border)/0.7)] bg-[hsl(var(--background)/0.24)] text-foreground/70 transition-all duration-150 ease-out hover:bg-[hsl(var(--background)/0.36)] hover:border-[hsl(var(--border)/0.85)] hover:text-foreground';
const mobileMediaButtonClass =
  'rounded-full h-9 w-9 p-0 text-foreground/80 hover:bg-[hsl(var(--background)/0.28)] hover:text-foreground active:scale-95';
const mobileFloatingPanelClass =
  'relative overflow-hidden rounded-full px-2.5 py-2 bg-[hsl(var(--background)/0.55)] backdrop-blur-xl border border-[hsl(var(--border)/0.8)] shadow-lg';
const activeLaneToggleButtonClass =
  'bg-[hsl(var(--background)/0.55)] text-foreground border-[hsl(var(--border)/0.85)] shadow-xs';

function isMediaLane(
  lane: ReaderProgressLane | null | undefined
): lane is ReaderProgressLane & { kind: 'audio' | 'video' } {
  return lane?.kind === 'audio' || lane?.kind === 'video';
}

function MobileBookControls(props: {
  currentPage: number;
  totalPages: number;
  onChangePage: (page: number) => void;
  t: (key: string) => string;
}) {
  return (
    <div class="flex min-w-0 flex-1 items-center gap-1.5">
      <Button
        variant="ghost"
        size="sm"
        onClick={() => props.onChangePage(props.currentPage - 1)}
        disabled={props.currentPage <= 0}
        class={mobileMediaButtonClass}
        title={props.t('reader.prevPage')}
      >
        <ChevronLeft class="h-4 w-4" />
      </Button>
      <Slider
        value={[props.currentPage]}
        onValueChange={(value: number[]) => props.onChangePage(value[0])}
        max={Math.max(0, props.totalPages - 1)}
        min={0}
        step={1}
        class="min-w-0 flex-1 h-2"
      />
      <span class="min-w-[44px] text-right text-sm font-medium tabular-nums text-foreground/95">
        {props.currentPage + 1}/{props.totalPages}
      </span>
      <Button
        variant="ghost"
        size="sm"
        onClick={() => props.onChangePage(props.currentPage + 1)}
        disabled={props.currentPage + 1 >= props.totalPages}
        class={mobileMediaButtonClass}
        title={props.t('reader.nextPage')}
      >
        <ChevronRight class="h-4 w-4" />
      </Button>
    </div>
  );
}

function MobileMediaControls(props: {
  lane: ReaderProgressLane & { kind: 'audio' | 'video' };
  onOpenDetails: () => void;
  t: (key: string) => string;
}) {
  return (
    <div class="flex min-w-0 flex-1 items-center gap-1.5">
      <Button
        variant="ghost"
        size="sm"
        onClick={() => props.lane.onTogglePlay?.()}
        class={mobileMediaButtonClass}
        title={props.lane.isPlaying ? props.t('reader.pause') : props.t('reader.play')}
      >
        {props.lane.isPlaying ? <Pause class="h-4 w-4" /> : <Play class="h-4 w-4" />}
      </Button>

      <div class="flex min-w-0 flex-1 items-center gap-2">
        <Slider
          value={[props.lane.value]}
          onValueChange={(value: number[]) => props.lane.onChange(value[0])}
          max={Math.max(props.lane.min ?? 0, props.lane.max)}
          min={props.lane.min ?? 0}
          step={props.lane.step ?? 1}
          class="min-w-0 flex-1 h-2"
          bufferedPercent={props.lane.buffered}
        />
        <span class="min-w-[72px] text-right text-xs font-medium tabular-nums text-foreground/95">
          {props.lane.valueText ?? `${Math.round(props.lane.value)}/${Math.round(props.lane.max)}`}
        </span>
      </div>

      <Button
        variant="ghost"
        size="sm"
        onClick={() => props.lane.onToggleMute?.()}
        class={mobileMediaButtonClass}
        title={props.lane.isMuted ? props.t('reader.unmute') : props.t('reader.mute')}
      >
        {props.lane.isMuted ? <VolumeX class="h-4 w-4" /> : <Volume2 class="h-4 w-4" />}
      </Button>

      <Button
        variant="ghost"
        size="sm"
        onClick={props.onOpenDetails}
        class={mobileMediaButtonClass}
        title={props.t('reader.moreControls')}
      >
        <SlidersHorizontal class="h-4 w-4" />
      </Button>
    </div>
  );
}

export function ReaderFloatingControls(props: {
  showToolbar: boolean;
  currentPage: number;
  totalPages: number;
  onChangePage: (page: number) => void;
  progressLanes: ReaderProgressLane[];
  expandedLaneId: string | null;
  onToggleLane: (laneId: string) => void;
  settingsOpen: boolean;
  onSettingsOpenChange: (open: boolean) => void;
  archiveTitle: string;
  archiveMetadata: ArchiveMetadata | null;
  metadataTags: string[];
  id: string | null;
  onNavigateToArchive: () => void;
  settingButtons: ReaderSettingButton[];
  zoom?: ReaderZoomControls | null;
  autoPlayMode: boolean;
  autoPlayInterval: number;
  onAutoPlayIntervalChange: (seconds: number) => void;
  isFavorited: boolean;
  onToggleFavorite: (e?: MouseEvent) => void;
  t: (key: string) => string;
}) {
  const t = (key: string) => props.t(key);
  const [isMobile, setIsMobile] = createSignal(false);
  const [mediaSheetOpen, setMediaSheetOpen] = createSignal(false);

  onSettled(() => {
    if (typeof window === 'undefined') return;
    const mql = window.matchMedia('(max-width: 639px)');
    const onChange = (event: MediaQueryListEvent) => setIsMobile(event.matches);
    setIsMobile(mql.matches);
    mql.addEventListener('change', onChange);
    return () => mql.removeEventListener('change', onChange);
  });

  const fallbackBookLane = createMemo<ReaderProgressLane>(() => ({
    id: 'book',
    kind: 'book',
    icon: Book,
    label: t('reader.navigation'),
    value: props.currentPage,
    min: 0,
    max: Math.max(0, props.totalPages - 1),
    step: 1,
    valueText: `${props.currentPage + 1}/${props.totalPages}`,
    onChange: (value: number) => props.onChangePage(Math.round(value)),
  }));
  const resolvedLanes = createMemo(() => (props.progressLanes.length > 0 ? props.progressLanes : [fallbackBookLane()]));
  const resolvedActiveLane = createMemo(
    () => resolvedLanes().find((lane) => lane.id === props.expandedLaneId) ?? resolvedLanes()[0] ?? null
  );

  createTrackedEffect(() => {
    if (!isMediaLane(resolvedActiveLane())) {
      setMediaSheetOpen(false);
    }
  });

  createTrackedEffect(() => {
    if (!isMobile()) {
      setMediaSheetOpen(false);
    }
  });

  const activeMediaLane = createMemo(() => {
    const lane = resolvedActiveLane();
    return isMediaLane(lane) ? lane : null;
  });

  const SettingsSheet = () => (
    <ReaderSettingsSheet
      open={props.settingsOpen}
      onOpenChange={props.onSettingsOpenChange}
      archiveTitle={props.archiveTitle}
      archiveMetadata={props.archiveMetadata}
      metadataTags={props.metadataTags}
      id={props.id}
      onNavigateToArchive={props.onNavigateToArchive}
      settingButtons={props.settingButtons}
      zoom={props.zoom}
      autoPlayMode={props.autoPlayMode}
      autoPlayInterval={props.autoPlayInterval}
      onAutoPlayIntervalChange={props.onAutoPlayIntervalChange}
      mediaSourceOptions={activeMediaLane()?.sourceOptions}
      activeMediaSourceIndex={activeMediaLane()?.activeSourceIndex}
      onMediaSourceChange={activeMediaLane()?.onSourceChange}
      subtitleOptions={activeMediaLane()?.subtitleOptions}
      activeSubtitleIndexes={activeMediaLane()?.activeSubtitleIndexes}
      onSubtitleChange={activeMediaLane()?.onSubtitleChange}
      lyricsOptions={activeMediaLane()?.lyricsOptions}
      activeLyricsIndexes={activeMediaLane()?.activeLyricsIndexes}
      onLyricsChange={activeMediaLane()?.onLyricsChange}
      t={t}
    />
  );

  const mobileView = () => (
    <>
      <div
        data-reader-overlay="true"
        class={cn(
          'absolute inset-x-3 z-50 transition-all duration-250 ease-out',
          props.showToolbar ? 'translate-y-0 opacity-100 pointer-events-auto' : 'translate-y-4 opacity-0 pointer-events-none'
        )}
        style={{ bottom: 'calc(env(safe-area-inset-bottom, 0px) + 12px)' }}
      >
        <div class="relative mx-auto w-full max-w-[calc(100vw-24px)]">
          <div class="space-y-2">
            <div class="relative z-10 flex items-center justify-end gap-2 px-1">
              <div class={cn(floatingSurfaceClass, 'shrink-0 rounded-full')}>
                <SettingsSheet />
              </div>

              {!props.isFavorited ? (
                <div class={cn(floatingSurfaceClass, 'shrink-0 rounded-full')}>
                  <Button
                    variant="ghost"
                    size="sm"
                    onClick={props.onToggleFavorite}
                    class={mobileActionButtonClass}
                    title={t('reader.favorite')}
                    aria-label={t('reader.favorite')}
                  >
                    <Heart class="h-4 w-4" />
                  </Button>
                </div>
              ) : null}
            </div>

            {resolvedActiveLane() ? (
              <div class={mobileFloatingPanelClass}>
                <div aria-hidden="true" class="pointer-events-none absolute inset-px rounded-full bg-[hsl(var(--background)/0.12)]" />
                <div class="relative z-10 flex items-center gap-1">
                  <For each={resolvedLanes()}>
                    {(lane) => {
                      const Icon = lane.icon;
                      const isExpanded = () => resolvedActiveLane()?.id === lane.id;
                      return (
                        <div class={cn("flex items-center gap-1 min-w-0", isExpanded() && "flex-1")}>
                          <Button
                            variant="ghost"
                            size="sm"
                            onClick={() => props.onToggleLane(lane.id)}
                            class={cn(
                              mobileLaneToggleButtonClass,
                              isExpanded() && activeLaneToggleButtonClass
                            )}
                            title={lane.label}
                          >
                            <Icon class="h-4 w-4" />
                          </Button>

                          <div
                            class={`
                              flex min-w-0 flex-1 items-center gap-2 overflow-hidden
                              transition-all duration-250 ease-out origin-left
                              ${isExpanded() ? 'max-w-[84vw] opacity-100 scale-100' : 'max-w-0 opacity-0 scale-95'}
                            `}
                          >
                            {isExpanded() &&
                              (isMediaLane(lane) ? (
                                <MobileMediaControls lane={lane} onOpenDetails={() => setMediaSheetOpen(true)} t={t} />
                              ) : (
                                <MobileBookControls
                                  currentPage={props.currentPage}
                                  totalPages={props.totalPages}
                                  onChangePage={props.onChangePage}
                                  t={t}
                                />
                              ))}
                          </div>
                        </div>
                      );
                    }}
                  </For>
                </div>
              </div>
            ) : null}
          </div>
        </div>
      </div>

      <Sheet open={mediaSheetOpen()} onOpenChange={setMediaSheetOpen}>
        <SheetContent
          side="bottom"
          class="flex flex-col rounded-t-2xl border-x-0 px-4 pb-[calc(env(safe-area-inset-bottom)+1rem)] pt-3 sm:hidden"
          showCloseButton={false}
        >
          <div class="mx-auto mb-1 h-1.5 w-12 rounded-full bg-muted" />
          <SheetHeader class="space-y-1 text-left">
            <SheetTitle class="text-base">{resolvedActiveLane()?.label ?? t('reader.mediaControls')}</SheetTitle>
          </SheetHeader>

          {isMediaLane(resolvedActiveLane()) ? (
            <div class="mt-4 space-y-4">
              <div class="flex items-center gap-2">
                <Button
                  variant="outline"
                  size="sm"
                  onClick={() => resolvedActiveLane()!.onTogglePlay?.()}
                  class="h-10 rounded-full px-4"
                >
                  {resolvedActiveLane()!.isPlaying ? <Pause class="h-4 w-4" /> : <Play class="h-4 w-4" />}
                  <span>{resolvedActiveLane()!.isPlaying ? t('reader.pause') : t('reader.play')}</span>
                </Button>
                <Button
                  variant="outline"
                  size="sm"
                  onClick={() => resolvedActiveLane()!.onSeekRelative?.(-5)}
                  class="h-10 rounded-full px-4"
                >
                  <Rewind class="h-4 w-4" />
                  <span>-5s</span>
                </Button>
                <Button
                  variant="outline"
                  size="sm"
                  onClick={() => resolvedActiveLane()!.onSeekRelative?.(5)}
                  class="h-10 rounded-full px-4"
                >
                  <FastForward class="h-4 w-4" />
                  <span>+5s</span>
                </Button>
              </div>

              <div class="space-y-2">
                <div class="flex items-center justify-between gap-3 text-sm font-medium">
                  <span class="text-muted-foreground">{t('reader.timeline')}</span>
                  <span class="tabular-nums text-foreground/90">{resolvedActiveLane()!.valueText}</span>
                </div>
                <Slider
                  value={[resolvedActiveLane()!.value]}
                  onValueChange={(value: number[]) => resolvedActiveLane()!.onChange(value[0])}
                  max={Math.max(resolvedActiveLane()!.min ?? 0, resolvedActiveLane()!.max)}
                  min={resolvedActiveLane()!.min ?? 0}
                  step={resolvedActiveLane()!.step ?? 1}
                  class="h-2"
                  bufferedPercent={resolvedActiveLane()!.buffered}
                />
              </div>

              <div class="space-y-2">
                <div class="flex items-center justify-between gap-3 text-sm font-medium">
                  <span class="text-muted-foreground">{t('reader.volume')}</span>
                  <Button
                    variant="ghost"
                    size="sm"
                    onClick={() => resolvedActiveLane()!.onToggleMute?.()}
                    class="h-9 rounded-full px-3 text-foreground/80"
                  >
                    {resolvedActiveLane()!.isMuted ? <VolumeX class="h-4 w-4" /> : <Volume2 class="h-4 w-4" />}
                  </Button>
                </div>
                <Slider
                  value={[Math.max(0, Math.min(1, resolvedActiveLane()!.volume ?? 1))]}
                  onValueChange={(value: number[]) => resolvedActiveLane()!.onVolumeChange?.(value[0])}
                  max={1}
                  min={0}
                  step={0.01}
                  class="h-2"
                />
              </div>

              {resolvedActiveLane()!.subtitleOptions && resolvedActiveLane()!.subtitleOptions!.length > 0 ? (
                <div class="space-y-2">
                  <div class="flex items-center justify-between gap-3 text-sm font-medium">
                    <span class="text-muted-foreground">{t('reader.subtitle')}</span>
                    <span class="text-xs text-muted-foreground">
                      {(resolvedActiveLane()!.activeSubtitleIndexes?.length ?? 0) > 0
                        ? `${resolvedActiveLane()!.activeSubtitleIndexes?.length || 0}/${resolvedActiveLane()!.subtitleOptions!.length}`
                        : t('reader.off')}
                    </span>
                  </div>
                  <div class="flex flex-wrap gap-2">
                    <For each={resolvedActiveLane()!.subtitleOptions}>
                      {(option) => {
                        const isSelected = () => (resolvedActiveLane()!.activeSubtitleIndexes ?? []).includes(option.value);
                        return (
                          <Button
                            type="button"
                            variant={isSelected() ? 'default' : 'outline'}
                            size="sm"
                            class="rounded-lg"
                            onClick={() => resolvedActiveLane()!.onSubtitleChange?.(option.value)}
                          >
                            <Check class={cn("w-3 h-3 mr-1", isSelected() ? "opacity-100" : "opacity-0")} />
                            <span class="max-w-[14rem] truncate">{option.label}</span>
                          </Button>
                        );
                      }}
                    </For>
                  </div>
                </div>
              ) : null}

              {resolvedActiveLane()!.lyricsOptions && resolvedActiveLane()!.lyricsOptions!.length > 0 ? (
                <div class="space-y-2">
                  <div class="flex items-center justify-between gap-3 text-sm font-medium">
                    <span class="text-muted-foreground">{t('reader.lyrics')}</span>
                    <span class="text-xs text-muted-foreground">
                      {(resolvedActiveLane()!.activeLyricsIndexes?.length ?? 0) > 0
                        ? `${resolvedActiveLane()!.activeLyricsIndexes?.length || 0}/${resolvedActiveLane()!.lyricsOptions!.length}`
                        : t('reader.off')}
                    </span>
                  </div>
                  <div class="flex flex-wrap gap-2">
                    <For each={resolvedActiveLane()!.lyricsOptions}>
                      {(option) => {
                        const isSelected = () => (resolvedActiveLane()!.activeLyricsIndexes ?? []).includes(option.value);
                        return (
                          <Button
                            type="button"
                            variant={isSelected() ? 'default' : 'outline'}
                            size="sm"
                            class="rounded-lg"
                            onClick={() => resolvedActiveLane()!.onLyricsChange?.(option.value)}
                          >
                            <Check class={cn("w-3 h-3 mr-1", isSelected() ? "opacity-100" : "opacity-0")} />
                            <span class="max-w-[14rem] truncate">{option.label}</span>
                          </Button>
                        );
                      }}
                    </For>
                  </div>
                </div>
              ) : null}
            </div>
          ) : null}
        </SheetContent>
      </Sheet>
    </>
  );

  const desktopView = () => (
    <div
      data-reader-overlay="true"
      class={`
        absolute bottom-8 left-1/2 transform -translate-x-1/2 flex items-center gap-3 
        transition-all duration-250 ease-out z-50
        will-change-transform will-change-opacity
        ${props.showToolbar ? 'opacity-100 translate-y-0 pointer-events-auto' : 'opacity-0 translate-y-4 pointer-events-none'}
      `}
    >
      {resolvedActiveLane() ? (
        <div class="bg-[hsl(var(--background)/0.55)] backdrop-blur-xl border border-[hsl(var(--border)/0.8)] rounded-full px-3 py-2 shadow-lg">
          <div class="flex items-center gap-2">
            <For each={resolvedLanes()}>
              {(lane) => {
                const Icon = lane.icon;
                const isExpanded = () => resolvedActiveLane()?.id === lane.id;
                return (
                  <div class="flex items-center gap-1">
                    <Button
                      variant="ghost"
                      size="sm"
                      onClick={() => props.onToggleLane(lane.id)}
                      class={cn(
                        laneToggleButtonClass,
                        isExpanded() &&
                          'bg-white/45 text-foreground border border-white/70 shadow-[0_6px_18px_rgba(255,255,255,0.18)] dark:bg-[hsl(var(--background)/0.55)] dark:border-[hsl(var(--border)/0.85)] dark:shadow-xs'
                      )}
                      title={lane.label}
                    >
                      <Icon class="w-4 h-4" />
                    </Button>

                    <div
                      class={`
                        flex items-center gap-2 overflow-hidden
                        transition-all duration-250 ease-out origin-left
                        ${isExpanded() ? 'max-w-[84vw] sm:max-w-[560px] opacity-100 scale-100' : 'max-w-0 opacity-0 scale-95'}
                      `}
                    >
                      {lane.kind === 'video' || lane.kind === 'audio' ? (
                        <>
                          <Button
                            variant="ghost"
                            size="sm"
                            onClick={() => lane.onTogglePlay?.()}
                            class="rounded-full h-8 w-8 p-0 text-foreground transition-all duration-150 ease-out hover:bg-transparent hover:border-transparent hover:shadow-none"
                            title={lane.isPlaying ? t('reader.pause') : t('reader.play')}
                          >
                            {lane.isPlaying ? <Pause class="w-4 h-4" /> : <Play class="w-4 h-4" />}
                          </Button>
                          <Button
                            variant="ghost"
                            size="sm"
                            onClick={() => lane.onSeekRelative?.(-5)}
                            class="rounded-full h-8 w-8 p-0 text-foreground/80 transition-all duration-150 ease-out hover:bg-transparent hover:border-transparent hover:shadow-none hover:text-foreground"
                            title={t('reader.back5s')}
                          >
                            <Rewind class="w-4 h-4" />
                          </Button>
                          <Button
                            variant="ghost"
                            size="sm"
                            onClick={() => lane.onSeekRelative?.(5)}
                            class="rounded-full h-8 w-8 p-0 text-foreground/80 transition-all duration-150 ease-out hover:bg-transparent hover:border-transparent hover:shadow-none hover:text-foreground"
                            title={t('reader.forward5s')}
                          >
                            <FastForward class="w-4 h-4" />
                          </Button>
                        </>
                      ) : (
                        <>
                          <Button
                            variant="ghost"
                            size="sm"
                            onClick={() => props.onChangePage(props.currentPage - 1)}
                            disabled={props.currentPage <= 0}
                            class="rounded-full h-8 w-8 p-0 text-foreground/80 transition-all duration-150 ease-out hover:bg-transparent hover:border-transparent hover:shadow-none hover:text-foreground"
                            title={t('reader.prevPage')}
                          >
                            <ChevronLeft class="w-4 h-4" />
                          </Button>
                          <Button
                            variant="ghost"
                            size="sm"
                            onClick={() => props.onChangePage(props.currentPage + 1)}
                            disabled={props.currentPage + 1 >= props.totalPages}
                            class="rounded-full h-8 w-8 p-0 text-foreground/80 transition-all duration-150 ease-out hover:bg-transparent hover:border-transparent hover:shadow-none hover:text-foreground"
                            title={t('reader.nextPage')}
                          >
                            <ChevronRight class="w-4 h-4" />
                          </Button>
                        </>
                      )}

                      <Slider
                        value={[lane.value]}
                        onValueChange={(value: number[]) => lane.onChange(value[0])}
                        max={Math.max(lane.min ?? 0, lane.max)}
                        min={lane.min ?? 0}
                        step={lane.step ?? 1}
                        class="w-28 sm:w-52 h-2"
                        bufferedPercent={lane.kind !== 'book' ? lane.buffered : undefined}
                      />
                      <span
                        class={cn(
                          'text-sm whitespace-nowrap font-medium text-foreground text-right tabular-nums',
                          lane.kind === 'book' ? 'min-w-[44px]' : 'min-w-[84px]'
                        )}
                      >
                        {lane.valueText ?? `${Math.round(lane.value)}/${Math.round(lane.max)}`}
                      </span>

                      {lane.kind === 'video' || lane.kind === 'audio' ? (
                        <>
                          <Button
                            variant="ghost"
                            size="sm"
                            onClick={() => lane.onToggleMute?.()}
                            class="rounded-full h-8 w-8 p-0 text-foreground/80 transition-all duration-150 ease-out hover:bg-transparent hover:border-transparent hover:shadow-none hover:text-foreground"
                            title={lane.isMuted ? t('reader.unmute') : t('reader.mute')}
                          >
                            {lane.isMuted ? <VolumeX class="w-4 h-4" /> : <Volume2 class="w-4 h-4" />}
                          </Button>
                          <Slider
                            value={[Math.max(0, Math.min(1, lane.volume ?? 1))]}
                            onValueChange={(value: number[]) => lane.onVolumeChange?.(value[0])}
                            max={1}
                            min={0}
                            step={0.01}
                            class="w-16 sm:w-24 h-2"
                          />
                          {lane.sourceOptions && lane.sourceOptions.length > 1 ? (
                            <Popover>
                              <PopoverTrigger asChild>
                                <Button
                                  variant="ghost"
                                  size="sm"
                                  class="rounded-full h-8 w-8 p-0 text-foreground/80 transition-all duration-150 ease-out hover:bg-transparent hover:border-transparent hover:shadow-none hover:text-foreground"
                                  title={t('reader.switchSource')}
                                >
                                  <ListVideo class="w-4 h-4" />
                                </Button>
                              </PopoverTrigger>
                              <PopoverContent align="end" class="w-72 rounded-xl p-2">
                                <div class="space-y-1">
                                  <For each={lane.sourceOptions}>
                                    {(option) => (
                                      <Button
                                        type="button"
                                        variant={lane.activeSourceIndex === option.value ? 'default' : 'ghost'}
                                        size="sm"
                                        class="w-full justify-start rounded-lg"
                                        onClick={() => lane.onSourceChange?.(option.value)}
                                      >
                                        <span class="truncate">{option.label}</span>
                                      </Button>
                                    )}
                                  </For>
                                </div>
                              </PopoverContent>
                            </Popover>
                          ) : null}
                          {lane.subtitleOptions && lane.subtitleOptions.length > 0 ? (
                            <Popover>
                              <PopoverTrigger asChild>
                                <Button
                                  variant="ghost"
                                  size="sm"
                                  class={cn(
                                    "rounded-full h-8 w-8 p-0 transition-all duration-150 ease-out hover:bg-transparent hover:border-transparent hover:shadow-none hover:text-foreground",
                                    (lane.activeSubtitleIndexes?.length ?? 0) > 0 ? "text-foreground" : "text-foreground/80"
                                  )}
                                  title={t('reader.switchSubtitle')}
                                >
                                  <Captions class="w-4 h-4" />
                                </Button>
                              </PopoverTrigger>
                              <PopoverContent align="end" class="w-72 rounded-xl p-2">
                                <div class="space-y-1">
                                  <For each={lane.subtitleOptions}>
                                    {(option) => {
                                      const isSelected = () => (lane.activeSubtitleIndexes ?? []).includes(option.value);
                                      return (
                                        <Button
                                          type="button"
                                          variant={isSelected() ? 'default' : 'ghost'}
                                          size="sm"
                                          class="w-full justify-start rounded-lg"
                                          onClick={() => lane.onSubtitleChange?.(option.value)}
                                        >
                                          <Check class={cn("w-4 h-4 mr-2", isSelected() ? "opacity-100" : "opacity-0")} />
                                          <span class="truncate">{option.label}</span>
                                        </Button>
                                      );
                                    }}
                                  </For>
                                </div>
                              </PopoverContent>
                            </Popover>
                          ) : null}
                          {lane.lyricsOptions && lane.lyricsOptions.length > 0 ? (
                            <Popover>
                              <PopoverTrigger asChild>
                                <Button
                                  variant="ghost"
                                  size="sm"
                                  class={cn(
                                    "rounded-full h-8 w-8 p-0 transition-all duration-150 ease-out hover:bg-transparent hover:border-transparent hover:shadow-none hover:text-foreground",
                                    (lane.activeLyricsIndexes?.length ?? 0) > 0 ? "text-foreground" : "text-foreground/80"
                                  )}
                                  title={t('reader.switchLyrics')}
                                >
                                  <Music2 class="w-4 h-4" />
                                </Button>
                              </PopoverTrigger>
                              <PopoverContent align="end" class="w-72 rounded-xl p-2">
                                <div class="space-y-1">
                                  <For each={lane.lyricsOptions}>
                                    {(option) => {
                                      const isSelected = () => (lane.activeLyricsIndexes ?? []).includes(option.value);
                                      return (
                                        <Button
                                          type="button"
                                          variant={isSelected() ? 'default' : 'ghost'}
                                          size="sm"
                                          class="w-full justify-start rounded-lg"
                                          onClick={() => lane.onLyricsChange?.(option.value)}
                                        >
                                          <Check class={cn("w-4 h-4 mr-2", isSelected() ? "opacity-100" : "opacity-0")} />
                                          <span class="truncate">{option.label}</span>
                                        </Button>
                                      );
                                    }}
                                  </For>
                                </div>
                              </PopoverContent>
                            </Popover>
                          ) : null}
                        </>
                      ) : null}
                    </div>
                  </div>
                );
              }}
            </For>
          </div>
        </div>
      ) : null}

      <div class="bg-[hsl(var(--background)/0.55)] backdrop-blur-xl border border-[hsl(var(--border)/0.8)] rounded-full p-0 shadow-lg">
        <SettingsSheet />
      </div>

      {!props.isFavorited && (
        <div class="bg-[hsl(var(--background)/0.55)] backdrop-blur-xl border border-[hsl(var(--border)/0.8)] rounded-full p-0 shadow-lg">
          <Button
            variant="ghost"
            size="sm"
            onClick={props.onToggleFavorite}
            class={desktopIconButtonClass}
            title={t('reader.favorite')}
            aria-label={t('reader.favorite')}
          >
            <Heart class="w-4 h-4" />
          </Button>
        </div>
      )}
    </div>
  );

  return (
    <Show when={isMobile()} fallback={desktopView()}>
      {mobileView()}
    </Show>
  );
}
