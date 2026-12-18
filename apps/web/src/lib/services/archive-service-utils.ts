import type { Archive, MetadataPageAttachment, SearchCategoryGroup } from '@/types/archive';
import type { Tankoubon } from '@/types/tankoubon';
import { normalizeArchiveAssets, normalizeArchivePayload } from '@/lib/utils/archive-assets';
import { isSuccessResponse } from '@/lib/utils/api-utils';

export interface PageSourceInfo {
  id: string;
  path: string;
  url: string;
  type: 'image' | 'video' | 'audio' | 'html';
  title?: string;
  metadata?: {
    title?: string;
    description?: string;
    path?: string;
    thumb_asset_id?: number;
    thumb?: string;
    attachments?: MetadataPageAttachment[];
    release_at?: string;
  };
}

// 页面信息接口（支持图片、视频和HTML）
export interface PageInfo {
  id: string;
  path: string;
  type: 'image' | 'video' | 'audio' | 'html';
  title?: string;  // 章节标题（EPUB类型会有值）
  groupKey?: string;
  defaultSourceIndex?: number;
  sourceCount?: number;
  defaultSource?: PageSourceInfo;
  sources?: PageSourceInfo[];
  metadata?: {
    title?: string;
    description?: string;
    path?: string;
    thumb_asset_id?: number;
    thumb?: string;
    attachments?: MetadataPageAttachment[];
    release_at?: string;
  };
}

export function extractPathFromPageUrl(url: string, origin?: string): string {
  const raw = String(url || '').trim();
  if (!raw) return '';

  try {
    const base =
      origin ?? (typeof window !== 'undefined' ? window.location.origin : 'http://localhost');
    const parsed = new URL(raw, base);
    const queryPath = parsed.searchParams.get('path');
    if (queryPath) return queryPath;
  } catch {
    // ignore and try lightweight parsing fallback
  }

  const marker = 'path=';
  const markerIndex = raw.indexOf(marker);
  if (markerIndex < 0) return '';
  const encoded = raw.slice(markerIndex + marker.length).split('&')[0];
  try {
    return decodeURIComponent(encoded);
  } catch {
    return encoded;
  }
}

export function normalizePageAttachments(rawAttachments: unknown): MetadataPageAttachment[] | undefined {
  if (!Array.isArray(rawAttachments)) return undefined;
  const attachments: MetadataPageAttachment[] = [];
  for (const rawAttachment of rawAttachments) {
    const slot = typeof rawAttachment?.slot === 'string' ? rawAttachment.slot.trim().toLowerCase() : '';
    const name = typeof rawAttachment?.name === 'string' ? rawAttachment.name.trim() : '';
    const rawAssetId = Number(rawAttachment?.asset_id || 0);
    const assetId = Number.isFinite(rawAssetId) && rawAssetId > 0 ? Math.trunc(rawAssetId) : 0;
    if (!slot || !name || assetId <= 0) continue;
    attachments.push({
      slot,
      name,
      asset_id: assetId,
      mime_type:
        typeof rawAttachment?.mime_type === 'string' && rawAttachment.mime_type.trim()
          ? rawAttachment.mime_type.trim()
          : undefined,
      kind:
        typeof rawAttachment?.kind === 'string' && rawAttachment.kind.trim()
          ? rawAttachment.kind.trim().toLowerCase()
          : undefined,
      language:
        typeof rawAttachment?.language === 'string' && rawAttachment.language.trim()
          ? rawAttachment.language.trim().toLowerCase()
          : undefined,
      order_index: Number.isFinite(Number(rawAttachment?.order_index))
        ? Math.trunc(Number(rawAttachment.order_index))
        : undefined,
    });
  }
  return attachments.length > 0 ? attachments : undefined;
}

export function normalizePageMetadata(
  rawMetadata: any,
  addTokenToUrl: (url: string) => string
): PageInfo['metadata'] | undefined {
  if (!rawMetadata) return undefined;
  const rawThumbAssetId = Number(rawMetadata.thumb_asset_id || 0);
  const thumbAssetId = Number.isFinite(rawThumbAssetId) && rawThumbAssetId > 0 ? rawThumbAssetId : 0;
  const legacyThumb = typeof rawMetadata.thumb === 'string' ? rawMetadata.thumb : '';
  const thumbUrl =
    thumbAssetId > 0
      ? addTokenToUrl(`/api/assets/${thumbAssetId}`)
      : legacyThumb
        ? addTokenToUrl(legacyThumb)
        : '';
  const attachments = normalizePageAttachments(rawMetadata.attachments);

  return {
    ...rawMetadata,
    thumb_asset_id: thumbAssetId > 0 ? thumbAssetId : undefined,
    thumb: thumbUrl || undefined,
    attachments,
    release_at:
      typeof rawMetadata.release_at === 'string' && rawMetadata.release_at.trim()
        ? rawMetadata.release_at.trim()
        : undefined,
  };
}

