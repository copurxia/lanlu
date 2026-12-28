package lanlu.contexts.ai.interfaces.http

import ignite.*
import std.collection.*
import std.convert.*
import std.fs.*
import std.io.{ByteBuffer, readToEnd}
import stdx.encoding.json.stream.*
import lanlu.contexts.ai.application.*
import lanlu.contexts.ai.domain.*
import lanlu.contexts.ai.infrastructure.persistence.*
import lanlu.infrastructure.middleware.AuthMiddleware
import lanlu.shared.views.ResponseView
import lanlu.shared.utils.JsonCodec

class AssistantHistoryEntry {
    var role: String = ""
    var content: String = ""
    let attachmentIds = ArrayList<String>()
}

class AssistantChatRequest {
    var message: String = ""
    var pageContext: String = ""
    var sessionId: String = ""
    let history = ArrayList<AssistantHistoryEntry>()
    let attachmentIds = ArrayList<String>()
}

class AssistantAttachmentUpload {
    var name: String = ""
    var mimeType: String = ""
    var data: String = ""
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

    /**
     * POST /api/assistant/attachments
     * 上传用户附件（图片/音频/文件），请求体：{ name, mimeType, data(base64 或 data URL) }。
     * 返回附件元数据（url 指向需要登录鉴权的 GET /api/assistant/attachments/{id}）。
     */
    public static func uploadAttachment(ctx: Ctx) {
        let userId = match (AuthMiddleware.requireUser(ctx)) {
            case Some(id) => id
            case None =>
                ctx.status(401)
                ResponseView.errorJson(ctx, "Unauthorized", 401)
                return
        }
        let upload = parseAttachmentUpload(ctx.bodyString())
        let saved = AssistantAttachmentService.saveUpload(userId, upload.name, upload.mimeType, upload.data)
        match (saved.attachment) {
            case Some(att) => ResponseView.successJson(ctx, attachmentJson(att))
            case None =>
                ctx.status(400)
                ResponseView.errorJson(ctx, saved.error, 400)
        }
    }

