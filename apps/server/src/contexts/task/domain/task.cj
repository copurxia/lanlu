package lanlu.contexts.task.domain

import lanlu.contexts.task.*
import lanlu.contexts.task.infrastructure.persistence.*
import lanlu.shared.utils.*
import std.collection.*
import std.time.*
import std.io.{ByteBuffer, readToEnd}
import stdx.encoding.json.stream.*

/**
 * Task任务数据模型
 */
public class Task {
    public var id: Int64
    public var name: String
    public var status: String
    public var progress: Int32
    public var message: String

    // 扩展字段
    public var taskType: String
    public var pluginNamespace: String
    public var parameters: String
    public var result: String
    public var createdAt: String
    public var startedAt: String
    public var completedAt: String
    public var priority: Int32
    public var groupId: String
    public var timeoutAt: String
    public var triggerSource: String
    public var waitForTaskId: Int64 // 条件驱动：等待指定任务完成后才能执行
    public var phase: String
    public var waitingReason: String
    public var activeKey: String

    public mut prop taskStatus: TaskStatus {
        get() {
            TaskStatus.fromDb(status)
        }
        set(value) {
            status = value.toDb()
        }
    }

    public init(id: Int64, name: String, status: String, progress: Int32, message: String, taskType!: String = "",
        pluginNamespace!: String = "", parameters!: String = "", result!: String = "", createdAt!: String = "",
        startedAt!: String = "", completedAt!: String = "", priority!: Int32 = 50, groupId!: String = "",
        timeoutAt!: String = "", triggerSource!: String = "", waitForTaskId!: Int64 = 0, phase!: String = "",
        waitingReason!: String = "", activeKey!: String = "") {
        this.id = id
        this.name = name
        this.status = status
        this.progress = progress
        this.message = message
        this.taskType = taskType
        this.pluginNamespace = pluginNamespace
        this.parameters = parameters
        this.result = result
        this.createdAt = createdAt
        this.startedAt = startedAt
        this.completedAt = completedAt
        this.priority = priority
        this.groupId = groupId
        this.timeoutAt = timeoutAt
        this.triggerSource = triggerSource
        this.waitForTaskId = waitForTaskId
        this.phase = phase
        this.waitingReason = waitingReason
        this.activeKey = activeKey
    }

    /**
     * 转换为JSON字符串
     */
    public func toJson(): String {
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("id").writeValue(id)
        w.writeName("name").writeValue(name)
        w.writeName("status").writeValue(status)
        w.writeName("progress").writeValue(progress)
        w.writeName("message").writeValue(message)
        w.writeName("taskType").writeValue(taskType)
        w.writeName("pluginNamespace").writeValue(pluginNamespace)

        // parameters may be a raw JSON object/array string or a plain string.
        let p = parameters.trimAscii()
        w.writeName("parameters")
        if ((p.startsWith("{") && p.endsWith("}")) || (p.startsWith("[") && p.endsWith("]"))) {
            w.jsonValue(p)
        } else {
            w.writeValue(parameters)
        }

        w.writeName("result").writeValue(result)
        w.writeName("createdAt").writeValue(createdAt)
        w.writeName("startedAt").writeValue(startedAt)
        w.writeName("completedAt").writeValue(completedAt)
        w.writeName("priority").writeValue(priority)
        w.writeName("groupId").writeValue(groupId)
        w.writeName("timeoutAt").writeValue(timeoutAt)
        w.writeName("triggerSource").writeValue(triggerSource)
        w.writeName("phase").writeValue(phase)
        w.writeName("waitingReason").writeValue(waitingReason)
        w.writeName("activeKey").writeValue(activeKey)
        w.endObject()
        w.flush()
        return String.fromUtf8(readToEnd(out))
    }
}

/**
 * Task任务分页结果
 */
public class TaskPageResult {
    public var tasks: Array<Task>
    public var total: Int32
    public var page: Int32
    public var pageSize: Int32
    public var totalPages: Int32

