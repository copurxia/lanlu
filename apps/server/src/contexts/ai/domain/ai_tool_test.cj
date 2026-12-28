package lanlu.contexts.ai.domain

import std.collection.ArrayList

/**
 * 工具注册表基础行为测试：默认只注册只读工具、未知工具返回错误而非抛异常。
 */
@Test
func aiToolRegistryDefaultHasSearchTest() {
    let reg = AiToolRegistry.defaultRegistry()
    // 13 个只读 + 24 个写操作 + 23 个运维/刮削 + 6 个 AI 定时任务 + 4 个 WASIP1 + 18 个管理/批量
    @Expect(reg.size(), 88)
    @Expect(reg.get("lanlu_search").isSome())
    @Expect(reg.get("lanlu_stats").isSome())
    @Expect(reg.get("lanlu_archive_detail").isSome())
    @Expect(reg.get("lanlu_categories").isSome())
    @Expect(reg.get("lanlu_tags").isSome())
    @Expect(reg.get("lanlu_tankoubons").isSome())
    @Expect(reg.get("lanlu_recommendations").isSome())
    @Expect(reg.get("lanlu_smart_filters").isSome())
    @Expect(reg.get("lanlu_source_library").isSome())
    @Expect(reg.get("lanlu_server_info").isSome())
    @Expect(reg.get("lanlu_account_info").isSome())
    @Expect(reg.get("lanlu_download_status").isSome())
    @Expect(reg.get("lanlu_ask_user").isSome())
    @Expect(reg.get("lanlu_set_favorite").isSome())
    @Expect(reg.get("lanlu_set_read_status").isSome())
    @Expect(reg.get("lanlu_update_progress").isSome())
    @Expect(reg.get("lanlu_update_archive_metadata").isSome())
    @Expect(reg.get("lanlu_tankoubon_create").isSome())
    @Expect(reg.get("lanlu_tankoubon_update").isSome())
    @Expect(reg.get("lanlu_tankoubon_delete").isSome())
    @Expect(reg.get("lanlu_tankoubon_archives").isSome())
    @Expect(reg.get("lanlu_source_library_add").isSome())
    @Expect(reg.get("lanlu_source_library_remove").isSome())
    @Expect(reg.get("lanlu_delete_archive").isSome())
    @Expect(reg.get("lanlu_category_create").isSome())
    @Expect(reg.get("lanlu_category_update").isSome())
    @Expect(reg.get("lanlu_category_delete").isSome())
    @Expect(reg.get("lanlu_scan_categories").isSome())
    @Expect(reg.get("lanlu_smart_filter_create").isSome())
    @Expect(reg.get("lanlu_smart_filter_update").isSome())
    @Expect(reg.get("lanlu_smart_filter_delete").isSome())
    @Expect(reg.get("lanlu_smart_filter_toggle").isSome())
    @Expect(reg.get("lanlu_tag_create").isSome())
    @Expect(reg.get("lanlu_tag_update").isSome())
    @Expect(reg.get("lanlu_tag_delete").isSome())
    @Expect(reg.get("lanlu_plugins").isSome())
    @Expect(reg.get("lanlu_plugin_catalog").isSome())
    @Expect(reg.get("lanlu_plugin_set_enabled").isSome())
    @Expect(reg.get("lanlu_plugin_update_config").isSome())
    @Expect(reg.get("lanlu_plugin_install").isSome())
    @Expect(reg.get("lanlu_plugin_update").isSome())
    @Expect(reg.get("lanlu_plugin_check_update").isSome())
    @Expect(reg.get("lanlu_plugin_delete").isSome())
    @Expect(reg.get("lanlu_plugin_scan").isSome())
    @Expect(reg.get("lanlu_cron_tasks").isSome())
    @Expect(reg.get("lanlu_cron_validate").isSome())
    @Expect(reg.get("lanlu_cron_create").isSome())
    @Expect(reg.get("lanlu_cron_update").isSome())
    @Expect(reg.get("lanlu_cron_delete").isSome())
    @Expect(reg.get("lanlu_cron_set_enabled").isSome())
    @Expect(reg.get("lanlu_cron_trigger").isSome())
    @Expect(reg.get("lanlu_cron_service").isSome())
    @Expect(reg.get("lanlu_tasks").isSome())
    @Expect(reg.get("lanlu_task_cancel").isSome())
    @Expect(reg.get("lanlu_task_retry").isSome())
    @Expect(reg.get("lanlu_scrape_metadata").isSome())
    @Expect(reg.get("lanlu_ai_schedules").isSome())
    @Expect(reg.get("lanlu_ai_schedule_create").isSome())
    @Expect(reg.get("lanlu_ai_schedule_update").isSome())
    @Expect(reg.get("lanlu_ai_schedule_delete").isSome())
    @Expect(reg.get("lanlu_ai_schedule_run").isSome())
    @Expect(reg.get("lanlu_ai_schedule_runs").isSome())
    @Expect(reg.get("lanlu_plugin_wasip1_guide").isSome())
    @Expect(reg.get("lanlu_plugin_wasip1_build").isSome())
    @Expect(reg.get("lanlu_plugin_wasip1_install").isSome())
    @Expect(reg.get("lanlu_plugin_wasip1_source").isSome())
    @Expect(reg.get("lanlu_archive_files").isSome())
    @Expect(reg.get("lanlu_archive_assets").isSome())
    @Expect(reg.get("lanlu_delete_archive_asset").isSome())
    @Expect(reg.get("lanlu_users").isSome())
    @Expect(reg.get("lanlu_user_create").isSome())
    @Expect(reg.get("lanlu_user_update_role").isSome())
    @Expect(reg.get("lanlu_user_delete").isSome())
    @Expect(reg.get("lanlu_user_reset_password").isSome())
    @Expect(reg.get("lanlu_system_settings").isSome())
    @Expect(reg.get("lanlu_update_system_setting").isSome())
    @Expect(reg.get("lanlu_update_system_settings").isSome())
    @Expect(reg.get("lanlu_reload_system_settings").isSome())
    @Expect(reg.get("lanlu_source_plugins").isSome())
    @Expect(reg.get("lanlu_source_browse").isSome())
    @Expect(reg.get("lanlu_source_download").isSome())
    @Expect(reg.get("lanlu_batch_archive_action").isSome())
    @Expect(reg.get("lanlu_batch_delete_archives").isSome())
    @Expect(reg.get("lanlu_download_url").isSome())
    @Expect(reg.get("lanlu_smart_filter_reorder").isSome())
    @Expect(reg.get("lanlu_task_metrics").isSome())
    @Expect(reg.get("lanlu_task_rpc_select").isSome())
    @Expect(reg.get("lanlu_db_explain").isSome())
    @Expect(!reg.get("missing_tool").isSome())
    @Expect(reg.list().size, 88)
    var hasSearch = false
    for (spec in reg.list()) {
        if (spec.name == "lanlu_search") {
            hasSearch = true
        }
    }
    @Expect(hasSearch, true)
}

