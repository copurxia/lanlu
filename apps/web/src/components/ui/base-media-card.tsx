import { createMemo, createSignal, For, onSettled, Show } from 'solid-js'
import { useNavigate } from '@solidjs/router'
import { Check, Eye, FolderPlus, Heart, Square } from '@lucide/solid'
import { Badge } from '@/components/ui/badge'
import { Button } from '@/components/ui/button'
import { Card } from '@/components/ui/card'
import { BaseMediaCardEditController } from '@/components/ui/base-media-card-edit-controller'
import { MediaCardActions } from '@/components/ui/media-card-actions'
import type { BaseMediaCardProps } from '@/components/ui/base-media-card.types'
import { useLanguage } from '@/contexts/LanguageContext'
import { useBaseMediaCardController } from '@/hooks/use-base-media-card-controller'
import { useRecommendationTracker } from '@/hooks/use-recommendation-tracker'
import { useLongPress } from '@/components/ui/unified-menu'
import { ArchiveService } from '@/lib/services/archive-service'
import { buildReaderPath } from '@/lib/utils/reader'
import { cn } from '@/lib/utils/utils'
import { parseTags, stripNamespace } from '@/lib/utils/tag-utils'

export type { BaseMediaCardProps } from '@/components/ui/base-media-card.types'

