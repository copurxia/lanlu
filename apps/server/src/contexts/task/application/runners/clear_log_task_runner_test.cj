package lanlu.contexts.task.application.runners

import std.fs.*
import std.time.*

/**
 * ClearLogTaskRunner 关键逻辑的单元测试。
 *
 * 重点覆盖两类曾经导致"定时清理日志静默失效"的行为：
 * 1. 文件名过滤：只删 task_*.log / task_*.out 与 system-*.log 归档，
 *    绝不误删活动 system.log 或同目录其他文件；
 * 2. 大目录枚举：条目数超过 rawdir FFI 8192 上限时仍能完整清理
 *    （旧实现走 DirectoryScanner 会拿到空列表并静默报"删除 0 个"）。
 *
 * 说明：std.fs 未提供修改 mtime 的接口，因此用"阈值"驱动判定：
 * - maxAgeSeconds = -1：任何年龄都算过期（age >= 0 > -1），用于验证删除；
 * - maxAgeSeconds = 7 天：刚创建的文件不算过期，用于验证保留。
 */
@Test
func clearLogTaskNameFilterTest() {
    // 任务日志：只认 task_*.log / task_*.out
    @Assert(ClearLogTaskRunner.matchTaskLogName("task_1.log"))
    @Assert(ClearLogTaskRunner.matchTaskLogName("task_12345.out"))
    @Assert(!ClearLogTaskRunner.matchTaskLogName("system.log"))
    @Assert(!ClearLogTaskRunner.matchTaskLogName("notes.txt"))
    @Assert(!ClearLogTaskRunner.matchTaskLogName("task_1.log.bak"))
    @Assert(!ClearLogTaskRunner.matchTaskLogName("prefix_task_1.log"))

    // 系统日志：只认滚动归档 system-*.log，活动 system.log 不删
    @Assert(ClearLogTaskRunner.matchSystemLogArchiveName("system-2026-11-07-1.log"))
    @Assert(!ClearLogTaskRunner.matchSystemLogArchiveName("system.log"))
    @Assert(!ClearLogTaskRunner.matchSystemLogArchiveName("other-1.log"))
}

@Test
func clearLogTaskParseParametersTest() {
    // 缺省：7 天、非 dryRun、清理系统日志归档
    let (d1, dry1, sys1) = ClearLogTaskRunner.parseParameters("")
    @Expect(d1, 7)
    @Expect(dry1, false)
    @Expect(sys1, true)

    // JSON 形式：显式关闭系统日志清理
    let (d2, dry2, sys2) = ClearLogTaskRunner.parseParameters(
        "{\"maxAgeDays\":3,\"dryRun\":true,\"cleanSystemLog\":false}")
    @Expect(d2, 3)
    @Expect(dry2, true)
    @Expect(sys2, false)

    // 旧版默认参数（只有 maxAgeDays）也必须清理系统日志归档
    let (d3, _, sys3) = ClearLogTaskRunner.parseParameters("{\"maxAgeDays\":7}")
    @Expect(d3, 7)
    @Expect(sys3, true)

    // 简单形式
    let (d4, _, _) = ClearLogTaskRunner.parseParameters("maxAgeDays:5")
    @Expect(d4, 5)

    // 防御：保留期小于 1 天时提升为 1，避免删掉刚写出的日志
    let (d5, _, _) = ClearLogTaskRunner.parseParameters("{\"maxAgeDays\":0}")
    @Expect(d5, 1)
}

@Test
func clearLogTaskDeletesExpiredOnlyTest() {
    let root = "/tmp/lanlu_clear_log_test_expired"
    removeIfExists(root)
    Directory.create(Path(root), recursive: true)

    for (name in ["task_1.log", "task_1.out", "task_2.log"]) {
        writeFile("${root}/${name}", "old")
    }
    writeFile("${root}/keep.txt", "keep")

    // 阈值 -1：全部视为过期，只应删掉名称匹配的 3 个
    let result = ClearLogTaskRunner.cleanLogDirectory(root, -1, false, ClearLogTaskRunner.matchTaskLogName)

    @Expect(result.deletedCount, 3)
    @Expect(result.errors.size, 0)
    @Expect(exists(Path("${root}/keep.txt")))
    @Assert(!exists(Path("${root}/task_1.log")))
    @Assert(!exists(Path("${root}/task_2.log")))

    removeIfExists(root)
}

