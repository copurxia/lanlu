package lanlu.shared.utils

import std.fs.*
import std.collection.*
import std.sync.*

/**
 * 任务IO：用于存储任务日志与最终输出（避免塞进数据库字段）
 *
 * 日志写入采用按 taskId 缓存的常驻 Append 句柄，任务运行期间复用同一个
 * 文件描述符，避免每次 appendLog 都 open/close fd，降低并发任务下的 fd 压力。
 * 任务结束后由调度层调用 closeHandle(taskId) 释放句柄。
 */
public class TaskIO {
    // 新目录：与 ./data/logs/plugins.log 保持一致，统一放到 data/logs 下
    private static let rootDir: Path = Path("./data/logs/task")

    // 按 taskId 缓存的常驻 Append 句柄；任务运行期间复用，避免高频开关 fd
    private static let handles: HashMap<Int64, File> = HashMap<Int64, File>()
    private static let handlesMutex: Mutex = Mutex()

    // IO 异常告警限频计数（按 op 维度），避免异常风暴刷爆日志
    private static let errorLogCounts: HashMap<String, Int64> = HashMap<String, Int64>()
    private static let errorLogMutex: Mutex = Mutex()
    private static let errorLogEveryN: Int64 = 50

    private static func ensureReady(): Unit {
        if (!exists(rootDir)) {
            Directory.create(rootDir, recursive: true)
        }
    }

    /**
     * 任务日志目录（供清理任务等使用）。
     * 与 getLogPath/getOutputPath 同源，避免调用方各自写死相对路径导致路径漂移。
     * 只返回路径字符串，不会因日志目录尚未创建而触发建目录。
     */
    public static func logRootDir(): String {
        return rootDir.toString()
    }

    public static func getLogPath(taskId: Int64): Path {
        ensureReady()
        return Path("${rootDir.toString()}/task_${taskId}.log")
    }

    public static func getOutputPath(taskId: Int64): Path {
        ensureReady()
        return Path("${rootDir.toString()}/task_${taskId}.out")
    }

    /**
     * 取（缓存命中）或创建 taskId 对应的 Append 句柄。
     * 缓存命中时直接复用，避免 open/close；句柄由 closeHandle(taskId) 统一释放。
     */
    private static func openOrCachedHandle(taskId: Int64, logPath: Path): File {
        synchronized(handlesMutex) {
            match (handles.get(taskId)) {
                case Some(f) =>
                    // 复用缓存的常驻句柄
                    return f
                case None =>
                    let f = File(logPath, OpenMode.Append)
                    handles[taskId] = f
                    return f
            }
        }
    }

    public static func appendLog(taskId: Int64, line: String): Unit {
        try {
            let logPath = getLogPath(taskId)
            let file = openOrCachedHandle(taskId, logPath)
            unsafe { file.write((line + "\n").rawData()) }
            file.flush()
            TaskEventHub.getInstance().publishLogAppended(taskId)
        } catch (e: Exception) {
            // 观测：不再静默吞异常——计数 + 限频告警，但仍然不影响任务主流程
            reportIoError("append_log", taskId, e)
        }
    }

    /**
     * 记录一次 TaskIO 失败：指标计数 + 限频日志。
     * 行为上仍然「不抛异常」，因此不改变任何调用方语义。
     */
    private static func reportIoError(op: String, taskId: Int64, e: Exception): Unit {
        TaskMetrics.incCounter("task_io_error_total{op=${op}}")
        let occurrence = bumpErrorCount(op)
        if (occurrence == 1 || occurrence % errorLogEveryN == 0) {
            try {
                getLogger("task_io").warn(
                    "TaskIO 操作失败（已限频，不影响任务主流程）",
                    ("op", op),
                    ("task_id", taskId.toString()),
                    ("occurrence", occurrence.toString()),
                    ("error", e.message)
                )
            } catch (_: Exception) {
                // 日志自身失败时仍不能拖垮任务主流程
            }
        }
    }

    private static func bumpErrorCount(op: String): Int64 {
        synchronized(errorLogMutex) {
            let next = (errorLogCounts.get(op) ?? 0) + 1
            errorLogCounts[op] = next
            return next
        }
    }

    /**
     * 任务结束后释放 taskId 对应的常驻句柄。
     * 由调度层（TaskPool）在 worker 完成时调用，避免句柄长期占用 fd。
     */
    public static func closeHandle(taskId: Int64): Unit {
        synchronized(handlesMutex) {
            match (handles.get(taskId)) {
                case Some(f) =>
                    try {
                        f.close()
                    } catch (e: Exception) {
                        reportIoError("close_handle", taskId, e)
                    }
                    handles.remove(taskId)
                case None => ()
            }
        }
    }

    public static func writeOutput(taskId: Int64, content: String): Unit {
        try {
            let outputPath = getOutputPath(taskId)
            let file = File(outputPath, Write)
            try {
                unsafe { file.write(content.rawData()) }
                file.flush()
            } finally {
                try {
                    file.close()
                } catch (e: Exception) {
                    reportIoError("close_output", taskId, e)
                }
            }
            TaskEventHub.getInstance().publishOutputWritten(taskId)
        } catch (e: Exception) {
            // 观测：不再静默吞异常——计数 + 限频告警，但仍然不影响任务主流程
            reportIoError("write_output", taskId, e)
        }
    }

    public static func readLog(taskId: Int64, maxBytes!: Int64 = 200 * 1024): String {
        return readText(getLogPath(taskId), maxBytes)
    }

    public static func readOutput(taskId: Int64, maxBytes!: Int64 = 200 * 1024): String {
        return readText(getOutputPath(taskId), maxBytes)
    }

    private static func readText(path: Path, maxBytes: Int64): String {
        try {
            if (!exists(path)) {
                return ""
            }
            let file = File(path, Read)
            try {
                // 读取固定大小（避免一次性读超大文件）
                let capped = if (maxBytes < 1) { 1 } else if (maxBytes > 1024 * 1024) { 1024 * 1024 } else { maxBytes }
                let buffer = Array<Byte>(capped, {_ => 0})
                let bytesRead = file.read(buffer)
                if (bytesRead <= 0) {
                    return ""
                }
                return String.fromUtf8(buffer.slice(0, bytesRead))
            } finally {
                try {
                    file.close()
                } catch (e: Exception) {
                    reportIoError("close_read", 0, e)
                }
            }
        } catch (e: Exception) {
            reportIoError("read_text", 0, e)
            return ""
        }
    }
}