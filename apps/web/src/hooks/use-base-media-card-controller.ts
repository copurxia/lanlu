import { createSignal, createTrackedEffect } from 'solid-js'
import { useAuth } from '@/contexts/AuthContext'
import { useConfirmContext } from '@/contexts/ConfirmProvider'
import { useToast } from '@/hooks/use-toast'
import { ArchiveService } from '@/lib/services/archive-service'
import { TankoubonService } from '@/lib/services/tankoubon-service'
import { appEvents, AppEvents } from '@/lib/utils/events'
import { logger } from '@/lib/utils/logger'
import type { BaseMediaCardType } from '@/components/ui/base-media-card.types'

const DEFAULT_COVER_ASPECT_RATIO = 3 / 4
const coverAspectRatioCache = new Map<string, number>()

function normalizeCoverAspectRatio(width: number, height: number): number {
  if (!Number.isFinite(width) || !Number.isFinite(height) || width <= 0 || height <= 0) {
    return DEFAULT_COVER_ASPECT_RATIO
  }
  return width / height
}

function getCachedCoverAspectRatio(src: string): number {
  if (!src) return DEFAULT_COVER_ASPECT_RATIO
  return coverAspectRatioCache.get(src) ?? DEFAULT_COVER_ASPECT_RATIO
}

function hasCachedCoverAspectRatio(src: string): boolean {
  return Boolean(src) && coverAspectRatioCache.has(src)
}

type UseBaseMediaCardControllerOptions = {
  hasImage: boolean
  id: string
  imageSrc: string
  isfavorite?: boolean
  isnew?: boolean
  onCoverAspectRatioChange?: (aspectRatio: number) => void
  onFavoriteToggle?: (id: string, isFavorite: boolean) => Promise<boolean>
  onRequestEnterSelection?: () => void
  onToggleSelect?: (selected: boolean) => void
  selectable: boolean
  selected: boolean
  selectionMode: boolean
  summary?: string
  t: (key: string) => string
  tags?: string
  title: string
  trackFavorite: () => void
  type: BaseMediaCardType
}

