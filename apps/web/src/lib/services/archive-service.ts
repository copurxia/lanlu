import { apiClient } from '../api';
import { SearchResponse, SearchParams, ArchiveMetadata, MetadataAssetInput, MetadataObject, MetadataUpdatePayload, ArchiveFilesParams, MetadataPageAttachment } from '@/types/archive';
import { ServerInfo } from '@/types/server';
import { ChunkedUploadService, UploadMetadata, UploadProgressCallback, UploadResult } from './chunked-upload-service';
import { TaskPoolService } from './taskpool-service';
import { buildQueryParams, isSuccessResponse } from '@/lib/utils/api-utils';
import type { Task } from '@/types/task';
import { normalizeArchiveMetadata } from '@/lib/utils/metadata';
import { readClientCache, writeClientCache } from '@/lib/utils/source-client-cache';
import {
  mergeMetadataWithSourceSnapshot,
  saveSourceMetadataSnapshot,
} from '@/lib/utils/source-snapshot-cache';
import * as ArchiveUtils from './archive-service-utils';
import type { PageInfo, PageSourceInfo } from './archive-service-utils';
export type { PageInfo, PageSourceInfo } from './archive-service-utils';

// 下载相关接口定义
export interface DownloadMetadata {
  title?: string;
  tags?: string;
  summary?: string;
  categoryId?: string | number;
}

export interface DownloadProgressCallback {
  onProgress?: (progress: number) => void;
  onTaskUpdate?: (task: Task) => void;
  onComplete?: (result: DownloadResult) => void;
  onError?: (error: string) => void;
}

export interface DownloadResult {
  success: boolean;
  archives: Array<{
    relativePath: string;
    pluginRelativePath: string;
    filename: string;
  }>;
  id?: string;
  error?: string;
}

export interface ArchiveDownloadPart {
  index: number;
  name: string;
  size: number;
  url: string;
}

export interface ArchiveDownloadPartsResponse {
  success: number | boolean;
  multipart: number | boolean;
  parts: ArchiveDownloadPart[];
  error?: string;
}

export interface MetadataPluginRunCallbacks {
  onUpdate?: (task: Task) => void;
}

export type MetadataPluginAssetInput = MetadataAssetInput;

export interface MetadataPluginInputMetadata extends MetadataObject {
  assets?: MetadataPluginAssetInput[];
  children?: MetadataPluginInputMetadata[];
  pages?: MetadataPagePatchInput[];
}

export interface MetadataPluginRunOptions {
  writeBack?: boolean;
  metadata?: MetadataPluginInputMetadata;
}

export interface MetadataPagePatchInput {
  page_number?: number;
  entry_path?: string;
  title?: string;
  description?: string;
  thumb?: string;
  attachments?: MetadataPageAttachment[];
  order_index?: number;
  hidden_in_files?: boolean;
  release_at?: string;
}

export class ArchiveService {
  private static readonly METADATA_CACHE_TTL_MS = 30_000;
  private static readonly SOURCE_FILES_CACHE_TTL_MS = 5 * 60_000;
  private static readonly SOURCE_FILES_CACHE_PREFIX = 'archive-files:v1:';
  private static readonly metadataCache = new Map<string, { expiresAt: number; data: ArchiveMetadata }>();
  private static readonly metadataInflight = new Map<string, Promise<ArchiveMetadata>>();
  private static readonly SERVER_INFO_CACHE_TTL_MS = 5 * 60_000;
  private static readonly SERVER_INFO_CACHE_KEY = 'lanlu:server-info-cache:v1';
  private static serverInfoCache: { expiresAt: number; data: ServerInfo } | null = null;
  private static serverInfoInflight: Promise<ServerInfo> | null = null;

  private static invalidateMetadataCache(id: string): void {
    const prefix = `${id}|`;
    for (const key of this.metadataCache.keys()) {
      if (key.startsWith(prefix)) this.metadataCache.delete(key);
    }
    for (const key of this.metadataInflight.keys()) {
      if (key.startsWith(prefix)) this.metadataInflight.delete(key);
    }
  }

  static isSourceId(id: string): boolean {
    return id.startsWith('source:');
  }

  static isLocallyStoredArchive(id: string): boolean {
    return !this.isSourceId(id);
  }

