package lanlu.contexts.ai.domain

import std.collection.*
import std.convert.*
import std.io.{ByteBuffer, readToEnd}
import stdx.encoding.json.stream.*
import lanlu.contexts.archive.infrastructure.persistence.{ArchiveDao, ArchiveData}
import lanlu.contexts.category.infrastructure.persistence.{CategoryDao, CategoryData}
import lanlu.contexts.tag.infrastructure.persistence.{TagDao, TagData}
import lanlu.contexts.tankoubon.infrastructure.persistence.TankoubonDao
import lanlu.contexts.tankoubon.domain.{Tankoubon, TankoubonModel}
import lanlu.contexts.user.infrastructure.persistence.{UserArchiveStatusDao, UserDao, UserFavoriteDao, UserStatsDao, UserTokenDao, UserTotpCredentialDao, UserWebauthnCredentialDao}
import lanlu.contexts.user.domain.TokenPermissionCatalog
import lanlu.contexts.plugin.application.MetadataPatchService
import lanlu.contexts.plugin.infrastructure.persistence.{SourceLibraryDao, SourceLibraryItem}
import lanlu.contexts.recommendation.application.{RecommendationResultItem, RecommendationService}
import lanlu.contexts.smart_filter.infrastructure.persistence.{SmartFilterDao, SmartFilterData}
import lanlu.contexts.system.application.SystemSettingsService
import lanlu.contexts.system.infrastructure.persistence.DatabaseMetaDao
import lanlu.contexts.task.infrastructure.persistence.{TaskDao, TaskData}
import lanlu.shared.utils.{JsonCodec, ReadingProgressUtils, TaskIO}
import cjpminfo.*

/**
 * 工具执行结果（喂回模型的文本 + 是否错误）。
 */
public class AiToolResult {
    public let text: String
    public let isError: Bool
    public let attachments: ArrayList<AiAttachment>

    public init(text: String, isError: Bool, attachments: ArrayList<AiAttachment>) {
        this.text = text
        this.isError = isError
        this.attachments = attachments
    }

    public static func ok(text: String): AiToolResult {
        AiToolResult(text, false, ArrayList<AiAttachment>())
    }

    public static func okWithAttachments(text: String, attachments: ArrayList<AiAttachment>): AiToolResult {
        AiToolResult(text, false, attachments)
    }

    public static func error(text: String): AiToolResult {
        AiToolResult(text, true, ArrayList<AiAttachment>())
    }
}

/**
 * 工具声明：名称 / 描述 / 参数 JSON Schema / 执行闭包。
 *
 * 用法：注册一个 AiToolSpec 即暴露一个工具；执行闭包拿到 (argumentsJson, userId)。
 * 只读工具直接调服务端 DAO/服务，避免 HTTP 回环；写工具必须自行做权限校验。
 */
public class AiToolSpec {
    public let name: String
    public let description: String
    public let parametersJson: String
    public let execute: (String, Int64) -> AiToolResult

    public init(name: String, description: String, parametersJson: String, execute: (String, Int64) -> AiToolResult) {
        this.name = name
        this.description = description
        this.parametersJson = parametersJson
        this.execute = execute
    }
}

/**
 * 进程内工具注册表。默认注册只读工具（检索/统计/详情/分类/标签/合集/推荐/智能筛选/在线源收藏）、
 * 写操作工具（见 ai_write_tools.cj）、运维/刮削工具（插件/定时任务/任务池/元数据刮削，见 ai_ops_tools.cj）、
 * 面向登录用户的 AI 定时任务工具（见 ai_schedule_tools.cj）、WASIP1 插件工具（见 ai_wasip1_tools.cj）
 * 以及管理与批量工具（文件资产/用户/系统设置/在线源/批量归档，见 ai_admin_tools.cj）。
 */
public class AiToolRegistry {
    private let tools: HashMap<String, AiToolSpec>

    public init() {
        this.tools = HashMap<String, AiToolSpec>()
    }

    public func register(spec: AiToolSpec): Unit {
        this.tools[spec.name] = spec
    }

    public func get(name: String): Option<AiToolSpec> {
        this.tools.get(name)
    }

    public func list(): Array<AiToolSpec> {
        let out = ArrayList<AiToolSpec>()
        for ((_, spec) in this.tools) {
            out.add(spec)
        }
        out.toArray()
    }

    public func size(): Int64 {
        this.tools.size
    }

    public func execute(name: String, argumentsJson: String, userId: Int64): AiToolResult {
        match (this.tools.get(name)) {
            case Some(spec) => try {
                (spec.execute)(argumentsJson, userId)
            } catch (e: Exception) {
                AiToolResult.error("Tool ${name} failed: ${e.message}")
            }
            case None => AiToolResult.error("Unknown tool: ${name}")
        }
    }

    /**
     * 只读工具集：覆盖检索、统计、归档详情、分类、标签、合集、推荐、智能筛选、在线源收藏、服务器信息、当前账号信息、下载任务查询与交互式选择卡片。
     */
    public static func readOnlyRegistry(): AiToolRegistry {
        let reg = AiToolRegistry()
        reg.register(lanluSearchTool())
        reg.register(lanluStatsTool())
        reg.register(lanluArchiveDetailTool())
        reg.register(lanluCategoriesTool())
        reg.register(lanluTagsTool())
        reg.register(lanluTankoubonsTool())
        reg.register(lanluRecommendationsTool())
        reg.register(lanluSmartFiltersTool())
        reg.register(lanluSourceLibraryTool())
        reg.register(lanluServerInfoTool())
        reg.register(lanluAccountInfoTool())
        reg.register(lanluDownloadStatusTool())
        reg.register(lanluAskUserTool())
        reg
    }

    /**
     * 默认工具集：13 个只读 + 24 个写操作 + 23 个运维/刮削 + 6 个 AI 定时任务 + 4 个 WASIP1 插件工具
     * + 18 个管理/批量工具（文件资产、用户、系统设置、在线源、批量归档）。
     */
    public static func defaultRegistry(): AiToolRegistry {
        let reg = readOnlyRegistry()
        AiWriteTools.register(reg)
        AiOpsTools.register(reg)
        AiScheduleTools.register(reg)
        AiWasip1Tools.register(reg)
        AiAdminTools.register(reg)
        reg
    }

    /**
     * 返回一个移除了指定名称工具的新注册表（用于定时 AI 任务裁剪高危/管理类工具）。
     */
    public func withoutNames(names: Array<String>): AiToolRegistry {
        let out = AiToolRegistry()
        for ((_, spec) in this.tools) {
            var blocked = false
            for (name in names) {
                if (name == spec.name) {
                    blocked = true
                    break
                }
            }
            if (!blocked) {
                out.register(spec)
            }
        }
        out
    }

    /**
     * 按令牌权限过滤工具集：会话令牌/历史令牌 "*" 保留全部；子集令牌只暴露其有权调用的工具。
     */
    public func filteredForPermissions(permissionsCsv: String): AiToolRegistry {
        let trimmed = permissionsCsv.trimAscii()
        if (trimmed == TokenPermissionCatalog.ALL) {
            return this
        }
        let out = AiToolRegistry()
        for ((_, spec) in this.tools) {
            if (TokenPermissionCatalog.isToolAllowed(trimmed, spec.name)) {
                out.register(spec)
            }
        }
        out
    }