    public init() {
        this.tasks = Array<Task>()
        this.total = 0
        this.page = 1
        this.pageSize = 10
        this.totalPages = 0
    }

    public init(tasks: Array<Task>, total: Int32, page: Int32, pageSize: Int32) {
        this.tasks = tasks
        this.total = total
        this.page = page
        this.pageSize = pageSize
        this.totalPages = (total + pageSize - 1) / pageSize // 向上取整
    }

    /**
     * 转换为JSON字符串
     */
    public func toJson(): String {
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("tasks")
        w.startArray()
        for (t in tasks) {
            w.jsonValue(t.toJson())
        }
        w.endArray()
        w.writeName("total").writeValue(total)
        w.writeName("page").writeValue(page)
        w.writeName("pageSize").writeValue(pageSize)
        w.writeName("totalPages").writeValue(totalPages)
        w.endObject()
        w.flush()
        return String.fromUtf8(readToEnd(out))
    }
}

/**
 * Task数据访问层
 */
public class TaskModel {
    // 注意：数据库表初始化已由迁移系统处理
    // 原 initialize()、fixTableSchema() 和 ensureColumnExists() 方法已移除
    // 请参考 src/migrations/versions/v001_initial_schema.cj

    /**
     * 根据ID获取任务
     */
    public static func getTaskById(id: Int64): Task {
        let logger = getLogger("task_model")
        logger.debug("根据ID获取任务", [("id", id.toString())])
        let data = TaskDao.getTaskDataById(id)
        let task = convertToTask(data)

        // 从任务IO读取日志与最终输出（如果存在则覆盖DB中的message/result）
        if (task.id != 0) {
            let ioLog = TaskIO.readLog(task.id)
            if (ioLog.size > 0) {
                task.message = ioLog
            }
            let ioOutput = TaskIO.readOutput(task.id)
            if (ioOutput.size > 0) {
                task.result = ioOutput
            }
        }

        return task
    }

    /**
     * 分页获取任务列表
     */
    public static func getTasksWithPagination(page: Int32, pageSize: Int32): TaskPageResult {
        let logger = getLogger("task_model")
        logger.info("分页获取任务列表", [("page", page.toString()), ("pageSize", pageSize.toString())])

        // 获取总数
        let total = TaskDao.getTaskCount()

        // 计算偏移量
        let offset = (page - 1) * pageSize

        // 获取分页数据
        let tasksData = TaskDao.getTasksWithPagination(offset, pageSize)

        // 转换为Task数组
        var taskList = ArrayList<Task>()
        for (taskData in tasksData) {
            taskList.add(convertToTask(taskData))
        }
        // 转换 ArrayList 为 Array
        let taskListSize = taskList.size
        var tasks = Array<Task>()
        if (taskListSize > 0) {
            tasks = Array<Task>(taskListSize, {_ => Task(0, "", "", 0, "")})
            for (i in 0..taskListSize) {
                tasks[i] = taskList[i]
            }
        } else {
            tasks = Array<Task>()
        }

        let result = TaskPageResult(tasks, total, page, pageSize)
        logger.info("分页查询完成", [("total", total.toString()), ("returned", tasks.size.toString())])

        return result
    }

    /**
     * 创建新任务
     */
    public static func createTask(name: String, taskType: String): Task {
        let logger = getLogger("task_model")
        let currentTime = getCurrentTimeString()

        let task = Task(
            0,
            name,
            TaskStatus.Pending.toDb(),
            0,
            "任务已创建",
            taskType: taskType,
            pluginNamespace: "",
            parameters: "",
            result: "",
            createdAt: currentTime,
            startedAt: "",
            completedAt: "",
            priority: 50,
            groupId: "",
            timeoutAt: "",
            triggerSource: "manual"
        )

        let data = convertToTaskData(task)
        let success = TaskDao.createTaskData(data)
        if (success) {
            task.id = data.id // 设置数据库返回的自增ID
            logger.debug("创建任务成功", [("id", data.id.toString()), ("name", name)])
        } else {
            logger.error("创建任务失败", ("name", name))
        }

        return task
    }

