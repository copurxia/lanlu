package lanlu.contexts.ai.application

import std.collection.*
import std.io.{ByteBuffer, readToEnd}
import stdx.encoding.json.stream.*
import lanlu.contexts.ai.domain.*
import lanlu.contexts.ai.infrastructure.persistence.*

/**
 * 落库用的助手执行步骤。
 */
public class AssistantStepRecord {
    public let id: String
    public let kind: String
    public let round: Int64
    public let tool: String
    public let arguments: String
    public var status: String
    public var resultPreview: String

    public init(
        id: String,
        kind: String,
        round: Int64,
        tool: String,
        arguments: String,
        status: String,
        resultPreview: String
    ) {
        this.id = id
        this.kind = kind
        this.round = round
        this.tool = tool
        this.arguments = arguments
        this.status = status
        this.resultPreview = resultPreview
    }
}

/**
 * 助手会话辅助：标题生成与附件/选择卡片 JSON 序列化。
 */
public class AssistantConversationService {
    public static func titleFromMessage(content: String, attachmentCount: Int64): String {
        let trimmed = content.trimAscii()
        if (trimmed.size == 0) {
            return if (attachmentCount > 0) {
                "附件对话"
            } else {
                "新对话"
            }
        }
        let firstLine = trimmed.split("\n")[0].trimAscii()
        if (firstLine.size == 0) {
            return if (attachmentCount > 0) {
                "附件对话"
            } else {
                "新对话"
            }
        }
        let runes = firstLine.toRuneArray()
        if (runes.size <= 60) {
            return firstLine
        }
        var out = ""
        for (i in 0..60) {
            out += runes[i].toString()
        }
        out + "…"
    }

    public static func attachmentsJson(items: ArrayList<AiAttachment>): String {
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startArray()
        for (item in items) {
            w.startObject()
            writeAttachmentFields(w, item)
            w.endObject()
        }
        w.endArray()
        w.flush()
        String.fromUtf8(readToEnd(out))
    }

    public static func writeAttachmentFields(w: JsonWriter, item: AiAttachment): Unit {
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
    }

