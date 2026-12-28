package lanlu.contexts.system.application

import std.collection.*
import stdx.log.*
import std.convert.*
import std.fs.*
import std.time.*
import lanlu.contexts.system.infrastructure.persistence.*
import lanlu.infrastructure.kv.*
import lanlu.shared.utils.*

/**
 * 系统设置服务
 */
public class SystemSettingsService {
    private static let cacheNamespace = "system_settings_cache"

    /**
     * 初始化设置（写入默认设置）
     * 每次启动时都会检查并补充缺失的设置项，同时同步设置元数据
     */
    public static func initializeFromEnv(): Bool {
        let logger = getLogger("system_settings_service")
        logger.debug("开始初始化系统设置")

        // 创建设置表
        if (!SystemSettingsDao.createTable()) {
            logger.error("创建设置表失败")
            return false
        }

        pruneDeprecatedSettings()

        // 获取默认设置列表
        let defaultSettings = getDefaultSettingsList()
        let existingSettings = SystemSettingsDao.getAllSettings()

        // 安全闸：getAllSettings 出错时会返回空数组。若把它当成「全部缺失」，下面就会用
        // 代码默认值覆盖用户改过的每一个设置（含自定义 CACHE_PATH）。因此先用 COUNT 核对：
        // 计数失败 → 直接放弃本次初始化；计数非零但读出来是空 → 同样放弃。
        match (SystemSettingsDao.tryGetSettingCount()) {
            case Some(count) =>
                if (count > 0 && existingSettings.size == 0) {
                    logger.error("读取系统设置失败（计数 ${count.toString()} 条但结果为空），放弃初始化以避免覆盖用户设置")
                    return false
                }
            case None =>
                logger.error("无法确认系统设置表状态，放弃初始化以避免覆盖用户设置")
                return false
        }

        // 创建现有设置的映射（key -> SettingData）
        var existingSettingsMap = HashMap<String, SystemSettingData>()
        for (setting in existingSettings) {
            existingSettingsMap[setting.key] = setting
        }

        // 检查缺失的设置项和需要更新的设置项
        var missingSettings = ArrayList<SystemSettingData>()
        var updateSettings = ArrayList<SystemSettingData>()
        for (setting in defaultSettings) {
            if (!existingSettingsMap.contains(setting.key)) {
                // 缺失：按代码默认值插入，并把基线记为同一个值
                setting.defaultValue = setting.value
                missingSettings.add(setting)
                logger.debug("发现缺失的设置项", ("key", setting.key), ("default_value", setting.value))
            } else {
                let existingSetting = existingSettingsMap[setting.key]

                // 「用户没改过就跟随新的代码默认值」：
                // value == default_value（基线）判定为未改过；老库没有基线时退回历史默认值启发式。
                let resolvedValue = SystemSettingsDefaults.resolveValue(setting.key, existingSetting.value,
                    existingSetting.defaultValue)
                let needsValueUpdate = resolvedValue != existingSetting.value
                let needsBaselineUpdate = existingSetting.defaultValue != setting.value

                let needsDescriptionUpdate = !isDescriptionFormatValid(existingSetting.description)
                let needsCategoryUpdate = existingSetting.category != setting.category
                let needsValueTypeUpdate = existingSetting.valueType != setting.valueType
                let needsEncryptionUpdate = existingSetting.isEncrypted != setting.isEncrypted
                let needsUpdate = needsValueUpdate || needsBaselineUpdate || needsDescriptionUpdate ||
                    needsCategoryUpdate || needsValueTypeUpdate || needsEncryptionUpdate
                if (needsUpdate) {
                    let updatedSetting = SystemSettingData()
                    updatedSetting.id = existingSetting.id
                    updatedSetting.key = existingSetting.key
                    updatedSetting.value = resolvedValue
                    updatedSetting.valueType = setting.valueType
                    updatedSetting.category = setting.category
                    updatedSetting.description = if (needsDescriptionUpdate || needsCategoryUpdate || needsValueTypeUpdate) {
                        setting.description
                    } else {
                        existingSetting.description
                    }
                    updatedSetting.isEncrypted = setting.isEncrypted
                    updatedSetting.defaultValue = setting.value
                    updateSettings.add(updatedSetting)
                    if (needsValueUpdate) {
                        logger.info("设置跟随新的代码默认值",
                            ("key", setting.key),
                            ("old", existingSetting.value),
                            ("new", resolvedValue))
                    } else {
                        logger.debug("同步设置项", ("key", setting.key))
                    }
                }
            }
        }

        // 如果有缺失的设置项，进行批量插入
        if (missingSettings.size > 0) {
            let missingArray = missingSettings.toArray()
            logger.debug("补充 ${missingArray.size.toString()} 个缺失的设置项")
            let success = SystemSettingsDao.upsertSettings(missingArray)
            if (!success) {
                logger.error("补充缺失设置项失败")
                return false
            }
            logger.debug("补充缺失设置项成功")
        } else {
            logger.debug("所有设置项已存在，无需补充")
        }

        // 如果有需要更新的设置项，进行批量更新
        if (updateSettings.size > 0) {
            let updateArray = updateSettings.toArray()
            logger.debug("更新 ${updateArray.size.toString()} 个设置项的元数据")
            let success = SystemSettingsDao.upsertSettings(updateArray)
            if (!success) {
                logger.error("更新设置元数据失败")
                return false
            }
            logger.debug("更新设置元数据成功")
        } else {
            logger.debug("所有设置项的元数据已是最新，无需更新")
        }

        // 重新加载缓存
        reloadCache()
        return true
    }

