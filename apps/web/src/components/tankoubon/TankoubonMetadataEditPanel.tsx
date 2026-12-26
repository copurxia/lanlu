import { createSignal, createTrackedEffect, untrack } from 'solid-js';
import { ArchiveMetadataEditDialog } from '@/components/archive/ArchiveMetadataEditDialog';
import { useLanguage } from '@/contexts/LanguageContext';
import { useToast } from '@/hooks/use-toast';
import { TankoubonService } from '@/lib/services/tankoubon-service';
import { ArchiveService } from '@/lib/services/archive-service';
import { ChunkedUploadService } from '@/lib/services/chunked-upload-service';
import { TaskPoolService } from '@/lib/services/taskpool-service';
import { PluginService, type Plugin } from '@/lib/services/plugin-service';
import { logger } from '@/lib/utils/logger';
import {
  buildMetadataAssetInputs,
  normalizeTankoubonMemberMetadataPatch,
} from '@/lib/utils/metadata';
import {
  applyAssetPreviewValue,
  parseMetadataPluginPreviewResult,
} from '@/lib/utils/metadata-plugin-preview';
import type { Archive } from '@/types/archive';
import type { RpcSelectRequest } from '@/types/metadata-plugin';
import type { TankoubonMemberMetadataPatch, TankoubonMetadata } from '@/types/tankoubon';
import {
  buildTankoubonMemberPayload,
  deriveTankoubonEditFormState,
  parseMetadataAssetId,
  parseMetadataAssetIdString,
  parseRpcSelectRequest,
} from './tankoubon-page-utils';

export type TankoubonMetadataEditPanelProps = {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  tankoubon: TankoubonMetadata | null;
  syncVersion: number;
  archives: Archive[];
  removingArcids: Set<string>;
  canonicalizeTag: (tag: string) => string;
  onArchiveEdit: (archive: Archive) => void;
  onArchiveRemove: (archive: Archive) => void;
  onSaved: () => void;
};

