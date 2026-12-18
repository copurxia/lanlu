package lanlu.contexts.plugin.application

import std.collection.*
import std.convert.*
import std.io.{ByteBuffer, readToEnd}
import stdx.encoding.json.stream.*
import lanlu.infrastructure.kv.TaskGroupKVStore
import lanlu.shared.utils.*

/**
 * Source 档案读取服务（新架构）。
 *
 * 职责边界：
 * - Metadata 插件负责解析 source 的统一 metadata（含 page children）
 * - Download 插件负责单页资源解析
 *
 * 不再依赖 Source 插件的 source_detail / source_reader / source_page_asset action。
 *
 * 页面定位只使用 path，不再传 page 参数，不再支持 asset_ref。
 * children 中 entity_type=page 的条目带 path 字段用于页面资源定位。
 */
public class SourceDetailResult {
    public var title: String = ""
    public var description: String = ""
    public var tags: Array<String> = Array<String>()
    public var pageCount: Int64 = 0
    public var coverAssetId: Int64 = 0
    public var coverUrl: String = ""
    public var mediaType: String = "image"
    public var children: Array<SourceChildItem> = Array<SourceChildItem>()
    public var capabilities: Array<String> = Array<String>()
    public var errorMessage: String = ""
    public func hasError(): Bool { errorMessage.size > 0 }
}

public class SourceChildItem {
    public var entityType: String = ""     // "archive" | "page"
    public var sourceNamespace: String = ""
    public var remoteId: String = ""       // entity_id 如 "source:ns:id" 或 "source:ns:id#page:1"
    public var title: String = ""
    public var description: String = ""
    public var tags: Array<String> = Array<String>()
    public var path: String = ""           // 页面资源 key（仅 entity_type=page 时有值）
    public var mediaType: String = "image"
    public var sortOrder: Int64 = 0
    public var coverAssetId: Int64 = 0     // archive child 可复用合集封面 asset_id
    /// child 原始 JSON（透传用）：controller 可直接输出，无需逐字段重组，
    /// 插件在 child 上加任何嵌套字段（如 assets/page_count）都能原样到达前端。
    public var rawJson: String = ""
}

public class SourcePageItem {
    public var path: String = ""
    public var assetId: Int64 = 0
}

public class SourcePagesResult {
    public var pages: Array<SourcePageItem> = Array<SourcePageItem>()
    public var errorMessage: String = ""
    public func hasError(): Bool { errorMessage.size > 0 }
}

public class SourceArchiveReadService {

    private static let logger = getLogger("source_archive_read_service")
    /**
     * metadata 命名空间 KV 缓存 TTL（秒）。
     *
     * metadata（标题/标签/封面 asset_id/章节列表）变化频率低，缓存 10 分钟可让
     * 列表、详情、阅读器三类请求在 TTL 窗口内复用同一次 Metadata 插件执行结果，
     * 避免并发请求各自同步重跑 WASM 插件 + 远端 API 往返。
     */
    private static let metadataCacheTtlSeconds: Int64 = 600

    /**
     * 通过 Metadata 插件解析 source 详情。
     *
     * 命中 namespace 级 KV 缓存时直接复用上次解析结果，跳过同步执行 Metadata 插件；
     * 缓存未命中或失效（失败响应/损坏）时回退到插件执行，成功后写回缓存。
     *
     * @param sourceId 完整 sourceId 如 "source:ehentaisource:123/token"
     */
    public static func fetchDetail(sourceId: String): SourceDetailResult {
        let result = SourceDetailResult()

        // 1. 命中 namespace KV 缓存则直接解析，跳过同步执行 Metadata 插件
        match (loadCachedMetadata(sourceId)) {
            case Some(cachedJson) =>
                if (cachedJson.trimAscii().size > 0) {
                    try {
                        let cached = parseMetadataResponse(cachedJson)
                        if (!cached.hasError()) {
                            return cached
                        }
                    } catch (_: Exception) {
                        // 缓存损坏：回退到重新解析
                    }
                    // 缓存为失败响应或已损坏：清除并回退
                    invalidateCachedMetadata(sourceId)
                }
            case None => ()
        }

        // 2. 执行 Metadata 插件获取统一 metadata
        let metadataJson = SourcePluginExecutionService.resolveMetadata(sourceId)
        if (metadataJson.trimAscii().size == 0) {
            result.errorMessage = "Metadata plugin returned empty response for ${sourceId}"
            return result
        }

        // 3. 解析 metadata JSON → SourceDetailResult
        let parsed: SourceDetailResult
        try {
            parsed = parseMetadataResponse(metadataJson)
        } catch (e: Exception) {
            result.errorMessage = "Failed to parse metadata response: ${e.message}"
            return result
        }

        // 4. 仅缓存成功响应到 namespace KV（失败响应不缓存，避免 TTL 内持续返回错误）
        if (!parsed.hasError()) {
            saveCachedMetadata(sourceId, metadataJson)
        }
        return parsed
    }

