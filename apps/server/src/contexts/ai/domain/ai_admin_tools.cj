package lanlu.contexts.ai.domain

import std.collection.*
import std.convert.*
import std.fs.*
import std.io.{ByteBuffer, readToEnd}
import stdx.encoding.json.stream.*
import lanlu.contexts.archive.infrastructure.persistence.ArchiveDao
import lanlu.contexts.asset.infrastructure.persistence.{AssetDao, AssetRow}
import lanlu.contexts.metadata.infrastructure.persistence.*
import lanlu.contexts.plugin.application.{PluginTaskService, SourceDirectActionService, SourcePluginExecutionService, SourcePluginService, SourceRequest, SourceRequestResolver}
import lanlu.contexts.system.application.SystemSettingsService
import lanlu.contexts.system.infrastructure.persistence.{SystemSettingData, SystemSettingsDao}
import lanlu.contexts.tag.infrastructure.persistence.TagDao
import lanlu.contexts.task.application.TaskPoolService
import lanlu.contexts.user.infrastructure.persistence.{UserArchiveStatusDao, UserDao, UserFavoriteDao, UserRow, UserTokenDao}
import lanlu.infrastructure.archivehandler.ArchiveHandlerFactory
import lanlu.infrastructure.kv.DerivedCacheUtils
import lanlu.shared.config.{AuthConfig, DatabaseConfig}
import lanlu.shared.utils.{ArchiveUtils, AuthUtils, FileUtils, VolumeArchiveUtils}
import csorm.{Value, vtext, vint, vfloat, vbool, vnull}

/**
 * AI 助手的管理与批量工具：
 * - 归档文件与资产查看/删除（files 权限）
 * - 用户与账号管理（users 权限，管理员）
 * - 系统设置查看/修改/重载（system 权限，管理员，敏感值脱敏且禁止经 AI 修改）
 * - 在线源插件列表/浏览/下载（sources 权限，管理员）
 * - 批量归档操作与批量删除（write 权限；批量删除需管理员 + confirm）
 *
 * 所有破坏性操作都要求 confirm=true，且描述中要求模型先向用户说明影响并取得明确同意。
 */
public class AiAdminTools {

    public static func register(reg: AiToolRegistry): Unit {
        // 文件与资产
        reg.register(archiveFilesTool())
        reg.register(archiveAssetsTool())
        reg.register(deleteArchiveAssetTool())
        // 用户与账号
        reg.register(usersTool())
        reg.register(userCreateTool())
        reg.register(userUpdateRoleTool())
        reg.register(userDeleteTool())
        reg.register(userResetPasswordTool())
        // 系统设置
        reg.register(systemSettingsTool())
        reg.register(updateSystemSettingTool())
        reg.register(updateSystemSettingsBatchTool())
        reg.register(reloadSystemSettingsTool())
        reg.register(dbExplainTool())
        // 在线源
        reg.register(sourcePluginsTool())
        reg.register(sourceBrowseTool())
        reg.register(sourceDownloadTool())
        // 批量归档
        reg.register(batchArchiveActionTool())
        reg.register(batchDeleteArchivesTool())
    }

    // ===== 工具声明 =====

