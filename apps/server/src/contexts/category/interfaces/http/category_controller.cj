package lanlu.contexts.category.interfaces.http

import ignite.*
import std.convert.*
import std.time.*
import std.fs.*
import std.io.{ByteBuffer, readToEnd}
import lanlu.contexts.category.infrastructure.persistence.*
import lanlu.contexts.task.domain.*
import lanlu.contexts.task.application.*
import lanlu.shared.utils.*
import lanlu.shared.views.*
import stdx.encoding.json.stream.*

class CategoryUpsertReq <: JsonDeserializable<CategoryUpsertReq> {
    var name: String = ""
    var scanPath: String = ""
    var description: String = ""
    var icon: String = ""
    var sortOrder: Int32 = 0
    var enabled: Bool = true
    // Stored as raw JSON string (array/object); defaults to [].
    var plugins: String = "[]"

    // 兼容 "3" / 3 / true / "true" 等写法：统一按原始标量文本读取。
    private static func readScalarText(r: JsonReader): String {
        let raw = String.fromUtf8(r.readValueBytes()).trimAscii()
        if (raw.size >= 2 && raw.startsWith("\"") && raw.endsWith("\"")) {
            let inner = raw[1..raw.size - 1]
            return inner.replace("\\\"", "\"").replace("\\\\", "\\").trimAscii()
        }
        return raw
    }

    private static func readRawJson(r: JsonReader): String {
        match (r.peek()) {
            case Some(BeginObject) =>
                let bytes = r.readValueBytes()
                return String.fromUtf8(bytes)
            case Some(BeginArray) =>
                let bytes = r.readValueBytes()
                return String.fromUtf8(bytes)
            case Some(_) =>
                return r.readValue<String>()
            case None =>
                return ""
        }
    }