  static async search(params: SearchParams, options?: { signal?: AbortSignal }): Promise<SearchResponse> {
    const normalizedParams: Record<string, unknown> = { ...params };
    normalizedParams.page = Math.max(1, Math.trunc(params.page ?? 1));
    normalizedParams.pageSize = Math.max(1, Math.trunc(params.pageSize ?? 20));

    const response = await apiClient.get('/api/search', { params: normalizedParams, signal: options?.signal });
    const { data, groups } = ArchiveUtils.normalizeSearchResponsePayload(response.data);
    return {
      ...response.data,
      data,
      groups,
    };
  }

  static async getMetadata(id: string, lang?: string, options?: { includePages?: boolean }): Promise<ArchiveMetadata> {
    const cacheKey = ArchiveUtils.buildMetadataCacheKey(id, lang, options);
    const now = Date.now();
    const cached = this.metadataCache.get(cacheKey);
    if (cached && ArchiveUtils.isCacheEntryFresh(cached.expiresAt, now)) {
      return cached.data;
    }

    const inflight = this.metadataInflight.get(cacheKey);
    if (inflight) {
      return inflight;
    }

    const request = (async () => {
      const params: Record<string, string> = {};
      if (lang) {
        params.lang = lang;
      }
      if (options?.includePages) {
        params.include_pages = '1';
      }
      const response = await apiClient.get(`/api/archives/${encodeURIComponent(id)}/metadata`, { params });

      let normalized = normalizeArchiveMetadata(response.data);
      if (this.isSourceId(id)) {
        normalized = mergeMetadataWithSourceSnapshot(id, normalized);
        saveSourceMetadataSnapshot(normalized);
      }
      this.metadataCache.set(cacheKey, {
        data: normalized,
        expiresAt: Date.now() + this.METADATA_CACHE_TTL_MS,
      });
      return normalized;
    })().finally(() => {
      this.metadataInflight.delete(cacheKey);
    });

    this.metadataInflight.set(cacheKey, request);
    return request;
  }

  static async updateMetadata(
    id: string,
    metadata: MetadataUpdatePayload,
    lang?: string
  ): Promise<void> {
    const params = buildQueryParams({ lang: lang || undefined });
    const query = params.toString();
    const encodedId = encodeURIComponent(id);
    const url = query ? `/api/archives/${encodedId}/metadata?${query}` : `/api/archives/${encodedId}/metadata`;
    await apiClient.put(url, metadata);
    this.invalidateMetadataCache(id);
  }

  static async getFiles(id: string, params?: ArchiveFilesParams): Promise<{ pages: PageInfo[] }> {
    const isSource = this.isSourceId(id);
    const cacheKey = isSource
      ? `${this.SOURCE_FILES_CACHE_PREFIX}${id}:${JSON.stringify(params ?? {})}`
      : '';
    if (isSource) {
      const cached = readClientCache<{ pages: PageInfo[] }>(cacheKey);
      if (cached) return cached;
    }
    const response = await apiClient.get(`/api/archives/${encodeURIComponent(id)}/files`, { params });
    const pages = ArchiveUtils.normalizeArchivePages(response.data.pages, {
      archiveId: id,
      addTokenToUrl: (url) => this.addTokenToUrl(url),
      getPageUrl: (archiveId, path) => this.getPageUrl(archiveId, path),
    });
    const result = { pages };
    if (isSource) {
      writeClientCache(cacheKey, result, this.SOURCE_FILES_CACHE_TTL_MS);
    }
    return result;
  }

  /**
   * 设置归档为新状态（PUT /api/archives/:id/isnew）
   */
  static async setIsNew(id: string): Promise<void> {
    await apiClient.put(`/api/archives/${id}/isnew`);
    this.invalidateMetadataCache(id);
  }

  /**
   * 清除归档的新标记（DELETE /api/archives/:id/isnew）
   */
  static async clearIsNew(id: string): Promise<void> {
    await apiClient.delete(`/api/archives/${id}/isnew`);
    this.invalidateMetadataCache(id);
  }

  /**
   * 更新阅读进度并自动标记为已读（PUT /api/archives/:id/progress/:page）
   */
  static async updateProgress(
    id: string,
    page: number
  ): Promise<ArchiveUtils.ParsedProgressUpdateResponse> {
    const response = await apiClient.put(`/api/archives/${id}/progress/${page}`);
    this.invalidateMetadataCache(id);
    return ArchiveUtils.parseProgressUpdateResponse(response.data);
  }

