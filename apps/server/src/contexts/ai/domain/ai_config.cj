package lanlu.contexts.ai.domain

import std.env.getVariable
import std.convert.*
import lanlu.contexts.system.application.SystemSettingsService

/**
 * AI 助手运行时配置（来源：系统设置，category=ai）。
 *
 * 默认关闭；未配置 API Key 时视为不可用。所有取值都在这里集中归一化，
 * 调用方（HTTP 控制器 / 定时任务）不直接读 SystemSettingsService 的裸字符串。
 */
public class AiConfig {
    public let enabled: Bool
    public let baseUrl: String
    public let apiKey: String
    public let model: String
    public let systemPrompt: String
    public let timeoutSeconds: Int64
    public let maxTokens: Int64
    public let maxToolRounds: Int64
    public let supportImageInput: Bool
    public let mcpEnabled: Bool
    public let mcpUrl: String
    public let mcpToken: String
    public let mcpTimeoutSeconds: Int64

    public init(
        enabled: Bool,
        baseUrl: String,
        apiKey: String,
        model: String,
        systemPrompt: String,
        timeoutSeconds: Int64,
        maxTokens: Int64,
        maxToolRounds: Int64,
        supportImageInput: Bool,
        mcpEnabled: Bool,
        mcpUrl: String,
        mcpToken: String,
        mcpTimeoutSeconds: Int64
    ) {
        this.enabled = enabled
        this.baseUrl = baseUrl
        this.apiKey = apiKey
        this.model = model
        this.systemPrompt = systemPrompt
        this.timeoutSeconds = timeoutSeconds
        this.maxTokens = maxTokens
        this.maxToolRounds = maxToolRounds
        this.supportImageInput = supportImageInput
        this.mcpEnabled = mcpEnabled
        this.mcpUrl = mcpUrl
        this.mcpToken = mcpToken
        this.mcpTimeoutSeconds = mcpTimeoutSeconds
    }

    public static func fromValues(
        enabled: String,
        baseUrl: String,
        apiKey: String,
        model: String,
        systemPrompt: String,
        timeoutSeconds: String,
        maxTokens: String,
        maxToolRounds: String,
        supportImageInput!: String = "false",
        mcpEnabled!: String = "false",
        mcpUrl!: String = "",
        mcpToken!: String = "",
        mcpTimeoutSeconds!: String = "30"
    ): AiConfig {
        let normalizedEnabled = enabled.trimAscii().toAsciiLower()
        let normalizedImageInput = supportImageInput.trimAscii().toAsciiLower()
        let normalizedMcpEnabled = mcpEnabled.trimAscii().toAsciiLower()
        let url = normalizeBaseUrl(baseUrl)
        let resolvedModel = if (model.trimAscii().size > 0) {
            model.trimAscii()
        } else {
            "gpt-4o-mini"
        }
        let resolvedPrompt = if (systemPrompt.trimAscii().size > 0) {
            systemPrompt
        } else {
            defaultSystemPrompt()
        }
        let timeout = parsePositiveInt(timeoutSeconds, 60)
        let tokens = parsePositiveInt(maxTokens, 1024)
        let parsedRounds = parsePositiveInt(maxToolRounds, 16)
        let rounds = if (parsedRounds > 50) {
            50
        } else {
            parsedRounds
        }
        let parsedMcpTimeout = parsePositiveInt(mcpTimeoutSeconds, 30)
        let mcpTimeout = if (parsedMcpTimeout < 5) {
            5
        } else if (parsedMcpTimeout > 300) {
            300
        } else {
            parsedMcpTimeout
        }
        AiConfig(
            normalizedEnabled == "true" || normalizedEnabled == "1",
            url,
            apiKey.trimAscii(),
            resolvedModel,
            resolvedPrompt,
            timeout,
            tokens,
            rounds,
            normalizedImageInput == "true" || normalizedImageInput == "1",
            normalizedMcpEnabled == "true" || normalizedMcpEnabled == "1",
            normalizeMcpUrl(mcpUrl),
            mcpToken.trimAscii(),
            mcpTimeout
        )
    }

    /**
     * 从系统设置装载。API Key 设置为空时回退环境变量 AI_API_KEY（便于容器部署不落库）；
     * 远程 MCP 令牌设置为空时同样回退环境变量 AI_MCP_TOKEN。
     */
    public static func load(): AiConfig {
        let rawKey = SystemSettingsService.getString("AI_API_KEY")
        let rawMcpToken = SystemSettingsService.getString("AI_MCP_TOKEN")
        let effectiveKey = if (rawKey.trimAscii().size > 0) {
            rawKey
        } else {
            getVariable("AI_API_KEY") ?? ""
        }
        let effectiveMcpToken = if (rawMcpToken.trimAscii().size > 0) {
            rawMcpToken
        } else {
            getVariable("AI_MCP_TOKEN") ?? ""
        }
        fromValues(
            SystemSettingsService.getString("AI_ENABLED"),
            SystemSettingsService.getString("AI_BASE_URL"),
            effectiveKey,
            SystemSettingsService.getString("AI_MODEL"),
            SystemSettingsService.getString("AI_SYSTEM_PROMPT"),
            SystemSettingsService.getString("AI_TIMEOUT_SECONDS"),
            SystemSettingsService.getString("AI_MAX_TOKENS"),
            SystemSettingsService.getString("AI_MAX_TOOL_ROUNDS"),
            supportImageInput: SystemSettingsService.getString("AI_SUPPORT_IMAGE_INPUT"),
            mcpEnabled: SystemSettingsService.getString("AI_MCP_ENABLED"),
            mcpUrl: SystemSettingsService.getString("AI_MCP_URL"),
            mcpToken: effectiveMcpToken,
            mcpTimeoutSeconds: SystemSettingsService.getString("AI_MCP_TIMEOUT_SECONDS")
        )
    }

    public func isConfigured(): Bool {
        this.baseUrl.size > 0 && this.apiKey.size > 0 && this.model.size > 0
    }

    /** 是否启用了可访问的远程 MCP 服务器（AI 助手本身也必须已启用）。 */
    public func hasRemoteMcp(): Bool {
        this.enabled && this.mcpEnabled &&
            (this.mcpUrl.startsWith("http://") || this.mcpUrl.startsWith("https://"))
    }

    public func chatCompletionsUrl(): String {
        if (this.baseUrl.endsWith("/chat/completions")) {
            return this.baseUrl
        }
        return this.baseUrl + "/chat/completions"
    }

    public static func defaultSystemPrompt(): String {
        "你是兰鹿（Lanlu）的内置 AI 助手，帮助用户查找、整理和理解漫画归档。回答使用用户的语言，简洁准确；涉及归档检索、统计、分类、标签、合集或单条详情时必须先调用工具获取真实数据，不要编造不存在的归档或数字。"
    }

    public static func normalizeBaseUrl(raw: String): String {
        var url = raw.trimAscii()
        while (url.endsWith("/")) {
            url = url[0 .. url.size - 1]
        }
        if (url.size == 0) {
            return "https://api.openai.com/v1"
        }
        return url
    }

    public static func normalizeMcpUrl(raw: String): String {
        var url = raw.trimAscii()
        while (url.endsWith("/")) {
            url = url[0 .. url.size - 1]
        }
        url
    }

    private static func parsePositiveInt(raw: String, fallback: Int64): Int64 {
        try {
            let parsed = Int64.parse(raw.trimAscii())
            if (parsed > 0) {
                return parsed
            }
        } catch (_: Exception) {}
        return fallback
    }
}
