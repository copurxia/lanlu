package lanlu.shared.utils

/**
 * 任务失败原因分类器。
 *
 * 单一收口点是 TaskModel.failTask：runner 主动失败、runner 崩溃、worker 崩溃、
 * 孤儿回收判死都经过它，因此在这里分类可以覆盖全部失败路径，且不需要改任何 runner。
 *
 * 分类结果只用于观测（指标标签），不参与重试/降级等调度决策。
 */
public class TaskFailureClassifier {
    /**
     * 返回稳定的失败原因枚举字符串。新增原因时只追加，不改已有取值，
     * 以免历史指标标签失去可比性。
     */
    public static func classify(message: String): String {
        let m = message.trimAscii().toAsciiLower()
        if (m.size == 0) {
            return "unknown"
        }

        // ===== 1) 与 runner 实际写出的文案一一对应的精确匹配 =====
        if (m.contains("task worker lost")) {
            return "worker_lost"
        }
        if (m.contains("task runner crashed") || m.contains("task worker crashed")) {
            return "runner_crash"
        }
        if (m.contains("unknown task type")) {
            return "unknown_task_type"
        }
        if (m.contains("task cancelled by user") || m.contains("任务已停止") || m.contains("上传已取消")) {
            return "cancelled"
        }
        if (m.contains("no cover media found")) {
            return "no_cover"
        }
        if (m.contains("cover extraction failed")) {
            return "cover_extract"
        }
        if (m.contains("image conversion failed") || m.contains("conversion failed")) {
            return "conversion"
        }
        if (m.contains("temp file")) {
            return "io_temp"
        }
        if (m.contains("failed to move thumbnail") || m.contains("failed to move cover")) {
            return "asset_write"
        }
        if (m.contains("failed to create asset record")) {
            return "db_write"
        }
        if (m.contains("failed to associate cover asset") || m.contains("cover association")) {
            return "cover_association"
        }
        if (m.contains("failed to save thumbhash")) {
            return "db_write"
        }
        if (m.contains("are required")) {
            return "invalid_params"
        }

        // ===== 2) 通用启发式（覆盖未列举的异常文本）=====
        if (m.contains("timeout") || m.contains("timed out")) {
            return "timeout"
        }
        if (m.contains("deadlock") || m.contains("too many clients") || m.contains("server closed the connection") ||
            m.contains("connection refused") || m.contains("connection reset")) {
            return "db_transient"
        }
        if (m.contains("duplicate key") || m.contains("violates") || m.contains("constraint")) {
            return "db_constraint"
        }
        if (m.contains("no space left") || m.contains("permission denied") || m.contains("read-only file system") ||
            m.contains("disk quota") || m.contains("too many open files")) {
            return "io_error"
        }
        if (m.contains("out of memory") || m.contains("cannot allocate memory")) {
            return "oom"
        }
        return "unknown"
    }

    /**
     * 判断某类失败是否「换个时间重试就可能成功」。
     * 目前只用于观测输出，不驱动任何重试行为。
     */
    public static func isLikelyTransient(reason: String): Bool {
        return reason == "db_transient" || reason == "io_temp" || reason == "timeout" || reason == "worker_lost"
    }
}
