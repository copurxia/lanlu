package lanlu.routes.api

import ignite.*
import lanlu.contexts.asset.interfaces.http.AssetController
import lanlu.contexts.asset.interfaces.http.AssetUploadController
import lanlu.infrastructure.middleware.*

private func withUser(action: (Ctx, Int64) -> Unit): Handler {
    { ctx =>
        match (AuthMiddleware.requireUser(ctx)) {
            case Some(userId) => action(ctx, userId)
            case None => return
        }
    }
}

/**
 * Asset routes module
 */
public class AssetsRoutes {
    public static func configure(router: App) {
        let assets = router.group("/api/assets")
        assets.use(AuthMiddleware.requiredAuthMiddleware())

        assets.get("/:id", { ctx =>
            AssetController.getAsset(ctx)
        })

        assets.post("/upload/init", audited("asset.upload.init", withUser({ ctx, userId =>
            AssetUploadController.initUpload(ctx, userId)
        }), riskLevel: 2))

        assets.put("/upload/chunk", audited("asset.upload.chunk", withUser({ ctx, userId =>
            AssetUploadController.uploadChunk(ctx, userId)
        }), riskLevel: 3))

        assets.delete("/upload/:taskId", audited("asset.upload.cancel", withUser({ ctx, userId =>
            AssetUploadController.cancelUpload(ctx, userId)
        }), riskLevel: 3))
    }
}
