package lanlu.contexts.ai.application

import std.convert.*
import std.fs.*
import stdx.encoding.base64.*
import lanlu.contexts.ai.domain.*
import lanlu.shared.utils.*

public class AssistantAttachmentSaveResult {
    public let attachment: Option<AiAttachment>
    public let error: String

    public init(attachment: Option<AiAttachment>, error: String) {
        this.attachment = attachment
        this.error = error
    }

    public static func ok(att: AiAttachment): AssistantAttachmentSaveResult {
        AssistantAttachmentSaveResult(Some(att), "")
    }

    public static func failed(error: String): AssistantAttachmentSaveResult {
        AssistantAttachmentSaveResult(None, error)
    }
}

/**
 * 助手媒体附件存储：把用户上传的图片/音频/文件写入 CACHE_PATH 下，
 * 元数据用简单文本侧车文件保存（第 1 行 userId、第 2 行 kind、第 3 行 base64(name)、
 * 第 4 行 base64(mimeType)、第 5 行 size），供上传后多轮对话引用、鉴权读取与模型消费。
 */
public class AssistantAttachmentService {
    public static let defaultDir: String = "./data/cache/assistant_attachments"
    public static let maxFileBytes: Int64 = 10 * 1024 * 1024
    public static let maxCountPerMessage: Int64 = 4

    public static func kindForMime(mimeType: String): String {
        let mime = mimeType.trimAscii().toAsciiLower()
        if (mime.startsWith("image/")) {
            return "image"
        }
        if (mime.startsWith("audio/")) {
            return "audio"
        }
        "file"
    }

    public static func urlForId(id: String): String {
        "/api/assistant/attachments/" + id
    }

    public static func isSafeId(id: String): Bool {
        if (id.size == 0 || id.size > 96) {
            return false
        }
        if (id.contains("/") || id.contains("\\") || id.contains("..") || id.contains("\n") || id.contains("\r")) {
            return false
        }
        true
    }

    public static func saveUpload(
        userId: Int64,
        name: String,
        mimeType: String,
        base64Data: String,
        dir!: String = defaultDir
    ): AssistantAttachmentSaveResult {
        if (userId <= 0) {
            return AssistantAttachmentSaveResult.failed("login required")
        }
        let rawName = name.trimAscii()
        let displayName = if (rawName.size > 0) {
            rawName
        } else {
            "attachment"
        }
        let rawMime = mimeType.trimAscii()
        let mime = if (rawMime.size > 0) {
            rawMime
        } else {
            "application/octet-stream"
        }
        let kind = kindForMime(mime)
        var encoded = base64Data.trimAscii()
        if (encoded.size == 0) {
            return AssistantAttachmentSaveResult.failed("attachment data is required")
        }
        if (encoded.startsWith("data:")) {
            let parts = encoded.split(",")
            if (parts.size < 2) {
                return AssistantAttachmentSaveResult.failed("invalid data URL")
            }
            encoded = parts[parts.size - 1].trimAscii()
        }
        if (encoded.size == 0) {
            return AssistantAttachmentSaveResult.failed("attachment data is required")
        }
        let decoded = match (fromBase64String(encoded)) {
            case Some(bytes) => bytes
            case None => return AssistantAttachmentSaveResult.failed("invalid base64 attachment data")
        }
        let size = Int64(decoded.size)
        if (size <= 0) {
            return AssistantAttachmentSaveResult.failed("attachment is empty")
        }
        if (size > maxFileBytes) {
            return AssistantAttachmentSaveResult.failed("attachment exceeds 10MB limit")
        }
        let id = userId.toString() + "-" + AuthUtils.generateTokenHex(bytesLen: 16)
        let binPath = FileUtils.joinPath(dir, id + ".bin")
        let metaPath = FileUtils.joinPath(dir, id + ".meta")
        try {
            FileUtils.ensureDirectoryExists(Path(dir))
            let file = File(Path(binPath), Write)
            try {
                file.write(decoded)
            } finally {
                try { file.close() } catch (_: Exception) {}
            }
            let metaContent =
                userId.toString() + "\n" +
                kind + "\n" +
                toBase64String(displayName.toArray()) + "\n" +
                toBase64String(mime.toArray()) + "\n" +
                size.toString() + "\n"
            let metaFile = File(Path(metaPath), Write)
            try {
                unsafe { metaFile.write(metaContent.rawData()) }
            } finally {
                try { metaFile.close() } catch (_: Exception) {}
            }
        } catch (e: Exception) {
            let _ = FileUtils.removeFileOrDirectory(binPath)
            let _ = FileUtils.removeFileOrDirectory(metaPath)
            return AssistantAttachmentSaveResult.failed("failed to save attachment: ${e.message}")
        }
        let att = AiAttachment.media(kind, id, urlForId(id), displayName, mime, size, binPath)
        AssistantAttachmentSaveResult.ok(att)
    }

    public static func resolveOwned(
        userId: Int64,
        id: String,
        dir!: String = defaultDir
    ): Option<AiAttachment> {
        if (userId <= 0 || !isSafeId(id)) {
            return None
        }
        let metaPath = FileUtils.joinPath(dir, id + ".meta")
        let binPath = FileUtils.joinPath(dir, id + ".bin")
        try {
            if (!exists(Path(metaPath)) || !exists(Path(binPath))) {
                return None
            }
            let metaContent = String.fromUtf8(File.readFrom(Path(metaPath)))
            let lines = metaContent.split("\n")
            if (lines.size < 5) {
                return None
            }
            let ownerId = try { Int64.parse(lines[0].trimAscii()) } catch (_: Exception) { 0 }
            if (ownerId != userId) {
                return None
            }
            let kind = lines[1].trimAscii()
            let name = decodeBase64Text(lines[2].trimAscii(), "attachment")
            let mime = decodeBase64Text(lines[3].trimAscii(), "application/octet-stream")
            let size = try { Int64.parse(lines[4].trimAscii()) } catch (_: Exception) { 0 }
            Some(AiAttachment.media(kind, id, urlForId(id), name, mime, size, binPath))
        } catch (_: Exception) {
            None
        }
    }

    private static func decodeBase64Text(encoded: String, fallback: String): String {
        if (encoded.size == 0) {
            return fallback
        }
        match (fromBase64String(encoded)) {
            case Some(bytes) =>
                try {
                    return String.fromUtf8(bytes)
                } catch (_: Exception) {
                    return fallback
                }
            case None => return fallback
        }
    }
}
