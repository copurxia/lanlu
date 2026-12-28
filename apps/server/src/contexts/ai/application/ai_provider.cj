package lanlu.contexts.ai.application

import std.collection.*
import std.convert.*
import std.fs.*
import std.io.{ByteBuffer, readToEnd}
import stdx.encoding.json.stream.*
import stdx.encoding.base64.*
import qwest.{Client, ClientBuilder, Response}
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
 * 流式响应中的一个工具调用增量（OpenAI streaming tool_calls delta）。
 */
public class AiStreamToolCallDelta {
    public let index: Int64
    public let id: String
    public let name: String
    public let argumentsFragment: String

    public init(index: Int64, id: String, name: String, argumentsFragment: String) {
        this.index = index
        this.id = id
        this.name = name
        this.argumentsFragment = argumentsFragment
    }
}

/**
 * 解析单个 SSE data 块（chunk JSON）的结果。
 */
public class AiStreamChunk {
    public let content: String
    public let toolCalls: ArrayList<AiStreamToolCallDelta>
    public let error: String

    public init(content: String, toolCalls: ArrayList<AiStreamToolCallDelta>, error: String) {
        this.content = content
        this.toolCalls = toolCalls
        this.error = error
    }
}

private class AiStreamToolAccumulator {
    var id: String = ""
    var name: String = ""
    var arguments: String = ""
}

private class AiStreamState {
    var content: String = ""
    var rawJson: String = ""
    var sawSse: Bool = false
    var sawData: Bool = false
    var error: String = ""
    var done: Bool = false
    let order = ArrayList<Int64>()
    let accum = HashMap<Int64, AiStreamToolAccumulator>()
}

/**
 * OpenAI 兼容 chat/completions 客户端（qwest 实现）。
 *
 * 支持非流式（chat）与流式（chatStream）：
 * - chatStream 请求 stream=true 并解析上游 SSE，边收边回调 onDelta；
 * - 若上游忽略 stream 直接返回普通 JSON，会自动回退为 parseChatResponseJson 并回调一次完整内容。
 */
