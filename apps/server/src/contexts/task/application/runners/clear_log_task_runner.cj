package lanlu.contexts.task.application.runners

import std.fs.*
import std.convert.*
import std.time.*
import std.collection.*
import std.env.{getVariable}
import stdx.log.*
import lanlu.contexts.task.domain.*
import lanlu.shared.utils.*

/**
 * 清理日志任务：清理过期日志文件
 * 包括：
 * - 任务日志目录（与 TaskIO 写入目录同源）下的 task_*.log / task_*.out
 * - 系统日志归档目录（LOG_FILE 所在目录）下的 system-*.log（活动 system.log 永不删除）
 *
 * 路径统一从"写入方"取，而不是各写各的相对路径，避免清理器看的目录和
 * 写日志的目录不是同一个（进程 CWD 不同就会整目录扫不到，且静默报成功）。
 */
public class ClearLogTaskRunner {
    public static func run(taskId: Int64, parameters: String, _: TaskRunnerContext): Unit {
        let logger = getLogger("clear_log_task")
        TaskIO.appendLog(taskId, "clear_log task started")

        try {
            // 解析参数
            let (maxAgeDays, dryRun, cleanSystemLog) = parseParameters(parameters)
            let maxAgeSeconds = maxAgeDays * 24 * 60 * 60

            let taskLogDir = TaskIO.logRootDir()
            let systemLogDir = resolveSystemLogDir()

            TaskIO.appendLog(taskId,
                "Starting log cleanup with maxAgeDays=${maxAgeDays}, dryRun=${dryRun}, cleanSystemLog=${cleanSystemLog}")
            TaskIO.appendLog(taskId,
                "Task log dir: ${taskLogDir} (exists=${TaskRunnerUtils.directoryExists(taskLogDir)})")
            let shouldCleanSystemLog = cleanSystemLog && systemLogDir.size > 0
            if (cleanSystemLog && !shouldCleanSystemLog) {
                TaskIO.appendLog(taskId, "System log cleanup skipped: LOG_FILE is empty")
            } else if (shouldCleanSystemLog) {
                TaskIO.appendLog(taskId,
                    "System log dir: ${systemLogDir} (exists=${TaskRunnerUtils.directoryExists(systemLogDir)})")
            }

            // 更新进度：开始扫描
            TaskModel.updateTaskProgress(taskId, 10, "Starting log cleanup")

            // 准备结果统计
            var totalDeletedCount: Int64 = 0
            var totalDeletedSize: Int64 = 0
            var totalSkippedCount: Int64 = 0
            var errors = ArrayList<String>()

            // 清理任务日志目录
            TaskIO.appendLog(taskId, "Cleaning task logs directory...")
            TaskModel.updateTaskProgress(taskId, 30, "Cleaning task logs")
            let taskLogResult = cleanLogDirectory(taskLogDir, maxAgeSeconds, dryRun, matchTaskLogName)
            totalDeletedCount += taskLogResult.deletedCount
            totalDeletedSize += taskLogResult.deletedSize
            totalSkippedCount += taskLogResult.skippedCount
            for (error in taskLogResult.errors) {
                errors.add(error)
            }

            // 清理系统日志归档（默认开启；活动 system.log 不在此删除）
            if (shouldCleanSystemLog) {
                TaskIO.appendLog(taskId, "Cleaning system log archives...")
                TaskModel.updateTaskProgress(taskId, 70, "Cleaning system log")
                let sysLogResult = cleanLogDirectory(systemLogDir, maxAgeSeconds, dryRun, matchSystemLogArchiveName)
                totalDeletedCount += sysLogResult.deletedCount
                totalDeletedSize += sysLogResult.deletedSize
                totalSkippedCount += sysLogResult.skippedCount
                for (error in sysLogResult.errors) {
                    errors.add(error)
                }
            }

            // 更新进度：完成
            TaskModel.updateTaskProgress(taskId, 100, "Log cleanup completed")

            // 准备输出结果
            let deletedSizeKB = totalDeletedSize / 1024
            let successJson = "{\"success\":1,\"deleted_count\":${totalDeletedCount},\"deleted_size_kb\":${deletedSizeKB},\"skipped_count\":${totalSkippedCount},\"errors\":${TaskRunnerUtils.errorsToJson(errors)}}"

            TaskIO.appendLog(taskId,
                "Log cleanup completed: deleted=${totalDeletedCount} files, size=${deletedSizeKB}KB, skipped=${totalSkippedCount}")
            if (errors.size > 0) {
                TaskIO.appendLog(taskId, "Errors encountered: ${errors.size}")
            }

            TaskModel.completeTask(taskId, successJson)
            TaskIO.writeOutput(taskId, successJson)
            TaskIO.appendLog(taskId, "Task completed and output written")
        } catch (e: Exception) {
            let errorMsg = "Unexpected error: ${e.message}"
            logger.error(errorMsg, ("exception", e.message), ("stack", e.toString()))
            TaskIO.appendLog(taskId, "FATAL ERROR: ${errorMsg}")
            TaskIO.appendLog(taskId, "Stack trace: ${e.toString()}")
            TaskRunnerUtils.fail(taskId, errorMsg)
        }
    }

