package lanlu.contexts.system.infrastructure.persistence

import std.env.getVariable

/**
 * 设置默认值的单一真相源。
 *
 * 解决两类问题：
 *
 * 1) **多路径分叉**：`LocalKVService.resolveBootstrap*`（RocksDB 启动配置）与
 *    `SystemSettingsService.getDefaultSettingsList()`（写进 DB 的默认值）此前各写一份
 *    默认值，且前者是「DB → env → 硬编码」、后者是「只读 DB、缺失才 seed 硬编码」。
 *    首次启动时 RocksDB 先跑（main.cj:93）并回退到 env，设置初始化随后把硬编码默认
 *    写进 DB（main.cj:125），导致同进程出现两个缓存根。这里统一成同一套「env 优先」。
 *
 * 2) **默认值更新无法被存量实例跟随**：原先只补缺失键，已 seed 过的键永远保持旧值。
 *    现在用 `default_value` 列记录「上次 seed 的默认值」：value == default_value 即
 *    判定为用户从未改过，可以跟随新的代码默认值。
 */
public class SystemSettingsDefaults {

    /**
     * 硬编码默认值（不含 env）。空串表示该键不由本注册表管理。
     */
    private static func rawDefault(key: String): String {
        match (key) {
            case "ASSET_PATH" => return "./data/assets"
            case "CACHE_PATH" => return "./data/cache"
            case "PLUGIN_PATH" => return "./data/plugins"
            case "ROCKSDB_KV_MEMORY_MB" => return "16"
            case "ROCKSDB_BLOCK_CACHE_MB" => return "64"
            case "ROCKSDB_MAX_WRITE_BUFFER_NUMBER" => return "4"
            case "ROCKSDB_MAX_OPEN_FILES" => return "256"
            case "ROCKSDB_MAX_BACKGROUND_JOBS" => return "2"
            case "ROCKSDB_ALLOW_MMAP_READS" => return "false"
            case "ROCKSDB_COMPRESSION" => return "lz4"
            // 备用 WebUI：默认关闭，路径默认指向数据目录下的 webui。
            // 未启用时服务端仍使用内置前端目录（frontend/out）。
            case "WEBUI_ALTERNATIVE_ENABLED" => return "false"
            case "WEBUI_PATH" => return "./data/webui"
            // AI 助手：默认关闭，管理员配置并开启后才可用。
            case "AI_ENABLED" => return "false"
            case "AI_BASE_URL" => return "https://api.openai.com/v1"
            case "AI_MODEL" => return "gpt-4o-mini"
            case "AI_TIMEOUT_SECONDS" => return "60"
            case "AI_MAX_TOKENS" => return "1024"
            case "AI_MAX_TOOL_ROUNDS" => return "16"
            case "AI_SUPPORT_IMAGE_INPUT" => return "false"
            // 远程 MCP：默认关闭；可选 Bearer 令牌；请求超时限制在 5-300 秒。
            case "AI_MCP_ENABLED" => return "false"
            case "AI_MCP_URL" => return ""
            case "AI_MCP_TIMEOUT_SECONDS" => return "30"
            case "AI_SYSTEM_PROMPT" => return "你是兰鹿（Lanlu）的内置 AI 助手，帮助用户查找、整理和理解漫画归档。回答使用用户的语言，简洁准确；涉及归档检索时优先调用工具，不要编造不存在的归档。"
            case _ => return ""
        }
    }

    /**
     * 当前代码默认值：env 优先，回退硬编码。
     */
    public static func codeDefault(key: String): String {
        let fallback = rawDefault(key)
        if (fallback.size == 0) {
            return ""
        }
        let envValue = (getVariable(key) ?? "").trimAscii()
        return if (envValue.size > 0) {
            envValue
        } else {
            fallback
        }
    }

    /**
     * 该键是否允许「用户没改过就跟随新的代码默认值」。
     *
     * 路径类（ASSET_PATH / CACHE_PATH / PLUGIN_PATH）返回 false：自动改路径等于
     * 静默搬数据，风险远大于收益，只能由管理员显式修改。
     */
    public static func followsUpdates(key: String): Bool {
        match (key) {
            case "ROCKSDB_KV_MEMORY_MB" => return true
            case "ROCKSDB_BLOCK_CACHE_MB" => return true
            case "ROCKSDB_MAX_WRITE_BUFFER_NUMBER" => return true
            case "ROCKSDB_MAX_OPEN_FILES" => return true
            case "ROCKSDB_MAX_BACKGROUND_JOBS" => return true
            case "ROCKSDB_ALLOW_MMAP_READS" => return true
            case "ROCKSDB_COMPRESSION" => return true
            case _ => return false
        }
    }

    /**
     * 历史上作为默认值发布过的取值。
     *
     * 只用于「老库没有 default_value 基线」的一次性判定：老库里若存的正好是某个
     * 历史默认值，就认为用户没改过。回填基线之后不再依赖本表。
     *
     * 维护约定：**每次修改 rawDefault 的取值，把旧值追加到这里。**
     */
    public static func historicalDefaults(key: String): Array<String> {
        match (key) {
            case "ROCKSDB_KV_MEMORY_MB" => return ["64"]
            case "ROCKSDB_BLOCK_CACHE_MB" => return ["64"]
            case "ROCKSDB_MAX_WRITE_BUFFER_NUMBER" => return ["4"]
            case "ROCKSDB_MAX_OPEN_FILES" => return ["256"]
            case "ROCKSDB_MAX_BACKGROUND_JOBS" => return ["2"]
            case "ROCKSDB_ALLOW_MMAP_READS" => return ["true"]
            case "ROCKSDB_COMPRESSION" => return ["none"]
            case _ => return []
        }
    }

    /**
     * 判定该键是否「用户从未改过」。
     */
    public static func isUntouched(key: String, storedValue: String, storedBaseline: String): Bool {
        if (!followsUpdates(key)) {
            return false
        }
        if (storedBaseline.size > 0) {
            return storedValue == storedBaseline
        }
        for (historical in historicalDefaults(key)) {
            if (historical == storedValue) {
                return true
            }
        }
        return false
    }

    /**
     * 该键最终应使用的值。
     *
     * - 没有存过值 → 代码默认值（env 优先）
     * - 存过且判定为「未改过」→ 跟随新的代码默认值
     * - 存过且用户改过 → 保留用户值
     */
    public static func resolveValue(key: String, storedValue: String, storedBaseline: String): String {
        let codeDefaultValue = codeDefault(key)
        if (storedValue.size == 0) {
            return codeDefaultValue
        }
        if (isUntouched(key, storedValue, storedBaseline)) {
            return codeDefaultValue
        }
        return storedValue
    }
}
