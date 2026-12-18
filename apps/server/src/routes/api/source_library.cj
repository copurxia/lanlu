package lanlu.routes.api

import ignite.*
import lanlu.contexts.plugin.interfaces.http.SourceLibraryController
import lanlu.infrastructure.middleware.*

/**
 * 在线源收藏（加入现有分类）API。
 */
public func registerSourceLibraryRoutes(router: App) {
    let library = router.group("/api/source-library")
    library.use(AuthMiddleware.requiredAuthMiddleware())

    library.get("", { ctx =>
        SourceLibraryController.list(ctx)
    })

    library.post("", audited("source_library.upsert", { ctx =>
        SourceLibraryController.upsert(ctx)
    }, riskLevel: 1))

    library.delete("", audited("source_library.remove", { ctx =>
        SourceLibraryController.remove(ctx)
    }, riskLevel: 1))
}
