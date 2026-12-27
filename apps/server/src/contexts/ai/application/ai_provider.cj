package lanlu.contexts.ai.application

import std.collection.*
import std.io.{ByteBuffer, readToEnd}
import stdx.encoding.json.stream.*
import qwest.{Client, ClientBuilder}
import lanlu.contexts.ai.domain.*
import lanlu.shared.utils.JsonCodec

/**
 * 一次 chat/completions 调用的结果。
 */
public class AiChatResult {
    public let ok: Bool
    public let content: String
    public let toolCalls: ArrayList<AiToolCall>
    public let error: String

    public init(ok: Bool, content: String, toolCalls: ArrayList<AiToolCall>, error: String) {
        this.ok = ok
        this.content = content
        this.toolCalls = toolCalls
        this.error = error
    }
}

/**
 * OpenAI 兼容 chat/completions 客户端（qwest 实现）。
 *
 * 只处理非流式响应（Phase 1）：服务端拿到完整回复后再通过 SSE 推给前端，
 * 避免在 Cangjie 侧解析上游 token 流；后续可升级为真流式。
 */
public class AiProvider {
    /**
     * 构造 chat/completions 请求体（纯函数，便于单测）。
     */
    public static func buildChatRequestJson(
        cfg: AiConfig,
        messages: ArrayList<AiMessage>,
        tools: Array<AiToolSpec>
    ): String {
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("model").writeValue(cfg.model)
        w.writeName("messages").startArray()
        for (m in messages) {
            w.startObject()
            w.writeName("role").writeValue(m.role)
            if (m.role == "assistant" && m.toolCalls.size > 0) {
                w.writeName("content").writeValue(m.content)
                w.writeName("tool_calls").startArray()
                for (tc in m.toolCalls) {
                    w.startObject()
                    w.writeName("id").writeValue(tc.id)
                    w.writeName("type").writeValue("function")
                    w.writeName("function").startObject()
                    w.writeName("name").writeValue(tc.name)
                    w.writeName("arguments").writeValue(tc.arguments)
                    w.endObject()
                    w.endObject()
                }
                w.endArray()
            } else if (m.role == "tool") {
                w.writeName("content").writeValue(m.content)
                w.writeName("tool_call_id").writeValue(m.toolCallId)
                if (m.name.size > 0) {
                    w.writeName("name").writeValue(m.name)
                }
            } else {
                w.writeName("content").writeValue(m.content)
            }
            w.endObject()
        }
        w.endArray()
        w.writeName("max_tokens").writeValue(cfg.maxTokens)
        w.writeName("temperature").writeValue(0.3)
        if (tools.size > 0) {
            w.writeName("tools").startArray()
            for (t in tools) {
                w.startObject()
                w.writeName("type").writeValue("function")
                w.writeName("function").startObject()
                w.writeName("name").writeValue(t.name)
                w.writeName("description").writeValue(t.description)
                w.writeName("parameters").jsonValue(t.parametersJson)
                w.endObject()
                w.endObject()
            }
            w.endArray()
        }
        w.endObject()
        w.flush()
        String.fromUtf8(readToEnd(out))
    }

    /**
     * 解析 chat/completions 响应体（纯函数，便于单测）。
     */
    public static func parseChatResponseJson(body: String): AiChatResult {
        let toolCalls = ArrayList<AiToolCall>()
        var content = ""
        var errorMessage = ""
        let trimmed = body.trimAscii()
        if (trimmed.size == 0) {
            return AiChatResult(false, "", toolCalls, "Empty response from AI upstream")
        }
        try {
            let buf = ByteBuffer()
            unsafe { buf.write(trimmed.rawData()) }
            let r = JsonReader(buf)
            if (r.peek() != Some(BeginObject)) {
                return AiChatResult(false, "", toolCalls, "AI upstream response is not a JSON object")
            }
            r.startObject()
            while (r.peek() != EndObject) {
                match (r.readName()) {
                    case "error" =>
                        if (r.peek() == Some(BeginObject)) {
                            r.startObject()
                            while (r.peek() != EndObject) {
                                match (r.readName()) {
                                    case "message" => errorMessage = readStringField(r)
                                    case _ => r.skip()
                                }
                            }
                            r.endObject()
                        } else {
                            errorMessage = readStringField(r)
                        }
                    case "choices" =>
                        if (r.peek() == Some(BeginArray)) {
                            r.startArray()
                            var index = 0
                            while (r.peek() != EndArray) {
                                if (index == 0 && r.peek() == Some(BeginObject)) {
                                    let parsed = parseChoice(r)
                                    if (parsed.content.size > 0) {
                                        content = parsed.content
                                    }
                                    for (tc in parsed.toolCalls) {
                                        toolCalls.add(tc)
                                    }
                                } else {
                                    r.skip()
                                }
                                index += 1
                            }
                            r.endArray()
                        } else {
                            r.skip()
                        }
                    case _ => r.skip()
                }
            }
            r.endObject()
        } catch (e: Exception) {
            return AiChatResult(false, "", toolCalls, "Failed to parse AI response: ${e.message}")
        }
        if (errorMessage.size > 0) {
            return AiChatResult(false, "", toolCalls, errorMessage)
        }
        if (content.size == 0 && toolCalls.size == 0) {
            return AiChatResult(false, "", toolCalls, "AI upstream returned empty choices")
        }
        AiChatResult(true, content, toolCalls, "")
    }