@Test
func aiToolRegistryUnknownToolReturnsErrorTest() {
    let reg = AiToolRegistry()
    let result = reg.execute("nope", "{}", 1)
    @Expect(result.isError, true)
    @Expect(result.text.contains("Unknown tool"), true)
}

@Test
func aiToolRegistryCustomToolExecutionTest() {
    let reg = AiToolRegistry()
    reg.register(AiToolSpec("echo", "echo args", "{\"type\":\"object\"}", {
        args, userId => AiToolResult.ok("args=${args};user=${userId}")
    }))
    @Expect(reg.size(), 1)
    let ok = reg.execute("echo", "{\"x\":1}", 42)
    @Expect(ok.isError, false)
    @Expect(ok.text, "args={\"x\":1};user=42")
}

@Test
func aiToolResultAttachmentsTest() {
    let items = ArrayList<AiAttachment>()
    items.add(AiAttachment("archive", "a1", "海风来信", "summary", "t1,t2", 9, 12))
    let result = AiToolResult.okWithAttachments("{}", items)
    @Expect(result.isError, false)
    @Expect(result.attachments.size, 1)
    @Expect(result.attachments[0].kind, "archive")
    @Expect(result.attachments[0].id, "a1")
    @Expect(result.attachments[0].coverAssetId, 9)
    @Expect(result.attachments[0].pagecount, 12)
    @Expect(AiToolResult.ok("x").attachments.size, 0)
    @Expect(AiToolResult.error("x").attachments.size, 0)
}