    /**
     * 从 Metadata 插件的输出中提取页面列表。
     * 页面数据来源于 metadata.children[] 中 entity_type=page 的条目。
     *
     * @param sourceId 完整 sourceId
     */
    public static func fetchPages(sourceId: String): SourcePagesResult {
        let detail = fetchDetail(sourceId)
        if (detail.hasError()) {
            let result = SourcePagesResult()
            result.errorMessage = detail.errorMessage
            return result
        }

        let result = SourcePagesResult()
        let pages = ArrayList<SourcePageItem>()

        for (child in detail.children) {
            if (child.entityType == "page") {
                let page = SourcePageItem()
                page.path = child.path
                page.assetId = 0
                pages.add(page)
            }
        }

        result.pages = pages.toArray()
        return result
    }

    /**
     * 通过 Download 插件解析 source 单页资源。
     *
     * @param namespace source 命名空间
     * @param remoteId 远端 ID
     * @param path 页面定位 key（由 Metadata 插件的 children[].path 提供）
     * @return 结果含 asset_id (>0 成功) 和错误信息
     */
    public static func resolvePageAsset(
        namespace: String,
        remoteId: String,
        path: String
    ): PageAssetResult {
        let errorResult = PageAssetResult()

        if (namespace.trimAscii().size == 0 || remoteId.trimAscii().size == 0 || path.trimAscii().size == 0) {
            errorResult.errorMessage = "invalid parameters: namespace/remoteId/path"
            return errorResult
        }

        let sourceId = "source:${namespace}:${remoteId}"
        return SourcePluginExecutionService.resolvePageAsset(sourceId, path)
    }

    // ─── Metadata namespace KV 缓存 ───

    /**
     * 从 sourceId 中提取 pluginNamespace。
     * sourceId 形如 "source:picacgsource:xxx"，namespace 位于第二段。
     * 用 split 解析，避免 substring 索引类型差异。
     */
    private static func extractNamespaceFromSourceId(sourceId: String): String {
        let parts = sourceId.split(":")
        if (parts.size >= 2) {
            return parts[1]
        }
        return ""
    }

    /**
     * 读取缓存的 metadata JSON（命中且未过期返回 Some，否则 None）。
     * 缓存作用域为插件 namespace 级（__ns:<namespace>），跨请求、跨 controller 共享。
     */
    private static func loadCachedMetadata(sourceId: String): Option<String> {
        let namespace = extractNamespaceFromSourceId(sourceId)
        if (namespace.size == 0) {
            return None
        }
        let groupId = TaskGroupKVStore.namespaceGroupId(namespace)
        if (groupId.size == 0) {
            return None
        }
        let cacheKey = "meta:${sourceId}"
        let store = TaskGroupKVStore.getInstance()
        return store.get(groupId, cacheKey)
    }

    /**
     * 写入 metadata JSON 到 namespace 级 KV 缓存。
     * 仅成功响应调用此方法；失败响应不缓存。
     */
    private static func saveCachedMetadata(sourceId: String, metadataJson: String): Unit {
        let namespace = extractNamespaceFromSourceId(sourceId)
        if (namespace.size == 0) {
            return
        }
        let groupId = TaskGroupKVStore.namespaceGroupId(namespace)
        if (groupId.size == 0) {
            return
        }
        let cacheKey = "meta:${sourceId}"
        let store = TaskGroupKVStore.getInstance()
        let ok = store.set(groupId, cacheKey, metadataJson, metadataCacheTtlSeconds)
        if (!ok) {
            logger.warn("metadata cache write failed", ("sourceId", sourceId), ("namespace", namespace))
        }
    }

    /**
     * 使缓存的 metadata 失效（缓存损坏或失败响应时调用）。
     */
    private static func invalidateCachedMetadata(sourceId: String): Unit {
        let namespace = extractNamespaceFromSourceId(sourceId)
        if (namespace.size == 0) {
            return
        }
        let groupId = TaskGroupKVStore.namespaceGroupId(namespace)
        if (groupId.size == 0) {
            return
        }
        let cacheKey = "meta:${sourceId}"
        let store = TaskGroupKVStore.getInstance()
        let _ = store.delete(groupId, cacheKey)
    }

    // ─── Metadata JSON 解析 ───

