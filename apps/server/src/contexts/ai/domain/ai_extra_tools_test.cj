package lanlu.contexts.ai.domain

import std.io.ByteBuffer
import stdx.encoding.json.stream.*

/**
 * 本轮补齐工具测试：注册、权限分组、管理员/登录/confirm 门禁与参数校验。
 */
@Test
func aiExtraToolsSchemasAreValidJsonTest() {
    let reg = AiToolRegistry.defaultRegistry()
    let specs = reg.list()
    @Expect(specs.size, 88)
    for (spec in specs) {
        @Expect(isValidSchemaJson(spec.parametersJson), true)
    }
}

private func isValidSchemaJson(raw: String): Bool {
    let trimmed = raw.trimAscii()
    if (trimmed.size == 0) {
        return false
    }
    try {
        var buf = ByteBuffer()
        unsafe { buf.write(trimmed.rawData()) }
        let r = JsonReader(buf)
        let bytes = r.readValueBytes()
        return bytes.size > 0
    } catch (_: Exception) {
        return false
    }
}
@Test
func aiExtraToolsRegistryAndPermissionsTest() {
    let reg = AiToolRegistry.defaultRegistry()
    for (name in [
        "lanlu_server_info", "lanlu_account_info", "lanlu_download_url",
        "lanlu_smart_filter_reorder", "lanlu_task_metrics", "lanlu_task_rpc_select",
        "lanlu_db_explain", "lanlu_download_status", "lanlu_update_system_settings"
    ]) {
        @Expect(reg.get(name).isSome(), true)
    }
    let readOnly = AiToolRegistry.readOnlyRegistry()
    @Expect(readOnly.size(), 13)
    @Expect(readOnly.get("lanlu_server_info").isSome(), true)
    @Expect(readOnly.get("lanlu_account_info").isSome(), true)
    @Expect(readOnly.get("lanlu_download_status").isSome(), true)
    @Expect(readOnly.get("lanlu_ask_user").isSome(), true)
    @Expect(readOnly.get("lanlu_download_url").isSome(), false)
    @Expect(reg.filteredForPermissions("read").get("lanlu_server_info").isSome(), true)
    @Expect(reg.filteredForPermissions("read").get("lanlu_account_info").isSome(), true)
    @Expect(reg.filteredForPermissions("read").get("lanlu_download_status").isSome(), true)
    @Expect(reg.filteredForPermissions("system").get("lanlu_update_system_settings").isSome(), true)
    @Expect(reg.filteredForPermissions("write").get("lanlu_download_url").isSome(), true)
    @Expect(reg.filteredForPermissions("categories").get("lanlu_smart_filter_reorder").isSome(), true)
    @Expect(reg.filteredForPermissions("tasks").get("lanlu_task_metrics").isSome(), true)
    @Expect(reg.filteredForPermissions("tasks").get("lanlu_task_rpc_select").isSome(), true)
    @Expect(reg.filteredForPermissions("system").get("lanlu_db_explain").isSome(), true)
    // 扩展工具 schema 声明新参数
    match (reg.get("lanlu_categories")) {
        case Some(spec) => @Expect(spec.parametersJson.contains("include_disabled"), true)
        case None => @Expect(false, true)
    }
    match (reg.get("lanlu_tankoubons")) {
        case Some(spec) => @Expect(spec.parametersJson.contains("tankoubon_id"), true)
        case None => @Expect(false, true)
    }
    match (reg.get("lanlu_smart_filters")) {
        case Some(spec) => @Expect(spec.parametersJson.contains("include_disabled"), true)
        case None => @Expect(false, true)
    }
    match (reg.get("lanlu_download_url")) {
        case Some(spec) =>
            @Expect(spec.parametersJson.contains("\"urls\""), true)
            @Expect(spec.parametersJson.contains("\"url\""), true)
        case None => @Expect(false, true)
    }
    match (reg.get("lanlu_source_download")) {
        case Some(spec) =>
            @Expect(spec.parametersJson.contains("\"remote_ids\""), true)
            @Expect(spec.parametersJson.contains("\"remote_id\""), true)
        case None => @Expect(false, true)
    }
    match (reg.get("lanlu_update_system_settings")) {
        case Some(spec) =>
            @Expect(spec.parametersJson.contains("\"settings\""), true)
            @Expect(spec.parametersJson.contains("\"confirm\""), true)
        case None => @Expect(false, true)
    }
}