    /**
     * 检查description格式是否正确（是否同时包含en和zh）
     */
    private static func isDescriptionFormatValid(description: String): Bool {
        // 尝试解析JSON并检查是否同时包含en和zh
        try {
            // 简化实现：检查是否包含"en"和"zh"
            return description.contains("\"en\"") && description.contains("\"zh\"")
        } catch (_: Exception) {
            return false
        }
    }

    /**
     * 路径类设置的兜底默认值（getPath 在 DB 值为空时使用）。
     * 没有它时 getString 返回空串，joinPath("", "task/1") 会落到进程工作目录，
     * 形成又一个「虚假路径」。
     *
     * 取值统一走 SystemSettingsDefaults，避免与 LocalKVService / getDefaultSettingsList
     * 各写一份默认值（那正是多路径分叉的成因）。
     */
    private static func defaultPathFor(key: String): String {
        match (key) {
            case "ASSET_PATH" => return SystemSettingsDefaults.codeDefault("ASSET_PATH")
            case "CACHE_PATH" => return SystemSettingsDefaults.codeDefault("CACHE_PATH")
            case "PLUGIN_PATH" => return SystemSettingsDefaults.codeDefault("PLUGIN_PATH")
            case _ => return ""
        }
    }

    /**
     * 获取默认设置列表（受管键的取值统一来自 SystemSettingsDefaults，env 优先）
     */
    private static func getDefaultSettingsList(): Array<SystemSettingData> {
        let logger = getLogger("system_settings_service")

        var settings = ArrayList<SystemSettingData>()

        // 存储设置 - 默认值
        settings.add(createSetting("ASSET_PATH", SystemSettingsDefaults.codeDefault("ASSET_PATH"), "path", "storage", "资源文件目录路径"))
        settings.add(createSetting("CACHE_PATH", SystemSettingsDefaults.codeDefault("CACHE_PATH"), "path", "storage", "缓存目录路径"))
        settings.add(createSetting("PLUGIN_PATH", SystemSettingsDefaults.codeDefault("PLUGIN_PATH"), "path", "storage", "插件目录路径"))
        settings.add(createSetting("PLUGIN_SOURCE_URL", "https://github.com/copurxia/lanlup/releases/download/nightly", "text", "plugins", "插件源地址（每行一个，nightly release 的下载基址）"))

        // 备用 WebUI 设置 - 默认值（类似 qBittorrent 的「使用备用 WebUI」）
        settings.add(createSetting("WEBUI_ALTERNATIVE_ENABLED", SystemSettingsDefaults.codeDefault("WEBUI_ALTERNATIVE_ENABLED"), "boolean", "webui", "使用备用 WebUI"))
        settings.add(createSetting("WEBUI_PATH", SystemSettingsDefaults.codeDefault("WEBUI_PATH"), "path", "webui", "备用 WebUI 目录（需包含 index.html）"))

        // 性能设置 - 默认值（与 LocalKVService.resolveBootstrap* 同一真相源）
        settings.add(createSetting("MAX_CONCURRENT_JOBS", "8", "integer", "performance", "最大并发任务数"))
        settings.add(createSetting("ROCKSDB_KV_MEMORY_MB", SystemSettingsDefaults.codeDefault("ROCKSDB_KV_MEMORY_MB"), "integer", "performance", "KV内存占用(MB)"))
        settings.add(createSetting("ROCKSDB_BLOCK_CACHE_MB", SystemSettingsDefaults.codeDefault("ROCKSDB_BLOCK_CACHE_MB"), "integer", "performance", "RocksDB Block Cache 大小(MB)"))
        settings.add(createSetting("ROCKSDB_MAX_WRITE_BUFFER_NUMBER", SystemSettingsDefaults.codeDefault("ROCKSDB_MAX_WRITE_BUFFER_NUMBER"), "integer", "performance", "RocksDB 最大 Write Buffer 数"))
        settings.add(createSetting("ROCKSDB_MAX_OPEN_FILES", SystemSettingsDefaults.codeDefault("ROCKSDB_MAX_OPEN_FILES"), "integer", "performance", "RocksDB 最大打开文件数"))
        settings.add(createSetting("ROCKSDB_MAX_BACKGROUND_JOBS", SystemSettingsDefaults.codeDefault("ROCKSDB_MAX_BACKGROUND_JOBS"), "integer", "performance", "RocksDB 最大后台任务数"))
        settings.add(createSetting("ROCKSDB_ALLOW_MMAP_READS", SystemSettingsDefaults.codeDefault("ROCKSDB_ALLOW_MMAP_READS"), "boolean", "performance", "RocksDB 允许 mmap 读取"))
        settings.add(createSetting("ROCKSDB_COMPRESSION", SystemSettingsDefaults.codeDefault("ROCKSDB_COMPRESSION"), "string", "performance", "RocksDB 压缩算法（none/snappy/zlib/bz2/lz4/lz4hc/xpress/zstd）"))
        // TaskPool safety tick interval (seconds). Default 10 minutes.
        settings.add(createSetting("TASKPOOL_TICK_SECONDS", "600", "integer", "performance", "TaskPool 调度回退间隔（秒）"))
        settings.add(createSetting("SCAN_FALLBACK_INTERVAL_MS", "300000", "long", "performance", "扫描回退间隔（毫秒）"))

        // 服务器信息设置 - 默认值
        settings.add(createSetting("SERVER_NAME", "兰鹿", "string", "server", "服务器名称"))
        settings.add(createSetting("SERVER_MOTD", "兰鹿轻盈，自在如风", "string", "server", "服务器欢迎消息"))

        // SSL/TLS 设置 - 默认值
        settings.add(createSetting("SSL_ENABLED", "false", "boolean", "ssl", "启用 SSL/TLS"))
        settings.add(createSetting("SSL_CERT_FILE", "./data/cert/fullchain.pem", "path", "ssl", "SSL 证书链文件路径"))
        settings.add(createSetting("SSL_KEY_FILE", "./data/cert/privkey.pem", "path", "ssl", "SSL 私钥文件路径"))

        // AI 助手设置 - 默认关闭，需管理员配置并启用
        settings.add(createSetting("AI_ENABLED", SystemSettingsDefaults.codeDefault("AI_ENABLED"), "boolean", "ai", "启用内置 AI 助手"))
        settings.add(createSetting("AI_BASE_URL", SystemSettingsDefaults.codeDefault("AI_BASE_URL"), "string", "ai", "AI 服务地址（OpenAI 兼容）"))
        settings.add(createSetting("AI_API_KEY", "", "string", "ai", "AI 服务 API Key"))
        settings.add(createSetting("AI_MODEL", SystemSettingsDefaults.codeDefault("AI_MODEL"), "string", "ai", "AI 默认模型"))
        settings.add(createSetting("AI_TIMEOUT_SECONDS", SystemSettingsDefaults.codeDefault("AI_TIMEOUT_SECONDS"), "integer", "ai", "AI 请求超时（秒）"))
        settings.add(createSetting("AI_MAX_TOKENS", SystemSettingsDefaults.codeDefault("AI_MAX_TOKENS"), "integer", "ai", "AI 单次回复最大 Token"))
        settings.add(createSetting("AI_MAX_TOOL_ROUNDS", SystemSettingsDefaults.codeDefault("AI_MAX_TOOL_ROUNDS"), "integer", "ai", "AI 工具调用最大轮数"))
        settings.add(createSetting("AI_SUPPORT_IMAGE_INPUT", SystemSettingsDefaults.codeDefault("AI_SUPPORT_IMAGE_INPUT"), "boolean", "ai", "模型支持图片输入"))
        settings.add(createSetting("AI_MCP_ENABLED", SystemSettingsDefaults.codeDefault("AI_MCP_ENABLED"), "boolean", "ai", "启用远程 MCP 工具"))
        settings.add(createSetting("AI_MCP_URL", SystemSettingsDefaults.codeDefault("AI_MCP_URL"), "string", "ai", "远程 MCP 服务器地址（Streamable HTTP 或 HTTP+SSE）"))
        settings.add(createSetting("AI_MCP_TOKEN", "", "string", "ai", "远程 MCP Bearer 令牌（可选）"))
        settings.add(createSetting("AI_MCP_TIMEOUT_SECONDS", SystemSettingsDefaults.codeDefault("AI_MCP_TIMEOUT_SECONDS"), "integer", "ai", "远程 MCP 请求超时（秒）"))
        settings.add(createSetting("AI_SYSTEM_PROMPT", SystemSettingsDefaults.codeDefault("AI_SYSTEM_PROMPT"), "text", "ai", "AI 系统提示词"))

        // 定时任务/启动任务设置 - 归类到 cron 分类（不在系统设置页面显示，由定时任务管理页面管理）
        settings.add(createSetting("ENABLE_INITIAL_SCAN", "false", "boolean", "cron", "启用初始扫描"))
        settings.add(createSetting("ENABLE_INITIAL_DB_CHECK", "true", "boolean", "cron", "启用初始数据库检查"))
        settings.add(createSetting("ENABLE_INITIAL_PLUGIN_SCAN", "true", "boolean", "cron", "启用初始插件扫描"))

        // 返回设置数组
        let settingsArray = settings.toArray()
        logger.debug("获取到 ${settingsArray.size.toString()} 个默认系统设置")
        return settingsArray
    }

