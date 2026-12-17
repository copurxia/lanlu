package lanlu.infrastructure.kv

import std.sync.*
import std.convert.*
import std.time.*
import std.collection.*
import lanlu.shared.utils.*

public class PersistentCacheService {
    private static let logger = getLogger("persistent_cache_service")
    private static let namespaceVersionKey = "__version__"
    private static let namespaceLockCount: Int64 = 64
    private static let namespaceLocks: Array<Mutex> = Array<Mutex>(namespaceLockCount, {
        i => if (i >= 0) {
            Mutex()
        } else {
            Mutex()
        }
    })
    private static let sweepLockCount: Int64 = 64
    private static let sweepLocks: Array<Mutex> = Array<Mutex>(sweepLockCount, {
        i => if (i >= 0) {
            Mutex()
        } else {
            Mutex()
        }
    })
    private static let lastSweepSeconds: Array<Int64> = Array<Int64>(sweepLockCount, { i => if (i >= 0) { 0i64 } else { 0i64 } })

    public static func get(namespace: String, key: String): Option<String> {
        let normalizedNamespace = normalizeNamespace(namespace)
        let normalizedKey = normalizeKey(key)
        if (normalizedNamespace.size == 0 || normalizedKey.size == 0) {
            return None
        }

        let storeOpt = LocalKVService.getStore()
        match (storeOpt) {
            case Some(store) => match (store.get(normalizedNamespace, normalizedKey)) {
                case Some(payload) => match (KvTtlRecordCodec.decode(payload)) {
                    case Some(record) =>
                        if (isExpired(record)) {
                            let _ = store.delete(normalizedNamespace, normalizedKey)
                            return None
                        }
                        return Some(record.value)
                    case None =>
                        let _ = store.delete(normalizedNamespace, normalizedKey)
                        logger.warn("persistent cache record decode failed; evicted key",
                            ("namespace", normalizedNamespace), ("key", normalizedKey))
                        return None
                }
                case None => return None
            }
            case None => return None
        }
    }

    public static func set(namespace: String, key: String, value: String, ttlSeconds: Int64): Bool {
        let normalizedNamespace = normalizeNamespace(namespace)
        let normalizedKey = normalizeKey(key)
        if (normalizedNamespace.size == 0 || normalizedKey.size == 0) {
            return false
        }
        let storeOpt = LocalKVService.getStore()
        match (storeOpt) {
            case Some(store) => return store.put(normalizedNamespace, normalizedKey,
                KvTtlRecords.encode(value, ttlSeconds))
            case None => return false
        }
    }

    /**
     * 字节通道读取（带 TTL）。
     *
     * 与 get 的区别：value 全程保持字节，不做 UTF-8 校验/转换，也不经过 JSON 包装的
     * 转义与反转义。实测 1.16MB 列表响应体下，字符串通道读一次要分配 7.9MB / 16ms，
     * 字节通道只需一次整份拷贝。
     *
     * 兼容：读到历史 JSON 记录（非二进制头）时回退到字符串解码，读完即按 TTL 判定。
     */
    public static func getBytes(namespace: String, key: String): Option<Array<UInt8>> {
        let normalizedNamespace = normalizeNamespace(namespace)
        let normalizedKey = normalizeKey(key)
        if (normalizedNamespace.size == 0 || normalizedKey.size == 0) {
            return None
        }

        let storeOpt = LocalKVService.getStore()
        match (storeOpt) {
            case Some(store) => match (store.getBytes(normalizedNamespace, normalizedKey)) {
                case Some(payload) =>
                    if (KvTtlBytesCodec.isBinary(payload)) {
                        match (KvTtlBytesCodec.decode(payload)) {
                            case Some(record) =>
                                if (KvTtlBytesCodec.isExpired(record)) {
                                    let _ = store.delete(normalizedNamespace, normalizedKey)
                                    return None
                                }
                                return Some(record.value)
                            case None =>
                                let _ = store.delete(normalizedNamespace, normalizedKey)
                                logger.warn("persistent cache bytes record decode failed; evicted key",
                                    ("namespace", normalizedNamespace), ("key", normalizedKey))
                                return None
                        }
                    }

                    // 历史 JSON 记录：转字符串解码一次（仅兼容路径）。
                    try {
                        let text = String.fromUtf8(payload)
                        match (KvTtlRecordCodec.decode(text)) {
                            case Some(record) =>
                                if (isExpired(record)) {
                                    let _ = store.delete(normalizedNamespace, normalizedKey)
                                    return None
                                }
                                return Some(record.value.toArray())
                            case None =>
                                let _ = store.delete(normalizedNamespace, normalizedKey)
                                logger.warn("persistent cache legacy record decode failed; evicted key",
                                    ("namespace", normalizedNamespace), ("key", normalizedKey))
                                return None
                        }
                    } catch (_: Exception) {
                        let _ = store.delete(normalizedNamespace, normalizedKey)
                        return None
                    }
                case None => return None
            }
            case None => return None
        }
    }

