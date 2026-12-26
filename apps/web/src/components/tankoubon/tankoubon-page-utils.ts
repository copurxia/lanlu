import type { Archive } from '@/types/archive';
import type { RpcSelectRequest } from '@/types/metadata-plugin';
import type { TankoubonMemberMetadataPatch, TankoubonMetadata } from '@/types/tankoubon';
import type { BatchEditPayload } from '@/components/archive/BatchEditDialog';
import { getArchiveAssetId, getCoverAssetId } from '@/lib/utils/archive-assets';
import { buildMetadataAssetInputs } from '@/lib/utils/metadata';

export type ArchiveViewMode = 'grid' | 'list';

export const ARCHIVE_VIEW_MODE_STORAGE_KEY = 'tankoubon_archive_view_mode';
export const MOBILE_BREAKPOINT_MEDIA_QUERY = '(max-width: 639px)';

export function resolveInitialArchiveViewMode(
  saved: string | null,
  isMobile: boolean
): ArchiveViewMode {
  if (saved === 'grid' || saved === 'list') return saved;
  return isMobile ? 'list' : 'grid';
}

export function parseRpcSelectRequest(message: string): RpcSelectRequest | null {
  const prefix = '[RPC_SELECT]';
  if (!message?.startsWith(prefix)) return null;
  try {
    const parsed = JSON.parse(message.slice(prefix.length)) as RpcSelectRequest;
    if (!parsed?.request_id || !Array.isArray(parsed?.options) || parsed.options.length === 0) {
      return null;
    }
    return parsed;
  } catch {
    return null;
  }
}

export function normalizeTankoubonMetadata(
  data: TankoubonMetadata,
  id: string
): TankoubonMetadata {
  const normalizedName = data.title || '';
  const normalizedSummary = data.description || '';
  const normalizedTags = Array.isArray(data.tags)
    ? data.tags.map((tag) => String(tag || '').trim()).filter(Boolean)
    : [];
  const memberMetadata = Array.isArray(data.children) ? data.children : [];
  return {
    ...data,
    tankoubon_id: data.tankoubon_id || id,
    title: normalizedName,
    description: normalizedSummary,
    tags: normalizedTags,
    children: memberMetadata,
    archive_count:
      typeof data.archive_count === 'number' ? data.archive_count : memberMetadata.length,
  };
}

export function deriveTankoubonEditFormState(
  data: TankoubonMetadata,
  canonicalizeTag: (tag: string) => string
) {
  const tags = Array.isArray(data.tags) ? data.tags : [];
  return {
    name: data.title || '',
    summary: data.description || '',
    tags: tags.map((tag) => canonicalizeTag(tag)),
    assetCoverId: String(getCoverAssetId(data) || ''),
    assetBackdropId: String(getArchiveAssetId(data, 'backdrop') || ''),
    assetClearlogoId: String(getArchiveAssetId(data, 'clearlogo') || ''),
  };
}

export function filterTankoubonArchives(archives: Archive[], filter: string): Archive[] {
  const q = filter.trim().toLowerCase();
  if (!q) return archives;
  return archives.filter((archive) => {
    const title = String(archive.title || '').toLowerCase();
    const tags = String(archive.tags || '').toLowerCase();
    return title.includes(q) || tags.includes(q);
  });
}

export function extractTankoubonMemberIds(
  children: TankoubonMemberMetadataPatch[] | undefined
): string[] {
  return (children || [])
    .map((item) => String(item.entity_id || '').trim())
    .filter(Boolean);
}

export function filterAvailableArchiveItems(
  items: unknown[],
  existingMemberIds: Iterable<string>
): Archive[] {
  const existing = new Set(existingMemberIds);
  return items
    .filter((item): item is Archive => item !== null && typeof item === 'object' && 'arcid' in item)
    .filter((item) => !existing.has(item.arcid));
}