@Test
func aiToolSearchAllowsEmptyQueryTest() {
    // 用户问「库里有多少本」时模型可能只传 count/空 query，不应再报缺少必填参数。
    let reg = AiToolRegistry.defaultRegistry()
    let result = reg.execute("lanlu_search", "{\"query\":\"\",\"count\":1}", 1)
    @Expect(result.text.contains("Missing required parameter"), false)
}

@Test
func aiToolSearchWildcardIsAcceptedTest() {
    // 通配符 * 等价于空查询，不能被当作关键词导致 total=0，也不能报缺少参数。
    let reg = AiToolRegistry.defaultRegistry()
    let result = reg.execute("lanlu_search", "{\"query\":\"*\"}", 1)
    @Expect(result.text.contains("Missing required parameter"), false)
}

@Test
func aiToolArchiveDetailRequiresArcidTest() {
    let reg = AiToolRegistry.defaultRegistry()
    let result = reg.execute("lanlu_archive_detail", "{}", 1)
    @Expect(result.isError, true)
    @Expect(result.text.contains("Missing required parameter: arcid"), true)
}

@Test
func aiToolRegistryThrowingToolBecomesErrorTest() {
    let reg = AiToolRegistry()
    reg.register(AiToolSpec("boom", "throws", "{}", {
        _, _ => throw Exception("kaboom")
    }))
    let result = reg.execute("boom", "{}", 0)
    @Expect(result.isError, true)
    @Expect(result.text.contains("Tool boom failed"), true)
}

@Test
func aiToolWriteToolsRequireLoginTest() {
    let reg = AiToolRegistry.defaultRegistry()
    let names = ["lanlu_set_favorite", "lanlu_set_read_status", "lanlu_update_progress", "lanlu_update_archive_metadata", "lanlu_tankoubon_create", "lanlu_source_library_add"]
    for (name in names) {
        let result = reg.execute(name, "{}", 0)
        @Expect(result.isError, true)
        @Expect(result.text.contains("需要登录"), true)
    }
}

@Test
func aiToolAdminToolsRequireAdminTest() {
    let reg = AiToolRegistry.defaultRegistry()
    let names = ["lanlu_delete_archive", "lanlu_category_create", "lanlu_scan_categories", "lanlu_smart_filter_create", "lanlu_tag_create"]
    for (name in names) {
        let result = reg.execute(name, "{}", 999999)
        @Expect(result.isError, true)
        @Expect(result.text.contains("仅管理员"), true)
    }
}

@Test
func aiToolWriteToolsValidateParametersTest() {
    let reg = AiToolRegistry.defaultRegistry()
    // 收藏：缺 target / 非法 target 在访问数据库前即报错
    let favoriteMissing = reg.execute("lanlu_set_favorite", "{\"id\":\"x\"}", 1)
    @Expect(favoriteMissing.isError, true)
    @Expect(favoriteMissing.text.contains("Missing required parameter: target"), true)
    let favoriteInvalid = reg.execute("lanlu_set_favorite", "{\"target\":\"bad\",\"id\":\"x\"}", 1)
    @Expect(favoriteInvalid.isError, true)
    @Expect(favoriteInvalid.text.contains("Invalid target"), true)
    // 已读状态：缺 is_new / read
    let readStatus = reg.execute("lanlu_set_read_status", "{\"id\":\"x\"}", 1)
    @Expect(readStatus.isError, true)
    @Expect(readStatus.text.contains("Missing required parameter: is_new"), true)
    // 进度：负数页码
    let progress = reg.execute("lanlu_update_progress", "{\"id\":\"x\",\"page\":-1}", 1)
    @Expect(progress.isError, true)
    @Expect(progress.text.contains("Invalid page number"), true)
    // 归档元数据：在线源只读
    let metadata = reg.execute("lanlu_update_archive_metadata", "{\"arcid\":\"source:ns:1\",\"title\":\"x\"}", 1)
    @Expect(metadata.isError, true)
    @Expect(metadata.text.contains("只读"), true)
    // 合集创建：缺名称
    let tankoubonCreate = reg.execute("lanlu_tankoubon_create", "{}", 1)
    @Expect(tankoubonCreate.isError, true)
    @Expect(tankoubonCreate.text.contains("Missing required parameter: name"), true)
    // 在线源收藏：缺必填字段
    let sourceAdd = reg.execute("lanlu_source_library_add", "{}", 1)
    @Expect(sourceAdd.isError, true)
    @Expect(sourceAdd.text.contains("Missing required parameter"), true)
}