    /**
     * 创建设置数据
     */
    private static func createSetting(key: String, value: String, valueType: String, category: String, description: String): SystemSettingData {
        let data = SystemSettingData()
        data.key = key
        data.value = value
        data.valueType = valueType
        data.category = category

        // 将字符串转换为 JSON 对象格式，同时包含英文和中文
        // 例如: {"en": "Archive Directory Path", "zh": "归档文件目录路径"}
        let descriptionMap = HashMap<String, String>()
        descriptionMap["zh"] = description

        // 根据key添加对应的英文翻译
        let enDescription = getEnglishDescription(key, description)
        descriptionMap["en"] = enDescription

        // 构建JSON字符串
        var jsonStr = "{"
        var first = true
        for ((lang, desc) in descriptionMap) {
            if (!first) {
                jsonStr += ","
            }
            jsonStr += "\"${lang}\": \"" + desc.replace("\"", "\\\"") + "\""
            first = false
        }
        jsonStr += "}"

        data.description = jsonStr
        data.isEncrypted = false
        return data
    }

    /**
     * 获取英文描述翻译
     */
    private static func getEnglishDescription(_: String, zhDescription: String): String {
        // 根据中文描述返回英文翻译
        let translations = HashMap<String, String>()
        translations["归档文件目录路径"] = "Archive Directory Path"
        translations["资源文件目录路径"] = "Asset Directory Path"
        translations["缓存目录路径"] = "Cache Directory Path"
        translations["插件源地址（每行一个，nightly release 的下载基址）"] = "Plugin source URLs (one per line, nightly release download base)"
        translations["KV内存占用(MB)"] = "KV Memory Usage (MB)"
        translations["RocksDB Block Cache 大小(MB)"] = "RocksDB Block Cache Size (MB)"
        translations["RocksDB 最大 Write Buffer 数"] = "RocksDB Max Write Buffer Number"
        translations["RocksDB 最大打开文件数"] = "RocksDB Max Open Files"
        translations["RocksDB 最大后台任务数"] = "RocksDB Max Background Jobs"
        translations["RocksDB 允许 mmap 读取"] = "RocksDB Allow mmap Reads"
        translations["RocksDB 压缩算法（none/snappy/zlib/bz2/lz4/lz4hc/xpress/zstd）"] =
            "RocksDB Compression (none/snappy/zlib/bz2/lz4/lz4hc/xpress/zstd)"
        translations["扫描定时任务表达式"] = "Scan Cron Expression"
        translations["缩略图定时任务表达式"] = "Thumbnail Cron Expression"
        translations["启用自动扫描"] = "Enable Auto Scan"
        translations["启用自动缩略图"] = "Enable Auto Thumbnail"
        translations["启用初始扫描"] = "Enable Initial Scan"
        translations["最大并发任务数"] = "Max Concurrent Jobs"
        translations["TaskPool 调度回退间隔（秒）"] = "TaskPool Dispatch Fallback Interval (seconds)"
        translations["扫描回退间隔（毫秒）"] = "Scan Fallback Interval (ms)"
        translations["启用数据库检查"] = "Enable Database Check"
        translations["数据库检查定时任务表达式"] = "Database Check Cron Expression"
        translations["启用初始数据库检查"] = "Enable Initial Database Check"
        translations["启用初始插件扫描"] = "Enable Initial Plugin Scan"
        translations["插件目录路径"] = "Plugin Directory Path"
        translations["服务器名称"] = "Server Name"
        translations["服务器欢迎消息"] = "Server Welcome Message"
        translations["启用 SSL/TLS"] = "Enable SSL/TLS"
        translations["SSL 证书链文件路径"] = "SSL Certificate Chain File Path"
        translations["SSL 私钥文件路径"] = "SSL Private Key File Path"
        translations["使用备用 WebUI"] = "Use Alternative WebUI"
        translations["备用 WebUI 目录（需包含 index.html）"] = "Alternative WebUI Directory (must contain index.html)"
        translations["启用内置 AI 助手"] = "Enable Built-in AI Assistant"
        translations["AI 服务地址（OpenAI 兼容）"] = "AI Service Base URL (OpenAI-compatible)"
        translations["AI 服务 API Key"] = "AI Service API Key"
        translations["AI 默认模型"] = "Default AI Model"
        translations["AI 请求超时（秒）"] = "AI Request Timeout (seconds)"
        translations["AI 单次回复最大 Token"] = "Max Tokens per AI Reply"
        translations["AI 工具调用最大轮数"] = "Max AI Tool Call Rounds"
        translations["AI 系统提示词"] = "AI System Prompt"
        translations["模型支持图片输入"] = "Model Supports Image Input"
        translations["启用远程 MCP 工具"] = "Enable Remote MCP Tools"
        translations["远程 MCP 服务器地址（Streamable HTTP 或 HTTP+SSE）"] = "Remote MCP Server URL (Streamable HTTP or HTTP+SSE)"
        translations["远程 MCP Bearer 令牌（可选）"] = "Remote MCP Bearer Token (optional)"
        translations["远程 MCP 请求超时（秒）"] = "Remote MCP Request Timeout (seconds)"

        return translations.get(zhDescription) ?? "System Setting"
    }