    /**
     * GET /api/assistant/attachments/{id}
     * 仅附件所有者可读取，返回文件流。
     */
    public static func getAttachment(ctx: Ctx) {
        let userId = match (AuthMiddleware.requireUser(ctx)) {
            case Some(id) => id
            case None =>
                ctx.status(401)
                ResponseView.errorJson(ctx, "Unauthorized", 401)
                return
        }
        let id = match (ctx.paramsOpt("id")) {
            case Some(value) => value.trimAscii()
            case None => ""
        }
        if (!AssistantAttachmentService.isSafeId(id)) {
            ctx.status(400)
            ResponseView.errorJson(ctx, "invalid attachment id", 400)
            return
        }
        let att = match (AssistantAttachmentService.resolveOwned(userId, id)) {
            case Some(value) => value
            case None =>
                ctx.status(404)
                ResponseView.errorJson(ctx, "attachment not found", 404)
                return
        }
        if (att.localPath.size == 0 || !exists(Path(att.localPath))) {
            ctx.status(404)
            ResponseView.errorJson(ctx, "attachment file missing", 404)
            return
        }
        try {
            let fileSize = Int64(FileInfo(att.localPath).size)
            let contentType = if (att.mimeType.size > 0) {
                att.mimeType
            } else {
                "application/octet-stream"
            }
            ctx.setHeader("Content-Type", contentType)
            ctx.setHeader("Cache-Control", "private, max-age=3600")
            ctx.setHeader("X-Content-Type-Options", "nosniff")
            // 不设 Content-Length：h1 流式 writing 使用 chunked 分帧
            ctx.status(200)
            let writer = ctx.writer()
            let f = File(Path(att.localPath), OpenMode.Read)
            try {
                let chunkBufSize: Int64 = 131072
                let chunkBuffer = Array<UInt8>(chunkBufSize, repeat: 0)
                var remaining = fileSize
                while (remaining > 0) {
                    let bytesRead = f.read(chunkBuffer)
                    if (bytesRead <= 0) {
                        break
                    }
                    writer.write(chunkBuffer[0..bytesRead])
                    remaining -= bytesRead
                }
            } finally {
                f.close()
            }
        } catch (e: Exception) {
            ctx.status(500)
            ResponseView.errorJson(ctx, e.message, 500)
        }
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
        let userText = req.message.trimAscii()
        if (userText.size == 0 && req.attachmentIds.size == 0) {
            ResponseView.errorJson(ctx, "message is required", 400)
            return
        }
        if (req.attachmentIds.size > AssistantAttachmentService.maxCountPerMessage) {
            ResponseView.errorJson(ctx, "Too many attachments (max 4)", 400)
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

        let userAttachments = ArrayList<AiAttachment>()
        let seenAttachmentIds = HashMap<String, Bool>()
        for (rawId in req.attachmentIds) {
            let id = rawId.trimAscii()
            if (seenAttachmentIds.contains(id)) {
                continue
            }
            if (!AssistantAttachmentService.isSafeId(id)) {
                ResponseView.errorJson(ctx, "invalid attachment id", 400)
                return
            }
            match (AssistantAttachmentService.resolveOwned(userId, id)) {
                case Some(att) =>
                    seenAttachmentIds[id] = true
                    userAttachments.add(att)
                case None =>
                    ResponseView.errorJson(ctx, "attachment not found", 400)
                    return
            }
        }
        let history = resolveHistory(req.history, userId)

        var conversationId = req.sessionId.trimAscii()
        if (conversationId.size > 0) {
            if (AssistantConversationDao.getConversation(conversationId, userId).isNone()) {
                ctx.status(404)
                ResponseView.errorJson(ctx, "conversation not found", 404)
                return
            }
        } else {
            let title = AssistantConversationService.titleFromMessage(userText, userAttachments.size)
            match (AssistantConversationDao.createConversation(userId, title)) {
                case Some(id) => conversationId = id
                case None =>
                    ctx.status(500)
                    ResponseView.errorJson(ctx, "failed to create conversation", 500)
                    return
            }
        }
        let userExtra = AssistantConversationService.userExtraJson(userAttachments)
        match (AssistantConversationDao.appendMessage(conversationId, userId, "user", userText, "done", userExtra)) {
            case Some(_) => ()
            case None =>
                ctx.status(500)
                ResponseView.errorJson(ctx, "failed to save user message", 500)
                return
        }
        let assistantMessage = match (AssistantConversationDao.appendMessage(conversationId, userId, "assistant", "", "streaming", "{}")) {
            case Some(msg) => msg
            case None =>
                ctx.status(500)
                ResponseView.errorJson(ctx, "failed to save assistant message", 500)
                return
        }
        let recorder = AssistantStreamRecorder(conversationId, userId, assistantMessage.id)

        let sse = ctx.sse()
        let eventSeq = ArrayList<Int64>()
        eventSeq.add(1)
        let emit = { payload: String, eventName: String =>
            try {
                sse.sendEvent(payload, event: eventName, id: eventSeq[0].toString())
                eventSeq[0] = eventSeq[0] + 1
            } catch (_: Exception) {}
        }
        emit(sessionEventJson(conversationId), "session")
        emit("{\"stage\":\"thinking\"}", "status")
        let onProgress = { progress: AssistantProgress =>
            recorder.recordProgress(progress)
            emit(progressEventJson(progress), "step")
        }
        let onDelta = { chunk: String =>
            recorder.recordDelta(chunk)
            emit(contentEventJson(chunk), "delta")
        }
        let onReset = { =>
            recorder.recordReset()
            emit("{}", "reset")
        }
        let sink = AssistantStreamSink(onDelta, onReset)
        let tokenPermissions = ctx.getLocal("auth_token_permissions") ?? "*"
        let baseRegistry = AiToolRegistry.defaultRegistry()
        AiMcpClient.attachTools(baseRegistry, cfg, true)
        let registry = baseRegistry.filteredForPermissions(tokenPermissions)
        let reply = try {
            AssistantService.chatWithProgress(
                cfg,
                registry,
                userId,
                history,
                userText,
                req.pageContext,
                onProgress,
                sink,
                attachments: userAttachments
            )
        } catch (e: Exception) {
            AssistantReply.errorReply("AI request failed: ${e.message}", ArrayList<String>(), ArrayList<AiAttachment>())
        }
        if (!reply.ok) {
            recorder.finishError(reply.error)
            emit(messageEventJson(reply.error), "error")
            return
        }
        recorder.finishDone(reply)
        for (choice in reply.choices) {
            emit(choiceEventJson(choice), "choice")
        }
        emit(doneEventJson(reply.toolCalls, reply.attachments, reply.choices), "done")
    }

    /**
     * GET /api/assistant/conversations?limit=30
     * 返回当前用户的会话列表（按最近更新排序）。
     */
    public static func listConversations(ctx: Ctx) {
        let userId = match (AuthMiddleware.requireUser(ctx)) {
            case Some(id) => id
            case None =>
                ctx.status(401)
                ResponseView.errorJson(ctx, "Unauthorized", 401)
                return
        }
        var limit: Int64 = 30
        let limitRaw = (ctx.query("limit") ?? "").trimAscii()
        if (limitRaw.size > 0) {
            limit = try {
                Int64.parse(limitRaw)
            } catch (_: Exception) {
                30
            }
        }
        if (limit <= 0) {
            limit = 30
        }
        if (limit > 100) {
            limit = 100
        }
        let items = AssistantConversationDao.listConversations(userId, limit)
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startArray()
        for (item in items) {
            w.startObject()
            w.writeName("id").writeValue(item.id)
            w.writeName("title").writeValue(item.title)
            w.writeName("createdAt").writeValue(item.createdAt)
            w.writeName("updatedAt").writeValue(item.updatedAt)
            w.writeName("messageCount").writeValue(item.messageCount)
            w.endObject()
        }
        w.endArray()
        w.flush()
        ResponseView.successJson(ctx, String.fromUtf8(readToEnd(out)))
    }

    /**
     * GET /api/assistant/conversations/{id}
     * 返回会话详情与全部消息（含 steps/attachments/choices 等 extra 对象），用于历史回看与刷新恢复。
     */
    public static func getConversation(ctx: Ctx) {
        let userId = match (AuthMiddleware.requireUser(ctx)) {
            case Some(id) => id
            case None =>
                ctx.status(401)
                ResponseView.errorJson(ctx, "Unauthorized", 401)
                return
        }
        let id = (ctx.paramsOpt("id") ?? "").trimAscii()
        let conversation = match (AssistantConversationDao.getConversation(id, userId)) {
            case Some(item) => item
            case None =>
                ctx.status(404)
                ResponseView.errorJson(ctx, "conversation not found", 404)
                return
        }
        let messages = AssistantConversationDao.listMessages(id, userId)
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("id").writeValue(conversation.id)
        w.writeName("title").writeValue(conversation.title)
        w.writeName("createdAt").writeValue(conversation.createdAt)
        w.writeName("updatedAt").writeValue(conversation.updatedAt)
        w.writeName("messageCount").writeValue(conversation.messageCount)
        w.writeName("messages").startArray()
        for (msg in messages) {
            w.startObject()
            w.writeName("id").writeValue(msg.id)
            w.writeName("role").writeValue(msg.role)
            w.writeName("content").writeValue(msg.content)
            w.writeName("status").writeValue(msg.status)
            w.writeName("createdAt").writeValue(msg.createdAt)
            w.writeName("updatedAt").writeValue(msg.updatedAt)
            w.writeName("extra").jsonValue(safeExtraJson(msg.extraJson))
            w.endObject()
        }
        w.endArray()
        w.endObject()
        w.flush()
        ResponseView.successJson(ctx, String.fromUtf8(readToEnd(out)))
    }

    /**
     * DELETE /api/assistant/conversations/{id}
     * 仅会话所有者可删除，消息通过外键级联删除。
     */
    public static func deleteConversation(ctx: Ctx) {
        let userId = match (AuthMiddleware.requireUser(ctx)) {
            case Some(id) => id
            case None =>
                ctx.status(401)
                ResponseView.errorJson(ctx, "Unauthorized", 401)
                return
        }
        let id = (ctx.paramsOpt("id") ?? "").trimAscii()
        if (AssistantConversationDao.deleteConversation(id, userId)) {
            ResponseView.successJson(ctx, "{\"deleted\":true}")
        } else {
            ctx.status(404)
            ResponseView.errorJson(ctx, "conversation not found", 404)
        }
    }

    private static func safeExtraJson(raw: String): String {
        let trimmed = raw.trimAscii()
        if (trimmed.size >= 2 && trimmed.startsWith("{") && trimmed.endsWith("}")) {
            return trimmed
        }
        "{}"
    }

    private static func sessionEventJson(sessionId: String): String {
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("sessionId").writeValue(sessionId)
        w.writeName("conversationId").writeValue(sessionId)
        w.endObject()
        w.flush()
        String.fromUtf8(readToEnd(out))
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
        attachments: ArrayList<AiAttachment>,
        choices: ArrayList<AiChoice>
    ): String {
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("toolCalls").jsonValue(AssistantService.toolCallsJson(toolCalls))
        w.writeName("attachments").jsonValue(attachmentsJson(attachments))
        w.writeName("choices").jsonValue(choicesJson(choices))
        w.endObject()
        w.flush()
        String.fromUtf8(readToEnd(out))
    }

    private static func choiceEventJson(choice: AiChoice): String {
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        writeChoiceFields(w, choice)
        w.endObject()
        w.flush()
        String.fromUtf8(readToEnd(out))
    }

    private static func choicesJson(choices: ArrayList<AiChoice>): String {
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startArray()
        for (choice in choices) {
            w.startObject()
            writeChoiceFields(w, choice)
            w.endObject()
        }
        w.endArray()
        w.flush()
        String.fromUtf8(readToEnd(out))
    }

    private static func writeChoiceFields(w: JsonWriter, choice: AiChoice): Unit {
        w.writeName("id").writeValue(choice.id)
        w.writeName("title").writeValue(choice.title)
        w.writeName("options").startArray()
        for (option in choice.options) {
            w.startObject()
            w.writeName("label").writeValue(option.label)
            w.writeName("description").writeValue(option.description)
            w.endObject()
        }
        w.endArray()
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
            w.writeName("url").writeValue(item.url)
            w.writeName("name").writeValue(item.name)
            w.writeName("mimeType").writeValue(item.mimeType)
            w.writeName("size").writeValue(item.size)
            w.endObject()
        }
        w.endArray()
        w.flush()
        String.fromUtf8(readToEnd(out))
    }

