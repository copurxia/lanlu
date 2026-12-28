import {apiClient, extractApiError} from './client';
import type {Archive} from '../types/api';

export interface SourcePluginSummary {
  namespace: string;
  name: string;
  version: string;
  description: string;
  author: string;
  icon: string;
  enabled: boolean;
  tags: string;
}

export interface SourceItem {
  source_namespace: string;
  remote_id: string;
  kind: 'archive' | 'tankoubon';
  title: string;
  subtitle?: string;
  cover?: string;
  tags?: string[];
  description?: string;
  page_count?: number;
  children?: SourceItem[];
}

export interface SourceBrowseResult {
  success: boolean;
  error?: string;
  data?: {
    items: SourceItem[];
    next_page?: number;
  };
}

export interface SourceFilterOption {
  label: string;
  value: string;
}

export interface SourceFilter {
  key: string;
  label: string;
  type: 'tabs' | 'select' | 'multi-select' | 'toggle' | 'text' | 'range';
  options?: SourceFilterOption[];
  default?: string | string[] | boolean;
}

export interface SourceFilterResult {
  success: boolean;
  filters?: SourceFilter[];
  error?: string;
}

export interface SourceDownloadResult {
  success: boolean;
  task_id?: number;
  error?: string;
}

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

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

export function parseSourceId(id: string): {namespace: string; remoteId: string} | null {
  if (!id || !id.startsWith('source:')) return null;
  const rest = id.slice('source:'.length);
  const sep = rest.indexOf(':');
  if (sep <= 0) return null;
  const namespace = rest.slice(0, sep);
  const remoteId = rest.slice(sep + 1);
  if (!namespace || !remoteId) return null;
  return {namespace, remoteId};
}

export function sourceIdFromSourceItem(
  item: Pick<SourceItem, 'source_namespace' | 'remote_id'>,
): string {
  return `source:${item.source_namespace}:${item.remote_id}`;
}

function parseSourceItem(raw: unknown): SourceItem | null {
  if (!isRecord(raw)) return null;
  const kind = raw.kind;
  if (kind !== 'archive' && kind !== 'tankoubon') return null;
  const remoteId = String(raw.remote_id ?? '');
  const sourceNs = String(raw.source_namespace ?? '');
  if (!remoteId || !sourceNs) return null;
  return {
    source_namespace: sourceNs,
    remote_id: remoteId,
    kind,
    title: String(raw.title ?? ''),
    subtitle: typeof raw.subtitle === 'string' ? raw.subtitle : undefined,
    cover: typeof raw.cover === 'string' ? raw.cover : undefined,
    tags: Array.isArray(raw.tags)
      ? raw.tags.map(tag => String(tag ?? '').trim()).filter(Boolean)
      : undefined,
    description: typeof raw.description === 'string' ? raw.description : undefined,
    page_count: typeof raw.page_count === 'number' ? raw.page_count : undefined,
    children: Array.isArray(raw.children)
      ? raw.children.map(parseSourceItem).filter((item): item is SourceItem => item !== null)
      : undefined,
  };
}

function parseBrowseResult(parsed: unknown, fallbackError: string): SourceBrowseResult {
  if (!isRecord(parsed)) return {success: false, error: fallbackError};
  if (!parsed.success) {
    return {
      success: false,
      error: (typeof parsed.error === 'string' ? parsed.error : undefined) || fallbackError,
    };
  }
  const data = isRecord(parsed.data) ? parsed.data : parsed;
  const rawItems = Array.isArray(data.items) ? data.items : [];
  const items = rawItems
    .map(parseSourceItem)
    .filter((item): item is SourceItem => item !== null);
  const nextPage = data.next_page ?? data.nextPage;
  const nextPageNumber = Number(nextPage);
  return {
    success: true,
    data: {
      items,
      next_page:
        nextPage !== undefined && nextPage !== null && Number.isFinite(nextPageNumber) && nextPageNumber > 0
          ? nextPageNumber
          : undefined,
    },
  };
}