    /**
     * 重新加载缓存
     */
    public static func reloadCache(): Unit {
        let deleted = PersistentCacheService.deleteByPrefix(cacheNamespace, "")
        if (deleted) {
            getLogger("system_settings_service").debug("系统设置缓存已清空")
        } else {
            getLogger("system_settings_service").warn("系统设置缓存清空失败，后续读取将退回数据库")
        }
    }

    /**
     * 获取字符串值（优先从缓存）
     */
    public static func getString(key: String): String {
        let normalizedKey = key.trimAscii()
        if (normalizedKey.size == 0) {
            return ""
        }

        match (PersistentCacheService.get(cacheNamespace, normalizedKey)) {
            case Some(value) => return value
            case None => ()
        }

        // 缓存未命中，从数据库查询
        let settingOpt = SystemSettingsDao.getSetting(normalizedKey)
        match (settingOpt) {
            case Option<SystemSettingData>.Some(setting) =>
                let _ = PersistentCacheService.set(cacheNamespace, normalizedKey, setting.value, 0)
                return setting.value
            case Option<SystemSettingData>.None =>
                // 配置不存在，返回空字符串
                getLogger("system_settings_service").warn("设置未在数据库中找到", ("key", normalizedKey))
                return ""
        }
    }

    /**
     * 获取布尔值
     */
    public static func getBoolean(key: String): Bool {
        let value = getString(key)
        return value == "true" || value == "1"
    }

