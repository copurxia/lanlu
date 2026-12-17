package lanlu.contexts.asset.interfaces.http

import ignite.*
import stdx.net.http.HttpStatusCode
import std.fs.*
import std.time.*
import std.convert.*
import std.io.*
import std.io.{ByteBuffer, readToEnd}
import stdx.crypto.digest.*
import stdx.encoding.hex.*
import stdx.encoding.json.stream.*
import stdx.log.*
import lanlu.contexts.task.*
import lanlu.contexts.task.domain.*
import lanlu.contexts.task.infrastructure.persistence.*
import lanlu.contexts.task.application.*
import lanlu.contexts.category.infrastructure.persistence.*
import lanlu.contexts.tag.infrastructure.persistence.*
import lanlu.contexts.user.infrastructure.persistence.*
import lanlu.contexts.plugin.infrastructure.persistence.*
import lanlu.infrastructure.kv.*
import lanlu.shared.utils.*
import lanlu.shared.views.*

private class InitPayload {
    public var filename: String = ""
    public var categoryId: String = ""
    public var targetType: String = "archive"
    public var targetId: String = ""
    public var overwrite: Bool = false
    public var fileSize: Int64 = 0
    public var chunkSize: Int64 = 0
    public var totalChunks: Int64 = 0
    public var contentType: String = ""
    public var fileChecksum: String = ""
}

private class ChunkWriteOutcome {
    public var bytesWritten: Int64 = 0
    public var exceeded: Bool = false
    public var sha256Hex: String = ""

    public init() {}
}

/**
 * 统一 Asset 分片上传控制器
 * 所有上传请求统一进入该控制器，由任务链处理业务消费。
 */
public class AssetUploadController {
    private static let CACHE_DIR = "./data/cache"
    private static let UPLOAD_PART_FILE = "final.part"
    private static let UPLOAD_IDLE_TIMEOUT_SECONDS: Int32 = 600
    private static let UPLOAD_KV_TTL_SECONDS: Int64 = 86400
    private static let MAX_UPLOAD_CHUNK_SIZE: Int64 = 10 * 1024 * 1024
    // 惰性超时延长：距上次 DB 写超过此秒数时才执行 extendTaskTimeout
    private static let TIMEOUT_EXTEND_INTERVAL_SECONDS: Int64 = 60

    /**
     * POST /api/assets/upload/init
     */
    public static func initUpload(ctx: Ctx, userId: Int64): Unit {
        if (userId <= 0) {
            ctx.status(HttpStatusCode.STATUS_UNAUTHORIZED)
            ResponseView.errorJson(ctx, "unauthorized", 401)
            return
        }

        try {
            let requestBody = ctx.bodyString()

            let payload = parseInitJson(requestBody)
            var filename = payload.filename
            var categoryId = payload.categoryId
            var targetType = payload.targetType
            var targetId = payload.targetId
            let overwrite = payload.overwrite
            let fileSize = payload.fileSize
            let chunkSize = payload.chunkSize
            let totalChunks = payload.totalChunks
            let contentType = payload.contentType

            // 与 S3 CompleteMultipartUpload 一致：客户端声明的整文件校验和必须在服务端真正校验。
            // 仅接受 SHA-256（裸 64 位 hex 或 sha256:<hex>），避免接受任意伪造字符串。
            var checksumAlgorithm = ""
            var checksumHex = ""
            let rawChecksum = payload.fileChecksum.trimAscii()
            if (rawChecksum.size > 0) {
                checksumHex = normalizeSha256Checksum(rawChecksum)
                if (checksumHex.size == 0) {
                    ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                    ResponseView.errorJson(ctx, "invalid file_checksum: expected SHA-256 hex (64 chars)", 400)
                    return
                }
                checksumAlgorithm = "sha256"
            }

            targetType = normalizeTargetType(targetType)
            if (!isSupportedTargetType(targetType)) {
                ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                ResponseView.errorJson(ctx, "unsupported target_type", 400)
                return
            }

            // 逐字段校验：合并成一句 "invalid upload meta" 会让调用方不知道缺哪个字段。
            if (fileSize <= 0) {
                ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                ResponseView.errorJson(ctx, "filesize must be greater than 0", 400)
                return
            }
            if (chunkSize <= 0) {
                ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                ResponseView.errorJson(ctx, "chunk_size must be greater than 0", 400)
                return
            }
            if (totalChunks <= 0) {
                ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                ResponseView.errorJson(ctx, "total_chunks must be greater than 0", 400)
                return
            }
            if (chunkSize > MAX_UPLOAD_CHUNK_SIZE) {
                ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                ResponseView.errorJson(ctx, "chunk_size exceeds 10MB", 400)
                return
            }
            let expectedTotalChunks = (fileSize + chunkSize - 1) / chunkSize
            if (totalChunks != expectedTotalChunks) {
                ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                ResponseView.errorJson(
                    ctx,
                    "total_chunks mismatch: expected ${expectedTotalChunks.toString()} for filesize/chunk_size",
                    400
                )
                return
            }

            if (filename.trimAscii().size == 0) {
                ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                ResponseView.errorJson(ctx, "filename is required", 400)
                return
            }

            if (!validateInitTarget(ctx, userId, targetType, targetId, categoryId, filename, overwrite)) {
                return
            }

            let taskName = resolveTaskName(targetType)
            let taskParams = buildInitTaskParameters(
                filename,
                fileSize,
                chunkSize,
                totalChunks,
                categoryId,
                targetType,
                targetId,
                overwrite,
                userId,
                contentType,
                checksumAlgorithm,
                checksumHex
            )

            let task = TaskModel.createTaskWithOptions(
                taskName,
                "asset_upload",
                taskParams,
                10,
                "",
                "manual"
            )

            if (task.id == 0) {
                ctx.status(HttpStatusCode.STATUS_INTERNAL_SERVER_ERROR)
                ResponseView.errorJson(ctx, "创建任务失败", 500)
                return
            }

            TaskPoolService.getInstance().notifyTaskAvailable()

            createTempDirectories()
            let uploadDir = Path("${CACHE_DIR}/task/${task.id}")
            if (!exists(uploadDir)) {
                Directory.create(uploadDir, recursive: true)
            }

            try {
                let partPath = Path("${uploadDir.toString()}/${UPLOAD_PART_FILE}")
                if (!exists(partPath)) {
                    let partFile = File(partPath, Write)
                    try {
                        partFile.flush()
                    } finally {
                        try { partFile.close() } catch (_: Exception) {}
                    }
                }
            } catch (e: Exception) {
                getLogger("asset_upload").warn("初始化上传文件失败", ("taskId", task.id.toString()), ("error", e.message))
            }

            let kvGroupId = "asset_upload:${task.id}"
            let kvStore = TaskKVService.getStore()
            kvStore.deleteGroup(kvGroupId)
            let initKeys = ["filesize", "chunk_size", "total_chunks", "uploaded_count", "written_offset", "last_reported_progress", "last_timeout_extend_ts", "file_checksum", "checksum_algorithm"]
            let initValues = [fileSize.toString(), chunkSize.toString(), totalChunks.toString(), "0", "0", "0", "0", checksumHex, checksumAlgorithm]
            let initOk = kvStore.setMulti(kvGroupId, initKeys, initValues, UPLOAD_KV_TTL_SECONDS)
            let uploadLogger = getLogger("asset_upload")
            uploadLogger.debug(
                "[DBG] initUpload KV set results",
                ("taskId", task.id.toString()),
                ("init_ok", initOk.toString()),
                ("key_count", initKeys.size.toString())
            )

            let initJson = buildUploadInitJson(
                task.id,
                fileSize,
                chunkSize,
                totalChunks,
                checksumAlgorithm,
                checksumHex
            )
            ResponseView.successJson(ctx, initJson, "ok")
        } catch (e: Exception) {
            ctx.status(HttpStatusCode.STATUS_INTERNAL_SERVER_ERROR)
            ResponseView.errorJson(ctx, e.message, 500)
        }
    }