    /**
     * 定时 AI 任务工具集：
     * - allowWrite=false：仅 11 个只读工具；
     * - allowWrite=true：全部工具中移除删除/移除/取消、调度与插件管理、AI 定时任务管理等
     *   不适合无人值守执行的工具（定时任务没有用户可交互确认）。
     */
    public static func scheduledRegistry(allowWrite: Bool): AiToolRegistry {
        if (!allowWrite) {
            return readOnlyRegistry().withoutNames(["lanlu_ask_user"])
        }
        defaultRegistry().withoutNames(scheduledBlockedToolNames())
    }

    private static func scheduledBlockedToolNames(): Array<String> {
        [
            "lanlu_delete_archive",
            "lanlu_tankoubon_delete",
            "lanlu_source_library_remove",
            "lanlu_category_delete",
            "lanlu_smart_filter_delete",
            "lanlu_tag_delete",
            "lanlu_plugin_delete",
            "lanlu_cron_delete",
            "lanlu_ai_schedule_delete",
            "lanlu_task_cancel",
            "lanlu_cron_tasks",
            "lanlu_cron_validate",
            "lanlu_cron_create",
            "lanlu_cron_update",
            "lanlu_cron_set_enabled",
            "lanlu_cron_trigger",
            "lanlu_cron_service",
            "lanlu_ai_schedules",
            "lanlu_ai_schedule_create",
            "lanlu_ai_schedule_update",
            "lanlu_ai_schedule_run",
            "lanlu_ai_schedule_runs",
            "lanlu_plugin_set_enabled",
            "lanlu_plugin_update_config",
            "lanlu_plugin_install",
            "lanlu_plugin_update",
            "lanlu_plugin_check_update",
            "lanlu_plugin_scan",
            "lanlu_task_retry",
            "lanlu_tankoubon_archives",
            "lanlu_plugin_wasip1_guide",
            "lanlu_plugin_wasip1_build",
            "lanlu_plugin_wasip1_install",
            "lanlu_plugin_wasip1_source",
            "lanlu_delete_archive_asset",
            "lanlu_users",
            "lanlu_user_create",
            "lanlu_user_update_role",
            "lanlu_user_delete",
            "lanlu_user_reset_password",
            "lanlu_system_settings",
            "lanlu_update_system_setting",
            "lanlu_update_system_settings",
            "lanlu_reload_system_settings",
            "lanlu_source_plugins",
            "lanlu_source_browse",
            "lanlu_source_download",
            "lanlu_batch_delete_archives",
            "lanlu_download_url",
            "lanlu_smart_filter_reorder",
            "lanlu_task_metrics",
            "lanlu_task_rpc_select",
            "lanlu_db_explain",
            "lanlu_ask_user"
        ]
    }