function normalizeSourceLibraryItem(raw: unknown): SourceLibraryItem | null {
  if (!isRecord(raw)) return null;
  const sourceNamespace = String(raw.source_namespace ?? '').trim();
  const remoteId = String(raw.remote_id ?? '').trim();
  if (!sourceNamespace || !remoteId) return null;
  const tags = Array.isArray(raw.tags)
    ? raw.tags.map(tag => String(tag || '').trim()).filter(Boolean)
    : [];
  const kind = raw.kind === 'tankoubon' ? 'tankoubon' : 'archive';
  return {
    id: Number(raw.id || 0) || 0,
    source_id: String(raw.source_id ?? `source:${sourceNamespace}:${remoteId}`),
    source_namespace: sourceNamespace,
    remote_id: remoteId,
    kind,
    category_id: Number(raw.category_id || 0) || 0,
    title: String(raw.title ?? ''),
    description: String(raw.description ?? ''),
    tags,
    cover: String(raw.cover ?? ''),
    page_count: Number(raw.page_count || 0) || 0,
    progress: typeof raw.progress === 'number' ? raw.progress : Number(raw.progress || 0) || 0,
    isnew: raw.isnew === true,
    isfavorite: raw.isfavorite === true,
    created_at: typeof raw.created_at === 'string' ? raw.created_at : undefined,
    updated_at: typeof raw.updated_at === 'string' ? raw.updated_at : undefined,
  };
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
    isnew: item.isnew === true,
    isfavorite: item.isfavorite === true,
    archivetype: 'image',
    lastreadtime: 0,
    size: 0,
    assets: {},
    cover_url: item.cover || undefined,
  };
}

function isSuccessResponse(value: unknown): boolean {
  return value === true || value === 1 || value === '1' || value === 'true';
}

export const SourcePluginService = {
  async listSourcePlugins(): Promise<SourcePluginSummary[]> {
    const response = await apiClient.get('/api/admin/source-plugins');
    return Array.isArray(response.data) ? (response.data as SourcePluginSummary[]) : [];
  },

  async home(
    namespace: string,
    params: Record<string, unknown> = {},
  ): Promise<SourceBrowseResult> {
    try {
      const parsed = await this.executeAction(namespace, 'source_home', params);
      return parseBrowseResult(parsed, 'Failed to browse home');
    } catch (error) {
      return {success: false, error: extractApiError(error, 'Failed to browse home')};
    }
  },

  async search(
    namespace: string,
    query: string,
    page = 1,
    params: Record<string, unknown> = {},
  ): Promise<SourceBrowseResult> {
    try {
      const parsed = await this.executeAction(namespace, 'source_search', {
        query,
        page,
        ...params,
      });
      return parseBrowseResult(parsed, 'Failed to search');
    } catch (error) {
      return {success: false, error: extractApiError(error, 'Failed to search')};
    }
  },

  async getFilters(namespace: string): Promise<SourceFilterResult> {
    try {
      const parsed = await this.executeAction(namespace, 'source_filters', {});
      if (!isRecord(parsed) || !parsed.success) {
        return {
          success: false,
          error: isRecord(parsed) && typeof parsed.error === 'string' ? parsed.error : undefined,
        };
      }
      const data = isRecord(parsed.data) ? parsed.data : parsed;
      const rawFilters = Array.isArray(data.filters) ? data.filters : [];
      const filters: SourceFilter[] = [];
      for (const raw of rawFilters) {
        if (!isRecord(raw)) continue;
        const key = String(raw.key ?? '');
        const label = String(raw.label ?? '');
        const type = String(raw.type ?? '');
        if (!key || !label) continue;
        if (!['tabs', 'select', 'multi-select', 'toggle', 'text', 'range'].includes(type)) {
          continue;
        }
        const options = Array.isArray(raw.options)
          ? raw.options
              .filter(isRecord)
              .map(option => ({
                label: String(option.label ?? ''),
                value: String(option.value ?? ''),
              }))
          : undefined;
        filters.push({key, label, type: type as SourceFilter['type'], options});
      }
      return {success: true, filters};
    } catch (error) {
      return {success: false, error: extractApiError(error, 'Failed to get source filters')};
    }
  },

  async download(
    namespace: string,
    remoteId: string,
    categoryId: number,
    kind: 'archive' | 'tankoubon' = 'archive',
  ): Promise<SourceDownloadResult> {
    try {
      const response = await apiClient.post(
        `/api/admin/source-plugins/${encodeURIComponent(namespace)}/download`,
        {remote_id: remoteId, category_id: String(categoryId), kind},
      );
      const data = response.data as Record<string, unknown>;
      return {
        success: Boolean(data?.success),
        task_id: typeof data?.task_id === 'number' ? data.task_id : Number(data?.task_id) || undefined,
        error: typeof data?.error === 'string' ? data.error : undefined,
      };
    } catch (error) {
      return {success: false, error: extractApiError(error, 'Failed to create download task')};
    }
  },

  async executeAction(
    namespace: string,
    action: string,
    params: Record<string, unknown>,
  ): Promise<unknown> {
    const response = await apiClient.post(
      `/api/admin/source-plugins/${encodeURIComponent(namespace)}/action/${encodeURIComponent(action)}`,
      params,
    );
    return response.data;
  },
};

