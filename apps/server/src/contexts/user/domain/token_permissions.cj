package lanlu.contexts.user.domain

import std.collection.*

/**
 * 令牌权限定义。
 *
 * 每个用户令牌（session / api；AI 与外部客户端统一复用 api 类型）都可携带一组权限键；
 * 会话令牌与历史兼容令牌使用 "*" 表示不受限，API 令牌默认选中全部权限键。
 */
public class TokenPermissionDef {
    public let key: String
    public let labelZh: String
    public let labelEn: String
    public let descriptionZh: String
    public let descriptionEn: String

    public init(key: String, labelZh: String, labelEn: String, descriptionZh: String, descriptionEn: String) {
        this.key = key
        this.labelZh = labelZh
        this.labelEn = labelEn
        this.descriptionZh = descriptionZh
        this.descriptionEn = descriptionEn
    }
}

public class TokenPermissionCatalog {
    public static let ALL: String = "*"

    public static func definitions(): Array<TokenPermissionDef> {
        [
            TokenPermissionDef("read", "只读查询", "Read-only", "检索归档、统计、分类、标签、合集、推荐、在线源收藏列表、服务器与当前账号信息、下载任务进度", "Search archives, stats, categories, tags, tankoubon, recommendations, source library, server/account info and download task status"),
            TokenPermissionDef("write", "内容写操作", "Content writes", "收藏、阅读状态/进度、归档/合集元数据、合集成员、在线源收藏、批量内容操作与从 URL 下载", "Favorites, reading state/progress, archive/tankoubon metadata, tankoubon members, source library, batch content actions and URL downloads"),
            TokenPermissionDef("categories", "分类与筛选", "Categories & filters", "管理分类、标签与智能筛选（含排序）", "Manage categories, tags and smart filters (including ordering)"),
            TokenPermissionDef("files", "文件与资产", "Files & assets", "查看归档文件与资产管理、移除资产", "Inspect archive files and assets, remove assets"),
            TokenPermissionDef("sources", "在线源", "Online sources", "列出在线源插件、浏览在线源、下载在线源归档", "List source plugins, browse online sources and download source archives"),
            TokenPermissionDef("scrape", "元数据刮削", "Metadata scraping", "运行 Metadata 插件刮削归档/合集元数据", "Run Metadata plugins to scrape archive/tankoubon metadata"),
            TokenPermissionDef("plugins", "插件管理", "Plugins", "安装/更新/启停/删除插件与直接编写 WASIP1 插件", "Install/update/enable/delete plugins and author WASIP1 plugins"),
            TokenPermissionDef("tasks", "任务与调度", "Tasks & cron", "查看/管理任务池、任务指标与系统定时任务", "Inspect/manage task pool, task metrics and system cron tasks"),
            TokenPermissionDef("ai", "AI 任务", "AI schedules", "管理当前用户的 AI 定时任务", "Manage the current user's AI scheduled tasks"),
            TokenPermissionDef("users", "用户管理", "Users", "查看/创建/改角色/重置密码/删除用户", "List/create/update role/reset password/delete users"),
            TokenPermissionDef("system", "系统设置", "System settings", "查看/批量修改系统设置、重载配置与数据库 EXPLAIN 诊断", "Inspect/batch update system settings, reload configuration and run database EXPLAIN diagnostics"),
            TokenPermissionDef("mcp", "远程 MCP", "Remote MCP", "调用管理员配置的远程 MCP 服务器工具", "Call tools provided by the administrator-configured remote MCP server")
        ]
    }

    public static func allKeys(): Array<String> {
        let defs = definitions()
        let out = ArrayList<String>()
        for (d in defs) {
            out.add(d.key)
        }
        out.toArray()
    }

    public static func allCsv(): String {
        String.join(allKeys(), delimiter: ",")
    }

    public static func isValidKey(key: String): Bool {
        for (d in definitions()) {
            if (d.key == key) {
                return true
            }
        }
        false
    }

    /**
     * 规范化权限字符串（CSV 或 "*"）。
     * 返回 (规范化后的 CSV, 错误信息)；空串表示无任何权限。
     */
    public static func normalize(raw: String): (String, String) {
        let trimmed = raw.trimAscii()
        if (trimmed.size == 0) {
            return ("", "")
        }
        if (trimmed == ALL) {
            return (allCsv(), "")
        }
        let requested = HashSet<String>()
        for (part in trimmed.split(",")) {
            let key = part.trimAscii()
            if (key.size == 0) {
                continue
            }
            if (key == ALL) {
                return (allCsv(), "")
            }
            if (!isValidKey(key)) {
                return ("", "未知令牌权限: ${key}")
            }
            requested.add(key)
        }
        let ordered = ArrayList<String>()
        for (d in definitions()) {
            if (requested.contains(d.key)) {
                ordered.add(d.key)
            }
        }
        (String.join(ordered.toArray(), delimiter: ","), "")
    }

