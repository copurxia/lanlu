package lanlu.contexts.task.application.runners

import std.convert.*
import stdx.log.*
import std.io.{ByteBuffer, readToEnd}
import stdx.encoding.json.stream.*
import lanlu.contexts.task.domain.*
import lanlu.contexts.task.infrastructure.persistence.*
import lanlu.shared.utils.*
import lanlu.shared.utils.VolumeArchiveUtils
import lanlu.contexts.archive.infrastructure.persistence.*
import lanlu.contexts.category.infrastructure.persistence.*
import lanlu.infrastructure.archivehandler.*

/**
 * 扫描单个分类任务运行器
 * 负责扫描一个具体分类的目录并创建 scan_archive 子任务
 */
public class ScanSingleCategoryTaskRunner {
    private static let notifyBatchSize: Int32 = 50
    private static let folderScanCacheTtlSeconds: Int64 = 3600

    private static func summaryJsonString(created: Int64, total: Int64): String {
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("success").writeValue(1)
        w.writeName("created").writeValue(created)
        w.writeName("total").writeValue(total)
        w.endObject()
        w.flush()
        return String.fromUtf8(readToEnd(out))
    }

    public static func run(taskId: Int64, parameters: String, context: TaskRunnerContext): Unit {
        let logger = getLogger("scan_single_category")
        TaskIO.appendLog(taskId, "scan_single_category task started")
        TaskIO.appendLog(taskId, "Task parameters: ${parameters}")

        try {
            let (catidParam, triggerSourceParam, childPriorityParam) = parseParameters(parameters)
            if (catidParam.size == 0) {
                let errorMsg = "category_id is required"
                TaskIO.appendLog(taskId, "ERROR: ${errorMsg}")
                TaskRunnerOutput.fail(taskId, errorMsg)
                return
            }

            // 获取分类信息
            var scanPath = ""
            var categoryName = ""
            match (CategoryDao.getCategoryById(catidParam)) {
                case Some(cat) =>
                    scanPath = cat.scanPath
                    categoryName = cat.name
                    TaskIO.appendLog(taskId, "Got category: ${cat.name} -> ${scanPath}")
                case None =>
                    let errorMsg = "Category not found: ${catidParam}"
                    TaskIO.appendLog(taskId, "ERROR: ${errorMsg}")
                    TaskRunnerOutput.fail(taskId, errorMsg)
                    return
            }

            let triggerSource = if (triggerSourceParam.size > 0) { triggerSourceParam } else { "manual" }
            let childPriority = if (childPriorityParam > 0) { childPriorityParam } else { 30i32 }
            let categoryInternalId = CategoryDao.getInternalId(catidParam)
            if (categoryInternalId <= 0) {
                let errorMsg = "Category not found: ${catidParam}"
                TaskIO.appendLog(taskId, "ERROR: ${errorMsg}")
                TaskRunnerOutput.fail(taskId, errorMsg)
                return
            }
            let groupId = "scan_single_category:${taskId}"

            TaskIO.appendLog(taskId, "Parsed parameters: scanPath=${scanPath}, triggerSource=${triggerSource}, childPriority=${childPriority}, categoryId=${categoryInternalId.toString()}")
            TaskModel.updateTaskProgress(taskId, 10, "Scanning directory ${scanPath}")

            TaskIO.appendLog(taskId, "Starting directory scan with streaming task submission...")

            // 使用流式遍历，发现即提交
            var total: Int64 = 0
            var created: Int64 = 0
            let scanContext = ScanContext(groupId, triggerSource, childPriority, categoryInternalId, scanPath, context.notifyTaskAvailable, context.kvStore)
            let (scannedTotal, createdCount) = scanDirectoryRecursive(scanPath, scanContext)
            total = scannedTotal
            created = createdCount
            flushPendingNotifications(scanContext)

            let summary = summaryJsonString(created, total)
            TaskIO.appendLog(taskId, "Task creation completed: created=${created}, total=${total}")
            TaskModel.updateTaskProgress(taskId, 100, "Created ${created} scan_archive tasks")
            TaskModel.completeTask(taskId, summary)
            TaskIO.writeOutput(taskId, summary)
            TaskIO.appendLog(taskId, "scan_single_category task completed: created=${created}, total=${total}")

            // After scan completes, submit a category cover generation task if new tasks were created.
            if (created > 0) {
                let coverTaskId = submitCategoryCoverTask(catidParam, categoryName, triggerSource, context.notifyTaskAvailable)
                if (coverTaskId > 0) {
                    TaskIO.appendLog(taskId, "Submitted generate_category_cover task: ${coverTaskId}")
                } else if (coverTaskId < 0) {
                    TaskIO.appendLog(taskId, "Skipped generate_category_cover because an active task already exists")
                } else {
                    TaskIO.appendLog(taskId, "WARN: failed to submit generate_category_cover task")
                }
            } else {
                TaskIO.appendLog(taskId, "No new archives; skip generate_category_cover task")
            }
        } catch (e: Exception) {
            let errorMsg = "Unexpected error: ${e.message}"
            logger.error(errorMsg, ("exception", e.message), ("stack", e.toString()))
            TaskIO.appendLog(taskId, "FATAL ERROR: ${errorMsg}")
            TaskIO.appendLog(taskId, "Stack trace: ${e.toString()}")
            TaskRunnerOutput.fail(taskId, errorMsg)
        }
    }