    /**
     * 获取整数值
     */
    public static func getInt(key: String): Int32 {
        let value = getString(key)
        try {
            return Int32.parse(value)
        } catch (_) {
            return 0
        }
    }

    /**
     * 获取长整数值
     */
    public static func getLong(key: String): Int64 {
        let value = getString(key)
        try {
            return Int64.parse(value)
        } catch (_) {
            return 0
        }
    }

    /**
     * 获取路径值。
     *
     * DB 值为空时回退到 defaultPathFor：否则调用方 joinPath("", "task/1") 会把
     * 文件写到进程工作目录，形成又一个「虚假路径」（与 RocksDB 实际使用的根目录
     * 分叉）。非路径类 key 行为不变（仍返回空串）。
     */
    public static func getPath(key: String): String {
        let value = getString(key).trimAscii()
        if (value.size > 0) {
            return value
        }

        let fallback = defaultPathFor(key)
        if (fallback.size > 0) {
            getLogger("system_settings_service").warn(
                "路径设置为空，回退到默认值",
                ("key", key),
                ("fallback", fallback)
            )
        }
        return fallback
    }

    /**
     * 备用 WebUI 目录解析结果缓存。
     *
     * 前端静态文件回退中间件会在每个 404→静态请求上调用解析器；若每次都读 DB 再
     * 做 exists/FileInfo 探测，会和 frontend_fallback.cj 里已规避的「文件系统调用
     * 风暴」重新叠加。这里用短 TTL 缓存兜住：设置值不变时复用解析结果，同时保证
     * 管理员补建目录后几秒内即可生效。
     */
    private static var webUiResolvedDir: String = ""
    private static var webUiResolveExpireAtMs: Int64 = 0
    private static let webUiResolveTtlMs: Int64 = 3000
    private static var webUiLastStatus: String = ""

