package lanlu.routes

import ignite.*
import lanlu.routes.api.*

/**
 * 路由注册模块
 * 负责统一注册所有路由
 */
public class Routes {
    /**
     * 注册所有路由
     */
    public static func register(router: App) {
        // 注册所有 API 路由（包括 /api/info）
        // 注意：避免在这里重复单独注册子模块，否则会触发 Ignite 路由冲突
        registerApiRoutes(router)

        // issue #24：为 P0 路由挂载契约元数据（summary/tags/parameters/responses），
        // 导出 OpenAPI 与运行期 Swagger 共用同一份 RouteOption。未登记的 P0 路由会
        // 以 ignite 默认的 200 OK 出现在导出物中，由 tools.xtask contract check 阻断。
        let _ = attachContractMetadata(router)
    }
}