  /**
   * 删除档案（仅管理员可用）
   */
  static async deleteArchive(id: string): Promise<void> {
    await apiClient.delete(`/api/archives/${id}`);
    this.invalidateMetadataCache(id);
  }

  static getAssetUrl(assetId?: number): string {
    if (!assetId || assetId <= 0) {
      return '';
    }
    return `/api/assets/${assetId}`;
  }

  static getPageUrl(id: string, path: string): string {
    const normalizedPath = String(path || '').trim();
    const encodedId = encodeURIComponent(String(id || '').trim());
    const encodedPath = encodeURIComponent(normalizedPath);
    return `/api/archives/${encodedId}/page?path=${encodedPath}`;
  }

  /**
   * 按需解析页面资产。对 source:id 返回统一 page URL（后端自动转发到 source_page_asset 并 302 重定向）。
   */
  static async resolvePageAsset(
    id: string,
    _pageIndex: number,
    path: string,
    _parentRemoteId?: string,
    _signal?: AbortSignal
  ): Promise<{ success: boolean; error?: string; data?: { asset_id: number; url?: string } }> {
    // Source ID: return the unified page URL (backend resolves path and 302 to /api/assets/{id})
    if (this.isSourceId(id)) {
      const url = this.getPageUrl(id, path);
      return { success: true, data: { asset_id: 0, url } };
    }

    // Local archive: assets are already available locally
    const url = this.getPageUrl(id, path);
    if (!url) {
      return { success: false, error: 'No page URL available' };
    }
    return { success: true, data: { asset_id: 0 } };
  }

  static getPageDefaultSource(page: Pick<PageInfo, 'defaultSource' | 'sources' | 'defaultSourceIndex'> | null | undefined): PageSourceInfo | undefined {
    return ArchiveUtils.getPageDefaultSource(page);
  }

  static getPageSource(
    page: Pick<PageInfo, 'defaultSource' | 'sources' | 'defaultSourceIndex'> | null | undefined,
    sourceIndex?: number
  ): PageSourceInfo | undefined {
    return ArchiveUtils.getPageSource(page, sourceIndex);
  }

  static getPagePath(page: PageInfo | null | undefined, sourceIndex?: number): string {
    return ArchiveUtils.getPagePath(page, sourceIndex);
  }

  static getResolvedPageUrl(page: PageInfo | null | undefined, sourceIndex?: number): string {
    return ArchiveUtils.getResolvedPageUrl(page, sourceIndex);
  }

  static getPageAttachments(
    metadata: { attachments?: MetadataPageAttachment[] } | null | undefined,
    slot?: string
  ): MetadataPageAttachment[] {
    return ArchiveUtils.getPageAttachments(metadata, slot);
  }

  static getLyricsAttachments(
    metadata: { attachments?: MetadataPageAttachment[] } | null | undefined
  ): MetadataPageAttachment[] {
    return ArchiveUtils.getLyricsAttachments(metadata);
  }

  static getPreferredLyricsAttachment(
    metadata: { attachments?: MetadataPageAttachment[] } | null | undefined
  ): MetadataPageAttachment | undefined {
    return ArchiveUtils.getPreferredLyricsAttachment(metadata);
  }

  static getSubtitleAttachments(
    metadata: { attachments?: MetadataPageAttachment[] } | null | undefined
  ): MetadataPageAttachment[] {
    return ArchiveUtils.getSubtitleAttachments(metadata);
  }

  static getPageMediaType(page: PageInfo | null | undefined, sourceIndex?: number): PageSourceInfo['type'] | PageInfo['type'] | '' {
    return ArchiveUtils.getPageMediaType(page, sourceIndex);
  }

  static getPagePrimaryKey(page: Pick<PageInfo, 'id' | 'defaultSource' | 'sources' | 'defaultSourceIndex'> | null | undefined): string {
    return ArchiveUtils.getPagePrimaryKey(page);
  }

  static getPageDisplayTitle(page: PageInfo | null | undefined, sourceIndex?: number): string {
    return ArchiveUtils.getPageDisplayTitle(page, sourceIndex);
  }

  static getPageDisplayMetadata(page: PageInfo | null | undefined, sourceIndex?: number): PageInfo['metadata'] | undefined {
    return ArchiveUtils.getPageDisplayMetadata(page, sourceIndex);
  }

