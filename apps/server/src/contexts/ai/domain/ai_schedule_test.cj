package lanlu.contexts.ai.domain

/**
 * AI 定时任务参数编解码与定时任务工具集裁剪测试。
 */
@Test
func aiScheduleParamsRoundTripTest() {
    let rawPrompt = "每日早报\n包含\"引号\"、反斜杠\\ 与中文"
    let encoded = AiScheduleParamsUtil.encode(rawPrompt, "简洁明了", 42, true)
    let decoded = AiScheduleParamsUtil.decode(encoded)
    @Expect(decoded.prompt, rawPrompt)
    @Expect(decoded.systemPrompt, "简洁明了")
    @Expect(decoded.userId, 42)
    @Expect(decoded.allowWrite, true)
    @Expect(AiScheduleParamsUtil.userIdOf(encoded), 42)
}

@Test
func aiScheduleParamsDecodeDefaultsAndAliasesTest() {
    let empty = AiScheduleParamsUtil.decode("{}")
    @Expect(empty.prompt, "")
    @Expect(empty.systemPrompt, "")
    @Expect(empty.userId, 0)
    @Expect(empty.allowWrite, false)
    let alias = AiScheduleParamsUtil.decode("{\"prompt\":\"p\",\"system_prompt\":\"s\",\"user_id\":\"7\",\"allow_write\":true}")
    @Expect(alias.prompt, "p")
    @Expect(alias.systemPrompt, "s")
    @Expect(alias.userId, 7)
    @Expect(alias.allowWrite, true)
    let invalid = AiScheduleParamsUtil.decode("{\"prompt\":\"p\",\"userId\":\"-5\",\"allowWrite\":\"no\"}")
    @Expect(invalid.userId, 0)
    @Expect(invalid.allowWrite, false)
}

@Test
func aiScheduledRegistryToolFilterTest() {
    let readOnly = AiToolRegistry.scheduledRegistry(false)
    @Expect(readOnly.size(), 12)
    @Expect(readOnly.get("lanlu_search").isSome(), true)
    @Expect(readOnly.get("lanlu_download_status").isSome(), true)
    @Expect(readOnly.get("lanlu_stats").isSome(), true)
    @Expect(!readOnly.get("lanlu_set_favorite").isSome(), true)
    @Expect(!readOnly.get("lanlu_scrape_metadata").isSome(), true)
    let write = AiToolRegistry.scheduledRegistry(true)
    @Expect(write.get("lanlu_search").isSome(), true)
    @Expect(write.get("lanlu_set_favorite").isSome(), true)
    @Expect(write.get("lanlu_scrape_metadata").isSome(), true)
    @Expect(write.get("lanlu_plugins").isSome(), true)
    // 破坏性/需确认操作、调度与插件管理、AI 定时任务自身管理均不应暴露给定时运行
    @Expect(!write.get("lanlu_delete_archive").isSome(), true)
    @Expect(!write.get("lanlu_tankoubon_delete").isSome(), true)
    @Expect(!write.get("lanlu_source_library_remove").isSome(), true)
    @Expect(!write.get("lanlu_plugin_delete").isSome(), true)
    @Expect(!write.get("lanlu_plugin_install").isSome(), true)
    @Expect(!write.get("lanlu_plugin_wasip1_guide").isSome(), true)
    @Expect(!write.get("lanlu_plugin_wasip1_install").isSome(), true)
    @Expect(!write.get("lanlu_cron_delete").isSome(), true)
    @Expect(!write.get("lanlu_cron_create").isSome(), true)
    @Expect(!write.get("lanlu_cron_service").isSome(), true)
    @Expect(!write.get("lanlu_ai_schedule_create").isSome(), true)
    @Expect(!write.get("lanlu_ai_schedule_delete").isSome(), true)
    @Expect(!write.get("lanlu_task_cancel").isSome(), true)
    @Expect(!write.get("lanlu_update_system_settings").isSome(), true)
    @Expect(write.get("lanlu_download_status").isSome(), true)
    @Expect(write.size() < AiToolRegistry.defaultRegistry().size(), true)
}
