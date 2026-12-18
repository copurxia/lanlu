import { apiClient } from '../api';
import { extractApiError, isSuccessResponse } from '@/lib/utils/api-utils';
import { clearClientCachePrefix, readClientCache, writeClientCache } from '@/lib/utils/source-client-cache';
import { appEvents, AppEvents } from '@/lib/utils/events';
import type { Archive } from '@/types/archive';

export interface SourceLibraryItem {
  id: number;
  source_id: string;
  source_namespace: string;
  remote_id: string;
  kind: 'archive' | 'tankoubon';
  category_id: number;
  title: string;
  description: string;
  tags: string[];
  cover: string;
  page_count: number;
  progress?: number;
  isnew?: boolean;
  isfavorite?: boolean;
  created_at?: string;
  updated_at?: string;
}

export interface SourceLibraryUpsertInput {
  source_namespace: string;
  remote_id: string;
  kind: 'archive' | 'tankoubon';
  category_id: number;
  title?: string;
  description?: string;
  tags?: string[];
  cover?: string;
  page_count?: number;
}

type SourceLibraryOptions = {
  bypassCache?: boolean;
  signal?: AbortSignal;
};

type ApiEnvelope = {
  success?: unknown;
  data?: unknown;
  error?: string;
  message?: string;
};

const CACHE_PREFIX = 'source-library:v1:';
const LIST_CACHE_TTL_MS = 60_000;

function asRecord(value: unknown): Record<string, unknown> | null {
  return value && typeof value === 'object' && !Array.isArray(value)
    ? (value as Record<string, unknown>)
    : null;
}

function normalizeItem(raw: unknown): SourceLibraryItem | null {
  const row = asRecord(raw);
  if (!row) return null;
  const sourceNamespace = String(row.source_namespace ?? '').trim();
  const remoteId = String(row.remote_id ?? '').trim();
  if (!sourceNamespace || !remoteId) return null;
  const tags = Array.isArray(row.tags)
    ? row.tags.map((tag) => String(tag || '').trim()).filter(Boolean)
    : [];
  const kind = row.kind === 'tankoubon' ? 'tankoubon' : 'archive';
  return {
    id: Number(row.id || 0) || 0,
    source_id: String(row.source_id ?? `source:${sourceNamespace}:${remoteId}`),
    source_namespace: sourceNamespace,
    remote_id: remoteId,
    kind,
    category_id: Number(row.category_id || 0) || 0,
    title: String(row.title ?? ''),
    description: String(row.description ?? ''),
    tags,
    cover: String(row.cover ?? ''),
    page_count: Number(row.page_count || 0) || 0,
    progress: typeof row.progress === 'number' ? row.progress : Number(row.progress || 0) || 0,
    isnew: row.isnew === true,
    isfavorite: row.isfavorite === true,
    created_at: typeof row.created_at === 'string' ? row.created_at : undefined,
    updated_at: typeof row.updated_at === 'string' ? row.updated_at : undefined,
  };
}

function normalizeItems(raw: unknown): SourceLibraryItem[] {
  if (!Array.isArray(raw)) return [];
  const items: SourceLibraryItem[] = [];
  for (const entry of raw) {
    const normalized = normalizeItem(entry);
    if (normalized) items.push(normalized);
  }
  return items;
}

function invalidateSourceLibraryCache(): void {
  clearClientCachePrefix(CACHE_PREFIX);
}

export function sourceLibraryItemToArchive(item: SourceLibraryItem): Archive {
  const sourceId = item.source_id || `source:${item.source_namespace}:${item.remote_id}`;
  return {
    arcid: sourceId,
    title: item.title || item.remote_id,
    filename: '',
    description: item.description || '',
    tags: Array.isArray(item.tags) ? item.tags.join(', ') : '',
    pagecount: item.page_count || 0,
    progress: item.progress || 0,
    completed: false,
    isnew: item.isnew === true,
    isfavorite: item.isfavorite === true,
    archivetype: 'image',
    lastreadtime: 0,
    size: 0,
    assets: {},
    cover_url: item.cover || undefined,
  };
}

export class SourceLibraryService {
  private static listCacheKey(categoryId?: string | number): string {
    const raw = categoryId === undefined || categoryId === null ? '' : String(categoryId).trim();
    const suffix = raw ? `category:${raw}` : 'all';
    return `${CACHE_PREFIX}list:${suffix}`;
  }

