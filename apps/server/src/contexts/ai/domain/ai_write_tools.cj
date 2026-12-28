package lanlu.contexts.ai.domain

import std.collection.*
import std.convert.*
import std.fs.*
import std.io.{ByteBuffer, readToEnd}
import std.regex.*
import std.time.DateTime
import stdx.encoding.json.stream.*
import lanlu.contexts.archive.domain.ArchiveModel
import lanlu.contexts.archive.infrastructure.persistence.ArchiveDao
import lanlu.contexts.category.infrastructure.persistence.{CategoryDao, CategoryData}
import lanlu.contexts.metadata.infrastructure.persistence.MetadataDao
import lanlu.contexts.plugin.application.{MetadataPatchService, PluginTaskService, SourceArchiveReadService, SourceRequestResolver}
import lanlu.contexts.plugin.infrastructure.persistence.{SourceLibraryDao, SourceLibraryItem}
import lanlu.contexts.smart_filter.infrastructure.persistence.{SmartFilterDao, SmartFilterData}
import lanlu.contexts.tag.infrastructure.persistence.{TagDao, TagData, TagTranslation}
import lanlu.contexts.tankoubon.domain.TankoubonModel
import lanlu.contexts.tankoubon.infrastructure.persistence.TankoubonDao
import lanlu.contexts.task.application.{CronService, TaskPoolService}
import lanlu.contexts.task.domain.TaskModel
import lanlu.contexts.user.infrastructure.persistence.{UserArchiveStatusDao, UserDao, UserFavoriteDao, UserTargetFavoritesDao, UserTargetStatusDao, UserTankoubonFavoriteDao}
import lanlu.shared.utils.{FileUtils, ReadingProgressUtils, TaskIO, VolumeArchiveUtils}

/**
 * AI 助手的写操作工具。
 *
 * 权限与现有 HTTP API 保持一致：
 * - 用户级操作（收藏、已读、进度、元数据编辑、合集、在线源收藏）只允许登录用户（userId > 0），
 *   并按 userId 隔离数据；定时任务（userId = 0）无法调用。
 * - 管理员操作（归档删除、分类/智能筛选/标签管理、扫描）额外校验 UserDao.isAdmin(userId)。
 * - 所有不可逆删除都要求 confirm=true；工具描述要求模型先向用户说明影响并取得明确同意。
 */
public class AiWriteTools {

    public static func register(reg: AiToolRegistry): Unit {
        reg.register(setFavoriteTool())
        reg.register(setReadStatusTool())
        reg.register(updateProgressTool())
        reg.register(updateArchiveMetadataTool())
        reg.register(downloadUrlTool())
        reg.register(tankoubonCreateTool())
        reg.register(tankoubonUpdateTool())
        reg.register(tankoubonDeleteTool())
        reg.register(tankoubonArchivesTool())
        reg.register(sourceLibraryAddTool())
        reg.register(sourceLibraryRemoveTool())
        reg.register(deleteArchiveTool())
        reg.register(categoryCreateTool())
        reg.register(categoryUpdateTool())
        reg.register(categoryDeleteTool())
        reg.register(scanCategoriesTool())
        reg.register(smartFilterCreateTool())
        reg.register(smartFilterUpdateTool())
        reg.register(smartFilterDeleteTool())
        reg.register(smartFilterToggleTool())
        reg.register(smartFilterReorderTool())
        reg.register(tagCreateTool())
        reg.register(tagUpdateTool())
        reg.register(tagDeleteTool())
    }

    // ===== 工具声明 =====