    private static func parseChoice(r: JsonReader): AiChatResult {
        var content = ""
        let toolCalls = ArrayList<AiToolCall>()
        r.startObject()
        while (r.peek() != EndObject) {
            match (r.readName()) {
                case "message" =>
                    if (r.peek() == Some(BeginObject)) {
                        r.startObject()
                        while (r.peek() != EndObject) {
                            match (r.readName()) {
                                case "content" => content = readStringField(r)
                                case "tool_calls" =>
                                    if (r.peek() == Some(BeginArray)) {
                                        parseToolCalls(r, toolCalls)
                                    } else {
                                        r.skip()
                                    }
                                case _ => r.skip()
                            }
                        }
                        r.endObject()
                    } else {
                        r.skip()
                    }
                case _ => r.skip()
            }
        }
        r.endObject()
        AiChatResult(true, content, toolCalls, "")
    }

    private static func parseToolCalls(r: JsonReader, out: ArrayList<AiToolCall>): Unit {
        r.startArray()
        while (r.peek() != EndArray) {
            if (r.peek() == Some(BeginObject)) {
                var id = ""
                var name = ""
                var arguments = ""
                r.startObject()
                while (r.peek() != EndObject) {
                    match (r.readName()) {
                        case "id" => id = readStringField(r)
                        case "function" =>
                            if (r.peek() == Some(BeginObject)) {
                                r.startObject()
                                while (r.peek() != EndObject) {
                                    match (r.readName()) {
                                        case "name" => name = readStringField(r)
                                        case "arguments" => arguments = readStringField(r)
                                        case _ => r.skip()
                                    }
                                }
                                r.endObject()
                            } else {
                                r.skip()
                            }
                        case _ => r.skip()
                    }
                }
                r.endObject()
                if (name.size > 0) {
                    out.add(AiToolCall(id, name, arguments))
                }
            } else {
                r.skip()
            }
        }
        r.endArray()
    }

    /**
     * 读取当前字段的字符串值：null → ""，非字符串（如对象/数组）→ 原文。
     */
    private static func readStringField(r: JsonReader): String {
        let bytes = r.readValueBytes()
        let raw = String.fromUtf8(bytes).trimAscii()
        if (raw.size == 0 || raw == "null") {
            return ""
        }
        try {
            JsonCodec.decode<String>(raw)
        } catch (_: Exception) {
            raw
        }
    }

    /**
     * 发起一次非流式 chat/completions 请求。
     */
    public static func chat(
        cfg: AiConfig,
        messages: ArrayList<AiMessage>,
        tools: Array<AiToolSpec>
    ): AiChatResult {
        let requestJson = buildChatRequestJson(cfg, messages, tools)
        let timeout = Duration.second * cfg.timeoutSeconds
        var client: ?Client = None
        var result = AiChatResult(false, "", ArrayList<AiToolCall>(), "AI request failed")
        try {
            let c = ClientBuilder()
                .connectTimeout(timeout)
                .readTimeout(timeout)
                .writeTimeout(timeout)
                .poolMaxIdlePerHost(2)
                .build()
            client = Some(c)
            let resp = c
                .post(cfg.chatCompletionsUrl())
                .header("Authorization", "Bearer " + cfg.apiKey)
                .header("Content-Type", "application/json")
                .header("Accept", "application/json")
                .body(requestJson)
                .timeout(timeout)
                .send()
            if (!resp.isSuccess()) {
                let detail = resp.text()
                result = AiChatResult(false, "", ArrayList<AiToolCall>(), "AI upstream HTTP ${resp.status}: ${detail}")
            } else {
                result = parseChatResponseJson(resp.text())
            }
        } catch (e: Exception) {
            result = AiChatResult(false, "", ArrayList<AiToolCall>(), "AI request failed: ${e.message}")
        }
        match (client) {
            case Some(c) => c.close()
            case None => ()
        }
        result
    }
}