    /**
     * 解析当前应使用的前端静态目录（类似 qBittorrent 的「使用备用 WebUI」）。
     *
     * 只有「启用备用 WebUI」且目录存在并包含 index.html 时才返回自定义目录；
     * 未启用 / 路径为空 / 目录无效 / 设置读取失败 一律回退到内置目录，
     * 避免配置错误把整个 WebUI 打挂。
     *
     * @param bundledBaseDir 内置前端目录（打包产物，默认 frontend/out）
     */
    public static func resolveWebUiBaseDir(bundledBaseDir: String): String {
        try {
            let nowMs = DateTime.now().toUnixTimeStamp().toMilliseconds()
            // 先看 TTL：命中时完全不碰 RocksDB，避免每个静态请求都产生 KV 读
            if (nowMs < webUiResolveExpireAtMs) {
                return webUiResolvedDir
            }

            let enabled = getBoolean("WEBUI_ALTERNATIVE_ENABLED")
            let customDir = getString("WEBUI_PATH").trimAscii()
            let (resolved, status) = resolveCustomWebUiDir(enabled, customDir, bundledBaseDir)

            // 只在状态变化时打日志：配置错误时 TTL 会反复重算，不能每次都刷 warn
            if (status != webUiLastStatus) {
                logWebUiStatus(status, customDir, resolved)
                webUiLastStatus = status
            }

            webUiResolvedDir = resolved
            webUiResolveExpireAtMs = nowMs + webUiResolveTtlMs
            return resolved
        } catch (_: Exception) {
            // 设置不可读（如测试基座未初始化 DB）时退回内置目录
            return bundledBaseDir
        }
    }

