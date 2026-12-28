package lanlu.contexts.user.domain

/**
 * 令牌权限目录与工具权限映射测试（纯函数，不依赖数据库）。
 */
@Test
func tokenPermissionCatalogDefinitionsTest() {
    let defs = TokenPermissionCatalog.definitions()
    @Expect(defs.size, 12)
    @Expect(TokenPermissionCatalog.allKeys().size, 12)
    @Expect(TokenPermissionCatalog.allCsv(), "read,write,categories,files,sources,scrape,plugins,tasks,ai,users,system,mcp")
    @Expect(TokenPermissionCatalog.isValidKey("read"), true)
    @Expect(TokenPermissionCatalog.isValidKey("users"), true)
    @Expect(TokenPermissionCatalog.isValidKey("bogus"), false)
}

@Test
func tokenPermissionNormalizeTest() {
    let (star, starErr) = TokenPermissionCatalog.normalize("*")
    @Expect(star, TokenPermissionCatalog.allCsv())
    @Expect(starErr, "")
    let (empty, emptyErr) = TokenPermissionCatalog.normalize("")
    @Expect(empty, "")
    @Expect(emptyErr, "")
    let (spaces, _) = TokenPermissionCatalog.normalize("   ")
    @Expect(spaces, "")
    let (single, _) = TokenPermissionCatalog.normalize(" read ")
    @Expect(single, "read")
    // 顺序按目录顺序规范化 + 去重
    let (ordered, _) = TokenPermissionCatalog.normalize("system, read, files, read")
    @Expect(ordered, "read,files,system")
    // 允许在子集中混入 *，等价于全部权限
    let (mixed, _) = TokenPermissionCatalog.normalize("read,*")
    @Expect(mixed, TokenPermissionCatalog.allCsv())
    let (invalid, err) = TokenPermissionCatalog.normalize("read,unknown")
    @Expect(invalid, "")
    @Expect(err.contains("未知令牌权限"), true)
    let (unknown, _) = TokenPermissionCatalog.normalize("unknown")
    @Expect(unknown, "")
}

@Test
func tokenPermissionEffectiveKeysTest() {
    @Expect(TokenPermissionCatalog.effectiveKeys("*").size, 12)
    let keys = TokenPermissionCatalog.effectiveKeys("read,files")
    @Expect(keys.size, 2)
    @Expect(keys[0], "read")
    @Expect(keys[1], "files")
    @Expect(TokenPermissionCatalog.effectiveKeys("").size, 0)
    @Expect(TokenPermissionCatalog.effectiveKeys("bad-key").size, 0)
}

@Test
func tokenPermissionAllowsTest() {
    @Expect(TokenPermissionCatalog.allows("read,files", "read"), true)
    @Expect(TokenPermissionCatalog.allows("read,files", "files"), true)
    @Expect(TokenPermissionCatalog.allows("read,files", "system"), false)
    @Expect(TokenPermissionCatalog.allows("*", "system"), true)
    @Expect(TokenPermissionCatalog.allows("", "read"), false)
}

@Test
func tokenPermissionToolMappingTest() {
    // 原有工具
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_search"), "read")
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_set_favorite"), "write")
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_category_create"), "categories")
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_tag_delete"), "categories")
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_scrape_metadata"), "scrape")
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_plugins"), "plugins")
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_plugin_wasip1_build"), "plugins")
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_cron_create"), "tasks")
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_task_retry"), "tasks")
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_ai_schedule_create"), "ai")
    // 新增工具
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_archive_files"), "files")
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_archive_assets"), "files")
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_delete_archive_asset"), "files")
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_users"), "users")
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_user_create"), "users")
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_user_update_role"), "users")
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_user_delete"), "users")
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_user_reset_password"), "users")
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_system_settings"), "system")
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_update_system_setting"), "system")
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_update_system_settings"), "system")
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_reload_system_settings"), "system")
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_source_plugins"), "sources")
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_source_browse"), "sources")
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_source_download"), "sources")
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_batch_archive_action"), "write")
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_batch_delete_archives"), "write")
    // 本轮补齐的工具
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_server_info"), "read")
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_account_info"), "read")
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_download_status"), "read")
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_ask_user"), "read")
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_download_url"), "write")
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_smart_filter_reorder"), "categories")
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_task_metrics"), "tasks")
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_task_rpc_select"), "tasks")
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_db_explain"), "system")
    // 远程 MCP 工具统一映射到 mcp 权限
    @Expect(TokenPermissionCatalog.toolPermission("mcp__search_docs"), "mcp")
    @Expect(TokenPermissionCatalog.toolPermission("mcp__tool"), "mcp")
    @Expect(TokenPermissionCatalog.isToolAllowed("mcp", "mcp__search_docs"), true)
    @Expect(TokenPermissionCatalog.isToolAllowed("read", "mcp__search_docs"), false)
    @Expect(TokenPermissionCatalog.isValidKey("mcp"), true)
    // 未知工具默认收紧到 system
    @Expect(TokenPermissionCatalog.toolPermission("lanlu_future_admin_tool"), "system")
    @Expect(TokenPermissionCatalog.isToolAllowed("sources", "lanlu_source_browse"), true)
    @Expect(TokenPermissionCatalog.isToolAllowed("read", "lanlu_source_browse"), false)
    @Expect(TokenPermissionCatalog.isToolAllowed("*", "lanlu_user_delete"), true)
}
