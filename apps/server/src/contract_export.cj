package lanlu

import ignite.*
import lanlu.routes.Routes
import std.fs.{File, Path}

/**
 * OpenAPI 契约导出（issue #24）。
 *
 * 调用链：Routes.register(app) → app.router.getRoutes() → SwaggerGenerator.generate()。
 * 不初始化数据库/迁移/KV，也不启动 HTTP 服务；由 main() 在 DB 初始化前按
 * LANLU_EXPORT_CONTRACT 环境变量早退调用。
 *
 * 注意：ignite 的 SwaggerGenerator 接收 ArrayList<Route> 而不是 interfaceSpecs()；
 * 二者同源（interfaceSpecs 也是遍历同一路由表并读取 RouteOption）。
 * 生成物路径的排序/缩进由 tools/xtask/contract.py 规范化后再入库。
 */
public func exportContract(outPath: String): Int64 {
    let app = App(config: Config(
        appName: "lanlu",
        appVersion: "contract-export",
        enableSwagger: true,
        enablePrintSwaggerUrl: false,
        enableBannerSignature: false,
        enableNetworkChangeNotice: false
    ))

    Routes.register(app)

    let routeCount = app.router.getRoutes().size
    let json = SwaggerGenerator(contractSwaggerInfo(), app.router.getRoutes()).generate()
    File.writeTo(Path(outPath), json.toArray())
    println("contract exported: ${outPath} (${routeCount} routes)")
    return 0
}

/**
 * 运行期 /swagger 与导出 artifact 共用同一份元信息，避免两处漂移。
 */
public func contractSwaggerInfo(): SwaggerInfo {
    SwaggerInfo(
        title: "Lanlu API",
        description: "Lanlu 漫画归档管理 API（由 ignite RouteOption 生成，v1 只允许追加字段）",
        version: "1.0.0"
    )
}