    private static func lanluAskUserTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"question\":{\"type\":\"string\",\"description\":\"向用户提出的问题，简短明确\"},\"options\":{\"type\":\"array\",\"minItems\":2,\"maxItems\":6,\"items\":{\"type\":\"object\",\"properties\":{\"label\":{\"type\":\"string\",\"description\":\"选项名称（简短）\"},\"description\":{\"type\":\"string\",\"description\":\"选项说明，可选\"}},\"required\":[\"label\"]}}},\"required\":[\"question\",\"options\"]}"
        AiToolSpec(
            "lanlu_ask_user",
            "向用户展示一张选择卡片，让用户在 2-6 个明确选项中选择（question 为问题，options 为选项列表，每项含 label 与可选 description）。交互式对话中调用后本轮会暂停并等待用户点击选项；适用于让用户在明确候选中挑选分类、排序方式或下一步操作，不要用它替代破坏性操作的文字说明与确认。",
            schema,
            {
                argumentsJson, _ =>
                    let (choice, parseError) = AiChoice.parse(argumentsJson)
                    match (choice) {
                        case Some(card) => AiToolResult.ok("已向用户展示选择卡片：「${card.title}」，等待用户选择。")
                        case None => AiToolResult.error(parseError)
                    }
            }
        )
    }

    private static func lanluSearchTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"query\":{\"type\":\"string\",\"description\":\"搜索关键词（匹配标题/标签/文件名）。留空或传 * / % / all 表示不按关键词过滤（查看全部/最新）\"},\"category\":{\"type\":\"string\",\"description\":\"分类 ID 或分类名称，可选\"},\"favoriteonly\":{\"type\":\"boolean\",\"description\":\"仅返回当前用户收藏的归档，可选\"},\"untaggedonly\":{\"type\":\"boolean\",\"description\":\"仅返回未打标签的归档，可选\"},\"newonly\":{\"type\":\"boolean\",\"description\":\"仅返回未读/新增归档，可选\"},\"date_from\":{\"type\":\"string\",\"description\":\"起始日期 YYYY-MM-DD，可选\"},\"date_to\":{\"type\":\"string\",\"description\":\"结束日期 YYYY-MM-DD，可选\"},\"sortby\":{\"type\":\"string\",\"description\":\"排序字段：title/date_added/created_at/updated_at/id，可选\"},\"order\":{\"type\":\"string\",\"description\":\"排序方向 asc/desc，可选\"},\"count\":{\"type\":\"integer\",\"description\":\"返回条数，1-50，默认 8\"},\"offset\":{\"type\":\"integer\",\"description\":\"偏移量，默认 0\"}},\"required\":[]}"
        AiToolSpec(
            "lanlu_search",
            "检索/列出 lanlu 漫画归档。返回匹配条目的 archid、标题、摘要、标签与匹配总数 total。任何关键词都可省略：用户问「库里有多少本」「最近有什么」「列一下全部」时可省略 query（或传 *），默认按最新返回，并返回总数；支持按分类、收藏、未读、未打标签、日期筛选。",
            schema,
            {
                argumentsJson, userId => executeLanluSearch(argumentsJson, userId)
            }
        )
    }

    private static func lanluStatsTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"days\":{\"type\":\"integer\",\"description\":\"阅读趋势天数，1-365，默认 30\"}},\"required\":[]}"
        AiToolSpec(
            "lanlu_stats",
            "获取兰鹿库的全局统计与当前用户统计：total_archives（归档总数）、total_pages_read、分类数、标签数、合集数，以及当前用户的 favorite_count、read_count、user_total_pages_read 与 reading_trend 阅读趋势。用户询问「库里有多少本」「总共有多少」「我的阅读/收藏统计」时使用。",
            schema,
            {
                argumentsJson, userId => executeLanluStats(argumentsJson, userId)
            }
        )
    }

    private static func lanluArchiveDetailTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"arcid\":{\"type\":\"string\",\"description\":\"归档 arcid（来自 lanlu_search 的结果）\"}},\"required\":[\"arcid\"]}"
        AiToolSpec(
            "lanlu_archive_detail",
            "获取单本归档的详细信息：标题、简介、标签、页数、分类、阅读进度、是否已读/收藏、所属合集等。用户询问某一本的详情或想进一步了解某本漫画时使用。",
            schema,
            {
                argumentsJson, userId => executeLanluArchiveDetail(argumentsJson, userId)
            }
        )
    }

    private static func lanluCategoriesTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"include_disabled\":{\"type\":\"boolean\",\"description\":\"是否包含禁用分类（仅管理员可用），默认 false\"}},\"required\":[]}"
        AiToolSpec(
            "lanlu_categories",
            "列出分类（内部 id、catid、名称、简介、归档数量 archive_count、启用状态 enabled）。默认仅返回启用分类；管理员可传 include_disabled=true 查看包含禁用的全部分类。用户询问「有哪些分类」「分类里有几本」或需要按分类查找时使用。",
            schema,
            {
                argumentsJson, userId => executeLanluCategories(argumentsJson, userId)
            }
        )
    }

    private static func lanluTagsTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"query\":{\"type\":\"string\",\"description\":\"标签关键词，可选；留空时按使用次数返回热门标签\"},\"namespace\":{\"type\":\"string\",\"description\":\"标签命名空间，可选\"},\"limit\":{\"type\":\"integer\",\"description\":\"返回条数，1-50，默认 20\"}},\"required\":[]}"
        AiToolSpec(
            "lanlu_tags",
            "列出/搜索标签。留空 query 返回最常用标签及其使用次数 count；传 query 可搜索标签名/翻译。用户询问「有哪些标签」「热门标签」或按标签找漫画时使用。",
            schema,
            {
                argumentsJson, _ => executeLanluTags(argumentsJson)
            }
        )
    }

    private static func lanluTankoubonsTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"tankoubon_id\":{\"type\":\"string\",\"description\":\"合集 ID，可选；传入时返回该合集详情与成员归档，忽略 query/count\"},\"query\":{\"type\":\"string\",\"description\":\"合集名称/简介/标签关键词，可选\"},\"count\":{\"type\":\"integer\",\"description\":\"返回条数，1-30，默认 10\"}},\"required\":[]}"
        AiToolSpec(
            "lanlu_tankoubons",
            "列出/搜索合集（单行本/系列），或传 tankoubon_id 查看单个合集详情与包含的归档成员（标题、简介、标签、发行日期、资产、阅读进度与成员列表）。列表返回合集 tankoubon_id、标题、简介、标签、归档数 archive_count、总页数与阅读进度。用户询问「有哪些系列/合集」「某个合集里有哪些」时使用。",
            schema,
            {
                argumentsJson, userId => executeLanluTankoubons(argumentsJson, userId)
            }
        )
    }

    private static func lanluRecommendationsTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"scene\":{\"type\":\"string\",\"description\":\"推荐场景：discover（发现页默认）/ archive_related（相似归档，需要 archive_id）/ tankoubon_related（相似合集，需要 tankoubon_id）\"},\"archive_id\":{\"type\":\"string\",\"description\":\"scene=archive_related 时的种子归档 arcid\"},\"tankoubon_id\":{\"type\":\"string\",\"description\":\"scene=tankoubon_related 时的种子合集 ID\"},\"category\":{\"type\":\"string\",\"description\":\"discover 场景下的分类 ID 或名称，可选\"},\"count\":{\"type\":\"integer\",\"description\":\"返回条数，1-20，默认 6\"}},\"required\":[]}"
        AiToolSpec(
            "lanlu_recommendations",
            "获取个性化推荐：发现页推荐、与某本归档相似的推荐、或与某合集相似的推荐。用户询问「推荐几本」「有什么好看的」「类似这本的」时使用。",
            schema,
            {
                argumentsJson, userId => executeLanluRecommendations(argumentsJson, userId)
            }
        )
    }

    private static func lanluSmartFiltersTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"include_disabled\":{\"type\":\"boolean\",\"description\":\"是否包含禁用的智能筛选（仅管理员可用），默认 false\"}},\"required\":[]}"
        AiToolSpec(
            "lanlu_smart_filters",
            "列出智能筛选（智能分类）预设：id、名称、图标 icon、搜索关键词 query、排序方式、日期范围、newonly/untaggedonly、显示顺序 sort_order_num 与启用状态 enabled。默认仅返回启用项；管理员可传 include_disabled=true 查看全部。用户询问「有哪些智能分类/筛选」或想按预设筛选时使用，拿到条件后可再用 lanlu_search 查询。",
            schema,
            {
                argumentsJson, userId => executeLanluSmartFilters(argumentsJson, userId)
            }
        )
    }

    private static func lanluSourceLibraryTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"query\":{\"type\":\"string\",\"description\":\"标题/简介/标签关键词，可选\"},\"count\":{\"type\":\"integer\",\"description\":\"返回条数，1-30，默认 10\"}},\"required\":[]}"
        AiToolSpec(
            "lanlu_source_library",
            "列出/搜索当前用户的在线源收藏（加入分类的在线漫画/合集条目）：source_id、标题、简介、类型、页数、阅读进度、是否收藏。用户询问在线源收藏或找不到某本在线漫画是否已收藏时使用。",
            schema,
            {
                argumentsJson, userId => executeLanluSourceLibrary(argumentsJson, userId)
            }
        )
    }

    private static func lanluServerInfoTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{},\"required\":[]}"
        AiToolSpec(
            "lanlu_server_info",
            "获取服务器基础信息：服务器名称 name、欢迎公告 motd、版本 version 与 version_desc、归档总数 total_archives、全站阅读总页数 total_pages_read、数据库扩展启用状态 db_extensions。用户询问系统版本、服务器信息或全站概况时使用。",
            schema,
            {
                _, _ => executeLanluServerInfo()
            }
        )
    }

    private static func lanluAccountInfoTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{},\"required\":[]}"
        AiToolSpec(
            "lanlu_account_info",
            "获取当前登录用户的账号资料与安全状态摘要：user_id、用户名、是否管理员、头像资产 ID、创建时间，以及安全摘要（TOTP 是否启用、Passkey 数量、有效 API 令牌数量、有效登录会话数量）。绝不返回密码哈希、TOTP 密钥、令牌明文/哈希等敏感信息。用户询问「我是谁/我的账号信息/账号安全状态」时使用。",
            schema,
            {
                _, userId => executeLanluAccountInfo(userId)
            }
        )
    }

    private static func lanluDownloadStatusTool(): AiToolSpec {
        let schema = #"{"type":"object","properties":{"task_id":{"type":"string","description":"下载任务 ID（download_url 或 source_download），可选；不传则列出最近的下载任务"},"status":{"type":"string","enum":["pending","running","waiting","completed","failed","stopped"],"description":"按状态过滤（列表模式），可选"},"limit":{"type":"integer","description":"列表最多返回条数，1-50，默认 10"}},"required":[]}"#
        AiToolSpec(
            "lanlu_download_status",
            "【登录用户】查询下载任务（download_url / source_download）的进度、结果与日志：传 task_id 查看单个任务详情（含 output 与日志尾部）；不传则列出最近的下载任务。普通用户只能查看自己通过 AI 发起的下载任务；管理员可查看全部。用户询问「下载进度/下载完成了吗/任务进度」时使用。",
            schema,
            {
                argumentsJson, userId => executeLanluDownloadStatus(argumentsJson, userId)
            }
        )
    }

    // ===== 检索 =====

    private static func executeLanluSearch(argumentsJson: String, userId: Int64): AiToolResult {
        let args = parseObjectFields(argumentsJson)
        let query = normalizeSearchQuery(stringField(args, "query"))
        let rawCategory = stringField(args, "category")
        var category = ""
        if (rawCategory.size > 0) {
            let (okCat, resolved) = resolveCategoryToken(rawCategory)
            if (!okCat) {
                return AiToolResult.error("未知分类「${rawCategory}」。${availableCategoriesSummary()}")
            }
            category = resolved
        }
        let favoriteOnly = boolField(args, "favoriteonly", false)
        let untaggedOnly = boolField(args, "untaggedonly", false)
        let newOnly = boolField(args, "newonly", false)
        let dateFrom = stringField(args, "date_from")
        let dateTo = stringField(args, "date_to")
        let count = intField(args, "count", 8, 1, 50)
        let offset = intField(args, "offset", 0, 0, 1000000)
        let hasFilters = category.size > 0 || favoriteOnly || untaggedOnly || newOnly || dateFrom.size > 0 || dateTo.size > 0
        var sortby = stringField(args, "sortby")
        if (sortby.size == 0) {
            sortby = if (query.size == 0 && !hasFilters) { "date_added" } else { "title" }
        }
        if (sortby != "title" && sortby != "date_added" && sortby != "created_at" && sortby != "updated_at" && sortby != "id") {
            sortby = "title"
        }
        var order = stringField(args, "order").toAsciiLower()
        if (order != "asc" && order != "desc") {
            order = if (sortby == "title") { "asc" } else { "desc" }
        }
        try {
            if (query.size == 0 && !hasFilters) {
                // 统计/浏览场景：总数走索引计数，列表取最新若干条。
                let totalCount = ArchiveDao.countArchivesFast()
                let (rows, _) = ArchiveDao.searchArchives(
                    "",
                    "",
                    Int32(offset),
                    Int32(count),
                    sortby,
                    order,
                    false,
                    false,
                    false,
                    "",
                    "",
                    userId
                )
                return archiveSearchResultJson(rows, totalCount)
            }
            let (rows, total) = ArchiveDao.searchArchives(
                query,
                category,
                Int32(offset),
                Int32(count),
                sortby,
                order,
                newOnly,
                untaggedOnly,
                favoriteOnly,
                dateFrom,
                dateTo,
                userId
            )
            archiveSearchResultJson(rows, total)
        } catch (e: Exception) {
            AiToolResult.error("Search failed: ${e.message}")
        }
    }

    /**
     * 将归档行序列化为模型可读的 JSON，并生成对应作品卡片附件。
     */
    private static func archiveSearchResultJson(rows: Array<ArchiveData>, total: Int64): AiToolResult {
        let out = ByteBuffer()
        let w = JsonWriter(out)
        let attachments = ArrayList<AiAttachment>()
        w.startObject()
        w.writeName("total").writeValue(total)
        w.writeName("items").startArray()
        for (row in rows) {
            attachments.add(
                AiAttachment(
                    "archive",
                    row.id,
                    row.title,
                    row.summary,
                    row.tags,
                    row.cover_asset_id,
                    Int64(row.pagecount)
                )
            )
            w.startObject()
            w.writeName("arcid").writeValue(row.id)
            w.writeName("title").writeValue(row.title)
            w.writeName("summary").writeValue(row.summary)
            w.writeName("tags").writeValue(row.tags)
            w.endObject()
        }
        w.endArray()
        w.endObject()
        w.flush()
        AiToolResult.okWithAttachments(String.fromUtf8(readToEnd(out)), attachments)
    }

    // ===== 统计 =====

    private static func executeLanluStats(argumentsJson: String, userId: Int64): AiToolResult {
        let args = parseObjectFields(argumentsJson)
        let days = intField(args, "days", 30, 1, 365)
        let totalArchives = ArchiveDao.countArchivesFast()
        let globalPagesRead = UserStatsDao.getGlobalTotalPagesRead()
        let categoriesCount = CategoryDao.getEnabledCategories().size
        let tagsCount = TagDao.count(None, None)
        let tankoubonsCount = TankoubonDao.countTankoubons()
        let serverName = SystemSettingsService.getString("SERVER_NAME")
        let motd = SystemSettingsService.getString("SERVER_MOTD")
        var favoriteCount: Int64 = 0
        var readCount: Int64 = 0
        var userPagesRead: Int64 = 0
        if (userId > 0) {
            favoriteCount = UserFavoriteDao.getFavoriteCount(userId)
            readCount = UserStatsDao.getReadCount(userId)
            userPagesRead = UserStatsDao.getTotalPagesRead(userId)
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("total_archives").writeValue(totalArchives)
        w.writeName("total_pages_read").writeValue(globalPagesRead)
        w.writeName("categories_count").writeValue(categoriesCount)
        w.writeName("tags_count").writeValue(tagsCount)
        w.writeName("tankoubons_count").writeValue(tankoubonsCount)
        w.writeName("server_name").writeValue(serverName)
        w.writeName("server_motd").writeValue(motd)
        w.writeName("favorite_count").writeValue(favoriteCount)
        w.writeName("read_count").writeValue(readCount)
        w.writeName("user_total_pages_read").writeValue(userPagesRead)
        w.writeName("reading_trend").startArray()
        if (userId > 0) {
            for (item in UserStatsDao.getReadingTrend(userId, Int32(days))) {
                w.startObject()
                w.writeName("date").writeValue(item.date)
                w.writeName("count").writeValue(item.count)
                w.endObject()
            }
        }
        w.endArray()
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    // ===== 分类 =====

    private static func executeLanluCategories(argumentsJson: String, userId: Int64): AiToolResult {
        let args = parseObjectFields(argumentsJson)
        let includeDisabled = boolField(args, "include_disabled", false)
        if (includeDisabled && (userId <= 0 || !UserDao.isAdmin(userId))) {
            return AiToolResult.error("仅管理员可以查看包含禁用项的分类。")
        }
        let categories = if (includeDisabled) {
            CategoryDao.getAllCategories()
        } else {
            CategoryDao.getEnabledCategories()
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("total").writeValue(categories.size)
        w.writeName("include_disabled").writeValue(includeDisabled)
        w.writeName("items").startArray()
        for (c in categories) {
            w.startObject()
            w.writeName("id").writeValue(c.id)
            w.writeName("catid").writeValue(c.catid)
            w.writeName("name").writeValue(c.name)
            w.writeName("description").writeValue(c.description)
            w.writeName("archive_count").writeValue(c.archiveCount)
            w.writeName("enabled").writeValue(c.enabled)
            w.endObject()
        }
        w.endArray()
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    // ===== 标签 =====

    private static func executeLanluTags(argumentsJson: String): AiToolResult {
        let args = parseObjectFields(argumentsJson)
        let query = stringField(args, "query")
        let namespace = stringField(args, "namespace")
        let limit = intField(args, "limit", 20, 1, 50)
        let langRaw = stringField(args, "lang")
        let lang = if (langRaw.size == 0) { "zh" } else { langRaw }

        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        if (query.size == 0 && namespace.size == 0) {
            let cloud = TagDao.getTagCloud(lang, limit)
            let totalCount = TagDao.count(None, None)
            w.writeName("total").writeValue(totalCount)
            w.writeName("items").startArray()
            for ((tag, display, usage) in cloud) {
                w.startObject()
                w.writeName("tag").writeValue(tag)
                w.writeName("display").writeValue(display)
                w.writeName("count").writeValue(usage)
                w.endObject()
            }
            w.endArray()
        } else {
            let nsOpt: ?String = if (namespace.size > 0) { Some(namespace) } else { None }
            let qOpt: ?String = if (query.size > 0) { Some(query) } else { None }
            let rows = TagDao.list(nsOpt, qOpt, limit, 0)
            let totalCount = TagDao.count(nsOpt, qOpt)
            w.writeName("total").writeValue(totalCount)
            w.writeName("items").startArray()
            for (t in rows) {
                w.startObject()
                w.writeName("id").writeValue(t.id)
                w.writeName("tag").writeValue(t.getFullName())
                w.writeName("namespace").writeValue(t.namespace)
                w.writeName("name").writeValue(t.name)
                w.writeName("display").writeValue(t.getTranslatedText(lang))
                w.endObject()
            }
            w.endArray()
        }
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    // ===== 归档详情 =====

    private static func executeLanluArchiveDetail(argumentsJson: String, userId: Int64): AiToolResult {
        let args = parseObjectFields(argumentsJson)
        let arcid = stringField(args, "arcid")
        if (arcid.size == 0) {
            return AiToolResult.error("Missing required parameter: arcid")
        }
        let archive = ArchiveDao.getArchiveById(arcid)
        if (archive.id.size == 0) {
            return AiToolResult.error("Archive not found: ${arcid}")
        }
        let tags = TagDao.getArchiveTags(arcid)
        var progress: Int32 = 0
        var isNew = true
        var isFavorite = false
        var lastReadTime: Int64 = 0
        let internalId = ArchiveDao.getArchiveInternalId(arcid)
        if (userId > 0 && internalId > 0) {
            progress = UserArchiveStatusDao.getProgress(userId, internalId)
            isNew = UserArchiveStatusDao.isNew(userId, internalId)
            isFavorite = UserFavoriteDao.isFavorite(userId, internalId)
            lastReadTime = UserArchiveStatusDao.getLastReadTime(userId, internalId)
        }
        let (okMetadata, metadataJson, _) = MetadataPatchService.buildArchiveMetadataObjectJson(
            arcid,
            false,
            0,
            includePages: false,
            progress: progress,
            isNew: isNew,
            isFavorite: isFavorite,
            lastReadTime: lastReadTime
        )
        let tankoubons = TankoubonModel.getTankoubonsForArchiveWithUser(arcid, userId)
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        if (okMetadata) {
            w.writeName("metadata").jsonValue(metadataJson)
        } else {
            w.writeName("metadata").startObject()
            w.writeName("arcid").writeValue(archive.id)
            w.writeName("title").writeValue(archive.title)
            w.writeName("description").writeValue(archive.summary)
            w.writeName("tags").writeValue(tags)
            w.writeName("pagecount").writeValue(archive.pagecount)
            w.writeName("progress").writeValue(progress)
            w.writeName("completed").writeValue(ReadingProgressUtils.isCompleted(progress, archive.pagecount))
            w.writeName("isnew").writeValue(isNew)
            w.writeName("isfavorite").writeValue(isFavorite)
            w.writeName("lastreadtime").writeValue(lastReadTime)
            w.endObject()
        }
        w.writeName("tags").writeValue(tags)
        w.writeName("tankoubons").startArray()
        for (t in tankoubons) {
            w.startObject()
            w.writeName("tankoubon_id").writeValue(t.id)
            w.writeName("title").writeValue(t.name)
            w.writeName("summary").writeValue(t.summary)
            w.writeName("archive_count").writeValue(t.archive_count)
            w.writeName("pagecount").writeValue(t.pagecount)
            w.endObject()
        }
        w.endArray()
        w.endObject()
        w.flush()
        let attachments = ArrayList<AiAttachment>()
        attachments.add(
            AiAttachment(
                "archive",
                archive.id,
                archive.title,
                archive.summary,
                tags,
                archive.cover_asset_id,
                Int64(archive.pagecount)
            )
        )
        AiToolResult.okWithAttachments(String.fromUtf8(readToEnd(out)), attachments)
    }

    // ===== 合集 =====

    private static func executeLanluTankoubons(argumentsJson: String, userId: Int64): AiToolResult {
        let args = parseObjectFields(argumentsJson)
        let tankoubonRaw = stringField(args, "tankoubon_id")
        let idRaw = stringField(args, "id")
        let detailId = if (tankoubonRaw.size > 0) { tankoubonRaw } else { idRaw }
        if (detailId.size > 0) {
            return executeLanluTankoubonDetail(detailId, userId)
        }
        let query = stringField(args, "query").toAsciiLower()
        let limit = intField(args, "count", 10, 1, 30)
        let all = TankoubonModel.getAllTankoubonsWithUser(userId)
        let totalTankoubons = TankoubonDao.countTankoubons()
        let matched = ArrayList<Tankoubon>()
        for (t in all) {
            if (query.size == 0 || t.name.toAsciiLower().contains(query) ||
                t.summary.toAsciiLower().contains(query) || t.tags.toAsciiLower().contains(query)) {
                matched.add(t)
            }
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("total_tankoubons").writeValue(totalTankoubons)
        w.writeName("matched").writeValue(matched.size)
        w.writeName("items").startArray()
        var emitted: Int64 = 0
        for (t in matched) {
            if (emitted >= limit) { break }
            emitted += 1
            w.startObject()
            w.writeName("tankoubon_id").writeValue(t.id)
            w.writeName("title").writeValue(t.name)
            w.writeName("summary").writeValue(t.summary)
            w.writeName("tags").writeValue(t.tags)
            w.writeName("archive_count").writeValue(t.archive_count)
            w.writeName("pagecount").writeValue(t.pagecount)
            w.writeName("progress").writeValue(t.progress)
            w.writeName("isnew").writeValue(t.isnew)
            w.writeName("isfavorite").writeValue(t.isfavorite)
            w.endObject()
        }
        w.endArray()
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executeLanluTankoubonDetail(tankoubonId: String, userId: Int64): AiToolResult {
        let t = TankoubonModel.getTankoubonByIdWithUser(tankoubonId, userId)
        if (t.id.size == 0) {
            return AiToolResult.error("Tankoubon not found: " + tankoubonId)
        }
        let archivesMap: HashMap<String, ArchiveData> = if (t.archives.size > 0) {
            ArchiveDao.getBatchArchivesById(t.archives)
        } else {
            HashMap<String, ArchiveData>()
        }
        let attachments = ArrayList<AiAttachment>()
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("tankoubon_id").writeValue(t.id)
        w.writeName("title").writeValue(t.name)
        w.writeName("summary").writeValue(t.summary)
        w.writeName("tags").writeValue(t.tags)
        w.writeName("archive_count").writeValue(t.archive_count)
        w.writeName("pagecount").writeValue(t.pagecount)
        w.writeName("progress").writeValue(t.progress)
        w.writeName("last_read_time").writeValue(t.last_read_time)
        w.writeName("isnew").writeValue(t.isnew)
        w.writeName("isfavorite").writeValue(t.isfavorite)
        w.writeName("release_at").writeValue(t.release_at)
        w.writeName("created_at").writeValue(t.created_at)
        w.writeName("updated_at").writeValue(t.updated_at)
        w.writeName("cover_asset_id").writeValue(t.cover_asset_id)
        let assetsRaw = t.assets_raw.trimAscii()
        w.writeName("assets").jsonValue(if (assetsRaw.size > 0) { assetsRaw } else { "{}" })
        w.writeName("archives").startArray()
        for (memberId in t.archives) {
            match (archivesMap.get(memberId)) {
                case Some(archive) =>
                    w.startObject()
                    w.writeName("arcid").writeValue(archive.id)
                    w.writeName("title").writeValue(archive.title)
                    w.writeName("summary").writeValue(archive.summary)
                    w.writeName("pagecount").writeValue(archive.pagecount)
                    w.writeName("cover_asset_id").writeValue(archive.cover_asset_id)
                    w.endObject()
                    attachments.add(
                        AiAttachment(
                            "archive",
                            archive.id,
                            archive.title,
                            archive.summary,
                            "",
                            archive.cover_asset_id,
                            Int64(archive.pagecount)
                        )
                    )
                case None =>
                    w.startObject()
                    w.writeName("arcid").writeValue(memberId)
                    w.writeName("missing").writeValue(true)
                    w.endObject()
            }
        }
        w.endArray()
        w.endObject()
        w.flush()
        AiToolResult.okWithAttachments(String.fromUtf8(readToEnd(out)), attachments)
    }

    // ===== 推荐 =====

    private static func executeLanluRecommendations(argumentsJson: String, userId: Int64): AiToolResult {
        let args = parseObjectFields(argumentsJson)
        let sceneRaw = stringField(args, "scene").toAsciiLower()
        let scene = if (sceneRaw.size == 0) { "discover" } else { sceneRaw }
        let count = Int32(intField(args, "count", 6, 1, 20))
        let sessionKey = "assistant-${userId.toString()}"
        var items: Array<RecommendationResultItem> = []
        if (scene == "discover") {
            var categoryId: Int64 = 0
            let rawCategory = stringField(args, "category")
            if (rawCategory.size > 0) {
                let (okCat, resolved) = resolveCategoryToken(rawCategory)
                if (!okCat) {
                    return AiToolResult.error("未知分类「${rawCategory}」。${availableCategoriesSummary()}")
                }
                try {
                    categoryId = Int64.parse(resolved)
                } catch (_: Exception) {
                    categoryId = 0
                }
            }
            items = RecommendationService.getDiscoverRecommendations(userId, sessionKey, categoryId, count)
        } else if (scene == "archive_related") {
            let archiveId = stringField(args, "archive_id")
            if (archiveId.size == 0) {
                return AiToolResult.error("Missing required parameter: archive_id (scene=archive_related)")
            }
            items = RecommendationService.getArchiveRelatedRecommendations(userId, sessionKey, archiveId, count)
        } else if (scene == "tankoubon_related") {
            let tankoubonId = stringField(args, "tankoubon_id")
            if (tankoubonId.size == 0) {
                return AiToolResult.error("Missing required parameter: tankoubon_id (scene=tankoubon_related)")
            }
            items = RecommendationService.getTankoubonRelatedRecommendations(userId, sessionKey, tankoubonId, count)
        } else {
            return AiToolResult.error("Unsupported scene: ${scene} (supported: discover, archive_related, tankoubon_related)")
        }

        let archiveIds = ArrayList<String>()
        for (item in items) {
            if (item.itemType == "archive" && item.itemId.size > 0) {
                archiveIds.add(item.itemId)
            }
        }
        let archiveMap: HashMap<String, ArchiveData> = if (archiveIds.size > 0) {
            ArchiveDao.getBatchArchivesById(archiveIds.toArray())
        } else {
            HashMap<String, ArchiveData>()
        }

        let out = ByteBuffer()
        let w = JsonWriter(out)
        let attachments = ArrayList<AiAttachment>()
        w.startObject()
        w.writeName("scene").writeValue(scene)
        w.writeName("total").writeValue(items.size)
        w.writeName("items").startArray()
        for (item in items) {
            w.startObject()
            w.writeName("type").writeValue(item.itemType)
            if (item.itemType == "archive") {
                match (archiveMap.get(item.itemId)) {
                    case Some(a) =>
                        let tags = TagDao.getArchiveTags(a.id)
                        w.writeName("arcid").writeValue(a.id)
                        w.writeName("title").writeValue(a.title)
                        w.writeName("summary").writeValue(a.summary)
                        w.writeName("tags").writeValue(tags)
                        attachments.add(
                            AiAttachment(
                                "archive",
                                a.id,
                                a.title,
                                a.summary,
                                tags,
                                a.cover_asset_id,
                                Int64(a.pagecount)
                            )
                        )
                    case None =>
                        w.writeName("arcid").writeValue(item.itemId)
                }
            } else {
                w.writeName("tankoubon_id").writeValue(item.itemId)
                match (TankoubonDao.getTankoubonById(item.itemId)) {
                    case Some(t) =>
                        w.writeName("title").writeValue(t.name)
                        w.writeName("summary").writeValue(t.summary)
                    case None => ()
                }
            }
            w.endObject()
        }
        w.endArray()
        w.endObject()
        w.flush()
        AiToolResult.okWithAttachments(String.fromUtf8(readToEnd(out)), attachments)
    }

    // ===== 智能筛选 =====

    private static func executeLanluSmartFilters(argumentsJson: String, userId: Int64): AiToolResult {
        let args = parseObjectFields(argumentsJson)
        let includeDisabled = boolField(args, "include_disabled", false)
        if (includeDisabled && (userId <= 0 || !UserDao.isAdmin(userId))) {
            return AiToolResult.error("仅管理员可以查看包含禁用项的智能筛选。")
        }
        let filters = if (includeDisabled) {
            SmartFilterDao.getAllFilters()
        } else {
            SmartFilterDao.getEnabledFilters()
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("total").writeValue(filters.size)
        w.writeName("include_disabled").writeValue(includeDisabled)
        w.writeName("items").startArray()
        for (f in filters) {
            w.startObject()
            w.writeName("id").writeValue(f.id)
            w.writeName("name").writeValue(f.name)
            let translations = f.translations.trimAscii()
            w.writeName("translations").jsonValue(if (translations.size > 0) { translations } else { "{}" })
            w.writeName("icon").writeValue(f.icon)
            w.writeName("query").writeValue(f.query)
            w.writeName("sort_by").writeValue(f.sort_by)
            w.writeName("sort_order").writeValue(f.sort_order)
            w.writeName("date_from").writeValue(f.date_from)
            w.writeName("date_to").writeValue(f.date_to)
            w.writeName("newonly").writeValue(f.newonly)
            w.writeName("untaggedonly").writeValue(f.untaggedonly)
            w.writeName("sort_order_num").writeValue(f.sort_order_num)
            w.writeName("enabled").writeValue(f.enabled)
            w.endObject()
        }
        w.endArray()
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    // ===== 在线源收藏 =====

    private static func executeLanluSourceLibrary(argumentsJson: String, userId: Int64): AiToolResult {
        if (userId <= 0) {
            return AiToolResult.error("需要登录用户才能查看在线源收藏")
        }
        let args = parseObjectFields(argumentsJson)
        let query = stringField(args, "query").toAsciiLower()
        let count = intField(args, "count", 10, 1, 30)
        let all = SourceLibraryDao.listAll(userId)
        let matched = ArrayList<SourceLibraryItem>()
        for (item in all) {
            if (query.size == 0 || item.title.toAsciiLower().contains(query) ||
                item.description.toAsciiLower().contains(query) || item.tagsJson.toAsciiLower().contains(query)) {
                matched.add(item)
            }
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("total").writeValue(all.size)
        w.writeName("matched").writeValue(matched.size)
        w.writeName("items").startArray()
        var emitted: Int64 = 0
        for (item in matched) {
            if (emitted >= count) { break }
            emitted += 1
            w.startObject()
            w.writeName("source_id").writeValue(item.sourceId)
            w.writeName("source_namespace").writeValue(item.sourceNamespace)
            w.writeName("remote_id").writeValue(item.remoteId)
            w.writeName("kind").writeValue(item.kind)
            w.writeName("category_id").writeValue(item.categoryId)
            w.writeName("title").writeValue(item.title)
            w.writeName("description").writeValue(item.description)
            w.writeName("tags").writeValue(item.tagsJson)
            w.writeName("cover").writeValue(item.cover)
            w.writeName("page_count").writeValue(item.pageCount)
            w.writeName("progress").writeValue(item.progress)
            w.writeName("is_new").writeValue(item.isNew)
            w.writeName("is_favorite").writeValue(item.isFavorite)
            w.endObject()
        }
        w.endArray()
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    // ===== 服务器与账号信息 =====

    private static func executeLanluServerInfo(): AiToolResult {
        let totalArchives = ArchiveDao.countArchivesFast()
        let totalPagesRead = UserStatsDao.getGlobalTotalPagesRead()
        let version: String = @ModuleVer("1.0.0")
        let cjcVersion: String = @ModuleCjv("1.0.0")
        let gitCommitIdShort: String = @GitCommitIdShort("unknown")
        let gitBranch: String = @GitBranch("unknown")
        let serverName = SystemSettingsService.getString("SERVER_NAME")
        let serverMotd = SystemSettingsService.getString("SERVER_MOTD")
        let installedExts = DatabaseMetaDao.getInstalledExtensions()
        let trackedExts: Array<String> = ["pg_trgm", "unaccent"]

        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("name").writeValue(serverName)
        w.writeName("motd").writeValue(serverMotd)
        w.writeName("version").writeValue(version)
        w.writeName("version_desc").writeValue(version + "-" + gitBranch + "." + gitCommitIdShort + "(" + cjcVersion + ")")
        w.writeName("version_name").writeValue("Cangjie")
        w.writeName("total_archives").writeValue(totalArchives)
        w.writeName("total_pages_read").writeValue(totalPagesRead)
        w.writeName("db_extensions").startArray()
        for (extName in trackedExts) {
            var enabled = false
            var extVersion = ""
            match (installedExts.get(extName)) {
                case Some(v) =>
                    enabled = true
                    extVersion = v
                case None => ()
            }
            w.startObject()
            w.writeName("name").writeValue(extName)
            w.writeName("enabled").writeValue(enabled)
            w.writeName("version").writeValue(extVersion)
            w.endObject()
        }
        w.endArray()
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executeLanluAccountInfo(userId: Int64): AiToolResult {
        if (userId <= 0) {
            return AiToolResult.error("需要登录才能查看当前账号信息。")
        }
        let row = UserDao.getById(userId)
        if (row.id == 0) {
            return AiToolResult.error("User not found")
        }
        let totpCredential = UserTotpCredentialDao.findActiveByUserId(userId)
        let totpEnabled = totpCredential.id > 0
        let passkeys = UserWebauthnCredentialDao.listActiveByUser(userId)
        let apiTokens = UserTokenDao.listByUserAndType(userId, Some("api"))
        let sessions = UserTokenDao.listByUserAndType(userId, Some("session"))

        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("user").startObject()
        w.writeName("id").writeValue(row.id)
        w.writeName("username").writeValue(row.username)
        w.writeName("is_admin").writeValue(row.isAdmin)
        w.writeName("avatar_asset_id").writeValue(row.avatarAssetId)
        w.writeName("created_at").writeValue(row.createdAt)
        w.endObject()
        w.writeName("security").startObject()
        w.writeName("totp_enabled").writeValue(totpEnabled)
        w.writeName("passkey_count").writeValue(Int64(passkeys.size))
        w.writeName("active_api_tokens").writeValue(Int64(apiTokens.size))
        w.writeName("active_sessions").writeValue(Int64(sessions.size))
        w.endObject()
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    // ===== 下载任务查询 =====

    /** 判断当前用户是否可以访问某下载任务：管理员始终可以；普通用户仅可访问自己在 AI 中发起的下载任务。 */
    public static func canAccessDownloadTask(parametersJson: String, userId: Int64, isAdmin: Bool): Bool {
        if (isAdmin) {
            return true
        }
        if (userId <= 0) {
            return false
        }
        let fields = parseObjectFields(parametersJson)
        let owner = parseTaskPositiveInt64(fields.get("requested_by") ?? "")
        owner > 0 && owner == userId
    }

    private static func executeLanluDownloadStatus(argumentsJson: String, userId: Int64): AiToolResult {
        if (userId <= 0) {
            return AiToolResult.error("需要登录后才能查询下载任务。")
        }
        let args = parseObjectFields(argumentsJson)
        let isAdmin = UserDao.isAdmin(userId)
        let idRaw = stringField(args, "task_id")
        if (idRaw.size > 0) {
            let id = parseTaskPositiveInt64(idRaw)
            if (id <= 0) {
                return AiToolResult.error("Invalid task_id: ${idRaw}")
            }
            let task = TaskDao.getTaskDataById(id)
            if (task.id == 0) {
                return AiToolResult.error("Task not found: ${id}")
            }
            let typeLower = task.taskType.trimAscii().toAsciiLower()
            if (!isAdmin && (typeLower != "download_url" || !canAccessDownloadTask(task.parameters, userId, false))) {
                return AiToolResult.error("Task not found or permission denied: ${id}")
            }
            if (typeLower != "download_url" && typeLower != "source_download") {
                return AiToolResult.error("Task ${id} is not a download task (task_type=${task.taskType})")
            }
            let output = TaskIO.readOutput(id, maxBytes: 16 * 1024)
            let logTail = TaskIO.readLog(id, maxBytes: 4 * 1024)
            let out = ByteBuffer()
            let w = JsonWriter(out)
            w.startObject()
            w.writeName("success").writeValue(true)
            w.writeName("task")
            writeDownloadTaskObject(w, task, true, output, logTail)
            w.endObject()
            w.flush()
            return AiToolResult.ok(String.fromUtf8(readToEnd(out)))
        }

        var status = stringField(args, "status").toAsciiLower()
        if (status == "all") {
            status = ""
        }
        if (status.size > 0 && !isDownloadTaskStatus(status)) {
            return AiToolResult.error("Invalid status: ${status}")
        }
        let limit = Int64(intField(args, "limit", 10, 1, 50))
        let scanned = if (status.size > 0) {
            TaskDao.getTasksWithPaginationByStatus(0, 300, status)
        } else {
            TaskDao.getTasksWithPagination(0, 300)
        }
        let selected = ArrayList<TaskData>()
        var total: Int64 = 0
        for (t in scanned) {
            let typeLower = t.taskType.trimAscii().toAsciiLower()
            if (typeLower != "download_url" && typeLower != "source_download") {
                continue
            }
            if (!isAdmin) {
                if (typeLower != "download_url" || !canAccessDownloadTask(t.parameters, userId, false)) {
                    continue
                }
            }
            total += 1
            if (selected.size < limit) {
                selected.add(t)
            }
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("total").writeValue(total)
        w.writeName("limit").writeValue(limit)
        w.writeName("tasks")
        w.startArray()
        for (t in selected) {
            writeDownloadTaskObject(w, t, false, "", "")
        }
        w.endArray()
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func writeDownloadTaskObject(w: JsonWriter, task: TaskData, includeDetail: Bool, output: String, logTail: String): Unit {
        let params = parseObjectFields(task.parameters)
        w.startObject()
        w.writeName("id").writeValue(task.id)
        w.writeName("name").writeValue(task.name)
        w.writeName("task_type").writeValue(task.taskType)
        w.writeName("status").writeValue(task.status)
        w.writeName("progress").writeValue(task.progress)
        w.writeName("message").writeValue(task.message)
        w.writeName("plugin_namespace").writeValue(task.pluginNamespace)
        w.writeName("created_at").writeValue(task.createdAt)
        w.writeName("started_at").writeValue(task.startedAt)
        w.writeName("completed_at").writeValue(task.completedAt)
        let url = params.get("url") ?? ""
        if (url.size > 0) {
            w.writeName("url").writeValue(url)
        }
        let categoryId = params.get("category_id") ?? ""
        if (categoryId.size > 0) {
            w.writeName("category_id").writeValue(categoryId)
        }
        let sourceId = firstNonEmptyValue([params.get("sourceId") ?? "", params.get("source_id") ?? ""])
        if (sourceId.size > 0) {
            w.writeName("source_id").writeValue(sourceId)
        }
        let kind = params.get("kind") ?? ""
        if (kind.size > 0) {
            w.writeName("kind").writeValue(kind)
        }
        if (includeDetail) {
            let effectiveOutput = if (output.size > 0) { output } else { task.result }
            w.writeName("output").writeValue(effectiveOutput)
            w.writeName("log_tail").writeValue(logTail)
            w.writeName("last_error").writeValue(task.lastError)
        }
        w.endObject()
    }

    private static func isDownloadTaskStatus(status: String): Bool {
        let s = status.trimAscii().toAsciiLower()
        s == "pending" || s == "running" || s == "waiting" || s == "completed" || s == "failed" || s == "stopped"
    }

    private static func parseTaskPositiveInt64(raw: String): Int64 {
        let trimmed = raw.trimAscii()
        if (trimmed.size == 0) {
            return 0
        }
        try {
            let v = Int64.parse(trimmed)
            if (v > 0) { return v }
        } catch (_: Exception) {}
        0
    }

    private static func firstNonEmptyValue(values: Array<String>): String {
        for (v in values) {
            let trimmed = v.trimAscii()
            if (trimmed.size > 0) {
                return trimmed
            }
        }
        ""
    }

    // ===== 参数与分类辅助 =====

    private static func normalizeSearchQuery(raw: String): String {
        let q = raw.trimAscii()
        if (q.size == 0) {
            return ""
        }
        let lower = q.toAsciiLower()
        if (q == "*" || q == "%" || q == "％" || q == "全部" || q == "所有" || q == "全" || lower == "all" || lower == "any") {
            return ""
        }
        q
    }

    public static func resolveCategoryToken(raw: String): (Bool, String) {
        let token = raw.trimAscii()
        if (token.size == 0) {
            return (true, "")
        }
        try {
            let id = Int64.parse(token)
            if (id > 0) {
                return (true, id.toString())
            }
        } catch (_: Exception) {}
        let internalFromId = CategoryDao.getInternalId(token)
        if (internalFromId > 0) {
            return (true, internalFromId.toString())
        }
        let categories = CategoryDao.getEnabledCategories()
        for (c in categories) {
            if (c.catid == token || c.name == token || c.name.toAsciiLower() == token.toAsciiLower()) {
                if (c.id > 0) {
                    return (true, c.id.toString())
                }
            }
        }
        (false, token)
    }

    public static func availableCategoriesSummary(): String {
        let cats = CategoryDao.getEnabledCategories()
        if (cats.size == 0) {
            return "当前没有启用的分类。"
        }
        var summary = "可用分类："
        for (i in 0..cats.size) {
            if (i > 0) {
                summary += "、"
            }
            summary += "${cats[i].name}(${cats[i].catid})"
        }
        summary
    }

    public static func stringField(args: HashMap<String, String>, key: String): String {
        (args.get(key) ?? "").trimAscii()
    }

    public static func boolField(args: HashMap<String, String>, key: String, fallback: Bool): Bool {
        match (args.get(key)) {
            case Some(raw) =>
                let v = raw.trimAscii().toAsciiLower()
                if (v == "true" || v == "1" || v == "yes") {
                    true
                } else if (v == "false" || v == "0" || v == "no") {
                    false
                } else {
                    fallback
                }
            case None => fallback
        }
    }

    public static func intField(args: HashMap<String, String>, key: String, fallback: Int64, minValue: Int64, maxValue: Int64): Int64 {
        var v = fallback
        match (args.get(key)) {
            case Some(raw) => try {
                let parsed = Int64.parse(raw.trimAscii())
                v = parsed
            } catch (_: Exception) {}
            case None => ()
        }
        if (v < minValue) {
            v = minValue
        }
        if (v > maxValue) {
            v = maxValue
        }
        v
    }

    /**
     * 解析扁平 JSON 对象的字符串/数值字段（工具参数都很浅，直接读值文本）。
     */
    public static func parseObjectFields(argumentsJson: String): HashMap<String, String> {
        let fields = HashMap<String, String>()
        let trimmed = argumentsJson.trimAscii()
        if (trimmed.size == 0) {
            return fields
        }
        try {
            let buf = ByteBuffer()
            unsafe { buf.write(trimmed.rawData()) }
            let r = JsonReader(buf)
            if (r.peek() != Some(BeginObject)) {
                return fields
            }
            r.startObject()
            while (r.peek() != EndObject) {
                let key = r.readName()
                let bytes = r.readValueBytes()
                let raw = String.fromUtf8(bytes).trimAscii()
                if (raw == "null") {
                    fields[key] = ""
                } else if (raw.size >= 2 && raw.toArray()[0] == 34u8) {
                    fields[key] = decodeJsonString(raw)
                } else {
                    fields[key] = raw
                }
            }
            r.endObject()
        } catch (_: Exception) {}
        return fields
    }

    private static func decodeJsonString(raw: String): String {
        try {
            JsonCodec.decode<String>(raw)
        } catch (_: Exception) {
            raw[1..raw.size - 1]
        }
    }
}
