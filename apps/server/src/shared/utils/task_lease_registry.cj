package lanlu.shared.utils

import std.collection.*
import std.sync.*
import std.time.*

/**
 * 租约令牌注册表：把「谁持有租约」这件事从数据库带到进程内，用于 fenced 终态写入。
 *
 * 三层状态：
 * - 线程局部（ThreadLocal）：worker 线程启动时绑定「自己领取到的那个任务的令牌」。
 *   终态写入用 tokenFor(taskId) 取令牌，只有 taskId 与绑定一致时才返回令牌，
 *   因此回调型 runner 去写「别的任务」（例如 download 回调任务）时拿到的是空串，
 *   走 DAO 里的「无令牌」分支，语义与改造前保持一致。
 * - 进程级活跃表（taskId → token）：供心跳线程批量续租、供回收器判断
 *   「本进程是否仍认为该任务在跑」。
 * - 租约丢失标记（taskId）：心跳续租失败或租约被回收时打标，
 *   供 worker 在检查点主动放弃，避免与新 worker 长期并行。
 *
 * 进程级 owner 标识用于区分实例：多实例部署时，领取/续租都带上自己的 owner。
 */
public class TaskLeaseRegistry {
    private static let currentTaskId: ThreadLocal<Int64> = ThreadLocal<Int64>()
    private static let currentToken: ThreadLocal<String> = ThreadLocal<String>()
    private static let activeTokens: HashMap<Int64, String> = HashMap<Int64, String>()
    private static let lostTasks: HashSet<Int64> = HashSet<Int64>()
    private static let mutex: Mutex = Mutex()
    private static let owner: String = buildOwnerId()

    private static func buildOwnerId(): String {
        let stamp = DateTime.now().toUnixTimeStamp().toMilliseconds()
        let suffix = DateTime.now().toUnixTimeStamp().toMicroseconds() % 1000
        return "lanlu-${stamp}-${suffix}"
    }

    /**
     * 本进程实例标识（写入 tasks.lease_owner）。
     */
    public static func ownerId(): String {
        return owner
    }

    /**
     * worker 线程绑定本次领取到的任务与租约令牌。
     */
    public static func bindCurrentThread(taskId: Int64, token: String): Unit {
        currentTaskId.set(taskId)
        currentToken.set(token)
        registerActive(taskId, token)
    }

    /**
     * worker 线程结束时清理，避免线程复用时残留上一任务的令牌。
     */
    public static func clearCurrentThread(taskId: Int64): Unit {
        currentTaskId.set(0)
        currentToken.set("")
        unregisterActive(taskId)
    }

    /**
     * 当前线程对指定任务持有的租约令牌。
     * 只有绑定的是同一个 taskId 才返回令牌，否则返回空串（调用方走「无令牌」分支）。
     */
    public static func tokenFor(taskId: Int64): String {
        match (currentTaskId.get()) {
            case Some(boundId) =>
                if (boundId != taskId) {
                    return ""
                }
            case None => return ""
        }
        match (currentToken.get()) {
            case Some(token) => return token
            case None => return ""
        }
    }

    /**
     * 登记本进程正在执行的任务租约（领取成功后调用）。
     */
    public static func registerActive(taskId: Int64, token: String): Unit {
        if (taskId <= 0 || token.size == 0) {
            return
        }
        synchronized(mutex) {
            activeTokens[taskId] = token
            let _ = lostTasks.remove(taskId)
        }
    }

    /**
     * 注销任务租约（worker 结束或租约被回收时调用）。
     */
    public static func unregisterActive(taskId: Int64): Unit {
        synchronized(mutex) {
            let _ = activeTokens.remove(taskId)
            let _ = lostTasks.remove(taskId)
        }
    }

    public static func isActiveLocally(taskId: Int64): Bool {
        synchronized(mutex) {
            return activeTokens.contains(taskId)
        }
    }

    /**
     * 标记租约已丢失（心跳续租影响 0 行，或被回收器回收）。
     */
    public static func markLeaseLost(taskId: Int64): Unit {
        if (taskId <= 0) {
            return
        }
        synchronized(mutex) {
            lostTasks.add(taskId)
        }
    }

    /**
     * 协作式取消检查点：runner 可在长循环里查询「我的租约是否已经丢了」。
     */
    public static func isLeaseLost(taskId: Int64): Bool {
        synchronized(mutex) {
            return lostTasks.contains(taskId)
        }
    }

    /**
     * 当前进程持有的全部 (taskId, token)，供心跳线程续租。
     */
    public static func activeSnapshot(): ArrayList<(Int64, String)> {
        var result = ArrayList<(Int64, String)>()
        synchronized(mutex) {
            for ((taskId, token) in activeTokens) {
                result.add((taskId, token))
            }
        }
        return result
    }

    public static func activeCount(): Int64 {
        synchronized(mutex) {
            return activeTokens.size
        }
    }
}