  static getDownloadUrl(id: string): string {
    return `/api/archives/${encodeURIComponent(id)}/download`;
  }

  static async getDownloadParts(id: string): Promise<ArchiveDownloadPart[]> {
    const response = await apiClient.get<ArchiveDownloadPartsResponse>(`/api/archives/${encodeURIComponent(id)}/download/parts`);
    const payload = response.data;
    if (!isSuccessResponse(payload?.success)) {
      throw new Error(payload?.error || 'Failed to get download parts');
    }
    return Array.isArray(payload.parts) ? payload.parts : [];
  }

  static async downloadArchive(id: string): Promise<void> {
    const parts = await this.getDownloadParts(id);
    if (parts.length === 0) {
      window.open(this.getDownloadUrl(id), '_blank');
      return;
    }
    for (const part of parts) {
      const link = document.createElement('a');
      link.href = this.addTokenToUrl(part.url || this.getDownloadUrl(id));
      link.download = part.name || '';
      link.rel = 'noopener';
      document.body.appendChild(link);
      link.click();
      document.body.removeChild(link);
    }
  }

  /**
   * Cookie 鉴权下无需再拼接 token query。
   */
  static addTokenToUrl(url: string): string {
    return url;
  }

  private static readServerInfoStorage(): { expiresAt: number; data: ServerInfo } | null {
    if (typeof window === 'undefined') return null;
    try {
      const raw = window.localStorage.getItem(this.SERVER_INFO_CACHE_KEY);
      if (!raw) return null;
      const parsed = JSON.parse(raw) as { expiresAt?: number; data?: ServerInfo };
      if (!parsed || typeof parsed.expiresAt !== 'number' || !parsed.data) return null;
      return {
        expiresAt: parsed.expiresAt,
        data: parsed.data,
      };
    } catch {
      return null;
    }
  }

  private static writeServerInfoStorage(entry: { expiresAt: number; data: ServerInfo } | null): void {
    if (typeof window === 'undefined') return;
    try {
      if (!entry) {
        window.localStorage.removeItem(this.SERVER_INFO_CACHE_KEY);
        return;
      }
      window.localStorage.setItem(this.SERVER_INFO_CACHE_KEY, JSON.stringify(entry));
    } catch {
      // ignore storage write failures
    }
  }

  static getCachedServerInfo(): ServerInfo | null {
    const now = Date.now();
    if (this.serverInfoCache && this.serverInfoCache.expiresAt > now) {
      return this.serverInfoCache.data;
    }

    const stored = this.readServerInfoStorage();
    if (stored && stored.expiresAt > now) {
      this.serverInfoCache = stored;
      return stored.data;
    }

    return null;
  }

  static async getServerInfo(options?: { force?: boolean }): Promise<ServerInfo> {
    if (!options?.force) {
      const cached = this.getCachedServerInfo();
      if (cached) {
        return cached;
      }
    }

    if (!options?.force && this.serverInfoInflight) {
      return this.serverInfoInflight;
    }

    const request = (async () => {
      const response = await apiClient.get('/api/info');
      const entry = {
        data: response.data as ServerInfo,
        expiresAt: Date.now() + this.SERVER_INFO_CACHE_TTL_MS,
      };
      this.serverInfoCache = entry;
      this.writeServerInfoStorage(entry);
      return entry.data;
    })().finally(() => {
      this.serverInfoInflight = null;
    });

    this.serverInfoInflight = request;
    return request;
  }

  /**
   * 新的分片上传方法（推荐使用）
   * 支持断点续传、进度显示、错误重试等功能
   */
  static async uploadArchiveWithChunks(
    file: File,
    metadata?: UploadMetadata,
    callbacks?: UploadProgressCallback
  ): Promise<UploadResult> {
    // 默认回调函数
    const defaultCallbacks: UploadProgressCallback = {
      onProgress: () => {},
      onChunkComplete: () => {},
      onError: () => {}
    };
    const mergedMetadata: UploadMetadata = {
      ...(metadata || {}),
      targetType: 'archive',
      contentType: file.type || (metadata?.contentType ?? '')
    };

    return await ChunkedUploadService.uploadWithChunks(
      file,
      mergedMetadata,
      callbacks || defaultCallbacks
    );
  }

  
  /**
   * 恢复上传
   */
  static async resumeUpload(
    taskId: string,
    file: File,
    metadata?: UploadMetadata,
    callbacks?: UploadProgressCallback
  ): Promise<UploadResult> {
    const defaultCallbacks: UploadProgressCallback = {
      onProgress: () => {},
      onChunkComplete: () => {},
      onError: () => {}
    };
    const mergedMetadata: UploadMetadata = {
      ...(metadata || {}),
      targetType: 'archive',
      contentType: file.type || (metadata?.contentType ?? '')
    };

    return await ChunkedUploadService.resumeUpload(
      taskId,
      file,
      mergedMetadata,
      callbacks || defaultCallbacks
    );
  }