    /**
     * 递归扫描目录，发现路径立即提交任务
     * 返回 (扫描总数, 创建任务数)
     */
    private static func scanDirectoryRecursive(dirPath: String, ctx: ScanContext): (Int64, Int64) {
        let logger = getLogger("scan_single_category")
        var total: Int64 = 0
        var created: Int64 = 0

        if (!DirectoryScanner.directoryExists(dirPath)) {
            logger.warn("Directory does not exist: ${dirPath}")
            return (total, created)
        }

        // 入口规范化：非 UTF-8（GBK/GB18030）文件名在此改名落盘，
        // 避免单条坏名让整个目录扫不出来；幂等，二次扫描零动作。
        let normalized = DirectoryScanner.normalizeDirectoryEntryNames(dirPath)
        if (normalized.size > 0) {
            logger.info("scan: normalized ${normalized.size} non-UTF-8 name(s) in ${dirPath}")
        }

        let entries = DirectoryScanner.listDirectory(dirPath)

        // Optimization: if FolderHandler recognizes the current directory as a folder archive,
        // enqueue it directly and stop descending. Special directories stay centralized there.
        if (dirPath != ctx.basePath && FolderHandler.canHandleDirectoryEntries(dirPath, entries)) {
            total = Int64(entries.size)
            let folderEntries = FolderHandler().listEntries(dirPath)
            let mediaCount = FolderHandler.countMediaEntries(folderEntries)
            let coverEntry = FolderHandler.selectFirstCoverEntry(folderEntries)
            let folderScanKey = cacheFolderArchiveScan(dirPath, folderEntries, mediaCount, coverEntry, ctx)
            if (enqueueScanArchiveTask(dirPath, ctx, folderScanKey: folderScanKey, coverEntry: coverEntry)) {
                created = 1
            }
            return (total, created)
        }

        for (entry in entries) {
            try {
                let fullPath = DirectoryScanner.joinPath(dirPath, entry)
                total++

                if (DirectoryScanner.isDirectory(fullPath)) {
                    // Blu-ray structure directories are implementation details of the parent archive.
                    // Stop descending here so scanner policy stays centralized and does not create
                    // more and more special cases for deep internal folders.
                    if (FolderHandler.isAllowedStructureDirectoryName(entry)) {
                        continue
                    }

                    // Directory handling is done by recursion; folder archives are detected in the callee.
                    let (subTotal, subCreated) = scanDirectoryRecursive(fullPath, ctx)
                    total += subTotal
                    created += subCreated
                } else {
                    // Only files can be handled here (pdf/epub/archive files).

                    // 分卷跟随分片跳过
                    if (VolumeArchiveUtils.isVolumeFollower(fullPath)) {
                        continue
                    }

                    if (enqueueScanArchiveTask(fullPath, ctx)) {
                        created++
                    }
                }
            } catch (e: Exception) {
                logger.warn("Failed to process entry '${entry}' in ${dirPath}: ${e.message}, skipping")
            }
        }

        return (total, created)
    }

