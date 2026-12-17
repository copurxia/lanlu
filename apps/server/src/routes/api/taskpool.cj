package lanlu.routes.api

import ignite.*
import lanlu.contexts.task.interfaces.http.TaskPoolController
import lanlu.infrastructure.middleware.*

/**
 * TaskPool API路由
 */
public func registerTaskPoolRoutes(router: App) {
    // Canonical admin paths
    registerTaskPoolRoutesAt(router, "/api/admin/taskpool")
}

private func adminOnly(handler: Handler): Handler {
    { ctx =>
        match (AuthMiddleware.requireAdmin(ctx)) {
            case Some(_) => handler(ctx)
            case None => ()
        }
    }
}

private func registerTaskPoolRoutesAt(router: App, basePath: String) {
    let taskpool = router.group(basePath)
    // 认证在组级统一完成；管理接口在各自路由上再校验管理员。
    // 任务详情与详情 SSE 允许任务所有者（upload_user_id == 当前用户）访问，
    // 否则普通用户上传后无法通过现有任务查询/SSE 链路获得反馈。
    taskpool.use(AuthMiddleware.requiredAuthMiddleware())

    // ========== 任务管理API ==========

    // 任务列表 SSE 流（按筛选与分页聚合）
    taskpool.get("/tasks", adminOnly({ ctx =>
        TaskPoolController.getTasks(ctx)
    }))

    // 调度器可观测性指标快照（只读；必须注册在 /:taskId 之前，避免被动态路由吃掉）
    taskpool.get("/metrics", adminOnly({ ctx =>
        TaskPoolController.getMetrics(ctx)
    }))

    // 获取任务详情（管理员或任务所有者）
    taskpool.get("/:taskId", { ctx =>
        TaskPoolController.getTaskDetail(ctx)
    })

    // 任务详情SSE流（管理员或任务所有者）
    taskpool.get("/:taskId/stream", { ctx =>
        TaskPoolController.streamTask(ctx)
    })

    // 取消单个任务
    taskpool.post("/:taskId/cancel", adminOnly(audited("taskpool.task.cancel", { ctx =>
        TaskPoolController.cancelTask(ctx)
    }, riskLevel: 2)))

    // 重试失败的任务
    taskpool.post("/:taskId/retry", adminOnly(audited("taskpool.task.retry", { ctx =>
        TaskPoolController.retryTask(ctx)
    }, riskLevel: 2)))

    // 响应运行中任务的 RPC 选择请求（用于 metadata preview 人工选择）
    taskpool.post("/:taskId/rpc/select", adminOnly(audited("taskpool.task.rpc_select", { ctx =>
        TaskPoolController.respondRpcSelect(ctx)
    }, riskLevel: 2)))

    // 更新任务进度
    taskpool.put("/:taskId/progress", adminOnly(audited("taskpool.task.progress", { ctx =>
        TaskPoolController.updateTaskProgress(ctx)
    }, riskLevel: 3)))
}
