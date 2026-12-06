package lanlu.contexts.asset.interfaces.http

import ignite.*
import stdx.net.http.HttpStatusCode
import std.convert.*
import std.fs.*
import lanlu.contexts.asset.infrastructure.persistence.*
import lanlu.contexts.system.application.*
import lanlu.shared.utils.*
import lanlu.shared.views.*

/**
 * Asset controller: serve files stored in ASSET_PATH by asset id.
 */
public class AssetController {
    // GET /api/assets/{id}
    public static func getAsset(ctx: Ctx): Unit {
        let idStr = match (ctx.paramsOpt("id")) {
            case Some(value) => value
            case None =>
                ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
                ResponseView.json(ctx, ApiResponse<String>(400, "invalid asset id", None))
                return
        }
        let id = try {
            Int64.parse(idStr)
        } catch (_: Exception) {
            0
        }
        if (id <= 0) {
            ctx.status(HttpStatusCode.STATUS_BAD_REQUEST)
            ResponseView.json(ctx, ApiResponse<String>(400, "invalid asset id", None))
            return
        }

        serveAssetById(ctx, id)
    }

    /**
     * 按资源 ID 读取并流式返回资产文件。
     *
     * 供 /api/assets/{id} 与免登录的用户头像路由（/api/auth/avatar/{username}）
     * 共用；调用方负责自身的鉴权决策。
     *
     * @param immutableCache true 时按资源 ID 寻址的不可变内容发长缓存头；
     *                       false 时按 ETag 协商缓存（URL 不含内容指纹的场景，
     *                       如按用户名寻址的头像，替换头像后浏览器要能跟着更新）。
     */
    public static func serveAssetById(ctx: Ctx, id: Int64, immutableCache!: Bool = true): Unit {
        let asset = AssetDao.getById(id)
        if (asset.id <= 0) {
            ctx.status(HttpStatusCode.STATUS_NOT_FOUND)
            ResponseView.json(ctx, ApiResponse<String>(404, "asset not found", None))
            return
        }

        let assetRoot = SystemSettingsService.getPath("ASSET_PATH")
        let ext = if (asset.fileExt.size > 0) {
            asset.fileExt
        } else {
            "bin"
        }
        let filePath = FileUtils.joinPath(assetRoot, "${asset.id}.${ext}")

        if (!exists(Path(filePath))) {
            ctx.status(HttpStatusCode.STATUS_NOT_FOUND)
            ResponseView.json(ctx, ApiResponse<String>(404, "asset file missing", None))
            return
        }

        try {
            let fileInfo = FileInfo(filePath)
            let fileSize = Int64(fileInfo.size)
            let etag = CacheUtils.generateETag("${filePath}:${fileSize}:${fileInfo.lastModificationTime}")
            if (CacheUtils.checkIfNoneMatch(ctx, etag)) {
                if (immutableCache) {
                    CacheUtils.sendNotModified(ctx, etag)
                } else {
                    CacheUtils.sendNotModifiedRevalidate(ctx, etag)
                }
                return
            }

            if (immutableCache) {
                CacheUtils.setStaticCacheHeaders(ctx, etag)
            } else {
                CacheUtils.setRevalidateCacheHeaders(ctx, etag)
            }
            let ct = if (asset.contentType.size > 0) {
                asset.contentType
            } else {
                "application/octet-stream"
            }
            ctx.setHeader("Content-Type", ct)
            // 不设 Content-Length: stdx 的 h1 流式写入(writer)固定用 chunked
            // 分帧, 与 CL 头并存会抛 "content-length and transfer-encoding
            // can not be set together" 导致 500 (h2 下无此限制)。
            // <img> 整图下载不需要 CL, chunked 流式即正确形态。
            ctx.status(HttpStatusCode.STATUS_OK)

            // 统一流式发送：分块读取文件并写入响应流，避免 OOM
            let writer = ctx.writer()
            let f = File(filePath, OpenMode.Read)
            try {
                let chunkBufSize: Int64 = 131072 // 128KB
                let chunkBuffer = Array<UInt8>(chunkBufSize, repeat: 0)
                var remaining = fileSize
                while (remaining > 0) {
                    let bytesRead = f.read(chunkBuffer)
                    if (bytesRead <= 0) {
                        break
                    }
                    writer.write(chunkBuffer[0..bytesRead])
                    remaining -= bytesRead
                }
            } finally {
                f.close()
            }
        } catch (e: Exception) {
            ctx.status(HttpStatusCode.STATUS_INTERNAL_SERVER_ERROR)
            ResponseView.json(ctx, ApiResponse<String>(500, e.message, None))
        }
    }
}
