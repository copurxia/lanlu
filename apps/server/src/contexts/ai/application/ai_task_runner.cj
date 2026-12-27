package lanlu.contexts.ai.application

import std.io.{ByteBuffer, readToEnd}
import stdx.encoding.json.stream.*
import stdx.log.*
import lanlu.contexts.ai.domain.{AiConfig, AiScheduleParamsUtil}
import lanlu.contexts.task.domain.*
import lanlu.shared.utils.*

/**
 * 任务池 taskType = "ai_task" 的执行器。
 *
 * 参数 JSON 由 AiScheduleParamsUtil 编解码：{"prompt": "...", "systemPrompt": "可选", "userId": 9, "allowWrite": false}。
 * 复用 TaskPool 的超时/重试/进度/日志能力；Cron 定时任务通过 taskType=ai_task 调度。
 * 定时任务无用户会话：使用创建者 userId 的个人上下文与权限调用工具；
 * 默认仅暴露只读工具（allowWrite=false），启用写操作时自动裁剪删除/调度管理类高危工具。
 */
public class AiTaskRunner {
    public static func run(taskId: Int64, parameters: String, _: TaskRunnerContext): Unit {
        let logger = getLogger("ai_task_runner")
        TaskIO.appendLog(taskId, "ai_task started")
        try {
            let params = AiScheduleParamsUtil.decode(parameters)
            if (params.prompt.size == 0) {
                fail(taskId, "Missing required parameter: prompt")
                return
            }
            TaskIO.appendLog(taskId, "AI task user=${params.userId} allow_write=${params.allowWrite}")
            TaskModel.updateTaskProgress(taskId, 10, "AI 任务开始")
            let cfg = AiConfig.load()
            if (!cfg.enabled) {
                fail(taskId, "AI assistant is disabled (AI_ENABLED=false)")
                return
            }
            if (!cfg.isConfigured()) {
                fail(taskId, "AI assistant is not configured (AI_API_KEY/AI_BASE_URL/AI_MODEL)")
                return
            }
            TaskIO.appendLog(taskId, "Calling AI model=${cfg.model}")
            TaskModel.updateTaskProgress(taskId, 30, "调用 AI 模型")
            let runtimeNote = "当前任务由定时任务自动触发，没有实时用户对话。请独立完成目标并直接输出可独立阅读的最终结果；不要执行需要用户确认的破坏性操作。"
            let effectiveSystem = if (params.systemPrompt.size > 0) {
                params.systemPrompt + "\n\n[定时任务运行上下文]\n" + runtimeNote
            } else {
                "[定时任务运行上下文]\n" + runtimeNote
            }
            let reply = AssistantService.chatOnceWithOptions(cfg, params.prompt, effectiveSystem, params.userId, params.allowWrite)
            if (!reply.ok) {
                fail(taskId, reply.error)
                return
            }
            TaskModel.updateTaskProgress(taskId, 95, "写入结果")
            let output = buildOutputJson(reply)
            TaskIO.writeOutput(taskId, output)
            TaskIO.appendLog(taskId, "ai_task completed")
            TaskModel.completeTask(taskId, "ai_task completed")
        } catch (e: Exception) {
            logger.error("ai_task failed", ("task_id", taskId.toString()), ("error", e.message))
            fail(taskId, "ai_task failed: ${e.message}")
        }
    }

    private static func buildOutputJson(reply: AssistantReply): String {
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(1)
        w.writeName("content").writeValue(reply.text)
        w.writeName("tool_calls").jsonValue(AssistantService.toolCallsJson(reply.toolCalls))
        w.endObject()
        w.flush()
        String.fromUtf8(readToEnd(out))
    }

    private static func fail(taskId: Int64, message: String): Unit {
        let msg = if (message.size == 0) {
            "Unknown error"
        } else {
            message
        }
        TaskIO.appendLog(taskId, "FAILED: ${msg}")
        TaskModel.failTask(taskId, msg)
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(0)
        w.writeName("error").writeValue(msg)
        w.endObject()
        w.flush()
        TaskIO.writeOutput(taskId, String.fromUtf8(readToEnd(out)))
    }
}