export function TankoubonMetadataEditPanel(props: TankoubonMetadataEditPanelProps) {
  const langCtx = useLanguage();
  const t = langCtx.t;
  const { success, error: showError } = useToast();

  const [editName, setEditName] = createSignal('');
  const [editSummary, setEditSummary] = createSignal('');
  const [editTags, setEditTags] = createSignal<string[]>([]);
  const [editCover, setEditCover] = createSignal('');
  const [editBackdrop, setEditBackdrop] = createSignal('');
  const [editClearlogo, setEditClearlogo] = createSignal('');
  const [editAssetCoverId, setEditAssetCoverId] = createSignal('');
  const [editAssetBackdropId, setEditAssetBackdropId] = createSignal('');
  const [editAssetClearlogoId, setEditAssetClearlogoId] = createSignal('');
  const [coverUploading, setCoverUploading] = createSignal(false);
  const [backdropUploading, setBackdropUploading] = createSignal(false);
  const [clearlogoUploading, setClearlogoUploading] = createSignal(false);
  const [saving, setSaving] = createSignal(false);
  const [metadataArchivePatches, setMetadataArchivePatches] = createSignal<
    TankoubonMemberMetadataPatch[]
  >([]);

  const [metadataPlugins, setMetadataPlugins] = createSignal<Plugin[]>([]);
  const [selectedMetadataPlugin, setSelectedMetadataPlugin] = createSignal('');
  const [metadataPluginParam, setMetadataPluginParam] = createSignal('');
  const [isMetadataPluginRunning, setIsMetadataPluginRunning] = createSignal(false);
  const [metadataPluginProgress, setMetadataPluginProgress] = createSignal<number | null>(null);
  const [metadataPluginMessage, setMetadataPluginMessage] = createSignal('');
  const [rpcSelectTaskId, setRpcSelectTaskId] = createSignal<number | null>(null);
  const [rpcSelectRequest, setRpcSelectRequest] = createSignal<RpcSelectRequest | null>(null);
  const [rpcSelectSelectedIndex, setRpcSelectSelectedIndex] = createSignal<number | null>(null);
  const [rpcSelectRemainingSeconds, setRpcSelectRemainingSeconds] = createSignal<number | null>(null);
  const resolvedRpcSelectRequestIds = new Set<string>();

  createTrackedEffect(() => {
    void props.syncVersion;
    const data = untrack(() => props.tankoubon);
    if (!data) return;
    const form = untrack(() => deriveTankoubonEditFormState(data, props.canonicalizeTag));
    setEditName(form.name);
    setEditSummary(form.summary);
    setEditTags(form.tags);
    setEditCover('');
    setEditBackdrop('');
    setEditClearlogo('');
    setEditAssetCoverId(form.assetCoverId);
    setEditAssetBackdropId(form.assetBackdropId);
    setEditAssetClearlogoId(form.assetClearlogoId);
    // 合集元数据接口只返回成员结构（entity_id/序号），不含成员元数据；
    // 不能把这些结构回填成成员补丁，否则保存合集时会用空字段覆盖成员元数据。
    setMetadataArchivePatches([]);
  });

  createTrackedEffect(() => {
    const request = rpcSelectRequest();
    const remaining = rpcSelectRemainingSeconds();
    if (!request || remaining == null) return;
    if (remaining <= 0) {
      setRpcSelectRequest(null);
      setRpcSelectTaskId(null);
      setRpcSelectSelectedIndex(null);
      setRpcSelectRemainingSeconds(null);
      return;
    }

    const timer = window.setTimeout(() => {
      setRpcSelectRemainingSeconds((current) => {
        if (current == null) return null;
        return Math.max(0, current - 1);
      });
    }, 1000);

    return () => window.clearTimeout(timer);
  });

  const clearRpcSelect = () => {
    setRpcSelectRequest(null);
    setRpcSelectTaskId(null);
    setRpcSelectSelectedIndex(null);
    setRpcSelectRemainingSeconds(null);
  };

  createTrackedEffect(() => {
    if (!props.open) return;
    const currentSelected = selectedMetadataPlugin();
    let cancelled = false;
    void (async () => {
      try {
        const metas = await PluginService.getMetadataPlugins();
        if (cancelled) return;
        setMetadataPlugins(metas);
        if (!currentSelected && metas.length > 0) {
          setSelectedMetadataPlugin(metas[0].namespace);
        }
      } catch (e) {
        logger.apiError('load metadata plugins', e);
      }
    })();
    return () => {
      cancelled = true;
    };
  });

  const handleSave = async () => {
    const current = props.tankoubon;
    if (!current) return;

    try {
      setSaving(true);
      const assetIds = {
        cover: parseMetadataAssetId(editAssetCoverId()),
        backdrop: parseMetadataAssetId(editAssetBackdropId()),
        clearlogo: parseMetadataAssetId(editAssetClearlogoId()),
      };
      const childrenPayload = metadataArchivePatches().map((item) =>
        buildTankoubonMemberPayload(item)
      );
      await TankoubonService.updateMetadata(current.tankoubon_id, {
        title: editName(),
        type: 1,
        description: editSummary(),
        tags: editTags(),
        assets: buildMetadataAssetInputs(
          {
            cover: editCover() || undefined,
            backdrop: editBackdrop() || undefined,
            clearlogo: editClearlogo() || undefined,
          },
          assetIds
        ),
        metadata_namespace: selectedMetadataPlugin() || undefined,
        ...(childrenPayload.length > 0 ? { children: childrenPayload } : {}),
      });
      props.onOpenChange(false);
      setMetadataArchivePatches([]);
      props.onSaved();
    } catch (error) {
      logger.operationFailed('update tankoubon', error);
    } finally {
      setSaving(false);
    }
  };

  const uploadMetadataAsset = (slot: 'cover' | 'backdrop' | 'clearlogo') => {
    if (saving() || isMetadataPluginRunning()) return;

    const input = document.createElement('input');
    input.type = 'file';
    input.accept = 'image/*';
    input.style.display = 'none';

    const setUploading = (next: boolean) => {
      if (slot === 'cover') {
        setCoverUploading(next);
        return;
      }
      if (slot === 'backdrop') {
        setBackdropUploading(next);
        return;
      }
      setClearlogoUploading(next);
    };

    input.onchange = async () => {
      const file = input.files?.[0];
      if (!file) {
        document.body.removeChild(input);
        return;
      }

      setUploading(true);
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
        );
        if (!result.success) {
          throw new Error(result.error || t('archive.assetUploadFailed'));
        }

        const assetId = Number(result.data?.assetId ?? 0);
        if (!Number.isFinite(assetId) || assetId <= 0) {
          throw new Error(t('archive.assetUploadFailed'));
        }
        const normalizedAssetId = String(Math.trunc(assetId));

        if (slot === 'cover') {
          setEditAssetCoverId(normalizedAssetId);
          setEditCover('');
        } else if (slot === 'backdrop') {
          setEditAssetBackdropId(normalizedAssetId);
          setEditBackdrop('');
        } else {
          setEditAssetClearlogoId(normalizedAssetId);
          setEditClearlogo('');
        }

        success(t('archive.assetUploadSuccess'));
      } catch (error: any) {
        logger.operationFailed('upload tankoubon metadata asset', error, { slot });
        showError(error?.response?.data?.message || error?.message || t('archive.assetUploadFailed'));
      } finally {
        setUploading(false);
        document.body.removeChild(input);
      }
    };

    document.body.appendChild(input);
    input.click();
  };

  const submitRpcSelect = async () => {
    const taskId = rpcSelectTaskId();
    const request = rpcSelectRequest();
    const selectedIndex = rpcSelectSelectedIndex();
    if (taskId == null || !request || selectedIndex == null) return;
    const requestId = request.request_id;
    const ok = await TaskPoolService.respondRpcSelect(taskId, requestId, selectedIndex);
    resolvedRpcSelectRequestIds.add(requestId);
    if (!ok) {
      logger.operationFailed(
        'respond metadata rpc select (tankoubon)',
        new Error('rpc select response failed')
      );
      clearRpcSelect();
      return;
    }
    clearRpcSelect();
  };

  const abortRpcSelect = async () => {
    const taskId = rpcSelectTaskId();
    const request = rpcSelectRequest();
    if (taskId == null || !request) return;
    const requestId = request.request_id;
    const ok = await TaskPoolService.abortRpcSelect(taskId, requestId);
    resolvedRpcSelectRequestIds.add(requestId);
    if (!ok) {
      logger.operationFailed(
        'abort metadata rpc select (tankoubon)',
        new Error('rpc select abort failed')
      );
      clearRpcSelect();
      return;
    }
    clearRpcSelect();
  };

  const runMetadataPlugin = async () => {
    const current = props.tankoubon;
    const plugin = selectedMetadataPlugin();
    if (!current) return;
    if (!plugin) return;

    resolvedRpcSelectRequestIds.clear();
    setIsMetadataPluginRunning(true);
    setMetadataPluginProgress(0);
    setMetadataPluginMessage(t('archive.metadataPluginEnqueued'));
    clearRpcSelect();

    try {
      const metadataTags = editTags().map((tag) => tag.trim()).filter(Boolean);
      const rootAssets = buildMetadataAssetInputs(
        {
          cover: editCover() || undefined,
          backdrop: editBackdrop() || undefined,
          clearlogo: editClearlogo() || undefined,
        },
        {
          cover: parseMetadataAssetIdString(editAssetCoverId()),
          backdrop: parseMetadataAssetIdString(editAssetBackdropId()),
          clearlogo: parseMetadataAssetIdString(editAssetClearlogoId()),
        }
      ) || [];
      const archiveMembers = metadataArchivePatches().map((item) =>
        buildTankoubonMemberPayload(item, { includeChildren: true })
      );
      const finalTask = await ArchiveService.runMetadataPluginForTarget(
        'tankoubon',
        current.tankoubon_id,
        plugin,
        metadataPluginParam(),
        {
          onUpdate: (task) => {
            setMetadataPluginProgress(typeof task.progress === 'number' ? task.progress : 0);
            setMetadataPluginMessage(task.message || '');

            const req = parseRpcSelectRequest(task.message || '');
            if (req) {
              if (resolvedRpcSelectRequestIds.has(req.request_id)) return;
              setRpcSelectTaskId(task.id);
              const currentReq = rpcSelectRequest();
              if (currentReq?.request_id === req.request_id) return;
              const defaultIndex = typeof req.default_index === 'number' ? req.default_index : 0;
              setRpcSelectSelectedIndex(
                defaultIndex >= 0 && defaultIndex < req.options.length ? defaultIndex : 0
              );
              const timeout =
                typeof req.timeout_seconds === 'number' && req.timeout_seconds > 0
                  ? Math.floor(req.timeout_seconds)
                  : 90;
              setRpcSelectRemainingSeconds(timeout);
              setRpcSelectRequest(req);
            }
          },
        },
        {
          writeBack: false,
          metadata: {
            title: editName(),
            type: 1,
            description: editSummary(),
            tags: metadataTags,
            assets: rootAssets,
            children: archiveMembers,
          },
        }
      );

      if (finalTask.status !== 'completed') {
        const err =
          finalTask.result || finalTask.message || t('archive.metadataPluginFailed');
        logger.operationFailed('run metadata plugin (tankoubon)', new Error(err));
        return;
      }

      // Preview mode: parse plugin output and fill the edit form (no DB write-back).
      const previewResult = parseMetadataPluginPreviewResult(finalTask.result);
      if (!previewResult.ok) {
        if (!previewResult.parseFailed) {
          const err =
            previewResult.error ||
            finalTask.result ||
            finalTask.message ||
            t('archive.metadataPluginFailed');
          logger.operationFailed('run metadata plugin (tankoubon)', new Error(err));
          return;
        }
      } else {
        const nextData = previewResult.data;
        if (nextData.title.trim()) setEditName(nextData.title);
        setEditSummary(nextData.summary);
        setEditTags(nextData.tags);
        applyAssetPreviewValue(nextData.cover, setEditCover, setEditAssetCoverId);
        applyAssetPreviewValue(nextData.backdrop, setEditBackdrop, setEditAssetBackdropId);
        applyAssetPreviewValue(nextData.clearlogo, setEditClearlogo, setEditAssetClearlogoId);
        setMetadataArchivePatches(
          nextData.children
            .map((item: unknown) => normalizeTankoubonMemberMetadataPatch(item))
            .filter((item: TankoubonMemberMetadataPatch) => item.entity_id || item.volume_no)
        );
      }

      setMetadataPluginMessage(t('archive.metadataPluginCompleted'));
      setMetadataPluginProgress(100);
    } catch (e) {
      logger.operationFailed('run metadata plugin (tankoubon)', e);
    } finally {
      setIsMetadataPluginRunning(false);
      clearRpcSelect();
    }
  };

  return (
    <ArchiveMetadataEditDialog
      open={props.open}
      onOpenChange={props.onOpenChange}
      t={t}
      titleLabel={t('tankoubon.name')}
      summaryLabel={t('tankoubon.summary')}
      tagsLabel={t('tankoubon.tags')}
      summaryPlaceholder={t('tankoubon.summaryPlaceholder')}
      tagsPlaceholder={t('tankoubon.tagsPlaceholder')}
      title={editName()}
      onTitleChange={setEditName}
      summary={editSummary()}
      onSummaryChange={setEditSummary}
      assetCoverId={editAssetCoverId()}
      onAssetCoverIdChange={setEditAssetCoverId}
      assetBackdropId={editAssetBackdropId()}
      onAssetBackdropIdChange={setEditAssetBackdropId}
      assetClearlogoId={editAssetClearlogoId()}
      onAssetClearlogoIdChange={setEditAssetClearlogoId}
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
      onTagsChange={setEditTags}
      isSaving={saving()}
      saveDisabled={!editName().trim()}
      saveDisabledReason={!editName().trim() ? t('tankoubon.nameRequired') : undefined}
      onSave={handleSave}
      showMetadataPlugin
      metadataPlugins={metadataPlugins()}
      selectedMetadataPlugin={selectedMetadataPlugin()}
      onSelectedMetadataPluginChange={setSelectedMetadataPlugin}
      metadataPluginParam={metadataPluginParam()}
      onMetadataPluginParamChange={setMetadataPluginParam}
      isMetadataPluginRunning={isMetadataPluginRunning()}
      metadataPluginProgress={metadataPluginProgress()}
      metadataPluginMessage={metadataPluginMessage()}
      onRunMetadataPlugin={runMetadataPlugin}
      rpcSelect={{
        request: rpcSelectRequest(),
        selectedIndex: rpcSelectSelectedIndex(),
        remainingSeconds: rpcSelectRemainingSeconds(),
        onSelectIndex: setRpcSelectSelectedIndex,
        onAbort: abortRpcSelect,
        onSubmit: submitRpcSelect,
      }}
      archives={props.archives}
      onArchiveEdit={props.onArchiveEdit}
      onArchiveRemove={props.onArchiveRemove}
      isRemovingArchiveId={
        props.removingArcids.size > 0 ? Array.from(props.removingArcids)[0] : null
      }
      archiveMetadataPatches={metadataArchivePatches()}
    />
  );
}