    private static func attachmentJson(item: AiAttachment): String {
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("kind").writeValue(item.kind)
        w.writeName("id").writeValue(item.id)
        w.writeName("title").writeValue(item.title)
        w.writeName("summary").writeValue(item.summary)
        w.writeName("tags").writeValue(item.tags)
        w.writeName("coverAssetId").writeValue(item.coverAssetId)
        w.writeName("pagecount").writeValue(item.pagecount)
        w.writeName("url").writeValue(item.url)
        w.writeName("name").writeValue(item.name)
        w.writeName("mimeType").writeValue(item.mimeType)
        w.writeName("size").writeValue(item.size)
        w.endObject()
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
                    case "sessionId" => req.sessionId = readStringField(r)
                    case "conversationId" => req.sessionId = readStringField(r)
                    case "attachments" =>
                        let ids = readAttachmentIds(r)
                        for (id in ids) {
                            req.attachmentIds.add(id)
                        }
                    case "history" =>
                        if (r.peek() == Some(BeginArray)) {
                            r.startArray()
                            while (r.peek() != EndArray) {
                                if (r.peek() == Some(BeginObject)) {
                                    let entry = AssistantHistoryEntry()
                                    r.startObject()
                                    while (r.peek() != EndObject) {
                                        match (r.readName()) {
                                            case "role" => entry.role = readStringField(r)
                                            case "content" => entry.content = readStringField(r)
                                            case "attachments" =>
                                                let ids = readAttachmentIds(r)
                                                for (id in ids) {
                                                    entry.attachmentIds.add(id)
                                                }
                                            case _ => r.skip()
                                        }
                                    }
                                    r.endObject()
                                    if (entry.role == "user" || entry.role == "assistant") {
                                        req.history.add(entry)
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

    /**
     * 读取 attachments 数组：元素可以是 {"id":"..."} 或纯字符串 id（字符串按原样读取）。
     */
    private static func readAttachmentIds(r: JsonReader): ArrayList<String> {
        let ids = ArrayList<String>()
        if (r.peek() != Some(BeginArray)) {
            r.skip()
            return ids
        }
        r.startArray()
        while (r.peek() != EndArray) {
            if (r.peek() == Some(BeginObject)) {
                var id = ""
                r.startObject()
                while (r.peek() != EndObject) {
                    match (r.readName()) {
                        case "id" => id = readStringField(r)
                        case _ => r.skip()
                    }
                }
                r.endObject()
                let trimmedId = id.trimAscii()
                if (trimmedId.size > 0) {
                    ids.add(trimmedId)
                }
            } else {
                let rawValue = readStringField(r)
                let trimmedId = rawValue.trimAscii()
                if (trimmedId.size > 0) {
                    ids.add(trimmedId)
                }
            }
        }
        r.endArray()
        ids
    }

    private static func resolveHistory(entries: ArrayList<AssistantHistoryEntry>, userId: Int64): ArrayList<AiMessage> {
        let history = ArrayList<AiMessage>()
        for (entry in entries) {
            let role = entry.role
            if (role != "user" && role != "assistant") {
                continue
            }
            let content = entry.content
            let atts = ArrayList<AiAttachment>()
            if (role == "user") {
                let seen = HashMap<String, Bool>()
                for (rawId in entry.attachmentIds) {
                    if (atts.size >= AssistantAttachmentService.maxCountPerMessage) {
                        break
                    }
                    let id = rawId.trimAscii()
                    if (seen.contains(id) || !AssistantAttachmentService.isSafeId(id)) {
                        continue
                    }
                    match (AssistantAttachmentService.resolveOwned(userId, id)) {
                        case Some(att) =>
                            seen[id] = true
                            atts.add(att)
                        case None => ()
                    }
                }
            }
            let hasContent = content.trimAscii().size > 0
            if (role == "assistant" && !hasContent) {
                continue
            }
            if (role == "user" && !hasContent && atts.size == 0) {
                continue
            }
            if (atts.size > 0) {
                history.add(AiMessage.userWithAttachments(content, atts))
            } else {
                history.add(AiMessage(role, content))
            }
        }
        history
    }

    private static func parseAttachmentUpload(body: String): AssistantAttachmentUpload {
        let upload = AssistantAttachmentUpload()
        let trimmed = body.trimAscii()
        if (trimmed.size == 0) {
            return upload
        }
        try {
            let buf = ByteBuffer()
            unsafe { buf.write(trimmed.rawData()) }
            let r = JsonReader(buf)
            if (r.peek() != Some(BeginObject)) {
                return upload
            }
            r.startObject()
            while (r.peek() != EndObject) {
                match (r.readName()) {
                    case "name" => upload.name = readStringField(r)
                    case "mimeType" => upload.mimeType = readStringField(r)
                    case "data" => upload.data = readStringField(r)
                    case "dataUrl" => upload.data = readStringField(r)
                    case _ => r.skip()
                }
            }
            r.endObject()
        } catch (_: Exception) {}
        upload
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
