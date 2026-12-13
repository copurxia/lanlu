package lanlu.infrastructure.middleware

import ignite.*
import ignite.middleware.*
import ignite.governance.*
import brotli_middleware.*
import lanlu.shared.utils.*
import lanlu.shared.views.*
import std.time.{MonoTime, DateTime}

private let accessLogger = getLogger("http_access")
private let recoverLogger = getLogger("http_recover")
private let auditLogger = getLogger("http_audit")
private let uploadEntryLogger = getLogger("upload_entry")

// 识别连接池借出超时（ConnectionPool: borrow timed out ...）；e.message 判别即可，
// 避免中间件层 import postgresql_driver（保持中间件与驱动解耦）。
private func poolBorrowTimeoutMessage(errMsg: String): String {
    if (errMsg.contains("borrow timed out")) {
        return errMsg
    }
    return ""
}

// 查询串/路径里的非法百分号转义（例如 filter=%%）由框架解析阶段抛出。
// 这是客户端可纠正的输入错误，应降级为 400，而不是计入 5xx。
private func isInvalidUrlEncoding(errMsg: String): Bool {
    let msg = errMsg.toAsciiLower()
    return msg.contains("invalid url escape") || msg.contains("percent-encoding") || msg.contains("url escape")
}

// 安全响应头：只增不改，不触碰 body/状态码。
// CSP 需要前端配合（内联脚本/第三方资源），先不启用，后续以 report-only 起步。
private func securityHeadersMiddleware(): Handler {
    { ctx =>
        ctx.setHeader("X-Content-Type-Options", "nosniff")
        ctx.setHeader("X-Frame-Options", "SAMEORIGIN")
        ctx.setHeader("Referrer-Policy", "same-origin")
        ctx.next()
    }
}

public func installObservabilityMiddleware(app: App): Unit {
    app.use(requestIdMiddleware(config: RequestIdConfig()))
    app.use(securityHeadersMiddleware())
    app.use(corsMiddleware())
    app.use(recoverMiddleware(config: RecoverConfig(
        customHandler: { ctx, e =>
            let requestId = ctx.getLocal("request_id") ?? "-"
            // 连接池借出超时（postgresql-driver P1001）：过载时快速失败为 503，
            // 而非无限排队拖慢全站。
            if (isInvalidUrlEncoding(e.message)) {
                recoverLogger.warn(
                    "Invalid URL encoding rejected",
                    ("request_id", requestId),
                    ("method", ctx.method),
                    ("path", ctx.path)
                )
                ctx.status(400)
                ResponseView.errorJson(ctx, "invalid URL encoding", 400)
                return
            }
            let poolTimeout = poolBorrowTimeoutMessage(e.message)
            if (poolTimeout.size > 0) {
                recoverLogger.warn(
                    "DB connection pool saturated; request rejected",
                    ("request_id", requestId),
                    ("method", ctx.method),
                    ("path", ctx.path),
                    ("detail", poolTimeout)
                )
                ctx.status(503)
                ResponseView.errorJson(ctx, "Service busy: database connection pool saturated, retry later", 503)
                return
            }
            recoverLogger.error(
                "Recovered unhandled HTTP exception",
                ("request_id", requestId),
                ("method", ctx.method),
                ("path", ctx.path),
                ("error", e.message)
            )
            ctx.status(500)
            ResponseView.errorJson(ctx, "Internal Server Error", 500)
        }
    )))
    app.use(uploadChunkDebugMiddleware())
    app.use(httpAccessLogMiddleware())
    app.use(brotliMiddleware(
        config: BrotliConfig(minBytes: 2048),
        shouldSkip: { path => shouldSkipCompression(path) }
    ))
    // gzip/deflate 兜底：仅当客户端不接受 br 时启用，避免对已被 brotli 编码的
    // 响应二次压缩（两个中间件都会读 ctx.responseBody，互不感知对方的编码结果）。
    let gzipFallback = compressMiddleware(config: CompressConfig(minBytes: 2048))
    app.use({ ctx =>
        let ae = (ctx.header("accept-encoding") ?? "").trimAscii().toAsciiLower()
        if (ae.contains("br")) {
            ctx.next()
            return
        }
        gzipFallback(ctx)
    })
}

public func audited(action: String, handler: Handler, riskLevel!: Int64 = 4): Handler {
    { ctx =>
        let start = MonoTime.now()
        try {
            handler(ctx)
            emitLanluAudit(ctx, action, riskLevel, (MonoTime.now() - start).toMilliseconds())
        } catch (e: Exception) {
            emitLanluAudit(ctx, action, 2, (MonoTime.now() - start).toMilliseconds(), statusOverride: 500, resultOverride: "deny")
            throw e
        }
    }
}

