package lanlu.contexts.ai.interfaces.http

import ignite.*
import std.collection.*
import std.io.{ByteBuffer, readToEnd}
import stdx.encoding.json.stream.*
import lanlu.contexts.ai.application.*
import lanlu.contexts.ai.domain.*
import lanlu.infrastructure.middleware.AuthMiddleware
import lanlu.shared.views.ResponseView
import lanlu.shared.utils.JsonCodec

class AssistantChatRequest {
    var message: String = ""
    var pageContext: String = ""
    let history = ArrayList<AiMessage>()
}

/**
 * 内置 AI 助手 HTTP 入口。
 *
 * GET  /api/assistant/status  返回开关/可用状态与模型名（不泄露 API Key/地址）
 * POST /api/assistant/chat    SSE：status → delta → done（或 error）
 */
public class AssistantController {
    public static func getStatus(ctx: Ctx) {
        let cfg = AiConfig.load()
        let available = cfg.enabled && cfg.isConfigured()
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("enabled").writeValue(cfg.enabled)
        w.writeName("configured").writeValue(cfg.isConfigured())
        w.writeName("available").writeValue(available)
        w
            .writeName("model")
            .writeValue(if (available) {
                cfg.model
            } else {
                ""
            })
        w.endObject()
        w.flush()
        ResponseView.successJson(ctx, String.fromUtf8(readToEnd(out)))
    }

    public static func chat(ctx: Ctx) {
        let userId = match (AuthMiddleware.requireUser(ctx)) {
            case Some(id) => id
            case None =>
                ctx.status(401)
                ResponseView.errorJson(ctx, "Unauthorized", 401)
                return
        }
        let req = parseChatRequest(ctx.bodyString())
        if (req.message.trimAscii().size == 0) {
            ResponseView.errorJson(ctx, "message is required", 400)
            return
        }
        let cfg = AiConfig.load()
        if (!cfg.enabled) {
            ctx.status(403)
            ResponseView.errorJson(ctx, "AI assistant is disabled", 403)
            return
        }
        if (!cfg.isConfigured()) {
            ctx.status(400)
            ResponseView.errorJson(ctx, "AI assistant is not configured", 400)
            return
        }

        let sse = ctx.sse()
        let eventSeq = ArrayList<Int64>()
        eventSeq.add(1)
        let emit = { payload: String, eventName: String =>
            sse.sendEvent(payload, event: eventName, id: eventSeq[0].toString())
            eventSeq[0] = eventSeq[0] + 1
        }
        emit("{\"stage\":\"thinking\"}", "status")
        let onProgress = { progress: AssistantProgress =>
            emit(progressEventJson(progress), "step")
        }
        let tokenPermissions = ctx.getLocal("auth_token_permissions") ?? "*"
        let registry = AiToolRegistry.defaultRegistry().filteredForPermissions(tokenPermissions)
        let reply = AssistantService.chatWithProgress(
            cfg,
            registry,
            userId,
            req.history,
            req.message.trimAscii(),
            req.pageContext,
            onProgress
        )
        if (!reply.ok) {
            emit(messageEventJson(reply.error), "error")
            return
        }
        emit(contentEventJson(reply.text), "delta")
        emit(doneEventJson(reply.toolCalls, reply.attachments), "done")
    }

    private static func progressEventJson(progress: AssistantProgress): String {
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("stage").writeValue(progress.stage)
        w.writeName("round").writeValue(progress.round)
        w.writeName("tool").writeValue(progress.tool)
        w.writeName("arguments").writeValue(progress.arguments)
        w.writeName("ok").writeValue(progress.ok)
        w.writeName("resultPreview").writeValue(progress.resultPreview)
        w.writeName("attachments").jsonValue(attachmentsJson(progress.attachments))
        w.endObject()
        w.flush()
        String.fromUtf8(readToEnd(out))
    }

    private static func contentEventJson(text: String): String {
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("content").writeValue(text)
        w.endObject()
        w.flush()
        String.fromUtf8(readToEnd(out))
    }

    private static func messageEventJson(message: String): String {
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("message").writeValue(message)
        w.endObject()
        w.flush()
        String.fromUtf8(readToEnd(out))
    }

    private static func doneEventJson(
        toolCalls: ArrayList<String>,
        attachments: ArrayList<AiAttachment>
    ): String {
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("toolCalls").jsonValue(AssistantService.toolCallsJson(toolCalls))
        w.writeName("attachments").jsonValue(attachmentsJson(attachments))
        w.endObject()
        w.flush()
        String.fromUtf8(readToEnd(out))
    }

    private static func attachmentsJson(items: ArrayList<AiAttachment>): String {
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startArray()
        for (item in items) {
            w.startObject()
            w.writeName("kind").writeValue(item.kind)
            w.writeName("id").writeValue(item.id)
            w.writeName("title").writeValue(item.title)
            w.writeName("summary").writeValue(item.summary)
            w.writeName("tags").writeValue(item.tags)
            w.writeName("coverAssetId").writeValue(item.coverAssetId)
            w.writeName("pagecount").writeValue(item.pagecount)
            w.endObject()
        }
        w.endArray()
        w.flush()
        String.fromUtf8(readToEnd(out))
    }

    private static func parseChatRequest(body: String): AssistantChatRequest {
        let req = AssistantChatRequest()
        let trimmed = body.trimAscii()
        if (trimmed.size == 0) {
            return req
        }
        try {
            let buf = ByteBuffer()
            unsafe { buf.write(trimmed.rawData()) }
            let r = JsonReader(buf)
            if (r.peek() != Some(BeginObject)) {
                return req
            }
            r.startObject()
            while (r.peek() != EndObject) {
                match (r.readName()) {
                    case "message" => req.message = readStringField(r)
                    case "pageContext" => req.pageContext = readStringField(r)
                    case "history" =>
                        if (r.peek() == Some(BeginArray)) {
                            r.startArray()
                            while (r.peek() != EndArray) {
                                if (r.peek() == Some(BeginObject)) {
                                    var role = ""
                                    var content = ""
                                    r.startObject()
                                    while (r.peek() != EndObject) {
                                        match (r.readName()) {
                                            case "role" => role = readStringField(r)
                                            case "content" => content = readStringField(r)
                                            case _ => r.skip()
                                        }
                                    }
                                    r.endObject()
                                    if ((role == "user" || role == "assistant") && content.trimAscii().size > 0) {
                                        req.history.add(AiMessage(role, content))
                                    }
                                } else {
                                    r.skip()
                                }
                            }
                            r.endArray()
                        } else {
                            r.skip()
                        }
                    case _ => r.skip()
                }
            }
            r.endObject()
        } catch (_: Exception) {}
        req
    }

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
}