  private static sourceCacheKey(sourceId: string): string {
    return `${CACHE_PREFIX}source:${sourceId}`;
  }

  static async list(
    categoryId?: string | number,
    options?: SourceLibraryOptions
  ): Promise<SourceLibraryItem[]> {
    const rawCategory = categoryId === undefined || categoryId === null ? '' : String(categoryId).trim();
    const cacheKey = this.listCacheKey(rawCategory || undefined);
    if (!options?.bypassCache) {
      const cached = readClientCache<SourceLibraryItem[]>(cacheKey);
      if (cached) return cached;
    }
    try {
      const params = rawCategory && rawCategory.toLowerCase() !== 'all'
        ? { category_id: rawCategory }
        : undefined;
      const response = await apiClient.get<ApiEnvelope>('/api/source-library', {
        params,
        signal: options?.signal,
      });
      const payload = asRecord(response.data) as ApiEnvelope | null;
      if (!payload || !isSuccessResponse(payload.success)) return [];
      const items = normalizeItems(payload.data);
      writeClientCache(cacheKey, items, LIST_CACHE_TTL_MS);
      return items;
    } catch {
      return [];
    }
  }

  static async getBySourceId(
    sourceId: string,
    options?: SourceLibraryOptions
  ): Promise<SourceLibraryItem | null> {
    if (!sourceId) return null;
    const cacheKey = this.sourceCacheKey(sourceId);
    if (!options?.bypassCache) {
      const cached = readClientCache<SourceLibraryItem | null>(cacheKey);
      if (cached !== undefined) return cached;
    }
    try {
      const response = await apiClient.get<ApiEnvelope>('/api/source-library', {
        params: { source_id: sourceId },
        signal: options?.signal,
      });
      const payload = asRecord(response.data) as ApiEnvelope | null;
      if (!payload || !isSuccessResponse(payload.success)) return null;
      const items = normalizeItems(payload.data);
      const item = items[0] ?? null;
      writeClientCache(cacheKey, item, LIST_CACHE_TTL_MS);
      return item;
    } catch {
      return null;
    }
  }

  static async upsert(
    input: SourceLibraryUpsertInput
  ): Promise<{ success: boolean; item?: SourceLibraryItem; error?: string }> {
    try {
      const response = await apiClient.post<ApiEnvelope>('/api/source-library', {
        source_namespace: input.source_namespace,
        remote_id: input.remote_id,
        kind: input.kind,
        category_id: input.category_id,
        title: input.title ?? '',
        description: input.description ?? '',
        tags: input.tags ?? [],
        cover: input.cover ?? '',
        page_count: input.page_count ?? 0,
      });
      const payload = response.data as ApiEnvelope | null;
      if (!payload || !isSuccessResponse(payload.success)) {
        return {
          success: false,
          error: payload?.error || payload?.message || 'Failed to add to category',
        };
      }
      const item = normalizeItem(payload.data) ?? undefined;
      invalidateSourceLibraryCache();
      appEvents.emit(AppEvents.SOURCE_LIBRARY_CHANGED);
      return { success: true, item };
    } catch (error) {
      return { success: false, error: extractApiError(error, 'Failed to add to category') };
    }
  }

  static async remove(sourceId: string): Promise<{ success: boolean; error?: string }> {
    if (!sourceId) return { success: false, error: 'source_id is required' };
    try {
      const response = await apiClient.delete<ApiEnvelope>('/api/source-library', {
        params: { source_id: sourceId },
      });
      const payload = response.data as ApiEnvelope | null;
      if (!payload || !isSuccessResponse(payload.success)) {
        return {
          success: false,
          error: payload?.error || payload?.message || 'Failed to remove from category',
        };
      }
      invalidateSourceLibraryCache();
      appEvents.emit(AppEvents.SOURCE_LIBRARY_CHANGED);
      return { success: true };
    } catch (error) {
      return { success: false, error: extractApiError(error, 'Failed to remove from category') };
    }
  }

  static buildCacheKeyForTest(categoryId?: string | number): string {
    return this.listCacheKey(categoryId);
  }

  static clearCache(): void {
    invalidateSourceLibraryCache();
  }
}
