package lanlu.contexts.ai.domain

import std.collection.ArrayList

/**
 * OpenAI 兼容协议的一条工具调用。
 */
public class AiToolCall {
    public let id: String
    public let name: String
    public let arguments: String

    public init(id: String, name: String, arguments: String) {
        this.id = id
        this.name = name
        this.arguments = arguments
    }
}

/**
 * 对话消息（OpenAI chat/completions 角色）。
 *
 * role: system / user / assistant / tool
 * - assistant 带 toolCalls 时表示模型请求执行工具；
 * - tool 消息用 toolCallId 对应某次工具调用结果。
 */
public class AiMessage {
    public var role: String
    public var content: String
    public var toolCalls: ArrayList<AiToolCall>
    public var toolCallId: String
    public var name: String

    public init(role: String, content: String) {
        this.role = role
        this.content = content
        this.toolCalls = ArrayList<AiToolCall>()
        this.toolCallId = ""
        this.name = ""
    }

    public static func system(content: String): AiMessage {
        AiMessage("system", content)
    }

    public static func user(content: String): AiMessage {
        AiMessage("user", content)
    }

    public static func assistant(content: String): AiMessage {
        AiMessage("assistant", content)
    }

    public static func assistantToolCalls(toolCalls: ArrayList<AiToolCall>): AiMessage {
        let msg = AiMessage("assistant", "")
        msg.toolCalls = toolCalls
        msg
    }

    public static func tool(toolCallId: String, name: String, content: String): AiMessage {
        let msg = AiMessage("tool", content)
        msg.toolCallId = toolCallId
        msg.name = name
        msg
    }
}
