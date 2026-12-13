package lanlu.infrastructure.middleware

import ignite.*
import lanlu.contexts.system.application.SystemSettingsService
import lanlu.contexts.system.interfaces.http.FrontendController

public func installFrontendFallbackMiddleware(app: App): Unit {
    app.use(frontendFallbackMiddleware())
}

/**
 * 前端静态文件回退中间件。
 *
 * @param baseDir 内置前端静态目录（打包产物），默认 "frontend/out"。
 *                实际服务的目录会在每个请求上经 SystemSettingsService.resolveWebUiBaseDir
 *                解析：管理员启用「备用 WebUI」并配置了有效目录时改用该目录，
 *                否则回退到这里的 baseDir。
 */
public func frontendFallbackMiddleware(baseDir!: String = "frontend/out"): Handler {
    { ctx =>
        ctx.next()

        match (ctx.route()) {
            case Some(_) => return
            case None => ()
        }

        let method = ctx.method.trimAscii().toAsciiUpper()
        if (method != "GET" && method != "HEAD") {
            return
        }

        if (ctx.responseStatus != 404) {
            return
        }

        // API 路径的 404 由 bootstrap 的 notFound 处理器输出 JSON，
        // 不能被前端静态回退改写成 text/plain。
        if (ctx.path.startsWith("/api/")) {
            return
        }

        // 动态解析：设置变更无需重启即可生效（解析器自带短 TTL 缓存）
        let effectiveBaseDir = SystemSettingsService.resolveWebUiBaseDir(baseDir)
        let usingCustomWebUi = effectiveBaseDir != baseDir

        // 短路：内置前端里已知不存在的站点元数据直接 404，避免每个探测请求都触发
        // servePath 的多次 exists/FileInfo 文件系统调用风暴，降低 fd 瞬时压力。
        // 备用 WebUI 可能自带 favicon/manifest，此时不短路，交给静态服务去判断。
        if (!usingCustomWebUi && isKnownNonAssetPath(ctx.path)) {
            ctx.status(404)
            return
        }

        if (method == "HEAD") {
            FrontendController.servePathHead(ctx, baseDir: effectiveBaseDir)
            return
        }

        FrontendController.servePath(ctx, baseDir: effectiveBaseDir)
    }
}

/**
 * 判断请求路径是否为已知非前端静态资源路径。
 * 命中时跳过静态文件服务，直接 404，避免无谓的文件系统探测。
 */
private func isKnownNonAssetPath(path: String): Bool {
    let cleanPath = if (path.contains("?")) {
        path.split("?")[0]
    } else {
        path
    }
    let lower = cleanPath.trimAscii().toAsciiLower()
    // favicon/robots/well-known 等站点元数据，前端 out 中不存在对应文件
    if (lower == "/favicon.ico" || lower == "/robots.txt" || lower == "/sitemap.xml" ||
        lower == "/apple-touch-icon.png" || lower == "/apple-touch-icon-precomposed.png" ||
        lower == "/manifest.json" || lower == "/ads.txt" || lower == "/security.txt") {
        return true
    }
    // .well-known 前缀及隐藏路径通常无对应静态文件
    if (lower.startsWith("/.well-known/") || lower.startsWith("/.")) {
        return true
    }
    return false
}