    /**
     * 系统日志目录：取 LOG_FILE 的父目录，与 RollingFileLogStream 同源。
     * LOG_FILE 为空表示只写 stdout，此时没有归档可清理。
     */
    public static func resolveSystemLogDir(): String {
        let logFile = (getVariable("LOG_FILE") ?? "./data/logs/system/system.log").trimAscii()
        if (logFile.size == 0) {
            return ""
        }
        return Path(logFile).parent.toString()
    }

    /**
     * 解析任务参数
     * 支持格式：
     * - "7" (仅设置 maxAgeDays)
     * - "maxAgeDays:7"
     * - JSON: {"maxAgeDays":7,"dryRun":true,"cleanSystemLog":false}
     *
     * cleanSystemLog 默认 true：归档同样会无限增长，默认纳入清理；
     * 活动日志文件始终保留。
     */
    public static func parseParameters(parameters: String): (Int64, Bool, Bool) {
        var maxAgeDays: Int64 = 7 // 默认7天
        var dryRun: Bool = false // 默认执行清理
        var cleanSystemLog: Bool = true

        if (parameters.size > 0) {
            try {
                let trimmed = parameters.trimAscii()

                // 尝试解析JSON格式参数
                if (trimmed[0] == 123) { // '{'
                    maxAgeDays = parseJsonInt(trimmed, "maxAgeDays", 7)
                    dryRun = parseJsonBool(trimmed, "dryRun", false)
                    cleanSystemLog = parseJsonBool(trimmed, "cleanSystemLog", true)
                } else {
                    // 简单格式参数："7" 或 "maxAgeDays:7"
                    let parts = trimmed.split(":")
                    if (parts.size == 2) {
                        let numPart = parts[1].trimAscii()
                        if (numPart.size > 0) {
                            maxAgeDays = Int64.parse(numPart)
                        }
                    } else if (parts.size == 1) {
                        maxAgeDays = Int64.parse(trimmed)
                    }
                }
            } catch (_: Exception) {
                // 解析失败，使用默认值
                maxAgeDays = 7
                dryRun = false
                cleanSystemLog = true
            }
        }

        // 防御：保留期必须 >= 1 天，否则会把刚写出的日志一并删掉
        if (maxAgeDays < 1) {
            maxAgeDays = 1
        }

        return (maxAgeDays, dryRun, cleanSystemLog)
    }

    /**
     * 从JSON字符串中解析整数值
     */
    private static func parseJsonInt(json: String, key: String, defaultValue: Int64): Int64 {
        let keyPattern = "\"${key}\""
        let keyOpt = json.indexOf(keyPattern)
        let keyIdx: Int64 = match (keyOpt) {
            case Some(idx) => idx
            case None => -1
        }
        if (keyIdx < 0) {
            return defaultValue
        }

        let colonOpt = json.indexOf(":", keyIdx)
        let colonIdx: Int64 = match (colonOpt) {
            case Some(idx) => idx
            case None => -1
        }
        if (colonIdx < 0) {
            return defaultValue
        }

        var numStart = colonIdx + 1
        while (numStart < json.size && (json[numStart] == 32 || json[numStart] == 9 || json[numStart] == 34)) {
            numStart++
        }

        var numStr = ""
        for (i in numStart..json.size) {
            let c = json[i]
            if (c >= 48 && c <= 57) { // '0'-'9'
                numStr += Rune(UInt32(c)).toString()
            } else {
                break
            }
        }

        if (numStr.size > 0) {
            return Int64.parse(numStr)
        }
        return defaultValue
    }