export type ArchivePageNormalizeContext = {
  archiveId: string;
  addTokenToUrl: (url: string) => string;
  getPageUrl: (id: string, path: string) => string;
};

export function normalizeArchivePage(rawPage: any, ctx: ArchivePageNormalizeContext): PageInfo {
  const normalizePath = (raw: any): string => {
    return typeof raw?.path === 'string' && raw.path.trim()
      ? raw.path
      : extractPathFromPageUrl(String(raw?.url || ''));
  };

  const buildPageUrl = (path: string, fallbackUrl: string): string => {
    const normalizedFallbackUrl = String(fallbackUrl || '').trim();
    if (normalizedFallbackUrl) {
      return ctx.addTokenToUrl(normalizedFallbackUrl);
    }
    return path ? ctx.addTokenToUrl(ctx.getPageUrl(ctx.archiveId, path)) : '';
  };

  const path = normalizePath(rawPage);
  const metadata = normalizePageMetadata(rawPage?.metadata, ctx.addTokenToUrl);
  const rawDefaultSource = rawPage?.default_source ?? rawPage?.defaultSource;
  const sources = Array.isArray(rawPage?.sources)
    ? rawPage.sources.map((rawSource: any): PageSourceInfo => {
        const sourcePath = normalizePath(rawSource);
        return {
          id:
            typeof rawSource?.id === 'string' && rawSource.id.trim()
              ? rawSource.id.trim()
              : sourcePath ||
                String(rawSource?.title || '').trim() ||
                `${rawPage?.group_key || path}-source`,
          path: sourcePath,
          url: buildPageUrl(sourcePath, String(rawSource?.url || '')),
          type:
            rawSource?.type === 'video' || rawSource?.type === 'audio' || rawSource?.type === 'html'
              ? rawSource.type
              : 'image',
          title:
            typeof rawSource?.title === 'string' && rawSource.title.trim()
              ? rawSource.title.trim()
              : undefined,
          metadata: normalizePageMetadata(rawSource?.metadata, ctx.addTokenToUrl),
        };
      })
    : undefined;
  const rawDefaultSourceIndex = Number(rawPage?.default_source_index ?? rawPage?.defaultSourceIndex ?? 0);
  const defaultSourceIndex =
    Number.isFinite(rawDefaultSourceIndex) && rawDefaultSourceIndex >= 0
      ? Math.trunc(rawDefaultSourceIndex)
      : 0;
  const sourceCount = Array.isArray(sources) ? sources.length : Number(rawPage?.source_count || 0);
  const fallbackDefaultSource =
    rawDefaultSource || path
      ? ({
          id:
            typeof rawDefaultSource?.id === 'string' && rawDefaultSource.id.trim()
              ? rawDefaultSource.id.trim()
              : typeof rawPage?.id === 'string' && rawPage.id.trim()
                ? rawPage.id.trim()
                : normalizePath(rawDefaultSource) || path,
          path: normalizePath(rawDefaultSource) || path,
          url: buildPageUrl(
            normalizePath(rawDefaultSource) || path,
            String(rawDefaultSource?.url || rawPage?.url || '')
          ),
          type:
            rawDefaultSource?.type === 'video' ||
            rawDefaultSource?.type === 'audio' ||
            rawDefaultSource?.type === 'html'
              ? rawDefaultSource.type
              : rawPage?.type === 'video' || rawPage?.type === 'audio' || rawPage?.type === 'html'
                ? rawPage.type
                : 'image',
          title:
            typeof rawDefaultSource?.title === 'string' && rawDefaultSource.title.trim()
              ? rawDefaultSource.title.trim()
              : typeof rawPage?.title === 'string' && rawPage.title.trim()
                ? rawPage.title.trim()
                : undefined,
          metadata: normalizePageMetadata(rawDefaultSource?.metadata, ctx.addTokenToUrl) || metadata,
        } satisfies PageSourceInfo)
      : undefined;
  const defaultSource =
    sources && sources.length > 0
      ? sources[Math.max(0, Math.min(sources.length - 1, defaultSourceIndex))]
      : fallbackDefaultSource;

  return {
    id:
      typeof rawPage?.id === 'string' && rawPage.id.trim()
        ? rawPage.id.trim()
        : typeof rawPage?.group_key === 'string' && rawPage.group_key.trim()
          ? rawPage.group_key.trim()
          : defaultSource?.id || path,
    path,
    type:
      rawPage?.type === 'video' || rawPage?.type === 'audio' || rawPage?.type === 'html'
        ? rawPage.type
        : 'image',
    title:
      typeof rawPage?.title === 'string' && rawPage.title.trim()
        ? rawPage.title.trim()
        : undefined,
    groupKey:
      typeof rawPage?.group_key === 'string' && rawPage.group_key.trim()
        ? rawPage.group_key.trim()
        : undefined,
    defaultSourceIndex,
    sourceCount: sourceCount > 0 ? sourceCount : undefined,
    defaultSource,
    sources: sources && sources.length > 0 ? sources : undefined,
    metadata,
  };
}

