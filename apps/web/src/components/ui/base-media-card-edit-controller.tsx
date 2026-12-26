import { createSignal, createTrackedEffect, onSettled, Show } from 'solid-js'
import { ArchiveMetadataEditDialog } from '@/components/archive/ArchiveMetadataEditDialog'
import type { BaseMediaCardType } from '@/components/ui/base-media-card.types'
import { useConfirmContext } from '@/contexts/ConfirmProvider'
import { useLanguage } from '@/contexts/LanguageContext'
import { useToast } from '@/hooks/use-toast'
import { ArchiveService } from '@/lib/services/archive-service'
import { ChunkedUploadService } from '@/lib/services/chunked-upload-service'
import { PluginService } from '@/lib/services/plugin-service'
import { TankoubonService } from '@/lib/services/tankoubon-service'
import { TaskPoolService } from '@/lib/services/taskpool-service'
import { getCoverAssetId } from '@/lib/utils/archive-assets'
import { appEvents, AppEvents } from '@/lib/utils/events'
import { logger } from '@/lib/utils/logger'
import { buildMetadataAssetInputs } from '@/lib/utils/metadata'
import { extractApiError } from '@/lib/utils/api-utils'
import {
  applyAssetPreviewValue,
  normalizeMetadataPluginChildren,
  normalizeMetadataPluginTags,
  parseMetadataAssetId,
  parseMetadataPluginPreviewResult,
  parseMetadataPluginRpcSelectRequest,
  splitMetadataTagList,
} from '@/lib/utils/metadata-plugin-preview'
import type { Plugin } from '@/lib/services/plugin-service'
import type { Archive, MetadataPagePatch } from '@/types/archive'
import type { RpcSelectRequest } from '@/types/metadata-plugin'
import type { TankoubonMemberMetadataPatch } from '@/types/tankoubon'

type BaseMediaCardEditControllerProps = {
  id: string
  initialSummary: string
  initialTags: string
  initialTitle: string
  onOpenChange: (open: boolean) => void
  onSaved: (next: { summary: string; tags: string; title: string }) => void
  thumbnailAssetId?: number
  type: BaseMediaCardType
  archives?: Archive[]
  onArchiveEdit?: (archive: Archive) => void
  onArchiveRemove?: (archive: Archive) => void | Promise<void>
  isRemovingArchiveId?: string | null
}

