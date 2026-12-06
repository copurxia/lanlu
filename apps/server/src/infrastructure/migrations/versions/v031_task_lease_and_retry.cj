package lanlu.infrastructure.migrations.versions

import csorm.*
import lanlu.infrastructure.migrations.*

/**
 * V031: 调度核心的租约 / 重试 / 死信状态列。
 *
 * 背景（实测结论）：
 * - 原实现靠内存计数 + 启动时把全部非终态任务判死来「恢复」，重启即清空整个队列；
 * - 运行期孤儿回收器依赖 DateTime.tryParse 解析 DB 时间戳，必然失败，因此永不生效；
 * - claim 在队列为空时无退避地自旋，实测约 2.5k 次/秒数据库事务。
 *
 * 本迁移只加列与索引，不改任何既有列语义，可回滚（列可空、默认值保守）：
 * - lease_expires_at / heartbeat_at / lease_token / lease_owner：租约领取与续租
 * - attempts / max_attempts：尝试次数与上限，支撑「重新排队而非判死」
 * - next_run_at：退避后的最早可执行时间（NULL = 立即可领）
 * - last_error / last_error_reason：最近一次失败原文与分类，便于排障
 * - dead_at：进入死信（phase='dead'）的时间
 */
public class V031_TaskLeaseAndRetry <: Migration {
    public func version(): String {
        return "V031"
    }

    public func description(): String {
        return "Add task lease, heartbeat, attempts, retry backoff and dead-letter columns"
    }

    public func up(db: Database): Bool {
        if (!MigrationHelpers.tableExists(db, "tasks")) {
            return false
        }

        let columns: Array<(String, String)> = [
            ("lease_expires_at", "TIMESTAMP"),
            ("heartbeat_at", "TIMESTAMP"),
            ("lease_token", "VARCHAR(64)"),
            ("lease_owner", "VARCHAR(128)"),
            ("attempts", "INT NOT NULL DEFAULT 0"),
            ("max_attempts", "INT NOT NULL DEFAULT 3"),
            ("next_run_at", "TIMESTAMP"),
            ("last_error", "TEXT"),
            ("last_error_reason", "VARCHAR(64)"),
            ("dead_at", "TIMESTAMP")
        ]
        for ((name, definition) in columns) {
            if (!MigrationHelpers.addColumnIfNotExists(db, "tasks", name, definition)) {
                return false
            }
        }

        // 领取路径：status + next_run_at + 优先级/创建时间
        if (!MigrationHelpers.createIndexIfNotExists(
            db,
            "idx_tasks_claim_lease",
            "tasks",
            "status, next_run_at, priority, created_at, id"
        )) {
            return false
        }

        // 回收路径：找出租约已过期的 running 任务
        if (!MigrationHelpers.createIndexIfNotExists(
            db,
            "idx_tasks_lease_expires",
            "tasks",
            "status, lease_expires_at"
        )) {
            return false
        }

        // 存量 running 任务没有租约，回收路径需要能按 started_at 兜底判断
        if (!MigrationHelpers.createIndexIfNotExists(
            db,
            "idx_tasks_status_started_at",
            "tasks",
            "status, started_at"
        )) {
            return false
        }

        // 存量数据兜底：把历史失败原因与尝试次数补齐，避免新逻辑读到 NULL 语义不明
        if (!MigrationHelpers.execUpdate(db, """
            UPDATE tasks
            SET max_attempts = 3
            WHERE max_attempts IS NULL OR max_attempts <= 0
        """)) {
            return false
        }
        if (!MigrationHelpers.execUpdate(db, """
            UPDATE tasks
            SET attempts = 0
            WHERE attempts IS NULL
        """)) {
            return false
        }

        return true
    }
}