public class AiProvider {
    /**
     * 构造 chat/completions 请求体（纯函数，便于单测）。
     */
    public static func buildChatRequestJson(
        cfg: AiConfig,
        messages: ArrayList<AiMessage>,
        tools: Array<AiToolSpec>,
        stream!: Bool = false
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
            } else if (m.role == "user" && m.attachments.size > 0) {
                let (textContent, imageUrls) = collectUserAttachmentContent(cfg, m)
                w.writeName("content")
                if (imageUrls.size > 0) {
                    w.startArray()
                    if (textContent.size > 0) {
                        w.startObject()
                        w.writeName("type").writeValue("text")
                        w.writeName("text").writeValue(textContent)
                        w.endObject()
                    }
                    for (dataUrl in imageUrls) {
                        w.startObject()
                        w.writeName("type").writeValue("image_url")
                        w.writeName("image_url").startObject()
                        w.writeName("url").writeValue(dataUrl)
                        w.endObject()
                        w.endObject()
                    }
                    w.endArray()
                } else {
                    w.writeValue(textContent)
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
        if (stream) {
            w.writeName("stream").writeValue(true)
        }
        w.endObject()
        w.flush()
        String.fromUtf8(readToEnd(out))
    }

    /**
     * 把用户消息的媒体附件转换为：① 拼进文本的本地路径/元信息说明；② 可交给支持图片输入模型的 data URL 图片。
     * 不支持图片输入或读取失败时，图片也回退为本地路径说明，不丢弃消息。
     */
    private static func collectUserAttachmentContent(cfg: AiConfig, m: AiMessage): (String, ArrayList<String>) {
        var text = m.content
        let imageUrls = ArrayList<String>()
        for (att in m.attachments) {
            let label = if (att.name.size > 0) {
                att.name
            } else if (att.title.size > 0) {
                att.title
            } else {
                att.id
            }
            let mime = if (att.mimeType.size > 0) {
                att.mimeType
            } else {
                "application/octet-stream"
            }
            if (att.kind == "image" && cfg.supportImageInput && att.localPath.size > 0 && exists(Path(att.localPath))) {
                try {
                    let bytes = File.readFrom(Path(att.localPath))
                    let b64 = toBase64String(bytes)
                    imageUrls.add("data:${mime};base64,${b64}")
                    continue
                } catch (_: Exception) {}
            }
            text += "\n\n[用户附件] " + label + "（" + mime + "，" + att.size.toString() + " 字节）"
            if (att.localPath.size > 0) {
                text += "，本地路径：" + att.localPath
            }
        }
        (text, imageUrls)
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
     * 解析单个 SSE data 块（chat.completion.chunk JSON）。
     */
    public static func parseChatStreamChunk(dataJson: String): AiStreamChunk {
        let deltas = ArrayList<AiStreamToolCallDelta>()
        var content = ""
        var errorMessage = ""
        let trimmed = dataJson.trimAscii()
        if (trimmed.size == 0 || trimmed == "[DONE]") {
            return AiStreamChunk("", deltas, "")
        }
        try {
            let buf = ByteBuffer()
            unsafe { buf.write(trimmed.rawData()) }
            let r = JsonReader(buf)
            if (r.peek() != Some(BeginObject)) {
                return AiStreamChunk("", deltas, "")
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
                                    r.startObject()
                                    while (r.peek() != EndObject) {
                                        match (r.readName()) {
                                            case "delta" =>
                                                if (r.peek() == Some(BeginObject)) {
                                                    r.startObject()
                                                    while (r.peek() != EndObject) {
                                                        match (r.readName()) {
                                                            case "content" => content += readStringField(r)
                                                            case "tool_calls" =>
                                                                if (r.peek() == Some(BeginArray)) {
                                                                    parseStreamToolCalls(r, deltas)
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
            return AiStreamChunk("", deltas, "Failed to parse AI stream chunk: ${e.message}")
        }
        AiStreamChunk(content, deltas, errorMessage)
    }

    private static func parseStreamToolCalls(r: JsonReader, out: ArrayList<AiStreamToolCallDelta>): Unit {
        r.startArray()
        while (r.peek() != EndArray) {
            if (r.peek() == Some(BeginObject)) {
                var index: Int64 = 0
                var id = ""
                var name = ""
                var argumentsFragment = ""
                r.startObject()
                while (r.peek() != EndObject) {
                    match (r.readName()) {
                        case "index" =>
                            let rawIndex = readStringField(r)
                            index = try { Int64.parse(rawIndex) } catch (_: Exception) { 0 }
                        case "id" => id = readStringField(r)
                        case "function" =>
                            if (r.peek() == Some(BeginObject)) {
                                r.startObject()
                                while (r.peek() != EndObject) {
                                    match (r.readName()) {
                                        case "name" => name = readStringField(r)
                                        case "arguments" => argumentsFragment = readStringField(r)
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
                out.add(AiStreamToolCallDelta(index, id, name, argumentsFragment))
            } else {
                r.skip()
            }
        }
        r.endArray()
    }

    private static func processStreamLine(rawLine: String, state: AiStreamState, onDelta: (String) -> Unit): Unit {
        if (state.done) {
            return
        }
        var line = rawLine
        if (line.endsWith("\r")) {
            line = line[0..line.size - 1]
        }
        let trimmed = line.trimAscii()
        if (trimmed.size == 0) {
            return
        }
        if (trimmed.startsWith(":")) {
            state.sawSse = true
            return
        }
        if (line.startsWith("data:")) {
            state.sawSse = true
            state.sawData = true
            let payload = line[5..line.size].trimAscii()
            if (payload.size == 0) {
                return
            }
            if (payload == "[DONE]") {
                state.done = true
                return
            }
            let chunk = parseChatStreamChunk(payload)
            if (chunk.error.size > 0) {
                state.error = chunk.error
                state.done = true
                return
            }
            if (chunk.content.size > 0) {
                state.content += chunk.content
                onDelta(chunk.content)
            }
            for (delta in chunk.toolCalls) {
                match (state.accum.get(delta.index)) {
                    case Some(a) =>
                        if (delta.id.size > 0 && a.id.size == 0) {
                            a.id = delta.id
                        }
                        if (delta.name.size > 0) {
                            a.name += delta.name
                        }
                        a.arguments += delta.argumentsFragment
                    case None =>
                        let a = AiStreamToolAccumulator()
                        a.id = delta.id
                        a.name = delta.name
                        a.arguments = delta.argumentsFragment
                        state.accum[delta.index] = a
                        state.order.add(delta.index)
                }
            }
            return
        }
        if (line.startsWith("event:") || line.startsWith("id:") || line.startsWith("retry:")) {
            state.sawSse = true
            return
        }
        if (!state.sawSse) {
            state.rawJson += line + "\n"
        }
    }

    private static func consumeChatStream(resp: Response, onDelta: (String) -> Unit): AiChatResult {
        let stream = resp.stream()
        let state = AiStreamState()
        let chunks = ArrayList<UInt8>()
        let buf = Array<UInt8>(8192, repeat: 0u8)
        while (!state.done) {
            let n = stream.read(buf)
            if (n <= 0) {
                break
            }
            var i: Int64 = 0
            while (i < n) {
                let b = buf[i]
                if (b == 10u8) {
                    let lineBytes = chunks.toArray()
                    chunks.clear()
                    processStreamLine(String.fromUtf8(lineBytes), state, onDelta)
                } else {
                    chunks.add(b)
                }
                i += 1
            }
        }
        if (!state.done && chunks.size > 0) {
            processStreamLine(String.fromUtf8(chunks.toArray()), state, onDelta)
        }
        if (state.error.size > 0) {
            return AiChatResult(false, "", ArrayList<AiToolCall>(), state.error)
        }
        if (!state.sawData && state.rawJson.trimAscii().size > 0) {
            let fallback = parseChatResponseJson(state.rawJson)
            if (fallback.ok && fallback.content.size > 0) {
                onDelta(fallback.content)
            }
            return fallback
        }
        let toolCalls = ArrayList<AiToolCall>()
        for (idx in state.order) {
            match (state.accum.get(idx)) {
                case Some(a) =>
                    if (a.name.size > 0) {
                        let id = if (a.id.size > 0) {
                            a.id
                        } else {
                            "call_${idx}"
                        }
                        toolCalls.add(AiToolCall(id, a.name, a.arguments))
                    }
                case None => ()
            }
        }
        if (state.content.size == 0 && toolCalls.size == 0) {
            return AiChatResult(false, "", toolCalls, "AI upstream returned empty stream")
        }
        AiChatResult(true, state.content, toolCalls, "")
    }

    /**
     * 发起流式 chat/completions 请求：解析上游 SSE token 增量并通过 onDelta 实时回调。
     * 上游忽略 stream=true 返回普通 JSON 时自动回退为非流式解析。
     */
    public static func chatStream(
        cfg: AiConfig,
        messages: ArrayList<AiMessage>,
        tools: Array<AiToolSpec>,
        onDelta: (String) -> Unit
    ): AiChatResult {
        let requestJson = buildChatRequestJson(cfg, messages, tools, stream: true)
        let timeout = Duration.second * cfg.timeoutSeconds
        var client: ?Client = None
        var response: ?Response = None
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
                .header("Accept", "text/event-stream")
                .body(requestJson)
                .timeout(timeout)
                .send()
            response = Some(resp)
            if (!resp.isSuccess()) {
                let detail = resp.text()
                result = AiChatResult(false, "", ArrayList<AiToolCall>(), "AI upstream HTTP ${resp.status}: ${detail}")
            } else {
                result = consumeChatStream(resp, onDelta)
            }
        } catch (e: Exception) {
            result = AiChatResult(false, "", ArrayList<AiToolCall>(), "AI request failed: ${e.message}")
        }
        match (response) {
            case Some(resp) =>
                try {
                    resp.close()
                } catch (_: Exception) {}
            case None => ()
        }
        match (client) {
            case Some(c) => c.close()
            case None => ()
        }
        result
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
