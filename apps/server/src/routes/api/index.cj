package lanlu.routes.api

import ignite.*
import lanlu.contexts.system.interfaces.http.DbExplainController
import lanlu.contexts.system.interfaces.http.InfoController
import lanlu.contexts.system.interfaces.http.SystemSettingsController
import lanlu.infrastructure.middleware.*
import lanlu.shared.config.*
import lanlu.shared.views.*

/**
 * API路由注册
 */
public func registerApiRoutes(router: App) {
    // 注册档案相关路由
    ArchiveRoutes.configure(router)

    // 注册搜索相关路由
    SearchRoutes.configure(router)

    // 注册推荐相关路由
    RecommendationRoutes.configure(router)

    // 注册分类相关路由
    registerCategoryRoutes(router)

    // 注册插件相关路由
    registerPluginsRoutes(router)

    // 注册在线源相关路由
    registerSourcePluginsRoutes(router)

    // 注册在线源收藏（加入分类）路由
    registerSourceLibraryRoutes(router)

    // 注册TaskPool相关路由（任务管理）
    registerTaskPoolRoutes(router)

    // 注册单行本相关路由
    registerTankoubonRoutes(router)

    // 注册认证/用户token相关路由
    registerAuthRoutes(router)

    // 注册标签路由
    registerTagRoutes(router)

    // 注册智能分类路由
    registerSmartFilterRoutes(router)

    // 注册Cron定时任务路由
    registerCronRoutes(router)

    // 注册系统设置路由
    registerSystemSettingsRoutes(router)

    // 注册内置 AI 助手路由
    registerAssistantRoutes(router)

    // 注册用户统计路由
    UserRoutes.configure(router)

    // 注册资源文件路由
    AssetsRoutes.configure(router)

    // 注册 DB EXPLAIN 观测路由（admin）
    registerDbExplainRoutes(router)

    // 注册服务器信息路由
    router.get("/api/info", { ctx =>
        InfoController.getServerInfo(ctx)
    })

    // 健康检查（免鉴权，供容器编排/反代探活；只做轻量只读探测）
    router.get("/api/health", { ctx =>
        var dbOk = false
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let probe = db.rawOne<Int64>("SELECT 1", [], { r => r.getInt64(0) })
                    dbOk = probe.isSome()
                } catch (_: Exception) {
                    dbOk = false
                }
            case None =>
                dbOk = false
        }
        let dbState = if (dbOk) { "ok" } else { "down" }
        let overall = if (dbOk) { "ok" } else { "degraded" }
        let status = if (dbOk) { 200u16 } else { 503u16 }
        ctx.status(status)
        ctx.json("{\"status\":\"" + overall + "\",\"db\":\"" + dbState + "\"}")
    })
}

/**
 * 注册 DB EXPLAIN 观测路由（admin）
 */
private func registerDbExplainRoutes(router: App) {
    let dbExplain = router.group("/api/admin/db")
    dbExplain.use(AuthMiddleware.requireAdminMiddleware())

    dbExplain.post("/explain", audited("db.admin.explain", { ctx =>
        DbExplainController.explain(ctx)
    }, riskLevel: 2))
}

/**
 * 注册系统设置路由
 */
private func registerSystemSettingsRoutes(router: App) {
    // Canonical admin paths
    registerSystemSettingsRoutesAt(router, "/api/admin/system/settings")
}

private func registerSystemSettingsRoutesAt(router: App, basePath: String) {
    let settings = router.group(basePath)
    settings.use(AuthMiddleware.requireAdminMiddleware())

    // 获取所有设置
    settings.get("", { ctx =>
        SystemSettingsController.getAllSettings(ctx)
    })

    // 更新单个设置
    settings.put("", audited("system.settings.update", { ctx =>
        SystemSettingsController.updateSetting(ctx)
    }, riskLevel: 2))

    // 批量更新设置
    settings.put("/batch", audited("system.settings.batch_update", { ctx =>
        SystemSettingsController.updateSettings(ctx)
    }, riskLevel: 2))

    // 获取设置分类
    settings.get("/categories", { ctx =>
        SystemSettingsController.getCategories(ctx)
    })

    // 重新加载设置缓存
    settings.post("/reload", audited("system.settings.reload", { ctx =>
        SystemSettingsController.reloadCache(ctx)
    }, riskLevel: 2))
}