@Test
func clearLogTaskKeepsFreshFilesTest() {
    let root = "/tmp/lanlu_clear_log_test_fresh"
    removeIfExists(root)
    Directory.create(Path(root), recursive: true)
    writeFile("${root}/task_9.log", "new")

    // 阈值 7 天：刚创建的文件未过期，必须保留
    let result = ClearLogTaskRunner.cleanLogDirectory(root, 7 * 24 * 60 * 60, false, ClearLogTaskRunner.matchTaskLogName)

    @Expect(result.deletedCount, 0)
    @Expect(result.errors.size, 0)
    @Assert(exists(Path("${root}/task_9.log")))

    removeIfExists(root)
}

@Test
func clearLogTaskDryRunDoesNotDeleteTest() {
    let root = "/tmp/lanlu_clear_log_test_dryrun"
    removeIfExists(root)
    Directory.create(Path(root), recursive: true)
    writeFile("${root}/task_7.log", "x")

    let result = ClearLogTaskRunner.cleanLogDirectory(root, -1, true, ClearLogTaskRunner.matchTaskLogName)

    @Expect(result.deletedCount, 0)
    @Expect(result.skippedCount, 1)
    @Assert(exists(Path("${root}/task_7.log")))

    removeIfExists(root)
}

@Test
func clearLogTaskLargeDirectoryTest() {
    // 条目数超过 rawdir FFI 的 8192 上限：旧实现会静默清 0 个，这里必须全部清掉。
    let root = "/tmp/lanlu_clear_log_test_large"
    removeIfExists(root)
    Directory.create(Path(root), recursive: true)

    let total: Int64 = 8300
    for (i in 0..total) {
        writeFile("${root}/task_${i}.log", "x")
    }

    let result = ClearLogTaskRunner.cleanLogDirectory(root, -1, false, ClearLogTaskRunner.matchTaskLogName)

    @Expect(result.deletedCount, total)
    @Expect(result.errors.size, 0)

    var left: Int64 = 0
    for (_ in Directory.readFrom(Path(root))) {
        left += 1
    }
    @Expect(left, 0)

    removeIfExists(root)
}

@Test
func clearLogTaskMissingDirectoryIsVisibleTest() {
    // 目录不存在不能被当作"成功、删除 0 个"，必须留下可见错误。
    let result = ClearLogTaskRunner.cleanLogDirectory("/tmp/lanlu_clear_log_test_missing_dir_xyz", 7 * 24 * 60 * 60,
        false, ClearLogTaskRunner.matchTaskLogName)
    @Expect(result.deletedCount, 0)
    @Assert(result.errors.size > 0)
}

@Test
func clearLogTaskKeepsActiveSystemLogTest() {
    let root = "/tmp/lanlu_clear_log_test_system"
    removeIfExists(root)
    Directory.create(Path(root), recursive: true)
    writeFile("${root}/system.log", "active")
    writeFile("${root}/system-2026-11-07-1.log", "archive")

    let result = ClearLogTaskRunner.cleanLogDirectory(root, -1, false, ClearLogTaskRunner.matchSystemLogArchiveName)

    @Expect(result.deletedCount, 1)
    @Expect(result.errors.size, 0)
    @Assert(!exists(Path("${root}/system-2026-11-07-1.log")))
    @Assert(exists(Path("${root}/system.log"))) // 活动日志永不删除

    removeIfExists(root)
}

@Test
func directoryHelpersTreatEmptyPathAsMissingTest() {
    @Assert(!TaskRunnerUtils.directoryExists(""))
    @Assert(!TaskRunnerUtils.directoryExists("   "))
    @Assert(!TaskRunnerUtils.fileExists(""))
    @Assert(!TaskRunnerUtils.fileExists("   "))
}

// ---- 测试辅助 ----

private func removeIfExists(path: String): Unit {
    if (exists(Path(path))) {
        try {
            remove(Path(path), recursive: true)
        } catch (_: Exception) {}
    }
}

private func writeFile(path: String, content: String): Unit {
    let f = File(path, Write)
    try {
        f.write(content.toArray())
        f.flush()
    } finally {
        try {
            f.close()
        } catch (_: Exception) {}
    }
}