    /**
     * PUT /api/assets/upload/chunk
     */
    public static func uploadChunk(ctx: Ctx, userId: Int64): Unit {
        try {
            if (userId <= 0) {
                ctx.status(HttpStatusCode.STATUS_UNAUTHORIZED)
                ResponseView.errorJson(ctx, "unauthorized", 401)
                return
            }
            let chunkLogger = getLogger("asset_upload")
            let taskIdStr = ctx.query("taskId") ?? ""
            let chunkIndexStr = ctx.query("chunkIndex") ?? ""
            let totalChunksStr = ctx.query("totalChunks") ?? ""

            chunkLogger.debug(
                "[DBG] uploadChunk controller entered",
                ("taskId", taskIdStr),
                ("chunkIndex", chunkIndexStr),
                ("totalChunksQuery", totalChunksStr),
                ("contentType", ctx.header("Content-Type") ?? ""),
                ("contentLength", ctx.header("Content-Length") ?? ""),
                ("transferEncoding", ctx.header("Transfer-Encoding") ?? "")
            )

            if (taskIdStr.size == 0 || chunkIndexStr.size == 0 || totalChunksStr.size == 0) {
                chunkLogger.warn(
                    "[DBG] uploadChunk missing required params",
                    ("taskId", taskIdStr),
                    ("chunkIndex", chunkIndexStr),
                    ("totalChunksQuery", totalChunksStr)
                )
                ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                ResponseView.errorJson(ctx, "Missing required parameters: taskId, chunkIndex, totalChunks", 400)
                return
            }

            let chunkIndex = try {
                Int64.parse(chunkIndexStr)
            } catch (_: Exception) {
                ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                ResponseView.errorJson(ctx, "Invalid chunkIndex", 400)
                return
            }
            let totalChunksFromQuery = try {
                Int64.parse(totalChunksStr)
            } catch (_: Exception) {
                ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                ResponseView.errorJson(ctx, "Invalid totalChunks", 400)
                return
            }
            let taskIdInt = try {
                Int64.parse(taskIdStr)
            } catch (_: Exception) {
                chunkLogger.warn(
                    "[DBG] uploadChunk invalid taskId",
                    ("taskId", taskIdStr),
                    ("chunkIndex", chunkIndexStr)
                )
                ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                ResponseView.errorJson(ctx, "Invalid taskId", 400)
                return
            }

            chunkLogger.debug(
                "[DBG] uploadChunk parsed query",
                ("taskId", taskIdStr),
                ("taskIdInt", taskIdInt.toString()),
                ("chunkIndex", chunkIndex.toString()),
                ("totalChunksQuery", totalChunksFromQuery.toString())
            )

            let task = TaskDao.getTaskDataById(taskIdInt)
            chunkLogger.debug(
                "[DBG] uploadChunk task lookup",
                ("taskId", taskIdStr),
                ("resolvedTaskId", task.id.toString()),
                ("status", task.status),
                ("taskType", task.taskType)
            )
            if (task.id == 0) {
                chunkLogger.warn(
                    "[DBG] uploadChunk task not found",
                    ("taskId", taskIdStr),
                    ("chunkIndex", chunkIndexStr)
                )
                ctx.status(HttpStatusCode.STATUS_NOT_FOUND)
                ResponseView.errorJson(ctx, "Task not found", 404)
                return
            }
            if (!canManageUploadTask(userId, task)) {
                chunkLogger.warn(
                    "uploadChunk forbidden: task not owned by actor",
                    ("taskId", taskIdStr),
                    ("actor", userId.toString())
                )
                ctx.status(HttpStatusCode.STATUS_FORBIDDEN)
                ResponseView.errorJson(ctx, "无权操作该上传任务", 403)
                return
            }
            if (task.taskType != "asset_upload") {
                ctx.status(HttpStatusCode.STATUS_NOT_FOUND)
                ResponseView.errorJson(ctx, "Upload task not found", 404)
                return
            }
            if (task.status == "pending") {
                chunkLogger.warn(
                    "[DBG] uploadChunk task pending",
                    ("taskId", taskIdStr),
                    ("chunkIndex", chunkIndexStr)
                )
                ctx.setHeader("Retry-After", "1")
                ctx.status(HttpStatusCode.STATUS_CONFLICT)
                ResponseView.json(ctx, ApiResponse<JsonRaw>(
                    409,
                    "任务正在排队，请等待调度",
                    Some(JsonRaw(buildTaskStatusJson(task.id, "pending", 1)))
                ))
                return
            }
            if (task.status != "running") {
                chunkLogger.warn(
                    "[DBG] uploadChunk task not running",
                    ("taskId", taskIdStr),
                    ("chunkIndex", chunkIndexStr),
                    ("status", task.status)
                )
                ctx.status(HttpStatusCode.STATUS_CONFLICT)
                ResponseView.json(ctx, ApiResponse<JsonRaw>(
                    409,
                    "任务状态异常: ${task.status}",
                    Some(JsonRaw(buildTaskStatusJson(task.id, task.status, 0)))
                ))
                return
            }

            let uploadDir = Path("${CACHE_DIR}/task/${taskIdStr}")
            if (!exists(uploadDir)) {
                chunkLogger.warn(
                    "[DBG] uploadChunk dir missing",
                    ("taskId", taskIdStr),
                    ("chunkIndex", chunkIndexStr),
                    ("dir", uploadDir.toString())
                )
                ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                ResponseView.errorJson(ctx, "Upload directory not found for taskId ${taskIdStr}", 400)
                return
            }

            let kvGroupId = "asset_upload:${taskIdStr}"
            let kvStore = TaskKVService.getStore()
            
            // 优化：批量读取KV，6次独立读 → 1次批量读
            let metaKeys = ["filesize", "chunk_size", "total_chunks", "uploaded_count", "written_offset", "last_reported_progress", "last_timeout_extend_ts", "file_checksum", "checksum_algorithm"]
            chunkLogger.debug(
                "[DBG] uploadChunk before getMulti",
                ("taskId", taskIdStr),
                ("chunkIndex", chunkIndexStr),
                ("kvGroupId", kvGroupId),
                ("metaKeyCount", metaKeys.size.toString())
            )
            let metaValues = kvStore.getMulti(kvGroupId, metaKeys)
            chunkLogger.debug(
                "[DBG] uploadChunk after getMulti",
                ("taskId", taskIdStr),
                ("chunkIndex", chunkIndexStr),
                ("metaValuesSize", metaValues.size.toString())
            )
            chunkLogger.debug(
                "[DBG] uploadChunk getMulti",
                ("taskId", taskIdStr),
                ("chunkIndex", chunkIndexStr),
                ("metaValuesSize", metaValues.size.toString()),
                ("filesize", if (metaValues.size > 0) { match (metaValues[0]) { case Some(v) => v; case None => "None" } } else { "N/A" }),
                ("chunk_size", if (metaValues.size > 1) { match (metaValues[1]) { case Some(v) => v; case None => "None" } } else { "N/A" }),
                ("total_chunks", if (metaValues.size > 2) { match (metaValues[2]) { case Some(v) => v; case None => "None" } } else { "N/A" }),
                ("uploaded_count", if (metaValues.size > 3) { match (metaValues[3]) { case Some(v) => v; case None => "None" } } else { "N/A" }),
                ("written_offset", if (metaValues.size > 4) { match (metaValues[4]) { case Some(v) => v; case None => "None" } } else { "N/A" })
            )

            var fileSize: Int64 = parseMetaInt(metaValues, 0)
            var chunkSize: Int64 = parseMetaInt(metaValues, 1)
            var totalChunks: Int64 = parseMetaInt(metaValues, 2)
            var uploadedCount: Int64 = parseMetaInt(metaValues, 3)
            var currentOffset: Int64 = parseMetaInt(metaValues, 4)
            var lastReportedProgress: Int64 = parseMetaInt(metaValues, 5)
            var lastTimeoutExtendTs: Int64 = parseMetaInt(metaValues, 6)
            let expectedFileChecksum = parseMetaString(metaValues, 7)
            let checksumAlgorithm = parseMetaString(metaValues, 8)

            if (fileSize <= 0 || chunkSize <= 0 || totalChunks <= 0) {
                chunkLogger.warn(
                    "[DBG] uploadChunk invalid meta",
                    ("taskId", taskIdStr),
                    ("chunkIndex", chunkIndexStr),
                    ("fileSize", fileSize.toString()),
                    ("chunkSize", chunkSize.toString()),
                    ("totalChunks", totalChunks.toString()),
                    ("metaValuesSize", metaValues.size.toString())
                )
                ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                ResponseView.errorJson(ctx, "Invalid upload meta (kv)", 400)
                return
            }
            chunkLogger.debug(
                "[DBG] uploadChunk kv meta parsed",
                ("taskId", taskIdStr),
                ("chunkIndex", chunkIndex.toString()),
                ("fileSize", fileSize.toString()),
                ("chunkSize", chunkSize.toString()),
                ("totalChunks", totalChunks.toString()),
                ("uploadedCount", uploadedCount.toString()),
                ("currentOffset", currentOffset.toString())
            )
            if (chunkSize > MAX_UPLOAD_CHUNK_SIZE) {
                chunkLogger.warn(
                    "[DBG] uploadChunk chunk size exceeds limit",
                    ("taskId", taskIdStr),
                    ("chunkIndex", chunkIndex.toString()),
                    ("chunkSize", chunkSize.toString())
                )
                ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                ResponseView.errorJson(ctx, "chunk_size exceeds 10MB", 400)
                return
            }
            if (totalChunksFromQuery != totalChunks) {
                chunkLogger.warn(
                    "[DBG] uploadChunk totalChunks mismatch",
                    ("taskId", taskIdStr),
                    ("chunkIndex", chunkIndex.toString()),
                    ("queryTotalChunks", totalChunksFromQuery.toString()),
                    ("kvTotalChunks", totalChunks.toString())
                )
                ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                ResponseView.errorJson(ctx, "totalChunks mismatch", 400)
                return
            }
            if (chunkIndex < 0 || chunkIndex >= totalChunks) {
                chunkLogger.warn(
                    "[DBG] uploadChunk invalid chunk index",
                    ("taskId", taskIdStr),
                    ("chunkIndex", chunkIndex.toString()),
                    ("totalChunks", totalChunks.toString())
                )
                ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                ResponseView.errorJson(ctx, "Invalid chunkIndex", 400)
                return
            }

            // 顺序校验
            if (chunkIndex < uploadedCount) {
                chunkLogger.debug(
                    "[DBG] uploadChunk already uploaded",
                    ("taskId", taskIdStr),
                    ("chunkIndex", chunkIndex.toString()),
                    ("uploadedCount", uploadedCount.toString())
                )
                let _ = TaskDao.extendTaskTimeout(taskIdInt, UPLOAD_IDLE_TIMEOUT_SECONDS)
                let storedEtag = parseChunkEtag(kvStore.get(kvGroupId, "chunk_${chunkIndexStr}"))
                let duplicateState = buildUploadStateJson(
                    taskIdInt,
                    fileSize,
                    chunkSize,
                    totalChunks,
                    uploadedCount,
                    currentOffset,
                    chunkIndex,
                    storedEtag,
                    true,
                    uploadedCount >= totalChunks,
                    0,
                    checksumAlgorithm,
                    if (uploadedCount >= totalChunks) { "unknown" } else { if (checksumAlgorithm.size > 0) { "pending" } else { "none" } }
                )
                ResponseView.successJson(ctx, duplicateState, "Chunk already uploaded")
                return
            }
            if (chunkIndex > uploadedCount) {
                chunkLogger.warn(
                    "[DBG] uploadChunk out of order",
                    ("taskId", taskIdStr),
                    ("chunkIndex", chunkIndex.toString()),
                    ("uploadedCount", uploadedCount.toString())
                )
                ctx.status(HttpStatusCode.STATUS_CONFLICT)
                ResponseView.errorJson(
                    ctx,
                    "Out of order chunk: expected ${uploadedCount.toString()} got ${chunkIndex.toString()}",
                    409
                )
                return
            }

            // 偏移量校验（关键bug修复：先校验再写入）
            let expectedOffset = chunkIndex * chunkSize
            if (currentOffset != expectedOffset) {
                // 容错：如果 KV 中的 written_offset 与期望值不一致，
                // 尝试从磁盘实际文件大小恢复（应对进程在写入后、更新 KV 前崩溃的场景）
                let partPath = Path("${uploadDir.toString()}/${UPLOAD_PART_FILE}")
                var recovered = false
                if (exists(partPath)) {
                    try {
                        let actualFileSize = Int64(FileInfo(partPath).size)
                        if (actualFileSize >= expectedOffset) {
                            // 磁盘文件大小已达到或超过期望偏移，说明该分片（或之前分片）已写入但 KV 未更新
                            chunkLogger.warn(
                                "Offset mismatch recovered from disk",
                                ("taskId", taskIdStr),
                                ("chunkIndex", chunkIndexStr),
                                ("kvOffset", currentOffset.toString()),
                                ("expectedOffset", expectedOffset.toString()),
                                ("actualFileSize", actualFileSize.toString())
                            )
                            // 修复 KV 中的 written_offset（重试当前分片，从 expectedOffset 幂等重写）
                            let _ = kvStore.set(kvGroupId, "written_offset", expectedOffset.toString(), UPLOAD_KV_TTL_SECONDS)
                            currentOffset = expectedOffset
                            recovered = true
                        }
                    } catch (e: Exception) {
                        chunkLogger.warn("Offset recovery failed", ("error", e.message))
                    }
                }
                if (!recovered) {
                    ctx.status(HttpStatusCode.STATUS_CONFLICT)
                    ResponseView.errorJson(
                        ctx,
                        "Upload offset mismatch: expected ${expectedOffset.toString()} got ${currentOffset.toString()}",
                        409
                    )
                    return
                }
            }

            let isLastChunk = chunkIndex == totalChunks - 1
            if (expectedOffset < 0 || expectedOffset >= fileSize) {
                ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                ResponseView.errorJson(ctx, "Invalid chunk offset", 400)
                return
            }
            let expectedChunkBytes = if (isLastChunk) { fileSize - expectedOffset } else { chunkSize }
            if (expectedChunkBytes <= 0 || expectedOffset + expectedChunkBytes > fileSize) {
                ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                ResponseView.errorJson(ctx, "Invalid chunk size", 400)
                return
            }
            let contentLengthRaw = (ctx.header("Content-Length") ?? "").trimAscii()
            if (contentLengthRaw.size > 0) {
                let contentLength = try {
                    Int64.parse(contentLengthRaw)
                } catch (_: Exception) {
                    -1
                }
                if (contentLength < 0) {
                    ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                    ResponseView.errorJson(ctx, "Invalid Content-Length", 400)
                    return
                }
                if (contentLength != expectedChunkBytes) {
                    ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                    ResponseView.errorJson(
                        ctx,
                        "Chunk size mismatch: expected ${expectedChunkBytes.toString()} got ${contentLength.toString()}",
                        400
                    )
                    return
                }
            }

            // 文件存在性检查和流式写入
            let partPath = Path("${uploadDir.toString()}/${UPLOAD_PART_FILE}")
            if (!exists(partPath)) {
                chunkLogger.warn(
                    "[DBG] uploadChunk part file missing",
                    ("taskId", taskIdStr),
                    ("chunkIndex", chunkIndex.toString()),
                    ("partPath", partPath.toString())
                )
                ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                ResponseView.errorJson(ctx, "Upload part file not found", 400)
                return
            }

            chunkLogger.debug(
                "[DBG] uploadChunk acquiring body stream",
                ("taskId", taskIdStr),
                ("chunkIndex", chunkIndex.toString()),
                ("expectedOffset", expectedOffset.toString()),
                ("partPath", partPath.toString())
            )
            let bodyStream = ctx.requestBody()
            // 使用 ReadWrite + seek 实现幂等写入：重试时始终从 expectedOffset 分片写入，
            // 避免 Append 模式下重复写入导致文件损坏。
            chunkLogger.debug(
                "[DBG] uploadChunk opening part file",
                ("taskId", taskIdStr),
                ("chunkIndex", chunkIndex.toString()),
                ("partPath", partPath.toString())
            )
            let partFile = File(partPath, OpenMode.ReadWrite)
            var outcome = ChunkWriteOutcome()
            try {
                partFile.seek(SeekPosition.Begin(expectedOffset))
                outcome = streamWriteToFileLimited(bodyStream, partFile, expectedChunkBytes)
                chunkLogger.debug(
                    "[DBG] uploadChunk stream write completed",
                    ("taskId", taskIdStr),
                    ("chunkIndex", chunkIndex.toString()),
                    ("bytesWritten", outcome.bytesWritten.toString()),
                    ("expectedOffset", expectedOffset.toString())
                )
                // 仅在最后一块分片时 flush
                if (isLastChunk) {
                    partFile.flush()
                }
            } catch (e: Exception) {
                chunkLogger.error(
                    "Failed to write chunk to file",
                    ("taskId", taskIdStr),
                    ("chunkIndex", chunkIndexStr),
                    ("expectedOffset", expectedOffset.toString()),
                    ("error", e.message)
                )
                ctx.status(HttpStatusCode.STATUS_INTERNAL_SERVER_ERROR)
                ResponseView.errorJson(ctx, "Failed to write chunk: ${e.message}", 500)
                return
            } finally {
                partFile.close()
            }

            if (outcome.exceeded) {
                chunkLogger.warn(
                    "uploadChunk body exceeds expected chunk size",
                    ("taskId", taskIdStr),
                    ("chunkIndex", chunkIndex.toString()),
                    ("expectedChunkBytes", expectedChunkBytes.toString())
                )
                ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                ResponseView.errorJson(ctx, "Chunk exceeds expected size", 400)
                return
            }
            if (outcome.bytesWritten <= 0) {
                chunkLogger.warn(
                    "[DBG] uploadChunk empty body",
                    ("taskId", taskIdStr),
                    ("chunkIndex", chunkIndex.toString())
                )
                ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                ResponseView.errorJson(ctx, "Empty body", 400)
                return
            }
            if (outcome.bytesWritten != expectedChunkBytes) {
                chunkLogger.warn(
                    "[DBG] uploadChunk invalid chunk size",
                    ("taskId", taskIdStr),
                    ("chunkIndex", chunkIndex.toString()),
                    ("bytesWritten", outcome.bytesWritten.toString()),
                    ("expectedChunkBytes", expectedChunkBytes.toString()),
                    ("totalChunks", totalChunks.toString())
                )
                ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                ResponseView.errorJson(
                    ctx,
                    "Chunk size mismatch: expected ${expectedChunkBytes.toString()} got ${outcome.bytesWritten.toString()}",
                    400
                )
                return
            }

            let clientChunkSha = (ctx.header("X-Chunk-Sha256") ?? "").trimAscii()
            if (clientChunkSha.size > 0) {
                let normalizedClientSha = normalizeSha256Checksum(clientChunkSha)
                if (normalizedClientSha.size == 0) {
                    ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                    ResponseView.errorJson(ctx, "Invalid X-Chunk-Sha256", 400)
                    return
                }
                if (normalizedClientSha != outcome.sha256Hex) {
                    chunkLogger.warn(
                        "uploadChunk checksum mismatch",
                        ("taskId", taskIdStr),
                        ("chunkIndex", chunkIndex.toString())
                    )
                    ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                    ResponseView.errorJson(ctx, "Chunk checksum mismatch", 400)
                    return
                }
            }

            let bytesWritten = outcome.bytesWritten
            let chunkSha = outcome.sha256Hex
            ctx.setHeader("X-Chunk-Sha256", chunkSha)
            ctx.setHeader("ETag", "\"${chunkSha}\"")
            // 更新偏移量
            let newOffset = expectedOffset + bytesWritten
            chunkLogger.debug(
                "[DBG] uploadChunk post write state",
                ("taskId", taskIdStr),
                ("chunkIndex", chunkIndex.toString()),
                ("newOffset", newOffset.toString())
            )

            let chunkKey = "chunk_${chunkIndexStr}"
            let expectedUploadedChunkCount = uploadedCount + 1
            var uploadedChunkCount: Int64 = 0
            // 优化：将分片提交涉及的 KV 读写收敛到一次组内原子提交
            var uploadedProgress: Int64 = (expectedUploadedChunkCount * 70) / totalChunks
            if (uploadedProgress < 0) { uploadedProgress = 0 }
            if (uploadedProgress > 70) { uploadedProgress = 70 }

            // 优化：进度变化超过5%或最后一块才更新DB
            let shouldUpdateProgress = (uploadedProgress >= lastReportedProgress + 5) || (expectedUploadedChunkCount == totalChunks)
            // 获取当前时间戳用于惰性超时延长判断
            let nowTs = DateTime.now().toUnixTimeStamp().toSeconds()
            let elapsed = nowTs - lastTimeoutExtendTs
            let shouldUpdateTimeoutTs = shouldUpdateProgress || (elapsed >= TIMEOUT_EXTEND_INTERVAL_SECONDS || lastTimeoutExtendTs == 0)
            let commitStartMs = DateTime.now().toUnixTimeStamp().toMilliseconds()
            chunkLogger.debug(
                "[DBG] uploadChunk before commitUploadChunk",
                ("taskId", taskIdStr),
                ("chunkIndex", chunkIndex.toString()),
                ("chunkKey", chunkKey),
                ("newOffset", newOffset.toString()),
                ("uploadedProgress", uploadedProgress.toString()),
                ("shouldUpdateProgress", shouldUpdateProgress.toString()),
                ("shouldUpdateTimeoutTs", shouldUpdateTimeoutTs.toString())
            )
            let commitResult = kvStore.commitUploadChunk(
                kvGroupId,
                chunkKey,
                chunkSha,
                newOffset,
                uploadedProgress,
                shouldUpdateProgress,
                shouldUpdateTimeoutTs,
                nowTs,
                UPLOAD_KV_TTL_SECONDS
            )
            let commitEndMs = DateTime.now().toUnixTimeStamp().toMilliseconds()
            uploadedChunkCount = commitResult.uploadedChunkCount
            chunkLogger.debug(
                "[DBG] uploadChunk after commitUploadChunk",
                ("taskId", taskIdStr),
                ("chunkIndex", chunkIndex.toString()),
                ("commitMs", (commitEndMs - commitStartMs).toString()),
                ("inserted", commitResult.inserted.toString()),
                ("uploadedChunkCount", commitResult.uploadedChunkCount.toString()),
                ("writtenOffset", commitResult.writtenOffset.toString()),
                ("updatedProgress", commitResult.updatedProgress.toString()),
                ("updatedTimeoutTs", commitResult.updatedTimeoutTs.toString())
            )

            if (shouldUpdateProgress) {
                let dbUpdated = TaskDao.extendTimeoutAndUpdateProgress(
                    taskIdInt,
                    UPLOAD_IDLE_TIMEOUT_SECONDS,
                    Int32(uploadedProgress),
                    "已上传 ${uploadedChunkCount.toString()}/${totalChunks.toString()} 个分片"
                )
                if (!dbUpdated) {
                    getLogger("asset_upload").warn("Failed to update task progress and timeout", ("taskId", taskIdStr))
                }
            } else if (shouldUpdateTimeoutTs) {
                let timeoutUpdated = TaskDao.extendTaskTimeout(taskIdInt, UPLOAD_IDLE_TIMEOUT_SECONDS)
                if (!timeoutUpdated) {
                    getLogger("asset_upload").warn("Failed to extend upload timeout", ("taskId", taskIdStr))
                }
            }

            if (uploadedChunkCount >= totalChunks && task.taskType == "asset_upload") {
                let uploadLogger2 = getLogger("asset_upload")
                var finalSize: Int64 = -1
                try {
                    finalSize = Int64(FileInfo(partPath).size)
                } catch (e: Exception) {
                    uploadLogger2.warn("Final file size read failed", ("error", e.message))
                }
                if (finalSize != fileSize) {
                    uploadLogger2.error(
                        "Final file size mismatch",
                        ("taskId", taskIdStr),
                        ("expected", fileSize.toString()),
                        ("actual", finalSize.toString())
                    )
                    let _ = TaskDao.updateTaskStatus(taskIdInt, TaskStatus.Failed, "文件大小校验失败", 70)
                    cleanupUploadDir(uploadDir)
                    kvStore.deleteGroup(kvGroupId)
                    let failedState = buildUploadStateJson(
                        taskIdInt, fileSize, chunkSize, totalChunks, uploadedChunkCount, newOffset,
                        chunkIndex, chunkSha, false, false, 0, checksumAlgorithm, "size_mismatch"
                    )
                    ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                    ResponseView.json(ctx, ApiResponse<JsonRaw>(
                        400,
                        "Final file size validation failed: expected ${fileSize.toString()} got ${finalSize.toString()}",
                        Some(JsonRaw(failedState))
                    ))
                    return
                }

                var checksumStatus = if (checksumAlgorithm.size > 0) { "verified" } else { "none" }
                if (checksumAlgorithm == "sha256" && expectedFileChecksum.size > 0) {
                    var actualChecksum = ""
                    try {
                        actualChecksum = sha256FileHex(partPath)
                    } catch (e: Exception) {
                        uploadLogger2.warn("Final checksum read failed", ("error", e.message))
                    }
                    if (actualChecksum != expectedFileChecksum.toAsciiLower()) {
                        uploadLogger2.error(
                            "Final file checksum mismatch",
                            ("taskId", taskIdStr),
                            ("expected", expectedFileChecksum),
                            ("actual", actualChecksum)
                        )
                        let _ = TaskDao.updateTaskStatus(taskIdInt, TaskStatus.Failed, "文件校验失败: SHA-256 不匹配", 70)
                        cleanupUploadDir(uploadDir)
                        kvStore.deleteGroup(kvGroupId)
                        let failedState = buildUploadStateJson(
                            taskIdInt, fileSize, chunkSize, totalChunks, uploadedChunkCount, newOffset,
                            chunkIndex, chunkSha, false, false, 0, checksumAlgorithm, "mismatch"
                        )
                        ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                        ResponseView.json(ctx, ApiResponse<JsonRaw>(
                            400,
                            "File checksum mismatch: expected ${expectedFileChecksum} got ${actualChecksum}",
                            Some(JsonRaw(failedState))
                        ))
                        return
                    }
                    checksumStatus = "verified"
                }

                let handoff = UploadHandoffService.completeAssetUpload(
                    taskIdInt,
                    task.parameters,
                    fileSize,
                    uploadDir.toString(),
                    partPath.toString(),
                    kvGroupId,
                    kvStore,
                    UPLOAD_KV_TTL_SECONDS
                )
                let finalState = buildUploadStateJson(
                    taskIdInt, fileSize, chunkSize, totalChunks, uploadedChunkCount, newOffset,
                    chunkIndex, chunkSha, false, true, handoff.processTaskId, checksumAlgorithm, checksumStatus
                )
                let finalMessage = if (handoff.handled) { "Upload completed" } else { "Upload already finalized" }
                ResponseView.successJson(ctx, finalState, finalMessage)
                return
            }

            let chunkState = buildUploadStateJson(
                taskIdInt, fileSize, chunkSize, totalChunks, uploadedChunkCount, newOffset,
                chunkIndex, chunkSha, false, false, 0, checksumAlgorithm,
                if (checksumAlgorithm.size > 0) { "pending" } else { "none" }
            )
            ResponseView.successJson(ctx, chunkState, "Chunk uploaded successfully")
        } catch (e: Exception) {
            ctx.status(HttpStatusCode.STATUS_INTERNAL_SERVER_ERROR)
            ResponseView.errorJson(ctx, e.message, 500)
        }
    }