    private static func cacheFolderArchiveScan(filePath: String, entries: Array<String>, mediaCount: Int32, coverEntry: String, ctx: ScanContext): String {
        let relativePath = ArchiveUtils.calculateRelativePath(filePath, ctx.basePath)
        let fileName = ArchiveUtils.getFullFileName(filePath)
        let cacheKey = "folder_scan:${ctx.categoryId}:${relativePath}:${fileName}"

        try {
            let out = ByteBuffer()
            let w = JsonWriter(out)
            w.startObject()
            w.writeName("archive_path").writeValue(filePath)
            w.writeName("relative_path").writeValue(relativePath)
            w.writeName("filename").writeValue(fileName)
            w.writeName("media_count").writeValue(mediaCount)
            w.writeName("cover_entry").writeValue(coverEntry)
            w.writeName("entries")
            w.startArray()
            for (entry in entries) {
                w.writeValue(entry)
            }
            w.endArray()
            w.endObject()
            w.flush()
            let payload = String.fromUtf8(readToEnd(out))
            if (ctx.kvStore.set(ctx.groupId, cacheKey, payload, folderScanCacheTtlSeconds)) {
                return cacheKey
            }
        } catch (_: Exception) {}

        return ""
    }

    private static func enqueueScanArchiveTask(filePath: String, ctx: ScanContext, folderScanKey!: String = "", coverEntry!: String = ""): Bool {
        // 首先检查是否有处理器能处理该文件，如果没有则直接跳过
        let factory = ArchiveHandlerFactory.getInstance()
        let handlerOpt = factory.getHandlerByPath(filePath)
        let archiveType = match (handlerOpt) {
            case None =>
                getLogger("scan_single_category").debug("No handler can handle this path, skipping: ${filePath}")
                return false
            case Some(handler) => handler.getType()
        }

        // 检测是否为分卷归档并获取分卷信息
        let volumeInfo = VolumeArchiveUtils.detectVolume(filePath)
        let archivePath = match (volumeInfo) {
            case Some(info) =>
                if (info.entryPath.size > 0) { info.entryPath } else { filePath }
            case None => filePath
        }

        let relativePath = ArchiveUtils.calculateRelativePath(archivePath, ctx.basePath)
        let fileName = ArchiveUtils.getFullFileName(archivePath)

        // 分卷归档使用归一化显示名；普通文件维持原逻辑
        let lookupFileName = match (volumeInfo) {
            case Some(info) =>
                if (info.displayName.size > 0) {
                    // Try finding by normalized name first, fallback to raw filename
                    let normalizedName = info.displayName
                    let ext = ArchiveUtils.getFileExtension(archivePath)
                    let lookupName = if (ext.size > 0) { "${normalizedName}.${ext}" } else { normalizedName }
                    lookupName
                } else {
                    fileName
                }
            case None => fileName
        }

        let existingArchive = ArchiveDao.getByCategoryPathAndFilename(ctx.categoryId, relativePath, lookupFileName)
        match (existingArchive) {
            case Some(archive) =>
                // 档案已存在
                // 跳过条件必须是「thumbhash 与封面关联都在」：只有 thumbhash 而没有封面关联
                // 是历史上封面关联静默失败留下的半成品状态，重扫必须能把它救回来。
                if (archive.thumbhash.size > 0 && archive.cover_asset_id > 0) {
                    getLogger("scan_single_category").debug("Archive already exists with thumbnail and cover link, skipping: ${archivePath}")
                    TaskMetrics.incCounter("scan_skip_total{reason=has_thumbhash_and_cover}")
                    return false
                }
                if (archive.thumbhash.size > 0) {
                    // 观测：thumbhash 有但封面关联缺失——正是需要自愈的半成品
                    TaskMetrics.incCounter("scan_skip_total{reason=has_thumbhash_without_cover}")
                    getLogger("scan_single_category").warn(
                        "Archive has thumbhash but no cover link; resubmitting thumbnail task",
                        ("archive_id", archive.id.toString()),
                        ("archive_path", archivePath)
                    )
                }

                let resolvedCoverEntry = resolveThumbnailCoverEntry(archivePath, archiveType, coverEntry)
                if (shouldSubmitThumbnailTask(archiveType, resolvedCoverEntry, archive.cover_asset_id)) {
                    getLogger("scan_single_category").debug("Archive exists but no thumbnail, submitting thumbnail task: ${archivePath}")
                    return submitThumbnailTaskDirectly(archivePath, archive.id, archiveType, ctx, resolvedCoverEntry)
                }
                getLogger("scan_single_category").debug("Archive exists but no local cover candidate is available, creating scan_archive task: ${archivePath}")
            case None =>
                getLogger("scan_single_category").debug("Archive not found, creating scan_archive task: ${archivePath}")
        }

        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("archive_path").writeValue(archivePath)
        w.writeName("category_id").writeValue(ctx.categoryId)
        w.writeName("archive_type").writeValue(archiveType)
        if (folderScanKey.size > 0) {
            w.writeName("folder_scan_key").writeValue(folderScanKey)
        }
        // 传递分卷信息到 scan_archive 任务
        match (volumeInfo) {
            case Some(info) =>
                w.writeName("volume_pattern").writeValue(volumePatternToString(info.pattern))
                w.writeName("volume_display_name").writeValue(info.displayName)
                w.writeName("volume_total_size").writeValue(info.totalSize)
                w.writeName("volume_underlying_format").writeValue(info.underlyingFormat)
                w.writeName("volume_parts")
                w.startArray()
                for (part in info.parts) {
                    w.writeValue(part)
                }
                w.endArray()
            case None => ()
        }
        w.endObject()
        w.flush()
        let params = String.fromUtf8(readToEnd(out))
        let childTask = TaskModel.createTaskWithOptions("扫描档案", "scan_archive", params, ctx.priority, ctx.groupId, ctx.triggerSource)
        if (childTask.id > 0) {
            notifyTaskEnqueued(ctx)
            return true
        }
        return false
    }