    /**
     * 计算有效目录并返回状态标记（用于变化检测日志）。
     * 状态取值：bundled / empty-path / missing-dir / missing-index / custom
     */
    private static func resolveCustomWebUiDir(enabled: Bool, customDir: String, bundledBaseDir: String): (String, String) {
        if (!enabled) {
            return (bundledBaseDir, "bundled")
        }
        if (customDir.size == 0) {
            return (bundledBaseDir, "empty-path")
        }
        if (!exists(customDir) || !FileInfo(customDir).isDirectory()) {
            return (bundledBaseDir, "missing-dir")
        }
        if (!exists(FileUtils.joinPath(customDir, "index.html"))) {
            return (bundledBaseDir, "missing-index")
        }
        return (customDir, "custom")
    }

    private static func logWebUiStatus(status: String, customDir: String, resolved: String): Unit {
        let logger = getLogger("system_settings_service")
        match (status) {
            case "custom" => logger.info("已启用备用 WebUI", ("webui_path", resolved))
            case "empty-path" =>
                logger.warn("已启用备用 WebUI，但目录为空，回退到内置前端目录", ("fallback", resolved))
            case "missing-dir" =>
                logger.warn("备用 WebUI 目录不存在或不是目录，回退到内置前端目录",
                    ("webui_path", customDir), ("fallback", resolved))
            case "missing-index" =>
                logger.warn("备用 WebUI 目录缺少 index.html，回退到内置前端目录",
                    ("webui_path", customDir), ("fallback", resolved))
            case _ => logger.debug("使用内置前端目录", ("webui_path", resolved))
        }
    }

    /**
     * 清空备用 WebUI 解析缓存（设置变更时调用，使新目录立即生效）。
     */
    private static func invalidateWebUiResolveCache(): Unit {
        webUiResolvedDir = ""
        webUiResolveExpireAtMs = 0
    }

    private static func invalidateWebUiResolveCacheIfNeeded(key: String): Unit {
        if (key.startsWith("WEBUI_")) {
            invalidateWebUiResolveCache()
        }
    }

