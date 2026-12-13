package lanlu.contexts.task.infrastructure.persistence

import csorm.*
import lanlu.contexts.task.*
import lanlu.shared.config.*
import lanlu.shared.utils.*
import std.collection.*
import std.time.*
import stdx.log.*

/**
 * 任务数据结构（DAO内部使用）
 */
public class TaskData {
    public var id: Int64 = 0
    public var name: String = ""
    public var taskType: String = ""
    public var status: String = ""
    public var progress: Int32 = 0
    public var message: String = ""
    public var pluginNamespace: String = ""
    public var parameters: String = ""
    public var result: String = ""
    public var createdAt: String = ""
    public var startedAt: String = ""
    public var completedAt: String = ""
    public var priority: Int32 = 50
    public var groupId: String = ""
    public var timeoutAt: String = ""
    public var triggerSource: String = ""
    public var waitForTaskId: Int64 = 0 // 条件驱动：等待指定任务完成后才能执行
    public var phase: String = ""
    public var waitingReason: String = ""
    public var activeKey: String = ""

    // 租约 / 重试 / 死信（V031）
    public var leaseToken: String = ""
    public var leaseOwner: String = ""
    public var leaseExpiresAt: String = ""
    public var heartbeatAt: String = ""
    public var attempts: Int64 = 0
    public var maxAttempts: Int64 = 3
    public var nextRunAt: String = ""
    public var lastError: String = ""
    public var lastErrorReason: String = ""
    public var deadAt: String = ""

    public mut prop taskStatus: TaskStatus {
        get() {
            TaskStatus.fromDb(status)
        }
        set(value) {
            status = value.toDb()
        }
    }

    public init() {}
}

/**
 * 任务数据访问对象 (DAO)
 * 负责处理所有与任务相关的数据库操作
 */
public class TaskDao {
    private static func defaultPhaseForStatus(status: String): String {
        return TaskStatus.defaultPhaseForDbValue(status)
    }

    private static let TASK_COLUMNS = """
        id, name, task_type, status, progress, message, plugin_namespace, parameters, result,
        priority, group_id, timeout_at, trigger_source,
        created_at, started_at, completed_at, phase, waiting_reason, active_key
    """

    // 领取/回收路径需要租约与重试列；顺序与 mapRowToTaskDataWithLease 的下标一一对应
    private static let TASK_COLUMNS_WITH_LEASE = """
        id, name, task_type, status, progress, message, plugin_namespace, parameters, result,
        priority, group_id, timeout_at, trigger_source,
        created_at, started_at, completed_at, phase, waiting_reason, active_key,
        lease_token, lease_owner, lease_expires_at, heartbeat_at,
        attempts, max_attempts, next_run_at, last_error, last_error_reason, dead_at
    """

    // 领取语句带 FROM claimed，RETURNING 必须限定表名，否则 id 等列在 tasks 与 claimed 之间有歧义
    private static let TASK_COLUMNS_WITH_LEASE_QUALIFIED = """
        tasks.id, tasks.name, tasks.task_type, tasks.status, tasks.progress, tasks.message,
        tasks.plugin_namespace, tasks.parameters, tasks.result,
        tasks.priority, tasks.group_id, tasks.timeout_at, tasks.trigger_source,
        tasks.created_at, tasks.started_at, tasks.completed_at, tasks.phase, tasks.waiting_reason, tasks.active_key,
        tasks.lease_token, tasks.lease_owner, tasks.lease_expires_at, tasks.heartbeat_at,
        tasks.attempts, tasks.max_attempts, tasks.next_run_at, tasks.last_error, tasks.last_error_reason, tasks.dead_at
    """

    private static func mapRowToTaskData(row: Row): TaskData {
        let data = TaskData()
        data.id = row.getOrNullInt64(0) ?? 0
        data.name = row.getOrNullText(1) ?? ""
        data.taskType = row.getOrNullText(2) ?? ""
        data.status = row.getOrNullText(3) ?? ""
        data.progress = row.getOrNullInt32(4) ?? 0
        data.message = row.getOrNullText(5) ?? ""
        data.pluginNamespace = row.getOrNullText(6) ?? ""
        data.parameters = row.getOrNullText(7) ?? ""
        data.result = row.getOrNullText(8) ?? ""
        data.priority = row.getOrNullInt32(9) ?? 50
        data.groupId = row.getOrNullText(10) ?? ""
        data.timeoutAt = row.getOrNullText(11) ?? ""
        data.triggerSource = row.getOrNullText(12) ?? ""
        data.createdAt = row.getOrNullText(13) ?? ""
        data.startedAt = row.getOrNullText(14) ?? ""
        data.completedAt = row.getOrNullText(15) ?? ""
        data.phase = row.getOrNullText(16) ?? ""
        data.waitingReason = row.getOrNullText(17) ?? ""
        data.activeKey = row.getOrNullText(18) ?? ""
        return data
    }

    private static func mapRowToTaskDataWithLease(row: Row): TaskData {
        let data = mapRowToTaskData(row)
        data.leaseToken = row.getOrNullText(19) ?? ""
        data.leaseOwner = row.getOrNullText(20) ?? ""
        data.leaseExpiresAt = row.getOrNullText(21) ?? ""
        data.heartbeatAt = row.getOrNullText(22) ?? ""
        data.attempts = row.getOrNullInt64(23) ?? 0
        data.maxAttempts = row.getOrNullInt64(24) ?? 3
        data.nextRunAt = row.getOrNullText(25) ?? ""
        data.lastError = row.getOrNullText(26) ?? ""
        data.lastErrorReason = row.getOrNullText(27) ?? ""
        data.deadAt = row.getOrNullText(28) ?? ""
        return data
    }

    // 注意：表创建已由迁移系统处理，createTable() 方法已移除

    public static func updateTaskStatus(id: Int64, status: TaskStatus, message: String, progress: Int32): Bool {
        return updateTaskStatus(id, status.toDb(), message, progress)
    }