    private static func volumePatternToString(pattern: VolumePattern): String {
        match (pattern) {
            case VolumePattern.BinarySlice => return "binary_slice"
            case VolumePattern.SplitZip => return "split_zip"
            case VolumePattern.RarVolume => return "rar_volume"
            case VolumePattern.NotVolume => return ""
        }
    }

    private static func notifyTaskEnqueued(ctx: ScanContext): Unit {
        ctx.enqueuedSinceNotify += 1
        if (ctx.enqueuedSinceNotify >= notifyBatchSize) {
            ctx.notifier()
            ctx.enqueuedSinceNotify = 0
        }
    }

    private static func flushPendingNotifications(ctx: ScanContext): Unit {
        if (ctx.enqueuedSinceNotify > 0) {
            ctx.notifier()
            ctx.enqueuedSinceNotify = 0
        }
    }

    private static func parseParameters(parameters: String): (String, String, Int32) {
        let trimmed = parameters.trimAscii()
        if (trimmed.size == 0) {
            return ("", "", 30)
        }
        var catid: String = ""
        var triggerSource: String = ""
        var childPriority: Int32 = 30
        try {
            if (trimmed.startsWith("{") && trimmed.endsWith("}")) {
                let content = trimmed[1..trimmed.size - 2]
                let pairs = content.split(",")
                for (pair in pairs) {
                    let kv = pair.split(":")
                    if (kv.size == 2) {
                        let key = kv[0].trimAscii().replace("\"", "")
                        let value = kv[1].trimAscii().replace("\"", "")
                        match (key) {
                            case "category_id" => catid = value
                            case "trigger_source" => triggerSource = value
                            case "child_priority" =>
                                childPriority = try {
                                    Int32.parse(value)
                                } catch (_) {
                                    30
                                }
                            case _ => ()
                        }
                    }
                }
            }
        } catch (_: Exception) {}
        return (catid, triggerSource, childPriority)
    }