    /**
     * DELETE /api/assets/upload/:taskId
     */
    public static func cancelUpload(ctx: Ctx, userId: Int64): Unit {
        try {
            if (userId <= 0) {
                ctx.status(HttpStatusCode.STATUS_UNAUTHORIZED)
                ResponseView.errorJson(ctx, "unauthorized", 401)
                return
            }
            let taskIdStr = ctx.paramsOpt("taskId") ?? ""
            if (taskIdStr.size == 0) {
                ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                ResponseView.errorJson(ctx, "Task ID is required", 400)
                return
            }

            let taskId = try {
                Int64.parse(taskIdStr)
            } catch (_: Exception) {
                ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                ResponseView.errorJson(ctx, "Invalid taskId", 400)
                return
            }

            let task = TaskDao.getTaskDataById(taskId)
            if (task.id == 0) {
                ctx.status(HttpStatusCode.STATUS_NOT_FOUND)
                ResponseView.errorJson(ctx, "Task not found", 404)
                return
            }
            if (!canManageUploadTask(userId, task)) {
                ctx.status(HttpStatusCode.STATUS_FORBIDDEN)
                ResponseView.errorJson(ctx, "无权操作该上传任务", 403)
                return
            }
            // 只允许取消上传占位任务，绝不能按任意 taskId 删目录/KV。
            if (task.taskType != "asset_upload") {
                ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                ResponseView.errorJson(ctx, "Not an upload task", 400)
                return
            }
            if (task.taskStatus.isTerminal()) {
                let terminalState = buildCancelStateJson(taskId, false, task.status)
                ResponseView.successJson(ctx, terminalState, "Task already terminal")
                return
            }

            let updated = TaskDao.updateTaskStatus(taskId, TaskStatus.Failed, "上传已取消", task.progress)
            if (!updated) {
                ctx.status(HttpStatusCode.STATUS_INTERNAL_SERVER_ERROR)
                ResponseView.errorJson(ctx, "Failed to cancel upload task", 500)
                return
            }
            TaskIO.appendLog(taskId, "upload canceled by client")

            let uploadDir = Path("${CACHE_DIR}/task/${taskIdStr}")
            if (exists(uploadDir)) {
                cleanupUploadDir(uploadDir)
            }
            TaskKVService.getStore().deleteGroup("asset_upload:${taskIdStr}")
            ResponseView.successJson(ctx, buildCancelStateJson(taskId, true, "failed"), "ok")
        } catch (e: Exception) {
            ctx.status(HttpStatusCode.STATUS_INTERNAL_SERVER_ERROR)
            ResponseView.errorJson(ctx, e.message, 500)
        }
    }