    /** 字节通道写入（二进制 TTL 头，无 JSON 转义）。 */
    public static func setBytes(namespace: String, key: String, value: Array<UInt8>, ttlSeconds: Int64): Bool {
        let normalizedNamespace = normalizeNamespace(namespace)
        let normalizedKey = normalizeKey(key)
        if (normalizedNamespace.size == 0 || normalizedKey.size == 0) {
            return false
        }

        let storeOpt = LocalKVService.getStore()
        match (storeOpt) {
            case Some(store) => return store.putBytes(normalizedNamespace, normalizedKey,
                KvTtlBytesCodec.encodeNow(value, ttlSeconds))
            case None => return false
        }
    }

    public static func delete(namespace: String, key: String): Bool {
        let normalizedNamespace = normalizeNamespace(namespace)
        let normalizedKey = normalizeKey(key)
        if (normalizedNamespace.size == 0 || normalizedKey.size == 0) {
            return false
        }

        let storeOpt = LocalKVService.getStore()
        match (storeOpt) {
            case Some(store) => return store.delete(normalizedNamespace, normalizedKey)
            case None => return false
        }
    }

    public static func deleteByPrefix(namespace: String, prefix: String): Bool {
        let normalizedNamespace = normalizeNamespace(namespace)
        let normalizedPrefix = normalizeKeyPrefix(prefix)
        if (normalizedNamespace.size == 0) {
            return false
        }

        let storeOpt = LocalKVService.getStore()
        match (storeOpt) {
            case Some(store) => match (nextPrefixUpperBound(normalizedPrefix)) {
                case Some(endKey) => return store.deleteRange(normalizedNamespace, normalizedPrefix, endKey)
                case None =>
                    let entries = store.scan(normalizedNamespace, normalizedPrefix)
                    if (entries.size == 0) {
                        return true
                    }

                    let keys = Array<String>(entries.size, {i => entries[i][0]})
                    return store.deleteMany(normalizedNamespace, keys)
            }
            case None => return false
        }
    }

    public static func getNamespaceVersion(namespace: String): Int64 {
        let normalizedNamespace = normalizeNamespace(namespace)
        if (normalizedNamespace.size == 0) {
            return 1
        }

        return readNamespaceVersion(normalizedNamespace)
    }

    public static func bumpNamespaceVersion(namespace: String): Int64 {
        let normalizedNamespace = normalizeNamespace(namespace)
        if (normalizedNamespace.size == 0) {
            return 1
        }

        let namespaceMutex = getNamespaceMutex(normalizedNamespace)
        namespaceMutex.lock()
        try {
            let current = readNamespaceVersion(normalizedNamespace)
            let next = current + 1
            if (!set(normalizedNamespace, namespaceVersionKey, next.toString(), 0)) {
                return current
            }
            return next
        } finally {
            namespaceMutex.unlock()
        }
    }

    private static func readNamespaceVersion(namespace: String): Int64 {
        match (get(namespace, namespaceVersionKey)) {
            case Some(value) => try {
                let parsed = Int64.parse(value)
                return if (parsed > 0) {
                    parsed
                } else {
                    1
                }
            } catch (_: Exception) {
                return 1
            }
            case None => return 1
        }
    }