    private static func archiveFilesTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"arcid\":{\"type\":\"string\",\"description\":\"本地归档 arcid\"},\"offset\":{\"type\":\"integer\",\"description\":\"起始偏移，默认 0\"},\"count\":{\"type\":\"integer\",\"description\":\"返回条数，1-200，默认 50\"},\"images_only\":{\"type\":\"boolean\",\"description\":\"仅返回图片页面，默认 true\"},\"include_hidden\":{\"type\":\"boolean\",\"description\":\"是否包含被隐藏的条目，默认 false\"}},\"required\":[\"arcid\"]}"
        AiToolSpec(
            "lanlu_archive_files",
            "列出本地归档内的文件/页面清单：路径、标题、类型（image/video/audio/html/other）、缩略图资产 ID、附件、排序索引与隐藏标记；支持分页与 images_only。用于查看归档包含哪些文件、排查缺页或查找资产。在线源归档不支持。",
            schema,
            { argumentsJson, userId => executeArchiveFiles(argumentsJson, userId) }
        )
    }

    private static func archiveAssetsTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"arcid\":{\"type\":\"string\",\"description\":\"本地归档 arcid\"}},\"required\":[\"arcid\"]}"
        AiToolSpec(
            "lanlu_archive_assets",
            "列出本地归档关联的资产：元数据槽位资产（cover/backdrop/clearlogo 等）、每页缩略图与附件。返回 asset_id、角色/槽位、文件名、内容类型、大小、磁盘文件是否存在。用于检查封面/缩略图资产或定位要删除的资产。在线源归档不支持。",
            schema,
            { argumentsJson, userId => executeArchiveAssets(argumentsJson, userId) }
        )
    }

    private static func deleteArchiveAssetTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"asset_id\":{\"type\":\"integer\",\"description\":\"要删除的资产 ID（可由 lanlu_archive_assets 或 lanlu_archive_detail 获取）\"},\"confirm\":{\"type\":\"boolean\",\"description\":\"必须为 true，表示已向用户说明会解除资产引用并删除资产文件与记录并取得确认\"}},\"required\":[\"asset_id\",\"confirm\"]}"
        AiToolSpec(
            "lanlu_delete_archive_asset",
            "【管理员】删除资产记录与磁盘文件：会先解除元数据（封面/页面缩略图/附件）、归档/合集/分类封面、标签图标、用户头像对该资产的引用，操作不可恢复。调用前必须先向用户说明影响并取得明确同意，调用时传 confirm=true。",
            schema,
            { argumentsJson, userId => executeDeleteArchiveAsset(argumentsJson, userId) }
        )
    }

    private static func usersTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"query\":{\"type\":\"string\",\"description\":\"按用户名子串过滤，可选\"}},\"required\":[]}"
        AiToolSpec(
            "lanlu_users",
            "【管理员】列出系统用户（id、用户名、是否管理员、头像资产 ID、创建时间）；不会返回密码哈希等敏感字段。支持按用户名子串过滤。",
            schema,
            { argumentsJson, userId => executeUsers(argumentsJson, userId) }
        )
    }

    private static func userCreateTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"username\":{\"type\":\"string\",\"description\":\"用户名，3-64 字符\"},\"password\":{\"type\":\"string\",\"description\":\"初始密码，6-256 字符；省略则自动生成 16 位随机密码并仅在本次结果中返回\"},\"is_admin\":{\"type\":\"boolean\",\"description\":\"是否设为管理员，默认 false\"}},\"required\":[\"username\"]}"
        AiToolSpec(
            "lanlu_user_create",
            "【管理员】创建新用户。可指定初始密码；省略时自动生成随机初始密码并在结果中返回一次。",
            schema,
            { argumentsJson, userId => executeUserCreate(argumentsJson, userId) }
        )
    }

    private static func userUpdateRoleTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"user\":{\"type\":\"string\",\"description\":\"目标用户 ID 或用户名\"},\"is_admin\":{\"type\":\"boolean\",\"description\":\"true 设为管理员，false 取消管理员\"}},\"required\":[\"user\",\"is_admin\"]}"
        AiToolSpec(
            "lanlu_user_update_role",
            "【管理员】设置用户的角色（管理员/普通用户）。系统会保护最后一个管理员，不允许将其降级。",
            schema,
            { argumentsJson, userId => executeUserUpdateRole(argumentsJson, userId) }
        )
    }

    private static func userDeleteTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"user\":{\"type\":\"string\",\"description\":\"目标用户 ID 或用户名\"},\"confirm\":{\"type\":\"boolean\",\"description\":\"必须为 true，表示已向用户说明会删除该用户及其个人数据并取得确认\"}},\"required\":[\"user\",\"confirm\"]}"
        AiToolSpec(
            "lanlu_user_delete",
            "【管理员】删除用户账号及其个人数据（收藏/进度等），不可恢复。不能删除当前登录账号，也不能删除最后一个管理员。调用前必须先向用户说明影响并取得明确同意，调用时传 confirm=true。",
            schema,
            { argumentsJson, userId => executeUserDelete(argumentsJson, userId) }
        )
    }

    private static func userResetPasswordTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"user\":{\"type\":\"string\",\"description\":\"目标用户 ID 或用户名\"},\"new_password\":{\"type\":\"string\",\"description\":\"新密码，6-256 字符；省略则自动生成 16 位随机密码并仅在本次结果中返回\"},\"confirm\":{\"type\":\"boolean\",\"description\":\"必须为 true，表示已向用户说明会重置该用户密码并注销其登录会话并取得确认\"}},\"required\":[\"user\",\"confirm\"]}"
        AiToolSpec(
            "lanlu_user_reset_password",
            "【管理员】重置指定用户的密码，并注销该用户所有登录会话（session）。重置后请把新密码安全告知用户。调用前必须先向用户说明影响并取得明确同意，调用时传 confirm=true。",
            schema,
            { argumentsJson, userId => executeUserResetPassword(argumentsJson, userId) }
        )
    }

    private static func systemSettingsTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"key\":{\"type\":\"string\",\"description\":\"按设置键精确查询，可选\"},\"category\":{\"type\":\"string\",\"description\":\"按分类过滤（storage/webui/plugins/performance/server/ssl/ai），可选\"}},\"required\":[]}"
        AiToolSpec(
            "lanlu_system_settings",
            "【管理员】查看系统设置（键、值、值类型、分类、说明、是否脱敏与 restart_required）。API Key、密码、密钥等敏感或加密设置的值一律脱敏为 ***，不会返回明文；restart_required=true 表示需要重启进程后生效。",
            schema,
            { argumentsJson, userId => executeSystemSettings(argumentsJson, userId) }
        )
    }

    private static func updateSystemSettingTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"key\":{\"type\":\"string\",\"description\":\"要修改的设置键（必须是已存在的设置）\"},\"value\":{\"type\":\"string\",\"description\":\"新值（整数/布尔按设置值类型校验并规范化）\"},\"confirm\":{\"type\":\"boolean\",\"description\":\"必须为 true，表示已向用户说明修改该设置的影响并取得确认\"}},\"required\":[\"key\",\"confirm\"]}"
        AiToolSpec(
            "lanlu_update_system_setting",
            "【管理员】修改单个非敏感系统设置。敏感/加密设置（如 AI_API_KEY）禁止通过 AI 修改，请到系统设置页面操作。修改前必须先向用户说明影响并取得明确同意，调用时传 confirm=true。结果中的 restart_required=true 表示需重启服务进程才生效。",
            schema,
            { argumentsJson, userId => executeUpdateSystemSetting(argumentsJson, userId) }
        )
    }

    private static func updateSystemSettingsBatchTool(): AiToolSpec {
        let schema = #"{"type":"object","properties":{"settings":{"type":"object","additionalProperties":{"type":"string"},"description":"要批量修改的键值对象，例如 {\"SERVER_MOTD\":\"新公告\",\"MAX_CONCURRENT_JOBS\":\"4\"}；值可为字符串、数字或布尔"},"confirm":{"type":"boolean","description":"必须为 true，表示已向用户说明批量修改这些设置的影响并取得确认"}},"required":["settings","confirm"]}"#
        AiToolSpec(
            "lanlu_update_system_settings",
            "【管理员】批量修改多个非敏感系统设置（1-30 项）：先校验全部键存在、非敏感/非加密且值类型合法，任一项不合法则整批不写入；全部通过后一次提交并失效相关缓存。修改前必须先向用户说明影响并取得明确同意，调用时传 confirm=true。结果会标明需要重启进程才能生效的键（restart_required）。敏感/加密设置禁止经 AI 修改。",
            schema,
            { argumentsJson, userId => executeUpdateSystemSettings(argumentsJson, userId) }
        )
    }

    private static func reloadSystemSettingsTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{},\"required\":[]}"
        AiToolSpec(
            "lanlu_reload_system_settings",
            "【管理员】重新加载系统设置缓存。修改设置后若需立即生效可调用。",
            schema,
            { argumentsJson, userId => executeReloadSystemSettings(argumentsJson, userId) }
        )
    }

    private static func dbExplainTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"sql\":{\"type\":\"string\",\"description\":\"单条只读 SELECT 或 WITH 查询（不允许分号、注释与危险函数）\"},\"analyze\":{\"type\":\"boolean\",\"description\":\"true 执行 EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) 会实际运行查询（5 秒事务超时）；默认 false 仅生成计划\"},\"limit\":{\"type\":\"integer\",\"description\":\"强制包裹的 LIMIT 条数，1-5000，默认 200\"},\"params\":{\"type\":\"array\",\"items\":{},\"description\":\"绑定参数数组（按 $1/$2 顺序），可选\"}},\"required\":[\"sql\"]}"
        AiToolSpec(
            "lanlu_db_explain",
            "【管理员】对只读 SQL 执行 PostgreSQL EXPLAIN 计划诊断：仅允许单条 SELECT/WITH，拒绝分号、SQL 注释与 pg_sleep/pg_read_file/dblink 等危险函数；无论原 SQL 是否带 LIMIT，都会被强制包裹 SELECT * FROM (...) AS _explain_sub LIMIT N；analyze=true 会在事务内设置 5 秒 statement_timeout 后实际执行并返回 ANALYZE/BUFFERS JSON 计划。",
            schema,
            { argumentsJson, userId => executeDbExplain(argumentsJson, userId) }
        )
    }

    private static func sourcePluginsTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{},\"required\":[]}"
        AiToolSpec(
            "lanlu_source_plugins",
            "【管理员】列出已安装的在线源（Source 类型）插件：namespace、名称、版本、简介、作者、启用状态与标签。在线源浏览/下载前先用它确认 namespace 与启用状态。",
            schema,
            { argumentsJson, userId => executeSourcePlugins(argumentsJson, userId) }
        )
    }

    private static func sourceBrowseTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"namespace\":{\"type\":\"string\",\"description\":\"在线源插件命名空间\"},\"action\":{\"type\":\"string\",\"enum\":[\"source_home\",\"source_search\",\"source_filters\"],\"description\":\"浏览动作：source_home 首页 / source_search 搜索 / source_filters 过滤器列表\"},\"params\":{\"type\":\"string\",\"description\":\"传给插件的 JSON 参数对象字符串（字段由插件契约决定，例如 {\\\"query\\\":\\\"关键词\\\"}），可选\"},\"query\":{\"type\":\"string\",\"description\":\"搜索关键词的便捷参数，会写入 params.query，可选\"},\"remote_id\":{\"type\":\"string\",\"description\":\"在线源条目 ID，会写入 params.remote_id，可选\"}},\"required\":[\"namespace\",\"action\"]}"
        AiToolSpec(
            "lanlu_source_browse",
            "【管理员】执行在线源插件的浏览类动作（source_home/source_search/source_filters），直接返回插件的 JSON 结果。params 为传给插件的 JSON 参数对象（字段以插件契约为准）。",
            schema,
            { argumentsJson, userId => executeSourceBrowse(argumentsJson, userId) }
        )
    }

    private static func sourceDownloadTool(): AiToolSpec {
        let schema = #"{"type":"object","properties":{"namespace":{"type":"string","description":"在线源插件命名空间"},"remote_id":{"type":"string","description":"单个在线源条目 ID（与 remote_ids 至少提供一个）"},"remote_ids":{"type":"array","items":{"type":"string"},"description":"批量在线源条目 ID 列表（最多 20 个，自动去重，与 remote_id 合并）"},"category":{"type":"string","description":"目标分类：分类名称、catid 或内部 ID"},"kind":{"type":"string","enum":["archive","tankoubon"],"description":"条目类型，默认 archive"}},"required":["namespace","category"]}"#
        AiToolSpec(
            "lanlu_source_download",
            "【管理员】创建在线源归档/合集的下载任务（写入指定分类），支持单个 remote_id 或批量 remote_ids（最多 20 个）：先校验插件启用、分类与 kind，全部通过后逐个创建任务，返回 task_id/task_ids 与 tasks 列表；可用 lanlu_tasks 或 lanlu_download_status 查看任务进度与结果。",
            schema,
            { argumentsJson, userId => executeSourceDownload(argumentsJson, userId) }
        )
    }

    private static func batchArchiveActionTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"arcids\":{\"type\":\"string\",\"description\":\"本地归档 arcid 列表：JSON 字符串数组或逗号分隔字符串，最多 20 条\"},\"action\":{\"type\":\"string\",\"enum\":[\"favorite\",\"unfavorite\",\"read\",\"unread\",\"set_tags\"],\"description\":\"批量动作：favorite 收藏 / unfavorite 取消收藏 / read 标记已读 / unread 标记未读 / set_tags 覆盖标签\"},\"tags\":{\"type\":\"string\",\"description\":\"action=set_tags 时的新标签列表（JSON 字符串数组或逗号分隔，传空字符串清空标签）\"}},\"required\":[\"arcids\",\"action\"]}"
        AiToolSpec(
            "lanlu_batch_archive_action",
            "批量操作当前用户的本地归档（最多 20 条）：收藏、取消收藏、标记已读/未读、覆盖标签。返回成功数量与每条失败原因。很少量操作可继续使用单条工具。",
            schema,
            { argumentsJson, userId => executeBatchArchiveAction(argumentsJson, userId) }
        )
    }

    private static func batchDeleteArchivesTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"arcids\":{\"type\":\"string\",\"description\":\"本地归档 arcid 列表：JSON 字符串数组或逗号分隔字符串，最多 20 条\"},\"confirm\":{\"type\":\"boolean\",\"description\":\"必须为 true，表示已向用户说明会删除这些归档记录、资产与磁盘文件并取得确认\"}},\"required\":[\"arcids\",\"confirm\"]}"
        AiToolSpec(
            "lanlu_batch_delete_archives",
            "【管理员】批量删除本地归档（最多 20 条）：每条都会删除数据库记录、标签/元数据/资产并删除磁盘文件，操作不可恢复。调用前必须先向用户说明影响并取得明确同意，调用时传 confirm=true。",
            schema,
            { argumentsJson, userId => executeBatchDeleteArchives(argumentsJson, userId) }
        )
    }

    // ===== 文件与资产 =====

    private static func executeArchiveFiles(argumentsJson: String, userId: Int64): AiToolResult {
        let loginErr = requireLogin(userId, "查看归档文件")
        if (loginErr.size > 0) {
            return AiToolResult.error(loginErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let arcid = firstNonEmpty([AiToolRegistry.stringField(args, "arcid"), AiToolRegistry.stringField(args, "id")])
        if (arcid.size == 0) {
            return AiToolResult.error("Missing required parameter: arcid")
        }
        if (isSourceArchiveId(arcid)) {
            return AiToolResult.error("在线源归档不支持文件清单查询：${arcid}")
        }
        let archive = ArchiveDao.getArchiveById(arcid)
        if (archive.id.size == 0) {
            return AiToolResult.error("Archive not found: ${arcid}")
        }
        let basePath = ArchiveDao.getArchiveScanPathByArcid(archive.id)
        if (basePath.size == 0) {
            return AiToolResult.error("无法解析归档所在分类路径：${arcid}")
        }
        let fullPath = if (archive.relative_path.size > 0) {
            "${basePath}/${archive.relative_path}/${archive.filename}"
        } else {
            "${basePath}/${archive.filename}"
        }
        let actualPath = FileUtils.resolvePath(fullPath)
        if (!exists(Path(actualPath))) {
            return AiToolResult.error("归档文件不存在：${actualPath}")
        }

        var entries: Array<(String, String)> = []
        try {
            let handler = ArchiveHandlerFactory.getInstance().getHandlerByType(archive.archive_type)
            entries = handler.listEntriesWithTitle(actualPath)
        } catch (e: Exception) {
            return AiToolResult.error("读取归档文件列表失败：${e.message}")
        }

        let imagesOnly = AiToolRegistry.boolField(args, "images_only", true)
        let includeHidden = AiToolRegistry.boolField(args, "include_hidden", false)
        let offset = AiToolRegistry.intField(args, "offset", 0, 0, 1000000)
        let count = AiToolRegistry.intField(args, "count", 50, 1, 200)

        let pageMetadata = MetadataDao.listPageMetadata(arcid, includeAttachments: true)
        var metaByPath = HashMap<String, PageMetadataData>()
        var metaByPage = HashMap<Int32, PageMetadataData>()
        for (meta in pageMetadata) {
            let pathKey = meta.entry_path.trimAscii()
            if (pathKey.size > 0 && !metaByPath.contains(pathKey)) {
                metaByPath[pathKey] = meta
            }
            if (meta.page_number > 0 && !metaByPage.contains(meta.page_number)) {
                metaByPage[meta.page_number] = meta
            }
        }

        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("arcid").writeValue(archive.id)
        w.writeName("title").writeValue(archive.title)
        w.writeName("archive_type").writeValue(archive.archive_type)
        w.writeName("total_entries").writeValue(Int64(entries.size))
        w.writeName("offset").writeValue(offset)
        w.writeName("count").writeValue(count)
        w.writeName("images_only").writeValue(imagesOnly)
        w.writeName("include_hidden").writeValue(includeHidden)
        w.writeName("entries").startArray()
        var emitted: Int64 = 0
        var matched: Int64 = 0
        for (i in 0..entries.size) {
            let href = entries[i][0]
            let rawTitle = entries[i][1]
            let pageNumber = Int32(i + 1)
            var metaOpt: Option<PageMetadataData> = Option<PageMetadataData>.None
            match (metaByPath.get(href.trimAscii())) {
                case Some(meta) => metaOpt = Option<PageMetadataData>.Some(meta)
                case None =>
                    match (metaByPage.get(pageNumber)) {
                        case Some(meta) => metaOpt = Option<PageMetadataData>.Some(meta)
                        case None => ()
                    }
            }
            var title = rawTitle
            var hidden = false
            var sortIndex: Int32 = 0
            var thumbAssetId: Int64 = 0
            var attachmentCount: Int64 = 0
            match (metaOpt) {
                case Some(meta) =>
                    if (meta.title.trimAscii().size > 0) {
                        title = meta.title
                    }
                    hidden = meta.hidden_in_files
                    sortIndex = meta.sort_index
                    thumbAssetId = meta.thumb_asset_id
                    attachmentCount = Int64(meta.attachments.size)
                case None => ()
            }
            if (hidden && !includeHidden) {
                continue
            }
            let fileType = resolveEntryType(href)
            if (imagesOnly && fileType != "image") {
                continue
            }
            matched += 1
            if (matched <= offset) {
                continue
            }
            if (emitted >= count) {
                continue
            }
            emitted += 1
            w.startObject()
            w.writeName("page_number").writeValue(pageNumber)
            w.writeName("path").writeValue(href)
            w.writeName("title").writeValue(title)
            w.writeName("file_type").writeValue(fileType)
            w.writeName("hidden").writeValue(hidden)
            w.writeName("sort_index").writeValue(sortIndex)
            w.writeName("thumb_asset_id").writeValue(thumbAssetId)
            w.writeName("attachment_count").writeValue(attachmentCount)
            w.endObject()
        }
        w.endArray()
        w.writeName("matched").writeValue(matched)
        w.writeName("returned").writeValue(emitted)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func resolveEntryType(path: String): String {
        if (ArchiveUtils.isImageFile(path)) {
            return "image"
        }
        if (ArchiveUtils.isVideoFile(path)) {
            return "video"
        }
        if (ArchiveUtils.isAudioFile(path)) {
            return "audio"
        }
        let lower = path.toAsciiLower()
        if (lower.endsWith(".html") || lower.endsWith(".htm") || lower.endsWith(".xhtml")) {
            return "html"
        }
        "other"
    }

    private static func executeArchiveAssets(argumentsJson: String, userId: Int64): AiToolResult {
        let loginErr = requireLogin(userId, "查看归档资产")
        if (loginErr.size > 0) {
            return AiToolResult.error(loginErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let arcid = firstNonEmpty([AiToolRegistry.stringField(args, "arcid"), AiToolRegistry.stringField(args, "id")])
        if (arcid.size == 0) {
            return AiToolResult.error("Missing required parameter: arcid")
        }
        if (isSourceArchiveId(arcid)) {
            return AiToolResult.error("在线源归档不支持资产清单查询：${arcid}")
        }
        let archive = ArchiveDao.getArchiveById(arcid)
        if (archive.id.size == 0) {
            return AiToolResult.error("Archive not found: ${arcid}")
        }

        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("arcid").writeValue(archive.id)
        w.writeName("title").writeValue(archive.title)
        w.writeName("assets").startArray()
        var total: Int64 = 0
        let seen = HashSet<Int64>()

        match (MetadataDao.getMetadataObject("archive", arcid)) {
            case Some(metadata) =>
                for (asset in metadata.assets) {
                    if (asset.asset_id > 0 && !seen.contains(asset.asset_id)) {
                        seen.add(asset.asset_id)
                        total += 1
                        writeAssetEntry(w, asset.asset_id, "metadata_slot", asset.slot, 0)
                    }
                }
            case None => ()
        }
        let coverAssetId = ArchiveDao.getCoverAssetId(arcid)
        if (coverAssetId > 0 && !seen.contains(coverAssetId)) {
            seen.add(coverAssetId)
            total += 1
            writeAssetEntry(w, coverAssetId, "archive_cover", "cover", 0)
        }
        for (page in MetadataDao.listPageMetadata(arcid, includeAttachments: true)) {
            if (page.thumb_asset_id > 0 && !seen.contains(page.thumb_asset_id)) {
                seen.add(page.thumb_asset_id)
                total += 1
                writeAssetEntry(w, page.thumb_asset_id, "page_thumb", page.entry_path, Int64(page.page_number))
            }
            for (att in page.attachments) {
                if (att.asset_id > 0 && !seen.contains(att.asset_id)) {
                    seen.add(att.asset_id)
                    total += 1
                    writeAssetEntry(w, att.asset_id, "page_attachment:" + att.slot, page.entry_path, Int64(page.page_number))
                }
            }
        }
        w.endArray()
        w.writeName("count").writeValue(total)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func writeAssetEntry(
        w: JsonWriter,
        assetId: Int64,
        role: String,
        detail: String,
        pageNumber: Int64
    ): Unit {
        let row = AssetDao.getById(assetId)
        let existsOnDisk = assetFileExists(row)
        w.startObject()
        w.writeName("asset_id").writeValue(assetId)
        w.writeName("role").writeValue(role)
        w.writeName("detail").writeValue(detail)
        if (pageNumber > 0) {
            w.writeName("page_number").writeValue(pageNumber)
        }
        w.writeName("record_found").writeValue(row.id > 0)
        if (row.id > 0) {
            w.writeName("kind").writeValue(row.kind)
            w.writeName("file_name").writeValue(row.originalFilename)
            w.writeName("content_type").writeValue(row.contentType)
            w.writeName("file_ext").writeValue(row.fileExt)
            w.writeName("byte_size").writeValue(row.byteSize)
            w.writeName("created_at").writeValue(row.createdAt)
        }
        w.writeName("file_exists").writeValue(existsOnDisk)
        w.endObject()
    }

    private static func assetFileExists(row: AssetRow): Bool {
        if (row.id <= 0) {
            return false
        }
        let ext = if (row.fileExt.trimAscii().size > 0) {
            row.fileExt.trimAscii()
        } else {
            "bin"
        }
        let path = FileUtils.joinPath(SystemSettingsService.getPath("ASSET_PATH"), "${row.id}.${ext}")
        exists(Path(path))
    }

    private static func executeDeleteArchiveAsset(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "删除资产")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let assetId = parsePositiveInt64(firstNonEmpty([AiToolRegistry.stringField(args, "asset_id"), AiToolRegistry.stringField(args, "id")]))
        if (assetId <= 0) {
            return AiToolResult.error("Missing or invalid required parameter: asset_id")
        }
        let confirmErr = requireConfirm(args, "删除资产 ${assetId}")
        if (confirmErr.size > 0) {
            return AiToolResult.error(confirmErr)
        }
        let row = AssetDao.getById(assetId)
        if (row.id <= 0) {
            return AiToolResult.error("Asset not found: ${assetId}")
        }
        let detached = AssetDao.detachReferences(assetId)
        if (detached < 0) {
            return AiToolResult.error("解除资产引用失败，已中止删除：${assetId}")
        }
        let _ = DerivedCacheUtils.bumpArchiveAssetsRawVersion("ai:delete_archive_asset:${assetId}")
        let ext = if (row.fileExt.trimAscii().size > 0) {
            row.fileExt.trimAscii()
        } else {
            "bin"
        }
        let filePath = FileUtils.joinPath(SystemSettingsService.getPath("ASSET_PATH"), "${assetId}.${ext}")
        var fileRemoved = false
        try {
            if (exists(Path(filePath))) {
                remove(Path(filePath))
                fileRemoved = true
            }
        } catch (_: Exception) {}
        if (!AssetDao.deleteById(assetId)) {
            return AiToolResult.error("删除资产记录失败：${assetId}")
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("asset_id").writeValue(assetId)
        w.writeName("detached_references").writeValue(detached)
        w.writeName("file_removed").writeValue(fileRemoved)
        w.writeName("deleted").writeValue(true)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    // ===== 用户与账号 =====

    private static func executeUsers(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "查看用户列表")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let query = AiToolRegistry.stringField(args, "query").toAsciiLower()
        let users = UserDao.listAllUsers()
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("users").startArray()
        var matched: Int64 = 0
        for (u in users) {
            if (query.size > 0 && !u.username.toAsciiLower().contains(query)) {
                continue
            }
            matched += 1
            w.startObject()
            w.writeName("id").writeValue(u.id)
            w.writeName("username").writeValue(u.username)
            w.writeName("is_admin").writeValue(u.isAdmin)
            w.writeName("avatar_asset_id").writeValue(u.avatarAssetId)
            w.writeName("created_at").writeValue(u.createdAt)
            w.endObject()
        }
        w.endArray()
        w.writeName("total").writeValue(Int64(users.size))
        w.writeName("matched").writeValue(matched)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executeUserCreate(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "创建用户")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let username = AiToolRegistry.stringField(args, "username")
        if (username.size < 3 || username.size > 64) {
            return AiToolResult.error("用户名长度必须为 3-64 个字符")
        }
        let existing = UserDao.getByUsername(username)
        if (existing.id > 0) {
            return AiToolResult.error("用户名已存在：${username}")
        }
        var password = AiToolRegistry.stringField(args, "password")
        var generated = false
        if (password.size == 0) {
            password = AuthUtils.generateTokenHex(bytesLen: 8)
            generated = true
        }
        if (password.size < 6 || password.size > 256) {
            return AiToolResult.error("密码长度必须为 6-256 个字符")
        }
        let isAdmin = AiToolRegistry.boolField(args, "is_admin", false)
        match (UserDao.createUser(username, password, AuthConfig.tokenPepper, isAdmin)) {
            case Some(newId) =>
                let row = UserDao.getById(newId)
                let out = ByteBuffer()
                let w = JsonWriter(out)
                w.startObject()
                w.writeName("success").writeValue(true)
                w.writeName("id").writeValue(row.id)
                w.writeName("username").writeValue(row.username)
                w.writeName("is_admin").writeValue(row.isAdmin)
                w.writeName("created_at").writeValue(row.createdAt)
                if (generated) {
                    w.writeName("generated_password").writeValue(password)
                }
                w.endObject()
                w.flush()
                AiToolResult.ok(String.fromUtf8(readToEnd(out)))
            case None =>
                AiToolResult.error("创建用户失败（用户名可能已存在或参数不合法）")
        }
    }

    private static func executeUserUpdateRole(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "修改用户角色")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let rawUser = firstNonEmpty([
            AiToolRegistry.stringField(args, "user"),
            AiToolRegistry.stringField(args, "user_id"),
            AiToolRegistry.stringField(args, "username"),
            AiToolRegistry.stringField(args, "id")
        ])
        if (rawUser.size == 0) {
            return AiToolResult.error("Missing required parameter: user（用户 ID 或用户名）")
        }
        if (!args.contains("is_admin")) {
            return AiToolResult.error("Missing required parameter: is_admin")
        }
        let target = resolveUserRow(rawUser)
        if (target.id <= 0) {
            return AiToolResult.error("User not found: ${rawUser}")
        }
        let isAdmin = AiToolRegistry.boolField(args, "is_admin", false)
        let guardResult = UserDao.updateUserRoleGuarded(target.id, isAdmin)
        match (guardResult) {
            case 1 =>
                let out = ByteBuffer()
                let w = JsonWriter(out)
                w.startObject()
                w.writeName("success").writeValue(true)
                w.writeName("id").writeValue(target.id)
                w.writeName("username").writeValue(target.username)
                w.writeName("is_admin").writeValue(isAdmin)
                w.endObject()
                w.flush()
                AiToolResult.ok(String.fromUtf8(readToEnd(out)))
            case 2 => AiToolResult.error("不能把最后一个管理员降级为普通用户")
            case _ => AiToolResult.error("User not found: ${rawUser}")
        }
    }

    private static func executeUserDelete(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "删除用户")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let rawUser = firstNonEmpty([
            AiToolRegistry.stringField(args, "user"),
            AiToolRegistry.stringField(args, "user_id"),
            AiToolRegistry.stringField(args, "username"),
            AiToolRegistry.stringField(args, "id")
        ])
        if (rawUser.size == 0) {
            return AiToolResult.error("Missing required parameter: user（用户 ID 或用户名）")
        }
        let confirmErr = requireConfirm(args, "删除用户 ${rawUser}")
        if (confirmErr.size > 0) {
            return AiToolResult.error(confirmErr)
        }
        let target = resolveUserRow(rawUser)
        if (target.id <= 0) {
            return AiToolResult.error("User not found: ${rawUser}")
        }
        if (target.id == userId) {
            return AiToolResult.error("不能删除当前登录账号")
        }
        let guardResult = UserDao.deleteUserGuarded(target.id, userId)
        match (guardResult) {
            case 1 =>
                let out = ByteBuffer()
                let w = JsonWriter(out)
                w.startObject()
                w.writeName("success").writeValue(true)
                w.writeName("id").writeValue(target.id)
                w.writeName("username").writeValue(target.username)
                w.writeName("deleted").writeValue(true)
                w.endObject()
                w.flush()
                AiToolResult.ok(String.fromUtf8(readToEnd(out)))
            case 2 => AiToolResult.error("不能删除最后一个管理员或当前登录账号")
            case _ => AiToolResult.error("User not found: ${rawUser}")
        }
    }

    private static func executeUserResetPassword(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "重置用户密码")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let rawUser = firstNonEmpty([
            AiToolRegistry.stringField(args, "user"),
            AiToolRegistry.stringField(args, "user_id"),
            AiToolRegistry.stringField(args, "username"),
            AiToolRegistry.stringField(args, "id")
        ])
        if (rawUser.size == 0) {
            return AiToolResult.error("Missing required parameter: user（用户 ID 或用户名）")
        }
        let confirmErr = requireConfirm(args, "重置用户 ${rawUser} 的密码")
        if (confirmErr.size > 0) {
            return AiToolResult.error(confirmErr)
        }
        let target = resolveUserRow(rawUser)
        if (target.id <= 0) {
            return AiToolResult.error("User not found: ${rawUser}")
        }
        var newPassword = firstNonEmpty([AiToolRegistry.stringField(args, "new_password"), AiToolRegistry.stringField(args, "password")])
        var generated = false
        if (newPassword.size == 0) {
            newPassword = AuthUtils.generateTokenHex(bytesLen: 8)
            generated = true
        }
        if (newPassword.size < 6 || newPassword.size > 256) {
            return AiToolResult.error("新密码长度必须为 6-256 个字符")
        }
        if (!UserDao.resetUserPassword(target.id, newPassword, AuthConfig.tokenPepper)) {
            return AiToolResult.error("重置密码失败：User not found or invalid: ${rawUser}")
        }
        let _ = UserTokenDao.revokeAllByUserAndType(target.id, "session")
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("id").writeValue(target.id)
        w.writeName("username").writeValue(target.username)
        w.writeName("password_reset").writeValue(true)
        if (generated) {
            w.writeName("generated_password").writeValue(newPassword)
        }
        w.writeName("sessions_revoked").writeValue(true)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func resolveUserRow(raw: String): UserRow {
        let token = raw.trimAscii()
        if (token.size == 0) {
            return UserRow()
        }
        let parsed = parsePositiveInt64(token)
        if (parsed > 0) {
            let row = UserDao.getById(parsed)
            if (row.id > 0) {
                return row
            }
        }
        UserDao.getByUsername(token)
    }

    // ===== 系统设置 =====

    private static func executeSystemSettings(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "查看系统设置")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let keyFilter = AiToolRegistry.stringField(args, "key").toAsciiLower()
        let categoryFilter = AiToolRegistry.stringField(args, "category").toAsciiLower()
        let settings = SystemSettingsService.filterVisibleSettings(SystemSettingsDao.getAllSettings())
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("settings").startArray()
        var matched: Int64 = 0
        for (setting in settings) {
            if (keyFilter.size > 0 && setting.key.toAsciiLower() != keyFilter) {
                continue
            }
            if (categoryFilter.size > 0 && setting.category.toAsciiLower() != categoryFilter) {
                continue
            }
            matched += 1
            let masked = setting.isEncrypted || isSensitiveSettingKey(setting.key)
            w.startObject()
            w.writeName("key").writeValue(setting.key)
            w.writeName("value").writeValue(if (masked) { "***" } else { setting.value })
            w.writeName("masked").writeValue(masked)
            w.writeName("restart_required").writeValue(settingRequiresRestart(setting.key))
            w.writeName("value_type").writeValue(setting.valueType)
            w.writeName("category").writeValue(setting.category)
            w.writeName("description").writeValue(setting.description)
            w.writeName("is_encrypted").writeValue(setting.isEncrypted)
            w.endObject()
        }
        w.endArray()
        w.writeName("total").writeValue(Int64(settings.size))
        w.writeName("matched").writeValue(matched)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executeUpdateSystemSetting(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "修改系统设置")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let key = AiToolRegistry.stringField(args, "key")
        if (key.size == 0) {
            return AiToolResult.error("Missing required parameter: key")
        }
        var existing = SystemSettingData()
        var found = false
        match (SystemSettingsDao.getSetting(key)) {
            case Some(setting) =>
                existing = setting
                found = true
            case None => ()
        }
        if (!found) {
            return AiToolResult.error("未知系统设置键：${key}（请先调用 lanlu_system_settings 查看可用的键）")
        }
        if (existing.isEncrypted || isSensitiveSettingKey(existing.key)) {
            return AiToolResult.error("设置 ${existing.key} 属于敏感/加密项，禁止通过 AI 修改，请到系统设置页面操作。")
        }
        let confirmErr = requireConfirm(args, "修改系统设置 ${existing.key}")
        if (confirmErr.size > 0) {
            return AiToolResult.error(confirmErr)
        }
        let rawValue = (args.get("value") ?? "").trimAscii()
        let (okValue, normalizedOrErr) = normalizeSystemSettingValue(existing.valueType, rawValue)
        if (!okValue) {
            return AiToolResult.error("设置 ${existing.key} ${normalizedOrErr}")
        }
        let normalized = normalizedOrErr
        let success = SystemSettingsService.updateSetting(existing.key, normalized)
        if (!success) {
            return AiToolResult.error("修改系统设置失败：${existing.key}")
        }
        if (existing.key == "MAX_CONCURRENT_JOBS") {
            TaskPoolService.getInstance().reloadMaxWorkersConfig()
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("key").writeValue(existing.key)
        w.writeName("value").writeValue(normalized)
        w.writeName("value_type").writeValue(existing.valueType)
        w.writeName("restart_required").writeValue(settingRequiresRestart(existing.key))
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executeUpdateSystemSettings(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "批量修改系统设置")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let rawSettings = AiToolRegistry.stringField(args, "settings")
        if (rawSettings.size == 0) {
            return AiToolResult.error("Missing required parameter: settings")
        }
        let pairs = parseSettingsBatch(rawSettings)
        if (pairs.size == 0) {
            return AiToolResult.error("settings 需要是非空 JSON 对象，例如 {\"KEY\":\"value\"}")
        }
        if (pairs.size > 30) {
            return AiToolResult.error("单次最多修改 30 项设置，本次传入 ${Int64(pairs.size)} 项")
        }
        let confirmErr = requireConfirm(args, "批量修改系统设置")
        if (confirmErr.size > 0) {
            return AiToolResult.error(confirmErr)
        }
        // 先整批校验，任一项不合法都不写入
        let updates = HashMap<String, String>()
        let summaries = ArrayList<(String, String, String, String, Bool)>()
        for ((key, rawValue) in pairs) {
            var existing = SystemSettingData()
            var found = false
            match (SystemSettingsDao.getSetting(key)) {
                case Some(s) =>
                    existing = s
                    found = true
                case None => ()
            }
            if (!found) {
                return AiToolResult.error("未知系统设置键：${key}（请先调用 lanlu_system_settings 查看可用的键；整批未写入）")
            }
            if (existing.isEncrypted || isSensitiveSettingKey(existing.key)) {
                return AiToolResult.error("设置 ${existing.key} 属于敏感/加密项，禁止通过 AI 修改，整批未写入；请到系统设置页面操作。")
            }
            let (okValue, normalizedOrErr) = normalizeSystemSettingValue(existing.valueType, rawValue.trimAscii())
            if (!okValue) {
                return AiToolResult.error("设置 ${existing.key} ${normalizedOrErr}（整批未写入）")
            }
            updates[existing.key] = normalizedOrErr
            summaries.add((existing.key, existing.value, normalizedOrErr, existing.valueType, settingRequiresRestart(existing.key)))
        }
        let success = SystemSettingsService.updateSettings(updates)
        if (!success) {
            return AiToolResult.error("批量修改系统设置失败")
        }
        if (updates.contains("MAX_CONCURRENT_JOBS")) {
            TaskPoolService.getInstance().reloadMaxWorkersConfig()
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("updated").writeValue(Int64(summaries.size))
        w.writeName("settings")
        w.startArray()
        for ((key, oldValue, newValue, valueType, restartRequired) in summaries) {
            w.startObject()
            w.writeName("key").writeValue(key)
            w.writeName("old_value").writeValue(oldValue)
            w.writeName("value").writeValue(newValue)
            w.writeName("value_type").writeValue(valueType)
            w.writeName("restart_required").writeValue(restartRequired)
            w.endObject()
        }
        w.endArray()
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executeReloadSystemSettings(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "重新加载系统设置")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        SystemSettingsService.reloadCache()
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("reloaded").writeValue(true)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    /** 解析批量设置 JSON 对象为 (key, rawValue) 列表；兼容对象字符串与已解码对象。 */
    public static func parseSettingsBatch(raw: String): Array<(String, String)> {
        let out = ArrayList<(String, String)>()
        let fields = AiToolRegistry.parseObjectFields(raw)
        for ((fieldKey, fieldValue) in fields) {
            let key = fieldKey.trimAscii()
            if (key.size > 0) {
                out.add((key, fieldValue.trimAscii()))
            }
        }
        out.toArray()
    }

    /** 按设置值类型规范化输入值，返回 (是否合法, 规范化值或错误说明)。 */
    public static func normalizeSystemSettingValue(valueType: String, rawValue: String): (Bool, String) {
        let vt = valueType.trimAscii().toAsciiLower()
        let raw = rawValue.trimAscii()
        if (vt == "boolean") {
            let lower = raw.toAsciiLower()
            if (lower == "true" || lower == "1" || lower == "yes") {
                return (true, "true")
            }
            if (lower == "false" || lower == "0" || lower == "no") {
                return (true, "false")
            }
            return (false, "需要布尔值（true/false）")
        }
        if (vt == "integer" || vt == "long") {
            if (raw.size > 0) {
                try {
                    let _ = Int64.parse(raw)
                    return (true, raw)
                } catch (_: Exception) {}
            }
            return (false, "需要整数")
        }
        (true, raw)
    }

    /** 与 SystemSettingsService 的日志判定保持一致：这些键修改后需要重启进程生效。 */
    public static func settingRequiresRestart(key: String): Bool {
        key == "CACHE_PATH" || key.startsWith("ROCKSDB_")
    }

    private static func isSensitiveSettingKey(key: String): Bool {
        let lower = key.toAsciiLower()
        if (lower.contains("secret") || lower.contains("password") || lower.contains("api_key") ||
            lower.contains("private_key") || lower.contains("access_key") || lower.contains("token") ||
            lower.contains("pepper") || lower.contains("credential")) {
            return true
        }
        false
    }

    // ===== 数据库 EXPLAIN =====

    private static func executeDbExplain(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "执行数据库 EXPLAIN")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let rawSql = AiToolRegistry.stringField(args, "sql")
        let userSql = match (validateExplainSql(rawSql)) {
            case Some(sql) => sql
            case None => return AiToolResult.error("Only a single SELECT/WITH statement is allowed (禁止分号、注释与危险函数)")
        }
        let analyze = AiToolRegistry.boolField(args, "analyze", false)
        let limit = AiToolRegistry.intField(args, "limit", 200, 1, 5000)
        let wrapped = "SELECT * FROM (" + userSql + ") AS _explain_sub LIMIT " + limit.toString()
        let planSql = if (analyze) {
            "EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) " + wrapped
        } else {
            "EXPLAIN (FORMAT JSON) " + wrapped
        }
        let params = parseExplainParams(args)
        match (DatabaseConfig.getDatabase()) {
            case None => return AiToolResult.error("database unavailable")
            case Some(db) =>
                let planCell = Array<String>(1, { _ => "" })
                db.transaction<String>({ d =>
                    let _ = d.execRawSql("SET LOCAL statement_timeout = '5000ms'")
                    let rows = d.raw<String>(planSql, params, { r => r.getOrNullText(0) ?? "" })
                    if (rows.size > 0) {
                        planCell[0] = rows[0]
                    }
                    return planCell[0]
                })
                let planText = planCell[0].trimAscii()
                if (planText.size == 0) {
                    return AiToolResult.error("EXPLAIN returned no plan")
                }
                let out = ByteBuffer()
                let w = JsonWriter(out)
                w.startObject()
                w.writeName("success").writeValue(true)
                w.writeName("analyze").writeValue(analyze)
                w.writeName("sql").writeValue(userSql)
                w.writeName("plan").jsonValue(planText)
                w.endObject()
                w.flush()
                AiToolResult.ok(String.fromUtf8(readToEnd(out)))
        }
    }

    private static func validateExplainSql(raw: String): Option<String> {
        var sql = raw.trimAscii()
        if (sql.endsWith(";")) {
            sql = sql[0..sql.size - 1].trimAscii()
        }
        if (sql.size == 0) {
            return None
        }
        if (sql.contains(";")) {
            return None
        }
        if (sql.contains("--") || sql.contains("/*")) {
            return None
        }
        let lower = sql.toAsciiLower()
        if (!(lower.startsWith("select") || lower.startsWith("with"))) {
            return None
        }
        let forbiddenTokens: Array<String> = [
            "pg_sleep", "pg_read_file", "pg_ls_dir", "pg_read_binary_file",
            "dblink", "lo_import", "lo_export", "copy_from",
            "pg_terminate_backend", "pg_cancel_backend", "pg_logdir_ls"
        ]
        for (token in forbiddenTokens) {
            if (lower.contains(token)) {
                return None
            }
        }
        Some(sql)
    }

    private static func parseExplainParams(args: HashMap<String, String>): Array<Value> {
        let raw = (args.get("params") ?? "").trimAscii()
        let collected = ArrayList<Value>()
        if (raw.size == 0 || !raw.startsWith("[")) {
            return collected.toArray()
        }
        try {
            var buf = ByteBuffer()
            unsafe { buf.write(raw.rawData()) }
            let r = JsonReader(buf)
            if (r.peek() != Some(BeginArray)) {
                return collected.toArray()
            }
            r.startArray()
            while (r.peek() != EndArray) {
                collected.add(readExplainScalar(r))
            }
            r.endArray()
        } catch (_: Exception) {
            return ArrayList<Value>().toArray()
        }
        collected.toArray()
    }

    private static func readExplainScalar(r: JsonReader): Value {
        match (r.peek()) {
            case Some(BeginObject) =>
                let bytes = r.readValueBytes()
                return vtext(String.fromUtf8(bytes))
            case Some(BeginArray) =>
                let bytes = r.readValueBytes()
                return vtext(String.fromUtf8(bytes))
            case Some(JsonNull) =>
                return vnull()
            case Some(JsonNumber) =>
                let s = r.readValue<String>()
                try { return vint(Int64.parse(s)) } catch (_: Exception) {}
                try { return vfloat(Float64.parse(s)) } catch (_: Exception) { return vtext(s) }
            case Some(JsonBool) =>
                let s = r.readValue<String>().trimAscii()
                return vbool(s == "true" || s == "1")
            case Some(_) =>
                return vtext(r.readValue<String>())
            case None =>
                return vnull()
        }
    }

    // ===== 在线源 =====

    private static func executeSourcePlugins(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "查看在线源插件")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let plugins = SourcePluginService.listSourcePlugins()
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("plugins").startArray()
        for (p in plugins) {
            w.startObject()
            w.writeName("namespace").writeValue(p.namespace)
            w.writeName("name").writeValue(p.name)
            w.writeName("version").writeValue(p.version)
            w.writeName("description").writeValue(p.description)
            w.writeName("author").writeValue(p.author)
            w.writeName("enabled").writeValue(p.enabled)
            w.writeName("tags").writeValue(p.tags)
            w.endObject()
        }
        w.endArray()
        w.writeName("count").writeValue(Int64(plugins.size))
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executeSourceBrowse(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "执行在线源浏览")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let namespace = AiToolRegistry.stringField(args, "namespace")
        if (namespace.size == 0) {
            return AiToolResult.error("Missing required parameter: namespace")
        }
        let actionRaw = AiToolRegistry.stringField(args, "action").toAsciiLower()
        var action = actionRaw
        if (action == "home") {
            action = "source_home"
        } else if (action == "search") {
            action = "source_search"
        } else if (action == "filters") {
            action = "source_filters"
        }
        if (action.size == 0) {
            action = "source_home"
        }
        if (!SourceDirectActionService.isBrowseAction(action)) {
            return AiToolResult.error("不支持的浏览动作：${action}（仅支持 source_home / source_search / source_filters）")
        }
        let paramsJson = buildSourceParamsJson(args)
        let request = SourceRequest(namespace, AiToolRegistry.stringField(args, "remote_id"))
        request.paramsJson = paramsJson
        let result = SourceDirectActionService.execute(namespace, action, request)
        AiToolResult.ok(result)
    }

    private static func buildSourceParamsJson(args: HashMap<String, String>): String {
        let rawParams = AiToolRegistry.stringField(args, "params")
        if (rawParams.startsWith("{") && rawParams.endsWith("}")) {
            return rawParams
        }
        let query = AiToolRegistry.stringField(args, "query")
        let remoteId = AiToolRegistry.stringField(args, "remote_id")
        let parentRemoteId = AiToolRegistry.stringField(args, "parent_remote_id")
        if (query.size == 0 && remoteId.size == 0 && parentRemoteId.size == 0) {
            return "{}"
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        if (remoteId.size > 0) {
            w.writeName("remote_id").writeValue(remoteId)
        }
        if (parentRemoteId.size > 0) {
            w.writeName("parent_remote_id").writeValue(parentRemoteId)
        }
        if (query.size > 0) {
            w.writeName("query").writeValue(query)
        }
        w.endObject()
        w.flush()
        String.fromUtf8(readToEnd(out))
    }

    /** 收集单个 remote_id 与 remote_ids 列表，去重并保持顺序（供 lanlu_source_download 使用）。 */
    public static func collectSourceRemoteIds(single: String, multiple: String): Array<String> {
        let seen = HashSet<String>()
        let out = ArrayList<String>()
        let singleTrim = single.trimAscii()
        if (singleTrim.size > 0) {
            seen.add(singleTrim)
            out.add(singleTrim)
        }
        for (raw in parseStringList(multiple)) {
            let id = raw.trimAscii()
            if (id.size > 0 && !seen.contains(id)) {
                seen.add(id)
                out.add(id)
            }
        }
        out.toArray()
    }

    private static func executeSourceDownload(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "创建在线源下载任务")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let namespace = AiToolRegistry.stringField(args, "namespace")
        let remoteId = AiToolRegistry.stringField(args, "remote_id")
        let remoteIdsRaw = AiToolRegistry.stringField(args, "remote_ids")
        let remoteIds = collectSourceRemoteIds(remoteId, remoteIdsRaw)
        let category = AiToolRegistry.stringField(args, "category")
        if (namespace.size == 0) {
            return AiToolResult.error("Missing required parameter: namespace")
        }
        if (remoteIds.size == 0) {
            return AiToolResult.error("Missing required parameter: remote_id（或 remote_ids）")
        }
        if (remoteIds.size > 20) {
            return AiToolResult.error("单次最多下载 20 个条目，本次传入 ${Int64(remoteIds.size)} 个")
        }
        if (category.size == 0) {
            return AiToolResult.error("Missing required parameter: category（分类名称、catid 或内部 ID）")
        }
        match (SourcePluginService.getEnabledSourcePlugin(namespace)) {
            case None => return AiToolResult.error("在线源插件不存在或未启用：${namespace}")
            case Some(_) => ()
        }
        let (okCat, resolved) = AiToolRegistry.resolveCategoryToken(category)
        var categoryId: Int64 = 0
        if (okCat) {
            categoryId = parsePositiveInt64(resolved)
        }
        if (categoryId <= 0) {
            return AiToolResult.error("未知分类「${category}」。${AiToolRegistry.availableCategoriesSummary()}")
        }
        var kind = AiToolRegistry.stringField(args, "kind").toAsciiLower()
        if (kind.size == 0) {
            kind = "archive"
        }
        if (kind != "archive" && kind != "tankoubon") {
            return AiToolResult.error("kind 仅支持 archive 或 tankoubon")
        }
        let created = ArrayList<(Int64, String)>()
        let failed = ArrayList<String>()
        for (remote in remoteIds) {
            let sourceId = "source:${namespace}:${remote}"
            let taskId = SourcePluginExecutionService.downloadArchive(sourceId, categoryId, kind)
            if (taskId <= 0) {
                failed.add(sourceId)
            } else {
                created.add((taskId, sourceId))
            }
        }
        if (created.size == 0) {
            return AiToolResult.error("创建在线源下载任务失败")
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("created").writeValue(Int64(created.size))
        w.writeName("category_id").writeValue(categoryId)
        w.writeName("kind").writeValue(kind)
        if (created.size == 1) {
            let (firstTaskId, firstSourceId) = created[0]
            w.writeName("task_id").writeValue(firstTaskId)
            w.writeName("source_id").writeValue(firstSourceId)
        }
        w.writeName("task_ids").startArray()
        for ((taskId, _) in created) {
            w.writeValue(taskId)
        }
        w.endArray()
        w.writeName("tasks").startArray()
        for ((taskId, sourceId) in created) {
            w.startObject()
            w.writeName("task_id").writeValue(taskId)
            w.writeName("source_id").writeValue(sourceId)
            w.endObject()
        }
        w.endArray()
        if (failed.size > 0) {
            w.writeName("failed")
            w.startArray()
            for (sourceId in failed) {
                w.writeValue(sourceId)
            }
            w.endArray()
        }
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    // ===== 批量归档操作 =====

    private static func executeBatchArchiveAction(argumentsJson: String, userId: Int64): AiToolResult {
        let loginErr = requireLogin(userId, "批量操作归档")
        if (loginErr.size > 0) {
            return AiToolResult.error(loginErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let arcids = dedupeStrings(parseStringList(firstNonEmpty([
            AiToolRegistry.stringField(args, "arcids"),
            AiToolRegistry.stringField(args, "ids")
        ])))
        if (arcids.size == 0) {
            return AiToolResult.error("Missing required parameter: arcids")
        }
        if (arcids.size > 20) {
            return AiToolResult.error("单次批量操作最多 20 条，本次传入 ${Int64(arcids.size)} 条")
        }
        let action = AiToolRegistry.stringField(args, "action").toAsciiLower()
        if (action != "favorite" && action != "unfavorite" && action != "read" &&
            action != "unread" && action != "set_tags") {
            return AiToolResult.error("不支持的动作：${action}（支持 favorite/unfavorite/read/unread/set_tags）")
        }
        var tagsCsv = ""
        if (action == "set_tags") {
            let rawTags = firstNonEmpty([AiToolRegistry.stringField(args, "tags"), AiToolRegistry.stringField(args, "tag")])
            let parsedTags = parseStringList(rawTags)
            let normalized = TagDao.normalizeTags(parsedTags)
            tagsCsv = String.join(normalized, delimiter: ",")
        }
        var succeeded = ArrayList<String>()
        var failedArcids = ArrayList<String>()
        var failedErrors = ArrayList<String>()
        for (rawId in arcids) {
            let arcid = rawId.trimAscii()
            if (arcid.size == 0) {
                continue
            }
            if (isSourceArchiveId(arcid)) {
                failedArcids.add(arcid)
                failedErrors.add("在线源归档请使用单条工具操作")
                continue
            }
            let internalId = ArchiveDao.getArchiveInternalId(arcid)
            if (internalId <= 0) {
                failedArcids.add(arcid)
                failedErrors.add("Archive not found")
                continue
            }
            var ok = false
            var errMsg = ""
            if (action == "favorite") {
                ok = UserFavoriteDao.addFavorite(userId, internalId)
                if (!ok) { errMsg = "收藏失败" }
            } else if (action == "unfavorite") {
                ok = UserFavoriteDao.removeFavorite(userId, internalId)
                if (!ok) { errMsg = "取消收藏失败" }
            } else if (action == "read") {
                ok = UserArchiveStatusDao.clearIsNew(userId, internalId)
                if (!ok) { errMsg = "标记已读失败" }
            } else if (action == "unread") {
                ok = UserArchiveStatusDao.setIsNew(userId, internalId)
                if (!ok) { errMsg = "标记未读失败" }
            } else {
                ok = TagDao.updateArchiveTags(arcid, tagsCsv)
                if (!ok) { errMsg = "更新标签失败" }
            }
            if (ok) {
                succeeded.add(arcid)
            } else {
                failedArcids.add(arcid)
                failedErrors.add(errMsg)
            }
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(failedArcids.size == 0)
        w.writeName("action").writeValue(action)
        w.writeName("total").writeValue(Int64(arcids.size))
        w.writeName("succeeded_count").writeValue(Int64(succeeded.size))
        w.writeName("failed_count").writeValue(Int64(failedArcids.size))
        w.writeName("succeeded").startArray()
        for (arcid in succeeded) {
            w.writeValue(arcid)
        }
        w.endArray()
        w.writeName("failed").startArray()
        for (i in 0..failedArcids.size) {
            w.startObject()
            w.writeName("arcid").writeValue(failedArcids[i])
            w.writeName("error").writeValue(failedErrors[i])
            w.endObject()
        }
        w.endArray()
        if (action == "set_tags") {
            w.writeName("tags").writeValue(tagsCsv)
        }
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executeBatchDeleteArchives(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "批量删除归档")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let arcids = dedupeStrings(parseStringList(firstNonEmpty([
            AiToolRegistry.stringField(args, "arcids"),
            AiToolRegistry.stringField(args, "ids")
        ])))
        if (arcids.size == 0) {
            return AiToolResult.error("Missing required parameter: arcids")
        }
        if (arcids.size > 20) {
            return AiToolResult.error("单次批量删除最多 20 条，本次传入 ${Int64(arcids.size)} 条")
        }
        let confirmErr = requireConfirm(args, "批量删除 ${Int64(arcids.size)} 条归档")
        if (confirmErr.size > 0) {
            return AiToolResult.error(confirmErr)
        }
        var deleted = ArrayList<String>()
        var failedArcids = ArrayList<String>()
        var failedErrors = ArrayList<String>()
        for (rawId in arcids) {
            let arcid = rawId.trimAscii()
            if (arcid.size == 0) {
                continue
            }
            if (isSourceArchiveId(arcid)) {
                failedArcids.add(arcid)
                failedErrors.add("在线源归档不能删除")
                continue
            }
            let (ok, errMsg) = deleteLocalArchive(arcid)
            if (ok) {
                deleted.add(arcid)
            } else {
                failedArcids.add(arcid)
                failedErrors.add(errMsg)
            }
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(failedArcids.size == 0)
        w.writeName("requested").writeValue(Int64(arcids.size))
        w.writeName("deleted_count").writeValue(Int64(deleted.size))
        w.writeName("failed_count").writeValue(Int64(failedArcids.size))
        w.writeName("deleted").startArray()
        for (arcid in deleted) {
            w.writeValue(arcid)
        }
        w.endArray()
        w.writeName("failed").startArray()
        for (i in 0..failedArcids.size) {
            w.startObject()
            w.writeName("arcid").writeValue(failedArcids[i])
            w.writeName("error").writeValue(failedErrors[i])
            w.endObject()
        }
        w.endArray()
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func deleteLocalArchive(id: String): (Bool, String) {
        let archive = ArchiveDao.getArchiveById(id)
        if (archive.id.size == 0) {
            return (false, "Archive not found")
        }
        let archiveIdInt = ArchiveDao.getArchiveInternalId(id)
        if (archiveIdInt <= 0) {
            return (false, "Archive not found")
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

        if (!ArchiveDao.delete(id)) {
            return (false, "删除归档记录失败")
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
        (true, "")
    }

    // ===== 公共辅助 =====

    private static func requireLogin(userId: Int64, action: String): String {
        if (userId <= 0) {
            return "需要登录后才能执行「${action}」。"
        }
        ""
    }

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

    private static func isSourceArchiveId(id: String): Bool {
        match (SourceRequestResolver.parseFromCompositeId(id)) {
            case Some(_) => true
            case None => false
        }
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

    private static func dedupeStrings(items: Array<String>): Array<String> {
        let seen = HashSet<String>()
        let out = ArrayList<String>()
        for (item in items) {
            let trimmed = item.trimAscii()
            if (trimmed.size > 0 && !seen.contains(trimmed)) {
                seen.add(trimmed)
                out.add(trimmed)
            }
        }
        out.toArray()
    }
}