export function buildTagReverseMap(
  translationMap: Record<string, string> | null | undefined
): Record<string, string> {
  const rev: Record<string, string> = {};
  for (const [canonical, translated] of Object.entries(translationMap || {})) {
    const text = (translated || '').trim();
    if (!text) continue;
    const idx = canonical.indexOf(':');
    if (idx > 0) {
      const ns = canonical.slice(0, idx);
      rev[`${ns}:${text}`] = canonical;
    } else {
      rev[text] = canonical;
    }
  }
  return rev;
}

export function resolveCanonicalTag(tag: string, reverseMap: Record<string, string>): string {
  const key = String(tag || '').trim();
  return reverseMap[key] || key;
}

export function displayTagText(tag: string): string {
  const key = String(tag || '').trim();
  if (!key) return '';
  const idx = key.indexOf(':');
  return idx > 0 ? key.slice(idx + 1) : key;
}

export function buildTagClickQuery(tag: string, reverseMap: Record<string, string>): string {
  const canonical = resolveCanonicalTag(tag, reverseMap);
  if (!canonical) return '';
  const q = canonical.includes(':') ? canonical : displayTagText(canonical);
  const trimmed = q.trim();
  if (!trimmed) return '';
  return trimmed.endsWith('$') ? trimmed : `${trimmed}$`;
}

export function mergeTags(source: string[], add: string[], remove: string[]): string[] {
  const current = source.map((tag) => String(tag || '').trim()).filter(Boolean);
  const removeSet = new Set(remove.map((tag) => String(tag || '').trim()).filter(Boolean));
  const next = current.filter((tag) => !removeSet.has(tag));
  for (const tag of add.map((item) => String(item || '').trim()).filter(Boolean)) {
    if (!next.includes(tag)) next.push(tag);
  }
  return next;
}

export function applyBatchSummary(
  current: string,
  mode: BatchEditPayload['summaryMode'],
  value: string
): string {
  const rawCurrent = String(current || '');
  const rawValue = String(value || '');
  if (mode === 'clear') return '';
  if (mode === 'replace') return rawValue.trim();
  return rawCurrent.trim() ? `${rawCurrent}\n${rawValue}`.trim() : rawValue.trim();
}

export function computeProgressPercent(progress: number, pages: number): number {
  return pages > 0 && progress > 0
    ? Math.max(0, Math.min(100, Math.round((progress / pages) * 100)))
    : 0;
}

export function parseMetadataAssetId(raw: string): number | undefined {
  const value = Number(String(raw || '').trim());
  if (!Number.isFinite(value)) return undefined;
  const id = Math.trunc(value);
  return id > 0 ? id : undefined;
}

export function parseMetadataAssetIdString(raw: string): number | undefined {
  const trimmed = String(raw || '').trim();
  return /^\d+$/.test(trimmed) ? Number.parseInt(trimmed, 10) : undefined;
}

export function normalizeMemberTags(tags: TankoubonMemberMetadataPatch['tags'] | string): string[] {
  if (Array.isArray(tags)) return tags.map((tag) => String(tag || '').trim()).filter(Boolean);
  return String(tags || '')
    .split(',')
    .map((tag) => tag.trim())
    .filter(Boolean);
}

export function buildTankoubonMemberPayload(
  item: TankoubonMemberMetadataPatch,
  options?: { includeChildren?: boolean }
) {
  const assets = buildMetadataAssetInputs({
    cover: item.cover || undefined,
    backdrop: item.backdrop || undefined,
    clearlogo: item.clearlogo || undefined,
  });
  return {
    ...(item.title !== undefined ? { title: item.title } : {}),
    type: 0,
    ...(item.description !== undefined ? { description: item.description } : {}),
    ...(item.tags !== undefined ? { tags: normalizeMemberTags(item.tags) } : {}),
    ...(assets ? { assets } : {}),
    ...(options?.includeChildren ? { children: [] } : {}),
    entity_id: item.entity_id,
    entity_type: item.entity_type || 'archive',
    volume_no: item.volume_no,
    order_index: item.order_index,
    locator: item.locator,
    updated_at: item.updated_at,
    pages: item.pages,
  };
}