export function BaseMediaCard(props: BaseMediaCardProps) {
  const progress = () => props.progress ?? 0
  const isnew = () => props.isnew ?? false
  const isfavorite = () => props.isfavorite ?? false
  const index = () => props.index ?? 0
  const priority = () => props.priority ?? false
  const hideMetaOnMobile = () => props.hideMetaOnMobile ?? false
  const disableContentVisibility = () => props.disableContentVisibility ?? false
  const disableFavorite = () => props.disableFavorite ?? false
  const disableEdit = () => props.disableEdit ?? false
  const disableDelete = () => props.disableDelete ?? false
  const disableReadStatus = () => props.disableReadStatus ?? false
  const selectable = () => props.selectable ?? false
  const selectionMode = () => props.selectionMode ?? false
  const selected = () => props.selected ?? false

  const imageSrc = createMemo(() =>
    props.thumbnailUrl && props.thumbnailUrl.trim().length > 0
      ? props.thumbnailUrl
      : ArchiveService.getAssetUrl(props.thumbnailAssetId)
  )
  const hasImage = createMemo(() => imageSrc().trim().length > 0)

  const navigate = useNavigate()
  const language = useLanguage()
  const t = language.t
  const tracker = useRecommendationTracker({
    get id() {
      return props.id
    },
    get type() {
      return props.type
    },
    get recommendationContext() {
      return props.recommendationContext
    },
    get onOpenReader() {
      return props.onRecommendationOpenReader
    },
    get onOpenDetails() {
      return props.onRecommendationOpenDetails
    },
    get onFavorite() {
      return props.onRecommendationFavorite
    },
  })
  const { trackOpenDetails, trackOpenReader, trackFavorite } = tracker

  const controller = useBaseMediaCardController({
    get hasImage() {
      return hasImage()
    },
    get id() {
      return props.id
    },
    get imageSrc() {
      return imageSrc()
    },
    get isfavorite() {
      return isfavorite()
    },
    get isnew() {
      return isnew()
    },
    get onCoverAspectRatioChange() {
      return props.onCoverAspectRatioChange
    },
    get onFavoriteToggle() {
      return props.onFavoriteToggle
    },
    get onRequestEnterSelection() {
      return props.onRequestEnterSelection
    },
    get onToggleSelect() {
      return props.onToggleSelect
    },
    get selectable() {
      return selectable()
    },
    get selected() {
      return selected()
    },
    get selectionMode() {
      return selectionMode()
    },
    get summary() {
      return props.summary
    },
    get t() {
      return t
    },
    get tags() {
      return props.tags
    },
    get title() {
      return props.title
    },
    get trackFavorite() {
      return trackFavorite
    },
    get type() {
      return props.type
    },
  })
  const {
    handleContextMenu,
    handleDelete,
    handleDownload,
    handleEditSaved,
    handleImageError,
    handleImageLoad,
    handleOpenEdit,
    handleToggleReadStatus,
    setEditOpen,
    setMenuOpen,
    setPreviewOpen,
    toggleFavorite,
    toggleSelected,
  } = controller

  const allTags = createMemo(() => parseTags(controller.displayTags))
  const displayAllTags = createMemo(() => allTags().map(stripNamespace))
  const maxHoverTags = createMemo(() => (controller.displaySummary ? 5 : 8))
  const hoverTags = createMemo(() => {
    return allTags()
      .filter((tag) => {
        const stripped = stripNamespace(tag).toLowerCase()
        return !stripped.includes('source') && !tag.toLowerCase().includes('source')
      })
      .slice(0, maxHoverTags())
  })
  const hoverTitleParts = createMemo(() => {
    return [
      displayAllTags().length > 0 ? `${t('archive.tags')}: ${displayAllTags().join(', ')}` : '',
      controller.displaySummary ? `${t('archive.summary')}: ${controller.displaySummary}` : '',
    ].filter(Boolean)
  })

  const shouldEntranceAnimate = () => index() < 24
  const animationDelay = () => (shouldEntranceAnimate() ? Math.min(index() * 50, 500) : 0)
  const detailPath = () =>
    props.detailPath || (props.type === 'archive' ? `/archive?id=${props.id}` : `/tankoubon?id=${props.id}`)
  const readerTargetId = () => (props.type === 'archive' ? props.id : props.thumbnailId)
  const readerPath = () =>
    props.readerPath ||
    (readerTargetId()
      ? buildReaderPath(
          readerTargetId(),
          props.type === 'archive' ? progress() : undefined,
          props.type !== 'archive' ? props.id : undefined
        )
      : detailPath())
  const progressPercent = () => (props.pagecount > 0 ? Math.round((progress() / props.pagecount) * 100) : 0)
  const [touchInputEnabled, setTouchInputEnabled] = createSignal(false)
  const effectiveCanDelete = () => !disableDelete() && controller.canDelete
  const effectiveCanEdit = () => !disableEdit() && controller.canEdit
  const effectiveCanToggleFavorite = () => !disableFavorite() && Boolean(props.onFavoriteToggle)
  const effectiveCanDownload = () => props.canDownload ?? (props.type === 'archive' || Boolean(props.onDownload))

  let previewTimer: ReturnType<typeof setTimeout> | null = null

  onSettled(() => {
    let mediaQuery: MediaQueryList | undefined
    const update = () => {
      setTouchInputEnabled(Boolean(mediaQuery?.matches || navigator.maxTouchPoints > 0))
    }
    if (typeof window !== 'undefined') {
      mediaQuery = window.matchMedia?.('(pointer: coarse)')
      update()
      mediaQuery?.addEventListener?.('change', update)
    }
    return () => {
      mediaQuery?.removeEventListener?.('change', update)
      if (previewTimer) {
        clearTimeout(previewTimer)
        previewTimer = null
      }
    }
  })

  const navigateToReader = () => {
    trackOpenReader()
    navigate(readerPath())
  }

  const navigateToDetails = () => {
    trackOpenDetails()
    navigate(detailPath())
  }

  // 移动端长按处理：显示菜单
  const handleLongPressMenu = () => {
    if (selectionMode()) return
    setPreviewOpen(false)
    setMenuOpen(true)
  }

  // 长按菜单的触摸事件（1500ms触发）
  const longPressMenuHandlers = useLongPress(handleLongPressMenu, { threshold: 1500 })

  // 触摸开始：启动预览定时器（200ms后显示预览）
  const handleTouchStart = (event: TouchEvent) => {
    if (selectionMode()) return
    longPressMenuHandlers.onTouchStart(event)

    // 200ms后显示预览浮层
    previewTimer = setTimeout(() => {
      setPreviewOpen(true)
    }, 200)
  }

  // 触摸结束：清除预览定时器（但不关闭浮层）
  const handleTouchEnd = () => {
    longPressMenuHandlers.onTouchEnd()
    if (previewTimer) {
      clearTimeout(previewTimer)
      previewTimer = null
    }
    // 不关闭浮层，让用户可以继续查看
  }

  // 触摸移动：清除预览定时器（但不关闭浮层）
  const handleTouchMove = () => {
    longPressMenuHandlers.onTouchMove()
    if (previewTimer) {
      clearTimeout(previewTimer)
      previewTimer = null
    }
    // 不关闭浮层，让用户可以继续查看
  }

  // 菜单打开状态变化处理
  const handleMenuOpenChange = (open: boolean) => {
    setMenuOpen(open)
    // 菜单打开时关闭预览浮层
    if (open) {
      setPreviewOpen(false)
    }
  }

  const rootStyle = (): Record<string, string | undefined> => ({
    'animation-delay': shouldEntranceAnimate() ? `${animationDelay()}ms` : undefined,
    ...(disableContentVisibility()
      ? {}
      : {
          'content-visibility': 'auto',
          'contain-intrinsic-size': '220px 420px',
        }),
  })

  return (
    <>
      {controller.menuOpen ? (
        <MediaCardActions
          canDelete={effectiveCanDelete()}
          canDownload={effectiveCanDownload()}
          canEdit={effectiveCanEdit()}
          canToggleFavorite={effectiveCanToggleFavorite()}
          deleting={controller.deleting}
          favoriteLoading={controller.favoriteLoading}
          isFavorite={controller.isFavorite}
          isNew={controller.isNew}
          isNewStatusLoading={controller.isNewStatusLoading}
          menuOpen={controller.menuOpen}
          menuPosition={controller.menuPosition}
          onDelete={handleDelete}
          onDownload={props.onDownload || handleDownload}
          onAddToCategory={props.onAddToCategory}
          hideDownloadAction={props.hideDownloadAction}
          onOpenChange={handleMenuOpenChange}
          onOpenEdit={handleOpenEdit}
          onToggleFavorite={toggleFavorite}
          onToggleReadStatus={disableReadStatus() ? async () => {} : handleToggleReadStatus}
          onUseMultiSelect={() => toggleSelected(true)}
          onStartReading={navigateToReader}
          readStatusText={controller.readStatusText}
          readerTargetId={readerTargetId()}
          extraMenuItems={props.extraMenuItems}
          selectable={selectable()}
          selectionMode={selectionMode()}
          showDeleteAction={!disableDelete()}
          showEditAction={!disableEdit()}
          showFavoriteAction={!disableFavorite()}
          showReadStatusAction={!disableReadStatus()}
          t={t}
          type={props.type}
        />
      ) : null}

      <div
        class={[
          'group cursor-pointer motion-reduce:animate-none',
          shouldEntranceAnimate() ? 'motion-safe:animate-archive-card-in' : '',
        ].filter(Boolean).join(' ')}
        style={rootStyle()}
        title={hoverTitleParts().length > 0 ? `${controller.displayTitle}\n${hoverTitleParts().join('\n')}` : controller.displayTitle}
        onClick={(event) => {
          // 关闭预览浮层
          setPreviewOpen(false)

          if (selectionMode() && selectable()) {
            event.preventDefault()
            toggleSelected()
            return
          }
          navigateToReader()
        }}
        onContextMenu={(event) => {
          event.preventDefault()
          handleContextMenu(event)
        }}
        onTouchStart={touchInputEnabled() ? handleTouchStart : undefined}
        onTouchEnd={touchInputEnabled() ? handleTouchEnd : undefined}
        onTouchMove={touchInputEnabled() ? handleTouchMove : undefined}
      >
        <Card class={cn('overflow-hidden bg-transparent transition-[box-shadow,border-color,transform] duration-300 ease-out group-hover:-translate-y-0.5 group-hover:shadow-lg dark:bg-transparent', props.surfaceClassName)}>
          <div
            class="bg-muted relative group"
            style={props.coverHeight != null ? { height: `${props.coverHeight}px` } : { 'aspect-ratio': String(controller.coverNaturalAspectRatio) }}
          >
            {!controller.imageError && hasImage() ? (
              <img
                src={imageSrc()}
                alt={controller.displayTitle}
                class="absolute inset-0 h-full w-full object-cover select-none transition-transform duration-300 ease-out group-hover:scale-105"
                loading={priority() ? 'eager' : 'lazy'}
                decoding="async"
                draggable={false}
                style={{
                  '-webkit-touch-callout': 'none',
                  '-webkit-user-select': 'none',
                  'user-select': 'none',
                }}
                onLoad={handleImageLoad}
                onContextMenu={(event: Event) => event.preventDefault()}
                onDragStart={(event: Event) => event.preventDefault()}
                onError={handleImageError}
              />
            ) : (
              <div class="absolute inset-0 flex items-center justify-center">
                <span class="text-muted-foreground">{t('archive.noCover')}</span>
              </div>
            )}

            {selectionMode() && !selected() && (
              <div class="absolute inset-0 z-1 bg-black/45 pointer-events-none motion-safe:animate-fade-in" />
            )}

            {props.badge && (
              <div
                class={[
                  'absolute top-2 z-30 transition-[left] duration-200 ease-out',
                  selectable() ? (selectionMode() || selected() ? 'left-11' : 'left-2 md:group-hover:left-11') : 'left-2',
                ].join(' ')}
              >
                {props.badge}
              </div>
            )}

            {selectable() && (
              <div
                class={[
                  'absolute top-2 left-2 z-40 transition-all duration-200 ease-out',
                  selectionMode() || selected()
                    ? 'opacity-100 translate-y-0 pointer-events-auto'
                    : 'opacity-0 -translate-y-1 pointer-events-none md:group-hover:opacity-100 md:group-hover:translate-y-0 md:group-hover:pointer-events-auto',
                ].join(' ')}
              >
                <button
                  type="button"
                  class={[
                    'inline-flex h-7 w-7 items-center justify-center rounded-full border transition-[background-color,border-color,color,transform] duration-150 ease-out active:scale-90',
                    selected()
                      ? 'bg-primary text-primary-foreground border-primary/60 shadow-xs'
                      : 'bg-black/50 text-white border-white/40 hover:bg-black/65',
                  ].join(' ')}
                  onClick={(event) => {
                    event.stopPropagation()
                    toggleSelected()
                  }}
                  aria-label={selected() ? t('home.unselectItem') : t('home.selectItem')}
                  title={selected() ? t('home.unselectItem') : t('home.selectItem')}
                >
                  {selected() ? <Check class="h-4 w-4" /> : <Square class="h-4 w-4" />}
                </button>
              </div>
            )}

            {controller.isNew && (
              <Badge class="absolute top-2 right-2 z-30 bg-red-500">
                {t('archive.new')}
              </Badge>
            )}

            {props.extraBadge && <div class="absolute bottom-2 right-2 z-30">{props.extraBadge}</div>}

            <div
              class={[
                'absolute bottom-3 left-3 z-20 items-center gap-2',
                'flex',
                'opacity-0 translate-y-1 transition-all duration-200 ease-out',
                'group-hover:opacity-100 group-hover:translate-y-0',
                controller.previewOpen ? 'opacity-100 translate-y-0' : '',
              ].join(' ')}
              onClick={(event) => event.stopPropagation()}
            >
              <Button
                size="icon"
                variant="secondary"
                class="h-8 w-8 bg-white/15 text-white hover:bg-white/25"
                aria-label={props.detailsLabel || t('archive.details')}
                title={props.detailsLabel || t('archive.details')}
                onClick={navigateToDetails}
              >
                <Eye class="h-4 w-4" />
              </Button>
              {!disableFavorite() && (
                <Button
                  type="button"
                  size="icon"
                  variant="secondary"
                  class={[
                    'h-8 w-8 bg-white/15 text-white hover:bg-white/25',
                    controller.isFavorite ? 'text-red-400' : '',
                  ].filter(Boolean).join(' ')}
                  aria-label={controller.isFavorite ? t('common.unfavorite') : t('common.favorite')}
                  title={controller.isFavorite ? t('common.unfavorite') : t('common.favorite')}
                  disabled={controller.favoriteLoading || !effectiveCanToggleFavorite()}
                  onClick={async (event: MouseEvent) => {
                    event.stopPropagation()
                    await toggleFavorite()
                  }}
                >
                  <Heart class={`h-4 w-4 ${controller.isFavorite ? 'fill-current' : ''}`} />
                </Button>
              )}
              <Show when={props.onAddToCategory}>
                <Button
                  type="button"
                  size="icon"
                  variant="secondary"
                  class="h-8 w-8 bg-white/15 text-white hover:bg-white/25"
                  aria-label={t('archive.addToCategory')}
                  title={t('archive.addToCategory')}
                  onClick={(event: MouseEvent) => {
                    event.stopPropagation()
                    props.onAddToCategory?.()
                  }}
                >
                  <FolderPlus class="h-4 w-4" />
                </Button>
              </Show>
            </div>

            <div
              class={[
                'pointer-events-none absolute inset-0 z-10 flex items-end bg-linear-to-t from-black/70 via-black/30 to-transparent transition-opacity duration-200 ease-out',
                'opacity-0 group-hover:opacity-100',
                controller.previewOpen ? 'opacity-100' : '',
              ].join(' ')}
            >
              {(allTags().length > 0 || controller.displaySummary) && (
                <div class="w-full p-3 pb-12 space-y-2">
                  {allTags().length > 0 && (
                    <div
                      class={[
                        'flex flex-wrap gap-1 overflow-hidden',
                        controller.displaySummary ? 'max-h-[48px]' : 'max-h-[72px]',
                      ].join(' ')}
                    >
                      <For each={hoverTags()}>
                        {(tag) => (
                          <span class="rounded bg-white/15 px-1.5 py-0.5 text-[11px] text-white">
                            {stripNamespace(tag)}
                          </span>
                        )}
                      </For>
                      {allTags().length > hoverTags().length && (
                        <span class="rounded bg-white/15 px-1.5 py-0.5 text-[11px] text-white">
                          +{allTags().length - hoverTags().length}
                        </span>
                      )}
                    </div>
                  )}
                  {controller.displaySummary && (
                    <div class="text-[11px] leading-snug text-white/90 line-clamp-3">{controller.displaySummary}</div>
                  )}
                </div>
              )}
            </div>
          </div>
        </Card>

        <div class="pt-4">
          <div class="h-5 mb-2">
            <button
              type="button"
              class="block w-full truncate text-left font-semibold text-sm transition-colors duration-150 hover:underline hover:decoration-current hover:underline-offset-4"
              title={controller.displayTitle}
              aria-label={controller.displayTitle}
              onClick={(event) => {
                event.stopPropagation()
                navigateToDetails()
              }}
            >
              {controller.displayTitle}
            </button>
          </div>
          <div class={['text-xs text-muted-foreground', hideMetaOnMobile() ? 'hidden sm:block' : '', 'mt-1'].join(' ')}>
            {props.pagesLabel || t('archive.pages').replace('{count}', String(props.pagecount))}
            {progress() > 0 && props.pagecount > 0 && ` • ${progressPercent()}% ${t('common.read')}`}
          </div>
        </div>
      </div>

      {controller.editOpen ? (
        <BaseMediaCardEditController
          id={props.id}
          initialSummary={controller.displaySummary}
          initialTags={controller.displayTags}
          initialTitle={controller.displayTitle}
          onOpenChange={setEditOpen}
          onSaved={handleEditSaved}
          thumbnailAssetId={props.thumbnailAssetId}
          type={props.type}
        />
      ) : null}
    </>
  )
}