  // ==================== 下载相关方法 ====================

  /**
   * 从单个URL下载档案
   * @param url 下载链接
   * @param metadata 下载元数据
   * @param callbacks 进度回调
   */
  static async downloadFromUrl(
    url: string,
    metadata?: DownloadMetadata,
    callbacks?: DownloadProgressCallback
  ): Promise<DownloadResult> {
    try {
      callbacks?.onProgress?.(0);

      const response = await apiClient.post('/api/download_url', {
        url,
        title: metadata?.title,
        tags: metadata?.tags,
        summary: metadata?.summary,
        category_id: metadata?.categoryId
      });

      const rawSuccess = response.data?.success;
      const enqueueSuccess = isSuccessResponse(rawSuccess);

      if (!enqueueSuccess) {
        const errorMessage = response.data?.error || 'Download failed';
        callbacks?.onError?.(errorMessage);
        return { success: false, error: errorMessage, archives: [] };
      }

      const jobId = response.data?.job;
      if (!jobId) {
        // 兼容旧返回（若后端仍直接返回id等信息）
        const result: DownloadResult = {
          success: true,
          id: response.data.id,
          error: response.data.error,
          archives: response.data.relative_path ? [{
            relativePath: response.data.relative_path,
            pluginRelativePath: response.data.plugin_relative_path,
            filename: response.data.filename
          }] : []
        };
        callbacks?.onProgress?.(100);
        callbacks?.onComplete?.(result);
        return result;
      }

      const finalTask = await this.waitForTaskCompletion(Number(jobId), (task) => {
        const p = typeof task.progress === 'number' ? task.progress : 0;
        callbacks?.onProgress?.(Math.max(0, Math.min(100, p)));
        callbacks?.onTaskUpdate?.(task);
      });

      const parsed = ArchiveUtils.parseDownloadTaskOutput(finalTask.result, finalTask.status === 'completed');
      if (finalTask.status === 'failed' || parsed.success === false) {
        const err = parsed.error || finalTask.result || finalTask.message || 'Download failed';
        const failResult: DownloadResult = { success: false, error: err, archives: [] };
        callbacks?.onComplete?.(failResult);
        return failResult;
      }

      const okResult: DownloadResult = {
        success: true,
        id: parsed.id,
        archives: parsed.archives || []
      };
      callbacks?.onProgress?.(100);
      callbacks?.onComplete?.(okResult);
      return okResult;
    } catch (error: any) {
      const errorMessage = error.response?.data?.error || error.message || 'Download failed';
      callbacks?.onError?.(errorMessage);

      return {
        success: false,
        error: errorMessage,
        archives: []
      };
    }
  }

  /**
   * 执行元数据插件（进入TaskPool，返回的job由前端轮询）
   */
  static async runMetadataPlugin(
    archiveId: string,
    namespace: string,
    param?: string,
    callbacks?: MetadataPluginRunCallbacks,
    options?: MetadataPluginRunOptions
  ): Promise<Task> {
    return await this.runMetadataPluginForTarget(
      'archive',
      archiveId,
      namespace,
      param,
      callbacks,
      options
    );
  }