export const SourceLibraryService = {
  async list(categoryId?: string | number): Promise<SourceLibraryItem[]> {
    try {
      const rawCategory =
        categoryId === undefined || categoryId === null ? '' : String(categoryId).trim();
      const params =
        rawCategory && rawCategory.toLowerCase() !== 'all'
          ? {category_id: rawCategory}
          : undefined;
      const response = await apiClient.get('/api/source-library', {params});
      const payload = isRecord(response.data) ? response.data : null;
      if (!payload || !isSuccessResponse(payload.success)) return [];
      const rawItems = Array.isArray(payload.data) ? payload.data : [];
      return rawItems
        .map(normalizeSourceLibraryItem)
        .filter((item): item is SourceLibraryItem => item !== null);
    } catch {
      return [];
    }
  },

  async getBySourceId(sourceId: string): Promise<SourceLibraryItem | null> {
    if (!sourceId) return null;
    try {
      const response = await apiClient.get('/api/source-library', {params: {source_id: sourceId}});
      const payload = isRecord(response.data) ? response.data : null;
      if (!payload || !isSuccessResponse(payload.success)) return null;
      const rawItems = Array.isArray(payload.data) ? payload.data : [];
      const normalized = rawItems
        .map(normalizeSourceLibraryItem)
        .filter((item): item is SourceLibraryItem => item !== null);
      return normalized[0] ?? null;
    } catch {
      return null;
    }
  },

  async upsert(
    input: SourceLibraryUpsertInput,
  ): Promise<{success: boolean; item?: SourceLibraryItem; error?: string}> {
    try {
      const response = await apiClient.post('/api/source-library', {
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
      const payload = isRecord(response.data) ? response.data : null;
      if (!payload || !isSuccessResponse(payload.success)) {
        return {
          success: false,
          error:
            (typeof payload?.error === 'string' && payload.error) ||
            (typeof payload?.message === 'string' && payload.message) ||
            'Failed to add to category',
        };
      }
      const item = normalizeSourceLibraryItem(payload.data) ?? undefined;
      return {success: true, item};
    } catch (error) {
      return {success: false, error: extractApiError(error, 'Failed to add to category')};
    }
  },

  async remove(sourceId: string): Promise<{success: boolean; error?: string}> {
    if (!sourceId) return {success: false, error: 'source_id is required'};
    try {
      const response = await apiClient.delete('/api/source-library', {
        params: {source_id: sourceId},
      });
      const payload = isRecord(response.data) ? response.data : null;
      if (!payload || !isSuccessResponse(payload.success)) {
        return {
          success: false,
          error:
            (typeof payload?.error === 'string' && payload.error) ||
            (typeof payload?.message === 'string' && payload.message) ||
            'Failed to remove from category',
        };
      }
      return {success: true};
    } catch (error) {
      return {success: false, error: extractApiError(error, 'Failed to remove from category')};
    }
  },
};