@Test
func aiExtraToolsGatesAndConfirmTest() {
    let reg = AiToolRegistry.defaultRegistry()
    // 登录门禁
    for (name in ["lanlu_account_info", "lanlu_download_url", "lanlu_download_status"]) {
        let result = reg.execute(name, "{}", 0)
        @Expect(result.isError, true)
        @Expect(result.text.contains("需要登录"), true)
    }
    // 管理员门禁
    for (name in [
        "lanlu_smart_filter_reorder", "lanlu_task_metrics",
        "lanlu_task_rpc_select", "lanlu_db_explain", "lanlu_update_system_settings"
    ]) {
        let result = reg.execute(name, "{}", 999999)
        @Expect(result.isError, true)
        @Expect(result.text.contains("仅管理员"), true)
    }
    // 高危工具声明 confirm 并提示先取得同意
    match (reg.get("lanlu_download_url")) {
        case Some(spec) =>
            @Expect(spec.parametersJson.contains("\"confirm\""), true)
            @Expect(spec.description.contains("confirm=true"), true)
        case None => @Expect(false, true)
    }
    match (reg.get("lanlu_task_rpc_select")) {
        case Some(spec) =>
            @Expect(spec.parametersJson.contains("\"confirm\""), true)
            @Expect(spec.description.contains("confirm=true"), true)
        case None => @Expect(false, true)
    }
    match (reg.get("lanlu_update_system_settings")) {
        case Some(spec) =>
            @Expect(spec.parametersJson.contains("\"confirm\""), true)
            @Expect(spec.description.contains("confirm=true"), true)
        case None => @Expect(false, true)
    }
    // include_disabled 仅管理员可用（非管理员即使传 true 也被拒绝）
    let catDisabled = reg.execute("lanlu_categories", "{\"include_disabled\":true}", 999999)
    @Expect(catDisabled.isError, true)
    @Expect(catDisabled.text.contains("仅管理员"), true)
    let filterDisabled = reg.execute("lanlu_smart_filters", "{\"include_disabled\":true}", 999999)
    @Expect(filterDisabled.isError, true)
    @Expect(filterDisabled.text.contains("仅管理员"), true)
}

@Test
func aiExtraToolsValidationTest() {
    let reg = AiToolRegistry.defaultRegistry()
    let missingUrl = reg.execute("lanlu_download_url", "{}", 1)
    @Expect(missingUrl.isError, true)
    @Expect(missingUrl.text.contains("Missing required parameter: url"), true)
    let badScheme = reg.execute("lanlu_download_url", "{\"url\":\"ftp://example.com/a.zip\",\"category\":\"x\"}", 1)
    @Expect(badScheme.isError, true)
    @Expect(badScheme.text.contains("仅支持 http"), true)
    let missingConfirm = reg.execute("lanlu_download_url", "{\"url\":\"https://example.com/a.zip\",\"category\":\"x\"}", 1)
    @Expect(missingConfirm.isError, true)
    @Expect(missingConfirm.text.contains("confirm=true"), true)
    // 批量 URL 校验：数组里任一 URL 非法整批拒绝；超过 20 个拒绝
    let batchBadScheme = reg.execute("lanlu_download_url", "{\"urls\":[\"https://example.com/a.zip\",\"ftp://example.com/b.zip\"],\"category\":\"x\"}", 1)
    @Expect(batchBadScheme.isError, true)
    @Expect(batchBadScheme.text.contains("仅支持 http"), true)
    let manyUrls = "{\"urls\":[\"https://example.com/1.zip\",\"https://example.com/2.zip\",\"https://example.com/3.zip\",\"https://example.com/4.zip\",\"https://example.com/5.zip\",\"https://example.com/6.zip\",\"https://example.com/7.zip\",\"https://example.com/8.zip\",\"https://example.com/9.zip\",\"https://example.com/10.zip\",\"https://example.com/11.zip\",\"https://example.com/12.zip\",\"https://example.com/13.zip\",\"https://example.com/14.zip\",\"https://example.com/15.zip\",\"https://example.com/16.zip\",\"https://example.com/17.zip\",\"https://example.com/18.zip\",\"https://example.com/19.zip\",\"https://example.com/20.zip\",\"https://example.com/21.zip\"],\"category\":\"x\",\"confirm\":true}"
    let tooManyUrls = reg.execute("lanlu_download_url", manyUrls, 1)
    @Expect(tooManyUrls.isError, true)
    @Expect(tooManyUrls.text.contains("单次最多下载 20 个 URL"), true)
    let emptyBatch = reg.execute("lanlu_download_url", "{\"urls\":[],\"category\":\"x\",\"confirm\":true}", 1)
    @Expect(emptyBatch.isError, true)
    @Expect(emptyBatch.text.contains("Missing required parameter: url"), true)
    // 定时任务裁剪所有本轮新增的高危/管理工具，只读信息工具保留
    let scheduledWrite = AiToolRegistry.scheduledRegistry(true)
    for (name in [
        "lanlu_download_url", "lanlu_smart_filter_reorder", "lanlu_task_metrics",
        "lanlu_task_rpc_select", "lanlu_db_explain", "lanlu_update_system_settings"
    ]) {
        @Expect(scheduledWrite.get(name).isSome(), false)
    }
    @Expect(scheduledWrite.get("lanlu_server_info").isSome(), true)
    @Expect(scheduledWrite.get("lanlu_account_info").isSome(), true)
    @Expect(scheduledWrite.get("lanlu_download_status").isSome(), true)
    @Expect(scheduledWrite.get("lanlu_ask_user").isSome(), false)
    let scheduledRead = AiToolRegistry.scheduledRegistry(false)
    @Expect(scheduledRead.get("lanlu_ask_user").isSome(), false)
    @Expect(scheduledRead.get("lanlu_server_info").isSome(), true)
    @Expect(scheduledRead.get("lanlu_account_info").isSome(), true)
    @Expect(scheduledRead.get("lanlu_download_status").isSome(), true)
    @Expect(scheduledRead.get("lanlu_db_explain").isSome(), false)
}