    private static func parseInitJson(requestBody: String): InitPayload {
        let payload = InitPayload()
        if (requestBody.size == 0) {
            return payload
        }
        try {
            var bas = ByteBuffer()
            unsafe { bas.write(requestBody.rawData()) }
            var reader = JsonReader(bas)

            while (let Some(v) <- reader.peek()) {
                match (v) {
                    case BeginObject =>
                        reader.startObject()
                        while (reader.peek() != EndObject) {
                            let name = reader.readName()
                            match (name) {
                                case "filename" =>
                                    try {
                                        payload.filename = reader.readValue<String>().trimAscii()
                                    } catch (_: Exception) { let _ = reader.skip() }
                                case "filesize" =>
                                    try {
                                        payload.fileSize = reader.readValue<Int64>()
                                    } catch (_: Exception) {
                                        try { payload.fileSize = Int64.parse(reader.readValue<String>()) } catch (_: Exception) { let _ = reader.skip() }
                                    }
                                case "chunk_size" =>
                                    try {
                                        payload.chunkSize = reader.readValue<Int64>()
                                    } catch (_: Exception) {
                                        try { payload.chunkSize = Int64.parse(reader.readValue<String>()) } catch (_: Exception) { let _ = reader.skip() }
                                    }
                                case "total_chunks" =>
                                    try {
                                        payload.totalChunks = reader.readValue<Int64>()
                                    } catch (_: Exception) {
                                        try { payload.totalChunks = Int64.parse(reader.readValue<String>()) } catch (_: Exception) { let _ = reader.skip() }
                                    }
                                case "category_id" =>
                                    try {
                                        payload.categoryId = reader.readValue<String>().trimAscii()
                                    } catch (_: Exception) {
                                        try { payload.categoryId = reader.readValue<Int64>().toString() } catch (_: Exception) { let _ = reader.skip() }
                                    }
                                case "target_type" =>
                                    try {
                                        payload.targetType = reader.readValue<String>().trimAscii()
                                    } catch (_: Exception) { let _ = reader.skip() }
                                case "target_id" =>
                                    try {
                                        payload.targetId = reader.readValue<String>().trimAscii()
                                    } catch (_: Exception) {
                                        try { payload.targetId = reader.readValue<Int64>().toString() } catch (_: Exception) { let _ = reader.skip() }
                                    }
                                case "file_checksum" =>
                                    try {
                                        payload.fileChecksum = reader.readValue<String>().trimAscii()
                                    } catch (_: Exception) { let _ = reader.skip() }
                                case "content_type" =>
                                    try {
                                        payload.contentType = reader.readValue<String>().trimAscii()
                                    } catch (_: Exception) { let _ = reader.skip() }
                                case "overwrite" =>
                                    try {
                                        payload.overwrite = reader.readValue<Bool>()
                                    } catch (_: Exception) {
                                        try {
                                            let raw = reader.readValue<String>().trimAscii().toAsciiLower()
                                            payload.overwrite = raw == "true" || raw == "1" || raw == "yes"
                                        } catch (_: Exception) {
                                            let _ = reader.skip()
                                        }
                                    }
                                case _ =>
                                    let _ = reader.skip()
                            }
                        }
                        reader.endObject()
                        break
                    case _ =>
                        throw Exception("Invalid JSON format")
                }
            }
        } catch (e: Exception) {
            getLogger("asset_upload").warn("解析请求参数失败", ("error", e.message))
        }
        return payload
    }