    /**
     * 创建带参数的任务
     */
    public static func createTaskWithOptions(name: String, taskType: String, parameters: String, priority: Int32,
        groupId: String, triggerSource: String, activeKey!: String = ""): Task {
        let logger = getLogger("task_model")
        let currentTime = getCurrentTimeString()

        let timeoutAt = ""

        let task = Task(
            0,
            name,
            TaskStatus.Pending.toDb(),
            0,
            "任务已创建",
            taskType: taskType,
            pluginNamespace: "",
            parameters: parameters,
            result: "",
            createdAt: currentTime,
            startedAt: "",
            completedAt: "",
            priority: priority,
            groupId: groupId,
            timeoutAt: timeoutAt,
            triggerSource: triggerSource,
            phase: "queued",
            activeKey: activeKey
        )

        let data = convertToTaskData(task)
        let success = TaskDao.createTaskData(data)
        if (success) {
            task.id = data.id
            logger.info("创建任务成功", [("id", data.id.toString()), ("name", name), ("task_type", taskType)])
        } else {
            logger.error("创建任务失败", ("name", name), ("task_type", taskType))
        }

        return task
    }

    /**
     * 创建任务（完整版，单次数据库操作）
     * 适用于需要同时设置 parameters、progress、message 的场景
     * 减少数据库连接次数，提升性能
     */
    public static func createTaskFull(
        name: String,
        taskType: String,
        parameters: String,
        progress: Int32,
        message: String
    ): Task {
        let logger = getLogger("task_model")
        let currentTime = getCurrentTimeString()

        let idOpt = TaskDao.createTaskDataFull(
            name,
            taskType,
            TaskStatus.Running.toDb(),
            progress,
            message,
            parameters,
            50,
            "manual"
        )

        match (idOpt) {
            case Some(id) =>
                logger.debug("创建完整任务成功", ("id", id.toString()), ("name", name))
                return Task(
                    id,
                    name,
                    TaskStatus.Running.toDb(),
                    progress,
                    message,
                    taskType: taskType,
                    pluginNamespace: "",
                    parameters: parameters,
                    result: "",
                    createdAt: currentTime,
                    startedAt: "",
                    completedAt: "",
                    priority: 50,
                    groupId: "",
                    timeoutAt: "",
                    triggerSource: "manual"
                )
            case None =>
                logger.error("创建完整任务失败", ("name", name))
                return Task(
                    0,
                    name,
                    TaskStatus.Failed.toDb(),
                    0,
                    "创建任务失败",
                    taskType: taskType,
                    pluginNamespace: "",
                    parameters: "",
                    result: "",
                    createdAt: currentTime,
                    startedAt: "",
                    completedAt: "",
                    priority: 50,
                    groupId: "",
                    timeoutAt: "",
                    triggerSource: "manual"
                )
        }
    }

    /**
     * 启动任务
     */
    public static func startTask(id: Int64): Bool {
        let logger = getLogger("task_model")
        let success = TaskDao.updateTaskStatus(id, TaskStatus.Running, "任务已启动", 0)
        if (success) {
            logger.debug("启动任务成功", ("id", id.toString()))
        } else {
            logger.error("启动任务失败", ("id", id.toString()))
        }
        return success
    }

    /**
     * 停止任务
     */
    public static func stopTask(id: Int64): Bool {
        let logger = getLogger("task_model")
        let success = TaskDao.updateTaskStatus(id, TaskStatus.Stopped, "任务已停止", 0)
        if (success) {
            logger.debug("停止任务成功", ("id", id.toString()))
        } else {
            logger.error("停止任务失败", ("id", id.toString()))
        }
        return success
    }

