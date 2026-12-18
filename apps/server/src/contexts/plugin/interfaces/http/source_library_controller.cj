package lanlu.contexts.plugin.interfaces.http

import ignite.*
import stdx.net.http.HttpStatusCode
import std.collection.*
import std.convert.*
import std.io.{ByteBuffer, readToEnd}
import stdx.encoding.json.stream.*
import lanlu.shared.views.*
import lanlu.shared.utils.*
import lanlu.infrastructure.middleware.*
import lanlu.contexts.category.infrastructure.persistence.CategoryDao
import lanlu.contexts.plugin.infrastructure.persistence.*

class SourceLibraryUpsertReq <: JsonDeserializable<SourceLibraryUpsertReq> {
    var sourceNamespace: String = ""
    var remoteId: String = ""
    var kind: String = "archive"
    var categoryId: String = ""
    var title: String = ""
    var description: String = ""
    var tags: Array<String> = Array<String>()
    var cover: String = ""
    var pageCount: String = "0"

    private static func readScalarText(r: JsonReader): String {
        let raw = String.fromUtf8(r.readValueBytes()).trimAscii()
        if (raw.size >= 2 && raw.startsWith("\"") && raw.endsWith("\"")) {
            let inner = raw[1..raw.size - 1]
            return inner.replace("\\\"", "\"").replace("\\\\", "\\").trimAscii()
        }
        return raw
    }

    public static func fromJson(r: JsonReader): SourceLibraryUpsertReq {
        let res = SourceLibraryUpsertReq()
        while (let Some(tok) <- r.peek()) {
            match (tok) {
                case BeginObject =>
                    r.startObject()
                    while (r.peek() != EndObject) {
                        let n = r.readName()
                        match (n) {
                            case "source_namespace" => res.sourceNamespace = readScalarText(r)
                            case "remote_id" => res.remoteId = readScalarText(r)
                            case "kind" => res.kind = readScalarText(r).toAsciiLower()
                            case "category_id" => res.categoryId = readScalarText(r)
                            case "title" => res.title = readScalarText(r)
                            case "description" => res.description = readScalarText(r)
                            case "cover" => res.cover = readScalarText(r)
                            case "page_count" => res.pageCount = readScalarText(r)
                            case "tags" =>
                                if (r.peek() == Some(BeginArray)) {
                                    let items = ArrayList<String>()
                                    r.startArray()
                                    while (r.peek() != EndArray) {
                                        let v = readScalarText(r)
                                        if (v.size > 0) { items.add(v) }
                                    }
                                    r.endArray()
                                    res.tags = items.toArray()
                                } else {
                                    let raw = readScalarText(r)
                                    let items = ArrayList<String>()
                                    for (part in raw.split(",")) {
                                        let v = part.trimAscii()
                                        if (v.size > 0) { items.add(v) }
                                    }
                                    res.tags = items.toArray()
                                }
                            case _ => r.skip()
                        }
                    }
                    r.endObject()
                    break
                case _ => throw Exception("invalid json")
            }
        }
        return res
    }
}

public class SourceLibraryController {
    private static func resolveCategoryId(raw: String): Int64 {
        let trimmed = raw.trimAscii()
        if (trimmed.size == 0) { return 0 }
        try {
            let id = Int64.parse(trimmed)
            if (id > 0) { return id }
        } catch (_: Exception) {}
        return CategoryDao.getInternalId(trimmed)
    }

    private static func tagsToJson(tags: Array<String>): String {
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startArray()
        for (tag in tags) {
            let trimmed = tag.trimAscii()
            if (trimmed.size > 0) { w.writeValue(trimmed) }
        }
        w.endArray()
        w.flush()
        return String.fromUtf8(readToEnd(out))
    }

    private static func normalizedTagsJson(raw: String): String {
        let trimmed = raw.trimAscii()
        if (trimmed.size >= 2 && trimmed.startsWith("[") && trimmed.endsWith("]")) {
            return trimmed
        }
        return "[]"
    }

    private static func writeItemJson(w: JsonWriter, item: SourceLibraryItem, includeState: Bool): Unit {
        w.startObject()
        w.writeName("id").writeValue(item.id)
        w.writeName("source_id").writeValue(item.sourceId)
        w.writeName("source_namespace").writeValue(item.sourceNamespace)
        w.writeName("remote_id").writeValue(item.remoteId)
        w.writeName("kind").writeValue(item.kind)
        w.writeName("category_id").writeValue(item.categoryId)
        w.writeName("title").writeValue(item.title)
        w.writeName("description").writeValue(item.description)
        w.writeName("tags").jsonValue(normalizedTagsJson(item.tagsJson))
        w.writeName("cover").writeValue(item.cover)
        w.writeName("page_count").writeValue(item.pageCount)
        if (includeState) {
            w.writeName("progress").writeValue(item.progress)
            w.writeName("isnew").writeValue(item.isNew)
            w.writeName("isfavorite").writeValue(item.isFavorite)
        }
        w.writeName("created_at").writeValue(item.createdAt)
        w.writeName("updated_at").writeValue(item.updatedAt)
        w.endObject()
    }

    private static func writeItemsResponse(ctx: Ctx, items: Array<SourceLibraryItem>): Unit {
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("data")
        w.startArray()
        for (item in items) {
            writeItemJson(w, item, true)
        }
        w.endArray()
        w.endObject()
        w.flush()
        ResponseView.json(ctx, String.fromUtf8(readToEnd(out)))
    }