  /**
   * 执行元数据插件（支持 archive / tankoubon 目标）
   * - Preview (writeBack=false): 返回 wasm_task，前端读取输出并填充编辑表单
   * - Write-back (writeBack=true): 返回 metadata_plugin，再跟踪 callback 任务完成持久化
   */
  static async runMetadataPluginForTarget(
    targetType: 'archive' | 'tankoubon',
    targetId: string,
    namespace: string,
    param?: string,
    callbacks?: MetadataPluginRunCallbacks,
    options?: MetadataPluginRunOptions
  ): Promise<Task> {
    const payload: Record<string, unknown> = {
      target_type: targetType,
      target_id: targetId,
      namespace,
      param: param || '',
      // Default is preview/query (no persistence). Explicitly pass the flag so behavior is stable.
      write_back: options?.writeBack ? 1 : 0,
    };
    if (options?.metadata) {
      payload.metadata = options.metadata;
    }

    const response = await apiClient.post('/api/metadata_plugin', payload);

    const rawSuccess = response.data?.success;
    const enqueueSuccess = isSuccessResponse(rawSuccess);

    if (!enqueueSuccess) {
      const errorMessage = response.data?.error || 'Metadata plugin enqueue failed';
      throw new Error(errorMessage);
    }

    const jobId = response.data?.job;
    if (!jobId) {
      throw new Error('No job id returned');
    }

    // Two modes:
    // - Preview/query (default): API returns a `wasm_task` job. Frontend reads plugin output from that task.
    // - Write-back: API returns a `metadata_plugin` job which spawns a callback that persists data.
    const taskType = String(response.data?.task_type || response.data?.taskType || '').trim();
    const writeBack = Boolean(response.data?.write_back ?? response.data?.writeBack ?? options?.writeBack);
    if (!writeBack || taskType === 'wasm_task') {
      return await this.waitForTaskCompletion(Number(jobId), (task) => {
        callbacks?.onUpdate?.(task);
      });
    }

    const enqueueTask = await this.waitForTaskCompletion(Number(jobId), (task) => {
      callbacks?.onUpdate?.(task);
    });

    const callbackTaskId = ArchiveUtils.parseCallbackTaskId(enqueueTask.result);

    if (!callbackTaskId || !Number.isFinite(callbackTaskId) || callbackTaskId <= 0) {
      return enqueueTask;
    }

    const finalTask = await this.waitForTaskCompletion(callbackTaskId, (task) => {
      callbacks?.onUpdate?.(task);
    });

    return finalTask;
  }

  private static async waitForTaskCompletion(
    jobId: number,
    onUpdate?: (task: Task) => void,
    options?: { timeoutMs?: number }
  ): Promise<Task> {
    return await TaskPoolService.waitForTaskTerminal(jobId, {
      timeoutMs: options?.timeoutMs ?? 10 * 60 * 1000,
      onUpdate: (task) => onUpdate?.(task),
    });
  }

  /**
   * 批量下载URL
   * @param urls 下载链接数组
   * @param metadata 下载元数据
   * @param callbacks 进度回调
   */
  static async downloadMultipleUrls(
    urls: string[],
    metadata?: DownloadMetadata,
    callbacks?: DownloadProgressCallback
  ): Promise<DownloadResult[]> {
    const results: DownloadResult[] = [];

    for (let i = 0; i < urls.length; i++) {
      const url = urls[i].trim();
      if (!url) continue;

      try {
        const result = await this.downloadFromUrl(url, metadata, {
          onProgress: (progress) => {
            callbacks?.onProgress?.(ArchiveUtils.computeOverallDownloadProgress(i, progress, urls.length));
          },
          onComplete: callbacks?.onComplete,
          onError: callbacks?.onError
        });

        results.push(result);
      } catch (error: any) {
        results.push({
          success: false,
          error: error.message || 'Download failed',
          archives: []
        });
      }
    }

    return results;
  }

  /**
   * 模拟下载进度（用于UI测试，实际会调用真实API）
   * @param url 下载链接
   * @param callbacks 进度回调
   */
  static async simulateDownload(
    url: string,
    callbacks?: DownloadProgressCallback
  ): Promise<DownloadResult> {
    try {
      // 模拟下载进度
      for (let i = 0; i <= 100; i += 10) {
        await new Promise(resolve => setTimeout(resolve, 200));
        callbacks?.onProgress?.(i);
      }

      const result: DownloadResult = {
        success: true,
        id: Math.random().toString(36).substr(2, 9),
        archives: [{
          relativePath: `archive/archive_${Date.now()}.zip`,
          pluginRelativePath: `plugins/simulate/archive_${Date.now()}.zip`,
          filename: `archive_${Date.now()}.zip`
        }]
      };

      callbacks?.onComplete?.(result);
      return result;
    } catch (error: any) {
      const errorMessage = error.message || 'Download failed';
      callbacks?.onError?.(errorMessage);

      return {
        success: false,
        error: errorMessage,
        archives: []
      };
    }
  }
}
