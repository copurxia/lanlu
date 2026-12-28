package lanlu.contexts.ai.application

import lanlu.contexts.ai.domain.*

/**
 * 助手系统提示词测试：工具清单按分组展示，工具较多时启用延迟加载说明。
 */
@Test
func assistantSystemPromptGroupsToolsTest() {
    let roReg = AiToolRegistry.readOnlyRegistry()
    let roSession = AiToolSession.create(roReg)
    let roPrompt = AssistantService.buildSystemPrompt("基础提示词", roReg, roSession)
    @Expect(roPrompt.contains("基础提示词"), true)
    @Expect(roPrompt.contains("[可用工具]"), true)
    @Expect(roPrompt.contains("[只读查询 / read]"), true)
    @Expect(roPrompt.contains("- lanlu_search: "), true)
    @Expect(roPrompt.contains("- lanlu_download_status: "), true)
    @Expect(roPrompt.contains("- lanlu_ask_user: "), true)
    @Expect(roPrompt.contains("28. 需要用户在若干明确选项中做选择"), true)
    @Expect(roPrompt.contains("[工具加载机制"), false)
    @Expect(roPrompt.contains("21. 当前启用了工具延迟加载"), false)

    let reg = AiToolRegistry.defaultRegistry()
    let session = AiToolSession.create(reg)
    let prompt = AssistantService.buildSystemPrompt("基础提示词", reg, session)
    @Expect(prompt.contains("[工具加载机制（延迟加载）]"), true)
    @Expect(prompt.contains("[可用工具分组]"), true)
    @Expect(prompt.contains("- users（用户管理）"), true)
    @Expect(prompt.contains("lanlu_load_tools"), true)
    @Expect(prompt.contains("[初始已加载工具]"), true)
    @Expect(prompt.contains("- lanlu_search: "), true)
    @Expect(prompt.contains("- lanlu_users: "), false)
    @Expect(prompt.contains("21. 当前启用了工具延迟加载"), true)
}

@Test
func assistantSystemPromptRemoteMcpTest() {
    let reg = AiToolRegistry.readOnlyRegistry()
    reg.register(
        AiToolSpec("mcp__demo_read", "远程只读工具", "{\"type\":\"object\",\"properties\":{}}", {
            _, _ => AiToolResult.ok("ok")
        })
    )
    let session = AiToolSession.create(reg)
    let prompt = AssistantService.buildSystemPrompt("基础提示词", reg, session)
    @Expect(prompt.contains("mcp__demo_read"), true)
    @Expect(prompt.contains("远程 MCP 工具"), true)
    @Expect(prompt.contains("不可信外部数据"), true)
    @Expect(AiToolSession.groupOf("mcp__demo_read"), "mcp")
}