@Test
func aiToolOpsAdminToolsRequireAdminTest() {
    let reg = AiToolRegistry.defaultRegistry()
    let names = [
        "lanlu_plugins", "lanlu_plugin_catalog", "lanlu_plugin_set_enabled",
        "lanlu_plugin_update_config", "lanlu_plugin_delete", "lanlu_plugin_scan",
        "lanlu_cron_tasks", "lanlu_cron_validate", "lanlu_cron_create",
        "lanlu_cron_update", "lanlu_cron_delete", "lanlu_cron_trigger",
        "lanlu_cron_service", "lanlu_tasks", "lanlu_task_cancel", "lanlu_task_retry",
        "lanlu_plugin_wasip1_guide", "lanlu_plugin_wasip1_build",
        "lanlu_plugin_wasip1_install", "lanlu_plugin_wasip1_source"
    ]
    for (name in names) {
        let result = reg.execute(name, "{}", 999999)
        @Expect(result.isError, true)
        @Expect(result.text.contains("仅管理员"), true)
    }
}

@Test
func aiToolOpsAdminToolsRequireLoginTest() {
    let reg = AiToolRegistry.defaultRegistry()
    let plugins = reg.execute("lanlu_plugins", "{}", 0)
    @Expect(plugins.isError, true)
    @Expect(plugins.text.contains("需要登录"), true)
    let cron = reg.execute("lanlu_cron_tasks", "{}", 0)
    @Expect(cron.isError, true)
    @Expect(cron.text.contains("需要登录"), true)
    let tasks = reg.execute("lanlu_tasks", "{}", 0)
    @Expect(tasks.isError, true)
    @Expect(tasks.text.contains("需要登录"), true)
}

@Test
func aiToolScrapeMetadataRequiresLoginAndValidatesArgsTest() {
    let reg = AiToolRegistry.defaultRegistry()
    let anonymous = reg.execute("lanlu_scrape_metadata", "{}", 0)
    @Expect(anonymous.isError, true)
    @Expect(anonymous.text.contains("需要登录"), true)
    let missingTarget = reg.execute("lanlu_scrape_metadata", "{}", 1)
    @Expect(missingTarget.isError, true)
    @Expect(missingTarget.text.contains("Missing required parameter: target_id"), true)
    let badType = reg.execute("lanlu_scrape_metadata", "{\"target_type\":\"bad\",\"target_id\":\"a1\"}", 1)
    @Expect(badType.isError, true)
    @Expect(badType.text.contains("Invalid target_type"), true)
}

@Test
func aiToolOpsDestructiveToolsDeclareConfirmTest() {
    let reg = AiToolRegistry.defaultRegistry()
    @Expect(reg.get("lanlu_plugin_delete").isSome())
    @Expect(reg.get("lanlu_cron_delete").isSome())
    match (reg.get("lanlu_plugin_delete")) {
        case Some(spec) =>
            @Expect(spec.parametersJson.contains("\"confirm\""), true)
        case None => @Expect(false, true)
    }
    match (reg.get("lanlu_cron_delete")) {
        case Some(spec) =>
            @Expect(spec.parametersJson.contains("\"confirm\""), true)
        case None => @Expect(false, true)
    }
}