    private static func normalizeTargetType(raw: String): String {
        let normalized = raw.trimAscii().toAsciiLower()
        if (normalized.size == 0) {
            return "archive"
        }
        return normalized
    }

    private static func isSupportedTargetType(targetType: String): Bool {
        return targetType == "archive" || targetType == "tag_icon" || targetType == "tag_background" || targetType == "user_avatar" || targetType == "metadata_asset" || targetType == "plugin"
    }

    private static func validateInitTarget(
        ctx: Ctx,
        userId: Int64,
        targetType: String,
        targetId: String,
        categoryId: String,
        filename: String,
        overwrite: Bool
    ): Bool {
        if (targetType == "archive") {
            if (categoryId.trimAscii().size == 0) {
                ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                ResponseView.errorJson(ctx, "category_id is required", 400)
                return false
            }
            if (!overwrite) {
                let internalId = try {
                    Int64.parse(categoryId)
                } catch (_: Exception) {
                    CategoryDao.getInternalId(categoryId)
                }
                let categoryOpt = CategoryDao.getCategoryByInternalId(internalId)
                match (categoryOpt) {
                    case Some(cat) =>
                        let targetPath = Path("${cat.scanPath}/${filename}")
                        if (exists(targetPath)) {
                            ctx.status(HttpStatusCode.STATUS_CONFLICT)
                            ResponseView.errorJson(ctx, "文件已存在: ${filename}", 409)
                            return false
                        }
                    case None =>
                        ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                        ResponseView.errorJson(ctx, "category not found", 400)
                        return false
                }
            }
            return true
        }

        if (targetType == "tag_icon" || targetType == "tag_background") {
            if (!UserDao.isAdmin(userId)) {
                ctx.status(HttpStatusCode.STATUS_FORBIDDEN)
                ResponseView.errorJson(ctx, "Administrator privileges required.", 403)
                return false
            }
            var tagId: Int64 = 0
            try { tagId = Int64.parse(targetId) } catch (_: Exception) { tagId = 0 }
            if (tagId <= 0) {
                ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                ResponseView.errorJson(ctx, "target_id(tag id) is required", 400)
                return false
            }
            if (TagDao.getById(tagId).isNone()) {
                ctx.status(HttpStatusCode.STATUS_NOT_FOUND)
                ResponseView.errorJson(ctx, "tag not found", 404)
                return false
            }
            return true
        }

        if (targetType == "user_avatar") {
            return true
        }

        if (targetType == "metadata_asset") {
            return true
        }

        if (targetType == "plugin") {
            if (!UserDao.isAdmin(userId)) {
                ctx.status(HttpStatusCode.STATUS_FORBIDDEN)
                ResponseView.errorJson(ctx, "Administrator privileges required.", 403)
                return false
            }
            if (!filename.toAsciiLower().endsWith(".wasm")) {
                ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                ResponseView.errorJson(ctx, "plugin upload must be .wasm", 400)
                return false
            }
            let namespace = targetId.trimAscii()
            if (namespace.size > 0 && !PluginDao.exists(namespace)) {
                ctx.status(HttpStatusCode.STATUS_NOT_FOUND)
                ResponseView.errorJson(ctx, "target plugin namespace not found", 404)
                return false
            }
            return true
        }

        return false
    }

