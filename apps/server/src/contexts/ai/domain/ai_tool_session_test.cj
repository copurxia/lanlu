package lanlu.contexts.ai.domain

/**
 * 工具分组与延迟加载测试：阈值、初始工具、按分组/工具加载、权限边界与错误提示。
 */
@Test
func aiToolSessionThresholdAndLazyLoadTest() {
    @Expect(AiToolSession.shouldDefer(16), false)
    @Expect(AiToolSession.shouldDefer(17), true)
    let reg = AiToolRegistry.defaultRegistry()
    let session = AiToolSession.create(reg)
    @Expect(session.isLazy(), true)
    // 初始仅 read 13 个只读工具 + loader
    @Expect(session.availableTools().size, 14)
    @Expect(session.canExecute("lanlu_search"), true)
    @Expect(session.canExecute("lanlu_users"), false)
    @Expect(session.isLoader(AiToolSession.loaderToolName), true)
    // 分组摘要覆盖 11 个权限分组
    let summaries = session.groupSummaries()
    @Expect(summaries.size, 11)
    var sawUsers = false
    for (s in summaries) {
        if (s.key == "users") {
            sawUsers = true
            @Expect(s.toolNames.size, 5)
        }
    }
    @Expect(sawUsers, true)
    // 按分组加载
    let loaded = session.loadFromArguments("{\"groups\":[\"users\"]}")
    @Expect(loaded.isError, false)
    @Expect(loaded.text.contains("users"), true)
    @Expect(session.canExecute("lanlu_users"), true)
    @Expect(session.canExecute("lanlu_user_delete"), true)
    @Expect(session.canExecute("lanlu_system_settings"), false)
    @Expect(session.availableTools().size, 19)
    // 按具体工具名加载（单值字符串也兼容）
    let loadedTool = session.loadFromArguments("{\"tools\":\"lanlu_system_settings\"}")
    @Expect(loadedTool.isError, false)
    @Expect(session.canExecute("lanlu_system_settings"), true)
    // 未知分组/工具返回错误并列出可用分组
    let unknown = session.loadFromArguments("{\"groups\":[\"nope\"],\"tools\":[\"lanlu_not_exists\"]}")
    @Expect(unknown.isError, true)
    @Expect(unknown.text.contains("可用分组"), true)
    // 空参数提示
    let empty = session.loadFromArguments("{}")
    @Expect(empty.isError, true)
    @Expect(empty.text.contains("请至少指定"), true)
}

@Test
func aiToolSessionSmallRegistryNoDeferTest() {
    let reg = AiToolRegistry.readOnlyRegistry()
    let session = AiToolSession.create(reg)
    @Expect(session.isLazy(), false)
    @Expect(session.availableTools().size, 13)
    @Expect(session.isLoader(AiToolSession.loaderToolName), false)
    @Expect(session.canExecute("lanlu_search"), true)
    // 未启用延迟加载时不暴露 loader，调用加载器只返回提示
    let r = session.loadFromArguments("{\"groups\":[\"read\"]}")
    @Expect(r.isError, false)
    let summaries = session.groupSummaries()
    @Expect(summaries.size, 1)
    @Expect(summaries[0].key, "read")
}

@Test
func aiToolSessionPermissionFilteredRegistryTest() {
    // 仅 plugins 权限：13 个工具 <= 16，不启用延迟加载
    let reg = AiToolRegistry.defaultRegistry().filteredForPermissions("plugins")
    let session = AiToolSession.create(reg)
    @Expect(session.isLazy(), false)
    @Expect(session.availableTools().size, 13)
    // 未启用延迟加载时所有工具已直接提供，调用加载器只返回提示
    let noop = session.loadFromArguments("{\"groups\":[\"users\"]}")
    @Expect(noop.isError, false)
    // read + plugins + users = 30 > 16，启用延迟加载
    let multi = AiToolRegistry.defaultRegistry().filteredForPermissions("read,plugins,users")
    let multiSession = AiToolSession.create(multi)
    @Expect(multiSession.isLazy(), true)
    @Expect(multiSession.availableTools().size, 14)
    @Expect(multiSession.canExecute("lanlu_plugins"), false)
    let loadPlugins = multiSession.loadFromArguments("{\"groups\":[\"plugins\"]}")
    @Expect(loadPlugins.isError, false)
    @Expect(multiSession.canExecute("lanlu_plugins"), true)
    @Expect(multiSession.canExecute("lanlu_users"), false)
    // 未授权分组不能被加载，仍不可执行
    let loadSystem = multiSession.loadFromArguments("{\"groups\":[\"system\"]}")
    @Expect(loadSystem.isError, true)
    @Expect(multiSession.canExecute("lanlu_system_settings"), false)
    @Expect(multiSession.canExecute("lanlu_users"), false)
}
