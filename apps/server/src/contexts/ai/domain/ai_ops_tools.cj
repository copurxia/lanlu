package lanlu.contexts.ai.domain

import std.collection.*
import std.convert.*
import std.io.{ByteBuffer, readToEnd}
import std.time.*
import stdx.encoding.json.stream.*
import lanlu.contexts.archive.infrastructure.persistence.ArchiveDao
import lanlu.contexts.plugin.application.{PluginManagerService, PluginTaskService}
import lanlu.contexts.plugin.domain.WasmHostBridge
import lanlu.contexts.plugin.infrastructure.persistence.{PluginDao, PluginData}
import lanlu.contexts.system.application.SystemSettingsService
import lanlu.contexts.task.application.{CronService, TaskPoolService}
import lanlu.contexts.task.domain.{ScheduledTask, TaskModel}
import lanlu.contexts.task.infrastructure.persistence.{TaskDao, TaskData}
import lanlu.contexts.tankoubon.infrastructure.persistence.TankoubonDao
import lanlu.contexts.user.infrastructure.persistence.UserDao
import lanlu.shared.utils.{TaskIO, TaskMetrics}

/**
 * AI 助手的运维/扩展工具：插件管理、定时任务、任务池与元数据刮削。
 *
 * 权限与现有 HTTP API 保持一致：
 * - 插件管理、定时任务、任务池为管理员操作，校验 UserDao.isAdmin(userId)。
 * - 元数据刮削（Metadata 插件）与现有 /api/metadata_plugin 一致，要求登录用户（userId > 0）。
 * - 不可逆删除（插件、定时任务）要求 confirm=true。
 */
public class AiOpsTools {

    public static func register(reg: AiToolRegistry): Unit {
        // 插件管理
        reg.register(pluginsTool())
        reg.register(pluginCatalogTool())
        reg.register(pluginSetEnabledTool())
        reg.register(pluginUpdateConfigTool())
        reg.register(pluginInstallTool())
        reg.register(pluginUpdateTool())
        reg.register(pluginCheckUpdateTool())
        reg.register(pluginDeleteTool())
        reg.register(pluginScanTool())
        // 定时任务
        reg.register(cronTasksTool())
        reg.register(cronValidateTool())
        reg.register(cronCreateTool())
        reg.register(cronUpdateTool())
        reg.register(cronDeleteTool())
        reg.register(cronSetEnabledTool())
        reg.register(cronTriggerTool())
        reg.register(cronServiceTool())
        // 任务池
        reg.register(tasksTool())
        reg.register(taskCancelTool())
        reg.register(taskRetryTool())
        reg.register(taskMetricsTool())
        reg.register(taskRpcSelectTool())
        // 元数据刮削
        reg.register(scrapeMetadataTool())
    }

    // ===== 工具声明：插件管理 =====