    private static func resolveTaskName(targetType: String): String {
        match (targetType) {
            case "archive" => return "上传档案资源"
            case "tag_icon" => return "上传标签图标资源"
            case "tag_background" => return "上传标签背景资源"
            case "user_avatar" => return "上传头像资源"
            case "metadata_asset" => return "上传元数据资源"
            case "plugin" => return "上传插件资源"
            case _ => return "上传资源"
        }
    }

    private static func buildInitTaskParameters(
        filename: String,
        fileSize: Int64,
        chunkSize: Int64,
        totalChunks: Int64,
        categoryId: String,
        targetType: String,
        targetId: String,
        overwrite: Bool,
        userId: Int64,
        contentType: String,
        checksumAlgorithm: String,
        checksumHex: String
    ): String {
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("filename").writeValue(filename)
        w.writeName("filesize").writeValue(fileSize.toString())
        w.writeName("chunk_size").writeValue(chunkSize.toString())
        w.writeName("total_chunks").writeValue(totalChunks.toString())
        w.writeName("category_id").writeValue(categoryId)
        w.writeName("target_type").writeValue(targetType)
        w.writeName("target_id").writeValue(targetId)
        w.writeName("overwrite").writeValue(if (overwrite) { "true" } else { "false" })
        w.writeName("upload_user_id").writeValue(userId.toString())
        w.writeName("content_type").writeValue(contentType)
        w.writeName("checksum_algorithm").writeValue(checksumAlgorithm)
        w.writeName("file_checksum").writeValue(
            if (checksumAlgorithm.size > 0) { "${checksumAlgorithm}:${checksumHex}" } else { "" }
        )
        w.endObject()
        w.flush()
        return String.fromUtf8(readToEnd(out))
    }