    public static func fromJson(r: JsonReader): CategoryUpsertReq {
        let res = CategoryUpsertReq()
        while (let Some(tok) <- r.peek()) {
            match (tok) {
                case BeginObject =>
                    r.startObject()
                    while (r.peek() != EndObject) {
                        let n = r.readName()
                        match (n) {
                            case "name" => res.name = r.readValue<String>().trimAscii()
                            case "scan_path" => res.scanPath = r.readValue<String>().trimAscii()
                            case "description" => res.description = r.readValue<String>()
                            case "icon" => res.icon = r.readValue<String>()
                            case "sort_order" =>
                                let s = readScalarText(r)
                                if (s.size > 0) {
                                    try { res.sortOrder = Int32.parse(s) } catch (_: Exception) {}
                                }
                            case "enabled" =>
                                let s = readScalarText(r).toAsciiLower()
                                res.enabled = s == "true" || s == "1"
                            case "plugins" =>
                                let raw = readRawJson(r).trimAscii()
                                if (raw.size > 0) { res.plugins = raw }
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

/**
 * 分类控制器（新结构）
 * 每个分类对应一个扫描目录
 */
public class CategoryController {
    private static func writeCategoryJson(w: JsonWriter, cat: CategoryData): Unit {
        w.startObject()
        w.writeName("id").writeValue(cat.id)
        w.writeName("catid").writeValue(cat.catid)
        w.writeName("name").writeValue(cat.name)
        w.writeName("scan_path").writeValue(cat.scanPath)
        w.writeName("description").writeValue(cat.description)
        w.writeName("icon").writeValue(cat.icon)
        w.writeName("sort_order").writeValue(cat.sortOrder)
        w.writeName("enabled").writeValue(cat.enabled)
        // Stored as raw JSON (array/object) string.
        let plugins = cat.plugins.trimAscii()
        w.writeName("plugins").jsonValue(if (plugins.size > 0) { plugins } else { "[]" })
        w.writeName("cover_asset_id").writeValue(cat.coverAssetId)
        w.writeName("archive_count").writeValue(cat.archiveCount)
        w.writeName("created_at").writeValue(cat.createdAt)
        w.writeName("updated_at").writeValue(cat.updatedAt)
        w.endObject()
    }

    private static func buildScanCategoryParams(catid: String): String {
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("category_id").writeValue(catid)
        w.endObject()
        w.flush()
        return String.fromUtf8(readToEnd(out))
    }

    private static func writeCategoryListJson(ctx: Ctx, categories: Array<CategoryData>): Unit {
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("operation").writeValue("get_categories")
        w.writeName("data")
        w.startArray()
        for (cat in categories) {
            writeCategoryJson(w, cat)
        }
        w.endArray()
        w.writeName("success").writeValue(1)
        w.endObject()
        w.flush()
        ResponseView.json(ctx, String.fromUtf8(readToEnd(out)))
    }

    /**
     * GET /api/categories - 获取启用的分类（用户侧，不返回 enabled=false 的分类）
     */
    public static func getCategories(ctx: Ctx) {
        writeCategoryListJson(ctx, CategoryDao.getEnabledCategories())
    }

    /**
     * GET /api/admin/categories - 获取所有分类（管理侧，含禁用）
     */
    public static func getAdminCategories(ctx: Ctx) {
        writeCategoryListJson(ctx, CategoryDao.getAllCategories())
    }

    /**
     * POST /api/categories - 创建分类
     */
    public static func createCategory(ctx: Ctx) {
        try {
            let body = ctx.bodyString()
            let req = if (body.trimAscii().size > 0) { JsonCodec.decode<CategoryUpsertReq>(body) } else { CategoryUpsertReq() }
            let name = req.name
            let scanPath = req.scanPath
            let description = req.description
            let icon = req.icon
            let sortOrder = req.sortOrder
            let enabled = req.enabled
            let plugins = req.plugins

            if (name.size == 0) {
                ctx.status(400)
                ctx.json("{\"success\":0,\"error\":\"name is required\"}")
                return
            }

            if (scanPath.size == 0) {
                ctx.status(400)
                ctx.json("{\"success\":0,\"error\":\"scan_path is required\"}")
                return
            }

            // 验证路径是否存在
            let pathExists = exists(Path(scanPath))
            if (!pathExists) {
                ctx.status(400)
                ctx.json("{\"success\":0,\"error\":\"scan_path does not exist: ${scanPath}\"}")
                return
            }

            // 生成 catid
            let catid = "CAT_${DateTime.now().toUnixTimeStamp().toMilliseconds()}"

            let data = CategoryData()
            data.catid = catid
            data.name = name
            data.scanPath = scanPath
            data.description = description
            data.icon = icon
            data.sortOrder = sortOrder
            data.enabled = enabled
            data.plugins = plugins

            match (CategoryDao.createCategory(data)) {
                case Some(created) =>
                    let out = ByteBuffer()
                    let w = JsonWriter(out)
                    w.startObject()
                    w.writeName("operation").writeValue("create_category")
                    w.writeName("data")
                    writeCategoryJson(w, created)
                    w.writeName("success").writeValue(1)
                    w.endObject()
                    w.flush()
                    ResponseView.json(ctx, String.fromUtf8(readToEnd(out)))
                case None =>
                    ctx.status(500)
                    ResponseView.json(ctx, "{\"success\":0,\"error\":\"Failed to create category\"}")
            }
        } catch (e: Exception) {
            getLogger("category_controller").error("创建分类失败", ("error", e.message))
            ctx.status(500)
            let out = ByteBuffer()
            let w = JsonWriter(out)
            w.startObject()
            w.writeName("success").writeValue(0)
            w.writeName("error").writeValue(e.message)
            w.endObject()
            w.flush()
            ResponseView.json(ctx, String.fromUtf8(readToEnd(out)))
        }
    }

    /**
     * PUT /api/categories/{id} - 更新分类
     */
    public static func updateCategory(ctx: Ctx) {
        let catid = ctx.paramsOpt("id") ?? ""

        let existingOpt = CategoryDao.getCategoryById(catid)
        if (let Some(existing) <- existingOpt) {
            try {
                let body = ctx.bodyString()
                var name = existing.name
                var scanPath = existing.scanPath
                var description = existing.description
                var icon = existing.icon
                var sortOrder = existing.sortOrder
            var enabled = existing.enabled
            var plugins = existing.plugins

            if (body.trimAscii().size > 0) {
                let req = JsonCodec.decode<CategoryUpsertReq>(body)
                if (req.name.size > 0) { name = req.name }
                if (req.scanPath.size > 0) { scanPath = req.scanPath }
                if (req.description.size > 0) { description = req.description }
                if (req.icon.size > 0) { icon = req.icon }
                sortOrder = req.sortOrder
                enabled = req.enabled
                if (req.plugins.trimAscii().size > 0) { plugins = req.plugins }
            }

            if (name.size == 0) {
                ctx.status(400)
                ctx.json("{\"success\":0,\"error\":\"name is required\"}")
                return
            }

            // 如果路径变更，验证新路径是否存在
            if (scanPath != existing.scanPath) {
                let pathExists = exists(Path(scanPath))
                if (!pathExists) {
                    ctx.status(400)
                    ctx.json("{\"success\":0,\"error\":\"scan_path does not exist: ${scanPath}\"}")
                    return
                }
            }

            let data = CategoryData()
            data.name = name
            data.scanPath = scanPath
            data.description = description
            data.icon = icon
            data.sortOrder = sortOrder
            data.enabled = enabled
            data.plugins = plugins

            if (CategoryDao.updateCategory(catid, data)) {
                ResponseView.json(ctx, "{\"operation\":\"update_category\",\"success\":1}")
            } else {
                ctx.status(500)
                ResponseView.json(ctx, "{\"success\":0,\"error\":\"Failed to update category\"}")
            }
        } catch (e: Exception) {
            getLogger("category_controller").error("更新分类失败", ("error", e.message))
            ctx.status(500)
            let out = ByteBuffer()
            let w = JsonWriter(out)
            w.startObject()
            w.writeName("success").writeValue(0)
            w.writeName("error").writeValue(e.message)
            w.endObject()
            w.flush()
            ResponseView.json(ctx, String.fromUtf8(readToEnd(out)))
        }
        } else {
            ctx.status(404)
            ctx.json("{\"success\":0,\"error\":\"Category not found\"}")
            return
        }
    }

    /**
     * DELETE /api/categories/{id} - 删除分类
     */
    public static func deleteCategory(ctx: Ctx) {
        let catid = ctx.paramsOpt("id") ?? ""

        let (ok, deletedArchives, err) = CategoryDao.deleteCategory(catid)
        if (ok) {
            let out = ByteBuffer()
            let w = JsonWriter(out)
            w.startObject()
            w.writeName("operation").writeValue("delete_category")
            w.writeName("success").writeValue(1)
            w.writeName("deleted_archives").writeValue(deletedArchives)
            w.endObject()
            w.flush()
            ResponseView.json(ctx, String.fromUtf8(readToEnd(out)))
            return
        }

        if (err == "Category not found") {
            ctx.status(404)
            ResponseView.json(ctx, "{\"success\":0,\"error\":\"Category not found\"}")
            return
        }

        ctx.status(500)
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(0)
        w.writeName("error").writeValue(if (err.size > 0) { err } else { "Failed to delete category" })
        w.endObject()
        w.flush()
        ResponseView.json(ctx, String.fromUtf8(readToEnd(out)))
    }

    /**
     * POST /api/categories/scan - 扫描媒体库（触发所有分类扫描）
     */
    public static func scanAllCategories(ctx: Ctx) {
        let result = CronService.getInstance().scanArchives()
        if (result.taskId > 0) {
            getLogger("category_controller").info("创建扫描所有分类任务", ("task_id", result.taskId.toString()))
            let out = ByteBuffer()
            let w = JsonWriter(out)
            w.startObject()
            w.writeName("operation").writeValue("scan_all_categories")
            w.writeName("success").writeValue(1)
            w.writeName("task_id").writeValue(result.taskId)
            w.endObject()
            w.flush()
            ResponseView.json(ctx, String.fromUtf8(readToEnd(out)))
        } else {
            ctx.status(500)
            ResponseView.json(ctx, "{\"success\":0,\"error\":\"Failed to create scan task\"}")
        }
    }

    /**
     * POST /api/categories/{id}/scan - 触发分类扫描
     */
    public static func scanCategory(ctx: Ctx) {
        let catid = ctx.paramsOpt("id") ?? ""

        match (CategoryDao.getCategoryById(catid)) {
            case Some(cat) =>
                // 创建扫描任务
                let params = buildScanCategoryParams(cat.catid)
                let task = TaskModel.createTaskWithOptions(
                    "扫描分类: ${cat.name}",
                    "scan_single_category",
                    params,
                    20i32,
                    "category_scan:${cat.id}",
                    "manual"
                )

                if (task.id > 0) {
                    TaskPoolService.getInstance().notifyTaskAvailable()
                    getLogger("category_controller").info("创建分类扫描任务", ("catid", catid), ("task_id", task.id.toString()))
                    let out = ByteBuffer()
                    let w = JsonWriter(out)
                    w.startObject()
                    w.writeName("operation").writeValue("scan_category")
                    w.writeName("success").writeValue(1)
                    w.writeName("task_id").writeValue(task.id)
                    w.endObject()
                    w.flush()
                    ResponseView.json(ctx, String.fromUtf8(readToEnd(out)))
                } else {
                    ctx.status(500)
                    ResponseView.json(ctx, "{\"success\":0,\"error\":\"Failed to create scan task\"}")
                }
            case None =>
                ctx.status(404)
                ResponseView.json(ctx, "{\"success\":0,\"error\":\"Category not found\"}")
        }
    }

}