export function normalizeArchivePages(rawPages: unknown, ctx: ArchivePageNormalizeContext): PageInfo[] {
  if (!Array.isArray(rawPages)) return [];
  return rawPages.map((rawPage) => normalizeArchivePage(rawPage, ctx));
}

export function getPageDefaultSource(
  page: Pick<PageInfo, 'defaultSource' | 'sources' | 'defaultSourceIndex'> | null | undefined
): PageSourceInfo | undefined {
  if (!page) return undefined;
  if (page.defaultSource) return page.defaultSource;
  const sources = Array.isArray(page.sources) ? page.sources : [];
  if (sources.length <= 0) return undefined;
  const sourceIndex = Math.max(0, Math.min(sources.length - 1, page.defaultSourceIndex ?? 0));
  return sources[sourceIndex];
}

export function getPageSource(
  page: Pick<PageInfo, 'defaultSource' | 'sources' | 'defaultSourceIndex'> | null | undefined,
  sourceIndex?: number
): PageSourceInfo | undefined {
  if (!page) return undefined;
  const sources = Array.isArray(page.sources) ? page.sources : [];
  if (typeof sourceIndex === 'number' && sources.length > 0) {
    const clamped = Math.max(0, Math.min(sources.length - 1, sourceIndex));
    return sources[clamped];
  }
  return getPageDefaultSource(page);
}

export function getPagePath(page: PageInfo | null | undefined, sourceIndex?: number): string {
  return getPageSource(page, sourceIndex)?.path?.trim() || '';
}

export function getResolvedPageUrl(page: PageInfo | null | undefined, sourceIndex?: number): string {
  return getPageSource(page, sourceIndex)?.url?.trim() || '';
}

export function getPageAttachments(
  metadata: { attachments?: MetadataPageAttachment[] } | null | undefined,
  slot?: string
): MetadataPageAttachment[] {
  const attachments = Array.isArray(metadata?.attachments) ? metadata.attachments : [];
  const normalizedSlot = String(slot || '').trim().toLowerCase();
  if (!normalizedSlot) return attachments;
  return attachments.filter((attachment) => attachment.slot === normalizedSlot);
}

function sortAttachmentsByOrderAndName(attachments: MetadataPageAttachment[]): MetadataPageAttachment[] {
  return attachments.slice().sort((a, b) => {
    const orderA = typeof a.order_index === 'number' ? a.order_index : 0;
    const orderB = typeof b.order_index === 'number' ? b.order_index : 0;
    if (orderA !== orderB) return orderA - orderB;
    return String(a.name || '').localeCompare(String(b.name || ''));
  });
}

export function getLyricsAttachments(
  metadata: { attachments?: MetadataPageAttachment[] } | null | undefined
): MetadataPageAttachment[] {
  return sortAttachmentsByOrderAndName(getPageAttachments(metadata, 'lyrics'));
}

export function getPreferredLyricsAttachment(
  metadata: { attachments?: MetadataPageAttachment[] } | null | undefined
): MetadataPageAttachment | undefined {
  return getLyricsAttachments(metadata)[0];
}

export function getSubtitleAttachments(
  metadata: { attachments?: MetadataPageAttachment[] } | null | undefined
): MetadataPageAttachment[] {
  return sortAttachmentsByOrderAndName(getPageAttachments(metadata, 'subtitle'));
}

export function getPageMediaType(
  page: PageInfo | null | undefined,
  sourceIndex?: number
): PageSourceInfo['type'] | PageInfo['type'] | '' {
  return getPageSource(page, sourceIndex)?.type || page?.type || '';
}

export function getPagePrimaryKey(
  page: Pick<PageInfo, 'id' | 'defaultSource' | 'sources' | 'defaultSourceIndex'> | null | undefined
): string {
  if (!page) return '';
  return String(page.id || getPageSource(page)?.id || getPageSource(page)?.path || '').trim();
}

export function getPageDisplayTitle(
  page: PageInfo | null | undefined,
  sourceIndex?: number
): string {
  const source = getPageSource(page, sourceIndex);
  return String(
    source?.metadata?.title || page?.metadata?.title || source?.title || page?.title || ''
  ).trim();
}

export function getPageDisplayMetadata(
  page: PageInfo | null | undefined,
  sourceIndex?: number
): PageInfo['metadata'] | undefined {
  const source = getPageSource(page, sourceIndex);
  return source?.metadata || page?.metadata;
}