    private static func normalizeNamespace(namespace: String): String {
        return namespace.trimAscii()
    }

    private static func normalizeKey(key: String): String {
        return key.trimAscii()
    }

    private static func normalizeKeyPrefix(prefix: String): String {
        return prefix.trimAscii()
    }

    private static func getNamespaceMutex(namespace: String): Mutex {
        let hash = namespace.hashCode()
        let positiveHash = if (hash < 0) {
            -hash
        } else {
            hash
        }
        return namespaceLocks[positiveHash % namespaceLocks.size]
    }

    private static func nextPrefixUpperBound(prefix: String): Option<String> {
        let bytes = prefix.toArray()
        if (bytes.size == 0) {
            return None
        }

        var pos = bytes.size - 1
        while (pos >= 0) {
            if (bytes[pos] < 255u8) {
                let upperBoundPos = pos
                let out = Array<UInt8>(Int64(upperBoundPos + 1), {
                    i => if (i == upperBoundPos) {
                        bytes[i] + 1u8
                    } else {
                        bytes[i]
                    }
                })
                // 末字节 +1 可能破坏 UTF-8（0xBF → 0xC0 非合法 continuation byte），
                // fromUtf8 抛异常时返回 None，调用方退回「scan + deleteMany」分支。
                try {
                    return Some(String.fromUtf8(out))
                } catch (_: Exception) {
                    return None
                }
            }
            pos -= 1
        }
        return None
    }

    private static func isExpired(record: KvTtlRecord): Bool {
        return KvTtlRecords.isExpired(record)
    }

    /**
     * 清理指定命名空间里已过期的字符串 TTL 记录。
     *
     * 背景：TTL 仅在 get 命中时惰性删除；版本键（如 search_result_cache 的
     * v{version}:...）推进或随机查询参数会产生不再被访问的键，若不清扫会永久
     * 留在 RocksDB 中，造成磁盘/内存慢增长。二进制记录（CJT1 头）解码失败会
     * 被跳过，不会被误删。返回实际清理条数。
     */
    public static func sweepExpired(namespace: String): Int64 {
        let normalizedNamespace = normalizeNamespace(namespace)
        if (normalizedNamespace.size == 0) {
            return 0
        }
        let storeOpt = LocalKVService.getStore()
        match (storeOpt) {
            case Some(store) =>
                let entries = try {
                    store.scan(normalizedNamespace, "")
                } catch (_: Exception) {
                    return 0
                }
                if (entries.size == 0) {
                    return 0
                }
                let expiredKeys = ArrayList<String>()
                for ((key, payload) in entries) {
                    match (KvTtlRecordCodec.decode(payload)) {
                        case Some(record) =>
                            if (isExpired(record)) {
                                expiredKeys.add(key)
                            }
                        case None => ()
                    }
                }
                if (expiredKeys.size == 0) {
                    return 0
                }
                let keys = Array<String>(expiredKeys.size, { i => expiredKeys[i] })
                let _ = try {
                    store.deleteMany(normalizedNamespace, keys)
                } catch (_: Exception) {
                    false
                }
                return keys.size
            case None => return 0
        }
    }

    /** 按命名空间节流的过期清理：距上次清理不足 minIntervalSeconds 时直接跳过。 */
    public static func sweepExpiredThrottled(namespace: String, minIntervalSeconds: Int64): Int64 {
        let normalizedNamespace = normalizeNamespace(namespace)
        if (normalizedNamespace.size == 0) {
            return 0
        }
        let hash = normalizedNamespace.hashCode()
        let positiveHash = if (hash < 0) { -hash } else { hash }
        let slot = positiveHash % sweepLockCount
        let lock = sweepLocks[slot]
        var due = false
        synchronized(lock) {
            let now = DateTime.now().toUnixTimeStamp().toSeconds()
            let last = lastSweepSeconds[slot]
            if (last <= 0i64 || now - last >= minIntervalSeconds) {
                lastSweepSeconds[slot] = now
                due = true
            }
        }
        if (!due) {
            return 0
        }
        return sweepExpired(normalizedNamespace)
    }
}
