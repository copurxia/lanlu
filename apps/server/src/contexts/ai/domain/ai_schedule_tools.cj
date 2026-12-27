package lanlu.contexts.ai.domain

import std.collection.*
import std.convert.*
import std.io.{ByteBuffer, readToEnd}
import std.time.*
import stdx.encoding.json.stream.*
import lanlu.contexts.task.application.CronService
import lanlu.contexts.task.domain.ScheduledTask
import lanlu.contexts.task.infrastructure.persistence.{TaskDao, TaskData}
import lanlu.shared.utils.TaskIO

/**
 * AI 定时任务（定时指令）工具，面向登录用户：
 * - 任务实际存于 scheduled_tasks，task_type 固定为 ai_task；
 * - 任务参数通过 AiScheduleParamsUtil 编码，包含创建者 userId、prompt、附加 systemPrompt、allowWrite；
 * - 仅创建者可以查看/修改/运行/删除自己的 AI 定时任务；管理员可使用 lanlu_cron_* 管理全部系统定时任务；
 * - 定时任务执行时按创建者身份调用工具，默认只读，开启 allow_write=true 需用户明确同意并传 confirm=true。
 */
public class AiScheduleTools {
    private static let aiTaskType: String = "ai_task"

    public static func register(reg: AiToolRegistry): Unit {
        reg.register(listTool())
        reg.register(createTool())
        reg.register(updateTool())
        reg.register(deleteTool())
        reg.register(runTool())
        reg.register(runsTool())
    }

