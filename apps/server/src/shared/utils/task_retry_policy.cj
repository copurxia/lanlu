package lanlu.shared.utils

import std.time.*

/**
 * 任务失败后的重试策略（只决定「是否重试 / 多久后重试」，不改变任务语义）。
 *
 * 分类来自 TaskFailureClassifier：
 * - 可重试：环境性/暂时性失败（数据库抖动、临时文件、超时、租约丢失、封面关联写入失败……）
 * - 不可重试：确定性失败（没有封面、参数非法、未知任务类型、用户取消、约束冲突……）
 *
 * 退避：指数退避 + 抖动，避免同一批任务在故障恢复瞬间同时冲上来（retry storm）。
 */
public class TaskRetryPolicy {
    private static let baseDelaySeconds: Int64 = 15
    private static let maxDelaySeconds: Int64 = 600
    private static let maxAttemptsDefault: Int64 = 3

    public static func defaultMaxAttempts(): Int64 {
        return maxAttemptsDefault
    }

    /**
     * 该失败原因是否值得重试。
     */
    public static func isRetryable(reason: String): Bool {
        match (reason) {
            case "db_transient" => return true
            case "db_write" => return true
            case "io_temp" => return true
            case "io_error" => return true
            case "asset_write" => return true
            case "timeout" => return true
            case "worker_lost" => return true
            case "runner_crash" => return true
            case "cover_association" => return true
            case "oom" => return true
            case "unknown" => return true
            case _ => return false
        }
    }

    /**
     * 第 attempts 次尝试失败后的退避秒数（attempts 从 1 开始计数）。
     * 指数退避 base * 2^(attempts-1)，上限 maxDelaySeconds，再叠加 ±25% 抖动。
     */
    public static func backoffSeconds(attempts: Int64): Int64 {
        var delay = baseDelaySeconds
        var exponent = if (attempts > 1) { attempts - 1 } else { 0 }
        while (exponent > 0 && delay < maxDelaySeconds) {
            delay = delay * 2
            exponent -= 1
        }
        if (delay > maxDelaySeconds) {
            delay = maxDelaySeconds
        }
        // 抖动：0.75x ~ 1.25x，用时间戳做廉价伪随机，避免引入额外依赖
        let jitterPermille = DateTime.now().toUnixTimeStamp().toMicroseconds() % 1000
        let factorPermille = 750 + jitterPermille / 2
        let jittered = delay * factorPermille / 1000
        if (jittered < 1) {
            return 1
        }
        return jittered
    }

    /**
     * 生成人类可读的重试说明，写进任务 message，便于前端展示「为什么还在排队」。
     */
    public static func retryMessage(reason: String, attempts: Int64, maxAttempts: Int64, delaySeconds: Int64): String {
        return "第 ${attempts}/${maxAttempts} 次尝试失败（${reason}），${delaySeconds} 秒后自动重试"
    }

    public static func deadMessage(reason: String, attempts: Int64, maxAttempts: Int64): String {
        return "重试次数耗尽（${reason}，共 ${attempts}/${maxAttempts} 次），已转入死信"
    }
}