    /**
     * 解析 Metadata 插件返回的统一 metadata JSON。
     *
     * 期望格式：
     * ```json
     * {
     *   "success": true,
     *   "data": {
     *     "title": "...",
     *     "description": "...",
     *     "tags": [],
     *     "cover_asset_id": 123,
     *     "media_type": "image",
     *     "page_count": 10,
     *     "children": [
     *       { "entity_type": "page", "entity_id": "...", "title": "...", "path": "...", "media_type": "image" }
     *     ]
     *   }
     * }
     * ```
     */
    private static func parseMetadataResponse(json: String): SourceDetailResult {
        var buf = ByteBuffer()
        unsafe { buf.write(json.rawData()) }
        let r = JsonReader(buf)

        if (r.peek() != Some(BeginObject)) {
            let result = SourceDetailResult()
            result.errorMessage = "Metadata response is not a JSON object"
            return result
        }

        var dataRaw: Option<String> = None
        var success = true
        var errorMessage = ""

        r.startObject()
        while (r.peek() != EndObject) {
            let name = r.readName()
            if (name == "success") {
                success = r.readValue<Bool>()
            } else if (name == "error") {
                errorMessage = r.readValue<String>()
            } else if (name == "data") {
                let bytes = r.readValueBytes()
                dataRaw = Some(String.fromUtf8(bytes))
            } else {
                r.skip()
            }
        }
        r.endObject()

        if (!success) {
            let result = SourceDetailResult()
            result.errorMessage = if (errorMessage.trimAscii().size > 0) {
                errorMessage
            } else {
                "Metadata plugin returned success=false"
            }
            return result
        }

        match (dataRaw) {
            case Some(dataJson) =>
                let result = SourceDetailResult()
                parseDetailDataFields(dataJson, result)
                return result
            case None =>
                let result = SourceDetailResult()
                result.errorMessage = "Metadata response missing data"
                return result
        }
    }

    private static func parseDetailDataFields(dataJson: String, result: SourceDetailResult): Unit {
        var buf = ByteBuffer()
        unsafe { buf.write(dataJson.rawData()) }
        let r = JsonReader(buf)

        if (r.peek() != Some(BeginObject)) {
            return
        }

        var childrenRaw: Option<String> = None

        r.startObject()
        while (r.peek() != EndObject) {
            let name = r.readName()
            if (name == "title") {
                result.title = r.readValue<String>()
            } else if (name == "description") {
                result.description = r.readValue<String>()
            } else if (name == "tags") {
                result.tags = parseStringArray(r)
            } else if (name == "page_count") {
                result.pageCount = parsePageCountValue(r)
            } else if (name == "cover_asset_id") {
                result.coverAssetId = readPositiveInt64(r)
            } else if (name == "cover" || name == "cover_url" || name == "thumbnail" || name == "thumbnail_url") {
                let coverValue = readOptionalString(r).trimAscii()
                if (result.coverUrl.size == 0 && coverValue.size > 0) {
                    result.coverUrl = coverValue
                }
            } else if (name == "media_type") {
                result.mediaType = r.readValue<String>()
            } else if (name == "children") {
                let bytes = r.readValueBytes()
                childrenRaw = Some(String.fromUtf8(bytes))
            } else {
                r.skip()
            }
        }
        r.endObject()

        // 解析 children
        match (childrenRaw) {
            case Some(childrenJson) =>
                result.children = parseChildrenArrayRaw(childrenJson)
                // 从 children 中统计 page 数量
                var pageCount: Int64 = 0
                var hasPageChildren = false
                for (child in result.children) {
                    if (child.entityType == "page") {
                        pageCount += 1
                        hasPageChildren = true
                    }
                }
                if (hasPageChildren && result.pageCount <= 0) {
                    result.pageCount = pageCount
                }
            case None => ()
        }
    }

    private static func parseChildrenArrayRaw(childrenJson: String): Array<SourceChildItem> {
        var buf = ByteBuffer()
        unsafe { buf.write(childrenJson.rawData()) }
        let r = JsonReader(buf)

        if (r.peek() != Some(BeginArray)) {
            return Array<SourceChildItem>()
        }

        let children = ArrayList<SourceChildItem>()
        r.startArray()
        while (r.peek() != EndArray) {
            if (r.peek() != Some(BeginObject)) {
                r.skip()
                continue
            }
            // 先捕获 child 原始 JSON（透传用），再用副本解析已知字段
            let rawBytes = r.readValueBytes()
            let rawJson = String.fromUtf8(rawBytes)
            let child = parseSingleChildFromRaw(rawJson)
            child.rawJson = rawJson
            children.add(child)
        }
        r.endArray()
        return children.toArray()
    }