export function isArchiveSearchItem(item: unknown): item is Archive {
  return Boolean(item) && typeof item === 'object' && 'arcid' in (item as Record<string, unknown>);
}

export function normalizeArchiveSearchItem(item: Archive): Archive {
  const normalized = normalizeArchivePayload(item);
  return {
    ...normalized,
    description: String((normalized as any).description || '').trim(),
  };
}

export function normalizeMixedSearchItems(items: unknown[]): Array<Archive | Tankoubon> {
  return items
    .filter((item) => Boolean(item) && typeof item === 'object')
    .map((item) => {
    if (isArchiveSearchItem(item)) {
      return normalizeArchiveSearchItem(item);
    }
    const tank = item as Tankoubon & { assets?: unknown; children?: unknown };
    return {
      ...tank,
      title: String((tank as any).title || '').trim(),
      description: String((tank as any).description || '').trim(),
      children: Array.isArray(tank.children)
        ? tank.children.map((value) => String(value || '').trim()).filter(Boolean)
        : [],
      assets: normalizeArchiveAssets(tank.assets),
    };
    });
}

export function normalizeSearchResponsePayload(payload: any): {
  data: Array<Archive | Tankoubon>;
  groups?: SearchCategoryGroup[];
} {
  const data = Array.isArray(payload?.data) ? normalizeMixedSearchItems(payload.data) : [];
  const groups = Array.isArray(payload?.groups)
    ? payload.groups.map((group: any) => ({
        ...group,
        category_id: String(group?.category_id || '').trim(),
        data: Array.isArray(group?.data) ? normalizeMixedSearchItems(group.data) : [],
        recordsFiltered: Number(group?.recordsFiltered || 0),
        recordsTotal: Number(group?.recordsTotal || 0),
      }))
    : undefined;
  return { data, groups };
}

export type ParsedDownloadTaskOutput = {
  success: boolean;
  id?: string;
  error?: string;
  filename?: string;
  relativePath?: string;
  pluginRelativePath?: string;
  archives?: Array<{
    relativePath: string;
    pluginRelativePath: string;
    filename: string;
  }>;
};

export function parseDownloadTaskOutput(
  rawResult: string | undefined,
  completed: boolean
): ParsedDownloadTaskOutput {
  const raw = rawResult;
  if (!raw) return { success: completed, archives: [] };
  try {
    const obj = JSON.parse(raw);
    const success = isSuccessResponse(obj?.success);

    if (obj?.archives && Array.isArray(obj.archives)) {
      return {
        success,
        archives: obj.archives.map((archive: any) => ({
          relativePath: archive.relative_path,
          pluginRelativePath: archive.plugin_relative_path,
          filename: archive.filename,
        })),
      };
    }

    return {
      success,
      id: obj?.id,
      error: obj?.error,
      filename: obj?.filename,
      relativePath: obj?.relative_path,
      pluginRelativePath: obj?.plugin_relative_path,
      archives: [],
    };
  } catch {
    return { success: completed, archives: [] };
  }
}

export function parseCallbackTaskId(rawResult: string | undefined): number | undefined {
  if (!rawResult) return undefined;
  try {
    const out = JSON.parse(rawResult);
    const rawId = out?.callback_task_id ?? out?.callbackTaskId;
    if (typeof rawId === 'number') return rawId;
    if (typeof rawId === 'string' && rawId.trim() !== '') {
      const parsed = Number(rawId);
      return Number.isFinite(parsed) ? parsed : undefined;
    }
    return undefined;
  } catch {
    return undefined;
  }
}

export function computeOverallDownloadProgress(
  index: number,
  progress: number,
  total: number
): number {
  if (total <= 0) return 0;
  return Math.round((index * 100 + progress) / total);
}

export type ParsedProgressUpdateResponse = {
  progress: number;
  completed: boolean;
};

/**
 * Normalizes the PUT /api/archives/:id/progress/:page response.
 * The server reports both the persisted 1-based page and the derived finished state.
 */
export function parseProgressUpdateResponse(payload: any): ParsedProgressUpdateResponse {
  const rawProgress = Number(payload?.progress ?? 0);
  const progress =
    Number.isFinite(rawProgress) && rawProgress > 0 ? Math.trunc(rawProgress) : 0;
  return {
    progress,
    completed: payload?.completed === true,
  };
}

export function buildMetadataCacheKey(
  id: string,
  lang?: string,
  options?: { includePages?: boolean }
): string {
  return `${id}|${lang || ''}|${options?.includePages ? 'pages' : 'meta'}`;
}

export function isCacheEntryFresh(expiresAt: number, now: number): boolean {
  return expiresAt > now;
}
