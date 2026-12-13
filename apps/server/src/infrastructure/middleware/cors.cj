package lanlu.infrastructure.middleware

import ignite.*
import std.env.getVariable

/**
 * CORS 中间件。
 *
 * 允许通过环境变量 CORS_ORIGIN 配置：
 * - 未设置或为空 → "*"（默认，与 .env.example 一致，避免浏览器扩展/独立前端首次接入被拦）
 * - "*" → 任意来源
 * - 逗号分隔白名单 → 仅回显命中的 Origin
 *
 * 鉴权走 Bearer token（不是 Cookie），因此默认不启用
 * Access-Control-Allow-Credentials；配置了具体白名单时才带上。
 */
public class CorsConfig {
    public static func rawSetting(): String {
        return (getVariable("CORS_ORIGIN") ?? "*").trimAscii()
    }

    /** 返回应当回显的 Allow-Origin；空串表示不回显（来源不在白名单）。 */
    public static func allowedOrigin(origin: String): String {
        let raw = rawSetting()
        if (raw.size == 0 || raw == "*") {
            return "*"
        }
        let requested = origin.trimAscii()
        if (requested.size == 0) {
            return ""
        }
        for (item in raw.split(",")) {
            let candidate = item.trimAscii()
            if (candidate == requested || candidate == "*") {
                return requested
            }
        }
        return ""
    }

    public static func allowCredentials(allowed: String): Bool {
        return allowed.size > 0 && allowed != "*"
    }
}

public func corsMiddleware(): Handler {
    { ctx =>
        let origin = ctx.header("Origin") ?? ""
        let allowed = CorsConfig.allowedOrigin(origin)
        if (allowed.size > 0) {
            ctx.setHeader("Access-Control-Allow-Origin", allowed)
            ctx.setHeader("Vary", "Origin")
            if (CorsConfig.allowCredentials(allowed)) {
                ctx.setHeader("Access-Control-Allow-Credentials", "true")
            }
        }

        // 预检请求不携带 Authorization，必须在鉴权中间件之前短路，
        // 否则浏览器会收到 401 而不是 204。
        if (ctx.method.trimAscii().toAsciiUpper() == "OPTIONS") {
            let requestMethod = (ctx.header("Access-Control-Request-Method") ?? "").trimAscii()
            if (requestMethod.size > 0) {
                ctx.setHeader("Access-Control-Allow-Methods", "GET, POST, PUT, DELETE, PATCH, HEAD, OPTIONS")
                let requestHeaders = (ctx.header("Access-Control-Request-Headers") ?? "").trimAscii()
                let allowHeaders = if (requestHeaders.size > 0) {
                    requestHeaders
                } else {
                    "Authorization, Content-Type, Accept, Range, If-None-Match, X-Recommendation-Session"
                }
                ctx.setHeader("Access-Control-Allow-Headers", allowHeaders)
                ctx.setHeader("Access-Control-Max-Age", "86400")
                ctx.status(204)
                return
            }
        }

        ctx.next()
    }
}