    /**
     * 删除任务
     */
    public static func deleteTask(id: Int64): Bool {
        let logger = getLogger("task_model")
        let success = TaskDao.deleteTask(id)
        if (success) {
            logger.debug("删除任务成功", ("id", id.toString()))
        } else {
            logger.error("删除任务失败", ("id", id.toString()))
        }
        return success
    }

    /**
     * 更新任务进度
     */
    public static func updateTaskProgress(id: Int64, progress: Int32, message: String): Bool {
        let logger = getLogger("task_model")
        let success = TaskDao.updateTaskProgressPreserveStatus(id, progress, message)
        if (success) {
            logger.debug("更新任务进度", [("id", id.toString()), ("progress", progress.toString())])
        } else {
            logger.error("更新任务进度失败", ("id", id.toString()), ("progress", progress.toString()))
        }
        return success
    }

    /**
     * 将任务显式标记为等待态。
     */
    public static func markTaskWaiting(id: Int64, message: String, progress!: Int32 = 0, waitingReason!: String = "",
        phase!: String = "waiting"): Bool {
        let logger = getLogger("task_model")
        let success = TaskDao.updateTaskWaitingState(id, message, progress, phase, waitingReason)
        if (success) {
            logger.debug("标记任务等待成功", ("id", id.toString()))
        } else {
            logger.error("标记任务等待失败", ("id", id.toString()))
        }
        return success
    }

    /**
     * 完成任务
     */
    public static func completeTask(id: Int64, result: String): Bool {
        return completeTaskWithPhase(id, result, "")
    }

    /**
     * 完成任务并保留显式阶段，用于两阶段任务协议的阶段终态。
     *
     * 写入走 fenced DAO：只有仍持有该行租约的 worker 能落终态。
     * 租约被回收后（进程重启、租约过期重新排队、别的实例接手）写入影响 0 行，
     * 调用方据此放弃后续副作用，避免「旧 worker 覆盖新 worker 的结果」。
     */
    public static func completeTaskWithPhase(id: Int64, result: String, phase: String): Bool {
        let logger = getLogger("task_model")
        let data = TaskDao.getTaskDataById(id)
        if (data.id == 0) {
            logger.error("任务不存在，无法完成", ("id", id.toString()))
            TaskMetrics.incCounter("task_terminal_total{result=missing,status=completed}")
            return false
        }

        let previousStatus = data.status
        // 未显式指定阶段时用「completed」对应的默认阶段，而不是沿用执行中的 phase，
        // 否则完成任务会残留 phase=executing，与 status 自相矛盾。
        let effectivePhase = if (phase.trimAscii().size > 0) { phase } else { TaskStatus.Completed.defaultPhase() }
        let token = TaskLeaseRegistry.tokenFor(id)
        let success = TaskDao.completeTaskFenced(id, result, effectivePhase, token)
        if (success) {
            logger.debug("完成任务成功", ("id", id), ("phase", effectivePhase))
        } else {
            logger.warn("完成任务写入未生效（租约已失效或任务已不在运行态）", ("id", id.toString()),
                ("phase", effectivePhase))
        }
        observeTerminal(data, previousStatus, "completed", "", success)
        return success
    }