@Test
func aiExtraToolsBatchHelpersTest() {
    // URL 收集：合并单个与批量、去重并保留顺序
    let urls = AiWriteTools.collectDownloadUrls(
        "https://example.com/a.zip",
        "[\"https://example.com/b.zip\",\"https://example.com/a.zip\",\"https://example.com/c.zip\"]"
    )
    @Expect(urls.size, 3)
    @Expect(urls[0], "https://example.com/a.zip")
    @Expect(urls[1], "https://example.com/b.zip")
    @Expect(urls[2], "https://example.com/c.zip")
    @Expect(AiWriteTools.collectDownloadUrls("", "").size, 0)
    // 在线源条目 ID：逗号分隔与数组都兼容
    let ids = AiAdminTools.collectSourceRemoteIds("1001", "1002, 1001, 1003")
    @Expect(ids.size, 3)
    @Expect(ids[0], "1001")
    @Expect(ids[1], "1002")
    @Expect(ids[2], "1003")
    let idsArray = AiAdminTools.collectSourceRemoteIds("", "[\"r1\",\"r2\",\"r1\"]")
    @Expect(idsArray.size, 2)
    // 批量设置解析：字符串、数字、布尔都转为文本
    let pairs = AiAdminTools.parseSettingsBatch("{\"SERVER_MOTD\":\"公告\",\"MAX_CONCURRENT_JOBS\":4,\"ENABLE_CACHE\":true}")
    @Expect(pairs.size, 3)
    var sawMotd = false
    for ((k, v) in pairs) {
        if (k == "SERVER_MOTD") {
            sawMotd = true
            @Expect(v, "公告")
        }
        if (k == "MAX_CONCURRENT_JOBS") {
            @Expect(v, "4")
        }
        if (k == "ENABLE_CACHE") {
            @Expect(v, "true")
        }
    }
    @Expect(sawMotd, true)
    // 值类型规范化
    let (boolYesOk, boolYesVal) = AiAdminTools.normalizeSystemSettingValue("boolean", "YES")
    @Expect(boolYesOk, true)
    @Expect(boolYesVal, "true")
    let (boolZeroOk, boolZeroVal) = AiAdminTools.normalizeSystemSettingValue("boolean", "0")
    @Expect(boolZeroOk, true)
    @Expect(boolZeroVal, "false")
    let (boolBadOk, _) = AiAdminTools.normalizeSystemSettingValue("boolean", "maybe")
    @Expect(boolBadOk, false)
    let (intOk, intVal) = AiAdminTools.normalizeSystemSettingValue("integer", " 12 ")
    @Expect(intOk, true)
    @Expect(intVal, "12")
    let (intBadOk, _) = AiAdminTools.normalizeSystemSettingValue("integer", "abc")
    @Expect(intBadOk, false)
    let (strOk, strVal) = AiAdminTools.normalizeSystemSettingValue("string", " x ")
    @Expect(strOk, true)
    @Expect(strVal, "x")
    // 重启标记
    @Expect(AiAdminTools.settingRequiresRestart("CACHE_PATH"), true)
    @Expect(AiAdminTools.settingRequiresRestart("ROCKSDB_WRITE_BUFFER_SIZE"), true)
    @Expect(AiAdminTools.settingRequiresRestart("SERVER_MOTD"), false)
    // 下载任务访问控制
    @Expect(AiToolRegistry.canAccessDownloadTask("{\"requested_by\":\"42\"}", 42, false), true)
    @Expect(AiToolRegistry.canAccessDownloadTask("{\"requested_by\":\"42\"}", 7, false), false)
    @Expect(AiToolRegistry.canAccessDownloadTask("{}", 42, false), false)
    @Expect(AiToolRegistry.canAccessDownloadTask("{}", 42, true), true)
    @Expect(AiToolRegistry.canAccessDownloadTask("{\"requested_by\":\"42\"}", 0, false), false)
}