export function useBaseMediaCardController(options: UseBaseMediaCardControllerOptions) {
  const auth = useAuth()
  const { confirm } = useConfirmContext()
  const { error: showError } = useToast()

  const [isFavorite, setIsFavorite] = createSignal(Boolean(options.isfavorite))
  const [isNew, setIsNew] = createSignal(Boolean(options.isnew))
  const [favoriteLoading, setFavoriteLoading] = createSignal(false)
  const [isNewStatusLoading, setIsNewStatusLoading] = createSignal(false)
  const [deleting, setDeleting] = createSignal(false)
  const [imageError, setImageError] = createSignal(false)
  const [coverNaturalAspectRatio, setCoverNaturalAspectRatio] = createSignal(
    getCachedCoverAspectRatio(options.imageSrc)
  )
  const [displayTitle, setDisplayTitle] = createSignal(options.title)
  const [displaySummary, setDisplaySummary] = createSignal(options.summary || '')
  const [displayTags, setDisplayTags] = createSignal(options.tags || '')
  const [editOpen, setEditOpenSignal] = createSignal(false)
  const [menuOpen, setMenuOpenSignal] = createSignal(false)
  const [menuPosition, setMenuPosition] = createSignal({ x: 0, y: 0 })
  const [previewOpen, setPreviewOpenSignal] = createSignal(false)
  let hasMeasuredCoverAspectRatio = false

  const isAdmin = () => auth.user?.isAdmin === true
  const canEdit = () => auth.isAuthenticated
  const canDelete = () => (options.type === 'archive' ? isAdmin() : auth.isAuthenticated)

  createTrackedEffect(() => {
    setDisplayTitle(options.title)
    setDisplaySummary(options.summary || '')
    setDisplayTags(options.tags || '')
  })

  createTrackedEffect(() => {
    setIsFavorite(Boolean(options.isfavorite))
    setIsNew(Boolean(options.isnew))
  })

  createTrackedEffect(() => {
    const src = options.imageSrc
    setImageError(false)
    hasMeasuredCoverAspectRatio = false
    setCoverNaturalAspectRatio(getCachedCoverAspectRatio(src))
  })

  createTrackedEffect(() => {
    if (!options.onCoverAspectRatioChange || !options.hasImage || imageError()) return
    const src = options.imageSrc
    if (!hasMeasuredCoverAspectRatio && !hasCachedCoverAspectRatio(src)) return
    options.onCoverAspectRatioChange(coverNaturalAspectRatio())
  })

  const emitRefresh = () => {
    appEvents.emit(AppEvents.ARCHIVES_REFRESH)
  }

  const handleImageLoad = (event: Event) => {
    const element = event.currentTarget as HTMLImageElement
    const nextAspectRatio = normalizeCoverAspectRatio(
      element.naturalWidth || element.width,
      element.naturalHeight || element.height
    )
    const imageSrc = options.imageSrc
    if (imageSrc) {
      coverAspectRatioCache.set(imageSrc, nextAspectRatio)
    }
    hasMeasuredCoverAspectRatio = true

    setCoverNaturalAspectRatio((current) => {
      if (Math.abs(current - nextAspectRatio) < 0.001) return current
      return nextAspectRatio
    })
  }

  const handleImageError = () => {
    setImageError(true)
    setCoverNaturalAspectRatio(DEFAULT_COVER_ASPECT_RATIO)
  }

  const toggleSelected = (nextSelected?: boolean) => {
    if (!options.selectable || !options.onToggleSelect) return
    const value = typeof nextSelected === 'boolean' ? nextSelected : !options.selected
    if (value && !options.selectionMode) options.onRequestEnterSelection?.()
    options.onToggleSelect(value)
  }

  const toggleFavorite = async () => {
    if (favoriteLoading() || !options.onFavoriteToggle) return
    setFavoriteLoading(true)
    try {
      const success = await options.onFavoriteToggle(options.id, isFavorite())
      if (!success) return

      const nextFavorite = !isFavorite()
      setIsFavorite(nextFavorite)
      if (nextFavorite) {
        options.trackFavorite()
      }
    } catch (error) {
      logger.operationFailed('toggle favorite', error, { id: options.id, type: options.type })
    } finally {
      setFavoriteLoading(false)
    }
  }

  const handleContextMenu = (event: MouseEvent) => {
    event.preventDefault()
    event.stopPropagation()
    if (options.selectionMode) return
    setMenuPosition({ x: event.clientX, y: event.clientY })
    setMenuOpenSignal(true)
  }

  const handleDownload = () => {
    if (options.type !== 'archive') return
    void ArchiveService.downloadArchive(options.id)
  }

  const handleToggleReadStatus = async () => {
    if (options.type !== 'archive' || isNewStatusLoading()) return
    setIsNewStatusLoading(true)
    try {
      if (isNew()) {
        await ArchiveService.clearIsNew(options.id)
      } else {
        await ArchiveService.setIsNew(options.id)
      }
      setIsNew(!isNew())
      emitRefresh()
    } catch (error) {
      logger.operationFailed('toggle archive read status', error, { id: options.id })
      showError(isNew() ? options.t('archive.markAsReadFailed') : options.t('archive.markAsNewFailed'))
    } finally {
      setIsNewStatusLoading(false)
    }
  }

  const handleOpenEdit = () => {
    if (!canEdit()) {
      showError(options.t('library.loginRequired'))
      return
    }
    setEditOpenSignal(true)
  }

  const handleDelete = async () => {
    if (!canDelete()) {
      showError(
        options.type === 'archive' ? options.t('common.accessDenied') : options.t('library.loginRequired')
      )
      return
    }
    if (deleting()) return

    const confirmed = await confirm({
      title: options.type === 'archive' ? options.t('common.delete') : options.t('tankoubon.deleteConfirmTitle'),
      description:
        options.type === 'archive'
          ? `${options.t('common.delete')} ${options.t('archive.archiveLabel')}: "${displayTitle()}"`
          : options.t('tankoubon.deleteConfirmMessage'),
      confirmText: options.t('common.delete'),
      cancelText: options.t('common.cancel'),
      variant: 'destructive',
    })
    if (!confirmed) return

    setDeleting(true)
    try {
      if (options.type === 'archive') {
        await ArchiveService.deleteArchive(options.id)
      } else {
        await TankoubonService.deleteTankoubon(options.id)
      }
      emitRefresh()
    } catch (error) {
      logger.operationFailed('delete from card menu', error, { id: options.id, type: options.type })
      showError(options.t('common.error'))
    } finally {
      setDeleting(false)
    }
  }

  const handleEditSaved = (next: { summary: string; tags: string; title: string }) => {
    setDisplayTitle(next.title)
    setDisplaySummary(next.summary)
    setDisplayTags(next.tags)
  }

  const setEditOpen = (open: boolean) => setEditOpenSignal(open)
  const setMenuOpen = (open: boolean) => setMenuOpenSignal(open)
  const setPreviewOpen = (open: boolean) => setPreviewOpenSignal(open)

  return {
    get canDelete() {
      return canDelete()
    },
    get canEdit() {
      return canEdit()
    },
    get coverNaturalAspectRatio() {
      return coverNaturalAspectRatio()
    },
    get deleting() {
      return deleting()
    },
    get displaySummary() {
      return displaySummary()
    },
    get displayTags() {
      return displayTags()
    },
    get displayTitle() {
      return displayTitle()
    },
    get editOpen() {
      return editOpen()
    },
    get favoriteLoading() {
      return favoriteLoading()
    },
    get imageError() {
      return imageError()
    },
    get isFavorite() {
      return isFavorite()
    },
    get isNew() {
      return isNew()
    },
    get isNewStatusLoading() {
      return isNewStatusLoading()
    },
    get menuOpen() {
      return menuOpen()
    },
    get menuPosition() {
      return menuPosition()
    },
    get previewOpen() {
      return previewOpen()
    },
    get readStatusText() {
      return isNewStatusLoading()
        ? options.t('common.loading')
        : isNew()
          ? options.t('archive.markAsRead')
          : options.t('archive.markAsNew')
    },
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
  }
}
