package lanlu.contexts.ai.domain

import std.collection.*
import std.convert.*
import std.io.{ByteBuffer, readToEnd}
import stdx.encoding.json.stream.*

/**
 * AI 定时任务（ai_task）的任务参数。
 *
 * 存储于 scheduled_tasks.task_parameters：
 * - prompt: 每次运行时给 AI 的完整指令（必填）
 * - systemPrompt: 附加系统指令（可选）
 * - userId: 创建者/执行者用户 ID（0 表示系统身份；定时任务运行时以该用户权限调用工具）
 * - allowWrite: 是否允许定时任务调用写操作工具（默认 false，仅只读工具）
 */
public class AiScheduleParams {
    public var prompt: String
    public var systemPrompt: String
    public var userId: Int64
    public var allowWrite: Bool

    public init(
        prompt!: String = "",
        systemPrompt!: String = "",
        userId!: Int64 = 0,
        allowWrite!: Bool = false
    ) {
        this.prompt = prompt
        this.systemPrompt = systemPrompt
        this.userId = userId
        this.allowWrite = allowWrite
    }
}

public class AiScheduleParamsUtil {
    public static func encode(prompt: String, systemPrompt: String, userId: Int64, allowWrite: Bool): String {
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("prompt").writeValue(prompt)
        w.writeName("systemPrompt").writeValue(systemPrompt)
        w.writeName("userId").writeValue(userId)
        w.writeName("allowWrite").writeValue(allowWrite)
        w.endObject()
        w.flush()
        String.fromUtf8(readToEnd(out))
    }

    public static func decode(parametersJson: String): AiScheduleParams {
        let fields = AiToolRegistry.parseObjectFields(parametersJson)
        let prompt = firstNonEmpty([fields.get("prompt") ?? ""])
        let systemPrompt = firstNonEmpty([
            fields.get("systemPrompt") ?? "",
            fields.get("system_prompt") ?? ""
        ])
        let userIdRaw = firstNonEmpty([
            fields.get("userId") ?? "",
            fields.get("user_id") ?? ""
        ])
        let allowWriteRaw = firstNonEmpty([
            fields.get("allowWrite") ?? "",
            fields.get("allow_write") ?? ""
        ]).toAsciiLower()
        let allowWrite = allowWriteRaw == "true" || allowWriteRaw == "1" || allowWriteRaw == "yes"
        AiScheduleParams(
            prompt: prompt,
            systemPrompt: systemPrompt,
            userId: parseUserId(userIdRaw),
            allowWrite: allowWrite
        )
    }

    public static func userIdOf(parametersJson: String): Int64 {
        decode(parametersJson).userId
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

    private static func parseUserId(raw: String): Int64 {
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
}
