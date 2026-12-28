package lanlu.routes.api

import ignite.*
import lanlu.contexts.ai.interfaces.http.AssistantController
import lanlu.infrastructure.middleware.*

/**
 * 内置 AI 助手路由：需要登录；对话接口走审计。
 */
public func registerAssistantRoutes(router: App) {
    let assistant = router.group("/api/assistant")
    assistant.use(AuthMiddleware.requiredAuthMiddleware())

    assistant.get("/status", {
        ctx => AssistantController.getStatus(ctx)
    })

    assistant.post("/chat", audited("assistant.chat", {
        ctx => AssistantController.chat(ctx)
    }, riskLevel: 1))

    assistant.post("/attachments", audited("assistant.upload_attachment", {
        ctx => AssistantController.uploadAttachment(ctx)
    }, riskLevel: 1))

    assistant.get("/attachments/:id", {
        ctx => AssistantController.getAttachment(ctx)
    })

    assistant.get("/conversations", {
        ctx => AssistantController.listConversations(ctx)
    })

    assistant.get("/conversations/:id", {
        ctx => AssistantController.getConversation(ctx)
    })

    assistant.delete("/conversations/:id", {
        ctx => AssistantController.deleteConversation(ctx)
    })
}