    /**
     * 任务失败
     *
     * 不再一律判死：失败先分类，再按重试策略决定去向。
     * - 持租约的 worker + 可重试原因 + 未耗尽次数 → 回到 pending 并按指数退避重排；
     * - 持租约的 worker + 可重试原因 + 次数耗尽 → 死信（status=failed + phase=dead）；
     * - 不可重试原因（无封面、参数非法、用户取消、未知任务类型……）→ 直接失败；
     * - 无租约令牌的调用方（HTTP / 回调线程写别的任务）→ 保持既有语义，直接失败。
     */
    public static func failTask(id: Int64, errorMessage: String): Bool {
        let logger = getLogger("task_model")
        let data = TaskDao.getTaskDataById(id)
        if (data.id == 0) {
            logger.error("任务不存在，无法标记失败", ("id", id.toString()))
            TaskMetrics.incCounter("task_terminal_total{result=missing,status=failed}")
            return false
        }

        let previousStatus = data.status
        let token = TaskLeaseRegistry.tokenFor(id)
        let reason = TaskFailureClassifier.classify(errorMessage)
        let maxAttempts = if (data.maxAttempts > 0) { data.maxAttempts } else { TaskRetryPolicy.defaultMaxAttempts() }
        let attempts = if (data.attempts > 0) { data.attempts } else { 1 }

        var writeOk = false
        var outcome = "failed"
        if (token.size > 0 && TaskRetryPolicy.isRetryable(reason)) {
            if (attempts < maxAttempts) {
                let delay = TaskRetryPolicy.backoffSeconds(attempts)
                let message = TaskRetryPolicy.retryMessage(reason, attempts, maxAttempts, delay)
                writeOk = TaskDao.requeueForRetryFenced(id, message, reason, delay, errorMessage, token)
                outcome = "requeued"
                if (writeOk) {
                    logger.warn("任务失败，已重新排队等待重试", ("id", id.toString()), ("reason", reason),
                        ("attempts", attempts.toString()), ("max_attempts", maxAttempts.toString()),
                        ("delay_seconds", delay.toString()), ("error", errorMessage))
                }
            } else {
                let message = "${TaskRetryPolicy.deadMessage(reason, attempts, maxAttempts)}：${errorMessage}"
                writeOk = TaskDao.failTaskFenced(id, message, reason, token, true)
                outcome = "dead"
                if (writeOk) {
                    logger.error("任务重试次数耗尽，转入死信", ("id", id.toString()), ("reason", reason),
                        ("attempts", attempts.toString()), ("max_attempts", maxAttempts.toString()),
                        ("error", errorMessage))
                }
            }
        } else {
            writeOk = TaskDao.failTaskFenced(id, errorMessage, reason, token, false)
            if (writeOk) {
                logger.debug("任务失败标记成功", ("id", id.toString()), ("error", errorMessage))
            }
        }

        if (!writeOk) {
            logger.warn("任务失败写入未生效（租约已失效或任务已不在运行态）", ("id", id.toString()),
                ("outcome", outcome))
        }
        observeTerminal(data, previousStatus, outcome, errorMessage, writeOk)
        return writeOk
    }

    /**
     * 观测任务终态：计数 + 失败原因分类 + 执行耗时。
     *
     * - 已是终态的重复写入单独计数（例如 runner 崩溃后又被回收器处理），
     *   避免污染失败率，也顺便暴露「同一任务被写两次终态」这一调度缺陷信号。
     * - 耗时只在 started_at 可解析时观测，兼容回调型 runner 直接完成任务的情况。
     * - outcome 取值：completed / failed / requeued（已重排等待重试）/ dead（死信）。
     */
    private static func observeTerminal(data: TaskData, previousStatus: String, outcome: String,
        errorMessage: String, writeOk: Bool): Unit {
        let taskType = if (data.taskType.trimAscii().size > 0) { data.taskType } else { "unknown" }
        let writeResult = if (writeOk) { "ok" } else { "failed" }

        TaskMetrics.incCounter("task_terminal_db_write_total{result=${writeResult},status=${outcome}}")

        if (TaskStatus.fromDb(previousStatus).isTerminal()) {
            TaskMetrics.incCounter("task_terminal_total{result=double_write,status=${outcome},type=${taskType}}")
            return
        }
        TaskMetrics.incCounter("task_terminal_total{result=first_write,status=${outcome},type=${taskType}}")

        if (data.startedAt.trimAscii().size > 0) {
            match (TaskTimeUtils.ageMillisSince(data.startedAt)) {
                case Some(durationMs) =>
                    if (durationMs >= 0) {
                        TaskMetrics.observe("task_execution_duration_ms{type=${taskType}}", durationMs)
                    }
                case None =>
                    TaskMetrics.incCounter("task_timestamp_parse_failed_total{site=execution_duration}")
            }
        }

        if (outcome == "completed") {
            return
        }
        let reason = TaskFailureClassifier.classify(errorMessage)
        TaskMetrics.incCounter("task_failure_total{reason=${reason},type=${taskType}}")
        if (TaskFailureClassifier.isLikelyTransient(reason)) {
            TaskMetrics.incCounter("task_failure_transient_total{reason=${reason}}")
        }
        if (outcome == "requeued") {
            TaskMetrics.incCounter("task_retry_total{reason=${reason},type=${taskType}}")
        } else if (outcome == "dead") {
            TaskMetrics.incCounter("task_dead_letter_total{reason=${reason},type=${taskType}}")
        }
    }