    /**
     * 创建任务（含扩展字段）
     */
    public static func createTaskData(data: TaskData): Bool {
        let logger = getLogger("task_dao")
        if (data.phase.size == 0) {
            data.phase = defaultPhaseForStatus(data.status)
        }
        let params: Array<Value> = [
            vtext(data.name),
            vtext(data.taskType),
            vtext(data.status),
            vint(Int64(data.progress)),
            vtext(data.message),
            vtext(data.pluginNamespace),
            vjson(data.parameters),
            vtext(data.result),
            vint(Int64(data.priority)),
            if (data.groupId.size > 0) { vtext(data.groupId) } else { vnull() },
            if (data.timeoutAt.size > 0) { vtext(data.timeoutAt) } else { vnull() },
            if (data.triggerSource.size > 0) { vtext(data.triggerSource) } else { vnull() },
            if (data.startedAt.size > 0) { vtext(data.startedAt) } else { vnull() },
            if (data.completedAt.size > 0) { vtext(data.completedAt) } else { vnull() },
            if (data.phase.size > 0) { vtext(data.phase) } else { vnull() },
            if (data.waitingReason.size > 0) { vtext(data.waitingReason) } else { vnull() },
            if (data.activeKey.size > 0) { vtext(data.activeKey) } else { vnull() }
        ]
        let sql = """
            INSERT INTO tasks (name, task_type, status, progress, message, plugin_namespace, parameters, result, priority, group_id, timeout_at, trigger_source, started_at, completed_at, phase, waiting_reason, active_key)
            VALUES ($1, $2, $3, $4, $5, $6, $7::jsonb, $8, $9, $10, $11, $12, $13, $14, $15, $16, $17) RETURNING id
        """
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let idOpt = db.rawOne<Int64>(sql, params, { r => r.getInt64(0) })
                    match (idOpt) {
                        case Some(id) =>
                            data.id = id
                            logger.info("创建任务", ("id", data.id.toString()))
                            return true
                        case None =>
                            logger.error("获取自增ID失败")
                            return false
                    }
                } catch (e: Exception) {
                    logger.error("创建任务失败", ("id", data.id), ("error", e.message))
                    return false
                }
            case None =>
                logger.error("无法创建数据库连接")
                return false
        }
    }

    /**
     * 创建任务（完整版，单次数据库操作）
     * 用于减少数据库连接次数，一次性设置所有字段
     */
    public static func createTaskDataFull(
        name: String,
        taskType: String,
        status: String,
        progress: Int32,
        message: String,
        parameters: String,
        priority: Int32,
        triggerSource: String
    ): Option<Int64> {
        let logger = getLogger("task_dao")
        let phase = defaultPhaseForStatus(status)
        let params: Array<Value> = [
            vtext(name),
            vtext(taskType),
            vtext(status),
            vint(Int64(progress)),
            vtext(message),
            vjson(parameters),
            vint(Int64(priority)),
            vtext(triggerSource),
            vtext(phase)
        ]
        let sql = """
            INSERT INTO tasks (name, task_type, status, progress, message, plugin_namespace, parameters, result, priority, group_id, timeout_at, trigger_source, started_at, completed_at, phase, waiting_reason, active_key)
            VALUES ($1, $2, $3, $4, $5, '', $6::jsonb, '', $7, NULL, NULL, $8, NULL, NULL, $9, NULL, NULL) RETURNING id
        """
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let idOpt = db.rawOne<Int64>(sql, params, { r => r.getInt64(0) })
                    match (idOpt) {
                        case Some(id) =>
                            logger.debug("创建完整任务", ("id", id.toString()))
                            return Some(id)
                        case None =>
                            return None
                    }
                } catch (e: Exception) {
                    logger.error("创建完整任务失败", ("error", e.message))
                    return None
                }
            case None =>
                logger.error("无法创建数据库连接")
                return None
        }
    }

    /**
     * 根据ID获取任务
     */
    public static func getTaskDataById(id: Int64): TaskData {
        let logger = getLogger("task_dao")
        // 带上租约/重试列：终态写入需要 attempts/max_attempts 才能决定「重试还是死信」
        let sql = """
            SELECT ${TASK_COLUMNS_WITH_LEASE}
            FROM tasks WHERE id = $1
        """
        let params: Array<Value> = [vint(id)]
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let rows = db.raw<TaskData>(sql, params, { row => mapRowToTaskDataWithLease(row) })
                    if (rows.size > 0) {
                        return rows[0]
                    }
                    return TaskData()
                } catch (e: Exception) {
                    logger.error("查询任务失败", ("id", id), ("error", e.message))
                    return TaskData()
                }
            case None =>
                logger.error("无法创建数据库连接")
                return TaskData()
        }
    }

    /**
     * 更新任务状态
     */
    public static func updateTaskStatus(id: Int64, status: String, message: String, progress: Int32): Bool {
        let logger = getLogger("task_dao")
        let phase = defaultPhaseForStatus(status)
        let params: Array<Value> = [
            vtext(status),
            vtext(message),
            vint(Int64(progress)),
            vtext(phase),
            vtext(status),
            vint(id)
        ]
        let sql = """
            UPDATE tasks SET status = $1, message = $2, progress = $3, phase = $4,
                waiting_reason = CASE WHEN $5 = 'waiting' THEN waiting_reason ELSE NULL END
            WHERE id = $6
        """
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let affected = db.execRaw(sql, params)
                    if (affected > 0) {
                        TaskEventHub.getInstance().publishTaskChanged(id)
                    }
                    logger.debug("更新任务状态", ("id", id), ("status", status))
                    return affected > 0
                } catch (e: Exception) {
                    logger.error("更新任务状态失败", ("id", id), ("error", e.message))
                    return false
                }
            case None =>
                logger.error("无法创建数据库连接")
                return false
        }
    }

    /**
     * 更新任务进度与消息，但保留当前主状态。
     */
    public static func updateTaskProgressPreserveStatus(id: Int64, progress: Int32, message: String): Bool {
        let logger = getLogger("task_dao")
        let params: Array<Value> = [
            vtext(message),
            vint(Int64(progress)),
            vint(id)
        ]
        let sql = """
            UPDATE tasks
            SET message = $1, progress = $2
            WHERE id = $3
        """
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let affected = db.execRaw(sql, params)
                    if (affected > 0) {
                        let eventHub = TaskEventHub.getInstance()
                        eventHub.publishTaskChanged(id)
                        eventHub.publishTaskProgress(id)
                    }
                    logger.debug("更新任务进度(保留状态)",
                        [("id", id.toString()), ("progress", progress.toString())])
                    return affected > 0
                } catch (e: Exception) {
                    logger.error("更新任务进度失败", ("id", id), ("error", e.message))
                    return false
                }
            case None =>
                logger.error("无法创建数据库连接")
                return false
        }
    }

    /**
     * 更新 waiting 相关元数据。
     */
    public static func updateTaskWaitingState(id: Int64, message: String, progress: Int32, phase: String,
        waitingReason: String): Bool {
        let logger = getLogger("task_dao")
        let params: Array<Value> = [
            vtext(message),
            vint(Int64(progress)),
            vtext(phase),
            vtext(waitingReason),
            vint(id)
        ]
        let sql = """
            UPDATE tasks
            SET status = 'waiting',
                message = $1,
                progress = $2,
                phase = $3,
                waiting_reason = $4
            WHERE id = $5
        """
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let affected = db.execRaw(sql, params)
                    if (affected > 0) {
                        let eventHub = TaskEventHub.getInstance()
                        eventHub.publishTaskChanged(id)
                        eventHub.publishTaskWaiting(id)
                    }
                    return affected > 0
                } catch (e: Exception) {
                    logger.error("更新等待任务状态失败", ("id", id), ("error", e.message))
                    return false
                }
            case None =>
                logger.error("无法创建数据库连接")
                return false
        }
    }

    /**
     * 延长任务超时时间：timeout_at = now + timeoutSeconds
     */
    public static func extendTaskTimeout(id: Int64, timeoutSeconds: Int32): Bool {
        let logger = getLogger("task_dao")
        if (timeoutSeconds <= 0) {
            return false
        }
        let params: Array<Value> = [
            vint(Int64(timeoutSeconds)),
            vint(id)
        ]
        let sql = """
            UPDATE tasks
            SET timeout_at = CURRENT_TIMESTAMP + ($1 * INTERVAL '1 second')
            WHERE id = $2 AND status = 'running'
        """
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let affected = db.execRaw(sql, params)
                    return affected > 0
                } catch (e: Exception) {
                    logger.error("延长任务超时失败", ("id", id.toString()), ("error", e.message))
                    return false
                }
            case None =>
                logger.error("无法创建数据库连接")
                return false
        }
    }

    /**
     * 原子性地延长任务超时时间并更新进度
     *
     * 优化说明：
     * - 将 extendTaskTimeout + updateTaskProgressPreserveStatus 合并为单次SQL
     * - 减少数据库往返次数，从2次DB写降至1次
     * - 适用于高频调用的分片上传场景
     * - 仅更新 running 状态的任务，避免误更新已完成任务
     *
     * @param id 任务ID
     * @param timeoutSeconds 超时秒数
     * @param progress 进度百分比（0-100）
     * @param message 进度消息
     * @return 是否更新成功
     */
    public static func extendTimeoutAndUpdateProgress(
        id: Int64,
        timeoutSeconds: Int32,
        progress: Int32,
        message: String
    ): Bool {
        let logger = getLogger("task_dao")
        if (timeoutSeconds <= 0) {
            return false
        }
        let params: Array<Value> = [
            vint(Int64(timeoutSeconds)),
            vtext(message),
            vint(Int64(progress)),
            vint(id)
        ]
        let sql = """
            UPDATE tasks
            SET timeout_at = CURRENT_TIMESTAMP + ($1 * INTERVAL '1 second'),
                message = $2,
                progress = $3
            WHERE id = $4 AND status = 'running'
        """
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let affected = db.execRaw(sql, params)
                    if (affected > 0) {
                        TaskEventHub.getInstance().publishTaskChanged(id)
                    }
                    return affected > 0
                } catch (e: Exception) {
                    logger.error("延长超时并更新进度失败", ("id", id.toString()), ("error", e.message))
                    return false
                }
            case None =>
                logger.error("无法创建数据库连接")
                return false
        }
    }

    /**
     * 只更新阶段与进度，不改主状态（仍要求任务处于 running）。
     *
     * 供 HTTP 线程在分片上传收尾时使用：HTTP 线程不持有 worker 租约，
     * 不能走 fenced 终态写入；终态由持租约的占位 runner 自己落。
     */
    public static func updateTaskPhaseAndProgress(id: Int64, phase: String, progress: Int32, message: String): Bool {
        let logger = getLogger("task_dao")
        if (phase.trimAscii().size == 0) {
            return false
        }
        let params: Array<Value> = [
            vtext(phase),
            vint(Int64(progress)),
            vtext(message),
            vint(id)
        ]
        let sql = """
            UPDATE tasks
            SET phase = $1, progress = $2, message = $3
            WHERE id = $4 AND status = 'running'
        """
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let affected = db.execRaw(sql, params)
                    if (affected > 0) {
                        let eventHub = TaskEventHub.getInstance()
                        eventHub.publishTaskChanged(id)
                        eventHub.publishTaskProgress(id)
                    }
                    return affected > 0
                } catch (e: Exception) {
                    logger.error("更新任务阶段失败", ("id", id.toString()), ("error", e.message))
                    return false
                }
            case None =>
                logger.error("无法创建数据库连接")
                return false
        }
    }

    /**
     * 定期清理超时的上传占位任务（running 且 timeout_at 已过期）
     */
    public static func failTimedOutUploadTasks(): Int64 {
        let logger = getLogger("task_dao")
        let sql = """
            UPDATE tasks
            SET status = 'failed',
                message = '上传任务超时：10分钟内未完成',
                completed_at = CURRENT_TIMESTAMP,
                phase = 'failed'
            WHERE task_type IN ('upload', 'asset_upload', 'asset_upload_process', 'archive_asset_consume', 'tag_asset_consume', 'avatar_asset_consume', 'metadata_asset_consume', 'plugin_asset_consume')
              AND status = 'running'
              AND timeout_at IS NOT NULL
              AND timeout_at <= CURRENT_TIMESTAMP
            RETURNING id
        """
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let rows = db.raw<Int64>(sql, [], { r => r.getOrNullInt64(0) ?? 0 })
                    let rowCount = Int64(rows.size)
                    for (taskId in rows) {
                        if (taskId > 0) {
                            TaskEventHub.getInstance().publishTaskChanged(taskId)
                        }
                    }
                    if (rowCount > 0) {
                        logger.warn("超时上传任务已标记失败", ("count", rowCount.toString()))
                    }
                    return rowCount
                } catch (e: Exception) {
                    logger.error("清理超时上传任务失败", ("error", e.message))
                    return 0
                }
            case None =>
                logger.error("无法创建数据库连接")
                return 0
        }
    }

    /**
     * 更新任务完整信息
     */
    public static func updateTaskData(data: TaskData): Bool {
        let logger = getLogger("task_dao")
        if (data.phase.size == 0) {
            data.phase = defaultPhaseForStatus(data.status)
        }
        let params: Array<Value> = [
            vtext(data.name),
            vtext(data.taskType),
            vtext(data.status),
            vint(Int64(data.progress)),
            vtext(data.message),
            vtext(data.pluginNamespace),
            vjson(data.parameters),
            vtext(data.result),
            vint(Int64(data.priority)),
            if (data.groupId.size > 0) { vtext(data.groupId) } else { vnull() },
            if (data.timeoutAt.size > 0) { vtext(data.timeoutAt) } else { vnull() },
            if (data.triggerSource.size > 0) { vtext(data.triggerSource) } else { vnull() },
            if (data.startedAt.size > 0) { vtext(data.startedAt) } else { vnull() },
            if (data.completedAt.size > 0) { vtext(data.completedAt) } else { vnull() },
            if (data.phase.size > 0) { vtext(data.phase) } else { vnull() },
            if (data.waitingReason.size > 0) { vtext(data.waitingReason) } else { vnull() },
            if (data.activeKey.size > 0) { vtext(data.activeKey) } else { vnull() },
            vint(data.id)
        ]
        let sql = """
            UPDATE tasks SET
                name = $1, task_type = $2, status = $3, progress = $4, message = $5,
                plugin_namespace = $6, parameters = $7::jsonb, result = $8, priority = $9, group_id = $10,
                timeout_at = $11, trigger_source = $12, started_at = $13, completed_at = $14,
                phase = $15, waiting_reason = $16, active_key = $17
            WHERE id = $18
        """
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let affected = db.execRaw(sql, params)
                    if (affected > 0) {
                        TaskEventHub.getInstance().publishTaskChanged(data.id)
                    }
                    logger.debug("更新任务", ("id", data.id))
                    return affected > 0
                } catch (e: Exception) {
                    logger.error("更新任务失败", ("id", data.id), ("error", e.message))
                    return false
                }
            case None =>
                logger.error("无法创建数据库连接")
                return false
        }
    }

    /**
     * 删除任务
     */
    public static func deleteTask(id: Int64): Bool {
        let logger = getLogger("task_dao")
        let sql = "DELETE FROM tasks WHERE id = $1"
        let params: Array<Value> = [vint(id)]
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    db.execRaw(sql, params)
                    logger.info("删除任务", ("id", id))
                    return true
                } catch (e: Exception) {
                    logger.error("删除任务失败", ("id", id), ("error", e.message))
                    return false
                }
            case None =>
                logger.error("无法创建数据库连接")
                return false
        }
    }

    /**
     * 检查任务是否存在
     */
    public static func taskExists(id: Int64): Bool {
        let logger = getLogger("task_dao")
        let sql = "SELECT COUNT(*) FROM tasks WHERE id = $1"
        let params: Array<Value> = [vint(id)]
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let count = db.rawOne<Int64>(sql, params, { r => r.getOrNullInt64(0) ?? 0 }) ?? 0
                    return count > 0
                } catch (e: Exception) {
                    logger.error("检查任务存在性失败", ("id", id), ("error", e.message))
                    return false
                }
            case None =>
                logger.error("无法创建数据库连接")
                return false
        }
    }

    /**
     * 获取任务总数
     */
    public static func getTaskCount(): Int32 {
        let logger = getLogger("task_dao")
        let sql = "SELECT COUNT(*) FROM tasks"
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let count = db.rawOne<Int64>(sql, [], { r => r.getOrNullInt64(0) ?? 0 }) ?? 0
                    return Int32(count)
                } catch (e: Exception) {
                    logger.error("获取任务总数失败", ("error", e.message))
                    return 0
                }
            case None =>
                logger.error("无法创建数据库连接")
                return 0
        }
    }

    /**
     * 获取指定状态的任务总数
     */
    public static func getTaskCountByStatus(status: String): Int32 {
        let logger = getLogger("task_dao")
        let sql = "SELECT COUNT(*) FROM tasks WHERE status = $1"
        let params: Array<Value> = [vtext(status)]
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let count = db.rawOne<Int64>(sql, params, { r => r.getOrNullInt64(0) ?? 0 }) ?? 0
                    return Int32(count)
                } catch (e: Exception) {
                    logger.error("获取指定状态任务总数失败", ("status", status), ("error", e.message))
                    return 0
                }
            case None =>
                logger.error("无法创建数据库连接")
                return 0
        }
    }

    /**
     * 分页获取任务列表
     * @param offset 偏移量
     * @param limit 每页数量
     * @return 任务数据数组
     */
    public static func getTasksWithPagination(offset: Int32, limit: Int32): Array<TaskData> {
        let logger = getLogger("task_dao")
        let sql = """
            SELECT ${TASK_COLUMNS}
            FROM tasks
            ORDER BY id DESC
            LIMIT $1 OFFSET $2
        """
        let params: Array<Value> = [vint(Int64(limit)), vint(Int64(offset))]
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    return db.raw<TaskData>(sql, params, { row => mapRowToTaskData(row) })
                } catch (e: Exception) {
                    logger.error("分页查询任务失败", ("error", e.message))
                    return Array<TaskData>()
                }
            case None =>
                logger.error("无法创建数据库连接")
                return Array<TaskData>()
        }
    }

    /**
     * 分页获取指定状态的任务列表
     * @param offset 偏移量
     * @param limit 每页数量
     * @param status 任务状态
     */
    public static func getTasksWithPaginationByStatus(offset: Int32, limit: Int32, status: String): Array<TaskData> {
        let logger = getLogger("task_dao")
        let sql = """
            SELECT ${TASK_COLUMNS}
            FROM tasks
            WHERE status = $1
            ORDER BY id DESC
            LIMIT $2 OFFSET $3
        """
        let params: Array<Value> = [vtext(status), vint(Int64(limit)), vint(Int64(offset))]
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    return db.raw<TaskData>(sql, params, { row => mapRowToTaskData(row) })
                } catch (e: Exception) {
                    logger.error("分页查询指定状态任务失败", ("status", status), ("error", e.message))
                    return Array<TaskData>()
                }
            case None =>
                logger.error("无法创建数据库连接")
                return Array<TaskData>()
        }
    }

    /**
     * 更新任务参数
     */
    public static func updateTaskParameters(id: Int64, parameters: String): Bool {
        let logger = getLogger("task_dao")
        let sql = "UPDATE tasks SET parameters = $1::jsonb WHERE id = $2"
        let params: Array<Value> = [vjson(parameters), vint(id)]
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let affected = db.execRaw(sql, params)
                    logger.debug("更新任务参数", ("id", id.toString()), ("parameters", parameters))
                    if (affected > 0) {
                        TaskEventHub.getInstance().publishTaskChanged(id)
                    }
                    return affected > 0
                } catch (e: Exception) {
                    logger.error("更新任务参数失败", ("id", id.toString()), ("error", e.message))
                    return false
                }
            case None =>
                logger.error("无法创建数据库连接")
                return false
        }
    }

    /**
     * 更新任务类型
     */
    public static func updateTaskType(id: Int64, taskType: String): Bool {
        let logger = getLogger("task_dao")
        let sql = "UPDATE tasks SET task_type = $1 WHERE id = $2"
        let params: Array<Value> = [vtext(taskType), vint(id)]
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let affected = db.execRaw(sql, params)
                    if (affected > 0) {
                        TaskEventHub.getInstance().publishTaskChanged(id)
                    }
                    return affected > 0
                } catch (e: Exception) {
                    logger.error("更新任务类型失败", ("id", id.toString()), ("error", e.message))
                    return false
                }
            case None =>
                logger.error("无法创建数据库连接")
                return false
        }
    }

    /**
     * 更新任务的插件命名空间
     */
    public static func updateTaskPluginNamespace(id: Int64, pluginNamespace: String): Bool {
        let logger = getLogger("task_dao")
        let sql = "UPDATE tasks SET plugin_namespace = $1 WHERE id = $2"
        let params: Array<Value> = [vtext(pluginNamespace), vint(id)]
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let affected = db.execRaw(sql, params)
                    if (affected > 0) {
                        TaskEventHub.getInstance().publishTaskChanged(id)
                    }
                    return affected > 0
                } catch (e: Exception) {
                    logger.error("更新任务插件命名空间失败", ("id", id.toString()), ("error", e.message))
                    return false
                }
            case None =>
                logger.error("无法创建数据库连接")
                return false
        }
    }

    /**
     * 检查最近时间内是否存在指定类型和触发源的任务（防重复）
     */
    public static func hasRecentTask(taskType: String, triggerSource: String, withinSeconds: Int32): Bool {
        let logger = getLogger("task_dao")
        let params: Array<Value> = [
            vtext(taskType),
            vtext(triggerSource),
            vint(Int64(withinSeconds))
        ]
        let sql = """
            SELECT COUNT(*) FROM tasks
            WHERE task_type = $1
            AND trigger_source = $2
            AND created_at >= NOW() - ($3 * INTERVAL '1 second')
        """
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let count = db.rawOne<Int64>(sql, params, { r => r.getOrNullInt64(0) ?? 0 }) ?? 0
                    return count > 0
                } catch (e: Exception) {
                    logger.error("检查最近任务失败", ("error", e.message))
                    return false
                }
            case None =>
                logger.error("无法创建数据库连接")
                return false
        }
    }

    /**
     * 按 trigger_source 查询任务
     */
    public static func getTasksByTriggerSource(triggerSource: String, limit: Int32): Array<TaskData> {
        let logger = getLogger("task_dao")
        let sql = """
            SELECT ${TASK_COLUMNS}
            FROM tasks
            WHERE trigger_source = $1
            ORDER BY created_at DESC
            LIMIT $2
        """
        let params: Array<Value> = [vtext(triggerSource), vint(Int64(limit))]
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    return db.raw<TaskData>(sql, params, { row => mapRowToTaskData(row) })
                } catch (e: Exception) {
                    logger.error("按触发源查询任务失败", ("error", e.message))
                    return Array<TaskData>()
                }
            case None =>
                logger.error("无法创建数据库连接")
                return Array<TaskData>()
        }
    }

    /**
     * 按 group_id 查询任务
     */
    public static func getTasksByGroupId(groupId: String): Array<TaskData> {
        let logger = getLogger("task_dao")
        let sql = """
            SELECT ${TASK_COLUMNS}
            FROM tasks
            WHERE group_id = $1
            ORDER BY created_at ASC
        """
        let params: Array<Value> = [vtext(groupId)]
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    return db.raw<TaskData>(sql, params, { row => mapRowToTaskData(row) })
                } catch (e: Exception) {
                    logger.error("按分组ID查询任务失败", ("error", e.message))
                    return Array<TaskData>()
                }
            case None =>
                logger.error("无法创建数据库连接")
                return Array<TaskData>()
        }
    }

    /**
     * 查询指定 group_id 是否仍有未进入终态的任务。
     */
    public static func existsNonTerminalTasksByGroupId(groupId: String): Bool {
        if (groupId.trimAscii().size == 0) {
            return false
        }
        let sql = """
            SELECT 1
            FROM tasks
            WHERE group_id = $1
              AND status NOT IN ('completed', 'failed', 'stopped')
            LIMIT 1
        """
        let params: Array<Value> = [vtext(groupId)]
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let rows = db.raw<Int64>(sql, params, { r => r.getOrNullInt64(0) ?? 0 })
                    return rows.size > 0
                } catch (e: Exception) {
                    return false
                }
            case None => return false
        }
    }

    /**
     * 查询指定类型与 group_id 是否已存在活动任务。
     */
    public static func existsActiveTaskByTypeAndGroupId(taskType: String, groupId: String): Bool {
        if (taskType.trimAscii().size == 0 || groupId.trimAscii().size == 0) {
            return false
        }
        let sql = """
            SELECT 1
            FROM tasks
            WHERE task_type = $1
              AND group_id = $2
              AND status IN ('pending', 'running', 'waiting')
            LIMIT 1
        """
        let params: Array<Value> = [vtext(taskType), vtext(groupId)]
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let rows = db.raw<Int64>(sql, params, { r => r.getOrNullInt64(0) ?? 0 })
                    return rows.size > 0
                } catch (e: Exception) {
                    return false
                }
            case None => return false
        }
    }

    /**
     * 查询指定 active_key 是否已存在活动任务。
     */
    public static func existsActiveTaskByActiveKey(activeKey: String): Bool {
        let normalized = activeKey.trimAscii()
        if (normalized.size == 0) {
            return false
        }
        let sql = """
            SELECT 1
            FROM tasks
            WHERE active_key = $1
              AND status IN ('pending', 'running', 'waiting')
            LIMIT 1
        """
        let params: Array<Value> = [vtext(normalized)]
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let rows = db.raw<Int64>(sql, params, { r => r.getOrNullInt64(0) ?? 0 })
                    return rows.size > 0
                } catch (e: Exception) {
                    return false
                }
            case None => return false
        }
    }

    /**
     * 批量更新任务状态（用于批量取消）
     */
    public static func updateTaskStatusByGroupId(groupId: String, status: String, message: String): Int64 {
        let logger = getLogger("task_dao")
        let params: Array<Value> = [vtext(status), vtext(message), vtext(groupId)]
        let sql = """
            UPDATE tasks
            SET status = $1, message = $2, completed_at = CURRENT_TIMESTAMP
            WHERE group_id = $3 AND status IN ('pending', 'running')
        """
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let rowCount = db.execRaw(sql, params)
                    logger.debug("批量更新任务状态", ("group_id", groupId), ("count", rowCount.toString()))
                    return rowCount
                } catch (e: Exception) {
                    logger.error("批量更新任务状态失败", ("error", e.message))
                    return 0
                }
            case None =>
                logger.error("无法创建数据库连接")
                return 0
        }
    }

    /**
     * 领取一个待执行任务（原子地将pending置为running）
     */
    public static func claimNextPendingTask(): Option<TaskData> {
        let logger = getLogger("task_dao")
        // 原子领取：UPDATE 子查询 + FOR UPDATE SKIP LOCKED，多 worker 并发不争同一行。
        // 说明：csorm 的 forUpdate(LockBehavior.SkipLocked) 只作用于 SelectQuery 顶层渲染
        // （LIMIT/OFFSET 之后），无法表达"UPDATE ... WHERE id = (SELECT ... FOR UPDATE SKIP LOCKED)"
        // 的数据修改型子查询锁，故此处保留原生 SQL（与 DSL 渲染产物逐字一致）。
        let sql = """
            UPDATE tasks
            SET status = 'running',
                message = '任务已启动',
                progress = 0,
                started_at = CURRENT_TIMESTAMP
            WHERE id = (
                SELECT id FROM tasks
                WHERE status = 'pending'
                ORDER BY priority ASC, created_at ASC, id ASC
                LIMIT 1
                FOR UPDATE SKIP LOCKED
            )
            AND status = 'pending'
            RETURNING id, name, task_type, status, progress, message, plugin_namespace, parameters, result,
                      priority, group_id, timeout_at, trigger_source,
                      created_at, started_at, completed_at
        """
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let rows = db.raw<TaskData>(sql, [], { row =>
                        let data = TaskData()
                        data.id = row.getOrNullInt64(0) ?? 0
                        data.name = row.getOrNullText(1) ?? ""
                        data.taskType = row.getOrNullText(2) ?? ""
                        data.status = row.getOrNullText(3) ?? ""
                        data.progress = row.getOrNullInt32(4) ?? 0
                        data.message = row.getOrNullText(5) ?? ""
                        data.pluginNamespace = row.getOrNullText(6) ?? ""
                        data.parameters = row.getOrNullText(7) ?? ""
                        data.result = row.getOrNullText(8) ?? ""
                        data.priority = row.getOrNullInt32(9) ?? 50
                        data.groupId = row.getOrNullText(10) ?? ""
                        data.timeoutAt = row.getOrNullText(11) ?? ""
                        data.triggerSource = row.getOrNullText(12) ?? ""
                        data.createdAt = row.getOrNullText(13) ?? ""
                        data.startedAt = row.getOrNullText(14) ?? ""
                        data.completedAt = row.getOrNullText(15) ?? ""
                        data
                    })
                    if (rows.size > 0) {
                        return Option<TaskData>.Some(rows[0])
                    }
                    return Option<TaskData>.None
                } catch (e: Exception) {
                    logger.error("领取待执行任务失败", ("error", e.message))
                    return Option<TaskData>.None
                }
            case None =>
                logger.error("无法创建数据库连接")
                return Option<TaskData>.None
        }
    }

    /**
     * 批量领取待执行任务（原子地将多个pending置为running）
     * @param limit 最多领取的任务数量
     * @return 领取到的任务列表
     */
    public static func claimPendingTasks(limit: Int32): ArrayList<TaskData> {
        // 兼容旧调用方：统一走租约领取，避免出现「无租约的 running 任务」
        return claimPendingTasksWithLease(limit, "", TaskLeaseRegistry.ownerId(), 120)
    }

    /**
     * 可领取任务按类型统计（status=pending、已过退避时间、未耗尽重试次数）。
     * 用于按类型限流与公平派发，避免单一类型把全局并发占满。
     * 返回元组：(task_type, claimable_count)
     */
    public static func getClaimableTypeCounts(): Array<(String, Int64)> {
        let logger = getLogger("task_dao")
        let sql = """
            SELECT task_type, COUNT(*) AS claimable
            FROM tasks
            WHERE status = 'pending'
              AND (next_run_at IS NULL OR next_run_at <= CURRENT_TIMESTAMP)
              AND attempts < max_attempts
            GROUP BY task_type
            ORDER BY COUNT(*) DESC, task_type ASC
        """
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    return db.raw<(String, Int64)>(sql, [], { row =>
                        (row.getOrNullText(0) ?? "", row.getOrNullInt64(1) ?? 0)
                    })
                } catch (e: Exception) {
                    logger.error("统计可领取任务类型失败", ("error", e.message))
                    return Array<(String, Int64)>()
                }
            case None =>
                logger.error("无法创建数据库连接")
                return Array<(String, Int64)>()
        }
    }

    /**
     * 带租约的批量领取（原子地把 pending 置为 running 并写入租约）。
     *
     * 相比旧实现的关键变化：
     * - 写入 lease_token/lease_owner/lease_expires_at/heartbeat_at，领取即持租约；
     * - attempts 自增，配合 max_attempts 实现「重新排队而非无限重跑」；
     * - 只领已过 next_run_at 的任务，退避中的任务不会被提前拉起；
     * - 排序加入优先级老化（等待越久有效优先级越高），避免低优先级任务饿死；
     * - 可选按 task_type 过滤，配合按类型并发上限实现队列隔离。
     *
     * 必须用 CTE 物化候选集，不能写成 `WHERE id IN (SELECT ... LIMIT n FOR UPDATE SKIP LOCKED)`：
     * 实测（PostgreSQL 16）后者在 UPDATE 的 IN 子查询里不遵守 LIMIT，一次领取会越界到几十上百行
     * （实测 LIMIT 8 却更新了 44 行），并发上限形同虚设。CTE 版本实测严格返回 8 行且不重复。
     *
     * @param limit 最多领取数量
     * @param taskType 只领该类型；空串表示不限类型
     * @param owner 进程实例标识（lease_owner）
     * @param leaseSeconds 租约时长（秒），必须明显大于心跳间隔
     */
    public static func claimPendingTasksWithLease(limit: Int32, taskType: String, owner: String,
        leaseSeconds: Int64): ArrayList<TaskData> {
        let logger = getLogger("task_dao")
        var result = ArrayList<TaskData>()
        if (limit <= 0) {
            return result
        }
        let claimStartedAt = MonoTime.now()
        // 批次前缀 + 行 id 拼出「每行唯一」的令牌：同一批领取的任务彼此不可互相冒用，
        // 回收后重新领取必然换新令牌，旧 worker 的终态写入因此被拒绝。
        let tokenPrefix = "${owner}-${DateTime.now().toUnixTimeStamp().toMicroseconds()}"
        let sql = """
            WITH claimed AS (
                SELECT id FROM tasks
                WHERE status = 'pending'
                  AND (next_run_at IS NULL OR next_run_at <= CURRENT_TIMESTAMP)
                  AND attempts < max_attempts
                  AND ($5 = '' OR task_type = $5)
                ORDER BY (priority - LEAST(FLOOR(EXTRACT(EPOCH FROM (CURRENT_TIMESTAMP - created_at)) / 60)::int, 40)) ASC,
                         created_at ASC,
                         id ASC
                LIMIT $1
                FOR UPDATE SKIP LOCKED
            )
            UPDATE tasks
            SET status = 'running',
                message = '任务已启动',
                progress = 0,
                started_at = CURRENT_TIMESTAMP,
                phase = 'executing',
                waiting_reason = NULL,
                lease_token = $2 || ':' || tasks.id::text,
                lease_owner = $3,
                lease_expires_at = CURRENT_TIMESTAMP + ($4 * INTERVAL '1 second'),
                heartbeat_at = CURRENT_TIMESTAMP,
                attempts = attempts + 1
            FROM claimed
            WHERE tasks.id = claimed.id
              AND tasks.status = 'pending'
            RETURNING ${TASK_COLUMNS_WITH_LEASE_QUALIFIED}
        """
        let params: Array<Value> = [
            vint(Int64(limit)),
            vtext(tokenPrefix),
            vtext(owner),
            vint(leaseSeconds),
            vtext(taskType)
        ]
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let rows = db.raw<TaskData>(sql, params, { row => mapRowToTaskDataWithLease(row) })
                    for (data in rows) {
                        result.add(data)
                    }
                    for (task in result) {
                        if (task.id > 0) {
                            TaskEventHub.getInstance().publishTaskChanged(task.id)
                        }
                    }
                    TaskMetrics.observeSince("taskpool_claim_duration_ms", claimStartedAt)
                    TaskMetrics.incCounter("taskpool_claim_total{result=ok}")
                    TaskMetrics.incCounter("taskpool_claim_tasks_total", delta: result.size)
                    if (result.size == 0) {
                        TaskMetrics.incCounter("taskpool_claim_empty_total")
                    }
                } catch (e: Exception) {
                    logger.error("批量领取待执行任务失败", ("error", e.message), ("task_type", taskType))
                    TaskMetrics.observeSince("taskpool_claim_duration_ms", claimStartedAt)
                    TaskMetrics.incCounter("taskpool_claim_total{result=error}")
                    TaskMetrics.incCounter("taskpool_claim_tasks_total", delta: result.size)
                    return result
                }
            case None =>
                logger.error("无法创建数据库连接")
                TaskMetrics.incCounter("taskpool_claim_total{result=error}")
                return result
        }
        return result
    }

    /**
     * 续租：只有仍持有该租约令牌的实例能续上。
     * 影响 0 行说明租约已被回收，调用方应停止该 worker（避免与新 worker 并行）。
     */
    public static func heartbeatLease(taskId: Int64, token: String, leaseSeconds: Int64): Bool {
        let logger = getLogger("task_dao")
        if (taskId <= 0 || token.size == 0) {
            return false
        }
        let sql = """
            UPDATE tasks
            SET heartbeat_at = CURRENT_TIMESTAMP,
                lease_expires_at = CURRENT_TIMESTAMP + ($3 * INTERVAL '1 second')
            WHERE id = $1 AND lease_token = $2 AND status = 'running'
        """
        let params: Array<Value> = [vint(taskId), vtext(token), vint(leaseSeconds)]
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let affected = db.execRaw(sql, params)
                    if (affected <= 0) {
                        TaskMetrics.incCounter("taskpool_heartbeat_total{result=lease_lost}")
                    } else {
                        TaskMetrics.incCounter("taskpool_heartbeat_total{result=ok}")
                    }
                    return affected > 0
                } catch (e: Exception) {
                    logger.error("续租失败", ("id", taskId.toString()), ("error", e.message))
                    TaskMetrics.incCounter("taskpool_heartbeat_total{result=error}")
                    return false
                }
            case None =>
                logger.error("无法创建数据库连接")
                TaskMetrics.incCounter("taskpool_heartbeat_total{result=error}")
                return false
        }
    }

    /**
     * 找出租约已过期的 running 任务（回收器输入）。
     *
     * 兼容存量数据：没有租约列值的旧 running 任务按 started_at 超过 5 分钟兜底判断，
     * 否则这些任务会永久卡在 running。
     */
    public static func getExpiredLeaseTasks(limit: Int32): Array<TaskData> {
        let logger = getLogger("task_dao")
        let sql = """
            SELECT ${TASK_COLUMNS_WITH_LEASE}
            FROM tasks
            WHERE status = 'running'
              AND (
                    (lease_expires_at IS NOT NULL AND lease_expires_at < CURRENT_TIMESTAMP)
                    OR (lease_expires_at IS NULL AND COALESCE(started_at, created_at) < CURRENT_TIMESTAMP - INTERVAL '5 minutes')
                  )
            ORDER BY COALESCE(lease_expires_at, started_at, created_at) ASC
            LIMIT $1
        """
        let params: Array<Value> = [vint(Int64(limit))]
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    return db.raw<TaskData>(sql, params, { row => mapRowToTaskDataWithLease(row) })
                } catch (e: Exception) {
                    logger.error("查询租约过期任务失败", ("error", e.message))
                    return Array<TaskData>()
                }
            case None =>
                logger.error("无法创建数据库连接")
                return Array<TaskData>()
        }
    }

    /**
     * 回收器：把租约过期的任务重新排队（而不是判死）。
     * 条件里再次校验租约确实已过期，避免与刚续租成功的 worker 竞争。
     */
    public static func requeueExpiredLease(id: Int64, message: String, delaySeconds: Int64): Bool {
        let logger = getLogger("task_dao")
        let sql = """
            UPDATE tasks
            SET status = 'pending',
                phase = 'queued',
                message = $2,
                next_run_at = CURRENT_TIMESTAMP + ($3 * INTERVAL '1 second'),
                lease_token = NULL,
                lease_owner = NULL,
                lease_expires_at = NULL,
                heartbeat_at = NULL,
                waiting_reason = NULL,
                last_error = COALESCE(last_error, $2)
            WHERE id = $1
              AND status = 'running'
              AND (lease_expires_at IS NULL OR lease_expires_at < CURRENT_TIMESTAMP)
        """
        let params: Array<Value> = [vint(id), vtext(message), vint(delaySeconds)]
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let affected = db.execRaw(sql, params)
                    if (affected > 0) {
                        TaskEventHub.getInstance().publishTaskChanged(id)
                    }
                    return affected > 0
                } catch (e: Exception) {
                    logger.error("重新排队租约过期任务失败", ("id", id.toString()), ("error", e.message))
                    return false
                }
            case None =>
                logger.error("无法创建数据库连接")
                return false
        }
    }

    /**
     * 回收器：重试次数耗尽，转入死信（status=failed + phase=dead）。
     * 死信仍然保留 last_error/last_error_reason 便于事后排查，不会被再次领取。
     */
    public static func deadLetterExpiredLease(id: Int64, message: String, lastError: String, reason: String): Bool {
        let logger = getLogger("task_dao")
        let sql = """
            UPDATE tasks
            SET status = 'failed',
                phase = 'dead',
                message = $2,
                completed_at = CURRENT_TIMESTAMP,
                dead_at = CURRENT_TIMESTAMP,
                last_error = $3,
                last_error_reason = $4,
                lease_token = NULL,
                lease_owner = NULL,
                lease_expires_at = NULL,
                heartbeat_at = NULL
            WHERE id = $1
              AND status = 'running'
              AND (lease_expires_at IS NULL OR lease_expires_at < CURRENT_TIMESTAMP)
        """
        let params: Array<Value> = [vint(id), vtext(message), vtext(lastError), vtext(reason)]
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let affected = db.execRaw(sql, params)
                    if (affected > 0) {
                        TaskEventHub.getInstance().publishTaskChanged(id)
                    }
                    return affected > 0
                } catch (e: Exception) {
                    logger.error("死信化租约过期任务失败", ("id", id.toString()), ("error", e.message))
                    return false
                }
            case None =>
                logger.error("无法创建数据库连接")
                return false
        }
    }

    /**
     * fenced 完成任务：只有仍持有该行租约令牌的调用方能写入终态。
     *
     * fencing 条件分两支：
     * - 持令牌（worker 线程）：必须 `lease_token = $token` 且任务仍在 running/waiting。
     *   租约被回收后该列会被置空或换成新令牌，旧 worker 的写入影响 0 行。
     * - 无令牌（HTTP / 回调线程，操作的往往不是自己的任务）：只允许写「没有租约」的行，
     *   保持既有语义不变，同时不会误伤已被别人领取的任务。
     *
     * @return true 表示写入生效；false 表示被拒绝或出错，调用方必须放弃后续副作用。
     */
    public static func completeTaskFenced(id: Int64, result: String, phase: String, token: String): Bool {
        let logger = getLogger("task_dao")
        let sql = """
            UPDATE tasks
            SET status = 'completed',
                progress = 100,
                message = '任务完成',
                result = $2,
                completed_at = CURRENT_TIMESTAMP,
                phase = $3,
                lease_token = NULL,
                lease_owner = NULL,
                lease_expires_at = NULL,
                heartbeat_at = NULL
            WHERE id = $1
              AND (
                    (lease_token = $4 AND status IN ('running', 'waiting'))
                    OR ($4 = '' AND lease_token IS NULL AND status IN ('running', 'waiting', 'pending'))
                  )
        """
        let params: Array<Value> = [vint(id), vtext(result), vtext(phase), vtext(token)]
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let affected = db.execRaw(sql, params)
                    if (affected > 0) {
                        TaskEventHub.getInstance().publishTaskChanged(id)
                    } else {
                        logger.warn("完成任务写入被拒绝（租约已失效或任务已不在运行态）", ("id", id.toString()))
                        TaskMetrics.incCounter("task_terminal_total{result=fenced,status=completed}")
                    }
                    return affected > 0
                } catch (e: Exception) {
                    logger.error("完成任务失败", ("id", id.toString()), ("error", e.message))
                    return false
                }
            case None =>
                logger.error("无法创建数据库连接")
                return false
        }
    }

    /**
     * fenced 标记失败（终态，不重试）。
     * @param dead true 表示这是重试耗尽后的死信（phase='dead' + dead_at），便于与普通失败区分
     */
    public static func failTaskFenced(id: Int64, message: String, reason: String, token: String,
        dead: Bool): Bool {
        let logger = getLogger("task_dao")
        let sql = """
            UPDATE tasks
            SET status = 'failed',
                phase = CASE WHEN $5 THEN 'dead' ELSE 'failed' END,
                message = $2,
                completed_at = CURRENT_TIMESTAMP,
                dead_at = CASE WHEN $5 THEN CURRENT_TIMESTAMP ELSE NULL END,
                last_error = $2,
                last_error_reason = $3,
                lease_token = NULL,
                lease_owner = NULL,
                lease_expires_at = NULL,
                heartbeat_at = NULL
            WHERE id = $1
              AND (
                    (lease_token = $4 AND status IN ('running', 'waiting'))
                    OR ($4 = '' AND lease_token IS NULL AND status IN ('running', 'waiting', 'pending'))
                  )
        """
        let params: Array<Value> = [vint(id), vtext(message), vtext(reason), vtext(token), vbool(dead)]
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let affected = db.execRaw(sql, params)
                    if (affected > 0) {
                        TaskEventHub.getInstance().publishTaskChanged(id)
                    } else {
                        logger.warn("标记失败被拒绝（租约已失效或任务已不在运行态）", ("id", id.toString()))
                        TaskMetrics.incCounter("task_terminal_total{result=fenced,status=failed}")
                    }
                    return affected > 0
                } catch (e: Exception) {
                    logger.error("标记任务失败出错", ("id", id.toString()), ("error", e.message))
                    return false
                }
            case None =>
                logger.error("无法创建数据库连接")
                return false
        }
    }

    /**
     * fenced 重新排队（可重试失败）：任务回到 pending 并按退避延迟再次可领。
     * 这是「失败不判死、交给调度重试」的核心写入。
     */
    public static func requeueForRetryFenced(id: Int64, message: String, reason: String, delaySeconds: Int64,
        lastError: String, token: String): Bool {
        let logger = getLogger("task_dao")
        let sql = """
            UPDATE tasks
            SET status = 'pending',
                phase = 'queued',
                message = $2,
                progress = 0,
                next_run_at = CURRENT_TIMESTAMP + ($4 * INTERVAL '1 second'),
                last_error = $5,
                last_error_reason = $3,
                lease_token = NULL,
                lease_owner = NULL,
                lease_expires_at = NULL,
                heartbeat_at = NULL,
                waiting_reason = NULL
            WHERE id = $1
              AND lease_token = $6
              AND status IN ('running', 'waiting')
        """
        let params: Array<Value> = [
            vint(id),
            vtext(message),
            vtext(reason),
            vint(delaySeconds),
            vtext(lastError),
            vtext(token)
        ]
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let affected = db.execRaw(sql, params)
                    if (affected > 0) {
                        TaskEventHub.getInstance().publishTaskChanged(id)
                    } else {
                        logger.warn("失败重排队被拒绝（租约已失效或任务已不在运行态）", ("id", id.toString()))
                        TaskMetrics.incCounter("task_terminal_total{result=fenced,status=requeued}")
                    }
                    return affected > 0
                } catch (e: Exception) {
                    logger.error("失败重排队出错", ("id", id.toString()), ("error", e.message))
                    return false
                }
            case None =>
                logger.error("无法创建数据库连接")
                return false
        }
    }

    /**
     * 放弃刚刚领取到的租约（把任务放回 pending 并延迟再领）。
     *
     * 用于「领取成功但本进程无法执行」的兜底：例如发现该任务在本进程仍有活跃 worker
     * （double-claim），若不归还，这一行会带着新租约却没有任何 worker，等租约过期才被回收。
     * 条件里校验令牌，保证不会误归还别人刚领取的任务。
     */
    public static func releaseClaim(id: Int64, token: String, delaySeconds: Int64, message: String): Bool {
        let logger = getLogger("task_dao")
        if (id <= 0 || token.size == 0) {
            return false
        }
        let sql = """
            UPDATE tasks
            SET status = 'pending',
                phase = 'queued',
                message = $3,
                next_run_at = CURRENT_TIMESTAMP + ($2 * INTERVAL '1 second'),
                lease_token = NULL,
                lease_owner = NULL,
                lease_expires_at = NULL,
                heartbeat_at = NULL
            WHERE id = $1 AND lease_token = $4 AND status = 'running'
        """
        let params: Array<Value> = [vint(id), vint(delaySeconds), vtext(message), vtext(token)]
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let affected = db.execRaw(sql, params)
                    if (affected > 0) {
                        TaskEventHub.getInstance().publishTaskChanged(id)
                    }
                    return affected > 0
                } catch (e: Exception) {
                    logger.error("归还任务租约失败", ("id", id.toString()), ("error", e.message))
                    return false
                }
            case None =>
                logger.error("无法创建数据库连接")
                return false
        }
    }

    /**
     * 调度可观测性：按 status + task_type 统计活动任务数与最老任务年龄（毫秒）。
     *
     * 纯只读聚合查询，不改变任何任务状态；用于队列深度 / 排队时长的快照型指标。
     * 返回元组：(status, task_type, task_count, oldest_age_ms)
     */
    public static func getActiveQueueStats(): Array<(String, String, Int64, Int64)> {
        let logger = getLogger("task_dao")
        let sql = """
            SELECT status,
                   task_type,
                   COUNT(*) AS task_count,
                   CAST(EXTRACT(EPOCH FROM (CURRENT_TIMESTAMP - MIN(COALESCE(started_at, created_at)))) * 1000 AS BIGINT) AS oldest_age_ms
            FROM tasks
            WHERE status IN ('pending', 'running', 'waiting')
            GROUP BY status, task_type
            ORDER BY status, task_type
        """
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    return db.raw<(String, String, Int64, Int64)>(sql, [], { row =>
                        (
                            row.getOrNullText(0) ?? "",
                            row.getOrNullText(1) ?? "",
                            row.getOrNullInt64(2) ?? 0,
                            row.getOrNullInt64(3) ?? 0
                        )
                    })
                } catch (e: Exception) {
                    logger.error("查询任务队列快照失败", ("error", e.message))
                    return Array<(String, String, Int64, Int64)>()
                }
            case None =>
                logger.error("无法创建数据库连接")
                return Array<(String, String, Int64, Int64)>()
        }
    }

    /**
     * 调度可观测性：最近 windowMinutes 分钟内失败任务数（按 task_type 聚合）。
     * 返回元组：(task_type, failed_count)
     */
    public static func getRecentFailedStats(windowMinutes: Int64): Array<(String, Int64)> {
        let logger = getLogger("task_dao")
        let sql = """
            SELECT task_type, COUNT(*) AS failed_count
            FROM tasks
            WHERE status = 'failed'
              AND completed_at IS NOT NULL
              AND completed_at > CURRENT_TIMESTAMP - ($1 * INTERVAL '1 minute')
            GROUP BY task_type
            ORDER BY failed_count DESC
        """
        let params: Array<Value> = [vint(windowMinutes)]
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    return db.raw<(String, Int64)>(sql, params, { row =>
                        (row.getOrNullText(0) ?? "", row.getOrNullInt64(1) ?? 0)
                    })
                } catch (e: Exception) {
                    logger.error("查询近期失败任务统计失败", ("error", e.message))
                    return Array<(String, Int64)>()
                }
            case None =>
                logger.error("无法创建数据库连接")
                return Array<(String, Int64)>()
        }
    }

    /**
     * 创建等待状态的任务（条件驱动）
     * 任务创建后处于 waiting 状态，等待 waitForTaskId 指定的任务完成后自动转为 pending
     */
    public static func createWaitingTaskData(data: TaskData, waitForTaskId: Int64): Bool {
        let logger = getLogger("task_dao")
        data.phase = "awaiting_dependency"
        data.waitingReason = "task_dependency"
        let params: Array<Value> = [
            vtext(data.name),
            vtext(data.taskType),
            vint(Int64(data.progress)),
            vtext(data.message),
            vtext(data.pluginNamespace),
            vjson(data.parameters),
            vtext(data.result),
            vint(Int64(data.priority)),
            if (data.groupId.size > 0) { vtext(data.groupId) } else { vnull() },
            if (data.timeoutAt.size > 0) { vtext(data.timeoutAt) } else { vnull() },
            if (data.triggerSource.size > 0) { vtext(data.triggerSource) } else { vnull() },
            vint(waitForTaskId),
            vtext(data.phase),
            vtext(data.waitingReason),
            if (data.activeKey.size > 0) { vtext(data.activeKey) } else { vnull() }
        ]
        let sql = """
            INSERT INTO tasks (name, task_type, status, progress, message, plugin_namespace, parameters, result, priority, group_id, timeout_at, trigger_source, wait_for_task_id, started_at, completed_at, phase, waiting_reason, active_key)
            VALUES ($1, $2, 'waiting', $3, $4, $5, $6::jsonb, $7, $8, $9, $10, $11, $12, NULL, NULL, $13, $14, $15) RETURNING id
        """
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let idOpt = db.rawOne<Int64>(sql, params, { r => r.getInt64(0) })
                    match (idOpt) {
                        case Some(id) =>
                            data.id = id
                            data.status = "waiting"
                            data.waitForTaskId = waitForTaskId
                            logger.info("创建等待任务", ("id", data.id.toString()),
                                ("wait_for", waitForTaskId.toString()))
                            return true
                        case None =>
                            return false
                    }
                } catch (e: Exception) {
                    logger.error("创建等待任务失败", ("error", e.message))
                    return false
                }
            case None =>
                logger.error("无法创建数据库连接")
                return false
        }
    }

    /**
     * 查询等待指定任务完成的所有任务
     */
    public static func getTasksWaitingFor(taskId: Int64): Array<TaskData> {
        let logger = getLogger("task_dao")
        let sql = """
            SELECT id, name, task_type, status, progress, message, plugin_namespace, parameters, result,
                   priority, group_id, timeout_at, trigger_source, wait_for_task_id,
                   created_at, started_at, completed_at, phase, waiting_reason, active_key
            FROM tasks
            WHERE wait_for_task_id = $1 AND status = 'waiting'
        """
        let params: Array<Value> = [vint(taskId)]
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    return db.raw<TaskData>(sql, params, { row =>
                        let data = TaskData()
                        data.id = row.getOrNullInt64(0) ?? 0
                        data.name = row.getOrNullText(1) ?? ""
                        data.taskType = row.getOrNullText(2) ?? ""
                        data.status = row.getOrNullText(3) ?? ""
                        data.progress = row.getOrNullInt32(4) ?? 0
                        data.message = row.getOrNullText(5) ?? ""
                        data.pluginNamespace = row.getOrNullText(6) ?? ""
                        data.parameters = row.getOrNullText(7) ?? ""
                        data.result = row.getOrNullText(8) ?? ""
                        data.priority = row.getOrNullInt32(9) ?? 50
                        data.groupId = row.getOrNullText(10) ?? ""
                        data.timeoutAt = row.getOrNullText(11) ?? ""
                        data.triggerSource = row.getOrNullText(12) ?? ""
                        data.waitForTaskId = row.getOrNullInt64(13) ?? 0
                        data.createdAt = row.getOrNullText(14) ?? ""
                        data.startedAt = row.getOrNullText(15) ?? ""
                        data.completedAt = row.getOrNullText(16) ?? ""
                        data.phase = row.getOrNullText(17) ?? ""
                        data.waitingReason = row.getOrNullText(18) ?? ""
                        data.activeKey = row.getOrNullText(19) ?? ""
                        data
                    })
                } catch (e: Exception) {
                    logger.error("查询等待任务失败", ("error", e.message))
                    return Array<TaskData>()
                }
            case None =>
                logger.error("无法创建数据库连接")
                return Array<TaskData>()
        }
    }

    /**
     * 激活等待任务（将 waiting 状态转为 pending）
     */
    public static func activateWaitingTask(taskId: Int64): Bool {
        let logger = getLogger("task_dao")
        let sql = """
            UPDATE tasks SET status = 'pending', message = '依赖任务已完成，等待执行', phase = 'queued', waiting_reason = NULL
            WHERE id = $1 AND status = 'waiting'
        """
        let params: Array<Value> = [vint(taskId)]
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let affected = db.execRaw(sql, params)
                    if (affected > 0) {
                        logger.debug("激活等待任务", ("id", taskId.toString()))
                        let eventHub = TaskEventHub.getInstance()
                        eventHub.publishTaskChanged(taskId)
                        eventHub.publishWaitingActivated(taskId)
                        return true
                    }
                    return false
                } catch (e: Exception) {
                    logger.error("激活等待任务失败", ("id", taskId.toString()), ("error", e.message))
                    return false
                }
            case None =>
                logger.error("无法创建数据库连接")
                return false
        }
    }

    /**
     * 将等待任务标记为失败（依赖任务失败时调用）
     */
    public static func failWaitingTask(taskId: Int64, errorMessage: String): Bool {
        let logger = getLogger("task_dao")
        let sql = """
            UPDATE tasks SET status = 'failed', message = $1, completed_at = CURRENT_TIMESTAMP
            WHERE id = $2 AND status = 'waiting'
        """
        let params: Array<Value> = [vtext(errorMessage), vint(taskId)]
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let affected = db.execRaw(sql, params)
                    if (affected > 0) {
                        logger.debug("等待任务标记失败", ("id", taskId.toString()))
                        TaskEventHub.getInstance().publishTaskChanged(taskId)
                        return true
                    }
                    return false
                } catch (e: Exception) {
                    logger.error("标记等待任务失败", ("id", taskId.toString()), ("error", e.message))
                    return false
                }
            case None =>
                logger.error("无法创建数据库连接")
                return false
        }
    }
}