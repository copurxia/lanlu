package lanlu.contexts.ai.domain

/**
 * 管理与批量工具测试：覆盖注册、管理员/登录门禁、危险操作 confirm 声明与参数校验。
 */
@Test
func aiAdminToolsRegistryAndPermissionsTest() {
    let reg = AiToolRegistry.defaultRegistry()
    let names = [
        "lanlu_archive_files", "lanlu_archive_assets", "lanlu_delete_archive_asset",
        "lanlu_users", "lanlu_user_create", "lanlu_user_update_role",
        "lanlu_user_delete", "lanlu_user_reset_password",
        "lanlu_system_settings", "lanlu_update_system_setting", "lanlu_update_system_settings", "lanlu_reload_system_settings",
        "lanlu_source_plugins", "lanlu_source_browse", "lanlu_source_download",
        "lanlu_batch_archive_action", "lanlu_batch_delete_archives"
    ]
    for (name in names) {
        @Expect(reg.get(name).isSome(), true)
    }
    // 全部工具按权限过滤：* 保留全部
    @Expect(reg.filteredForPermissions("*").size(), 88)
    // 各权限组数量
    @Expect(reg.filteredForPermissions("read").size(), 13)
    @Expect(reg.filteredForPermissions("write").size(), 14)
    @Expect(reg.filteredForPermissions("categories").size(), 12)
    @Expect(reg.filteredForPermissions("files").size(), 3)
    @Expect(reg.filteredForPermissions("sources").size(), 3)
    @Expect(reg.filteredForPermissions("scrape").size(), 1)
    @Expect(reg.filteredForPermissions("plugins").size(), 13)
    @Expect(reg.filteredForPermissions("tasks").size(), 13)
    @Expect(reg.filteredForPermissions("ai").size(), 6)
    @Expect(reg.filteredForPermissions("users").size(), 5)
    @Expect(reg.filteredForPermissions("system").size(), 5)
    // 组合权限与空权限
    @Expect(reg.filteredForPermissions("read,files").size(), 16)
    @Expect(reg.filteredForPermissions("").size(), 0)
    @Expect(reg.filteredForPermissions("read").get("lanlu_user_delete").isSome(), false)
    @Expect(reg.filteredForPermissions("read").get("lanlu_search").isSome(), true)
    @Expect(reg.filteredForPermissions("users").get("lanlu_user_delete").isSome(), true)
    @Expect(reg.filteredForPermissions("files").get("lanlu_archive_files").isSome(), true)
    @Expect(reg.filteredForPermissions("files").get("lanlu_delete_archive_asset").isSome(), true)
    @Expect(reg.filteredForPermissions("sources").get("lanlu_source_download").isSome(), true)
    @Expect(reg.filteredForPermissions("system").get("lanlu_system_settings").isSome(), true)
    @Expect(reg.filteredForPermissions("write").get("lanlu_batch_archive_action").isSome(), true)
    @Expect(reg.filteredForPermissions("write").get("lanlu_batch_delete_archives").isSome(), true)
}

@Test
func aiAdminToolsRequireLoginOrAdminTest() {
    let reg = AiToolRegistry.defaultRegistry()
    // 需要登录（文件/资产读取、批量归档操作）
    for (name in ["lanlu_archive_files", "lanlu_archive_assets", "lanlu_batch_archive_action"]) {
        let result = reg.execute(name, "{}", 0)
        @Expect(result.isError, true)
        @Expect(result.text.contains("需要登录"), true)
    }
    // 管理员工具：非管理员被拒绝
    let adminOnly = [
        "lanlu_delete_archive_asset", "lanlu_users", "lanlu_user_create",
        "lanlu_user_update_role", "lanlu_user_delete", "lanlu_user_reset_password",
        "lanlu_system_settings", "lanlu_update_system_setting", "lanlu_update_system_settings", "lanlu_reload_system_settings",
        "lanlu_source_plugins", "lanlu_source_download", "lanlu_batch_delete_archives"
    ]
    for (name in adminOnly) {
        let result = reg.execute(name, "{}", 999999)
        @Expect(result.isError, true)
        @Expect(result.text.contains("仅管理员"), true)
    }
    // lanlu_source_browse 先校验管理员，匿名/非管理员均被拒绝
    let browseAnon = reg.execute("lanlu_source_browse", "{}", 0)
    @Expect(browseAnon.isError, true)
    @Expect(browseAnon.text.contains("需要登录"), true)
    let browseNonAdmin = reg.execute("lanlu_source_browse", "{}", 999999)
    @Expect(browseNonAdmin.isError, true)
    @Expect(browseNonAdmin.text.contains("仅管理员"), true)
}

