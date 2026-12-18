import type { ArchiveMetadata } from '@/types/archive';
import type { SourceItem } from '@/lib/services/source-plugin-service';

/**
 * 在线源快照缓存（sessionStorage）：
 * - 浏览列表结果写入条目快照，进入详情/阅读器时可立即渲染标题、标签、页数与封面；
 * - 详情元数据写入轻量快照（去掉 children/pages），再次进入时先展示快照再后台刷新；
 * - 尽量在客户端复用，减少服务端 metadata / 插件执行压力。
 */

type SnapshotItemEntry = {
  item: SourceItem;
  savedAt: number;
};

type SnapshotMetadataEntry = {
  metadata: ArchiveMetadata;
  savedAt: number;
};

type SnapshotStore = {
  items: Record<string, SnapshotItemEntry>;
  metadata: Record<string, SnapshotMetadataEntry>;
};

const STORAGE_KEY = 'lanlu:source-snapshots:v1';
const MAX_ITEMS = 120;
const MAX_METADATA = 80;

let cachedStore: SnapshotStore | null = null;

function clone<T>(value: T): T {
  try {
    return JSON.parse(JSON.stringify(value)) as T;
  } catch {
    return value;
  }
}

function loadStore(): SnapshotStore {
  if (cachedStore) return cachedStore;
  try {
    if (typeof window !== 'undefined') {
      const raw = window.sessionStorage.getItem(STORAGE_KEY);
      if (raw) {
        const parsed = JSON.parse(raw) as Partial<SnapshotStore>;
        cachedStore = {
          items: parsed.items && typeof parsed.items === 'object' ? parsed.items : {},
          metadata: parsed.metadata && typeof parsed.metadata === 'object' ? parsed.metadata : {},
        };
        return cachedStore;
      }
    }
  } catch {
    // ignore storage errors
  }
  cachedStore = { items: {}, metadata: {} };
  return cachedStore;
}

function persistStore(): void {
  if (!cachedStore || typeof window === 'undefined') return;
  try {
    window.sessionStorage.setItem(STORAGE_KEY, JSON.stringify(cachedStore));
  } catch {
    // ignore quota/private mode errors
  }
}

function pruneEntries<T>(entries: Record<string, T>, max: number): void {
  const keys = Object.keys(entries);
  if (keys.length <= max) return;
  const sorted = keys
    .map((key) => ({
      key,
      savedAt: Number((entries[key] as { savedAt?: number }).savedAt || 0),
    }))
    .sort((a, b) => a.savedAt - b.savedAt);
  const removeCount = sorted.length - max;
  for (let i = 0; i < removeCount; i += 1) {
    delete entries[sorted[i].key];
  }
}

export function sourceIdFromSourceItem(item: Pick<SourceItem, 'source_namespace' | 'remote_id'>): string {
  return `source:${item.source_namespace}:${item.remote_id}`;
}

export function saveSourceSnapshots(items: SourceItem[]): void {
  if (!Array.isArray(items) || items.length === 0) return;
  const store = loadStore();
  const now = Date.now();
  for (const item of items) {
    if (!item || !item.source_namespace || !item.remote_id) continue;
    const id = sourceIdFromSourceItem(item);
    store.items[id] = { item: clone(item), savedAt: now };
  }
  pruneEntries(store.items, MAX_ITEMS);
  persistStore();
}

export function saveSourceSnapshot(item: SourceItem): void {
  saveSourceSnapshots([item]);
}

export function getSourceSnapshot(sourceId: string): SourceItem | undefined {
  if (!sourceId) return undefined;
  const entry = loadStore().items[sourceId];
  return entry ? clone(entry.item) : undefined;
}

export function buildMetadataFromSourceItem(item: SourceItem): ArchiveMetadata {
  const sourceId = sourceIdFromSourceItem(item);
  return {
    arcid: sourceId,
    title: item.title || item.remote_id,
    description: item.description || item.subtitle || '',
    tags: Array.isArray(item.tags) ? [...item.tags] : [],
    assets: {},
    cover_url: item.cover || undefined,
    pagecount: item.page_count ?? 0,
    progress: 0,
    completed: false,
    isnew: true,
    isfavorite: false,
    archivetype: 'image',
    lastreadtime: 0,
    size: 0,
    filename: '',
    relative_path: '',
    thumbnail_hash: '',
    release_at: '',
    updated_at: '',
    created_at: '',
    children: [],
  };
}

export function saveSourceMetadataSnapshot(metadata: ArchiveMetadata | null | undefined): void {
  if (!metadata || !metadata.arcid || !metadata.arcid.startsWith('source:')) return;
  const store = loadStore();
  const lite: ArchiveMetadata = {
    ...clone(metadata),
    children: [],
    pages: [],
  };
  store.metadata[metadata.arcid] = { metadata: lite, savedAt: Date.now() };
  pruneEntries(store.metadata, MAX_METADATA);
  persistStore();
}

export function getSourceMetadataSnapshot(sourceId: string): ArchiveMetadata | undefined {
  if (!sourceId) return undefined;
  const entry = loadStore().metadata[sourceId];
  return entry ? clone(entry.metadata) : undefined;
}

export function mergeMetadataWithSourceSnapshot(
  sourceId: string,
  metadata: ArchiveMetadata
): ArchiveMetadata {
  const metadataSnapshot = getSourceMetadataSnapshot(sourceId);
  const itemSnapshot = getSourceSnapshot(sourceId);
  const fallback = metadataSnapshot ?? (itemSnapshot ? buildMetadataFromSourceItem(itemSnapshot) : null);
  if (!fallback) return metadata;

  const tags = Array.isArray(metadata.tags) && metadata.tags.length > 0
    ? metadata.tags
    : (fallback.tags ?? []);
  const pagecount = typeof metadata.pagecount === 'number' && metadata.pagecount > 0
    ? metadata.pagecount
    : (fallback.pagecount ?? 0);

  return {
    ...metadata,
    title: metadata.title || fallback.title,
    description: metadata.description || fallback.description,
    tags,
    pagecount,
    cover_url: metadata.cover_url || fallback.cover_url,
  };
}

export function clearSourceSnapshotCache(): void {
  cachedStore = { items: {}, metadata: {} };
  if (typeof window === 'undefined') return;
  try {
    window.sessionStorage.removeItem(STORAGE_KEY);
  } catch {
    // ignore
  }
}