    private static func listTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"id\":{\"type\":\"string\",\"description\":\"只查看指定 AI 定时任务 ID，可选\"}},\"required\":[]}"
        AiToolSpec(
            "lanlu_ai_schedules",
            "查看当前用户创建的 AI 定时任务（定时 AI 指令）：返回 id、名称、cron 表达式、下次执行时间、启停状态、最近运行状态、prompt、是否允许写操作与调度器运行状态。用于回答「我有哪些定时任务」「我的早报任务什么时候运行」等。管理员查看所有系统定时任务请使用 lanlu_cron_tasks。",
            schema,
            { argumentsJson, userId => executeList(argumentsJson, userId) }
        )
    }

    private static func createTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"name\":{\"type\":\"string\",\"description\":\"任务名称，简洁可读，例如 每日推荐早报；省略时自动生成\"},\"cron_expression\":{\"type\":\"string\",\"description\":\"5 段 cron 表达式（服务器本地时区），例如每天 8:00 用 0 8 * * *，每周一 9:00 用 0 9 * * 1\"},\"prompt\":{\"type\":\"string\",\"description\":\"定时任务每次运行时交给 AI 的完整指令，没有对话历史，需自包含并说明期望输出格式\"},\"system_prompt\":{\"type\":\"string\",\"description\":\"附加系统指令，可选\"},\"allow_write\":{\"type\":\"boolean\",\"description\":\"是否允许定时任务自动执行写操作，默认 false 仅只读；设为 true 前需先取得用户明确同意并传 confirm=true\"},\"confirm\":{\"type\":\"boolean\",\"description\":\"确认开启自动写操作权限（allow_write=true 时必填 true），可选\"},\"enabled\":{\"type\":\"boolean\",\"description\":\"是否启用，默认 true\"},\"priority\":{\"type\":\"integer\",\"description\":\"优先级 0-100，默认 50\"},\"timeout_seconds\":{\"type\":\"integer\",\"description\":\"超时秒数，默认 3600\"}},\"required\":[\"cron_expression\",\"prompt\"]}"
        AiToolSpec(
            "lanlu_ai_schedule_create",
            "为当前用户创建 AI 定时任务（定时指令）：按 cron 表达式周期运行一段自然语言 prompt，AI 会按当前用户权限调用工具生成结果。适用于「每天早上 8 点生成推荐早报」「每周日总结本周阅读」「每天整理未读提醒」等 AI 定时任务。cron 为 5 段表达式并使用服务器本地时区。默认只读（allow_write=false）；只有用户明确要求定时自动修改数据（例如定时自动刮削/整理）时才设置 allow_write=true，并必须先说明影响、取得用户同意后传 confirm=true。",
            schema,
            { argumentsJson, userId => executeCreate(argumentsJson, userId) }
        )
    }

    private static func updateTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"id\":{\"type\":\"string\",\"description\":\"AI 定时任务 ID\"},\"name\":{\"type\":\"string\",\"description\":\"新名称，可选\"},\"cron_expression\":{\"type\":\"string\",\"description\":\"新 5 段 cron 表达式（服务器本地时区），可选\"},\"prompt\":{\"type\":\"string\",\"description\":\"新的定时执行指令，可选\"},\"system_prompt\":{\"type\":\"string\",\"description\":\"新的附加系统指令，可选\"},\"allow_write\":{\"type\":\"boolean\",\"description\":\"是否允许自动写操作，可选；从 false 改为 true 前需取得用户明确同意并传 confirm=true\"},\"confirm\":{\"type\":\"boolean\",\"description\":\"确认开启自动写操作权限，可选\"},\"enabled\":{\"type\":\"boolean\",\"description\":\"启用/暂停任务，可选\"},\"priority\":{\"type\":\"integer\",\"description\":\"新优先级 0-100，可选\"},\"timeout_seconds\":{\"type\":\"integer\",\"description\":\"新超时秒数，可选\"}},\"required\":[\"id\"]}"
        AiToolSpec(
            "lanlu_ai_schedule_update",
            "更新当前用户创建的 AI 定时任务：可修改名称、cron 表达式、prompt、附加系统指令、启停状态、优先级、超时与 allow_write。仅创建者可操作。把 allow_write 从 false 改为 true 前必须先说明定时自动写操作的影响并取得用户明确同意，再传 confirm=true。",
            schema,
            { argumentsJson, userId => executeUpdate(argumentsJson, userId) }
        )
    }

    private static func deleteTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"id\":{\"type\":\"string\",\"description\":\"要删除的 AI 定时任务 ID\"},\"confirm\":{\"type\":\"boolean\",\"description\":\"删除前已向用户说明影响并取得明确同意，必填 true\"}},\"required\":[\"id\"]}"
        AiToolSpec(
            "lanlu_ai_schedule_delete",
            "删除当前用户创建的 AI 定时任务（仅删除定时计划，不删除历史运行记录）。删除前必须向用户说明影响并取得明确同意，再传 confirm=true。",
            schema,
            { argumentsJson, userId => executeDelete(argumentsJson, userId) }
        )
    }

    private static func runTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"id\":{\"type\":\"string\",\"description\":\"AI 定时任务 ID\"},\"wait_seconds\":{\"type\":\"integer\",\"description\":\"等待本次运行完成的秒数 0-60，默认 0（立即返回 task_id）\"}},\"required\":[\"id\"]}"
        AiToolSpec(
            "lanlu_ai_schedule_run",
            "立即手动运行一次当前用户的 AI 定时任务，返回任务池 task_id 与状态；定时计划本身保持不变。可传 wait_seconds（0-60）等待本次运行完成并直接返回结果内容。",
            schema,
            { argumentsJson, userId => executeRun(argumentsJson, userId) }
        )
    }

    private static func runsTool(): AiToolSpec {
        let schema = "{\"type\":\"object\",\"properties\":{\"id\":{\"type\":\"string\",\"description\":\"AI 定时任务 ID；省略时查看当前用户全部 AI 定时任务的最近运行记录，可选\"},\"limit\":{\"type\":\"integer\",\"description\":\"每个任务返回的最近运行条数 1-10，默认 3\"}},\"required\":[]}"
        AiToolSpec(
            "lanlu_ai_schedule_runs",
            "查看当前用户 AI 定时任务的最近运行记录与结果内容：包括任务池 task_id、状态、开始/完成时间、AI 生成的 result_content、调用过的 tool_calls 与错误信息。适合回答「上次早报结果是什么」「定时任务最近有没有失败」。",
            schema,
            { argumentsJson, userId => executeRuns(argumentsJson, userId) }
        )
    }

    // ===== 查询 =====

    private static func executeList(argumentsJson: String, userId: Int64): AiToolResult {
        let loginErr = requireLogin(userId, "查看 AI 定时任务")
        if (loginErr.size > 0) {
            return AiToolResult.error(loginErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let idRaw = firstNonEmpty([
            AiToolRegistry.stringField(args, "id"),
            AiToolRegistry.stringField(args, "task_id")
        ])
        let service = CronService.getInstance()
        let matched = ArrayList<ScheduledTask>()
        if (idRaw.size > 0) {
            let id = parsePositiveInt64(idRaw)
            if (id <= 0) {
                return AiToolResult.error("Invalid task id: ${idRaw}")
            }
            let (task, ownerErr) = loadOwnedTask(id, userId, "查看 AI 定时任务")
            if (ownerErr.size > 0) {
                return AiToolResult.error(ownerErr)
            }
            matched.add(task)
        } else {
            let page = service.getScheduledTasks(1, 200)
            for (task in page.tasks) {
                if (isOwnedAiTask(task, userId)) {
                    matched.add(task)
                }
            }
        }
        let status = service.getStatus()
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("scheduler_running").writeValue(status.running)
        w.writeName("server_time").writeValue(DateTime.now().toString())
        w.writeName("total").writeValue(matched.size)
        w.writeName("schedules")
        w.startArray()
        for (task in matched) {
            writeScheduleObject(w, task)
        }
        w.endArray()
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    private static func executeRuns(argumentsJson: String, userId: Int64): AiToolResult {
        let loginErr = requireLogin(userId, "查看 AI 定时任务运行记录")
        if (loginErr.size > 0) {
            return AiToolResult.error(loginErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let idRaw = firstNonEmpty([
            AiToolRegistry.stringField(args, "id"),
            AiToolRegistry.stringField(args, "task_id")
        ])
        let limit = Int32(AiToolRegistry.intField(args, "limit", 3, 1, 10))
        let schedules = ArrayList<ScheduledTask>()
        if (idRaw.size > 0) {
            let id = parsePositiveInt64(idRaw)
            if (id <= 0) {
                return AiToolResult.error("Invalid task id: ${idRaw}")
            }
            let (task, ownerErr) = loadOwnedTask(id, userId, "查看 AI 定时任务运行记录")
            if (ownerErr.size > 0) {
                return AiToolResult.error(ownerErr)
            }
            schedules.add(task)
        } else {
            let page = CronService.getInstance().getScheduledTasks(1, 200)
            for (task in page.tasks) {
                if (isOwnedAiTask(task, userId)) {
                    schedules.add(task)
                }
            }
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("server_time").writeValue(DateTime.now().toString())
        w.writeName("runs")
        w.startArray()
        var count: Int64 = 0
        let maxTotal: Int64 = 30
        for (schedule in schedules) {
            if (count < maxTotal) {
                let runs = TaskDao.getTasksByTriggerSource("cron:${schedule.id}", limit)
                for (t in runs) {
                    if (count < maxTotal) {
                        writeRunObject(w, schedule, t)
                        count += 1
                    }
                }
            }
        }
        w.endArray()
        w.writeName("total").writeValue(count)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    // ===== 创建 =====

    private static func executeCreate(argumentsJson: String, userId: Int64): AiToolResult {
        let loginErr = requireLogin(userId, "创建 AI 定时任务")
        if (loginErr.size > 0) {
            return AiToolResult.error(loginErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let expr = firstNonEmpty([
            AiToolRegistry.stringField(args, "cron_expression"),
            AiToolRegistry.stringField(args, "cronExpression"),
            AiToolRegistry.stringField(args, "expression")
        ])
        let prompt = AiToolRegistry.stringField(args, "prompt")
        let systemPrompt = firstNonEmpty([
            AiToolRegistry.stringField(args, "system_prompt"),
            AiToolRegistry.stringField(args, "systemPrompt")
        ])
        if (expr.size == 0) {
            return AiToolResult.error("Missing required parameter: cron_expression")
        }
        if (prompt.size == 0) {
            return AiToolResult.error("Missing required parameter: prompt")
        }
        if (prompt.size > 8000) {
            return AiToolResult.error("prompt is too long (max 8000 bytes)")
        }
        if (systemPrompt.size > 4000) {
            return AiToolResult.error("system_prompt is too long (max 4000 bytes)")
        }
        let service = CronService.getInstance()
        let validation = service.validateCronExpression(expr)
        if (!validation.valid) {
            return AiToolResult.error("Invalid cron expression: ${validation.error}")
        }
        let allowWrite = AiToolRegistry.boolField(args, "allow_write",
            AiToolRegistry.boolField(args, "allowWrite", false))
        if (allowWrite) {
            let confirmErr = requireConfirm(args, "创建可自动执行写操作的 AI 定时任务")
            if (confirmErr.size > 0) {
                return AiToolResult.error(confirmErr)
            }
        }
        var name = AiToolRegistry.stringField(args, "name")
        if (name.size == 0) {
            name = defaultScheduleName(prompt)
        }
        if (name.size > 120) {
            return AiToolResult.error("name is too long (max 120 bytes)")
        }
        let enabled = AiToolRegistry.boolField(args, "enabled", true)
        let priority = Int32(AiToolRegistry.intField(args, "priority", 50, 0, 100))
        let timeoutSeconds = Int32(AiToolRegistry.intField(args, "timeout_seconds", 3600, 1, 864000))
        let paramsJson = AiScheduleParamsUtil.encode(prompt, systemPrompt, userId, allowWrite)
        match (service.createScheduledTask(name, expr, aiTaskType,
            taskParameters: paramsJson, enabled: enabled, priority: priority, timeoutSeconds: timeoutSeconds)) {
            case Some(task) =>
                let out = ByteBuffer()
                let w = JsonWriter(out)
                w.startObject()
                w.writeName("success").writeValue(true)
                w.writeName("schedule")
                writeScheduleObject(w, task)
                w.writeName("next_runs")
                w.startArray()
                for (next in validation.nextRuns) {
                    w.writeValue(next)
                }
                w.endArray()
                w.endObject()
                w.flush()
                AiToolResult.ok(String.fromUtf8(readToEnd(out)))
            case None =>
                AiToolResult.error("Failed to create AI scheduled task")
        }
    }

    // ===== 更新 =====

    private static func executeUpdate(argumentsJson: String, userId: Int64): AiToolResult {
        let loginErr = requireLogin(userId, "更新 AI 定时任务")
        if (loginErr.size > 0) {
            return AiToolResult.error(loginErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let idRaw = firstNonEmpty([
            AiToolRegistry.stringField(args, "id"),
            AiToolRegistry.stringField(args, "task_id")
        ])
        if (idRaw.size == 0) {
            return AiToolResult.error("Missing required parameter: id")
        }
        let id = parsePositiveInt64(idRaw)
        if (id <= 0) {
            return AiToolResult.error("Invalid task id: ${idRaw}")
        }
        let service = CronService.getInstance()
        let (existing, ownerErr) = loadOwnedTask(id, userId, "更新 AI 定时任务")
        if (ownerErr.size > 0) {
            return AiToolResult.error(ownerErr)
        }
        var task = existing
        let params = AiScheduleParamsUtil.decode(task.taskParameters)
        var exprChanged = false
        var newExpr = task.cronExpression
        if (args.contains("name")) {
            let name = AiToolRegistry.stringField(args, "name")
            if (name.size == 0) {
                return AiToolResult.error("name must not be empty")
            }
            if (name.size > 120) {
                return AiToolResult.error("name is too long (max 120 bytes)")
            }
            task.name = name
        }
        let expr = firstNonEmpty([
            AiToolRegistry.stringField(args, "cron_expression"),
            AiToolRegistry.stringField(args, "cronExpression"),
            AiToolRegistry.stringField(args, "expression")
        ])
        if (expr.size > 0) {
            let validation = service.validateCronExpression(expr)
            if (!validation.valid) {
                return AiToolResult.error("Invalid cron expression: ${validation.error}")
            }
            newExpr = expr
            task.cronExpression = expr
            exprChanged = true
        }
        var prompt = params.prompt
        if (args.contains("prompt")) {
            prompt = AiToolRegistry.stringField(args, "prompt")
            if (prompt.size == 0) {
                return AiToolResult.error("prompt must not be empty")
            }
            if (prompt.size > 8000) {
                return AiToolResult.error("prompt is too long (max 8000 bytes)")
            }
        }
        var systemPrompt = params.systemPrompt
        if (args.contains("system_prompt") || args.contains("systemPrompt")) {
            systemPrompt = firstNonEmpty([
                AiToolRegistry.stringField(args, "system_prompt"),
                AiToolRegistry.stringField(args, "systemPrompt")
            ])
            if (systemPrompt.size > 4000) {
                return AiToolResult.error("system_prompt is too long (max 4000 bytes)")
            }
        }
        var allowWrite = params.allowWrite
        if (args.contains("allow_write") || args.contains("allowWrite")) {
            let nextAllow = AiToolRegistry.boolField(args, "allow_write",
                AiToolRegistry.boolField(args, "allowWrite", allowWrite))
            if (nextAllow && !allowWrite) {
                let confirmErr = requireConfirm(args, "为 AI 定时任务开启自动写操作权限")
                if (confirmErr.size > 0) {
                    return AiToolResult.error(confirmErr)
                }
            }
            allowWrite = nextAllow
        }
        if (args.contains("enabled")) {
            task.enabled = AiToolRegistry.boolField(args, "enabled", task.enabled)
        }
        if (args.contains("priority")) {
            task.priority = Int32(AiToolRegistry.intField(args, "priority", Int64(task.priority), 0, 100))
        }
        if (args.contains("timeout_seconds")) {
            task.timeoutSeconds = Int32(AiToolRegistry.intField(args, "timeout_seconds", Int64(task.timeoutSeconds), 1, 864000))
        }
        task.taskParameters = AiScheduleParamsUtil.encode(prompt, systemPrompt, userId, allowWrite)
        if (!service.updateScheduledTask(task)) {
            return AiToolResult.error("Failed to update AI scheduled task: ${id}")
        }
        var updated = task
        match (service.getScheduledTask(id)) {
            case Some(t) => updated = t
            case None => ()
        }
        let validation = service.validateCronExpression(newExpr)
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("schedule")
        writeScheduleObject(w, updated)
        w.writeName("next_runs")
        w.startArray()
        if (validation.valid || exprChanged) {
            for (next in validation.nextRuns) {
                w.writeValue(next)
            }
        }
        w.endArray()
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    // ===== 删除 =====

    private static func executeDelete(argumentsJson: String, userId: Int64): AiToolResult {
        let loginErr = requireLogin(userId, "删除 AI 定时任务")
        if (loginErr.size > 0) {
            return AiToolResult.error(loginErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let idRaw = firstNonEmpty([
            AiToolRegistry.stringField(args, "id"),
            AiToolRegistry.stringField(args, "task_id")
        ])
        if (idRaw.size == 0) {
            return AiToolResult.error("Missing required parameter: id")
        }
        let id = parsePositiveInt64(idRaw)
        if (id <= 0) {
            return AiToolResult.error("Invalid task id: ${idRaw}")
        }
        let (task, ownerErr) = loadOwnedTask(id, userId, "删除 AI 定时任务")
        if (ownerErr.size > 0) {
            return AiToolResult.error(ownerErr)
        }
        let confirmErr = requireConfirm(args, "删除 AI 定时任务「${task.name}」（id=${id}）")
        if (confirmErr.size > 0) {
            return AiToolResult.error(confirmErr)
        }
        if (!CronService.getInstance().deleteScheduledTask(id)) {
            return AiToolResult.error("Failed to delete AI scheduled task: ${id}")
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("id").writeValue(id)
        w.writeName("deleted").writeValue(true)
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    // ===== 立即运行 =====

    private static func executeRun(argumentsJson: String, userId: Int64): AiToolResult {
        let loginErr = requireLogin(userId, "运行 AI 定时任务")
        if (loginErr.size > 0) {
            return AiToolResult.error(loginErr)
        }
        let args = AiToolRegistry.parseObjectFields(argumentsJson)
        let idRaw = firstNonEmpty([
            AiToolRegistry.stringField(args, "id"),
            AiToolRegistry.stringField(args, "task_id")
        ])
        if (idRaw.size == 0) {
            return AiToolResult.error("Missing required parameter: id")
        }
        let id = parsePositiveInt64(idRaw)
        if (id <= 0) {
            return AiToolResult.error("Invalid task id: ${idRaw}")
        }
        let (_, ownerErr) = loadOwnedTask(id, userId, "运行 AI 定时任务")
        if (ownerErr.size > 0) {
            return AiToolResult.error(ownerErr)
        }
        if (!CronService.getInstance().triggerTaskNow(id)) {
            return AiToolResult.error("Failed to trigger AI scheduled task: ${id}")
        }
        let latest = latestTaskForSchedule(id)
        let waitSeconds = AiToolRegistry.intField(args, "wait_seconds", 0, 0, 60)
        var taskStatus = latest.status
        var finished = isTerminalTaskStatus(taskStatus)
        var resultContent = ""
        var toolsRaw = ""
        var taskError = latest.lastError
        if (waitSeconds > 0 && latest.id > 0) {
            let deadline = currentTimeMillis() + waitSeconds * 1000
            let finalTask = waitForTaskTerminal(latest.id, deadline)
            taskStatus = finalTask.status
            finished = isTerminalTaskStatus(taskStatus)
            taskError = finalTask.lastError
            if (finished) {
                let rawOutput = readOutputWithRetry(latest.id)
                let effective = if (rawOutput.size > 0) { rawOutput } else { finalTask.result }
                let parsed = AiToolRegistry.parseObjectFields(effective)
                resultContent = parsed.get("content") ?? ""
                toolsRaw = parsed.get("tool_calls") ?? ""
                let parsedError = parsed.get("error") ?? ""
                if (taskError.size == 0) {
                    taskError = parsedError
                }
                if (resultContent.size == 0 && effective.size > 0 && !isJsonObjectOrArray(effective)) {
                    resultContent = effective
                }
            }
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(true)
        w.writeName("scheduled_task_id").writeValue(id)
        w.writeName("task_id").writeValue(latest.id)
        w.writeName("task_status").writeValue(taskStatus)
        if (waitSeconds > 0) {
            w.writeName("waited_seconds").writeValue(waitSeconds)
            w.writeName("finished").writeValue(finished)
            if (finished) {
                w.writeName("result_content").writeValue(resultContent)
                w.writeName("tool_calls")
                writeToolCalls(w, toolsRaw)
                if (taskError.size > 0) {
                    w.writeName("error").writeValue(taskError)
                }
            }
        }
        w.endObject()
        w.flush()
        AiToolResult.ok(String.fromUtf8(readToEnd(out)))
    }

    // ===== 序列化辅助 =====

    private static func writeScheduleObject(w: JsonWriter, task: ScheduledTask): Unit {
        let params = AiScheduleParamsUtil.decode(task.taskParameters)
        w.startObject()
        w.writeName("id").writeValue(task.id)
        w.writeName("name").writeValue(task.name)
        w.writeName("task_type").writeValue(task.taskType)
        w.writeName("cron_expression").writeValue(task.cronExpression)
        w.writeName("enabled").writeValue(task.enabled)
        w.writeName("next_run_at").writeValue(task.nextRunAt)
        w.writeName("last_run_at").writeValue(task.lastRunAt)
        w.writeName("last_run_status").writeValue(task.lastRunStatus)
        w.writeName("last_error").writeValue(task.lastError)
        w.writeName("run_count").writeValue(task.runCount)
        w.writeName("success_count").writeValue(task.successCount)
        w.writeName("failure_count").writeValue(task.failureCount)
        w.writeName("prompt").writeValue(params.prompt)
        w.writeName("system_prompt").writeValue(params.systemPrompt)
        w.writeName("allow_write").writeValue(params.allowWrite)
        w.writeName("priority").writeValue(task.priority)
        w.writeName("timeout_seconds").writeValue(task.timeoutSeconds)
        w.endObject()
    }

    private static func writeRunObject(w: JsonWriter, schedule: ScheduledTask, t: TaskData): Unit {
        let rawOutput = TaskIO.readOutput(t.id, maxBytes: 16 * 1024)
        let effective = if (rawOutput.size > 0) { rawOutput } else { t.result }
        let parsed = AiToolRegistry.parseObjectFields(effective)
        var content = parsed.get("content") ?? ""
        if (content.size == 0 && effective.size > 0 && !isJsonObjectOrArray(effective)) {
            content = effective
        }
        let toolsRaw = parsed.get("tool_calls") ?? ""
        let parsedError = parsed.get("error") ?? ""
        let error = firstNonEmpty([t.lastError, parsedError])
        w.startObject()
        w.writeName("schedule_id").writeValue(schedule.id)
        w.writeName("schedule_name").writeValue(schedule.name)
        w.writeName("task_id").writeValue(t.id)
        w.writeName("status").writeValue(t.status)
        w.writeName("progress").writeValue(t.progress)
        w.writeName("created_at").writeValue(t.createdAt)
        w.writeName("started_at").writeValue(t.startedAt)
        w.writeName("completed_at").writeValue(t.completedAt)
        w.writeName("result_content").writeValue(content)
        w.writeName("tool_calls")
        writeToolCalls(w, toolsRaw)
        if (error.size > 0) {
            w.writeName("error").writeValue(error)
        }
        let statusLower = t.status.trimAscii().toAsciiLower()
        if (statusLower == "failed" || statusLower == "stopped" || (content.size == 0 && !isTerminalTaskStatus(t.status))) {
            let logTail = TaskIO.readLog(t.id, maxBytes: 2 * 1024)
            if (logTail.size > 0) {
                w.writeName("log_tail").writeValue(logTail)
            }
        }
        w.endObject()
    }

    private static func writeToolCalls(w: JsonWriter, raw: String): Unit {
        let trimmed = raw.trimAscii()
        if (isJsonArrayOrObject(trimmed)) {
            w.jsonValue(trimmed)
        } else {
            w.startArray()
            w.endArray()
        }
    }

    // ===== 调度任务辅助 =====

    private static func isOwnedAiTask(task: ScheduledTask, userId: Int64): Bool {
        if (userId <= 0 || task.taskType.toAsciiLower() != aiTaskType) {
            return false
        }
        AiScheduleParamsUtil.decode(task.taskParameters).userId == userId
    }

    private static func loadOwnedTask(taskId: Int64, userId: Int64, action: String): (ScheduledTask, String) {
        let loginErr = requireLogin(userId, action)
        if (loginErr.size > 0) {
            return (ScheduledTask(), loginErr)
        }
        match (CronService.getInstance().getScheduledTask(taskId)) {
            case Some(task) =>
                if (task.taskType.toAsciiLower() != aiTaskType) {
                    return (task, "定时任务 ${taskId} 不是 AI 定时任务")
                }
                let owner = AiScheduleParamsUtil.decode(task.taskParameters).userId
                if (owner != userId) {
                    return (task, "无权操作该 AI 定时任务（仅创建者可以管理）")
                }
                (task, "")
            case None =>
                (ScheduledTask(), "AI 定时任务不存在: ${taskId}")
        }
    }

    private static func latestTaskForSchedule(id: Int64): TaskData {
        let recent = TaskDao.getTasksByTriggerSource("cron:${id}", 10)
        var best = TaskData()
        for (t in recent) {
            if (t.id > best.id) {
                best = t
            }
        }
        best
    }

    private static func waitForTaskTerminal(taskId: Int64, deadlineMs: Int64): TaskData {
        var task = TaskDao.getTaskDataById(taskId)
        while (!isTerminalTaskStatus(task.status) && currentTimeMillis() < deadlineMs) {
            sleep(Duration.millisecond * 300)
            task = TaskDao.getTaskDataById(taskId)
        }
        task
    }

    private static func readOutputWithRetry(taskId: Int64): String {
        var out = TaskIO.readOutput(taskId, maxBytes: 16 * 1024)
        var tries = 0
        while (out.size == 0 && tries < 10) {
            sleep(Duration.millisecond * 100)
            out = TaskIO.readOutput(taskId, maxBytes: 16 * 1024)
            tries += 1
        }
        out
    }

    private static func isTerminalTaskStatus(status: String): Bool {
        let s = status.trimAscii().toAsciiLower()
        s == "completed" || s == "failed" || s == "stopped"
    }

    // ===== 通用辅助 =====

    private static func requireLogin(userId: Int64, action: String): String {
        if (userId <= 0) {
            return "需要登录后才能执行「${action}」。"
        }
        ""
    }

    private static func requireConfirm(args: HashMap<String, String>, action: String): String {
        if (!AiToolRegistry.boolField(args, "confirm", false)) {
            return "执行「${action}」前必须先向用户说明影响并取得明确同意，然后在参数中传 confirm=true 再调用。"
        }
        ""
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

    private static func parsePositiveInt64(raw: String): Int64 {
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

    private static func defaultScheduleName(prompt: String): String {
        let runes = prompt.trimAscii().toRuneArray()
        if (runes.size == 0) {
            return "AI 定时任务"
        }
        let limit = if (runes.size > 24) { 24 } else { runes.size }
        var out = ""
        for (i in 0..limit) {
            out += runes[i].toString()
        }
        out
    }

    private static func currentTimeMillis(): Int64 {
        DateTime.now().toUnixTimeStamp().toMilliseconds()
    }

    private static func isJsonObjectOrArray(raw: String): Bool {
        let trimmed = raw.trimAscii()
        if (trimmed.size == 0) {
            return false
        }
        try {
            let buf = ByteBuffer()
            unsafe { buf.write(trimmed.rawData()) }
            let r = JsonReader(buf)
            match (r.peek()) {
                case Some(BeginObject) => return true
                case Some(BeginArray) => return true
                case _ => return false
            }
        } catch (_: Exception) {
            return false
        }
    }

    private static func isJsonArrayOrObject(raw: String): Bool {
        let trimmed = raw.trimAscii()
        if (trimmed.size == 0) {
            return false
        }
        try {
            let buf = ByteBuffer()
            unsafe { buf.write(trimmed.rawData()) }
            let r = JsonReader(buf)
            return r.peek() == Some(BeginArray) || r.peek() == Some(BeginObject)
        } catch (_: Exception) {
            return false
        }
    }
}