    /** 返回令牌实际拥有的权限键列表；"*" 展开为全部权限键。 */
    public static func effectiveKeys(raw: String): Array<String> {
        let trimmed = raw.trimAscii()
        if (trimmed == ALL) {
            return allKeys()
        }
        let (normalized, err) = normalize(trimmed)
        if (err.size > 0 || normalized.size == 0) {
            return Array<String>()
        }
        let out = ArrayList<String>()
        for (part in normalized.split(",")) {
            let key = part.trimAscii()
            if (key.size > 0) {
                out.add(key)
            }
        }
        out.toArray()
    }

    public static func allows(permissionsCsv: String, permissionKey: String): Bool {
        let effective = effectiveKeys(permissionsCsv)
        for (key in effective) {
            if (key == permissionKey) {
                return true
            }
        }
        false
    }

    /** 工具名到权限键的映射。未知工具默认归入 system，避免新管理工具被低权限令牌意外调用。 */
    public static func toolPermission(toolName: String): String {
        if (toolName.startsWith("mcp__")) {
            return "mcp"
        }
        match (toolName) {
            case "lanlu_recommendations" | "lanlu_source_library" | "lanlu_smart_filters" | "lanlu_categories" | "lanlu_tags" | "lanlu_tankoubons" | "lanlu_archive_detail" | "lanlu_stats" | "lanlu_search" | "lanlu_server_info" | "lanlu_account_info" | "lanlu_download_status" | "lanlu_ask_user" => return "read"
            case "lanlu_archive_files" | "lanlu_archive_assets" | "lanlu_delete_archive_asset" => return "files"
            case "lanlu_set_favorite" | "lanlu_set_read_status" | "lanlu_update_progress" | "lanlu_update_archive_metadata" | "lanlu_tankoubon_create" | "lanlu_tankoubon_update" | "lanlu_tankoubon_delete" | "lanlu_tankoubon_archives" | "lanlu_source_library_add" | "lanlu_source_library_remove" | "lanlu_delete_archive" | "lanlu_batch_archive_action" | "lanlu_batch_delete_archives" | "lanlu_download_url" => return "write"
            case "lanlu_category_create" | "lanlu_category_update" | "lanlu_category_delete" | "lanlu_scan_categories" | "lanlu_smart_filter_create" | "lanlu_smart_filter_update" | "lanlu_smart_filter_delete" | "lanlu_smart_filter_toggle" | "lanlu_smart_filter_reorder" | "lanlu_tag_create" | "lanlu_tag_update" | "lanlu_tag_delete" => return "categories"
            case "lanlu_source_plugins" | "lanlu_source_browse" | "lanlu_source_download" => return "sources"
            case "lanlu_scrape_metadata" => return "scrape"
            case "lanlu_plugins" | "lanlu_plugin_catalog" | "lanlu_plugin_set_enabled" | "lanlu_plugin_update_config" | "lanlu_plugin_install" | "lanlu_plugin_update" | "lanlu_plugin_check_update" | "lanlu_plugin_delete" | "lanlu_plugin_scan" | "lanlu_plugin_wasip1_guide" | "lanlu_plugin_wasip1_build" | "lanlu_plugin_wasip1_install" | "lanlu_plugin_wasip1_source" => return "plugins"
            case "lanlu_cron_tasks" | "lanlu_cron_validate" | "lanlu_cron_create" | "lanlu_cron_update" | "lanlu_cron_delete" | "lanlu_cron_set_enabled" | "lanlu_cron_trigger" | "lanlu_cron_service" | "lanlu_tasks" | "lanlu_task_cancel" | "lanlu_task_retry" | "lanlu_task_metrics" | "lanlu_task_rpc_select" => return "tasks"
            case "lanlu_ai_schedules" | "lanlu_ai_schedule_create" | "lanlu_ai_schedule_update" | "lanlu_ai_schedule_delete" | "lanlu_ai_schedule_run" | "lanlu_ai_schedule_runs" => return "ai"
            case "lanlu_users" | "lanlu_user_create" | "lanlu_user_update_role" | "lanlu_user_delete" | "lanlu_user_reset_password" => return "users"
            case "lanlu_system_settings" | "lanlu_update_system_setting" | "lanlu_update_system_settings" | "lanlu_reload_system_settings" | "lanlu_db_explain" => return "system"
            case _ => return "system"
        }
    }

    public static func isToolAllowed(permissionsCsv: String, toolName: String): Bool {
        allows(permissionsCsv, toolPermission(toolName))
    }
}