    private static func writeSingleItemResponse(ctx: Ctx, item: SourceLibraryItem): Unit {
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("data")
        writeItemJson(w, item, true)
        w.endObject()
        w.flush()
        ResponseView.json(ctx, String.fromUtf8(readToEnd(out)))
    }

    private static func listForUser(ctx: Ctx, userId: Int64): Unit {
        let sourceId = (ctx.query("source_id") ?? "").trimAscii()
        if (sourceId.size > 0) {
            match (SourceLibraryDao.getBySourceId(sourceId, userId)) {
                case Some(item) => writeItemsResponse(ctx, [item])
                case None => writeItemsResponse(ctx, Array<SourceLibraryItem>())
            }
            return
        }

        let categoryRaw = (ctx.query("category_id") ?? "").trimAscii()
        if (categoryRaw.size == 0 || categoryRaw.toAsciiLower() == "all") {
            writeItemsResponse(ctx, SourceLibraryDao.listAll(userId))
            return
        }

        let categoryId = resolveCategoryId(categoryRaw)
        if (categoryId <= 0) {
            writeItemsResponse(ctx, Array<SourceLibraryItem>())
            return
        }
        writeItemsResponse(ctx, SourceLibraryDao.listByCategory(categoryId, userId))
    }

    public static func list(ctx: Ctx): Unit {
        match (AuthMiddleware.requireUser(ctx)) {
            case Some(userId) => listForUser(ctx, userId)
            case None => ()
        }
    }

    public static func upsert(ctx: Ctx): Unit {
        match (AuthMiddleware.requireUser(ctx)) {
            case Some(userId) =>
                try {
                    let body = ctx.bodyString()
                    let req = if (body.trimAscii().size > 0) {
                        JsonCodec.decode<SourceLibraryUpsertReq>(body)
                    } else {
                        SourceLibraryUpsertReq()
                    }
                    let namespace = req.sourceNamespace.trimAscii()
                    let remoteId = req.remoteId.trimAscii()
                    if (namespace.size == 0 || remoteId.size == 0) {
                        ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                        ResponseView.errorJson(ctx, "source_namespace and remote_id are required", 400)
                        return
                    }
                    let categoryId = resolveCategoryId(req.categoryId)
                    if (categoryId <= 0) {
                        ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                        ResponseView.errorJson(ctx, "valid category_id is required", 400)
                        return
                    }
                    match (CategoryDao.getCategoryByInternalId(categoryId)) {
                        case Some(_) => ()
                        case None =>
                            ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                            ResponseView.errorJson(ctx, "category not found", 400)
                            return
                    }

                    let kindRaw = req.kind.trimAscii().toAsciiLower()
                    let kind = if (kindRaw == "tankoubon") { "tankoubon" } else { "archive" }
                    var pageCount: Int64 = 0
                    try {
                        pageCount = Int64.parse(req.pageCount.trimAscii())
                        if (pageCount < 0) { pageCount = 0 }
                    } catch (_: Exception) {
                        pageCount = 0
                    }

                    let item = SourceLibraryItem()
                    item.sourceId = "source:${namespace}:${remoteId}"
                    item.sourceNamespace = namespace
                    item.remoteId = remoteId
                    item.kind = kind
                    item.categoryId = categoryId
                    item.title = req.title.trimAscii()
                    item.description = req.description
                    item.tagsJson = tagsToJson(req.tags)
                    item.cover = req.cover.trimAscii()
                    item.pageCount = pageCount

                    if (!SourceLibraryDao.upsert(item)) {
                        ctx.status(HttpStatusCode.STATUS_INTERNAL_SERVER_ERROR)
                        ResponseView.errorJson(ctx, "Failed to save source library item", 500)
                        return
                    }
                    match (SourceLibraryDao.getBySourceId(item.sourceId, userId)) {
                        case Some(saved) => writeSingleItemResponse(ctx, saved)
                        case None =>
                            ctx.status(HttpStatusCode.STATUS_INTERNAL_SERVER_ERROR)
                            ResponseView.errorJson(ctx, "Failed to load saved source library item", 500)
                    }
                } catch (e: Exception) {
                    getLogger("source_library_controller").error("保存在线源收藏失败", ("error", e.message))
                    ctx.status(HttpStatusCode.STATUS_INTERNAL_SERVER_ERROR)
                    ResponseView.errorJson(ctx, "Failed to save source library item: ${e.message}", 500)
                }
            case None => ()
        }
    }

    public static func remove(ctx: Ctx): Unit {
        match (AuthMiddleware.requireUser(ctx)) {
            case Some(_) =>
                let sourceId = (ctx.query("source_id") ?? "").trimAscii()
                if (sourceId.size == 0) {
                    ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                    ResponseView.errorJson(ctx, "source_id is required", 400)
                    return
                }
                if (SourceLibraryDao.remove(sourceId)) {
                    ResponseView.json(ctx, "{\"success\":true}")
                } else {
                    ctx.status(HttpStatusCode.STATUS_INTERNAL_SERVER_ERROR)
                    ResponseView.errorJson(ctx, "Failed to remove source library item", 500)
                }
            case None => ()
        }
    }
}