    /**
     * 从JSON字符串中解析布尔值
     */
    private static func parseJsonBool(json: String, key: String, defaultValue: Bool): Bool {
        let keyPattern = "\"${key}\""
        let keyOpt = json.indexOf(keyPattern)
        let keyIdx: Int64 = match (keyOpt) {
            case Some(idx) => idx
            case None => -1
        }
        if (keyIdx < 0) {
            return defaultValue
        }

        let colonOpt = json.indexOf(":", keyIdx)
        let colonIdx: Int64 = match (colonOpt) {
            case Some(idx) => idx
            case None => -1
        }
        if (colonIdx < 0) {
            return defaultValue
        }

        var valStart = colonIdx + 1
        while (valStart < json.size && (json[valStart] == 32 || json[valStart] == 9)) {
            valStart++
        }

        if (valStart < json.size) {
            return json[valStart] == 116 // 't' 的ASCII码
        }
        return defaultValue
    }

    /**
     * 任务日志只清理 task_<id>.log / task_<id>.out，避免误删同目录的其他文件。
     */
    public static func matchTaskLogName(name: String): Bool {
        if (!name.startsWith("task_")) {
            return false
        }
        return name.endsWith(".log") || name.endsWith(".out")
    }

    /**
     * 系统日志只清理滚动归档 system-<日期>-<序号>.log；活动 system.log 永不删除。
     */
    public static func matchSystemLogArchiveName(name: String): Bool {
        return name.startsWith("system-") && name.endsWith(".log")
    }

    /**
     * 列举目录条目名。
     *
     * 优先用 std.fs 的 Directory.readFrom：它没有 rawdir FFI 的 8192 条上限，
     * 日志目录累积成千上万个 task_*.log 时仍能完整枚举——旧实现走 DirectoryScanner
     * 时，条目数超过上限会拿到空列表并静默报"删除 0 个"，是长期失效的主因。
     * 日志文件名是 ASCII，不存在 GBK 名毒化问题；readFrom 抛异常时回退到
     * DirectoryScanner（逐条容错解码），并把失败记为 error 而不是静默吞掉。
     */
    public static func listEntries(dirPath: String, result: CleanResult): Array<String> {
        try {
            let names = ArrayList<String>()
            for (info in Directory.readFrom(Path(dirPath))) {
                names.add(info.path.fileName.toString())
            }
            return names.toArray()
        } catch (e: Exception) {
            let fallback = TaskRunnerUtils.listDirectory(dirPath)
            if (fallback.size == 0) {
                result.errors.add("Failed to list ${dirPath}: ${e.message}")
            }
            return fallback
        }
    }

    /**
     * 按 mtime 清理目录中匹配 nameFilter 的过期文件。
     * 目录不存在时留下可见记录，而不是静默返回"成功、删除 0 个"。
     */
    public static func cleanLogDirectory(
        dirPath: String,
        maxAgeSeconds: Int64,
        dryRun: Bool,
        nameFilter: (String) -> Bool
    ): CleanResult {
        var result = CleanResult()

        if (dirPath.size == 0) {
            result.errors.add("Log directory is not configured; skipped")
            return result
        }
        if (!TaskRunnerUtils.directoryExists(dirPath)) {
            // 目录不存在多半是"还没写过日志"，不计为失败，但必须可见，
            // 避免再次出现"任务成功、日志却没删"却查不到原因的情况。
            result.errors.add("Log directory not found: ${dirPath}")
            return result
        }

        let currentTime = DateTime.now().toUnixTimeStamp().toSeconds()
        let entries = listEntries(dirPath, result)

        for (entry in entries) {
            if (!nameFilter(entry)) {
                continue
            }

            let fullPath = TaskRunnerUtils.joinPath(dirPath, entry)

            try {
                let fileInfo = FileInfo(Path(fullPath))
                if (fileInfo.isDirectory()) {
                    continue
                }

                let lastModified = fileInfo.lastModificationTime.toUnixTimeStamp().toSeconds()
                let ageSeconds = currentTime - lastModified

                if (ageSeconds > maxAgeSeconds) {
                    let size = fileInfo.size

                    if (dryRun) {
                        result.skippedCount += 1
                    } else {
                        if (TaskRunnerUtils.removeFile(fullPath)) {
                            result.deletedCount += 1
                            result.deletedSize += size
                        } else {
                            result.errors.add("Failed to remove file: ${fullPath}")
                        }
                    }
                }
            } catch (e: Exception) {
                result.errors.add("Error processing ${fullPath}: ${e.message}")
            }
        }

        return result
    }

    // Shared helpers live in TaskRunnerUtils.
}