    /**
     * 解析统一 metadata 的 child 条目（从原始 JSON 字符串）。
     *
     * 已知字段（entity_type/entity_id/title/path/media_type/sort_order/description/tags）
     * 仍被解析到 SourceChildItem 的强类型字段上，供 fetchPages 等内部逻辑使用；
     * 其余字段（如 assets/cover_asset_id/page_count）由 rawJson 原样透传给前端。
     */
    private static func parseSingleChildFromRaw(rawJson: String): SourceChildItem {
        let child = SourceChildItem()
        var buf = ByteBuffer()
        unsafe { buf.write(rawJson.rawData()) }
        let r = JsonReader(buf)
        if (r.peek() != Some(BeginObject)) {
            return child
        }
        r.startObject()
        while (r.peek() != EndObject) {
            let name = r.readName()
            if (name == "entity_type") {
                child.entityType = r.readValue<String>()
            } else if (name == "entity_id") {
                child.remoteId = r.readValue<String>()
            } else if (name == "title") {
                child.title = r.readValue<String>()
            } else if (name == "path") {
                child.path = r.readValue<String>()
            } else if (name == "media_type") {
                child.mediaType = r.readValue<String>()
            } else if (name == "sort_order") {
                child.sortOrder = r.readValue<Int64>()
            } else if (name == "description") {
                child.description = r.readValue<String>()
            } else if (name == "tags") {
                child.tags = parseStringArray(r)
            } else if (name == "assets") {
                // 解析嵌套 assets.cover（插件在 archive child 上复用合集封面）
                let bytes = r.readValueBytes()
                let assetsJson = String.fromUtf8(bytes)
                child.coverAssetId = extractCoverFromAssets(assetsJson)
            } else {
                r.skip()
            }
        }
        r.endObject()

        // 从 entity_id 提取 sourceNamespace
        if (child.remoteId.startsWith("source:")) {
            let parts = child.remoteId.split(":")
            if (parts.size >= 3) {
                child.sourceNamespace = parts[1]
            }
        }

        return child
    }

    // ─── 解析辅助方法 ───

    private static func readOptionalString(r: JsonReader): String {
        try {
            return r.readValue<String>()
        } catch (_: Exception) {
            try {
                r.skip()
            } catch (_: Exception) {}
            return ""
        }
    }

    private static func parsePageCountValue(r: JsonReader): Int64 {
        try {
            return r.readValue<Int64>()
        } catch (_: Exception) {
            try {
                let pf = r.readValue<Float64>()
                let intVal = Int64(pf)
                return if (intVal > 0) { intVal } else { 0 }
            } catch (_: Exception) {
                r.skip()
                return 0
            }
        }
    }

    private static func parseStringArray(r: JsonReader): Array<String> {
        if (r.peek() != Some(BeginArray)) {
            r.skip()
            return Array<String>()
        }
        let items = ArrayList<String>()
        r.startArray()
        while (r.peek() != EndArray) {
            match (r.peek()) {
                case Some(_) =>
                    let val = r.readValue<String>().trimAscii()
                    if (val.size > 0) {
                        items.add(val)
                    }
                case None => break
            }
        }
        r.endArray()
        return items.toArray()
    }

    private static func readPositiveInt64(r: JsonReader): Int64 {
        try {
            let v = r.readValue<Int64>()
            return if (v > 0) { v } else { 0 }
        } catch (_: Exception) {
            try {
                let s = r.readValue<String>().trimAscii()
                if (s.size == 0) { return 0 }
                let parsed = Int64.parse(s)
                return if (parsed > 0) { parsed } else { 0 }
            } catch (_: Exception) {
                r.skip()
                return 0
            }
        }
    }

    /// 从 assets JSON 对象中提取 cover 字段值（asset_id）。
    /// 插件在 archive child 上输出 "assets": {"cover": 123}，这里解析出 123。
    private static func extractCoverFromAssets(assetsJson: String): Int64 {
        let trimmed = assetsJson.trimAscii()
        if (trimmed.size == 0) { return 0 }
        try {
            var buf = ByteBuffer()
            unsafe { buf.write(trimmed.rawData()) }
            let r = JsonReader(buf)
            if (r.peek() != Some(BeginObject)) { return 0 }
            r.startObject()
            while (r.peek() != EndObject) {
                let name = r.readName()
                if (name == "cover") {
                    return readPositiveInt64(r)
                } else {
                    r.skip()
                }
            }
            r.endObject()
        } catch (_: Exception) {}
        return 0
    }
}