@Test
func aiAdminToolsDestructiveDeclareConfirmTest() {
    let reg = AiToolRegistry.defaultRegistry()
    let destructive = [
        "lanlu_delete_archive_asset", "lanlu_user_delete", "lanlu_user_reset_password",
        "lanlu_update_system_setting", "lanlu_update_system_settings", "lanlu_batch_delete_archives"
    ]
    for (name in destructive) {
        match (reg.get(name)) {
            case Some(spec) =>
                @Expect(spec.parametersJson.contains("\"confirm\""), true)
            case None => @Expect(false, true)
        }
    }
    // 风险操作描述应提示先取得用户同意
    match (reg.get("lanlu_batch_delete_archives")) {
        case Some(spec) =>
            @Expect(spec.description.contains("confirm=true"), true)
        case None => @Expect(false, true)
    }
}

@Test
func aiAdminToolsValidateParametersTest() {
    let reg = AiToolRegistry.defaultRegistry()
    // 文件/资产：缺 arcid 或在线源归档拒绝
    let filesMissing = reg.execute("lanlu_archive_files", "{}", 1)
    @Expect(filesMissing.isError, true)
    @Expect(filesMissing.text.contains("Missing required parameter: arcid"), true)
    let filesSource = reg.execute("lanlu_archive_files", "{\"arcid\":\"source:ns:1\"}", 1)
    @Expect(filesSource.isError, true)
    @Expect(filesSource.text.contains("在线源归档不支持"), true)
    let assetsMissing = reg.execute("lanlu_archive_assets", "{}", 1)
    @Expect(assetsMissing.isError, true)
    @Expect(assetsMissing.text.contains("Missing required parameter: arcid"), true)
    // 批量归档操作：缺 arcids / 超过 20 条 / 非法动作
    let batchMissing = reg.execute("lanlu_batch_archive_action", "{}", 1)
    @Expect(batchMissing.isError, true)
    @Expect(batchMissing.text.contains("Missing required parameter: arcids"), true)
    let batchTooMany = reg.execute("lanlu_batch_archive_action", "{\"arcids\":\"a1,a2,a3,a4,a5,a6,a7,a8,a9,a10,a11,a12,a13,a14,a15,a16,a17,a18,a19,a20,a21\",\"action\":\"favorite\"}", 1)
    @Expect(batchTooMany.isError, true)
    @Expect(batchTooMany.text.contains("最多 20 条"), true)
    let batchBadAction = reg.execute("lanlu_batch_archive_action", "{\"arcids\":\"a1\",\"action\":\"bogus\"}", 1)
    @Expect(batchBadAction.isError, true)
    @Expect(batchBadAction.text.contains("不支持的动作"), true)
    // 在线源下载参数校验（管理员门禁先于参数校验，使用非管理员已在上方覆盖）
}

@Test
func aiAdminToolsScheduledRegistryBlocksAdminToolsTest() {
    let scheduledWrite = AiToolRegistry.scheduledRegistry(true)
    for (name in [
        "lanlu_delete_archive_asset", "lanlu_users", "lanlu_user_create",
        "lanlu_user_update_role", "lanlu_user_delete", "lanlu_user_reset_password",
        "lanlu_system_settings", "lanlu_update_system_setting", "lanlu_update_system_settings", "lanlu_reload_system_settings",
        "lanlu_source_plugins", "lanlu_source_browse", "lanlu_source_download",
        "lanlu_batch_delete_archives"
    ]) {
        @Expect(scheduledWrite.get(name).isSome(), false)
    }
    // 定时任务允许写时仍保留批量内容操作与文件/资产读取
    @Expect(scheduledWrite.get("lanlu_batch_archive_action").isSome(), true)
    @Expect(scheduledWrite.get("lanlu_archive_files").isSome(), true)
    @Expect(scheduledWrite.get("lanlu_download_status").isSome(), true)
    // 只读定时任务不包含管理与批量工具
    let scheduledRead = AiToolRegistry.scheduledRegistry(false)
    @Expect(scheduledRead.get("lanlu_archive_files").isSome(), false)
    @Expect(scheduledRead.get("lanlu_batch_archive_action").isSome(), false)
    @Expect(scheduledRead.get("lanlu_ask_user").isSome(), false)
    @Expect(scheduledRead.size(), 12)
}