    /**
     * 直接提交缩略图生成任务（用于已存在但缺少缩略图的档案）
     */
    private static func shouldSubmitThumbnailTask(archiveType: String, coverEntry: String, existingCoverAssetId: Int64): Bool {
        if (archiveType.trimAscii() != "folder") {
            return true
        }
        if (coverEntry.trimAscii().size > 0) {
            return true
        }
        return existingCoverAssetId > 0
    }

    private static func resolveThumbnailCoverEntry(filePath: String, archiveType: String, coverEntry: String): String {
        let preferred = coverEntry.trimAscii()
        if (archiveType.trimAscii() != "folder" || preferred.size > 0) {
            return preferred
        }

        try {
            let handler = ArchiveHandlerFactory.getInstance().getHandlerByType(archiveType)
            let (entry, _) = handler.getFirstCoverEntry(filePath)
            return entry.trimAscii()
        } catch (_: Exception) {
            return ""
        }
    }

    private static func submitThumbnailTaskDirectly(filePath: String, archiveId: String, archiveType: String, ctx: ScanContext, coverEntry: String): Bool {
        try {
            let activeKey = "generate_thumbnail:archive:${archiveId}"
            if (TaskDao.existsActiveTaskByActiveKey(activeKey)) {
                getLogger("scan_single_category").debug("Skipped generate_thumbnail because an active task already exists", ("archive_id", archiveId))
                return true
            }
            let out = ByteBuffer()
            let w = JsonWriter(out)
            w.startObject()
            w.writeName("archive_path").writeValue(filePath)
            w.writeName("archive_id").writeValue(archiveId)
            w.writeName("type").writeValue(archiveType)
            if (coverEntry.size > 0) {
                w.writeName("cover_entry").writeValue(coverEntry)
            }
            w.endObject()
            w.flush()
            let parameters = String.fromUtf8(readToEnd(out))
            let task = TaskModel.createTaskWithOptions(
                "生成封面",
                "generate_thumbnail",
                parameters,
                10i32,
                archiveId,
                "scan_single_category",
                activeKey: activeKey
            )

            if (task.id > 0) {
                notifyTaskEnqueued(ctx)
                getLogger("scan_single_category").debug("Submitted thumbnail generation task for existing archive")
                return true
            } else {
                getLogger("scan_single_category").error("Failed to submit thumbnail generation task")
                return false
            }
        } catch (e: Exception) {
            getLogger("scan_single_category").error("Exception submitting thumbnail task")
            return false
        }
    }

    private static func submitCategoryCoverTask(catid: String, categoryName: String, triggerSource: String, notifier: TaskNotifier): Int64 {
        if (catid.trimAscii().size == 0) { return 0 }
        let groupId = "category_cover:${catid}"
        if (TaskDao.existsActiveTaskByTypeAndGroupId("generate_category_cover", groupId)) {
            return -1
        }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("category_id").writeValue(catid)
        w.endObject()
        w.flush()
        let params = String.fromUtf8(readToEnd(out))
        let taskName = if (categoryName.trimAscii().size > 0) { "生成分类封面: ${categoryName}" } else { "生成分类封面" }
        let task = TaskModel.createTaskWithOptions(
            taskName,
            "generate_category_cover",
            params,
            40i32,
            groupId,
            triggerSource
        )
        if (task.id > 0) {
            notifier()
        }
        return task.id
    }

}

/**
 * 扫描上下文，用于传递参数到递归函数
 */
class ScanContext {
    public let groupId: String
    public let triggerSource: String
    public let priority: Int32
    public let categoryId: Int64
    public let basePath: String
    public let notifier: TaskNotifier
    public let kvStore: TaskKVStore
    public var enqueuedSinceNotify: Int32 = 0

    public init(groupId: String, triggerSource: String, priority: Int32, categoryId: Int64, basePath: String, notifier: TaskNotifier, kvStore: TaskKVStore) {
        this.groupId = groupId
        this.triggerSource = triggerSource
        this.priority = priority
        this.categoryId = categoryId
        this.basePath = basePath
        this.notifier = notifier
        this.kvStore = kvStore
    }
}