    private static func pluginsTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"type\":{\"type\":\"string\",\"description\":\"按插件类型过滤，如 Metadata / Source / Download / Login / Script，可选\"},\"namespace\":{\"type\":\"string\",\"description\":\"查看单个插件详情（按命名空间或名称匹配，含 parameters 配置 JSON），可选\"},\"enabled\":{\"type\":\"boolean\",\"description\":\"按启用状态过滤，可选\"}},\"required\":[]}"
        AiToolSpec(
            "lanlu_plugins",
            "【管理员】列出已安装的插件（名称、命名空间、类型、版本、启用状态、url_regex/source_id_regex 匹配规则、配置 Schema 等）。传 namespace 可查看单个插件详情（含配置参数 JSON）。管理插件、检查下载插件匹配规则或选择刮削插件前先调用此工具。",
            schema,
            { argumentsJson, userId => executePlugins(argumentsJson, userId) }
        )
    }

    private static func pluginCatalogTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"query\":{\"type\":\"string\",\"description\":\"按名称/命名空间/描述关键词过滤，可选\"},\"type\":{\"type\":\"string\",\"description\":\"按插件类型过滤（metadata/source/download/login/script），可选\"},\"source_url\":{\"type\":\"string\",\"description\":\"只查询指定插件源 URL，可选\"}},\"required\":[]}"
        AiToolSpec(
            "lanlu_plugin_catalog",
            "【管理员】查看在线插件目录（从系统设置里的插件源拉取）。用于寻找可安装的插件；安装时把返回的 url 传给 lanlu_plugin_install，或直接传 namespace/name。",
            schema,
            { argumentsJson, userId => executePluginCatalog(argumentsJson, userId) }
        )
    }

    private static func pluginSetEnabledTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"namespace\":{\"type\":\"string\",\"description\":\"插件命名空间（也支持插件名称）\"},\"enabled\":{\"type\":\"boolean\",\"description\":\"true 启用，false 禁用\"}},\"required\":[\"namespace\",\"enabled\"]}"
        AiToolSpec(
            "lanlu_plugin_set_enabled",
            "【管理员】启用或禁用已安装插件。用户要求打开/关闭某个插件时使用。",
            schema,
            { argumentsJson, userId => executePluginSetEnabled(argumentsJson, userId) }
        )
    }

    private static func pluginUpdateConfigTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"namespace\":{\"type\":\"string\",\"description\":\"插件命名空间（也支持插件名称）\"},\"parameters\":{\"type\":\"string\",\"description\":\"新的插件配置参数，JSON 数组或对象字符串（结构与 lanlu_plugins 返回的 parameters/schema 一致），例如包含 name/value 字段的参数数组\"}},\"required\":[\"namespace\",\"parameters\"]}"
        AiToolSpec(
            "lanlu_plugin_update_config",
            "【管理员】更新插件配置参数（整体替换）。调用前先用 lanlu_plugins(namespace=...) 读取现有参数结构，只传需要保存的完整参数 JSON。",
            schema,
            { argumentsJson, userId => executePluginUpdateConfig(argumentsJson, userId) }
        )
    }

    private static func pluginInstallTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"url\":{\"type\":\"string\",\"description\":\"插件 .wasm 文件的直接下载 URL；提供后忽略 namespace/name\"},\"namespace\":{\"type\":\"string\",\"description\":\"按插件命名空间从在线插件目录解析下载地址，可选\"},\"name\":{\"type\":\"string\",\"description\":\"按插件名称/文件名从在线插件目录解析下载地址，可选\"},\"source_url\":{\"type\":\"string\",\"description\":\"限定在指定插件源中查找，可选\"}},\"required\":[]}"
        AiToolSpec(
            "lanlu_plugin_install",
            "【管理员】安装插件：传 url 直接安装，或传 namespace/name 从已配置的在线插件目录中解析并安装。安装成功后自动触发插件扫描并返回 scan_task_id。",
            schema,
            { argumentsJson, userId => executePluginInstall(argumentsJson, userId) }
        )
    }

    private static func pluginUpdateTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"namespace\":{\"type\":\"string\",\"description\":\"插件命名空间（也支持插件名称）\"},\"force\":{\"type\":\"boolean\",\"description\":\"是否强制更新（跳过 ETag/版本保护），默认 false\"}},\"required\":[\"namespace\"]}"
        AiToolSpec(
            "lanlu_plugin_update",
            "【管理员】按插件声明的 update_url 更新插件到最新版本。用户要求升级插件时使用。",
            schema,
            { argumentsJson, userId => executePluginUpdate(argumentsJson, userId) }
        )
    }

    private static func pluginCheckUpdateTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"namespace\":{\"type\":\"string\",\"description\":\"插件命名空间（也支持插件名称）\"},\"force\":{\"type\":\"boolean\",\"description\":\"是否强制检查（跳过条件缓存），默认 false\"}},\"required\":[\"namespace\"]}"
        AiToolSpec(
            "lanlu_plugin_check_update",
            "【管理员】检查插件是否有新版本（不修改插件）。",
            schema,
            { argumentsJson, userId => executePluginCheckUpdate(argumentsJson, userId) }
        )
    }

    private static func pluginDeleteTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"namespace\":{\"type\":\"string\",\"description\":\"要删除的插件命名空间（也支持插件名称）\"},\"confirm\":{\"type\":\"boolean\",\"description\":\"必须为 true，表示已向用户说明会删除插件文件与数据库记录并取得确认\"}},\"required\":[\"namespace\",\"confirm\"]}"
        AiToolSpec(
            "lanlu_plugin_delete",
            "【管理员】删除已安装插件（同时删除插件文件与数据库记录），不可恢复。调用前必须先向用户说明影响并取得明确同意，调用时传 confirm=true。",
            schema,
            { argumentsJson, userId => executePluginDelete(argumentsJson, userId) }
        )
    }

    private static func pluginScanTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{},\"required\":[]}"
        AiToolSpec(
            "lanlu_plugin_scan",
            "【管理员】触发插件扫描任务（重新扫描插件目录并更新插件注册信息），返回 task_id。",
            schema,
            { _, userId => executePluginScan(userId) }
        )
    }

    // ===== 工具声明：定时任务 =====

    private static func cronTasksTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"id\":{\"type\":\"string\",\"description\":\"查看单个定时任务 ID，可选\"},\"task_type\":{\"type\":\"string\",\"description\":\"按任务类型过滤，可选\"},\"enabled_only\":{\"type\":\"boolean\",\"description\":\"只返回启用的任务，默认 false\"}},\"required\":[]}"
        AiToolSpec(
            "lanlu_cron_tasks",
            "【管理员】查看定时任务列表与调度服务状态、支持的任务类型。传 id 查看单个任务详情。管理计划任务前先调用此工具。",
            schema,
            { argumentsJson, userId => executeCronTasks(argumentsJson, userId) }
        )
    }

    private static func cronValidateTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"expression\":{\"type\":\"string\",\"description\":\"cron 表达式，例如 */5 * * * *\"}},\"required\":[\"expression\"]}"
        AiToolSpec(
            "lanlu_cron_validate",
            "【管理员】校验 cron 表达式并返回接下来 5 次执行时间。",
            schema,
            { argumentsJson, userId => executeCronValidate(argumentsJson, userId) }
        )
    }

    private static func cronCreateTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"name\":{\"type\":\"string\",\"description\":\"定时任务名称\"},\"cron_expression\":{\"type\":\"string\",\"description\":\"cron 表达式（5 段），例如 0 3 * * *\"},\"task_type\":{\"type\":\"string\",\"description\":\"任务类型，见 lanlu_cron_tasks 返回的 supported_task_types，例如 scan_all_categories / scan_single_category / metadata_plugin / check_database / clear_cache / clear_log / scan_plugins\"},\"task_parameters\":{\"type\":\"string\",\"description\":\"任务参数 JSON 字符串或 JSON 对象，可选\"},\"enabled\":{\"type\":\"boolean\",\"description\":\"是否启用，默认 true\"},\"priority\":{\"type\":\"integer\",\"description\":\"优先级 0-100，默认 50\"},\"timeout_seconds\":{\"type\":\"integer\",\"description\":\"超时秒数，默认 3600\"}},\"required\":[\"name\",\"cron_expression\",\"task_type\"]}"
        AiToolSpec(
            "lanlu_cron_create",
            "【管理员】创建定时任务。会先校验 cron 表达式；task_parameters 可传 JSON 字符串或对象。用户要求定时执行扫描/清理/刮削等任务时使用。",
            schema,
            { argumentsJson, userId => executeCronCreate(argumentsJson, userId) }
        )
    }

    private static func cronUpdateTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"id\":{\"type\":\"string\",\"description\":\"定时任务 ID\"},\"name\":{\"type\":\"string\",\"description\":\"新名称，可选\"},\"cron_expression\":{\"type\":\"string\",\"description\":\"新 cron 表达式，可选\"},\"task_type\":{\"type\":\"string\",\"description\":\"新任务类型，可选\"},\"task_parameters\":{\"type\":\"string\",\"description\":\"新任务参数（JSON 字符串或对象），可选\"},\"enabled\":{\"type\":\"boolean\",\"description\":\"启用/禁用，可选\"},\"priority\":{\"type\":\"integer\",\"description\":\"新优先级 0-100，可选\"},\"timeout_seconds\":{\"type\":\"integer\",\"description\":\"新超时秒数，可选\"}},\"required\":[\"id\"]}"
        AiToolSpec(
            "lanlu_cron_update",
            "【管理员】修改定时任务的名称、cron 表达式、任务类型、任务参数、启用状态、优先级或超时。只更新传入字段；会校验新的 cron 表达式。",
            schema,
            { argumentsJson, userId => executeCronUpdate(argumentsJson, userId) }
        )
    }

    private static func cronDeleteTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"id\":{\"type\":\"string\",\"description\":\"要删除的定时任务 ID\"},\"confirm\":{\"type\":\"boolean\",\"description\":\"必须为 true，表示已向用户说明会删除该定时任务并取得确认\"}},\"required\":[\"id\",\"confirm\"]}"
        AiToolSpec(
            "lanlu_cron_delete",
            "【管理员】删除定时任务（不影响已提交到任务池的任务）。破坏性操作：调用前必须先向用户说明影响并取得明确同意，调用时传 confirm=true。",
            schema,
            { argumentsJson, userId => executeCronDelete(argumentsJson, userId) }
        )
    }

    private static func cronSetEnabledTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"id\":{\"type\":\"string\",\"description\":\"定时任务 ID\"},\"enabled\":{\"type\":\"boolean\",\"description\":\"true 启用，false 禁用\"}},\"required\":[\"id\",\"enabled\"]}"
        AiToolSpec(
            "lanlu_cron_set_enabled",
            "【管理员】启用或禁用定时任务。",
            schema,
            { argumentsJson, userId => executeCronSetEnabled(argumentsJson, userId) }
        )
    }

    private static func cronTriggerTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"id\":{\"type\":\"string\",\"description\":\"要立即执行的定时任务 ID\"}},\"required\":[\"id\"]}"
        AiToolSpec(
            "lanlu_cron_trigger",
            "【管理员】立即手动触发一次指定定时任务，返回新提交到任务池的 task_id。",
            schema,
            { argumentsJson, userId => executeCronTrigger(argumentsJson, userId) }
        )
    }

    private static func cronServiceTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"action\":{\"type\":\"string\",\"enum\":[\"status\",\"start\",\"stop\"],\"description\":\"status 查看状态（默认），start 启动调度循环，stop 停止调度循环（停止后所有定时任务不再自动触发）\"}},\"required\":[]}"
        AiToolSpec(
            "lanlu_cron_service",
            "【管理员】查看或启停定时任务调度服务。stop 会影响全部定时任务的自动触发，仅在用户明确要求暂停调度时使用。",
            schema,
            { argumentsJson, userId => executeCronService(argumentsJson, userId) }
        )
    }

    // ===== 工具声明：任务池 =====

    private static func tasksTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"id\":{\"type\":\"string\",\"description\":\"查看单个任务详情（含输出与日志尾部），可选\"},\"status\":{\"type\":\"string\",\"enum\":[\"pending\",\"running\",\"waiting\",\"completed\",\"failed\",\"stopped\"],\"description\":\"按状态过滤，可选\"},\"task_type\":{\"type\":\"string\",\"description\":\"按任务类型过滤（如 metadata_plugin / wasm_task / scan_single_category），可选\"},\"page\":{\"type\":\"integer\",\"description\":\"页码，默认 1\"},\"page_size\":{\"type\":\"integer\",\"description\":\"每页条数，1-50，默认 10\"}},\"required\":[]}"
        AiToolSpec(
            "lanlu_tasks",
            "【管理员】查看任务池任务列表与详情（含进度、状态、输出结果与日志尾部）。配合 lanlu_scrape_metadata、lanlu_cron_trigger 查询后台任务执行结果。",
            schema,
            { argumentsJson, userId => executeTasks(argumentsJson, userId) }
        )
    }

    private static func taskCancelTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"id\":{\"type\":\"string\",\"description\":\"要取消的任务 ID\"}},\"required\":[\"id\"]}"
        AiToolSpec(
            "lanlu_task_cancel",
            "【管理员】取消排队中/运行中/等待中的任务（状态改为 stopped）。",
            schema,
            { argumentsJson, userId => executeTaskCancel(argumentsJson, userId) }
        )
    }

    private static func taskRetryTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"id\":{\"type\":\"string\",\"description\":\"失败或已停止的任务 ID\"}},\"required\":[\"id\"]}"
        AiToolSpec(
            "lanlu_task_retry",
            "【管理员】重试失败或已停止的任务：复制原任务参数并创建新任务，返回新任务 ID。",
            schema,
            { argumentsJson, userId => executeTaskRetry(argumentsJson, userId) }
        )
    }

    private static func taskMetricsTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{},\"required\":[]}"
        AiToolSpec(
            "lanlu_task_metrics",
            "【管理员】获取任务调度器可观测性指标快照（只读）：generated_at_ms、scheduler 进程内计数器/延迟直方图、queue 各状态与任务类型的活动任务数及最老任务年龄、recent_failures 最近 60 分钟各类型失败数。用于排查调度器排队、失败或性能问题。",
            schema,
            { argumentsJson, userId => executeTaskMetrics(argumentsJson, userId) }
        )
    }

    private static func taskRpcSelectTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"task_id\":{\"type\":\"string\",\"description\":\"运行中的 wasm_task 任务 ID（也可用 id 别名）\"},\"id\":{\"type\":\"string\",\"description\":\"task_id 的别名，可选\"},\"request_id\":{\"type\":\"string\",\"description\":\"插件发起的 RPC 选择请求 ID\"},\"selected_index\":{\"type\":\"integer\",\"description\":\"选择的选项索引（从 0 开始）；abort=false 时必填\"},\"abort\":{\"type\":\"boolean\",\"description\":\"true 表示中止/拒绝该 RPC 选择请求\"},\"confirm\":{\"type\":\"boolean\",\"description\":\"必须为 true，表示已向用户说明该操作会影响正在运行的任务并取得确认\"}},\"required\":[\"request_id\",\"confirm\"]}"
        AiToolSpec(
            "lanlu_task_rpc_select",
            "【管理员】回应运行中 wasm_task 发起的 RPC 选择请求：提交 selected_index 选择结果，或传 abort=true 中止请求。会影响正在运行的任务；调用前必须先向用户说明影响并取得明确同意，再传 confirm=true。",
            schema,
            { argumentsJson, userId => executeTaskRpcSelect(argumentsJson, userId) }
        )
    }

    // ===== 工具声明：元数据刮削 =====

    private static func scrapeMetadataTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"target_type\":{\"type\":\"string\",\"enum\":[\"archive\",\"tankoubon\"],\"description\":\"刮削目标类型：archive 本地归档 / tankoubon 合集，默认 archive\"},\"target_id\":{\"type\":\"string\",\"description\":\"单个目标 ID（本地归档 arcid 或合集 tankoubon_id）\"},\"target_ids\":{\"type\":\"string\",\"description\":\"批量目标 ID：JSON 字符串数组或逗号分隔，会与 target_id 合并，最多 20 个\"},\"namespace\":{\"type\":\"string\",\"description\":\"Metadata 插件命名空间，可选；省略时自动使用唯一启用的 Metadata 插件\"},\"param\":{\"type\":\"string\",\"description\":\"传给插件的参数：普通字符串作为 oneshot 参数，JSON 对象字符串作为 extraParams 覆盖插件配置，可选\"},\"metadata\":{\"type\":\"string\",\"description\":\"已有元数据 JSON 对象字符串（作为插件输入），可选\"},\"write_back\":{\"type\":\"boolean\",\"description\":\"false（默认）预览：只运行插件并返回结果到任务输出，不修改数据库；true 写回：运行插件并自动把结果写回到归档/合集元数据\"},\"wait_seconds\":{\"type\":\"integer\",\"description\":\"等待任务完成的最长秒数，0-60，默认 0。预览等待后返回插件输出；写回等待顶层任务与回调写回任务完成\"}},\"required\":[]}"
        AiToolSpec(
            "lanlu_scrape_metadata",
            "运行 Metadata 插件对本地归档或合集进行元数据刮削（AI 可自行选择插件与目标）：默认预览不写库；write_back=true 会把插件结果写回元数据（与网页端刮削一致）。可用 lanlu_search/lanlu_archive_detail 选目标，lanlu_plugins 查看可用 Metadata 插件；namespace 省略时自动选唯一启用的 Metadata 插件。",
            schema,
            { argumentsJson, userId => executeScrapeMetadata(argumentsJson, userId) }
        )
    }

    // ===== 插件执行实现 =====

    private static func executePlugins(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "查看插件")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let token = firstNonEmpty([AiToolRegistry.stringField(args, "namespace"), AiToolRegistry.stringField(args, "name")])
        if (token.size > 0) {
            match (findPluginByToken(token)) {
                case Some(plugin) =>
                    let out = ByteBuffer()
                    let w = JsonWriter(out)
                    w.startObject()
                    w.writeName("success").writeValue(true)
                    w.writeName("plugin")
                    writePluginObject(w, plugin, true)
                    w.endObject()
                    w.flush()
                    return AiToolResult.ok(String.fromUtf8(readToEnd(out)))
                case None =>
                    return AiToolResult.error("Plugin not found: ${token}")
            }
        }

        let typeFilter = AiToolRegistry.stringField(args, "type").toAsciiLower()
        let hasEnabledFilter = args.contains("enabled")
        let enabledFilter = AiToolRegistry.boolField(args, "enabled", true)
        let filtered = ArrayList<PluginData>()
        for (p in PluginDao.getAllPlugins()) {
            if (typeFilter.size > 0 && p.plugin_type.toAsciiLower() != typeFilter) {
                continue
            }
            if (hasEnabledFilter && p.enabled != enabledFilter) {
                continue
            }
            filtered.add(p)
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("total").writeValue(filtered.size)
        w.writeName("plugins")
        w.startArray()
        for (p in filtered) {
            writePluginObject(w, p, false)
        }
        w.endArray()
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func writePluginObject(w: JsonWriter, plugin: PluginData, includeParameters: Bool): Unit {
        w.startObject()
        w.writeName("id").writeValue(plugin.id)
        w.writeName("name").writeValue(plugin.name)
        w.writeName("namespace").writeValue(plugin.namespace)
        w.writeName("version").writeValue(plugin.version)
        w.writeName("plugin_type").writeValue(plugin.plugin_type)
        w.writeName("enabled").writeValue(plugin.enabled)
        w.writeName("installed").writeValue(plugin.installed)
        w.writeName("has_schema").writeValue(plugin.has_schema)
        w.writeName("description").writeValue(plugin.description)
        w.writeName("author").writeValue(plugin.author)
        w.writeName("tags").writeValue(plugin.tags)
        w.writeName("url_regex").writeValue(plugin.url_regex)
        w.writeName("source_id_regex").writeValue(plugin.source_id_regex)
        w.writeName("update_url").writeValue(plugin.update_url)
        w.writeName("entry").writeValue(plugin.entry)
        w.writeName("permissions")
        w.startArray()
        for (part in plugin.permissions.split(",")) {
            let trimmed = part.trimAscii()
            if (trimmed.size > 0) {
                w.writeValue(trimmed)
            }
        }
        w.endArray()
        if (includeParameters) {
            let rawParams = plugin.parameters.trimAscii()
            w.writeName("parameters")
            if (rawParams.size > 0 && ((rawParams.startsWith("[") && rawParams.endsWith("]")) || (rawParams.startsWith("{") && rawParams.endsWith("}")))) {
                w.jsonValue(rawParams)
            } else {
                w.writeValue(plugin.parameters)
            }
        }
        w.endObject()
    }

    private static func executePluginCatalog(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "查看在线插件目录")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let query = firstNonEmpty([AiToolRegistry.stringField(args, "query"), AiToolRegistry.stringField(args, "name"), AiToolRegistry.stringField(args, "namespace")]).toAsciiLower()
        let typeFilter = AiToolRegistry.stringField(args, "type").toAsciiLower()
        let sourceFilter = normalizeSourceUrl(AiToolRegistry.stringField(args, "source_url"))
        let (sources, sourceErr) = resolvePluginSources(sourceFilter)
        if (sourceErr.size > 0) {
            return AiToolResult.error(sourceErr)
        }
        if (sources.size == 0) {
            return AiToolResult.error("未配置插件源 URL（系统设置 PLUGIN_SOURCE_URL）。")
        }
        let installedNamespaces = HashSet<String>()
        for (p in PluginDao.getAllPlugins()) {
            installedNamespaces.add(p.namespace.toAsciiLower())
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("sources")
        w.startArray()
        for (source in sources) {
            let (ok, catalog, err) = PluginManagerService.fetchPluginCatalog(source)
            w.startObject()
            w.writeName("url").writeValue(source)
            w.writeName("ok").writeValue(ok)
            if (!ok) {
                w.writeName("error").writeValue(err)
            } else {
                let entries = parseCatalogEntries(catalog, source)
                let matched = ArrayList<HashMap<String, String>>()
                for (entry in entries) {
                    if (typeFilter.size > 0 && (entry.get("type") ?? "").trimAscii().toAsciiLower() != typeFilter) {
                        continue
                    }
                    if (query.size > 0) {
                        let haystack = ((entry.get("plugin") ?? "") + " " + (entry.get("artifact") ?? "") + " " + (entry.get("namespace") ?? "") + " " + (entry.get("name") ?? "") + " " + (entry.get("description") ?? "")).toAsciiLower()
                        if (!haystack.contains(query)) {
                            continue
                        }
                    }
                    matched.add(entry)
                }
                w.writeName("entries")
                w.startArray()
                for (entry in matched) {
                    let ns = catalogEntryNamespace(entry)
                    let asset = catalogEntryAsset(entry)
                    let url = if (source.endsWith("/")) { "${source}${asset}" } else { "${source}/${asset}" }
                    w.startObject()
                    w.writeName("name").writeValue(catalogEntryDisplayName(entry))
                    w.writeName("namespace").writeValue(ns)
                    w.writeName("version").writeValue((entry.get("version") ?? "").trimAscii())
                    w.writeName("type").writeValue((entry.get("type") ?? "").trimAscii())
                    w.writeName("description").writeValue((entry.get("description") ?? "").trimAscii())
                    w.writeName("author").writeValue((entry.get("author") ?? "").trimAscii())
                    w.writeName("tags").writeValue((entry.get("tags") ?? "").trimAscii())
                    w.writeName("asset").writeValue(asset)
                    w.writeName("url").writeValue(url)
                    w.writeName("source_url").writeValue(source)
                    w.writeName("size_bytes").writeValue((entry.get("size_bytes") ?? "").trimAscii())
                    w.writeName("installed").writeValue(ns.size > 0 && installedNamespaces.contains(ns))
                    let pre = (entry.get("pre") ?? "").trimAscii()
                    if (pre.size > 0) {
                        w.writeName("pre")
                        w.jsonValue(pre)
                    }
                    w.endObject()
                }
                w.endArray()
                w.writeName("total").writeValue(matched.size)
            }
            w.endObject()
        }
        w.endArray()
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executePluginSetEnabled(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "切换插件启用状态")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let token = AiToolRegistry.stringField(args, "namespace")
        if (token.size == 0) {
            return AiToolResult.error("Missing required parameter: namespace")
        }
        let pluginOpt = findPluginByToken(token)
        if (pluginOpt.isNone()) {
            return AiToolResult.error("Plugin not found: ${token}")
        }
        var plugin = PluginData()
        match (pluginOpt) {
            case Some(p) => plugin = p
            case None => ()
        }
        if (!args.contains("enabled")) {
            return AiToolResult.error("Missing required parameter: enabled")
        }
        let enabled = AiToolRegistry.boolField(args, "enabled", false)
        if (!PluginDao.setEnabled(plugin.namespace, enabled)) {
            return AiToolResult.error("Failed to update plugin enabled status: ${plugin.namespace}")
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("namespace").writeValue(plugin.namespace)
        w.writeName("enabled").writeValue(enabled)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executePluginUpdateConfig(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "更新插件配置")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let token = firstNonEmpty([AiToolRegistry.stringField(args, "namespace"), AiToolRegistry.stringField(args, "name")])
        if (token.size == 0) {
            return AiToolResult.error("Missing required parameter: namespace")
        }
        let pluginOpt = findPluginByToken(token)
        if (pluginOpt.isNone()) {
            return AiToolResult.error("Plugin not found: ${token}")
        }
        var plugin = PluginData()
        match (pluginOpt) {
            case Some(p) => plugin = p
            case None => ()
        }
        let rawParams = firstNonEmpty([AiToolRegistry.stringField(args, "parameters"), AiToolRegistry.stringField(args, "config")])
        if (rawParams.size == 0) {
            return AiToolResult.error("Missing required parameter: parameters")
        }
        if (!isJsonArrayOrObject(rawParams)) {
            return AiToolResult.error("parameters must be a JSON array or object string")
        }
        plugin.parameters = rawParams
        if (!PluginDao.update(plugin)) {
            return AiToolResult.error("Failed to update plugin configuration: ${plugin.namespace}")
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("namespace").writeValue(plugin.namespace)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executePluginInstall(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "安装插件")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        var url = AiToolRegistry.stringField(args, "url")
        if (url.size == 0) {
            let query = firstNonEmpty([
                AiToolRegistry.stringField(args, "namespace"),
                AiToolRegistry.stringField(args, "name"),
                AiToolRegistry.stringField(args, "plugin"),
                AiToolRegistry.stringField(args, "artifact")
            ])
            if (query.size == 0) {
                return AiToolResult.error("Missing required parameter: url (or namespace/name)")
            }
            let sourceFilter = normalizeSourceUrl(AiToolRegistry.stringField(args, "source_url"))
            let (sources, sourceErr) = resolvePluginSources(sourceFilter)
            if (sourceErr.size > 0) {
                return AiToolResult.error(sourceErr)
            }
            if (sources.size == 0) {
                return AiToolResult.error("未配置插件源 URL，且未提供直接下载 url。")
            }
            let lowerQuery = query.toAsciiLower()
            let matches = ArrayList<HashMap<String, String>>()
            for (source in sources) {
                let (ok, catalog, _) = PluginManagerService.fetchPluginCatalog(source)
                if (!ok) {
                    continue
                }
                for (entry in parseCatalogEntries(catalog, source)) {
                    let ns = catalogEntryNamespace(entry)
                    let display = catalogEntryDisplayName(entry).toAsciiLower()
                    let pluginName = (entry.get("plugin") ?? "").toAsciiLower()
                    let artifact = (entry.get("artifact") ?? "").toAsciiLower()
                    let asset = catalogEntryAsset(entry).toAsciiLower()
                    if (lowerQuery == ns || lowerQuery == display || lowerQuery == pluginName || lowerQuery == artifact || lowerQuery == asset) {
                        matches.add(entry)
                    }
                }
            }
            if (matches.size == 0) {
                return AiToolResult.error("未在在线插件目录中找到插件：${query}。可先用 lanlu_plugin_catalog 查看可用插件。")
            }
            if (matches.size > 1) {
                var candidates = ""
                for (i in 0..matches.size) {
                    if (i > 0) { candidates += "、" }
                    let src = (matches[i].get("source_url") ?? "")
                    let asset = catalogEntryAsset(matches[i])
                    candidates += "${src}/${asset}"
                }
                return AiToolResult.error("匹配到多个插件，请改用 url 或 source_url 指定：${candidates}")
            }
            let source = (matches[0].get("source_url") ?? "")
            let asset = catalogEntryAsset(matches[0])
            url = if (source.endsWith("/")) { "${source}${asset}" } else { "${source}/${asset}" }
        }
        if (!url.toAsciiLower().endsWith(".wasm")) {
            return AiToolResult.error("URL must point to a .wasm file")
        }
        let r = PluginManagerService.installFromUrl(url)
        if (!r.success) {
            return AiToolResult.error(r.message)
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("message").writeValue(r.message)
        w.writeName("namespace").writeValue(r.namespace)
        w.writeName("plugin_type").writeValue(r.plugin_type)
        w.writeName("filename").writeValue(r.filename)
        w.writeName("old_version").writeValue(r.old_version)
        w.writeName("new_version").writeValue(r.new_version)
        w.writeName("clear_parameters").writeValue(r.clear_parameters)
        w.writeName("reason").writeValue(r.reason)
        w.writeName("scan_task_id").writeValue(r.scan_task_id)
        w.writeName("url").writeValue(url)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executePluginUpdate(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "更新插件")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let token = AiToolRegistry.stringField(args, "namespace")
        if (token.size == 0) {
            return AiToolResult.error("Missing required parameter: namespace")
        }
        let pluginOpt = findPluginByToken(token)
        if (pluginOpt.isNone()) {
            return AiToolResult.error("Plugin not found: ${token}")
        }
        var ns = token
        match (pluginOpt) {
            case Some(p) => ns = p.namespace
            case None => ()
        }
        let force = AiToolRegistry.boolField(args, "force", false)
        let r = PluginManagerService.updateFromDatabase(ns, force: force)
        if (!r.success) {
            return AiToolResult.error(r.message)
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("message").writeValue(r.message)
        w.writeName("namespace").writeValue(r.namespace)
        w.writeName("old_version").writeValue(r.old_version)
        w.writeName("new_version").writeValue(r.new_version)
        w.writeName("clear_parameters").writeValue(r.clear_parameters)
        w.writeName("reason").writeValue(r.reason)
        w.writeName("scan_task_id").writeValue(r.scan_task_id)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executePluginCheckUpdate(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "检查插件更新")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let token = AiToolRegistry.stringField(args, "namespace")
        if (token.size == 0) {
            return AiToolResult.error("Missing required parameter: namespace")
        }
        let pluginOpt = findPluginByToken(token)
        if (pluginOpt.isNone()) {
            return AiToolResult.error("Plugin not found: ${token}")
        }
        var ns = token
        match (pluginOpt) {
            case Some(p) => ns = p.namespace
            case None => ()
        }
        let force = AiToolRegistry.boolField(args, "force", false)
        let r = PluginManagerService.checkUpdateFromDatabase(ns, force: force)
        if (!r.success) {
            return AiToolResult.error(r.message)
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("message").writeValue(r.message)
        w.writeName("namespace").writeValue(r.namespace)
        w.writeName("update_url").writeValue(r.update_url)
        w.writeName("has_update").writeValue(r.has_update)
        w.writeName("old_version").writeValue(r.old_version)
        w.writeName("new_version").writeValue(r.new_version)
        w.writeName("clear_parameters").writeValue(r.clear_parameters)
        w.writeName("reason").writeValue(r.reason)
        w.writeName("old_etag").writeValue(r.old_etag)
        w.writeName("new_etag").writeValue(r.new_etag)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executePluginDelete(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "删除插件")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let token = AiToolRegistry.stringField(args, "namespace")
        if (token.size == 0) {
            return AiToolResult.error("Missing required parameter: namespace")
        }
        let pluginOpt = findPluginByToken(token)
        if (pluginOpt.isNone()) {
            return AiToolResult.error("Plugin not found: ${token}")
        }
        var ns = token
        match (pluginOpt) {
            case Some(p) => ns = p.namespace
            case None => ()
        }
        let confirmErr = requireConfirm(args, "删除插件 ${ns}")
        if (confirmErr.size > 0) {
            return AiToolResult.error(confirmErr)
        }
        let err = PluginManagerService.deletePlugin(ns)
        if (err.size > 0) {
            return AiToolResult.error(err)
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("namespace").writeValue(ns)
        w.writeName("deleted").writeValue(true)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executePluginScan(userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "触发插件扫描")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let taskId = CronService.getInstance().triggerPluginScan(priority: 50, triggerSource: "ai_assistant")
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(taskId > 0)
        w.writeName("task_id").writeValue(taskId)
        w.writeName("task_type").writeValue("scan_plugins")
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    // ===== 定时任务执行实现 =====

    private static func executeCronTasks(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "查看定时任务")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let service = CronService.getInstance()
        let idRaw = firstNonEmpty([AiToolRegistry.stringField(args, "id"), AiToolRegistry.stringField(args, "task_id")])
        if (idRaw.size > 0) {
            let id = parsePositiveInt64(idRaw)
            if (id <= 0) {
                return AiToolResult.error("Invalid task id: ${idRaw}")
            }
            match (service.getScheduledTask(id)) {
                case Some(task) =>
                    let out = ByteBuffer()
                    let w = JsonWriter(out)
                    w.startObject()
                    w.writeName("success").writeValue(true)
                    w.writeName("task").jsonValue(task.toJson())
                    w.endObject()
                    w.flush()
                    return AiToolResult.ok(String.fromUtf8(readToEnd(out)))
                case None =>
                    return AiToolResult.error("Scheduled task not found: ${id}")
            }
        }
        let typeFilter = AiToolRegistry.stringField(args, "task_type").toAsciiLower()
        let enabledOnly = AiToolRegistry.boolField(args, "enabled_only", false)
        let page = service.getScheduledTasks(1, 100)
        let filtered = ArrayList<ScheduledTask>()
        for (task in page.tasks) {
            if (typeFilter.size > 0 && task.taskType.toAsciiLower() != typeFilter) {
                continue
            }
            if (enabledOnly && !task.enabled) {
                continue
            }
            filtered.add(task)
        }
        let status = service.getStatus()
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("service_status")
        w.jsonValue(status.toJson())
        w.writeName("supported_task_types")
        w.startArray()
        for (t in TaskPoolService.getSupportedTaskTypes()) {
            w.writeValue(t)
        }
        w.endArray()
        w.writeName("total").writeValue(filtered.size)
        w.writeName("tasks")
        w.startArray()
        for (task in filtered) {
            w.jsonValue(task.toJson())
        }
        w.endArray()
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executeCronValidate(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "校验 cron 表达式")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let expr = firstNonEmpty([
            AiToolRegistry.stringField(args, "expression"),
            AiToolRegistry.stringField(args, "cron_expression"),
            AiToolRegistry.stringField(args, "cronExpression")
        ])
        if (expr.size == 0) {
            return AiToolResult.error("Missing required parameter: expression")
        }
        let result = CronService.getInstance().validateCronExpression(expr)
        AiToolResult.ok(result.toJson())
    }

    private static func executeCronCreate(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "创建定时任务")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let name = AiToolRegistry.stringField(args, "name")
        let expr = firstNonEmpty([
            AiToolRegistry.stringField(args, "cron_expression"),
            AiToolRegistry.stringField(args, "cronExpression"),
            AiToolRegistry.stringField(args, "expression")
        ])
        let taskType = firstNonEmpty([AiToolRegistry.stringField(args, "task_type"), AiToolRegistry.stringField(args, "taskType")])
        if (name.size == 0) {
            return AiToolResult.error("Missing required parameter: name")
        }
        if (expr.size == 0) {
            return AiToolResult.error("Missing required parameter: cron_expression")
        }
        if (taskType.size == 0) {
            return AiToolResult.error("Missing required parameter: task_type")
        }
        let service = CronService.getInstance()
        let validation = service.validateCronExpression(expr)
        if (!validation.valid) {
            return AiToolResult.error("Invalid cron expression: ${validation.error}")
        }
        let params = firstNonEmpty([
            AiToolRegistry.stringField(args, "task_parameters"),
            AiToolRegistry.stringField(args, "taskParameters")
        ])
        let enabled = AiToolRegistry.boolField(args, "enabled", true)
        let priority = Int32(AiToolRegistry.intField(args, "priority", 50, 0, 100))
        let timeoutSeconds = Int32(AiToolRegistry.intField(args, "timeout_seconds", 3600, 1, 864000))
        match (service.createScheduledTask(name, expr, taskType,
            taskParameters: params, enabled: enabled, priority: priority, timeoutSeconds: timeoutSeconds)) {
            case Some(task) =>
                let out = ByteBuffer()
                let w = JsonWriter(out)
                w.startObject()
                w.writeName("success").writeValue(true)
                w.writeName("task").jsonValue(task.toJson())
                w.endObject()
                w.flush()
                AiToolResult.ok(String.fromUtf8(readToEnd(out)))
            case None =>
                AiToolResult.error("Failed to create scheduled task")
        }
    }

    private static func executeCronUpdate(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "更新定时任务")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let idRaw = firstNonEmpty([AiToolRegistry.stringField(args, "id"), AiToolRegistry.stringField(args, "task_id")])
        if (idRaw.size == 0) {
            return AiToolResult.error("Missing required parameter: id")
        }
        let id = parsePositiveInt64(idRaw)
        if (id <= 0) {
            return AiToolResult.error("Invalid task id: ${idRaw}")
        }
        let service = CronService.getInstance()
        let existingOpt = service.getScheduledTask(id)
        if (existingOpt.isNone()) {
            return AiToolResult.error("Scheduled task not found: ${id}")
        }
        var task = ScheduledTask()
        match (existingOpt) {
            case Some(t) => task = t
            case None => ()
        }
        let name = AiToolRegistry.stringField(args, "name")
        if (name.size > 0) {
            task.name = name
        }
        let expr = firstNonEmpty([
            AiToolRegistry.stringField(args, "cron_expression"),
            AiToolRegistry.stringField(args, "cronExpression"),
            AiToolRegistry.stringField(args, "expression")
        ])
        if (expr.size > 0) {
            let validation = service.validateCronExpression(expr)
            if (!validation.valid) {
                return AiToolResult.error("Invalid cron expression: ${validation.error}")
            }
            task.cronExpression = expr
        }
        let taskType = firstNonEmpty([AiToolRegistry.stringField(args, "task_type"), AiToolRegistry.stringField(args, "taskType")])
        if (taskType.size > 0) {
            task.taskType = taskType
        }
        if (args.contains("task_parameters") || args.contains("taskParameters")) {
            task.taskParameters = firstNonEmpty([
                AiToolRegistry.stringField(args, "task_parameters"),
                AiToolRegistry.stringField(args, "taskParameters")
            ])
        }
        if (args.contains("enabled")) {
            task.enabled = AiToolRegistry.boolField(args, "enabled", task.enabled)
        }
        if (args.contains("priority")) {
            task.priority = Int32(AiToolRegistry.intField(args, "priority", Int64(task.priority), 0, 100))
        }
        if (args.contains("timeout_seconds")) {
            task.timeoutSeconds = Int32(AiToolRegistry.intField(args, "timeout_seconds", Int64(task.timeoutSeconds), 1, 864000))
        }
        if (!service.updateScheduledTask(task)) {
            return AiToolResult.error("Failed to update scheduled task: ${id}")
        }
        var updated = task
        match (service.getScheduledTask(id)) {
            case Some(t) => updated = t
            case None => ()
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("task").jsonValue(updated.toJson())
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executeCronDelete(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "删除定时任务")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let idRaw = firstNonEmpty([AiToolRegistry.stringField(args, "id"), AiToolRegistry.stringField(args, "task_id")])
        if (idRaw.size == 0) {
            return AiToolResult.error("Missing required parameter: id")
        }
        let id = parsePositiveInt64(idRaw)
        if (id <= 0) {
            return AiToolResult.error("Invalid task id: ${idRaw}")
        }
        let service = CronService.getInstance()
        let existingOpt = service.getScheduledTask(id)
        if (existingOpt.isNone()) {
            return AiToolResult.error("Scheduled task not found: ${id}")
        }
        var taskName = ""
        match (existingOpt) {
            case Some(t) => taskName = t.name
            case None => ()
        }
        let confirmErr = requireConfirm(args, "删除定时任务 ${taskName}（id=${id}）")
        if (confirmErr.size > 0) {
            return AiToolResult.error(confirmErr)
        }
        if (!service.deleteScheduledTask(id)) {
            return AiToolResult.error("Failed to delete scheduled task: ${id}")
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

    private static func executeCronSetEnabled(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "启停定时任务")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let idRaw = firstNonEmpty([AiToolRegistry.stringField(args, "id"), AiToolRegistry.stringField(args, "task_id")])
        if (idRaw.size == 0) {
            return AiToolResult.error("Missing required parameter: id")
        }
        let id = parsePositiveInt64(idRaw)
        if (id <= 0) {
            return AiToolResult.error("Invalid task id: ${idRaw}")
        }
        if (!args.contains("enabled")) {
            return AiToolResult.error("Missing required parameter: enabled")
        }
        let enabled = AiToolRegistry.boolField(args, "enabled", true)
        let service = CronService.getInstance()
        if (service.getScheduledTask(id).isNone()) {
            return AiToolResult.error("Scheduled task not found: ${id}")
        }
        let ok = if (enabled) { service.enableScheduledTask(id) } else { service.disableScheduledTask(id) }
        if (!ok) {
            return AiToolResult.error("Failed to update scheduled task enabled state: ${id}")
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

    private static func executeCronTrigger(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "触发定时任务")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let idRaw = firstNonEmpty([AiToolRegistry.stringField(args, "id"), AiToolRegistry.stringField(args, "task_id")])
        if (idRaw.size == 0) {
            return AiToolResult.error("Missing required parameter: id")
        }
        let id = parsePositiveInt64(idRaw)
        if (id <= 0) {
            return AiToolResult.error("Invalid task id: ${idRaw}")
        }
        let service = CronService.getInstance()
        if (service.getScheduledTask(id).isNone()) {
            return AiToolResult.error("Scheduled task not found: ${id}")
        }
        if (!service.triggerTaskNow(id)) {
            return AiToolResult.error("Failed to trigger scheduled task: ${id}")
        }
        let recent = TaskDao.getTasksByTriggerSource("cron:${id}", 5)
        var taskId: Int64 = 0
        var taskStatus = ""
        if (recent.size > 0) {
            taskId = recent[0].id
            taskStatus = recent[0].status
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("scheduled_task_id").writeValue(id)
        w.writeName("task_id").writeValue(taskId)
        w.writeName("task_status").writeValue(taskStatus)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executeCronService(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "管理定时任务调度服务")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        var action = AiToolRegistry.stringField(args, "action").toAsciiLower()
        if (action.size == 0) {
            action = "status"
        }
        let service = CronService.getInstance()
        if (action == "start") {
            service.start()
        } else if (action == "stop") {
            service.stop()
        } else if (action != "status") {
            return AiToolResult.error("Invalid action: ${action} (expected status/start/stop)")
        }
        let status = service.getStatus()
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("action").writeValue(action)
        w.writeName("status")
        w.jsonValue(status.toJson())
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    // ===== 任务池执行实现 =====

    private static func executeTasks(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "查看任务池")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let idRaw = firstNonEmpty([AiToolRegistry.stringField(args, "id"), AiToolRegistry.stringField(args, "task_id")])
        if (idRaw.size > 0) {
            let id = parsePositiveInt64(idRaw)
            if (id <= 0) {
                return AiToolResult.error("Invalid task id: ${idRaw}")
            }
            let task = TaskDao.getTaskDataById(id)
            if (task.id == 0) {
                return AiToolResult.error("Task not found: ${id}")
            }
            let output = TaskIO.readOutput(id, maxBytes: 16 * 1024)
            let logTail = TaskIO.readLog(id, maxBytes: 4 * 1024)
            let out = ByteBuffer()
            let w = JsonWriter(out)
            w.startObject()
            w.writeName("success").writeValue(true)
            w.writeName("task")
            writeTaskObject(w, task, output, logTail, true)
            w.endObject()
            w.flush()
            return AiToolResult.ok(String.fromUtf8(readToEnd(out)))
        }
        var status = AiToolRegistry.stringField(args, "status").toAsciiLower()
        if (status == "all") {
            status = ""
        }
        if (status.size > 0 && !isValidTaskStatus(status)) {
            return AiToolResult.error("Invalid status: ${status}")
        }
        let typeFilter = AiToolRegistry.stringField(args, "task_type").toAsciiLower()
        let page = Int32(AiToolRegistry.intField(args, "page", 1, 1, 10000))
        let pageSize = Int32(AiToolRegistry.intField(args, "page_size", 10, 1, 50))
        var tasks: Array<TaskData> = Array<TaskData>()
        var total: Int32 = 0
        if (typeFilter.size == 0) {
            let offset = (page - 1) * pageSize
            if (status.size > 0) {
                total = TaskDao.getTaskCountByStatus(status)
                tasks = TaskDao.getTasksWithPaginationByStatus(offset, pageSize, status)
            } else {
                total = TaskDao.getTaskCount()
                tasks = TaskDao.getTasksWithPagination(offset, pageSize)
            }
        } else {
            let scanLimit: Int32 = 300
            let scanned = if (status.size > 0) {
                TaskDao.getTasksWithPaginationByStatus(0, scanLimit, status)
            } else {
                TaskDao.getTasksWithPagination(0, scanLimit)
            }
            let matched = ArrayList<TaskData>()
            for (t in scanned) {
                if (t.taskType.toAsciiLower() == typeFilter) {
                    matched.add(t)
                }
            }
            total = Int32(matched.size)
            let start: Int64 = Int64(page - 1) * Int64(pageSize)
            let list = ArrayList<TaskData>()
            var idx: Int64 = start
            while (idx < matched.size && list.size < Int64(pageSize)) {
                list.add(matched[idx])
                idx += 1
            }
            tasks = list.toArray()
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("total").writeValue(total)
        w.writeName("page").writeValue(page)
        w.writeName("page_size").writeValue(pageSize)
        w.writeName("tasks")
        w.startArray()
        for (t in tasks) {
            writeTaskObject(w, t, "", "", false)
        }
        w.endArray()
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func writeTaskObject(w: JsonWriter, task: TaskData, output: String, logTail: String, includeDetail: Bool): Unit {
        w.startObject()
        w.writeName("id").writeValue(task.id)
        w.writeName("name").writeValue(task.name)
        w.writeName("task_type").writeValue(task.taskType)
        w.writeName("status").writeValue(task.status)
        w.writeName("progress").writeValue(task.progress)
        w.writeName("message").writeValue(task.message)
        w.writeName("plugin_namespace").writeValue(task.pluginNamespace)
        w.writeName("trigger_source").writeValue(task.triggerSource)
        w.writeName("group_id").writeValue(task.groupId)
        w.writeName("priority").writeValue(task.priority)
        w.writeName("created_at").writeValue(task.createdAt)
        w.writeName("started_at").writeValue(task.startedAt)
        w.writeName("completed_at").writeValue(task.completedAt)
        w.writeName("phase").writeValue(task.phase)
        if (task.waitingReason.size > 0) {
            w.writeName("waiting_reason").writeValue(task.waitingReason)
        }
        if (task.waitForTaskId > 0) {
            w.writeName("wait_for_task_id").writeValue(task.waitForTaskId)
        }
        if (includeDetail) {
            w.writeName("parameters").writeValue(task.parameters)
            let effectiveOutput = if (output.size > 0) { output } else { task.result }
            w.writeName("output").writeValue(effectiveOutput)
            w.writeName("log_tail").writeValue(logTail)
            w.writeName("last_error").writeValue(task.lastError)
        }
        w.endObject()
    }

    private static func executeTaskCancel(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "取消任务")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let idRaw = firstNonEmpty([AiToolRegistry.stringField(args, "id"), AiToolRegistry.stringField(args, "task_id")])
        if (idRaw.size == 0) {
            return AiToolResult.error("Missing required parameter: id")
        }
        let id = parsePositiveInt64(idRaw)
        if (id <= 0) {
            return AiToolResult.error("Invalid task id: ${idRaw}")
        }
        let task = TaskDao.getTaskDataById(id)
        if (task.id == 0) {
            return AiToolResult.error("Task not found: ${id}")
        }
        let s = task.status.trimAscii().toAsciiLower()
        if (!(s == "pending" || s == "running" || s == "waiting")) {
            return AiToolResult.error("Task cannot be cancelled (status: ${task.status})")
        }
        if (!TaskDao.updateTaskStatus(id, "stopped", "Task cancelled by AI assistant", 0)) {
            return AiToolResult.error("Failed to cancel task: ${id}")
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("id").writeValue(id)
        w.writeName("status").writeValue("stopped")
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executeTaskRetry(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "重试任务")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let idRaw = firstNonEmpty([AiToolRegistry.stringField(args, "id"), AiToolRegistry.stringField(args, "task_id")])
        if (idRaw.size == 0) {
            return AiToolResult.error("Missing required parameter: id")
        }
        let id = parsePositiveInt64(idRaw)
        if (id <= 0) {
            return AiToolResult.error("Invalid task id: ${idRaw}")
        }
        let task = TaskDao.getTaskDataById(id)
        if (task.id == 0) {
            return AiToolResult.error("Task not found: ${id}")
        }
        let s = task.status.trimAscii().toAsciiLower()
        if (!(s == "failed" || s == "stopped")) {
            return AiToolResult.error("Task cannot be retried (status: ${task.status})")
        }
        let newTask = TaskModel.createTaskWithOptions(task.name, task.taskType, task.parameters, task.priority, task.groupId, "manual")
        if (newTask.id <= 0) {
            return AiToolResult.error("Failed to create retry task")
        }
        TaskPoolService.getInstance().notifyTaskAvailable()
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("original_task_id").writeValue(id)
        w.writeName("new_task_id").writeValue(newTask.id)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executeTaskMetrics(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "查看任务指标")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("generated_at_ms").writeValue(TaskMetrics.nowMs())
        w.writeName("scheduler")
        TaskMetrics.writeJson(w)
        w.writeName("queue").startArray()
        let stats = TaskDao.getActiveQueueStats()
        for ((status, taskType, count, oldestAgeMs) in stats) {
            w.startObject()
            w.writeName("status").writeValue(status)
            w.writeName("task_type").writeValue(taskType)
            w.writeName("count").writeValue(count)
            w.writeName("oldest_age_ms").writeValue(oldestAgeMs)
            w.endObject()
        }
        w.endArray()
        w.writeName("recent_failures").startArray()
        let failed = TaskDao.getRecentFailedStats(60)
        for ((failedTaskType, failedCount) in failed) {
            w.startObject()
            w.writeName("task_type").writeValue(failedTaskType)
            w.writeName("failed_count").writeValue(failedCount)
            w.endObject()
        }
        w.endArray()
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executeTaskRpcSelect(argumentsJson: String, userId: Int64): AiToolResult {
        let adminErr = requireAdmin(userId, "回应任务 RPC 选择请求")
        if (adminErr.size > 0) {
            return AiToolResult.error(adminErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let idRaw = firstNonEmpty([AiToolRegistry.stringField(args, "task_id"), AiToolRegistry.stringField(args, "id")])
        if (idRaw.size == 0) {
            return AiToolResult.error("Missing required parameter: task_id")
        }
        let taskId = parsePositiveInt64(idRaw)
        if (taskId <= 0) {
            return AiToolResult.error("Invalid task id: " + idRaw)
        }
        let requestId = AiToolRegistry.stringField(args, "request_id")
        if (requestId.size == 0) {
            return AiToolResult.error("Missing required parameter: request_id")
        }
        let confirmErr = requireConfirm(args, "回应任务 RPC 选择请求")
        if (confirmErr.size > 0) {
            return AiToolResult.error(confirmErr)
        }
        let abort = AiToolRegistry.boolField(args, "abort", false)
        var selectedIndex: Int32 = -1
        if (!abort) {
            let indexRaw = AiToolRegistry.stringField(args, "selected_index")
            if (indexRaw.size == 0) {
                return AiToolResult.error("Missing required parameter: selected_index (或传 abort=true)")
            }
            try {
                selectedIndex = Int32.parse(indexRaw)
            } catch (_: Exception) {
                return AiToolResult.error("Invalid selected_index: " + indexRaw)
            }
            if (selectedIndex < 0) {
                return AiToolResult.error("Invalid selected_index: " + indexRaw)
            }
        }
        var ok = false
        var msg = "request not found"
        if (abort) {
            let (wasmOk, wasmMsg) = WasmHostBridge.abortRpcSelect(taskId, requestId)
            ok = wasmOk
            msg = wasmMsg
        } else {
            let (wasmOk, wasmMsg) = WasmHostBridge.resolveRpcSelect(taskId, requestId, selectedIndex)
            ok = wasmOk
            msg = wasmMsg
        }
        if (!ok) {
            return AiToolResult.error("RPC select failed: " + msg)
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("task_id").writeValue(taskId)
        w.writeName("request_id").writeValue(requestId)
        w.writeName("aborted").writeValue(abort)
        if (!abort) {
            w.writeName("selected_index").writeValue(selectedIndex)
        }
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    // ===== 元数据刮削执行实现 =====

    private static func executeScrapeMetadata(argumentsJson: String, userId: Int64): AiToolResult {
        if (userId <= 0) {
            return AiToolResult.error("需要登录后才能执行元数据刮削。")
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        var targetType = firstNonEmpty([AiToolRegistry.stringField(args, "target_type"), AiToolRegistry.stringField(args, "targetType")]).toAsciiLower()
        if (targetType.size == 0) {
            targetType = "archive"
        }
        if (targetType == "tank") {
            targetType = "tankoubon"
        }
        if (targetType != "archive" && targetType != "tankoubon") {
            return AiToolResult.error("Invalid target_type: ${targetType} (expected archive or tankoubon)")
        }
        let ids = parseTargetIds(args)
        if (ids.size == 0) {
            return AiToolResult.error("Missing required parameter: target_id (or target_ids)")
        }
        if (ids.size > 20) {
            return AiToolResult.error("一次最多刮削 20 个目标")
        }
        let metadataRaw = firstNonEmpty([AiToolRegistry.stringField(args, "metadata")])
        var metadataJson = ""
        if (metadataRaw.size > 0) {
            if (!isJsonObject(metadataRaw)) {
                return AiToolResult.error("metadata must be a JSON object string")
            }
            metadataJson = metadataRaw
        }
        let writeBack = AiToolRegistry.boolField(args, "write_back", false)
        let waitSeconds = AiToolRegistry.intField(args, "wait_seconds", 0, 0, 60)
        let param = firstNonEmpty([AiToolRegistry.stringField(args, "param")])

        let (namespace, nsErr) = resolveMetadataNamespace(AiToolRegistry.stringField(args, "namespace"))
        if (nsErr.size > 0) {
            return AiToolResult.error(nsErr)
        }

        // 先校验全部目标，避免部分创建任务
        for (id in ids) {
            let targetErr = validateScrapeTarget(targetType, id)
            if (targetErr.size > 0) {
                return AiToolResult.error(targetErr)
            }
        }

        let overallDeadline = currentTimeMillis() + waitSeconds * 1000
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("target_type").writeValue(targetType)
        w.writeName("namespace").writeValue(namespace)
        w.writeName("write_back").writeValue(writeBack)
        w.writeName("count").writeValue(ids.size)
        w.writeName("wait_seconds").writeValue(waitSeconds)
        w.writeName("results")
        w.startArray()
        for (id in ids) {
            let jobId = if (writeBack) {
                createMetadataWriteBackTask(targetType, id, namespace, param, metadataJson)
            } else {
                createMetadataPreviewTask(targetType, id, namespace, param, metadataJson)
            }
            if (jobId <= 0) {
                return AiToolResult.error("Failed to create metadata task for ${targetType}:${id}")
            }
            let taskType = if (writeBack) { "metadata_plugin" } else { PluginTaskService.getRunnerTaskType() }
            var latest = TaskDao.getTaskDataById(jobId)
            if (waitSeconds > 0) {
                latest = waitForTaskTerminal(jobId, overallDeadline)
            }
            let jobOutput = if (waitSeconds > 0 || isTerminalTaskStatus(latest.status)) {
                readOutputWithRetry(jobId)
            } else {
                TaskIO.readOutput(jobId, maxBytes: 16 * 1024)
            }
            w.startObject()
            w.writeName("target_type").writeValue(targetType)
            w.writeName("target_id").writeValue(id)
            w.writeName("namespace").writeValue(namespace)
            w.writeName("write_back").writeValue(writeBack)
            w.writeName("job").writeValue(jobId)
            w.writeName("task_type").writeValue(taskType)
            w.writeName("status").writeValue(latest.status)
            w.writeName("progress").writeValue(latest.progress)
            w.writeName("message").writeValue(latest.message)
            if (jobOutput.size > 0 && (waitSeconds > 0 || isTerminalTaskStatus(latest.status))) {
                w.writeName("output").writeValue(jobOutput)
            }
            if (waitSeconds > 0) {
                let jobLog = TaskIO.readLog(jobId, maxBytes: 2 * 1024)
                if (jobLog.size > 0) {
                    w.writeName("log_tail").writeValue(jobLog)
                }
            }
            if (writeBack) {
                let parsed = AiToolRegistry.parseObjectFields(jobOutput)
                let pluginTaskId = parsePositiveInt64(parsed.get("plugin_task_id") ?? "")
                let callbackTaskId = parsePositiveInt64(parsed.get("callback_task_id") ?? "")
                if (pluginTaskId > 0) {
                    w.writeName("plugin_task_id").writeValue(pluginTaskId)
                }
                if (callbackTaskId > 0) {
                    w.writeName("callback_task_id").writeValue(callbackTaskId)
                    if (waitSeconds > 0) {
                        var callbackTask = TaskDao.getTaskDataById(callbackTaskId)
                        if (!isTerminalTaskStatus(callbackTask.status) && currentTimeMillis() < overallDeadline) {
                            callbackTask = waitForTaskTerminal(callbackTaskId, overallDeadline)
                        }
                        let callbackOutput = TaskIO.readOutput(callbackTaskId, maxBytes: 16 * 1024)
                        w.writeName("callback")
                        w.startObject()
                        w.writeName("id").writeValue(callbackTaskId)
                        w.writeName("status").writeValue(callbackTask.status)
                        w.writeName("progress").writeValue(callbackTask.progress)
                        w.writeName("message").writeValue(callbackTask.message)
                        w.writeName("output").writeValue(callbackOutput)
                        let cbLog = TaskIO.readLog(callbackTaskId, maxBytes: 2 * 1024)
                        if (cbLog.size > 0) {
                            w.writeName("log_tail").writeValue(cbLog)
                        }
                        w.endObject()
                    }
                }
            }
            w.endObject()
        }
        w.endArray()
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func createMetadataPreviewTask(targetType: String, targetId: String, namespace: String, param: String, metadataJson: String): Int64 {
        let (oneshotOpt, extraParamsOpt) = splitParam(param)
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("pluginNamespace").writeValue(namespace)
        w.writeName("pluginType").writeValue("Metadata")
        w.writeName("action").writeValue("run")
        w.writeName("targetType").writeValue(targetType)
        w.writeName("targetId").writeValue(targetId)
        match (oneshotOpt) {
            case Some(v) => w.writeName("oneshotParam").writeValue(v)
            case None => ()
        }
        match (extraParamsOpt) {
            case Some(v) => w.writeName("extraParams").writeValue(v)
            case None => ()
        }
        if (metadataJson.size > 0) {
            w.writeName("metadata").jsonValue(metadataJson)
        }
        w.writeName("groupId").writeValue(targetId)
        w.endObject()
        w.flush()
        let params = String.fromUtf8(readToEnd(out))
        let taskType = PluginTaskService.getRunnerTaskType()
        let task = TaskModel.createTaskWithOptions(
            "元数据插件执行(预览)",
            taskType,
            params,
            50i32,
            targetId,
            "metadata_plugin_preview"
        )
        if (task.id > 0) {
            TaskIO.appendLog(task.id, "enqueued ${taskType}(metadata preview) target_type=${targetType} target_id=${targetId} namespace=${namespace}")
            TaskPoolService.getInstance().notifyTaskAvailable()
        }
        task.id
    }

    private static func createMetadataWriteBackTask(targetType: String, targetId: String, namespace: String, param: String, metadataJson: String): Int64 {
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("target_type").writeValue(targetType)
        w.writeName("target_id").writeValue(targetId)
        w.writeName("namespace").writeValue(namespace)
        if (param.size > 0) {
            writeParamField(w, param)
        }
        if (metadataJson.size > 0) {
            w.writeName("metadata").jsonValue(metadataJson)
        }
        w.writeName("write_back").writeValue(1)
        w.endObject()
        w.flush()
        let params = String.fromUtf8(readToEnd(out))
        let task = TaskModel.createTaskWithOptions(
            "元数据插件执行(写回)",
            "metadata_plugin",
            params,
            50i32,
            "",
            "manual"
        )
        if (task.id > 0) {
            TaskIO.appendLog(task.id, "enqueued metadata_plugin(write_back=1) target_type=${targetType} target_id=${targetId} namespace=${namespace}")
            TaskPoolService.getInstance().notifyTaskAvailable()
        }
        task.id
    }

    private static func resolveMetadataNamespace(rawToken: String): (String, String) {
        let token = rawToken.trimAscii()
        let plugins = PluginDao.getPluginsByType("Metadata")
        if (token.size > 0) {
            let lower = token.toAsciiLower()
            for (p in plugins) {
                if (p.namespace == token || p.namespace.toAsciiLower() == lower || p.name == token || p.name.toAsciiLower() == lower) {
                    if (!p.enabled) {
                        return ("", "Metadata 插件 ${p.namespace} 当前已禁用，请先启用（lanlu_plugin_set_enabled）。")
                    }
                    return (p.namespace, "")
                }
            }
            let otherOpt = findPluginByToken(token)
            if (otherOpt.isSome()) {
                match (otherOpt) {
                    case Some(other) =>
                        return ("", "插件 ${other.namespace} 不是 Metadata 类型（类型：${other.plugin_type}）。")
                    case None => ()
                }
            }
            return ("", "Metadata 插件不存在：${token}。可用 lanlu_plugins(type=Metadata) 查看。")
        }
        let enabled = ArrayList<String>()
        for (p in plugins) {
            if (p.enabled) {
                enabled.add(p.namespace)
            }
        }
        if (enabled.size == 1) {
            return (enabled[0], "")
        }
        if (plugins.size == 0) {
            return ("", "未安装任何 Metadata 插件，请先用 lanlu_plugin_catalog / lanlu_plugin_install 安装。")
        }
        if (enabled.size == 0) {
            var names = ""
            for (i in 0..plugins.size) {
                if (i > 0) { names += "、" }
                names += plugins[i].namespace
            }
            return ("", "没有启用的 Metadata 插件；已安装但禁用：${names}。请先用 lanlu_plugin_set_enabled 启用。")
        }
        var names = ""
        for (i in 0..enabled.size) {
            if (i > 0) { names += "、" }
            names += enabled[i]
        }
        ("", "有多个启用的 Metadata 插件（${names}），请通过 namespace 指定要使用的插件。")
    }

    private static func validateScrapeTarget(targetType: String, targetId: String): String {
        if (targetId.trimAscii().size == 0) {
            return "target_id is empty"
        }
        if (targetType == "tankoubon") {
            match (TankoubonDao.getTankoubonById(targetId)) {
                case Some(_) => return ""
                case None => return "Tankoubon not found: ${targetId}"
            }
        }
        let archive = ArchiveDao.getArchiveById(targetId)
        if (archive.id.size == 0) {
            return "Archive not found: ${targetId}"
        }
        ""
    }

    private static func parseTargetIds(args: HashMap<String, String>): Array<String> {
        let items = ArrayList<String>()
        let single = firstNonEmpty([
            AiToolRegistry.stringField(args, "target_id"),
            AiToolRegistry.stringField(args, "arcid"),
            AiToolRegistry.stringField(args, "tankoubon_id"),
            AiToolRegistry.stringField(args, "id")
        ])
        if (single.size > 0) {
            items.add(single)
        }
        let rawList = AiToolRegistry.stringField(args, "target_ids")
        if (rawList.size > 0) {
            for (part in splitIdList(rawList)) {
                var exists = false
                for (existing in items) {
                    if (existing == part) {
                        exists = true
                        break
                    }
                }
                if (!exists) {
                    items.add(part)
                }
            }
        }
        items.toArray()
    }

    private static func splitIdList(raw: String): Array<String> {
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

    private static func splitParam(param: String): (Option<String>, Option<String>) {
        let trimmed = param.trimAscii()
        if (trimmed.size == 0) {
            return (Option.None, Option.None)
        }
        if (trimmed.startsWith("{") && trimmed.endsWith("}")) {
            try {
                var buf = ByteBuffer()
                unsafe { buf.write(trimmed.rawData()) }
                let r = JsonReader(buf)
                if (r.peek() == Some(BeginObject)) {
                    return (Option.None, Option<String>.Some(trimmed))
                }
            } catch (_: Exception) {}
        }
        (Option<String>.Some(trimmed), Option.None)
    }

    private static func writeParamField(w: JsonWriter, param: String): Unit {
        let trimmed = param.trimAscii()
        if (trimmed.size == 0) {
            return
        }
        w.writeName("param")
        if ((trimmed.startsWith("{") && trimmed.endsWith("}")) || (trimmed.startsWith("[") && trimmed.endsWith("]"))) {
            w.jsonValue(trimmed)
        } else {
            w.writeValue(trimmed)
        }
    }

    private static func waitForTaskTerminal(taskId: Int64, deadlineMs: Int64): TaskData {
        var task = TaskDao.getTaskDataById(taskId)
        while (!isTerminalTaskStatus(task.status) && currentTimeMillis() < deadlineMs) {
            sleep(Duration.millisecond * 300)
            task = TaskDao.getTaskDataById(taskId)
        }
        task
    }

    private static func readOutputWithRetry(taskId: Int64): String {
        var out = TaskIO.readOutput(taskId, maxBytes: 16 * 1024)
        var tries = 0
        while (out.size == 0 && tries < 10) {
            sleep(Duration.millisecond * 100)
            out = TaskIO.readOutput(taskId, maxBytes: 16 * 1024)
            tries += 1
        }
        out
    }

    private static func isTerminalTaskStatus(status: String): Bool {
        let s = status.trimAscii().toAsciiLower()
        s == "completed" || s == "failed" || s == "stopped"
    }

    private static func isValidTaskStatus(status: String): Bool {
        let s = status.trimAscii().toAsciiLower()
        s == "pending" || s == "running" || s == "waiting" || s == "completed" || s == "failed" || s == "stopped"
    }

    // ===== 插件目录解析辅助 =====

    private static func resolvePluginSources(sourceFilter: String): (Array<String>, String) {
        let sources = ArrayList<String>()
        if (sourceFilter.size > 0) {
            sources.add(sourceFilter)
            return (sources.toArray(), "")
        }
        let raw = SystemSettingsService.getString("PLUGIN_SOURCE_URL")
        let seen = HashSet<String>()
        for (line in raw.split("\n")) {
            for (part in line.split(",")) {
                let url = normalizeSourceUrl(part)
                if (url.size == 0 || seen.contains(url)) {
                    continue
                }
                seen.add(url)
                sources.add(url)
            }
        }
        if (sources.size > 5) {
            return (Array<String>(), "插件源数量超过上限（最多 5 个），请先在系统设置中整理 PLUGIN_SOURCE_URL。")
        }
        (sources.toArray(), "")
    }

    private static func normalizeSourceUrl(raw: String): String {
        var url = raw.trimAscii()
        while (url.endsWith("/")) {
            url = url[0..url.size - 1]
        }
        url
    }

    private static func parseCatalogEntries(catalogJson: String, sourceUrl: String): Array<HashMap<String, String>> {
        let entries = ArrayList<HashMap<String, String>>()
        let trimmed = catalogJson.trimAscii()
        if (trimmed.size == 0) {
            return entries.toArray()
        }
        try {
            var buf = ByteBuffer()
            unsafe { buf.write(trimmed.rawData()) }
            let r = JsonReader(buf)
            if (r.peek() != Some(BeginObject)) {
                return entries.toArray()
            }
            r.startObject()
            while (r.peek() != EndObject) {
                let key = r.readName()
                if (key == "plugins" && r.peek() == Some(BeginArray)) {
                    r.startArray()
                    while (r.peek() != EndArray) {
                        if (r.peek() == Some(BeginObject)) {
                            let bytes = r.readValueBytes()
                            let obj = AiToolRegistry.parseObjectFields(String.fromUtf8(bytes))
                            obj["source_url"] = sourceUrl
                            entries.add(obj)
                        } else {
                            r.skip()
                        }
                    }
                    r.endArray()
                } else {
                    r.skip()
                }
            }
            r.endObject()
        } catch (_: Exception) {}
        entries.toArray()
    }

    private static func catalogEntryIdentity(entry: HashMap<String, String>): String {
        let p = (entry.get("plugin") ?? "").trimAscii()
        if (p.size > 0) {
            return p
        }
        (entry.get("artifact") ?? "").trimAscii()
    }

    private static func catalogEntryDisplayName(entry: HashMap<String, String>): String {
        var name = catalogEntryIdentity(entry)
        if (name.toAsciiLower().endsWith("-wasip1.wasm")) {
            name = name[0..name.size - 12]
        } else if (name.toAsciiLower().endsWith("-wasip1")) {
            name = name[0..name.size - 8]
        }
        name
    }

    private static func catalogEntryAsset(entry: HashMap<String, String>): String {
        let asset = (entry.get("asset") ?? "").trimAscii()
        if (asset.size > 0) {
            return asset
        }
        let base = (entry.get("plugin") ?? "").trimAscii()
        if (base.size > 0) {
            if (base.toAsciiLower().endsWith(".wasm")) {
                return base
            }
            return base + ".wasm"
        }
        (entry.get("artifact") ?? "").trimAscii()
    }

    private static func catalogEntryNamespace(entry: HashMap<String, String>): String {
        let ns = (entry.get("namespace") ?? "").trimAscii()
        if (ns.size > 0) {
            return ns.toAsciiLower()
        }
        catalogEntryDisplayName(entry).toAsciiLower()
    }

    // ===== 通用辅助 =====

    private static func findPluginByToken(raw: String): Option<PluginData> {
        let token = raw.trimAscii()
        if (token.size == 0) {
            return None
        }
        let lower = token.toAsciiLower()
        for (p in PluginDao.getAllPlugins()) {
            if (p.namespace == token || p.namespace.toAsciiLower() == lower || p.name == token || p.name.toAsciiLower() == lower) {
                return Some(p)
            }
        }
        None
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

    private static func currentTimeMillis(): Int64 {
        DateTime.now().toUnixTimeStamp().toMilliseconds()
    }

    private static func isJsonArrayOrObject(raw: String): Bool {
        let trimmed = raw.trimAscii()
        if (trimmed.size == 0) {
            return false
        }
        try {
            var buf = ByteBuffer()
            unsafe { buf.write(trimmed.rawData()) }
            let r = JsonReader(buf)
            match (r.peek()) {
                case Some(BeginArray) => return true
                case Some(BeginObject) => return true
                case _ => return false
            }
        } catch (_: Exception) {
            return false
        }
    }

    private static func isJsonObject(raw: String): Bool {
        let trimmed = raw.trimAscii()
        if (trimmed.size == 0) {
            return false
        }
        try {
            var buf = ByteBuffer()
            unsafe { buf.write(trimmed.rawData()) }
            let r = JsonReader(buf)
            return r.peek() == Some(BeginObject)
        } catch (_: Exception) {
            return false
        }
    }
}