private func httpAccessLogMiddleware(): Handler {
    { ctx =>
        let start = MonoTime.now()
        ctx.next()

        let requestId = ctx.getLocal("request_id") ?? "-"
        let latencyMs = (MonoTime.now() - start).toMilliseconds()
        accessLogger.info(
            "HTTP request",
            ("request_id", requestId),
            ("method", ctx.method),
            ("path", ctx.path),
            ("status", "${ctx.responseStatus}"),
            ("latency_ms", "${latencyMs}"),
            ("ip", ctx.ip)
        )
    }
}

private func uploadChunkDebugMiddleware(): Handler {
    { ctx =>
        if (!isUploadChunkRoute(ctx)) {
            ctx.next()
            return
        }

        let start = MonoTime.now()
        let requestId = ctx.getLocal("request_id") ?? "-"
        let taskId = ctx.query("taskId") ?? ""
        let chunkIndex = ctx.query("chunkIndex") ?? ""
        let totalChunks = ctx.query("totalChunks") ?? ""
        let contentType = ctx.header("Content-Type") ?? ""
        let contentLength = ctx.header("Content-Length") ?? ""
        let transferEncoding = ctx.header("Transfer-Encoding") ?? ""
        let userAgent = ctx.header("User-Agent") ?? ""

        uploadEntryLogger.debug(
            "upload chunk request received",
            ("request_id", requestId),
            ("method", ctx.method),
            ("path", ctx.path),
            ("task_id", taskId),
            ("chunk_index", chunkIndex),
            ("total_chunks", totalChunks),
            ("content_type", contentType),
            ("content_length", contentLength),
            ("transfer_encoding", transferEncoding),
            ("user_agent", userAgent),
            ("ip", ctx.ip)
        )

        ctx.next()

        let latencyMs = (MonoTime.now() - start).toMilliseconds()
        uploadEntryLogger.debug(
            "upload chunk request completed",
            ("request_id", requestId),
            ("method", ctx.method),
            ("path", ctx.path),
            ("task_id", taskId),
            ("chunk_index", chunkIndex),
            ("total_chunks", totalChunks),
            ("status", "${ctx.responseStatus}"),
            ("latency_ms", "${latencyMs}")
        )
    }
}

private func isUploadChunkRoute(ctx: Ctx): Bool {
    return ctx.method == "PUT" && ctx.path == "/api/assets/upload/chunk"
}

private func shouldSkipCompression(path: String): Bool {
    path.startsWith("/api/assets/") ||
    path.startsWith("/api/archives/") && path.endsWith("/page") ||
    path.endsWith("/download") ||
    path.endsWith("/stream")
}

private func emitLanluAudit(
    ctx: Ctx,
    action: String,
    configuredRisk: Int64,
    latencyMs: Int64,
    statusOverride!: UInt16 = 0,
    resultOverride!: String = ""
): Unit {
    let statusCode = if (statusOverride > 0) { statusOverride } else { ctx.responseStatus }
    let event = AuditEvent()
    event.timestamp = DateTime.now().toString()
    event.requestId = ctx.getLocal("request_id") ?? "-"
    event.actor = ctx.getLocal("actor") ?? "anonymous"
    event.ip = ctx.ip
    event.route = ctx.path
    event.action = action
    event.statusCode = statusCode
    event.latencyMs = latencyMs
    event.result = if (resultOverride.size > 0) {
        resultOverride
    } else if (statusCode >= 400) {
        "deny"
    } else {
        "allow"
    }
    let statusRisk = riskByStatus(statusCode)
    event.riskLevel = if (statusRisk < configuredRisk) { statusRisk } else { configuredRisk }
    emitAudit(event, config: AuditConfig(
        output: { msg =>
            let authFailureReason = ctx.getLocal("auth_failure_reason") ?? ""
            let rateLimitScope = ctx.getLocal("auth_rate_limit_scope") ?? ""
            auditLogger.info(
                msg,
                ("request_id", event.requestId),
                ("actor", event.actor),
                ("action", event.action),
                ("status", "${event.statusCode}"),
                ("auth_failure_reason", authFailureReason),
                ("auth_rate_limit_scope", rateLimitScope)
            )
        }
    ))
    ctx.setLocal("audit_event_id", event.eventId)
}