    /**
     * 更新设置
     */
    public static func updateSetting(key: String, value: String): Bool {
        let normalizedKey = key.trimAscii()
        if (normalizedKey.size == 0) {
            return false
        }

        let settingOpt = SystemSettingsDao.getSetting(normalizedKey)
        match (settingOpt) {
            case Option<SystemSettingData>.Some(setting) =>
                setting.value = value
                let success = SystemSettingsDao.upsertSetting(setting)
                if (success) {
                    let _ = PersistentCacheService.set(cacheNamespace, normalizedKey, setting.value, 0)
                    getLogger("system_settings_service").info("更新设置成功", ("key", normalizedKey), ("value", value))
                    logRestartRequiredIfNeeded(normalizedKey)
                    invalidateWebUiResolveCacheIfNeeded(normalizedKey)
                }
                return success
            case Option<SystemSettingData>.None =>
                getLogger("system_settings_service").warn("设置不存在，将创建新设置", ("key", normalizedKey))
                let newSetting = SystemSettingData()
                newSetting.key = normalizedKey
                newSetting.value = value
                newSetting.valueType = "string"
                newSetting.category = "general"
                newSetting.description = ""
                newSetting.isEncrypted = false
                let success = SystemSettingsDao.upsertSetting(newSetting)
                if (success) {
                    let _ = PersistentCacheService.set(cacheNamespace, normalizedKey, newSetting.value, 0)
                    logRestartRequiredIfNeeded(normalizedKey)
                    invalidateWebUiResolveCacheIfNeeded(normalizedKey)
                }
                return success
        }
    }

    /**
     * 批量更新设置
     */
    public static func updateSettings(settings: HashMap<String, String>): Bool {
        var settingsArray = ArrayList<SystemSettingData>()
        for ((key, value) in settings) {
            let normalizedKey = key.trimAscii()
            if (normalizedKey.size == 0) {
                continue
            }

            match (SystemSettingsDao.getSetting(normalizedKey)) {
                case Some(setting) =>
                    setting.value = value
                    settingsArray.add(setting)
                case None => ()
            }
        }

        if (settingsArray.size == 0) {
            getLogger("system_settings_service").warn("无有效设置需要更新")
            return false
        }

        let success = SystemSettingsDao.upsertSettings(settingsArray.toArray())
        if (success) {
            for (setting in settingsArray) {
                let _ = PersistentCacheService.set(cacheNamespace, setting.key, setting.value, 0)
                logRestartRequiredIfNeeded(setting.key)
                invalidateWebUiResolveCacheIfNeeded(setting.key)
            }
        }
        return success
    }

    /**
     * 获取所有分类（仅返回系统设置页面显示的分类，不包含 cron）
     */
    public static func getCategories(): Array<String> {
        return ["storage", "webui", "plugins", "performance", "server", "ssl", "ai"]
    }

    public static func filterVisibleSettings(settings: Array<SystemSettingData>): Array<SystemSettingData> {
        let visible = ArrayList<SystemSettingData>()
        for (setting in settings) {
            if (!isDeprecatedSettingKey(setting.key)) {
                visible.add(setting)
            }
        }
        return visible.toArray()
    }

    private static func logRestartRequiredIfNeeded(key: String): Unit {
        if (key == "CACHE_PATH" || key.startsWith("ROCKSDB_")) {
            getLogger("system_settings_service").warn(
                "设置已更新，但 RocksDB 启动配置需要在进程重启后生效",
                ("key", key)
            )
        }
    }

    private static func pruneDeprecatedSettings(): Unit {
        for (key in getDeprecatedSettingKeys()) {
            if (!SystemSettingsDao.deleteSetting(key)) {
                getLogger("system_settings_service").warn("删除废弃设置失败", ("key", key))
            }
        }
    }

    private static func getDeprecatedSettingKeys(): Array<String> {
        return ["WASM_RUNTIME"]
    }

    private static func isDeprecatedSettingKey(key: String): Bool {
        for (deprecatedKey in getDeprecatedSettingKeys()) {
            if (deprecatedKey == key) {
                return true
            }
        }
        return false
    }
}