    /**
     * TaskData转换为Task
     */
    private static func convertToTask(data: TaskData): Task {
        return Task(
            data.id,
            data.name,
            data.status,
            data.progress,
            data.message,
            taskType: data.taskType,
            pluginNamespace: data.pluginNamespace,
            parameters: data.parameters,
            result: data.result,
            createdAt: data.createdAt,
            startedAt: data.startedAt,
            completedAt: data.completedAt,
            priority: data.priority,
            groupId: data.groupId,
            timeoutAt: data.timeoutAt,
            triggerSource: data.triggerSource,
            waitForTaskId: data.waitForTaskId,
            phase: data.phase,
            waitingReason: data.waitingReason,
            activeKey: data.activeKey
        )
    }

    /**
     * Task转换为TaskData
     */
    private static func convertToTaskData(task: Task): TaskData {
        let data = TaskData()
        data.id = task.id
        data.name = task.name
        data.taskType = task.taskType
        data.status = task.status
        data.progress = task.progress
        data.message = task.message
        data.pluginNamespace = task.pluginNamespace
        data.parameters = task.parameters
        data.result = task.result
        data.createdAt = task.createdAt
        data.startedAt = task.startedAt
        data.completedAt = task.completedAt
        data.priority = task.priority
        data.groupId = task.groupId
        data.timeoutAt = task.timeoutAt
        data.triggerSource = task.triggerSource
        data.waitForTaskId = task.waitForTaskId
        data.phase = task.phase
        data.waitingReason = task.waitingReason
        data.activeKey = task.activeKey
        return data
    }

    /**
     * 创建等待状态的任务（条件驱动）
     * 任务创建后处于 waiting 状态，等待 waitForTaskId 指定的任务完成后自动转为 pending
     */
    public static func createWaitingTask(
        name: String,
        taskType: String,
        parameters: String,
        waitForTaskId: Int64,
        groupId: String,
        triggerSource: String,
        activeKey!: String = ""
    ): Task {
        let logger = getLogger("task_model")
        let currentTime = getCurrentTimeString()

        let data = TaskData()
        data.name = name
        data.taskType = taskType
        data.progress = 0
        data.message = "等待依赖任务完成"
        data.parameters = parameters
        data.priority = 50
        data.groupId = groupId
        data.triggerSource = triggerSource
        data.activeKey = activeKey

        let success = TaskDao.createWaitingTaskData(data, waitForTaskId)
        if (success) {
            logger.info("创建等待任务成功", ("id", data.id.toString()), ("wait_for", waitForTaskId.toString()))
            return Task(
                data.id,
                name,
                TaskStatus.Waiting.toDb(),
                0,
                "等待依赖任务完成",
                taskType: taskType,
                parameters: parameters,
                createdAt: currentTime,
                priority: 50,
                groupId: groupId,
                triggerSource: triggerSource,
                waitForTaskId: waitForTaskId,
                phase: "awaiting_dependency",
                waitingReason: "task_dependency",
                activeKey: activeKey
            )
        } else {
            logger.error("创建等待任务失败", ("name", name))
            return Task(0, name, TaskStatus.Failed.toDb(), 0, "创建任务失败", taskType: taskType)
        }
    }

    /**
     * 获取当前时间字符串
     */
    private static func getCurrentTimeString(): String {
        return DateTime.now().toString()
    }
}