    public static func choicesJson(choices: ArrayList<AiChoice>): String {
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

    public static func writeChoiceFields(w: JsonWriter, choice: AiChoice): Unit {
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

    public static func userExtraJson(attachments: ArrayList<AiAttachment>): String {
        if (attachments.size == 0) {
            return "{}"
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("attachments").jsonValue(attachmentsJson(attachments))
        w.endObject()
        w.flush()
        String.fromUtf8(readToEnd(out))
    }
}

/**
 * 流式回复状态记录器：把执行步骤、增量内容、附件、选择卡片写入 assistant_messages。
 * 内容增量按约 80 字节节流落库，关键事件与结束时强制落库，供刷新后轮询恢复。
 */
public class AssistantStreamRecorder {
    private let conversationId: String
    private let userId: Int64
    private let messageId: String
    private var visibleContent: String = ""
    private let steps = ArrayList<AssistantStepRecord>()
    private let attachments = ArrayList<AiAttachment>()
    private let seenAttachments = HashMap<String, Bool>()
    private var choices = ArrayList<AiChoice>()
    private let toolCalls = ArrayList<String>()
    private var errorMessage: String = ""
    private var status: String = "streaming"
    private var lastPersistedSize: Int64 = -1
    private var stepSeq: Int64 = 0
    private var forceNextDeltaPersist: Bool = true

    public init(conversationId: String, userId: Int64, messageId: String) {
        this.conversationId = conversationId
        this.userId = userId
        this.messageId = messageId
    }

    public func currentContent(): String {
        visibleContent
    }

    public func recordProgress(progress: AssistantProgress): Unit {
        if (progress.stage == "thinking") {
            stepSeq += 1
            steps.add(AssistantStepRecord("step-${stepSeq}", "thinking", progress.round, "", "", "running", ""))
        } else if (progress.stage == "tool_start") {
            settleRunningThinking("done")
            stepSeq += 1
            steps.add(AssistantStepRecord(
                "step-${stepSeq}",
                "tool",
                progress.round,
                progress.tool,
                progress.arguments,
                "running",
                ""
            ))
        } else if (progress.stage == "tool_end") {
            var matched = false
            var i = steps.size - 1
            while (i >= 0) {
                let step = steps[i]
                if (step.kind == "tool" && step.round == progress.round && step.tool == progress.tool && step.status == "running") {
                    step.status = if (progress.ok) {
                        "done"
                    } else {
                        "error"
                    }
                    step.resultPreview = progress.resultPreview
                    matched = true
                    break
                }
                i -= 1
            }
            if (!matched) {
                settleRunningThinking("done")
                stepSeq += 1
                steps.add(AssistantStepRecord(
                    "step-${stepSeq}",
                    "tool",
                    progress.round,
                    progress.tool,
                    progress.arguments,
                    if (progress.ok) {
                        "done"
                    } else {
                        "error"
                    },
                    progress.resultPreview
                ))
            }
        }
        for (att in progress.attachments) {
            addAttachment(att)
        }
        persist()
    }

    public func recordDelta(chunk: String): Unit {
        if (chunk.size == 0) {
            return
        }
        visibleContent += chunk
        let delta = visibleContent.size - lastPersistedSize
        if (forceNextDeltaPersist || lastPersistedSize < 0 || delta >= 80 || delta <= -80) {
            persist()
        }
    }

    public func recordReset(): Unit {
        visibleContent = ""
        forceNextDeltaPersist = true
        persist()
    }

    public func finishDone(reply: AssistantReply): Unit {
        status = "done"
        errorMessage = ""
        visibleContent = reply.text
        for (att in reply.attachments) {
            addAttachment(att)
        }
        choices = reply.choices
        toolCalls.clear()
        for (name in reply.toolCalls) {
            toolCalls.add(name)
        }
        for (step in steps) {
            if (step.status == "running") {
                step.status = "done"
            }
        }
        persist()
    }

    public func finishError(message: String): Unit {
        status = "error"
        errorMessage = message
        for (step in steps) {
            if (step.status == "running") {
                step.status = "error"
            }
        }
        persist()
    }

    private func settleRunningThinking(nextStatus: String): Unit {
        for (step in steps) {
            if (step.kind == "thinking" && step.status == "running") {
                step.status = nextStatus
            }
        }
    }

    private func addAttachment(att: AiAttachment): Unit {
        let key = att.kind + ":" + att.id
        if (!seenAttachments.contains(key)) {
            seenAttachments[key] = true
            attachments.add(att)
        }
    }

    private func buildExtraJson(): String {
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("steps").startArray()
        for (step in steps) {
            w.startObject()
            w.writeName("id").writeValue(step.id)
            w.writeName("kind").writeValue(step.kind)
            w.writeName("round").writeValue(step.round)
            w.writeName("tool").writeValue(step.tool)
            w.writeName("arguments").writeValue(step.arguments)
            w.writeName("status").writeValue(step.status)
            w.writeName("resultPreview").writeValue(step.resultPreview)
            w.endObject()
        }
        w.endArray()
        w.writeName("attachments").jsonValue(AssistantConversationService.attachmentsJson(attachments))
        w.writeName("choices").jsonValue(AssistantConversationService.choicesJson(choices))
        w.writeName("toolCalls").jsonValue(AssistantService.toolCallsJson(toolCalls))
        w.writeName("error").writeValue(errorMessage)
        w.endObject()
        w.flush()
        String.fromUtf8(readToEnd(out))
    }

    private func persist(): Unit {
        let extra = buildExtraJson()
        let _ = AssistantConversationDao.updateMessage(messageId, userId, visibleContent, status, extra)
        lastPersistedSize = visibleContent.size
        forceNextDeltaPersist = false
    }
}
