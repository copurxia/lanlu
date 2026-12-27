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
    @Expect(specs.size, 85)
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
        "lanlu_db_explain"
    ]) {
        @Expect(reg.get(name).isSome(), true)
    }
    let readOnly = AiToolRegistry.readOnlyRegistry()
    @Expect(readOnly.size(), 11)
    @Expect(readOnly.get("lanlu_server_info").isSome(), true)
    @Expect(readOnly.get("lanlu_account_info").isSome(), true)
    @Expect(readOnly.get("lanlu_download_url").isSome(), false)
    @Expect(reg.filteredForPermissions("read").get("lanlu_server_info").isSome(), true)
    @Expect(reg.filteredForPermissions("read").get("lanlu_account_info").isSome(), true)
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
}

@Test
func aiExtraToolsGatesAndConfirmTest() {
    let reg = AiToolRegistry.defaultRegistry()
    // 登录门禁
    for (name in ["lanlu_account_info", "lanlu_download_url"]) {
        let result = reg.execute(name, "{}", 0)
        @Expect(result.isError, true)
        @Expect(result.text.contains("需要登录"), true)
    }
    // 管理员门禁
    for (name in [
        "lanlu_smart_filter_reorder", "lanlu_task_metrics",
        "lanlu_task_rpc_select", "lanlu_db_explain"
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
    // 定时任务裁剪所有本轮新增的高危/管理工具，只读信息工具保留
    let scheduledWrite = AiToolRegistry.scheduledRegistry(true)
    for (name in [
        "lanlu_download_url", "lanlu_smart_filter_reorder", "lanlu_task_metrics",
        "lanlu_task_rpc_select", "lanlu_db_explain"
    ]) {
        @Expect(scheduledWrite.get(name).isSome(), false)
    }
    @Expect(scheduledWrite.get("lanlu_server_info").isSome(), true)
    @Expect(scheduledWrite.get("lanlu_account_info").isSome(), true)
    let scheduledRead = AiToolRegistry.scheduledRegistry(false)
    @Expect(scheduledRead.get("lanlu_server_info").isSome(), true)
    @Expect(scheduledRead.get("lanlu_account_info").isSome(), true)
    @Expect(scheduledRead.get("lanlu_db_explain").isSome(), false)
}