    private static func createTempDirectories(): Unit {
        if (!exists(Path(CACHE_DIR))) {
            Directory.create(Path(CACHE_DIR), recursive: true)
        }
        let taskDir = Path("${CACHE_DIR}/task")
        if (!exists(taskDir)) {
            Directory.create(taskDir, recursive: true)
        }
    }

    private static func cleanupUploadDir(uploadDir: Path): Unit {
        try {
            if (exists(uploadDir)) {
                try {
                    remove(uploadDir, recursive: true)
                } catch (e: Exception) {
                    println("Error removing upload directory: ${e.message}")
                }
            }
        } catch (e: Exception) {
            println("Error cleaning up upload directory: ${e.message}")
        }
    }

    private static func canManageUploadTask(userId: Int64, task: TaskData): Bool {
        if (UserDao.isAdmin(userId)) {
            return true
        }
        let ownerStr = parseParamField(task.parameters, "upload_user_id")
        let ownerId = try {
            Int64.parse(ownerStr)
        } catch (_: Exception) {
            0i64
        }
        return ownerId > 0 && ownerId == userId
    }

    private static func parseParamField(parameters: String, key: String): String {
        let trimmed = parameters.trimAscii()
        if (trimmed.size == 0) {
            return ""
        }
        try {
            var buf = ByteBuffer()
            unsafe { buf.write(trimmed.rawData()) }
            let r = JsonReader(buf)
            if (r.peek() != Some(BeginObject)) {
                return ""
            }
            r.startObject()
            while (r.peek() != EndObject) {
                let k = r.readName()
                if (k == key) {
                    return r.readValue<String>().trimAscii()
                } else {
                    r.skip()
                }
            }
            r.endObject()
        } catch (_: Exception) {}
        return ""
    }

