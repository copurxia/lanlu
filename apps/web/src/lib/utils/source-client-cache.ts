/**
 * 在线源客户端缓存：内存 + sessionStorage 双层，避免重复触发慢速远端/WASM 请求。
 * 所有写入均做异常兜底（配额不足/隐私模式/SSR），失败时静默退化到内存缓存。
 */

type CacheEnvelope<T> = {
  expiresAt: number;
  value: T;
};

const memoryCache = new Map<string, CacheEnvelope<unknown>>();

function getSessionStorage(): Storage | null {
  if (typeof window === 'undefined') return null;
  try {
    return window.sessionStorage;
  } catch {
    return null;
  }
}

function cloneValue<T>(value: T): T {
  if (value === null || typeof value !== 'object') return value;
  try {
    return JSON.parse(JSON.stringify(value)) as T;
  } catch {
    return value;
  }
}

export function readClientCache<T>(key: string): T | undefined {
  const now = Date.now();
  const mem = memoryCache.get(key);
  if (mem) {
    if (mem.expiresAt > now) {
      return cloneValue(mem.value as T);
    }
    memoryCache.delete(key);
  }

  const storage = getSessionStorage();
  if (!storage) return undefined;
  try {
    const raw = storage.getItem(key);
    if (!raw) return undefined;
    const envelope = JSON.parse(raw) as CacheEnvelope<T>;
    if (!envelope || typeof envelope.expiresAt !== 'number' || envelope.expiresAt <= now) {
      storage.removeItem(key);
      return undefined;
    }
    memoryCache.set(key, envelope);
    return cloneValue(envelope.value);
  } catch {
    try {
      storage.removeItem(key);
    } catch {
      // ignore
    }
    return undefined;
  }
}

export function writeClientCache<T>(key: string, value: T, ttlMs: number): void {
  if (!Number.isFinite(ttlMs) || ttlMs <= 0) return;
  const envelope: CacheEnvelope<T> = {
    expiresAt: Date.now() + ttlMs,
    value: cloneValue(value),
  };
  memoryCache.set(key, envelope);
  const storage = getSessionStorage();
  if (!storage) return;
  try {
    storage.setItem(key, JSON.stringify(envelope));
  } catch {
    // 配额不足时保留内存缓存即可
  }
}

export function removeClientCache(key: string): void {
  memoryCache.delete(key);
  const storage = getSessionStorage();
  if (!storage) return;
  try {
    storage.removeItem(key);
  } catch {
    // ignore
  }
}

export function clearClientCachePrefix(prefix: string): void {
  for (const key of Array.from(memoryCache.keys())) {
    if (key.startsWith(prefix)) memoryCache.delete(key);
  }
  const storage = getSessionStorage();
  if (!storage) return;
  try {
    const keys: string[] = [];
    for (let i = 0; i < storage.length; i += 1) {
      const key = storage.key(i);
      if (key && key.startsWith(prefix)) keys.push(key);
    }
    for (const key of keys) storage.removeItem(key);
  } catch {
    // ignore
  }
}

export function clearAllClientCache(): void {
  memoryCache.clear();
}

function normalizeForStableKey(value: unknown): unknown {
  if (Array.isArray(value)) {
    return value.map((item) => normalizeForStableKey(item));
  }
  if (value && typeof value === 'object') {
    const record = value as Record<string, unknown>;
    const sorted: Record<string, unknown> = {};
    for (const key of Object.keys(record).sort()) {
      const item = record[key];
      if (item === undefined) continue;
      sorted[key] = normalizeForStableKey(item);
    }
    return sorted;
  }
  return value;
}

/** 生成稳定（对象键排序）的缓存 key 片段。 */
export function buildStableCacheKey(value: unknown): string {
  try {
    return JSON.stringify(normalizeForStableKey(value));
  } catch {
    return String(value);
  }
}