export function BaseMediaCardEditController(props: BaseMediaCardEditControllerProps) {
  const languageContext = useLanguage()
  const t = languageContext.t
  const { error: showError } = useToast()
  const { confirm } = useConfirmContext()
  const [editSaving, setEditSaving] = createSignal(false)
  const [editTitle, setEditTitle] = createSignal(props.initialTitle)
  const [editSummary, setEditSummary] = createSignal(props.initialSummary)
  const [editTags, setEditTags] = createSignal<string[]>(splitMetadataTagList(props.initialTags))
  const [editCover, setEditCover] = createSignal('')
  const [editBackdrop, setEditBackdrop] = createSignal('')
  const [editClearlogo, setEditClearlogo] = createSignal('')
  const [editAssetCoverId, setEditAssetCoverId] = createSignal('')
  const [editAssetBackdropId, setEditAssetBackdropId] = createSignal('')
  const [editAssetClearlogoId, setEditAssetClearlogoId] = createSignal('')
  const [coverUploading, setCoverUploading] = createSignal(false)
  const [backdropUploading, setBackdropUploading] = createSignal(false)
  const [clearlogoUploading, setClearlogoUploading] = createSignal(false)
  const [metadataPlugins, setMetadataPlugins] = createSignal<Plugin[]>([])
  const [selectedMetadataPlugin, setSelectedMetadataPlugin] = createSignal('')
  const [metadataPluginParam, setMetadataPluginParam] = createSignal('')
  const [isMetadataPluginRunning, setIsMetadataPluginRunning] = createSignal(false)
  const [metadataPluginProgress, setMetadataPluginProgress] = createSignal<number | null>(null)
  const [metadataPluginMessage, setMetadataPluginMessage] = createSignal('')
  const [metadataArchivePatches, setMetadataArchivePatches] = createSignal<TankoubonMemberMetadataPatch[]>([])
  const [metadataPreviewPages, setMetadataPreviewPages] = createSignal<MetadataPagePatch[]>([])
  const [archivePages, setArchivePages] = createSignal<MetadataPagePatch[]>([])
  const [rpcSelectTaskId, setRpcSelectTaskId] = createSignal<number | null>(null)
  const [rpcSelectRequest, setRpcSelectRequest] = createSignal<RpcSelectRequest | null>(null)
  const [rpcSelectSelectedIndex, setRpcSelectSelectedIndex] = createSignal<number | null>(null)
  const [rpcSelectRemainingSeconds, setRpcSelectRemainingSeconds] = createSignal<number | null>(null)
  const resolvedRpcSelectRequestIds = new Set<string>()
  const [internalArchives, setInternalArchives] = createSignal<Archive[]>([])
  const [editingArchive, setEditingArchive] = createSignal<Archive | null>(null)
  const [internalRemovingArchiveId, setInternalRemovingArchiveId] = createSignal<string | null>(null)
  const isArchivesControlled = () => props.archives !== undefined

  const clearRpcSelectState = () => {
    setRpcSelectRequest(null)
    setRpcSelectTaskId(null)
    setRpcSelectSelectedIndex(null)
    setRpcSelectRemainingSeconds(null)
  }

  onSettled(() => {
    let cancelled = false

    ;(async () => {
      try {
        const metas = await PluginService.getMetadataPlugins()
        if (cancelled) return
        setMetadataPlugins(metas)
        if (metas.length > 0) {
          setSelectedMetadataPlugin((current) => current || metas[0].namespace)
        }
      } catch (error) {
        logger.apiError('load metadata plugins (card)', error)
      }
    })()

    return () => {
      cancelled = true
    }
  })

  createTrackedEffect(() => {
    if (!rpcSelectRequest() || rpcSelectRemainingSeconds() == null) return
    if ((rpcSelectRemainingSeconds() as number) <= 0) {
      clearRpcSelectState()
      return
    }

    const timer = window.setTimeout(() => {
      setRpcSelectRemainingSeconds((current) => {
        if (current == null) return null
        return Math.max(0, current - 1)
      })
    }, 1000)

    return () => window.clearTimeout(timer)
  })

  createTrackedEffect(() => {
    const id = props.id
    const thumbnailAssetId = props.thumbnailAssetId
    const type = props.type
    const language = languageContext.language
    const archivesControlled = props.archives !== undefined
    const fallbackCoverId =
      typeof thumbnailAssetId === 'number' && Number.isFinite(thumbnailAssetId) && thumbnailAssetId > 0
        ? String(Math.trunc(thumbnailAssetId))
        : ''
    setEditAssetCoverId(fallbackCoverId)
    setEditAssetBackdropId('')
    setEditAssetClearlogoId('')
    setInternalArchives([])

    let cancelled = false
    ;(async () => {
      try {
        if (type === 'archive') {
          const meta = await ArchiveService.getMetadata(id, undefined, { includePages: true })
          if (cancelled) return
          setEditAssetCoverId(String(getCoverAssetId(meta) || ''))
          setEditAssetBackdropId(String(meta.assets?.backdrop || ''))
          setEditAssetClearlogoId(String(meta.assets?.clearlogo || ''))
          if (meta.pages && meta.pages.length > 0) {
            const resolvedPages = meta.pages.map((p) => {
              // Layer 1: page.thumb is a metadata asset reference
              let thumbUrl = ''
              const rawThumb = (p.thumb || '').trim()
              if (rawThumb) {
                if (/^\d+$/.test(rawThumb)) {
                  // Pure digits → asset ID
                  thumbUrl = `/api/assets/${rawThumb}`
                } else if (rawThumb.startsWith('/api/') || rawThumb.startsWith('http')) {
                  // Already a valid URL
                  thumbUrl = rawThumb
                }
              }
              // Layer 2: fallback to entry_path (page file) as image source
              if (!thumbUrl && p.entry_path) {
                thumbUrl = ArchiveService.getPageUrl(id, p.entry_path)
              }
              return { ...p, thumb: thumbUrl || undefined }
            })
            setArchivePages(resolvedPages)
          }
          return
        }

        const tank = await TankoubonService.getMetadata(id)
        if (cancelled) return
        setEditAssetCoverId(String(getCoverAssetId(tank) || ''))
        setEditAssetBackdropId(String(tank.assets?.backdrop || ''))
        setEditAssetClearlogoId(String(tank.assets?.clearlogo || ''))

        if (!archivesControlled) {
          try {
            const result = await ArchiveService.search({
              tankoubon_id: id,
              sortby: 'tank_order',
              order: 'asc',
              page: 1,
              pageSize: 10000,
              groupby_tanks: false,
              lang: language,
            })
            if (cancelled) return
            const archiveItems = result.data.filter(
              (item): item is Archive => Boolean(item) && typeof item === 'object' && 'arcid' in item
            )
            setInternalArchives(archiveItems || [])
          } catch (error) {
            logger.apiError('fetch tankoubon archives', error)
          }
        }
      } catch {
        // Keep fallback values when detail request fails.
      }
    })()

    return () => {
      cancelled = true
    }
  })

  const emitRefresh = () => {
    appEvents.emit(AppEvents.ARCHIVES_REFRESH)
  }

  const handleInternalArchiveRemove = async (archive: Archive) => {
    if (!archive.arcid) return
    const confirmed = await confirm({
      title: t('tankoubon.removeArchiveConfirmTitle'),
      description: t('tankoubon.removeArchiveConfirmMessage').replace('{title}', archive.title || ''),
      confirmText: t('common.remove'),
      cancelText: t('common.cancel'),
      variant: 'destructive',
    })
    if (!confirmed) return

    setInternalRemovingArchiveId(archive.arcid)
    try {
      await TankoubonService.removeArchiveFromTankoubon(props.id, archive.arcid)
      setInternalArchives((prev) => prev.filter((a) => a.arcid !== archive.arcid))
      emitRefresh()
    } catch (error) {
      logger.operationFailed('remove archive from tankoubon', error, { id: props.id, archiveId: archive.arcid })
      showError(extractApiError(error, t('common.error')))
    } finally {
      setInternalRemovingArchiveId(null)
    }
  }

  const submitRpcSelect = async () => {
    const taskId = rpcSelectTaskId()
    const request = rpcSelectRequest()
    const selectedIndex = rpcSelectSelectedIndex()
    if (taskId == null || !request || selectedIndex == null) return
    const requestId = request.request_id
    const ok = await TaskPoolService.respondRpcSelect(taskId, requestId, selectedIndex)
    resolvedRpcSelectRequestIds.add(requestId)
    if (!ok) {
      showError('提交选择失败，可能请求已过期')
      clearRpcSelectState()
      return
    }
    clearRpcSelectState()
  }

  const abortRpcSelect = async () => {
    const taskId = rpcSelectTaskId()
    const request = rpcSelectRequest()
    if (taskId == null || !request) return
    const requestId = request.request_id
    const ok = await TaskPoolService.abortRpcSelect(taskId, requestId)
    resolvedRpcSelectRequestIds.add(requestId)
    if (!ok) {
      showError('放弃选择失败，可能请求已过期')
      clearRpcSelectState()
      return
    }
    clearRpcSelectState()
  }

  const uploadMetadataAsset = (slot: 'cover' | 'backdrop' | 'clearlogo') => {
    if (editSaving() || isMetadataPluginRunning()) return

    const input = document.createElement('input')
    input.type = 'file'
    input.accept = 'image/*'
    input.style.display = 'none'

    const setUploading = (next: boolean) => {
      if (slot === 'cover') {
        setCoverUploading(next)
        return
      }
      if (slot === 'backdrop') {
        setBackdropUploading(next)
        return
      }
      setClearlogoUploading(next)
    }

    input.onchange = async (event) => {
      const target = event.target as HTMLInputElement | null
      const file = target?.files?.[0]
      if (!file) {
        document.body.removeChild(input)
        return
      }

      setUploading(true)
      try {
        const result = await ChunkedUploadService.uploadWithChunks(
          file,
          {
            targetType: 'metadata_asset',
            overwrite: true,
            contentType: file.type || 'application/octet-stream',
          },
          {
            onProgress: () => {},
            onChunkComplete: () => {},
            onError: () => {},
          }
        )
        if (!result.success) {
          throw new Error(result.error || t('archive.assetUploadFailed'))
        }

        const assetId = Number(result.data?.assetId ?? 0)
        if (!Number.isFinite(assetId) || assetId <= 0) {
          throw new Error(t('archive.assetUploadFailed'))
        }

        const normalizedAssetId = String(Math.trunc(assetId))
        if (slot === 'cover') {
          setEditAssetCoverId(normalizedAssetId)
          setEditCover('')
        } else if (slot === 'backdrop') {
          setEditAssetBackdropId(normalizedAssetId)
          setEditBackdrop('')
        } else {
          setEditAssetClearlogoId(normalizedAssetId)
          setEditClearlogo('')
        }
      } catch (error) {
        logger.operationFailed('upload metadata asset from card', error, { id: props.id, slot, type: props.type })
        showError(extractApiError(error, t('archive.assetUploadFailed')))
      } finally {
        setUploading(false)
        document.body.removeChild(input)
      }
    }

    document.body.appendChild(input)
    input.click()
  }

  const runMetadataPlugin = async () => {
    const plugin = selectedMetadataPlugin()
    if (!plugin) {
      showError(t('archive.metadataPluginSelectRequired'))
      return
    }

    const currentId = props.id
    const currentType = props.type
    const initialTitleValue = props.initialTitle
    const tags = editTags()
    const title = editTitle()
    const summary = editSummary()
    const cover = editCover()
    const backdrop = editBackdrop()
    const clearlogo = editClearlogo()
    const coverId = editAssetCoverId()
    const backdropId = editAssetBackdropId()
    const clearlogoId = editAssetClearlogoId()
    const param = metadataPluginParam()
    const patches = metadataArchivePatches()

    setIsMetadataPluginRunning(true)
    setMetadataPluginProgress(0)
    setMetadataPluginMessage(t('archive.metadataPluginEnqueued'))
    resolvedRpcSelectRequestIds.clear()
    clearRpcSelectState()

    try {
      const metadataTags = normalizeMetadataPluginTags(tags)
      const targetType = currentType === 'archive' ? 'archive' : 'tankoubon'
      const rootAssets = buildMetadataAssetInputs(
        {
          cover: cover || undefined,
          backdrop: backdrop || undefined,
          clearlogo: clearlogo || undefined,
        },
        {
          cover: parseMetadataAssetId(coverId),
          backdrop: parseMetadataAssetId(backdropId),
          clearlogo: parseMetadataAssetId(clearlogoId),
        }
      ) || []
      const finalTask = await ArchiveService.runMetadataPluginForTarget(
        targetType,
        currentId,
        plugin,
        param,
        {
          onUpdate: (task) => {
            setMetadataPluginProgress(typeof task.progress === 'number' ? task.progress : 0)
            setMetadataPluginMessage(task.message || '')

            const request = parseMetadataPluginRpcSelectRequest(task.message || '')
            if (!request || resolvedRpcSelectRequestIds.has(request.request_id)) return

            setRpcSelectTaskId(task.id)
            const currentRequest = rpcSelectRequest()
            if (currentRequest?.request_id === request.request_id) return
            const defaultIndex = typeof request.default_index === 'number' ? request.default_index : 0
            setRpcSelectSelectedIndex(defaultIndex >= 0 && defaultIndex < request.options.length ? defaultIndex : 0)
            const timeout =
              typeof request.timeout_seconds === 'number' && request.timeout_seconds > 0
                ? Math.floor(request.timeout_seconds)
                : 90
            setRpcSelectRemainingSeconds(timeout)
            setRpcSelectRequest(request)
          },
        },
        {
          writeBack: false,
          metadata: {
            title: title.trim() || initialTitleValue,
            type: targetType === 'tankoubon' ? 1 : 0,
            description: summary.trim(),
            tags: metadataTags,
            assets: rootAssets,
            children:
              currentType === 'tankoubon'
                ? patches.map((item) => ({
                    title: String(item.title || '').trim(),
                    type: 0,
                    description: String(item.summary || item.description || '').trim(),
                    tags: Array.isArray(item.tags) ? item.tags : splitMetadataTagList(item.tags),
                    assets: buildMetadataAssetInputs({
                      cover: item.cover || undefined,
                      backdrop: item.backdrop || undefined,
                      clearlogo: item.clearlogo || undefined,
                    }),
                    archive_id: item.archive_id,
                    volume_no: item.volume_no,
                    updated_at: item.updated_at,
                    pages: item.pages,
                  }))
                : [],
          },
        }
      )

      if (finalTask.status !== 'completed') {
        showError(finalTask.result || finalTask.message || t('archive.metadataPluginFailed'))
        return
      }

      const previewResult = parseMetadataPluginPreviewResult(finalTask.result)
      if (!previewResult.ok) {
        if (!previewResult.parseFailed) {
          showError(previewResult.error || finalTask.result || finalTask.message || t('archive.metadataPluginFailed'))
        }
        return
      }

      const nextData = previewResult.data
      if (nextData.title.trim()) setEditTitle(nextData.title.trim())
      setEditSummary(nextData.summary)
      setEditTags(nextData.tags)
      applyAssetPreviewValue(nextData.cover, (value) => setEditCover(value), (value) => setEditAssetCoverId(value))
      applyAssetPreviewValue(nextData.backdrop, (value) => setEditBackdrop(value), (value) => setEditAssetBackdropId(value))
      applyAssetPreviewValue(nextData.clearlogo, (value) => setEditClearlogo(value), (value) => setEditAssetClearlogoId(value))

      if (currentType === 'archive') {
        setMetadataPreviewPages(nextData.pages)
      }
      if (currentType === 'tankoubon') {
        setMetadataArchivePatches(normalizeMetadataPluginChildren(nextData.children))
      }

      setMetadataPluginMessage(t('archive.metadataPluginCompleted'))
      setMetadataPluginProgress(100)
    } catch (error) {
      logger.operationFailed('run metadata plugin (card)', error, { id: currentId, type: currentType })
      showError(extractApiError(error, t('archive.metadataPluginFailed')))
    } finally {
      setIsMetadataPluginRunning(false)
      clearRpcSelectState()
    }
  }

  const handleSaveEdit = async () => {
    if (editSaving()) return

    const currentId = props.id
    const currentType = props.type
    const initialTitleValue = props.initialTitle
    const nextTitle = editTitle().trim()
    if (currentType === 'tankoubon' && !nextTitle) {
      showError(t('tankoubon.nameRequired'))
      return
    }

    const tags = editTags()
    const summary = editSummary()
    const cover = editCover()
    const backdrop = editBackdrop()
    const clearlogo = editClearlogo()
    const coverId = editAssetCoverId()
    const backdropId = editAssetBackdropId()
    const clearlogoId = editAssetClearlogoId()
    const previewPages = metadataPreviewPages()
    const patches = metadataArchivePatches()
    const plugin = selectedMetadataPlugin()
    const savedHandler = props.onSaved
    const openChangeHandler = props.onOpenChange

    setEditSaving(true)
    try {
      const nextTags = normalizeMetadataPluginTags(tags)
      const nextSummary = summary.trim()
      const assetIds = {
        cover: parseMetadataAssetId(coverId),
        backdrop: parseMetadataAssetId(backdropId),
        clearlogo: parseMetadataAssetId(clearlogoId),
      }

      if (currentType === 'archive') {
        await ArchiveService.updateMetadata(currentId, {
          title: nextTitle || initialTitleValue,
          type: 0,
          description: nextSummary,
          tags: nextTags,
          assets: buildMetadataAssetInputs(
            {
              cover: cover || undefined,
              backdrop: backdrop || undefined,
              clearlogo: clearlogo || undefined,
            },
            assetIds
          ),
          pages: previewPages.length > 0 ? previewPages : undefined,
          metadata_namespace: plugin || undefined,
        })
      } else {
        await TankoubonService.updateMetadata(currentId, {
          title: nextTitle,
          type: 1,
          description: nextSummary,
          tags: nextTags,
          assets: buildMetadataAssetInputs(
            {
              cover: cover || undefined,
              backdrop: backdrop || undefined,
              clearlogo: clearlogo || undefined,
            },
            assetIds
          ),
          metadata_namespace: plugin || undefined,
          children: patches.map((item) => ({
            title: String(item.title || '').trim(),
            type: 0,
            description: String(item.summary || item.description || '').trim(),
            tags: Array.isArray(item.tags) ? item.tags : splitMetadataTagList(item.tags),
            assets: buildMetadataAssetInputs({
              cover: item.cover || undefined,
              backdrop: item.backdrop || undefined,
              clearlogo: item.clearlogo || undefined,
            }),
            archive_id: typeof item.archive_id === 'string' ? item.archive_id : undefined,
            volume_no: item.volume_no,
            updated_at: typeof item.updated_at === 'string' ? item.updated_at : undefined,
            pages: item.pages,
          })),
        })
      }

      savedHandler({
        title: nextTitle || initialTitleValue,
        summary: nextSummary,
        tags: nextTags.join(', '),
      })
      openChangeHandler(false)
      emitRefresh()
    } catch (error) {
      logger.operationFailed('save card edit', error, { id: currentId, type: currentType })
      showError(currentType === 'archive' ? t('archive.updateFailed') : t('common.error'))
    } finally {
      setEditSaving(false)
    }
  }

  const effectiveArchives = () => (isArchivesControlled() ? props.archives : internalArchives())
  const effectiveOnArchiveEdit = () =>
    isArchivesControlled()
      ? props.onArchiveEdit
      : (archive: Archive) => setEditingArchive(archive)
  const effectiveOnArchiveRemove = () =>
    isArchivesControlled() ? props.onArchiveRemove : handleInternalArchiveRemove
  const effectiveIsRemovingArchiveId = () =>
    isArchivesControlled() ? props.isRemovingArchiveId : internalRemovingArchiveId()

  return (
    <>
      <ArchiveMetadataEditDialog
        open
        onOpenChange={props.onOpenChange}
        t={t}
        titleLabel={props.type === 'archive' ? t('archive.titleField') : t('tankoubon.name')}
        summaryLabel={props.type === 'archive' ? t('archive.summary') : t('tankoubon.summary')}
        tagsLabel={props.type === 'archive' ? t('archive.tags') : t('tankoubon.tags')}
        summaryPlaceholder={props.type === 'archive' ? t('archive.summaryPlaceholder') : t('tankoubon.summaryPlaceholder')}
        tagsPlaceholder={props.type === 'archive' ? t('archive.tagsPlaceholder') : t('tankoubon.tagsPlaceholder')}
        title={editTitle()}
        onTitleChange={(next) => setEditTitle(next)}
        summary={editSummary()}
        onSummaryChange={(next) => setEditSummary(next)}
        assetCoverId={editAssetCoverId()}
        onAssetCoverIdChange={(next) => setEditAssetCoverId(next)}
        assetBackdropId={editAssetBackdropId()}
        onAssetBackdropIdChange={(next) => setEditAssetBackdropId(next)}
        assetClearlogoId={editAssetClearlogoId()}
        onAssetClearlogoIdChange={(next) => setEditAssetClearlogoId(next)}
        assetCoverValue={editCover()}
        assetBackdropValue={editBackdrop()}
        assetClearlogoValue={editClearlogo()}
        onUploadAssetCover={() => uploadMetadataAsset('cover')}
        onUploadAssetBackdrop={() => uploadMetadataAsset('backdrop')}
        onUploadAssetClearlogo={() => uploadMetadataAsset('clearlogo')}
        uploadingAssetCover={coverUploading()}
        uploadingAssetBackdrop={backdropUploading()}
        uploadingAssetClearlogo={clearlogoUploading()}
        tags={editTags()}
        onTagsChange={(next) => setEditTags(next)}
        isSaving={editSaving()}
        saveDisabled={props.type === 'tankoubon' ? !editTitle().trim() : false}
        saveDisabledReason={
          props.type === 'tankoubon' && !editTitle().trim() ? t('tankoubon.nameRequired') : undefined
        }
        onSave={handleSaveEdit}
        showMetadataPlugin
        metadataPlugins={metadataPlugins()}
        selectedMetadataPlugin={selectedMetadataPlugin()}
        onSelectedMetadataPluginChange={(next) => setSelectedMetadataPlugin(next)}
        metadataPluginParam={metadataPluginParam()}
        onMetadataPluginParamChange={(next) => setMetadataPluginParam(next)}
        isMetadataPluginRunning={isMetadataPluginRunning()}
        metadataPluginProgress={metadataPluginProgress()}
        metadataPluginMessage={metadataPluginMessage()}
        onRunMetadataPlugin={runMetadataPlugin}
        rpcSelect={{
          request: rpcSelectRequest(),
          selectedIndex: rpcSelectSelectedIndex(),
          remainingSeconds: rpcSelectRemainingSeconds(),
          onSelectIndex: (index) => setRpcSelectSelectedIndex(index),
          onAbort: abortRpcSelect,
          onSubmit: submitRpcSelect,
        }}
        pages={props.type === 'archive' ? archivePages() : undefined}
        previewPages={props.type === 'archive' ? metadataPreviewPages() : undefined}
        onPageEdit={undefined}
        onPageRemove={props.type === 'archive' ? (page) => {
          setMetadataPreviewPages((prev) => prev.filter((p) => p.page_number !== page.page_number && p.title !== page.title))
        } : undefined}
        archives={props.type === 'tankoubon' ? effectiveArchives() : undefined}
        onArchiveEdit={props.type === 'tankoubon' ? effectiveOnArchiveEdit() : undefined}
        onArchiveRemove={props.type === 'tankoubon' ? effectiveOnArchiveRemove() : undefined}
        isRemovingArchiveId={props.type === 'tankoubon' ? effectiveIsRemovingArchiveId() : undefined}
        archiveMetadataPatches={props.type === 'tankoubon' ? metadataArchivePatches() : undefined}
      />
      <Show when={!isArchivesControlled() ? editingArchive() : null}>
        {(archive) => (
          <BaseMediaCardEditController
            id={archive().arcid}
            type="archive"
            initialTitle={archive().title || ''}
            initialSummary={archive().description || ''}
            initialTags={archive().tags || ''}
            thumbnailAssetId={getCoverAssetId(archive())}
            onOpenChange={(open) => {
              if (!open) setEditingArchive(null)
            }}
            onSaved={(next) => {
              const currentArchive = archive()
              setEditingArchive(null)
              setInternalArchives((prev) =>
                prev.map((a) =>
                  a.arcid === currentArchive.arcid
                    ? { ...a, title: next.title, description: next.summary, tags: next.tags }
                    : a
                )
              )
            }}
          />
        )}
      </Show>
    </>
  )
}