    private static func setFavoriteTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"target\":{\"type\":\"string\",\"enum\":[\"archive\",\"tankoubon\",\"source_archive\"],\"description\":\"目标类型：archive 本地归档 / tankoubon 合集 / source_archive 在线源归档\"},\"id\":{\"type\":\"string\",\"description\":\"目标 ID：本地归档 arcid、合集 tankoubon_id 或在线源 source:namespace:remoteId\"},\"favorite\":{\"type\":\"boolean\",\"description\":\"true 收藏，false 取消收藏，默认 true\"}},\"required\":[\"target\",\"id\"]}"
        AiToolSpec(
            "lanlu_set_favorite",
            "收藏或取消收藏（当前登录用户）：支持本地归档、合集、在线源归档。用户说「收藏这本/这个合集」「取消收藏」时使用。",
            schema,
            { argumentsJson, userId => executeSetFavorite(argumentsJson, userId) }
        )
    }

    private static func setReadStatusTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"id\":{\"type\":\"string\",\"description\":\"归档 arcid 或在线源 source:namespace:remoteId\"},\"is_new\":{\"type\":\"boolean\",\"description\":\"true 标记为未读/新，false 标记为已读\"},\"read\":{\"type\":\"boolean\",\"description\":\"is_new 的别名：true 标记已读，false 标记未读，可选\"}},\"required\":[\"id\"]}"
        AiToolSpec(
            "lanlu_set_read_status",
            "设置当前用户对某本归档的已读/未读（is_new）状态。用户说「标记为已读」「标为未读」时使用。",
            schema,
            { argumentsJson, userId => executeSetReadStatus(argumentsJson, userId) }
        )
    }

    private static func updateProgressTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"id\":{\"type\":\"string\",\"description\":\"归档 arcid 或在线源 source:namespace:remoteId\"},\"page\":{\"type\":\"integer\",\"description\":\"阅读进度页码（非负整数，0 表示未开始）\"},\"progress\":{\"type\":\"integer\",\"description\":\"page 的别名，可选\"}},\"required\":[\"id\",\"page\"]}"
        AiToolSpec(
            "lanlu_update_progress",
            "更新当前用户的阅读进度（页码），达到总页数会标记为已读完。用户说「看到第 N 页」「进度记为 N」时使用。",
            schema,
            { argumentsJson, userId => executeUpdateProgress(argumentsJson, userId) }
        )
    }

    private static func updateArchiveMetadataTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"arcid\":{\"type\":\"string\",\"description\":\"本地归档 arcid（在线源元数据只读，不能修改）\"},\"title\":{\"type\":\"string\",\"description\":\"标题，可选；提供才更新\"},\"description\":{\"type\":\"string\",\"description\":\"简介，可选；传空字符串可清空\"},\"tags\":{\"type\":\"string\",\"description\":\"标签，逗号分隔字符串或 JSON 字符串数组；传空字符串可清空\"},\"release_at\":{\"type\":\"string\",\"description\":\"发行日期，可选\"},\"metadata_namespace\":{\"type\":\"string\",\"description\":\"元数据命名空间，可选\"}},\"required\":[\"arcid\"]}"
        AiToolSpec(
            "lanlu_update_archive_metadata",
            "编辑本地归档的元数据（标题、简介、标签、发行日期）。只更新传入的字段；在线源归档元数据为只读。用户要求修改某本归档信息时使用。",
            schema,
            { argumentsJson, userId => executeUpdateArchiveMetadata(argumentsJson, userId) }
        )
    }

    private static func downloadUrlTool(): AiToolSpec {
        let schema = #"{"type":"object","properties":{"url":{"type":"string","description":"单个要下载的 http/https URL（与 urls 至少提供一个）"},"urls":{"type":"array","items":{"type":"string"},"description":"批量 URL 列表（最多 20 个，自动去重，与 url 合并）"},"category":{"type":"string","description":"目标分类名称、catid 或内部 ID，必填；下载的归档会放入该分类"},"confirm":{"type":"boolean","description":"必须为 true，表示已向用户说明会从这些 URL 下载文件并写入指定分类、产生外部网络请求并取得确认"}},"required":["category","confirm"]}"#
        AiToolSpec(
            "lanlu_download_url",
            "【登录用户】从单个或批量 URL 创建在线下载任务（download_url，最多 20 个）：会先校验所有 URL 与分类，并预检是否存在匹配的 Download 插件（只有禁用匹配插件时任务运行时会自动启用），全部通过后逐个创建任务并返回 task_id/task_ids 与每个任务的 tasks 列表；任一 URL 无匹配插件则整批不创建。需要登录用户；调用前必须先向用户说明会访问外部 URL 并写入指定分类，取得明确同意后传 confirm=true。可用 lanlu_download_status 查询进度（AI 创建的任务按用户隔离），管理员也可用 lanlu_tasks。",
            schema,
            { argumentsJson, userId => executeDownloadUrl(argumentsJson, userId) }
        )
    }

    private static func tankoubonCreateTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"name\":{\"type\":\"string\",\"description\":\"合集名称\"}},\"required\":[\"name\"]}"
        AiToolSpec(
            "lanlu_tankoubon_create",
            "创建新的合集（单行本/系列）。用户说「新建合集/系列」时使用，返回 tankoubon_id。",
            schema,
            { argumentsJson, userId => executeTankoubonCreate(argumentsJson, userId) }
        )
    }

    private static func tankoubonUpdateTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"tankoubon_id\":{\"type\":\"string\",\"description\":\"合集 ID\"},\"title\":{\"type\":\"string\",\"description\":\"合集标题，可选\"},\"name\":{\"type\":\"string\",\"description\":\"title 的别名，可选\"},\"description\":{\"type\":\"string\",\"description\":\"合集简介，可选；传空字符串可清空\"},\"tags\":{\"type\":\"string\",\"description\":\"标签，逗号分隔或 JSON 字符串数组，可选\"},\"release_at\":{\"type\":\"string\",\"description\":\"发行日期，可选\"}},\"required\":[\"tankoubon_id\"]}"
        AiToolSpec(
            "lanlu_tankoubon_update",
            "编辑合集的标题、简介、标签、发行日期。只更新传入的字段。用户要求修改合集信息时使用。",
            schema,
            { argumentsJson, userId => executeTankoubonUpdate(argumentsJson, userId) }
        )
    }

    private static func tankoubonDeleteTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"tankoubon_id\":{\"type\":\"string\",\"description\":\"要删除的合集 ID\"},\"confirm\":{\"type\":\"boolean\",\"description\":\"必须为 true，表示已向用户说明会删除合集并取得确认\"}},\"required\":[\"tankoubon_id\",\"confirm\"]}"
        AiToolSpec(
            "lanlu_tankoubon_delete",
            "删除合集（不删除合集中的归档本身）。破坏性操作：调用前必须先向用户说明影响并取得明确同意，调用时传 confirm=true。",
            schema,
            { argumentsJson, userId => executeTankoubonDelete(argumentsJson, userId) }
        )
    }

    private static func tankoubonArchivesTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"tankoubon_id\":{\"type\":\"string\",\"description\":\"合集 ID\"},\"archive_id\":{\"type\":\"string\",\"description\":\"归档 arcid\"},\"action\":{\"type\":\"string\",\"enum\":[\"add\",\"remove\"],\"description\":\"add 加入合集，remove 从合集移除\"}},\"required\":[\"tankoubon_id\",\"archive_id\",\"action\"]}"
        AiToolSpec(
            "lanlu_tankoubon_archives",
            "管理合集成员：把归档加入合集或从合集移除（支持本地归档 arcid）。用户说「把某本加入合集/从合集移除」时使用。",
            schema,
            { argumentsJson, userId => executeTankoubonArchives(argumentsJson, userId) }
        )
    }

    private static func sourceLibraryAddTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"source_namespace\":{\"type\":\"string\",\"description\":\"在线源命名空间，例如 ehentaisource\"},\"remote_id\":{\"type\":\"string\",\"description\":\"在线源条目 ID\"},\"category_id\":{\"type\":\"string\",\"description\":\"目标分类：分类名称、catid 或内部 ID\"},\"kind\":{\"type\":\"string\",\"enum\":[\"archive\",\"tankoubon\"],\"description\":\"条目类型，默认 archive\"},\"title\":{\"type\":\"string\",\"description\":\"标题\"},\"description\":{\"type\":\"string\",\"description\":\"简介，可选\"},\"tags\":{\"type\":\"string\",\"description\":\"标签，逗号分隔或 JSON 字符串数组，可选\"},\"cover\":{\"type\":\"string\",\"description\":\"封面 URL/路径，可选\"},\"page_count\":{\"type\":\"integer\",\"description\":\"总页数，可选，默认 0\"}},\"required\":[\"source_namespace\",\"remote_id\",\"category_id\"]}"
        AiToolSpec(
            "lanlu_source_library_add",
            "把在线源条目收藏/保存到指定分类的在线源收藏库（新增或更新同 source_id 条目）。用户说「把这本在线漫画收藏到某分类」时使用。",
            schema,
            { argumentsJson, userId => executeSourceLibraryAdd(argumentsJson, userId) }
        )
    }

    private static func sourceLibraryRemoveTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"source_id\":{\"type\":\"string\",\"description\":\"完整 source_id（source:namespace:remoteId），优先使用\"},\"source_namespace\":{\"type\":\"string\",\"description\":\"或提供命名空间 + remote_id\"},\"remote_id\":{\"type\":\"string\",\"description\":\"在线源条目 ID\"},\"confirm\":{\"type\":\"boolean\",\"description\":\"必须为 true，表示已向用户说明会移除收藏条目并取得确认\"}},\"required\":[\"confirm\"]}"
        AiToolSpec(
            "lanlu_source_library_remove",
            "从在线源收藏库移除条目。破坏性操作：调用前必须先向用户说明并取得明确同意，调用时传 confirm=true。",
            schema,
            { argumentsJson, userId => executeSourceLibraryRemove(argumentsJson, userId) }
        )
    }

    private static func deleteArchiveTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"arcid\":{\"type\":\"string\",\"description\":\"要删除的本地归档 arcid\"},\"confirm\":{\"type\":\"boolean\",\"description\":\"必须为 true，表示已向用户说明会删除归档记录与磁盘文件并取得确认\"}},\"required\":[\"arcid\",\"confirm\"]}"
        AiToolSpec(
            "lanlu_delete_archive",
            "【管理员】删除本地归档：会删除数据库记录、标签/元数据/资产并删除磁盘上的归档文件，操作不可恢复。调用前必须先向用户说明影响并取得明确同意，调用时传 confirm=true。",
            schema,
            { argumentsJson, userId => executeDeleteArchive(argumentsJson, userId) }
        )
    }

    private static func categoryCreateTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"name\":{\"type\":\"string\",\"description\":\"分类名称\"},\"scan_path\":{\"type\":\"string\",\"description\":\"扫描目录的绝对路径，必须存在\"},\"description\":{\"type\":\"string\",\"description\":\"分类简介，可选\"},\"icon\":{\"type\":\"string\",\"description\":\"图标名，可选\"},\"sort_order\":{\"type\":\"integer\",\"description\":\"排序值，可选，默认 0\"},\"enabled\":{\"type\":\"boolean\",\"description\":\"是否启用，默认 true\"},\"plugins\":{\"type\":\"string\",\"description\":\"插件配置 JSON 数组字符串，可选\"}},\"required\":[\"name\",\"scan_path\"]}"
        AiToolSpec(
            "lanlu_category_create",
            "【管理员】创建分类（媒体目录），需要填写名称和存在的扫描路径。用户要求新增分类时使用。",
            schema,
            { argumentsJson, userId => executeCategoryCreate(argumentsJson, userId) }
        )
    }

    private static func categoryUpdateTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"category\":{\"type\":\"string\",\"description\":\"分类名称、catid 或内部 ID\"},\"name\":{\"type\":\"string\",\"description\":\"新名称，可选\"},\"scan_path\":{\"type\":\"string\",\"description\":\"新扫描路径，可选；存在性会校验\"},\"description\":{\"type\":\"string\",\"description\":\"新简介，可选；传空字符串可清空\"},\"icon\":{\"type\":\"string\",\"description\":\"新图标，可选；传空字符串可清空\"},\"sort_order\":{\"type\":\"integer\",\"description\":\"新排序值，可选\"},\"enabled\":{\"type\":\"boolean\",\"description\":\"启用/禁用，可选\"},\"plugins\":{\"type\":\"string\",\"description\":\"插件配置 JSON 数组字符串，可选\"}},\"required\":[\"category\"]}"
        AiToolSpec(
            "lanlu_category_update",
            "【管理员】更新分类的名称、扫描路径、简介、图标、排序、启用状态或插件配置。只更新传入字段。",
            schema,
            { argumentsJson, userId => executeCategoryUpdate(argumentsJson, userId) }
        )
    }

    private static func categoryDeleteTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"category\":{\"type\":\"string\",\"description\":\"分类名称、catid 或内部 ID\"},\"confirm\":{\"type\":\"boolean\",\"description\":\"必须为 true，表示已向用户说明会删除该分类及其归档记录并取得确认\"}},\"required\":[\"category\",\"confirm\"]}"
        AiToolSpec(
            "lanlu_category_delete",
            "【管理员】删除分类：会同时删除数据库中该分类下的归档记录与关联元数据（不删除磁盘原始文件）。破坏性操作：调用前必须先向用户说明影响并取得明确同意，调用时传 confirm=true。",
            schema,
            { argumentsJson, userId => executeCategoryDelete(argumentsJson, userId) }
        )
    }

    private static func scanCategoriesTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"category\":{\"type\":\"string\",\"description\":\"分类名称/catid/内部 ID，可选；留空扫描全部分类\"}},\"required\":[]}"
        AiToolSpec(
            "lanlu_scan_categories",
            "【管理员】触发媒体库扫描任务：传 category 只扫描该分类，留空扫描所有分类。用户要求重新扫描/刷新媒体库时使用，返回 task_id。",
            schema,
            { argumentsJson, userId => executeScanCategories(argumentsJson, userId) }
        )
    }

    private static func smartFilterCreateTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"name\":{\"type\":\"string\",\"description\":\"智能筛选名称\"},\"query\":{\"type\":\"string\",\"description\":\"搜索关键词/条件，必填，最长 2000 字符\"},\"icon\":{\"type\":\"string\",\"description\":\"图标名，可选\"},\"sort_by\":{\"type\":\"string\",\"description\":\"排序字段，可选\"},\"sort_order\":{\"type\":\"string\",\"description\":\"asc 或 desc，默认 desc\"},\"date_from\":{\"type\":\"string\",\"description\":\"开始日期/相对天数，可选\"},\"date_to\":{\"type\":\"string\",\"description\":\"结束日期，可选\"},\"newonly\":{\"type\":\"boolean\",\"description\":\"仅新档案，默认 false\"},\"untaggedonly\":{\"type\":\"boolean\",\"description\":\"仅无标签档案，默认 false\"},\"sort_order_num\":{\"type\":\"integer\",\"description\":\"显示顺序，默认 0\"},\"enabled\":{\"type\":\"boolean\",\"description\":\"是否启用，默认 true\"}},\"required\":[\"name\",\"query\"]}"
        AiToolSpec(
            "lanlu_smart_filter_create",
            "【管理员】创建智能筛选（智能分类）预设。用户要求新增智能筛选时使用，返回 id。",
            schema,
            { argumentsJson, userId => executeSmartFilterCreate(argumentsJson, userId) }
        )
    }

    private static func smartFilterUpdateTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"id\":{\"type\":\"integer\",\"description\":\"智能筛选 ID\"},\"name\":{\"type\":\"string\",\"description\":\"新名称，可选\"},\"query\":{\"type\":\"string\",\"description\":\"新搜索条件，可选\"},\"icon\":{\"type\":\"string\",\"description\":\"新图标，可选；传空字符串可清空\"},\"sort_by\":{\"type\":\"string\",\"description\":\"排序字段，可选\"},\"sort_order\":{\"type\":\"string\",\"description\":\"asc 或 desc，可选\"},\"date_from\":{\"type\":\"string\",\"description\":\"开始日期，可选；传空字符串可清空\"},\"date_to\":{\"type\":\"string\",\"description\":\"结束日期，可选；传空字符串可清空\"},\"newonly\":{\"type\":\"boolean\",\"description\":\"仅新档案，可选\"},\"untaggedonly\":{\"type\":\"boolean\",\"description\":\"仅无标签档案，可选\"},\"sort_order_num\":{\"type\":\"integer\",\"description\":\"显示顺序，可选\"},\"enabled\":{\"type\":\"boolean\",\"description\":\"启用/禁用，可选\"}},\"required\":[\"id\"]}"
        AiToolSpec(
            "lanlu_smart_filter_update",
            "【管理员】更新智能筛选预设。只更新传入字段。",
            schema,
            { argumentsJson, userId => executeSmartFilterUpdate(argumentsJson, userId) }
        )
    }

    private static func smartFilterDeleteTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"id\":{\"type\":\"integer\",\"description\":\"智能筛选 ID\"},\"confirm\":{\"type\":\"boolean\",\"description\":\"必须为 true，表示已向用户说明会删除该智能筛选并取得确认\"}},\"required\":[\"id\",\"confirm\"]}"
        AiToolSpec(
            "lanlu_smart_filter_delete",
            "【管理员】删除智能筛选预设。破坏性操作：调用前必须先向用户说明影响并取得明确同意，调用时传 confirm=true。",
            schema,
            { argumentsJson, userId => executeSmartFilterDelete(argumentsJson, userId) }
        )
    }

    private static func smartFilterToggleTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"id\":{\"type\":\"integer\",\"description\":\"智能筛选 ID\"},\"enabled\":{\"type\":\"boolean\",\"description\":\"显式指定启用/禁用；省略则切换当前状态\"}},\"required\":[\"id\"]}"
        AiToolSpec(
            "lanlu_smart_filter_toggle",
            "【管理员】启用/禁用或切换智能筛选预设状态。",
            schema,
            { argumentsJson, userId => executeSmartFilterToggle(argumentsJson, userId) }
        )
    }

    private static func smartFilterReorderTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"orders\":{\"type\":\"array\",\"description\":\"排序数组，每项包含 id 与 sort_order_num 字段；与 ids 二选一\",\"items\":{\"type\":\"object\",\"properties\":{\"id\":{\"type\":\"integer\"},\"sort_order_num\":{\"type\":\"integer\"}}}},\"ids\":{\"type\":\"array\",\"description\":\"按期望显示顺序排列的智能筛选 ID 数组，自动依次赋 sort_order_num=0..n-1；与 orders 二选一\"}},\"required\":[]}"
        AiToolSpec(
            "lanlu_smart_filter_reorder",
            "【管理员】批量调整智能筛选的显示顺序：传 orders（每项含 id 与 sort_order_num）或 ids（按顺序自动编号）。用于拖动/重排智能分类顺序的场景。",
            schema,
            { argumentsJson, userId => executeSmartFilterReorder(argumentsJson, userId) }
        )
    }

    private static func tagCreateTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"name\":{\"type\":\"string\",\"description\":\"标签名（不含命名空间）\"},\"namespace\":{\"type\":\"string\",\"description\":\"命名空间，可选，默认空\"},\"lang\":{\"type\":\"string\",\"description\":\"翻译语言代码，默认 zh\"},\"text\":{\"type\":\"string\",\"description\":\"显示文本，可选，默认与 name 相同\"},\"intro\":{\"type\":\"string\",\"description\":\"标签介绍，可选\"},\"links\":{\"type\":\"string\",\"description\":\"相关链接，可选\"}},\"required\":[\"name\"]}"
        AiToolSpec(
            "lanlu_tag_create",
            "【管理员】创建标签（支持指定语言显示文本与介绍）。用户要求新增标签时使用，返回 id。",
            schema,
            { argumentsJson, userId => executeTagCreate(argumentsJson, userId) }
        )
    }

    private static func tagUpdateTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"id\":{\"type\":\"integer\",\"description\":\"标签 ID（可由 lanlu_tags 搜索获得），或改用 namespace+name 定位\"},\"namespace\":{\"type\":\"string\",\"description\":\"标签命名空间（与 name 一起定位）\"},\"name\":{\"type\":\"string\",\"description\":\"标签名（与 namespace 一起定位）\"},\"lang\":{\"type\":\"string\",\"description\":\"更新翻译的语言代码，默认 zh\"},\"text\":{\"type\":\"string\",\"description\":\"显示文本，可选\"},\"intro\":{\"type\":\"string\",\"description\":\"标签介绍，可选\"},\"links\":{\"type\":\"string\",\"description\":\"相关链接，可选\"}},\"required\":[]}"
        AiToolSpec(
            "lanlu_tag_update",
            "【管理员】更新标签的翻译文本/介绍或相关链接。可用 id 或 namespace+name 定位标签。",
            schema,
            { argumentsJson, userId => executeTagUpdate(argumentsJson, userId) }
        )
    }

    private static func tagDeleteTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"id\":{\"type\":\"integer\",\"description\":\"标签 ID，或改用 namespace+name 定位\"},\"namespace\":{\"type\":\"string\",\"description\":\"标签命名空间\"},\"name\":{\"type\":\"string\",\"description\":\"标签名\"},\"confirm\":{\"type\":\"boolean\",\"description\":\"必须为 true，表示已向用户说明会删除该标签并取得确认\"}},\"required\":[\"confirm\"]}"
        AiToolSpec(
            "lanlu_tag_delete",
            "【管理员】删除标签字典条目。破坏性操作：调用前必须先向用户说明影响并取得明确同意，调用时传 confirm=true。",
            schema,
            { argumentsJson, userId => executeTagDelete(argumentsJson, userId) }
        )
    }

    // ===== 用户级写操作 =====

    private static func executeSetFavorite(argumentsJson: String, userId: Int64): AiToolResult {
        if (userId <= 0) {
            return AiToolResult.error("需要登录后才能操作收藏。")
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let target = AiToolRegistry.stringField(args, "target").toAsciiLower()
        let id = firstNonEmpty([AiToolRegistry.stringField(args, "id"), AiToolRegistry.stringField(args, "arcid"), AiToolRegistry.stringField(args, "tankoubon_id"), AiToolRegistry.stringField(args, "source_id")])
        if (target.size == 0) {
            return AiToolResult.error("Missing required parameter: target（archive / tankoubon / source_archive）")
        }
        if (id.size == 0) {
            return AiToolResult.error("Missing required parameter: id")
        }
        let favorite = AiToolRegistry.boolField(args, "favorite", true)
        var ok = false
        if (target == "archive") {
            let internalId = ArchiveDao.getArchiveInternalId(id)
            if (internalId <= 0) {
                return AiToolResult.error("Archive not found: ${id}")
            }
            ok = if (favorite) {
                UserFavoriteDao.addFavorite(userId, internalId)
            } else {
                UserFavoriteDao.removeFavorite(userId, internalId)
            }
        } else if (target == "tankoubon") {
            let tank = TankoubonModel.getTankoubonById(id)
            if (tank.id.size == 0) {
                return AiToolResult.error("Tankoubon not found: ${id}")
            }
            ok = if (favorite) {
                UserTankoubonFavoriteDao.addFavorite(userId, id)
            } else {
                UserTankoubonFavoriteDao.removeFavorite(userId, id)
            }
        } else if (target == "source_archive") {
            if (!isSourceArchiveId(id)) {
                return AiToolResult.error("Invalid source_archive id (expected source:namespace:remoteId): ${id}")
            }
            ok = if (favorite) {
                UserTargetFavoritesDao.addFavorite(userId, "source_archive", id)
            } else {
                UserTargetFavoritesDao.removeFavorite(userId, "source_archive", id)
            }
        } else {
            return AiToolResult.error("Invalid target: ${target}（应为 archive / tankoubon / source_archive）")
        }
        if (!ok) {
            return AiToolResult.error(if (favorite) { "收藏失败" } else { "取消收藏失败" })
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("target").writeValue(target)
        w.writeName("id").writeValue(id)
        w.writeName("favorite").writeValue(favorite)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executeSetReadStatus(argumentsJson: String, userId: Int64): AiToolResult {
        if (userId <= 0) {
            return AiToolResult.error("需要登录后才能修改已读状态。")
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let id = firstNonEmpty([AiToolRegistry.stringField(args, "id"), AiToolRegistry.stringField(args, "arcid")])
        if (id.size == 0) {
            return AiToolResult.error("Missing required parameter: id")
        }
        var isNew = true
        if (args.contains("is_new")) {
            isNew = AiToolRegistry.boolField(args, "is_new", true)
        } else if (args.contains("read")) {
            isNew = !AiToolRegistry.boolField(args, "read", true)
        } else {
            return AiToolResult.error("Missing required parameter: is_new（或 read）")
        }
        var ok = false
        if (isSourceArchiveId(id)) {
            ok = if (isNew) {
                UserTargetStatusDao.setIsNew(userId, "source_archive", id)
            } else {
                UserTargetStatusDao.clearIsNew(userId, "source_archive", id)
            }
        } else {
            let internalId = ArchiveDao.getArchiveInternalId(id)
            if (internalId <= 0) {
                return AiToolResult.error("Archive not found: ${id}")
            }
            ok = if (isNew) {
                UserArchiveStatusDao.setIsNew(userId, internalId)
            } else {
                UserArchiveStatusDao.clearIsNew(userId, internalId)
            }
        }
        if (!ok) {
            return AiToolResult.error("更新已读状态失败")
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("id").writeValue(id)
        w.writeName("is_new").writeValue(isNew)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executeUpdateProgress(argumentsJson: String, userId: Int64): AiToolResult {
        if (userId <= 0) {
            return AiToolResult.error("需要登录后才能更新阅读进度。")
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let id = firstNonEmpty([AiToolRegistry.stringField(args, "id"), AiToolRegistry.stringField(args, "arcid")])
        if (id.size == 0) {
            return AiToolResult.error("Missing required parameter: id")
        }
        let rawPage = firstNonEmpty([AiToolRegistry.stringField(args, "page"), AiToolRegistry.stringField(args, "progress")])
        if (rawPage.size == 0) {
            return AiToolResult.error("Missing required parameter: page")
        }
        var prog = try { Int64.parse(rawPage) } catch (_: Exception) { -1 }
        if (prog < 0) {
            return AiToolResult.error("Invalid page number: ${rawPage}")
        }
        if (prog > 2000000000) {
            prog = 2000000000
        }
        var progressInt = Int32(prog)
        var completed = false
        var ok = false
        if (isSourceArchiveId(id)) {
            let detail = SourceArchiveReadService.fetchDetail(id)
            completed = ReadingProgressUtils.isCompleted(progressInt, detail.pageCount)
            ok = UserTargetStatusDao.updateProgress(userId, "source_archive", id, progressInt)
        } else {
            let archive = ArchiveDao.getArchiveById(id)
            if (archive.id.size == 0) {
                return AiToolResult.error("Archive not found: ${id}")
            }
            let internalId = ArchiveDao.getArchiveInternalId(id)
            if (internalId <= 0) {
                return AiToolResult.error("Archive not found: ${id}")
            }
            if (archive.pagecount > 0 && progressInt > archive.pagecount) {
                progressInt = archive.pagecount
            }
            completed = ReadingProgressUtils.isCompleted(progressInt, archive.pagecount)
            ok = UserArchiveStatusDao.updateProgress(userId, internalId, progressInt)
        }
        if (!ok) {
            return AiToolResult.error("Failed to update progress")
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("id").writeValue(id)
        w.writeName("progress").writeValue(Int64(progressInt))
        w.writeName("completed").writeValue(completed)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executeUpdateArchiveMetadata(argumentsJson: String, userId: Int64): AiToolResult {
        if (userId <= 0) {
            return AiToolResult.error("需要登录后才能编辑归档元数据。")
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let arcid = firstNonEmpty([AiToolRegistry.stringField(args, "arcid"), AiToolRegistry.stringField(args, "id")])
        if (arcid.size == 0) {
            return AiToolResult.error("Missing required parameter: arcid")
        }
        if (isSourceArchiveId(arcid)) {
            return AiToolResult.error("在线源归档的元数据为只读，不能修改：${arcid}")
        }
        let (hasFields, metadataJson) = buildMetadataPatchJson(args)
        if (!hasFields) {
            return AiToolResult.error("至少需要提供 title / description / tags / release_at 中的一个字段。")
        }
        let archive = ArchiveDao.getArchiveById(arcid)
        if (archive.id.size == 0) {
            return AiToolResult.error("Archive not found: ${arcid}")
        }
        let parsed = MetadataPatchService.parseMetadataObject(metadataJson)
        if (!parsed.success) {
            return AiToolResult.error("Invalid metadata patch: ${parsed.error}")
        }
        let namespace = AiToolRegistry.stringField(args, "metadata_namespace")
        let topPatch = MetadataPatchService.buildArchivePatchFromParsed(parsed)
        let ok = MetadataPatchService.applyArchiveMetadataPatch(0, arcid, topPatch, namespace)
        if (!ok) {
            return AiToolResult.error("Failed to update archive metadata: ${arcid}")
        }
        return metadataUpdatedResult("archive", arcid)
    }

    // ===== 合集写操作 =====

    private static func executeTankoubonCreate(argumentsJson: String, userId: Int64): AiToolResult {
        if (userId <= 0) {
            return AiToolResult.error("需要登录后才能创建合集。")
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let name = AiToolRegistry.stringField(args, "name")
        if (name.size == 0) {
            return AiToolResult.error("Missing required parameter: name")
        }
        let created = TankoubonModel.createTankoubon(name)
        if (created.id.size == 0) {
            return AiToolResult.error("Failed to create tankoubon")
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("tankoubon_id").writeValue(created.id)
        w.writeName("name").writeValue(name)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executeTankoubonUpdate(argumentsJson: String, userId: Int64): AiToolResult {
        if (userId <= 0) {
            return AiToolResult.error("需要登录后才能编辑合集。")
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let id = firstNonEmpty([AiToolRegistry.stringField(args, "tankoubon_id"), AiToolRegistry.stringField(args, "id")])
        if (id.size == 0) {
            return AiToolResult.error("Missing required parameter: tankoubon_id")
        }
        if (!args.contains("title") && args.contains("name")) {
            args["title"] = AiToolRegistry.stringField(args, "name")
        }
        let (hasFields, metadataJson) = buildMetadataPatchJson(args)
        if (!hasFields) {
            return AiToolResult.error("至少需要提供 title/name、description、tags、release_at 中的一个字段。")
        }
        match (TankoubonDao.getTankoubonById(id)) {
            case None => return AiToolResult.error("Tankoubon not found: ${id}")
            case Some(_) => ()
        }
        let parsed = MetadataPatchService.parseMetadataObject(metadataJson)
        if (!parsed.success) {
            return AiToolResult.error("Invalid metadata patch: ${parsed.error}")
        }
        let namespace = AiToolRegistry.stringField(args, "metadata_namespace")
        let topPatch = MetadataPatchService.buildArchivePatchFromParsed(parsed)
        let ok = MetadataPatchService.applyTankoubonMetadataPatch(0, id, topPatch, namespace)
        if (!ok) {
            return AiToolResult.error("Failed to update tankoubon metadata: ${id}")
        }
        return metadataUpdatedResult("tankoubon", id)
    }

    private static func executeTankoubonDelete(argumentsJson: String, userId: Int64): AiToolResult {
        if (userId <= 0) {
            return AiToolResult.error("需要登录后才能删除合集。")
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let id = firstNonEmpty([AiToolRegistry.stringField(args, "tankoubon_id"), AiToolRegistry.stringField(args, "id")])
        if (id.size == 0) {
            return AiToolResult.error("Missing required parameter: tankoubon_id")
        }
        let confirmErr = requireConfirm(args, "删除合集 ${id}")
        if (confirmErr.size > 0) {
            return AiToolResult.error(confirmErr)
        }
        match (TankoubonDao.getTankoubonById(id)) {
            case None => return AiToolResult.error("Tankoubon not found: ${id}")
            case Some(_) => ()
        }
        let assetIds = HashSet<Int64>()
        match (MetadataDao.getMetadataObject("tankoubon", id)) {
            case Some(metadata) =>
                for (asset in metadata.assets) {
                    if (asset.asset_id > 0) {
                        assetIds.add(asset.asset_id)
                    }
                }
            case None => ()
        }
        let ok = TankoubonDao.deleteTankoubon(id)
        if (!ok) {
            return AiToolResult.error("Failed to delete tankoubon: ${id}")
        }
        let _ = MetadataDao.deleteEntity("tankoubon", id)
        for (assetId in assetIds) {
            if (assetId > 0) {
                PluginTaskService.deleteCoverAsset(assetId)
            }
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("tankoubon_id").writeValue(id)
        w.writeName("deleted").writeValue(true)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executeTankoubonArchives(argumentsJson: String, userId: Int64): AiToolResult {
        if (userId <= 0) {
            return AiToolResult.error("需要登录后才能管理合集成员。")
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let tankoubonId = firstNonEmpty([AiToolRegistry.stringField(args, "tankoubon_id"), AiToolRegistry.stringField(args, "id")])
        let archiveId = firstNonEmpty([AiToolRegistry.stringField(args, "archive_id"), AiToolRegistry.stringField(args, "arcid")])
        let action = AiToolRegistry.stringField(args, "action").toAsciiLower()
        if (tankoubonId.size == 0) {
            return AiToolResult.error("Missing required parameter: tankoubon_id")
        }
        if (archiveId.size == 0) {
            return AiToolResult.error("Missing required parameter: archive_id")
        }
        if (action != "add" && action != "remove") {
            return AiToolResult.error("Invalid action（应为 add 或 remove）")
        }
        match (TankoubonDao.getTankoubonById(tankoubonId)) {
            case None => return AiToolResult.error("Tankoubon not found: ${tankoubonId}")
            case Some(_) => ()
        }
        if (isSourceArchiveId(archiveId)) {
            return AiToolResult.error("合集成员管理目前仅支持本地归档 arcid：${archiveId}")
        }
        if (ArchiveDao.getArchiveInternalId(archiveId) <= 0) {
            return AiToolResult.error("Archive not found: ${archiveId}")
        }
        let ok = if (action == "add") {
            TankoubonDao.addArchiveToTankoubonAppend(tankoubonId, archiveId)
        } else {
            TankoubonDao.removeArchiveFromTankoubon(tankoubonId, archiveId)
        }
        if (!ok) {
            return AiToolResult.error(if (action == "add") { "添加归档到合集失败" } else { "从合集移除归档失败" })
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("tankoubon_id").writeValue(tankoubonId)
        w.writeName("archive_id").writeValue(archiveId)
        w.writeName("action").writeValue(action)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    // ===== 在线源收藏 =====

    private static func executeSourceLibraryAdd(argumentsJson: String, userId: Int64): AiToolResult {
        if (userId <= 0) {
            return AiToolResult.error("需要登录后才能保存在线源收藏。")
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let namespace = AiToolRegistry.stringField(args, "source_namespace")
        let remoteId = AiToolRegistry.stringField(args, "remote_id")
        let categoryRaw = AiToolRegistry.stringField(args, "category_id")
        if (namespace.size == 0 || remoteId.size == 0) {
            return AiToolResult.error("Missing required parameter: source_namespace 和 remote_id")
        }
        if (categoryRaw.size == 0) {
            return AiToolResult.error("Missing required parameter: category_id")
        }
        var categoryId: Int64 = 0
        match (resolveCategoryRecord(categoryRaw)) {
            case Some(c) => categoryId = c.id
            case None => return AiToolResult.error("分类不存在：${categoryRaw}。${AiToolRegistry.availableCategoriesSummary()}")
        }
        let kindRaw = AiToolRegistry.stringField(args, "kind").toAsciiLower()
        let kind = if (kindRaw == "tankoubon") { "tankoubon" } else { "archive" }
        let tags = parseStringList(AiToolRegistry.stringField(args, "tags"))
        let pageCount = AiToolRegistry.intField(args, "page_count", 0, 0, 100000000)
        let item = SourceLibraryItem()
        item.sourceId = "source:${namespace}:${remoteId}"
        item.sourceNamespace = namespace
        item.remoteId = remoteId
        item.kind = kind
        item.categoryId = categoryId
        item.title = AiToolRegistry.stringField(args, "title")
        item.description = AiToolRegistry.stringField(args, "description")
        item.tagsJson = tagsArrayJson(tags)
        item.cover = AiToolRegistry.stringField(args, "cover")
        item.pageCount = pageCount
        if (!SourceLibraryDao.upsert(item)) {
            return AiToolResult.error("Failed to save source library item")
        }
        let savedTitle = match (SourceLibraryDao.getBySourceId(item.sourceId, userId)) {
            case Some(saved) => saved.title
            case None => item.title
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("source_id").writeValue(item.sourceId)
        w.writeName("source_namespace").writeValue(namespace)
        w.writeName("remote_id").writeValue(remoteId)
        w.writeName("kind").writeValue(kind)
        w.writeName("category_id").writeValue(categoryId)
        w.writeName("title").writeValue(savedTitle)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executeSourceLibraryRemove(argumentsJson: String, userId: Int64): AiToolResult {
        if (userId <= 0) {
            return AiToolResult.error("需要登录后才能移除在线源收藏。")
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        var sourceId = AiToolRegistry.stringField(args, "source_id")
        if (sourceId.size == 0) {
            let ns = AiToolRegistry.stringField(args, "source_namespace")
            let remoteId = AiToolRegistry.stringField(args, "remote_id")
            if (ns.size > 0 && remoteId.size > 0) {
                sourceId = "source:${ns}:${remoteId}"
            }
        }
        if (sourceId.size == 0) {
            return AiToolResult.error("Missing required parameter: source_id（或 source_namespace + remote_id）")
        }
        let confirmErr = requireConfirm(args, "移除在线源收藏 ${sourceId}")
        if (confirmErr.size > 0) {
            return AiToolResult.error(confirmErr)
        }
        match (SourceLibraryDao.getBySourceId(sourceId, userId)) {
            case None => return AiToolResult.error("Source library item not found: ${sourceId}")
            case Some(_) => ()
        }
        if (!SourceLibraryDao.remove(sourceId)) {
            return AiToolResult.error("Failed to remove source library item: ${sourceId}")
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("source_id").writeValue(sourceId)
        w.writeName("removed").writeValue(true)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    // ===== 管理员：归档删除 =====

    private static func executeDeleteArchive(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "删除归档")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let id = firstNonEmpty([AiToolRegistry.stringField(args, "arcid"), AiToolRegistry.stringField(args, "id")])
        if (id.size == 0) {
            return AiToolResult.error("Missing required parameter: arcid")
        }
        let confirmErr = requireConfirm(args, "删除归档 ${id}")
        if (confirmErr.size > 0) {
            return AiToolResult.error(confirmErr)
        }
        if (isSourceArchiveId(id)) {
            return AiToolResult.error("在线源归档不能删除：${id}")
        }
        let archive = ArchiveModel.getArchiveById(id)
        if (archive.id.size == 0) {
            return AiToolResult.error("Archive not found: ${id}")
        }
        let archiveIdInt = ArchiveDao.getArchiveInternalId(id)
        if (archiveIdInt <= 0) {
            return AiToolResult.error("Archive not found: ${id}")
        }
        UserFavoriteDao.deleteByArchiveId(archiveIdInt)
        UserArchiveStatusDao.deleteByArchiveId(archiveIdInt)
        TagDao.updateArchiveTags(id, "")

        let rootAssetIds = HashSet<Int64>()
        match (MetadataDao.getMetadataObject("archive", id)) {
            case Some(metadata) =>
                for (asset in metadata.assets) {
                    if (asset.asset_id > 0) {
                        rootAssetIds.add(asset.asset_id)
                    }
                }
            case None => ()
        }
        let coverAssetId = ArchiveDao.getCoverAssetId(id)
        if (coverAssetId > 0) {
            rootAssetIds.add(coverAssetId)
        }
        let pageThumbAssetIds = MetadataDao.getPageThumbAssetIds(id)
        let pageAttachmentAssetIds = MetadataDao.getPageAttachmentAssetIds(id)
        let archivePath = ArchiveDao.getArchiveScanPathByArcid(archive.id)

        let deleteSuccess = ArchiveDao.delete(id)
        if (!deleteSuccess) {
            return AiToolResult.error("Failed to delete archive: ${id}")
        }
        let _ = MetadataDao.deletePageMetadata(id)
        let _ = MetadataDao.deleteEntity("archive", id)
        for (assetId in pageThumbAssetIds) {
            if (assetId > 0) {
                rootAssetIds.add(assetId)
            }
        }
        for (assetId in pageAttachmentAssetIds) {
            if (assetId > 0) {
                rootAssetIds.add(assetId)
            }
        }
        for (assetId in rootAssetIds) {
            if (assetId > 0) {
                PluginTaskService.deleteCoverAsset(assetId)
            }
        }

        if (archivePath.size > 0) {
            try {
                let fullArchivePath = if (archive.relative_path.size > 0) {
                    "${archivePath}/${archive.relative_path}/${archive.filename}"
                } else {
                    "${archivePath}/${archive.filename}"
                }
                let actualDeletePath = FileUtils.resolvePath(fullArchivePath)
                match (VolumeArchiveUtils.detectVolume(actualDeletePath)) {
                    case Some(volumeInfo) =>
                        for (part in volumeInfo.parts) {
                            try {
                                if (exists(Path(part))) {
                                    remove(Path(part))
                                }
                            } catch (_: Exception) {}
                        }
                    case None =>
                        if (exists(Path(actualDeletePath))) {
                            remove(Path(actualDeletePath))
                        }
                }
            } catch (_: Exception) {}
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("arcid").writeValue(id)
        w.writeName("deleted").writeValue(true)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    // ===== 管理员：分类 =====

    private static func executeCategoryCreate(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "创建分类")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let name = AiToolRegistry.stringField(args, "name")
        let scanPath = AiToolRegistry.stringField(args, "scan_path")
        if (name.size == 0) {
            return AiToolResult.error("Missing required parameter: name")
        }
        if (scanPath.size == 0) {
            return AiToolResult.error("Missing required parameter: scan_path")
        }
        if (!exists(Path(scanPath))) {
            return AiToolResult.error("scan_path does not exist: ${scanPath}")
        }
        let catid = "CAT_${DateTime.now().toUnixTimeStamp().toMilliseconds()}"
        let data = CategoryData()
        data.catid = catid
        data.name = name
        data.scanPath = scanPath
        data.description = AiToolRegistry.stringField(args, "description")
        data.icon = AiToolRegistry.stringField(args, "icon")
        data.sortOrder = Int32(AiToolRegistry.intField(args, "sort_order", 0, -1000000, 1000000))
        data.enabled = AiToolRegistry.boolField(args, "enabled", true)
        data.plugins = normalizedJsonObjectOrArray(AiToolRegistry.stringField(args, "plugins"), "[]")
        match (CategoryDao.createCategory(data)) {
            case Some(created) =>
                let out = ByteBuffer()
                let w = JsonWriter(out)
                w.startObject()
                w.writeName("success").writeValue(true)
                w.writeName("id").writeValue(created.id)
                w.writeName("catid").writeValue(created.catid)
                w.writeName("name").writeValue(created.name)
                w.writeName("scan_path").writeValue(created.scanPath)
                w.endObject()
                w.flush()
                AiToolResult.ok(String.fromUtf8(readToEnd(out)))
            case None => AiToolResult.error("Failed to create category")
        }
    }

    private static func executeCategoryUpdate(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "更新分类")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let token = firstNonEmpty([AiToolRegistry.stringField(args, "category"), AiToolRegistry.stringField(args, "catid"), AiToolRegistry.stringField(args, "id")])
        if (token.size == 0) {
            return AiToolResult.error("Missing required parameter: category")
        }
        let existing = resolveCategoryRecord(token)
        if (existing.isNone()) {
            return AiToolResult.error("Category not found: ${token}")
        }
        var cat = CategoryData()
        match (existing) {
            case Some(c) => cat = c
            case None => ()
        }
        var name = cat.name
        var scanPath = cat.scanPath
        var description = cat.description
        var icon = cat.icon
        var sortOrder = cat.sortOrder
        var enabled = cat.enabled
        var plugins = cat.plugins
        if (args.contains("name")) {
            let v = AiToolRegistry.stringField(args, "name")
            if (v.size == 0) {
                return AiToolResult.error("name 不能为空")
            }
            name = v
        }
        if (args.contains("scan_path")) {
            let v = AiToolRegistry.stringField(args, "scan_path")
            if (v.size == 0) {
                return AiToolResult.error("scan_path 不能为空")
            }
            scanPath = v
        }
        if (args.contains("description")) {
            description = AiToolRegistry.stringField(args, "description")
        }
        if (args.contains("icon")) {
            icon = AiToolRegistry.stringField(args, "icon")
        }
        if (args.contains("sort_order")) {
            sortOrder = Int32(AiToolRegistry.intField(args, "sort_order", Int64(cat.sortOrder), -1000000, 1000000))
        }
        if (args.contains("enabled")) {
            enabled = AiToolRegistry.boolField(args, "enabled", cat.enabled)
        }
        if (args.contains("plugins")) {
            let raw = AiToolRegistry.stringField(args, "plugins")
            if (raw.size > 0) {
                plugins = normalizedJsonObjectOrArray(raw, cat.plugins)
            }
        }
        if (scanPath != cat.scanPath && !exists(Path(scanPath))) {
            return AiToolResult.error("scan_path does not exist: ${scanPath}")
        }
        let data = CategoryData()
        data.name = name
        data.scanPath = scanPath
        data.description = description
        data.icon = icon
        data.sortOrder = sortOrder
        data.enabled = enabled
        data.plugins = plugins
        if (!CategoryDao.updateCategory(cat.catid, data)) {
            return AiToolResult.error("Failed to update category: ${cat.catid}")
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("catid").writeValue(cat.catid)
        w.writeName("name").writeValue(name)
        w.writeName("scan_path").writeValue(scanPath)
        w.writeName("enabled").writeValue(enabled)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executeCategoryDelete(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "删除分类")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let token = firstNonEmpty([AiToolRegistry.stringField(args, "category"), AiToolRegistry.stringField(args, "catid"), AiToolRegistry.stringField(args, "id")])
        if (token.size == 0) {
            return AiToolResult.error("Missing required parameter: category")
        }
        let existing = resolveCategoryRecord(token)
        if (existing.isNone()) {
            return AiToolResult.error("Category not found: ${token}")
        }
        var cat = CategoryData()
        match (existing) {
            case Some(c) => cat = c
            case None => ()
        }
        let confirmErr = requireConfirm(args, "删除分类 ${cat.name}（${cat.catid}）")
        if (confirmErr.size > 0) {
            return AiToolResult.error(confirmErr)
        }
        let (ok, deletedArchives, err) = CategoryDao.deleteCategory(cat.catid)
        if (!ok) {
            return AiToolResult.error(if (err.size > 0) { err } else { "Failed to delete category" })
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("catid").writeValue(cat.catid)
        w.writeName("deleted_archives").writeValue(deletedArchives)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executeScanCategories(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "扫描媒体库")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let token = firstNonEmpty([AiToolRegistry.stringField(args, "category"), AiToolRegistry.stringField(args, "catid"), AiToolRegistry.stringField(args, "id")])
        let out = ByteBuffer()
        let w = JsonWriter(out)
        if (token.size == 0) {
            let result = CronService.getInstance().scanArchives()
            if (result.taskId <= 0) {
                return AiToolResult.error("Failed to create scan task")
            }
            w.startObject()
            w.writeName("success").writeValue(true)
            w.writeName("scope").writeValue("all")
            w.writeName("task_id").writeValue(result.taskId)
            w.endObject()
            w.flush()
            return AiToolResult.ok(String.fromUtf8(readToEnd(out)))
        }
        let existing = resolveCategoryRecord(token)
        if (existing.isNone()) {
            return AiToolResult.error("Category not found: ${token}")
        }
        var cat = CategoryData()
        match (existing) {
            case Some(c) => cat = c
            case None => ()
        }
        let paramsOut = ByteBuffer()
        let pw = JsonWriter(paramsOut)
        pw.startObject()
        pw.writeName("category_id").writeValue(cat.catid)
        pw.endObject()
        pw.flush()
        let params = String.fromUtf8(readToEnd(paramsOut))
        let task = TaskModel.createTaskWithOptions(
            "扫描分类: ${cat.name}",
            "scan_single_category",
            params,
            20i32,
            "category_scan:${cat.id}",
            "manual"
        )
        if (task.id <= 0) {
            return AiToolResult.error("Failed to create category scan task")
        }
        TaskPoolService.getInstance().notifyTaskAvailable()
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("scope").writeValue("category")
        w.writeName("catid").writeValue(cat.catid)
        w.writeName("category_name").writeValue(cat.name)
        w.writeName("task_id").writeValue(task.id)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    /** 收集单个 url 与 urls 列表，去重并保持顺序（供 lanlu_download_url 使用，tests 可直接验证）。 */
    public static func collectDownloadUrls(single: String, multiple: String): Array<String> {
        let seen = HashSet<String>()
        let out = ArrayList<String>()
        let singleTrim = single.trimAscii()
        if (singleTrim.size > 0) {
            seen.add(singleTrim)
            out.add(singleTrim)
        }
        for (raw in parseStringList(multiple)) {
            let u = raw.trimAscii()
            if (u.size > 0 && !seen.contains(u)) {
                seen.add(u)
                out.add(u)
            }
        }
        out.toArray()
    }

    private static func executeDownloadUrl(argumentsJson: String, userId: Int64): AiToolResult {
        if (userId <= 0) {
            return AiToolResult.error("需要登录后才能执行「从 URL 下载归档」。")
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let url = AiToolRegistry.stringField(args, "url")
        let urlsRaw = AiToolRegistry.stringField(args, "urls")
        let urls = collectDownloadUrls(url, urlsRaw)
        if (urls.size == 0) {
            return AiToolResult.error("Missing required parameter: url")
        }
        for (u in urls) {
            let lowerUrl = u.toAsciiLower()
            if (!(lowerUrl.startsWith("http://") || lowerUrl.startsWith("https://"))) {
                return AiToolResult.error("Invalid url: 仅支持 http:// 或 https:// 开头的 URL（${u}）")
            }
        }
        if (urls.size > 20) {
            return AiToolResult.error("单次最多下载 20 个 URL，本次传入 ${Int64(urls.size)} 个")
        }
        let category = AiToolRegistry.stringField(args, "category")
        if (category.size == 0) {
            return AiToolResult.error("Missing required parameter: category")
        }
        let confirmErr = requireConfirm(args, "从 URL 下载归档")
        if (confirmErr.size > 0) {
            return AiToolResult.error(confirmErr)
        }
        let (okCat, resolved) = AiToolRegistry.resolveCategoryToken(category)
        if (!okCat) {
            return AiToolResult.error("未知分类「" + category + "」。" + AiToolRegistry.availableCategoriesSummary())
        }
        var catId: Int64 = 0
        try { catId = Int64.parse(resolved) } catch (_: Exception) { catId = 0 }
        if (catId <= 0) {
            return AiToolResult.error("Category not found: " + category)
        }
        var catName = category
        match (CategoryDao.getCategoryByInternalId(catId)) {
            case Some(cat) => catName = cat.name
            case None => return AiToolResult.error("Category not found: " + category)
        }
        // 预检所有 URL 的下载插件匹配，任一不匹配则整批不创建任务
        let matchedNamespaces = ArrayList<String>()
        let matchedEnabled = ArrayList<Bool>()
        for (u in urls) {
            match (matchDownloadPluginForUrl(u)) {
                case Some((namespace, enabled)) =>
                    matchedNamespaces.add(namespace)
                    matchedEnabled.add(enabled)
                case None =>
                    return AiToolResult.error("没有匹配的 Download 插件可处理 URL：${u}。请管理员先用 lanlu_plugins(type=\"Download\") 检查或安装合适的下载插件。")
            }
        }
        let createdIds = ArrayList<Int64>()
        let createdMeta = ArrayList<(Int64, String, String, Bool)>()
        let failed = ArrayList<String>()
        var idx = 0
        for (u in urls) {
            let paramsOut = ByteBuffer()
            let pw = JsonWriter(paramsOut)
            pw.startObject()
            pw.writeName("url").writeValue(u)
            pw.writeName("category_id").writeValue(catId.toString())
            pw.writeName("requested_by").writeValue(userId)
            pw.endObject()
            pw.flush()
            let params = String.fromUtf8(readToEnd(paramsOut))
            let task = TaskModel.createTaskWithOptions("文件上传（在线下载）", "download_url", params, 50i32, "", "manual")
            if (task.id <= 0) {
                failed.add(u)
            } else {
                TaskIO.appendLog(task.id, "enqueued download_url url=" + u)
                createdIds.add(task.id)
                createdMeta.add((task.id, u, matchedNamespaces[idx], matchedEnabled[idx]))
            }
            idx += 1
        }
        if (createdIds.size == 0) {
            return AiToolResult.error("Failed to create download task")
        }
        TaskPoolService.getInstance().notifyTaskAvailable()
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("created").writeValue(Int64(createdIds.size))
        w.writeName("category_id").writeValue(catId)
        w.writeName("category_name").writeValue(catName)
        if (createdIds.size == 1) {
            let (onlyId, onlyUrl, _, _) = createdMeta[0]
            w.writeName("task_id").writeValue(onlyId)
            w.writeName("url").writeValue(onlyUrl)
        }
        w.writeName("task_ids").startArray()
        for (id in createdIds) {
            w.writeValue(id)
        }
        w.endArray()
        w.writeName("tasks").startArray()
        for ((taskId, u, pluginNamespace, pluginEnabled) in createdMeta) {
            w.startObject()
            w.writeName("task_id").writeValue(taskId)
            w.writeName("url").writeValue(u)
            w.writeName("plugin_namespace").writeValue(pluginNamespace)
            w.writeName("plugin_enabled").writeValue(pluginEnabled)
            w.endObject()
        }
        w.endArray()
        if (failed.size > 0) {
            w.writeName("failed")
            w.startArray()
            for (u in failed) {
                w.writeValue(u)
            }
            w.endArray()
        }
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    /** 与 DownloadUrlTaskRunner 相同的 URL -> Download 插件匹配规则；禁用的匹配插件在任务运行时会自动启用。 */
    private static func matchDownloadPluginForUrl(url: String): Option<(String, Bool)> {
        let plugins = PluginTaskService.getPluginsByType("Download")
        var disabledMatch: Option<(String, Bool)> = Option.None
        for (plugin in plugins) {
            if (plugin.url_regex.size == 0) {
                continue
            }
            try {
                let regex = Regex(plugin.url_regex)
                match (regex.find(url)) {
                    case Some(_) =>
                        if (plugin.enabled) {
                            return Some((plugin.namespace, true))
                        } else if (disabledMatch.isNone()) {
                            disabledMatch = Some((plugin.namespace, false))
                        }
                    case None => ()
                }
            } catch (_: Exception) {}
        }
        disabledMatch
    }

    // ===== 管理员：智能筛选 =====

    private static func executeSmartFilterCreate(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "创建智能筛选")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let name = AiToolRegistry.stringField(args, "name")
        let query = AiToolRegistry.stringField(args, "query")
        if (name.size == 0) {
            return AiToolResult.error("Missing required parameter: name")
        }
        if (query.size == 0) {
            return AiToolResult.error("Missing required parameter: query")
        }
        if (query.size > 2000) {
            return AiToolResult.error("query is too long (max 2000)")
        }
        let filter = SmartFilterData()
        filter.name = name
        filter.translations = "{}"
        filter.icon = AiToolRegistry.stringField(args, "icon")
        filter.query = query
        filter.sort_by = AiToolRegistry.stringField(args, "sort_by")
        let sortOrder = AiToolRegistry.stringField(args, "sort_order").toAsciiLower()
        filter.sort_order = if (sortOrder == "asc" || sortOrder == "desc") { sortOrder } else { "desc" }
        filter.date_from = AiToolRegistry.stringField(args, "date_from")
        filter.date_to = AiToolRegistry.stringField(args, "date_to")
        filter.newonly = AiToolRegistry.boolField(args, "newonly", false)
        filter.untaggedonly = AiToolRegistry.boolField(args, "untaggedonly", false)
        filter.sort_order_num = Int32(AiToolRegistry.intField(args, "sort_order_num", 0, -1000000, 1000000))
        filter.enabled = AiToolRegistry.boolField(args, "enabled", true)
        match (SmartFilterDao.create(filter)) {
            case Some(id) =>
                let out = ByteBuffer()
                let w = JsonWriter(out)
                w.startObject()
                w.writeName("success").writeValue(true)
                w.writeName("id").writeValue(id)
                w.writeName("name").writeValue(name)
                w.endObject()
                w.flush()
                AiToolResult.ok(String.fromUtf8(readToEnd(out)))
            case None => AiToolResult.error("Failed to create smart filter")
        }
    }

    private static func executeSmartFilterUpdate(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "更新智能筛选")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let idRaw = AiToolRegistry.stringField(args, "id")
        if (idRaw.size == 0) {
            return AiToolResult.error("Missing required parameter: id")
        }
        let id = try { Int64.parse(idRaw) } catch (_: Exception) { 0 }
        if (id <= 0) {
            return AiToolResult.error("Invalid id: ${idRaw}")
        }
        let existingOpt = SmartFilterDao.getById(id)
        if (existingOpt.isNone()) {
            return AiToolResult.error("Smart filter not found: ${idRaw}")
        }
        var existing = SmartFilterData()
        match (existingOpt) {
            case Some(f) => existing = f
            case None => ()
        }
        if (args.contains("name")) {
            let v = AiToolRegistry.stringField(args, "name")
            if (v.size == 0) {
                return AiToolResult.error("name 不能为空")
            }
            existing.name = v
        }
        if (args.contains("query")) {
            let v = AiToolRegistry.stringField(args, "query")
            if (v.size == 0) {
                return AiToolResult.error("query 不能为空")
            }
            if (v.size > 2000) {
                return AiToolResult.error("query is too long (max 2000)")
            }
            existing.query = v
        }
        if (args.contains("icon")) {
            existing.icon = AiToolRegistry.stringField(args, "icon")
        }
        if (args.contains("sort_by")) {
            existing.sort_by = AiToolRegistry.stringField(args, "sort_by")
        }
        if (args.contains("sort_order")) {
            let v = AiToolRegistry.stringField(args, "sort_order").toAsciiLower()
            if (v == "asc" || v == "desc") {
                existing.sort_order = v
            }
        }
        if (args.contains("date_from")) {
            existing.date_from = AiToolRegistry.stringField(args, "date_from")
        }
        if (args.contains("date_to")) {
            existing.date_to = AiToolRegistry.stringField(args, "date_to")
        }
        if (args.contains("newonly")) {
            existing.newonly = AiToolRegistry.boolField(args, "newonly", existing.newonly)
        }
        if (args.contains("untaggedonly")) {
            existing.untaggedonly = AiToolRegistry.boolField(args, "untaggedonly", existing.untaggedonly)
        }
        if (args.contains("sort_order_num")) {
            existing.sort_order_num = Int32(AiToolRegistry.intField(args, "sort_order_num", Int64(existing.sort_order_num), -1000000, 1000000))
        }
        if (args.contains("enabled")) {
            existing.enabled = AiToolRegistry.boolField(args, "enabled", existing.enabled)
        }
        if (existing.name.trimAscii().size == 0 || existing.query.trimAscii().size == 0) {
            return AiToolResult.error("name 与 query 均不能为空")
        }
        if (existing.sort_order.size == 0) {
            existing.sort_order = "desc"
        }
        if (!SmartFilterDao.update(existing)) {
            return AiToolResult.error("Failed to update smart filter: ${id}")
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("id").writeValue(id)
        w.writeName("name").writeValue(existing.name)
        w.writeName("enabled").writeValue(existing.enabled)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executeSmartFilterDelete(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "删除智能筛选")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let idRaw = AiToolRegistry.stringField(args, "id")
        if (idRaw.size == 0) {
            return AiToolResult.error("Missing required parameter: id")
        }
        let id = try { Int64.parse(idRaw) } catch (_: Exception) { 0 }
        if (id <= 0) {
            return AiToolResult.error("Invalid id: ${idRaw}")
        }
        let confirmErr = requireConfirm(args, "删除智能筛选 ${id}")
        if (confirmErr.size > 0) {
            return AiToolResult.error(confirmErr)
        }
        match (SmartFilterDao.getById(id)) {
            case None => return AiToolResult.error("Smart filter not found: ${idRaw}")
            case Some(_) => ()
        }
        if (!SmartFilterDao.delete(id)) {
            return AiToolResult.error("Failed to delete smart filter: ${id}")
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("id").writeValue(id)
        w.writeName("deleted").writeValue(true)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executeSmartFilterToggle(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "切换智能筛选状态")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let idRaw = AiToolRegistry.stringField(args, "id")
        if (idRaw.size == 0) {
            return AiToolResult.error("Missing required parameter: id")
        }
        let id = try { Int64.parse(idRaw) } catch (_: Exception) { 0 }
        if (id <= 0) {
            return AiToolResult.error("Invalid id: ${idRaw}")
        }
        let existingOpt = SmartFilterDao.getById(id)
        if (existingOpt.isNone()) {
            return AiToolResult.error("Smart filter not found: ${idRaw}")
        }
        var existing = SmartFilterData()
        match (existingOpt) {
            case Some(f) => existing = f
            case None => ()
        }
        if (args.contains("enabled")) {
            existing.enabled = AiToolRegistry.boolField(args, "enabled", existing.enabled)
            if (!SmartFilterDao.update(existing)) {
                return AiToolResult.error("Failed to update smart filter: ${id}")
            }
        } else {
            if (!SmartFilterDao.toggleEnabled(id)) {
                return AiToolResult.error("Failed to toggle smart filter: ${id}")
            }
        }
        var enabled = existing.enabled
        match (SmartFilterDao.getById(id)) {
            case Some(f) => enabled = f.enabled
            case None => ()
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("id").writeValue(id)
        w.writeName("enabled").writeValue(enabled)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executeSmartFilterReorder(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "调整智能筛选顺序")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        var orders = ArrayList<(Int64, Int32)>()
        let ordersRaw = AiToolRegistry.stringField(args, "orders")
        if (ordersRaw.size > 0) {
            orders = parseSmartFilterOrders(ordersRaw)
            if (orders.size == 0) {
                return AiToolResult.error("Invalid orders: 需要 [{\"id\": 1, \"sort_order_num\": 0}, ...] 格式")
            }
        } else {
            let idsRaw = AiToolRegistry.stringField(args, "ids")
            if (idsRaw.size > 0) {
                let ids = parseStringList(idsRaw)
                var idx: Int32 = 0
                for (rawId in ids) {
                    let id = parsePositiveInt64(rawId)
                    if (id <= 0) {
                        return AiToolResult.error("Invalid smart filter id: " + rawId)
                    }
                    orders.add((id, idx))
                    idx += 1
                }
            }
        }
        if (orders.size == 0) {
            return AiToolResult.error("Missing required parameter: orders 或 ids")
        }
        if (!SmartFilterDao.batchUpdateSortOrder(orders.toArray())) {
            return AiToolResult.error("Reorder failed")
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("updated").writeValue(Int64(orders.size))
        w.writeName("orders").startArray()
        for ((id, sortOrderNum) in orders) {
            w.startObject()
            w.writeName("id").writeValue(id)
            w.writeName("sort_order_num").writeValue(sortOrderNum)
            w.endObject()
        }
        w.endArray()
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    // ===== 管理员：标签 =====

    private static func executeTagCreate(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "创建标签")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let namespace = AiToolRegistry.stringField(args, "namespace")
        let name = AiToolRegistry.stringField(args, "name")
        if (name.size == 0) {
            return AiToolResult.error("Missing required parameter: name")
        }
        match (TagDao.getByNamespaceName(namespace, name)) {
            case Some(_) => return AiToolResult.error("标签已存在：${namespace}:${name}")
            case None => ()
        }
        let langRaw = AiToolRegistry.stringField(args, "lang")
        let lang = if (langRaw.size > 0) { langRaw } else { "zh" }
        let textRaw = AiToolRegistry.stringField(args, "text")
        let text = if (textRaw.size > 0) { textRaw } else { name }
        let intro = AiToolRegistry.stringField(args, "intro")
        let links = AiToolRegistry.stringField(args, "links")
        let translations = HashMap<String, TagTranslation>()
        translations[lang] = TagTranslation(text, intro)
        let id = TagDao.create(namespace, name, translations, links)
        if (id <= 0) {
            return AiToolResult.error("Failed to create tag（可能已存在）")
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("id").writeValue(id)
        w.writeName("namespace").writeValue(namespace)
        w.writeName("name").writeValue(name)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executeTagUpdate(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "更新标签")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let existingOpt = resolveTagRecord(args)
        if (existingOpt.isNone()) {
            return AiToolResult.error("未找到标签：请提供有效的 id，或 namespace + name。")
        }
        var existing = TagData()
        match (existingOpt) {
            case Some(t) => existing = t
            case None => ()
        }
        let hasText = args.contains("text")
        let hasIntro = args.contains("intro")
        let hasLinks = args.contains("links")
        if (!hasText && !hasIntro && !hasLinks) {
            return AiToolResult.error("至少需要提供 text、intro、links 中的一个字段。")
        }
        let langRaw = AiToolRegistry.stringField(args, "lang")
        let lang = if (langRaw.size > 0) { langRaw } else { "zh" }
        let translations = HashMap<String, TagTranslation>()
        for ((k, v) in existing.translations) {
            translations[k] = TagTranslation(v.text, v.intro)
        }
        if (hasText || hasIntro) {
            var currentText = ""
            var currentIntro = ""
            match (existing.translations.get(lang)) {
                case Some(t) =>
                    currentText = t.text
                    currentIntro = t.intro
                case None => ()
            }
            let nextText = if (hasText) { AiToolRegistry.stringField(args, "text") } else { currentText }
            let nextIntro = if (hasIntro) { AiToolRegistry.stringField(args, "intro") } else { currentIntro }
            translations[lang] = TagTranslation(nextText, nextIntro)
        }
        let links = if (hasLinks) { AiToolRegistry.stringField(args, "links") } else { existing.links }
        if (!TagDao.update(existing.id, translations, links)) {
            return AiToolResult.error("Failed to update tag: ${existing.id}")
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("id").writeValue(existing.id)
        w.writeName("namespace").writeValue(existing.namespace)
        w.writeName("name").writeValue(existing.name)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executeTagDelete(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "删除标签")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let existingOpt = resolveTagRecord(args)
        if (existingOpt.isNone()) {
            return AiToolResult.error("未找到标签：请提供有效的 id，或 namespace + name。")
        }
        var existing = TagData()
        match (existingOpt) {
            case Some(t) => existing = t
            case None => ()
        }
        let confirmErr = requireConfirm(args, "删除标签 ${existing.getFullName()}")
        if (confirmErr.size > 0) {
            return AiToolResult.error(confirmErr)
        }
        if (!TagDao.delete(existing.id)) {
            return AiToolResult.error("Failed to delete tag: ${existing.id}")
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("id").writeValue(existing.id)
        w.writeName("namespace").writeValue(existing.namespace)
        w.writeName("name").writeValue(existing.name)
        w.writeName("deleted").writeValue(true)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    // ===== 公共辅助 =====

    private static func requireAdmin(userId: Int64, action: String): String {
        if (userId <= 0) {
            return "需要登录后才能执行「${action}」。"
        }
        if (!UserDao.isAdmin(userId)) {
            return "仅管理员可以执行「${action}」。"
        }
        ""
    }

    private static func requireConfirm(args: HashMap<String, String>, action: String): String {
        if (!AiToolRegistry.boolField(args, "confirm", false)) {
            return "执行「${action}」前必须先向用户说明影响并取得明确同意，然后在参数中传 confirm=true 再调用。"
        }
        ""
    }

    private static func firstNonEmpty(values: Array<String>): String {
        for (v in values) {
            let trimmed = v.trimAscii()
            if (trimmed.size > 0) {
                return trimmed
            }
        }
        ""
    }

    private static func isSourceArchiveId(id: String): Bool {
        match (SourceRequestResolver.parseFromCompositeId(id)) {
            case Some(_) => true
            case None => false
        }
    }

    private static func metadataUpdatedResult(kind: String, id: String): AiToolResult {
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("target_type").writeValue(kind)
        w.writeName("id").writeValue(id)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    /**
     * 根据参数中存在与否构造元数据 patch JSON（只包含传入字段）。
     */
    private static func buildMetadataPatchJson(args: HashMap<String, String>): (Bool, String) {
        let hasTitle = args.contains("title")
        let hasDescription = args.contains("description")
        let hasTags = args.contains("tags")
        let hasReleaseAt = args.contains("release_at")
        if (!hasTitle && !hasDescription && !hasTags && !hasReleaseAt) {
            return (false, "")
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        if (hasTitle) {
            w.writeName("title").writeValue(AiToolRegistry.stringField(args, "title"))
        }
        if (hasDescription) {
            w.writeName("description").writeValue(AiToolRegistry.stringField(args, "description"))
        }
        if (hasTags) {
            let rawTags = AiToolRegistry.stringField(args, "tags")
            if (rawTags.startsWith("[") && rawTags.endsWith("]")) {
                w.writeName("tags").jsonValue(rawTags)
            } else {
                w.writeName("tags").writeValue(rawTags)
            }
        }
        if (hasReleaseAt) {
            w.writeName("release_at").writeValue(AiToolRegistry.stringField(args, "release_at"))
        }
        let namespace = AiToolRegistry.stringField(args, "metadata_namespace")
        if (namespace.size > 0) {
            w.writeName("metadata_namespace").writeValue(namespace)
        }
        w.endObject()
        w.flush()
        (true, String.fromUtf8(readToEnd(out)))
    }

    private static func resolveCategoryRecord(raw: String): Option<CategoryData> {
        let token = raw.trimAscii()
        if (token.size == 0) {
            return None
        }
        let all = CategoryDao.getAllCategories()
        for (c in all) {
            if (c.catid == token || c.name == token || c.name.toAsciiLower() == token.toAsciiLower()) {
                return Some(c)
            }
        }
        try {
            let id = Int64.parse(token)
            if (id > 0) {
                match (CategoryDao.getCategoryByInternalId(id)) {
                    case Some(c) => return Some(c)
                    case None => ()
                }
            }
        } catch (_: Exception) {}
        None
    }

    private static func resolveTagRecord(args: HashMap<String, String>): Option<TagData> {
        let idRaw = AiToolRegistry.stringField(args, "id")
        if (idRaw.size > 0) {
            try {
                let id = Int64.parse(idRaw)
                if (id > 0) {
                    match (TagDao.getById(id)) {
                        case Some(t) => return Some(t)
                        case None => ()
                    }
                }
            } catch (_: Exception) {}
        }
        let namespace = AiToolRegistry.stringField(args, "namespace")
        let name = AiToolRegistry.stringField(args, "name")
        if (name.size > 0) {
            return TagDao.getByNamespaceName(namespace, name)
        }
        None
    }

    private static func parsePositiveInt64(raw: String): Int64 {
        let trimmed = raw.trimAscii()
        if (trimmed.size == 0) {
            return 0
        }
        try {
            let v = Int64.parse(trimmed)
            if (v > 0) {
                return v
            }
        } catch (_: Exception) {}
        0
    }

    private static func parseSmartFilterOrders(raw: String): ArrayList<(Int64, Int32)> {
        let out = ArrayList<(Int64, Int32)>()
        let trimmed = raw.trimAscii()
        if (!trimmed.startsWith("[")) {
            return out
        }
        try {
            var buf = ByteBuffer()
            unsafe { buf.write(trimmed.rawData()) }
            let r = JsonReader(buf)
            if (r.peek() != Some(BeginArray)) {
                return out
            }
            r.startArray()
            var idx: Int32 = 0
            while (r.peek() != EndArray) {
                if (r.peek() == Some(BeginObject)) {
                    r.startObject()
                    var id: Int64 = 0
                    var sortNum: Int32 = idx
                    while (r.peek() != EndObject) {
                        let n = r.readName()
                        match (n) {
                            case "id" =>
                                id = parsePositiveInt64(r.readValue<String>().trimAscii())
                            case "sort_order_num" =>
                                let s = r.readValue<String>().trimAscii()
                                try { sortNum = Int32.parse(s) } catch (_: Exception) { sortNum = idx }
                            case "sortOrderNum" =>
                                let s = r.readValue<String>().trimAscii()
                                try { sortNum = Int32.parse(s) } catch (_: Exception) { sortNum = idx }
                            case _ => r.skip()
                        }
                    }
                    r.endObject()
                    if (id > 0) {
                        out.add((id, sortNum))
                    }
                } else {
                    r.skip()
                }
                idx += 1
            }
            r.endArray()
        } catch (_: Exception) {
            return ArrayList<(Int64, Int32)>()
        }
        out
    }

    private static func parseStringList(raw: String): Array<String> {
        let trimmed = raw.trimAscii()
        let items = ArrayList<String>()
        if (trimmed.size == 0) {
            return items.toArray()
        }
        if (trimmed.startsWith("[") && trimmed.endsWith("]")) {
            try {
                var buf = ByteBuffer()
                unsafe { buf.write(trimmed.rawData()) }
                let r = JsonReader(buf)
                if (r.peek() == Some(BeginArray)) {
                    r.startArray()
                    while (r.peek() != EndArray) {
                        let v = r.readValue<String>().trimAscii()
                        if (v.size > 0) {
                            items.add(v)
                        }
                    }
                    r.endArray()
                    return items.toArray()
                }
            } catch (_: Exception) {}
            let inner = trimmed[1..trimmed.size - 1]
            for (part in inner.split(",")) {
                var p = part.trimAscii()
                if (p.size >= 2 && p.startsWith("\"") && p.endsWith("\"")) {
                    p = p[1..p.size - 1]
                }
                if (p.size > 0) {
                    items.add(p)
                }
            }
            return items.toArray()
        }
        for (part in trimmed.split(",")) {
            let p = part.trimAscii()
            if (p.size > 0) {
                items.add(p)
            }
        }
        items.toArray()
    }

    private static func tagsArrayJson(tags: Array<String>): String {
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startArray()
        for (t in tags) {
            let trimmed = t.trimAscii()
            if (trimmed.size > 0) {
                w.writeValue(trimmed)
            }
        }
        w.endArray()
        w.flush()
        String.fromUtf8(readToEnd(out))
    }

    private static func normalizedJsonObjectOrArray(raw: String, fallback: String): String {
        let trimmed = raw.trimAscii()
        if (trimmed.startsWith("[") || trimmed.startsWith("{")) {
            return trimmed
        }
        fallback
    }
}
