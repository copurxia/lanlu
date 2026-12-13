package lanlu.bootstrap

import ignite.*
import lanlu.routes.Routes
import lanlu.infrastructure.middleware.*

/**
 * 构造与 main() 完全一致的应用（路由 + 中间件 + Swagger）。
 *
 * main() 与测试基座（`bootstrapForTest`）共用本函数，保证 L2 测试经过的中间件链
 * 与生产启动一致；测试只传入空 TLS 参数。
 *
 * 包布局约束（issue #53）：本包**不得** import 根包 `lanlu` 的任何符号。
 * `apps/server` 根包是 `output-type = "executable"`，`cjpm build` 时根包被编成
 * 可执行文件，子包拿不到它的 `.cjo`（`cjpm test` 以库方式编译根包，会掩盖该
 * 缺陷）。共享代码只能放在子包里，依赖方向固定为 root → subpackage；
 * `tools/check-server-package-layout.py` 在 CI 中守住这条规则。
 */
public func buildLanluApp(
    appVersion: String,
    tlsCertFile!: String = "",
    tlsKeyFile!: String = ""
): App {
    let tlsEnabled = tlsCertFile.trimAscii().size > 0 && tlsKeyFile.trimAscii().size > 0
    // 10MB 分片上传需预留 multipart 包装开销，因此请求体上限略高于 10MB
    let app = App(config: Config(
        appName: "lanlu",
        appVersion: appVersion,
        serverHeader: "Lanlu",
        bodyLimit: 12 * 1024 * 1024,
        enableSwagger: true,
        enablePrintSwaggerUrl: false,
        enableBannerSignature: false,
        enableTlsPrecheck: true,
        // h2 流控下客户端慢读（弱网拉大图）会让 writer.write 阻塞在流控窗口上，
        // 默认 30s 写超时是整个响应的墙钟预算，到点强杀流 —— 浏览器表现为大图
        // "加载一半 + 协议错误"（已实测复现：50KB/s 拉 5MB 在 30s 处被截断）。
        // 放宽到 10 分钟：10 分钟内 80KB/s 也能传完 ~47MB，覆盖弱网大文件场景。
        // 这是 HTTP/2 能保持开启的前提，勿回调紧。
        writeTimeout: Duration.second * 600,
        // 关闭 ignite 网络变更监控：其内部 getPreferredLocalIP 的 UdpSocket.close 未放在 finally 中，
        // 在容器网络异常时会每 2 秒周期性泄漏一个 UDP socket fd（ignite fd 审计 #4）
        enableNetworkChangeNotice: false,
        tlsCertFile: if (tlsEnabled) { tlsCertFile } else { "" },
        tlsKeyFile: if (tlsEnabled) { tlsKeyFile } else { "" },
        // 协商 HTTP/2（writeTimeout 已放宽，弱网大文件截断的根因已消除，
        // 实测弱网 Chrome/curl 拉 50MB asset 均完整）
        alpnProtocols: ["h2", "http/1.1"],
        ))

    // issue #24：运行期 Swagger 与 contracts/openapi/lanlu.v1.json 使用同一份元信息。
    app.swagger(contractSwaggerInfo())

    installObservabilityMiddleware(app)
    installFrontendFallbackMiddleware(app)

    // 覆盖 ignite 默认 404 handler：默认实现用 sendString 输出 "Cannot GET /"，
    // 会先把 content-type: text/plain 写入响应。frontendFallbackMiddleware 随后
    // 服务静态 HTML 时再追加 text/html，两个值拼成
    // "text/plain; charset=utf-8,text/html; charset=utf-8"。
    // 空 handler 保持 404 状态码交给 fallback 中间件接管，不再污染响应头。
    // API 路径的 404 用统一 JSON（前端/客户端不需要解析 text/plain）；
    // 非 API 路径保持空 handler，交给 frontendFallbackMiddleware 处理静态资源。
    app.notFound({ ctx =>
        if (ctx.path.startsWith("/api/")) {
            ctx.status(404)
            ctx.json("{\"code\":404,\"message\":\"Not Found\",\"data\":null}")
        }
    })

    Routes.register(app)
    return app
}