@Test
func aiToolScheduleToolsRequireLoginAndValidateArgsTest() {
    let reg = AiToolRegistry.defaultRegistry()
    let names = [
        "lanlu_ai_schedules", "lanlu_ai_schedule_create", "lanlu_ai_schedule_update",
        "lanlu_ai_schedule_delete", "lanlu_ai_schedule_run", "lanlu_ai_schedule_runs"
    ]
    for (name in names) {
        let result = reg.execute(name, "{}", 0)
        @Expect(result.isError, true)
        @Expect(result.text.contains("需要登录"), true)
    }
    let missingPrompt = reg.execute("lanlu_ai_schedule_create", "{\"cron_expression\":\"0 8 * * *\"}", 1)
    @Expect(missingPrompt.isError, true)
    @Expect(missingPrompt.text.contains("Missing required parameter: prompt"), true)
    let badCron = reg.execute("lanlu_ai_schedule_create", "{\"cron_expression\":\"bad\",\"prompt\":\"p\"}", 1)
    @Expect(badCron.isError, true)
    @Expect(badCron.text.contains("Invalid cron expression"), true)
    let writeNeedsConfirm = reg.execute(
        "lanlu_ai_schedule_create",
        "{\"cron_expression\":\"0 8 * * *\",\"prompt\":\"p\",\"allow_write\":true}",
        1
    )
    @Expect(writeNeedsConfirm.isError, true)
    @Expect(writeNeedsConfirm.text.contains("confirm=true"), true)
    let badRunId = reg.execute("lanlu_ai_schedule_run", "{\"id\":\"x\"}", 1)
    @Expect(badRunId.isError, true)
    @Expect(badRunId.text.contains("Invalid task id"), true)
}

@Test
func aiToolWasip1ToolsRequireAdminAndDeclareSchemaTest() {
    let reg = AiToolRegistry.defaultRegistry()
    for (name in ["lanlu_plugin_wasip1_guide", "lanlu_plugin_wasip1_build", "lanlu_plugin_wasip1_install", "lanlu_plugin_wasip1_source"]) {
        let anonymous = reg.execute(name, "{}", 0)
        @Expect(anonymous.isError, true)
        @Expect(anonymous.text.contains("需要登录"), true)
    }
    match (reg.get("lanlu_plugin_wasip1_build")) {
        case Some(spec) =>
            @Expect(spec.parametersJson.contains("\"source\""), true)
        case None => @Expect(false, true)
    }
    match (reg.get("lanlu_plugin_wasip1_install")) {
        case Some(spec) =>
            @Expect(spec.parametersJson.contains("\"confirm\""), true)
        case None => @Expect(false, true)
    }
    match (reg.get("lanlu_plugin_wasip1_source")) {
        case Some(spec) =>
            @Expect(spec.parametersJson.contains("\"namespace\""), true)
        case None => @Expect(false, true)
    }
}

@Test
func aiToolScheduleDeleteDeclaresConfirmTest() {
    let reg = AiToolRegistry.defaultRegistry()
    match (reg.get("lanlu_ai_schedule_delete")) {
        case Some(spec) =>
            @Expect(spec.parametersJson.contains("\"confirm\""), true)
        case None => @Expect(false, true)
    }
}

@Test
func aiToolDestructiveToolsRequireConfirmTest() {
    let reg = AiToolRegistry.defaultRegistry()
    let tankoubonDelete = reg.execute("lanlu_tankoubon_delete", "{\"tankoubon_id\":\"tk\"}", 1)
    @Expect(tankoubonDelete.isError, true)
    @Expect(tankoubonDelete.text.contains("confirm=true"), true)
    let sourceRemove = reg.execute("lanlu_source_library_remove", "{\"source_id\":\"source:ns:1\"}", 1)
    @Expect(sourceRemove.isError, true)
    @Expect(sourceRemove.text.contains("confirm=true"), true)
}