    private static func parseMetaInt(values: Array<Option<String>>, index: Int64): Int64 {
        if (index < 0 || index >= values.size) {
            return 0
        }
        match (values[index]) {
            case Some(v) =>
                try {
                    return Int64.parse(v.trimAscii())
                } catch (_: Exception) {
                    return 0
                }
            case None => return 0
        }
    }

    private static func parseMetaString(values: Array<Option<String>>, index: Int64): String {
        if (index < 0 || index >= values.size) {
            return ""
        }
        match (values[index]) {
            case Some(v) => return v.trimAscii()
            case None => return ""
        }
    }

    private static func parseChunkEtag(valueOpt: Option<String>): String {
        match (valueOpt) {
            case Some(v) =>
                let trimmed = v.trimAscii()
                if (trimmed.size == 0 || trimmed == "1") {
                    return ""
                }
                return trimmed
            case None => return ""
        }
    }

    private static func normalizeSha256Checksum(raw: String): String {
        var value = raw.trimAscii().toAsciiLower()
        if (value.startsWith("sha256:")) {
            value = value[7..].trimAscii()
        } else if (value.startsWith("sha256=")) {
            value = value[7..].trimAscii()
        }
        if (value.size != 64) {
            return ""
        }
        for (b in value.toArray()) {
            let isDigit = b >= 48 && b <= 57
            let isLowerHex = b >= 97 && b <= 102
            if (!isDigit && !isLowerHex) {
                return ""
            }
        }
        return value
    }

    private static func sha256FileHex(path: Path): String {
        let file = File(path, OpenMode.Read)
        var sha = SHA256()
        let buffer = Array<UInt8>(131072, repeat: 0)
        try {
            while (true) {
                let n = file.read(buffer)
                if (n <= 0) {
                    break
                }
                sha.write(buffer[..n])
            }
        } finally {
            file.close()
        }
        return toHexString(sha.finish())
    }

    private static func buildUploadInitJson(
        taskId: Int64,
        fileSize: Int64,
        chunkSize: Int64,
        totalChunks: Int64,
        checksumAlgorithm: String,
        checksumHex: String
    ): String {
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("taskId").writeValue(taskId.toString())
        w.writeName("status").writeValue("pending")
        w.writeName("fileSize").writeValue(fileSize)
        w.writeName("chunkSize").writeValue(chunkSize)
        w.writeName("totalChunks").writeValue(totalChunks)
        w.writeName("uploadedChunks").writeValue(0)
        w.writeName("receivedBytes").writeValue(0)
        w.writeName("nextChunkIndex").writeValue(0)
        w.writeName("progress").writeValue(0)
        w.writeName("complete").writeValue(false)
        w.writeName("checksumAlgorithm").writeValue(checksumAlgorithm)
        w.writeName("checksum").writeValue(checksumHex)
        w.writeName("chunkChecksumHeader").writeValue("X-Chunk-Sha256")
        w.endObject()
        w.flush()
        return String.fromUtf8(readToEnd(out))
    }

    private static func buildUploadStateJson(
        taskId: Int64,
        fileSize: Int64,
        chunkSize: Int64,
        totalChunks: Int64,
        uploadedChunks: Int64,
        receivedBytes: Int64,
        chunkIndex: Int64,
        etag: String,
        duplicate: Bool,
        complete: Bool,
        processTaskId: Int64,
        checksumAlgorithm: String,
        checksumStatus: String
    ): String {
        var progress = if (fileSize > 0) { (receivedBytes * 100) / fileSize } else { 0 }
        if (progress < 0) { progress = 0 }
        if (progress > 100) { progress = 100 }
        let nextChunkIndex = if (uploadedChunks < totalChunks) { uploadedChunks } else { totalChunks }
        let statusValue = if (processTaskId > 0) {
            "processing"
        } else if (complete) {
            "completed"
        } else {
            "uploading"
        }

        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("taskId").writeValue(taskId.toString())
        w.writeName("status").writeValue(statusValue)
        w.writeName("fileSize").writeValue(fileSize)
        w.writeName("chunkSize").writeValue(chunkSize)
        w.writeName("totalChunks").writeValue(totalChunks)
        w.writeName("uploadedChunks").writeValue(uploadedChunks)
        w.writeName("receivedBytes").writeValue(receivedBytes)
        w.writeName("nextChunkIndex").writeValue(nextChunkIndex)
        w.writeName("progress").writeValue(progress)
        w.writeName("complete").writeValue(complete)
        w.writeName("duplicate").writeValue(duplicate)
        if (chunkIndex >= 0) {
            w.writeName("chunkIndex").writeValue(chunkIndex)
            w.writeName("etag").writeValue(etag)
            w.writeName("chunkSha256").writeValue(etag)
        }
        w.writeName("processTaskId").writeValue(processTaskId)
        w.writeName("checksumAlgorithm").writeValue(checksumAlgorithm)
        w.writeName("checksumStatus").writeValue(checksumStatus)
        w.endObject()
        w.flush()
        return String.fromUtf8(readToEnd(out))
    }

    private static func buildTaskStatusJson(taskId: Int64, status: String, retryAfterSeconds: Int64): String {
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("taskId").writeValue(taskId.toString())
        w.writeName("status").writeValue(status)
        w.writeName("retryAfterSeconds").writeValue(retryAfterSeconds)
        w.endObject()
        w.flush()
        return String.fromUtf8(readToEnd(out))
    }

    private static func buildCancelStateJson(taskId: Int64, canceled: Bool, status: String): String {
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("taskId").writeValue(taskId.toString())
        w.writeName("canceled").writeValue(canceled)
        w.writeName("status").writeValue(status)
        w.endObject()
        w.flush()
        return String.fromUtf8(readToEnd(out))
    }

    /**
     * 有上限的流式写入 + 分片 SHA-256 计算。
     *
     * 读取超过 maxBytes 时立刻停止并标记 exceeded，避免把超量字节写入文件或耗尽磁盘；
     * 写入的字节同时进入摘要器，返回分片 ETag/校验和。
     */
    private static func streamWriteToFileLimited(
        inputStream: InputStream,
        file: File,
        maxBytes: Int64
    ): ChunkWriteOutcome {
        let outcome = ChunkWriteOutcome()
        let bufferSize: Int64 = 131072
        let buffer = Array<UInt8>(bufferSize, repeat: 0)
        let sha = SHA256()
        var totalWritten: Int64 = 0
        let limit = if (maxBytes > 0) { maxBytes } else { 0 }

        while (true) {
            let n = inputStream.read(buffer)
            if (n <= 0) {
                break
            }
            let remaining = limit - totalWritten
            if (n > remaining) {
                if (remaining > 0) {
                    file.write(buffer[0..remaining])
                    sha.write(buffer[0..remaining])
                    totalWritten += remaining
                }
                outcome.exceeded = true
                break
            }
            file.write(buffer[0..n])
            sha.write(buffer[0..n])
            totalWritten += n
        }

        outcome.bytesWritten = totalWritten
        outcome.sha256Hex = toHexString(sha.finish())
        return outcome
    }
}
