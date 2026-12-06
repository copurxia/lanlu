package lanlu.routes.api

import ignite.*
import std.collection.HashMap

/**
 * P0 契约元数据（issue #24）。
 *
 * 设计：RouteOption 集中在路由注册完成后统一挂载，避免在 64 个注册点重复散落；
 * 路由文件保持可读，契约 schema 可整体审阅。未登记的 P0 路由会以 ignite 默认的
 * `200 OK`（无 schema）出现在导出物里，由 `tools.xtask contract check` 阻断。
 *
 * schema 是 OpenAPI 3.0 原始 JSON 片段：ignite 的 SwaggerGenerator 会把
 * ResponseSpec.schema / RequestBodySpec.schema 原文嵌入，不支持 components/$ref。
 */

// ===== 共享 schema 片段 =====

let SCHEMA_NULL: String = #"{"nullable":true}"#
let SCHEMA_FREE_OBJECT: String = #"{"type":"object","additionalProperties":true}"#
let SCHEMA_BINARY: String = #"{"type":"string","format":"binary"}"#

let SCHEMA_USER: String = #"{"type":"object","required":["id","username"],"properties":{"id":{"type":"integer","format":"int64"},"username":{"type":"string"},"isAdmin":{"type":"boolean"},"avatarAssetId":{"type":"integer","format":"int64"},"createdAt":{"type":"string","nullable":true}},"additionalProperties":true}"#
let SCHEMA_TOKEN: String = #"{"type":"object","required":["id","name","prefix"],"properties":{"id":{"type":"integer","format":"int64"},"name":{"type":"string"},"prefix":{"type":"string"},"token":{"type":"string"},"createdAt":{"type":"string"},"lastUsedAt":{"type":"string"},"revokedAt":{"type":"string"},"current":{"type":"boolean"},"lastUsedIp":{"type":"string"},"userAgent":{"type":"string"},"expiresAt":{"type":"string"}},"additionalProperties":true}"#

let SCHEMA_USER_TOKEN_PAIR: String = "{\"type\":\"object\",\"required\":[\"user\",\"token\"],\"properties\":{\"user\":" + SCHEMA_USER + ",\"token\":" + SCHEMA_TOKEN + "},\"additionalProperties\":true}"
let SCHEMA_USER_DATA: String = "{\"type\":\"object\",\"required\":[\"user\"],\"properties\":{\"user\":" + SCHEMA_USER + "},\"additionalProperties\":true}"
let SCHEMA_USERS_DATA: String = "{\"type\":\"object\",\"required\":[\"users\"],\"properties\":{\"users\":{\"type\":\"array\",\"items\":" + SCHEMA_USER + "}},\"additionalProperties\":true}"
let SCHEMA_TOKEN_DATA: String = "{\"type\":\"object\",\"required\":[\"token\"],\"properties\":{\"token\":" + SCHEMA_TOKEN + "},\"additionalProperties\":true}"
let SCHEMA_TOKENS_DATA: String = "{\"type\":\"object\",\"required\":[\"tokens\"],\"properties\":{\"tokens\":{\"type\":\"array\",\"items\":" + SCHEMA_TOKEN + "}},\"additionalProperties\":true}"
let SCHEMA_SESSIONS_DATA: String = "{\"type\":\"object\",\"required\":[\"sessions\"],\"properties\":{\"sessions\":{\"type\":\"array\",\"items\":" + SCHEMA_TOKEN + "}},\"additionalProperties\":true}"
let SCHEMA_USER_AND_PASSWORD: String = "{\"type\":\"object\",\"required\":[\"user\",\"generatedPassword\"],\"properties\":{\"user\":" + SCHEMA_USER + ",\"generatedPassword\":{\"type\":\"string\"}},\"additionalProperties\":true}"

let SCHEMA_TOTP_CHALLENGE: String = #"{"type":"object","required":["challengeId"],"properties":{"challengeId":{"type":"string"}},"additionalProperties":true}"#
let SCHEMA_TOTP_STATUS: String = #"{"type":"object","required":["enabled","recoveryCodesRemaining"],"properties":{"enabled":{"type":"boolean"},"credentialName":{"type":"string"},"createdAt":{"type":"string"},"recoveryCodesRemaining":{"type":"integer"}},"additionalProperties":true}"#
let SCHEMA_TOTP_ENROLL: String = #"{"type":"object","required":["challengeId","secret"],"properties":{"challengeId":{"type":"string"},"secret":{"type":"string"},"manualEntryKey":{"type":"string"},"otpauthUri":{"type":"string"},"issuer":{"type":"string"},"accountName":{"type":"string"}},"additionalProperties":true}"#
let SCHEMA_RECOVERY_CODES: String = #"{"type":"object","required":["recoveryCodes"],"properties":{"recoveryCodes":{"type":"array","items":{"type":"string"}}},"additionalProperties":true}"#
let SCHEMA_STEP_UP_METHODS: String = #"{"type":"object","required":["methods"],"properties":{"methods":{"type":"array","items":{"type":"string"}}},"additionalProperties":true}"#
let SCHEMA_WEBAUTHN_CREDENTIALS: String = #"{"type":"object","required":["credentials"],"properties":{"credentials":{"type":"array","items":{"type":"object","additionalProperties":true}}},"additionalProperties":true}"#

let SCHEMA_LOGIN_REQUEST: String = #"{"type":"object","required":["username","password"],"properties":{"username":{"type":"string"},"password":{"type":"string"},"tokenName":{"type":"string"}},"additionalProperties":false}"#

let SCHEMA_ARCHIVE_META: String = #"{"type":"object","required":["arcid","title"],"properties":{"arcid":{"type":"string"},"title":{"type":"string"},"type":{"type":"integer"},"description":{"type":"string"},"tags":{"type":"array","items":{"type":"string"}},"assets":{"type":"array","items":{"type":"object","required":["key","value"],"properties":{"key":{"type":"string"},"value":{"type":"integer","format":"int64"}},"additionalProperties":true}},"children":{"type":"array","items":{"type":"object","additionalProperties":true}},"filename":{"type":"string"},"relative_path":{"type":"string"},"file_size":{"type":"integer","format":"int64"},"pagecount":{"type":"integer"},"progress":{"type":"integer"},"isnew":{"type":"boolean"},"isfavorite":{"type":"boolean"},"lastreadtime":{"type":"integer","format":"int64"},"archivetype":{"type":"string"},"release_at":{"type":"string"},"created_at":{"type":"string"},"updated_at":{"type":"string"},"thumbnail_hash":{"type":"string"},"capabilities":{"type":"array","items":{"type":"string"}}},"additionalProperties":true}"#
let SCHEMA_PAGE_ENTRY: String = #"{"type":"object","required":["id","type"],"properties":{"id":{"type":"string"},"type":{"type":"string"},"defaultSource":{"type":"object","additionalProperties":true},"sources":{"type":"array","items":{"type":"object","additionalProperties":true}}},"additionalProperties":true}"#
let SCHEMA_PAGES: String = "{\"type\":\"object\",\"required\":[\"pages\"],\"properties\":{\"pages\":{\"type\":\"array\",\"items\":" + SCHEMA_PAGE_ENTRY + "}},\"additionalProperties\":true}"
let SCHEMA_DOWNLOAD_PARTS: String = #"{"type":"object","required":["success","multipart","parts"],"properties":{"success":{"type":"integer"},"multipart":{"type":"integer"},"parts":{"type":"array","items":{"type":"object","required":["index","name","size","url"],"properties":{"index":{"type":"integer"},"name":{"type":"string"},"size":{"type":"integer","format":"int64"},"url":{"type":"string"}},"additionalProperties":true}}},"additionalProperties":true}"#
let SCHEMA_OP_RESULT: String = #"{"type":"object","required":["success"],"properties":{"success":{"type":"integer"},"operation":{"type":"string"},"error":{"type":"string"}},"additionalProperties":true}"#
let SCHEMA_JOB_RESULT: String = #"{"type":"object","required":["success"],"properties":{"success":{"type":"integer"},"job":{"type":"integer","format":"int64"},"operation":{"type":"string"},"error":{"type":"string"}},"additionalProperties":true}"#

let SCHEMA_SEARCH_ITEM: String = #"{"type":"object","properties":{"type":{"type":"string"},"arcid":{"type":"string"},"archivetype":{"type":"string"},"filename":{"type":"string"},"isnew":{"type":"boolean"},"isfavorite":{"type":"boolean"},"favoritetime":{"type":"integer","format":"int64"},"lastreadtime":{"type":"integer","format":"int64"},"pagecount":{"type":"integer"},"progress":{"type":"integer"},"size":{"type":"integer","format":"int64"},"assets":{"type":"object","additionalProperties":true},"description":{"type":"string"},"tags":{"type":"string"},"title":{"type":"string"},"release_at":{"type":"string"},"created_at":{"type":"string"},"updated_at":{"type":"string"}},"additionalProperties":true}"#
let SCHEMA_SEARCH_PAGE: String = "{\"type\":\"object\",\"required\":[\"data\",\"page\",\"pageSize\",\"recordsFiltered\",\"recordsTotal\"],\"properties\":{\"data\":{\"type\":\"array\",\"items\":" + SCHEMA_SEARCH_ITEM + "},\"draw\":{\"type\":\"integer\"},\"page\":{\"type\":\"integer\"},\"pageSize\":{\"type\":\"integer\"},\"recordsFiltered\":{\"type\":\"integer\"},\"recordsTotal\":{\"type\":\"integer\"},\"next_cursor\":{\"type\":\"string\"}},\"additionalProperties\":true}"

let SCHEMA_TANKOUBON_LIST_ITEM: String = #"{"type":"object","required":["tankoubon_id","title"],"properties":{"tankoubon_id":{"type":"string"},"title":{"type":"string"},"description":{"type":"string"},"tags":{"type":"string"},"assets":{"type":"object","additionalProperties":true},"children":{"type":"array","items":{"type":"string"}},"archive_count":{"type":"integer"},"pagecount":{"type":"integer"},"progress":{"type":"integer"},"lastreadtime":{"type":"integer","format":"int64"},"release_at":{"type":"string"},"created_at":{"type":"string"},"updated_at":{"type":"string"},"isnew":{"type":"boolean"},"isfavorite":{"type":"boolean"}},"additionalProperties":true}"#
let SCHEMA_TANKOUBON_METADATA: String = #"{"type":"object","required":["tankoubon_id","title"],"properties":{"tankoubon_id":{"type":"string"},"title":{"type":"string"},"type":{"type":"integer"},"description":{"type":"string"},"tags":{"type":"array","items":{"type":"string"}},"assets":{"type":"array","items":{"type":"object","required":["key","value"],"properties":{"key":{"type":"string"},"value":{"type":"integer","format":"int64"}},"additionalProperties":true}},"children":{"type":"array","items":{"type":"object","additionalProperties":true}},"archive_count":{"type":"integer"},"pagecount":{"type":"integer"},"progress":{"type":"integer"},"lastreadtime":{"type":"integer","format":"int64"},"release_at":{"type":"string"},"created_at":{"type":"string"},"updated_at":{"type":"string"},"isnew":{"type":"boolean"},"isfavorite":{"type":"boolean"}},"additionalProperties":true}"#
let SCHEMA_TANKOUBON_LIST: String = "{\"type\":\"object\",\"required\":[\"filtered\",\"result\",\"total\"],\"properties\":{\"filtered\":{\"type\":\"integer\"},\"result\":{\"type\":\"array\",\"items\":" + SCHEMA_TANKOUBON_LIST_ITEM + "},\"total\":{\"type\":\"integer\"},\"next_cursor\":{\"type\":\"string\"}},\"additionalProperties\":true}"
let SCHEMA_TANKOUBON_OP: String = #"{"type":"object","required":["success"],"properties":{"success":{"type":"integer"},"operation":{"type":"string"},"tankoubon_id":{"type":"string"},"error":{"type":"string"}},"additionalProperties":true}"#

let SCHEMA_UPLOAD_INIT: String = #"{"type":"object","required":["taskId"],"properties":{"taskId":{"type":"string"}},"additionalProperties":true}"#
let SCHEMA_UPLOAD_INIT_REQUEST: String = #"{"type":"object","required":["filename","filesize","chunk_size","total_chunks"],"properties":{"filename":{"type":"string"},"filesize":{"type":"integer","format":"int64"},"chunk_size":{"type":"integer","format":"int64"},"total_chunks":{"type":"integer","format":"int64"},"category_id":{},"target_type":{"type":"string"},"target_id":{"type":"string"},"overwrite":{"type":"boolean"},"content_type":{"type":"string"},"file_checksum":{"type":"string"},"title":{"type":"string"},"tags":{"type":"string"},"summary":{"type":"string"}},"additionalProperties":true}"#

// ===== option 构造器 =====

func envelope(dataSchema: String): String {
    "{\"type\":\"object\",\"required\":[\"code\",\"message\"],\"properties\":{\"code\":{\"type\":\"integer\"},\"message\":{\"type\":\"string\"},\"data\":" + dataSchema + "}}"
}

let SCHEMA_ENVELOPE_NULL: String = envelope(SCHEMA_NULL)

func apiOption(summary: String, tag: String, dataSchema: String): RouteOption {
    RouteOption()
        .withSummary(summary)
        .withTag(tag)
        .withResponse(ResponseSpec(200, description: "成功", contentType: "application/json", schema: envelope(dataSchema)))
}

func apiBodyOption(summary: String, tag: String, dataSchema: String, requestSchema: String): RouteOption {
    RouteOption()
        .withSummary(summary)
        .withTag(tag)
        .withRequestBody(RequestBodySpec(contentType: "application/json", schema: requestSchema, required: true))
        .withResponse(ResponseSpec(200, description: "成功", contentType: "application/json", schema: envelope(dataSchema)))
}

func createdOption(summary: String, tag: String, dataSchema: String): RouteOption {
    RouteOption()
        .withSummary(summary)
        .withTag(tag)
        .withResponse(ResponseSpec(201, description: "已创建", contentType: "application/json", schema: envelope(dataSchema)))
}

func rawBodyOption(summary: String, tag: String, schema: String, requestSchema: String): RouteOption {
    RouteOption()
        .withSummary(summary)
        .withTag(tag)
        .withRequestBody(RequestBodySpec(contentType: "application/json", schema: requestSchema, required: true))
        .withResponse(ResponseSpec(200, description: "成功", contentType: "application/json", schema: schema))
}

func rawOption(summary: String, tag: String, schema: String): RouteOption {
    RouteOption()
        .withSummary(summary)
        .withTag(tag)
        .withResponse(ResponseSpec(200, description: "成功", contentType: "application/json", schema: schema))
}

func binaryOption(summary: String, tag: String, contentType: String): RouteOption {
    RouteOption()
        .withSummary(summary)
        .withTag(tag)
        .withResponse(ResponseSpec(200, description: "二进制内容", contentType: contentType, schema: SCHEMA_BINARY))
}

func loginOption(): RouteOption {
    RouteOption()
        .withSummary("用户登录")
        .withTag("auth")
        .withRequestBody(RequestBodySpec(
            contentType: "application/json",
            schema: SCHEMA_LOGIN_REQUEST,
            example: #"{"username":"alice","password":"secret","tokenName":"login"}"#,
            required: true
        ))
        .withResponse(ResponseSpec(200, description: "登录成功", contentType: "application/json", schema: envelope(SCHEMA_USER_TOKEN_PAIR)))
        .withResponse(ResponseSpec(202, description: "需要 TOTP 二次验证", contentType: "application/json", schema: envelope(SCHEMA_TOTP_CHALLENGE)))
        .withResponse(ResponseSpec(401, description: "凭证无效", contentType: "application/json", schema: SCHEMA_ENVELOPE_NULL))
}

// ===== 集中元数据表 =====

func buildContractOptions(): HashMap<String, RouteOption> {
    let table = HashMap<String, RouteOption>()

    // ---- auth（34）----
    table.add("POST /api/auth/login", loginOption())
    table.add("GET /api/auth/avatar/:username", binaryOption("获取用户头像（免登录，按用户名寻址）", "auth", "image/*"))
    table.add("POST /api/auth/login/totp/verify", apiOption("完成 TOTP 登录验证", "auth", SCHEMA_USER_TOKEN_PAIR))
    table.add("POST /api/auth/logout", apiOption("退出登录", "auth", SCHEMA_NULL))
    table.add("POST /api/auth/webauthn/authenticate/options", apiOption("获取 WebAuthn 登录挑战", "auth", SCHEMA_FREE_OBJECT))
    table.add("POST /api/auth/webauthn/authenticate/verify", apiOption("校验 WebAuthn 登录断言", "auth", SCHEMA_USER_TOKEN_PAIR))
    table.add("GET /api/auth/me", apiOption("获取当前用户", "auth", SCHEMA_USER_DATA))
    table.add("GET /api/auth/step-up/options", apiOption("获取可用的二次验证方式", "auth", SCHEMA_STEP_UP_METHODS))
    table.add("GET /api/auth/tokens", apiOption("列出 API token", "auth", SCHEMA_TOKENS_DATA))
    table.add("GET /api/auth/sessions", apiOption("列出登录会话", "auth", SCHEMA_SESSIONS_DATA))
    table.add("GET /api/auth/totp/status", apiOption("获取 TOTP 状态", "auth", SCHEMA_TOTP_STATUS))
    table.add("GET /api/auth/webauthn/credentials", apiOption("列出 WebAuthn 凭据", "auth", SCHEMA_WEBAUTHN_CREDENTIALS))
    table.add("POST /api/auth/step-up/password", apiOption("密码二次验证", "auth", SCHEMA_NULL))
    table.add("POST /api/auth/step-up/totp", apiOption("TOTP 二次验证", "auth", SCHEMA_NULL))
    table.add("POST /api/auth/step-up/webauthn/options", apiOption("获取 WebAuthn 二次验证挑战", "auth", SCHEMA_FREE_OBJECT))
    table.add("POST /api/auth/step-up/webauthn/verify", apiOption("校验 WebAuthn 二次验证", "auth", SCHEMA_NULL))
    table.add("POST /api/auth/tokens", createdOption("创建 API token", "auth", SCHEMA_TOKEN_DATA))
    table.add("POST /api/auth/totp/enroll/start", apiOption("开始 TOTP 绑定", "auth", SCHEMA_TOTP_ENROLL))
    table.add("POST /api/auth/totp/enroll/confirm", apiOption("确认 TOTP 绑定", "auth", SCHEMA_RECOVERY_CODES))
    table.add("POST /api/auth/totp/recovery-codes/regenerate", apiOption("重新生成 TOTP 恢复码", "auth", SCHEMA_RECOVERY_CODES))
    table.add("POST /api/auth/webauthn/register/options", apiOption("获取 WebAuthn 注册挑战", "auth", SCHEMA_FREE_OBJECT))
    table.add("POST /api/auth/webauthn/register/verify", apiOption("校验 WebAuthn 注册", "auth", SCHEMA_NULL))
    table.add("DELETE /api/auth/totp", apiOption("关闭 TOTP", "auth", SCHEMA_NULL))
    table.add("DELETE /api/auth/webauthn/credentials/:id", apiOption("吊销 WebAuthn 凭据", "auth", SCHEMA_NULL))
    table.add("DELETE /api/auth/sessions/:id", apiOption("吊销登录会话", "auth", SCHEMA_NULL))
    table.add("POST /api/auth/sessions/revoke-others", apiOption("吊销其他登录会话", "auth", SCHEMA_NULL))
    table.add("DELETE /api/auth/tokens/:id", apiOption("吊销 API token", "auth", SCHEMA_NULL))
    table.add("POST /api/auth/password", apiOption("修改密码", "auth", SCHEMA_NULL))
    table.add("POST /api/auth/username", apiOption("修改用户名", "auth", SCHEMA_USER_DATA))
    table.add("GET /api/auth/admin/users", apiOption("管理员列出用户", "auth", SCHEMA_USERS_DATA))
    table.add("POST /api/auth/admin/users", createdOption("管理员创建用户", "auth", SCHEMA_USER_AND_PASSWORD))
    table.add("PUT /api/auth/admin/users/:id/role", apiOption("管理员更新用户角色", "auth", SCHEMA_NULL))
    table.add("DELETE /api/auth/admin/users/:id", apiOption("管理员删除用户", "auth", SCHEMA_NULL))
    table.add("POST /api/auth/admin/users/:id/reset-password", apiOption("管理员重置用户密码", "auth", SCHEMA_NULL))

    // ---- archives（17）----
    table.add("GET /api/archives/:id/metadata", rawOption("获取归档元数据", "archive", SCHEMA_ARCHIVE_META))
    table.add("PUT /api/archives/:id/metadata", rawBodyOption("更新归档元数据", "archive", SCHEMA_OP_RESULT, SCHEMA_FREE_OBJECT))
    let archiveFilesOption = rawOption("获取归档页面列表", "archive", SCHEMA_PAGES)
    archiveFilesOption.withParam(ParamSpec("images_only", ParamLocation.Query, description: "仅返回图片页", required: false, dataType: "boolean"))
    archiveFilesOption.withParam(ParamSpec("include_metadata", ParamLocation.Query, description: "包含页面元数据", required: false, dataType: "boolean"))
    archiveFilesOption.withParam(ParamSpec("limit", ParamLocation.Query, description: "分页条数", required: false, dataType: "integer"))
    archiveFilesOption.withParam(ParamSpec("offset", ParamLocation.Query, description: "分页偏移", required: false, dataType: "integer"))
    archiveFilesOption.withParam(ParamSpec("tankoubon_id", ParamLocation.Query, description: "单行本上下文 ID", required: false, dataType: "string"))
    table.add("GET /api/archives/:id/files", archiveFilesOption)
    table.add("GET /api/archives/:id/tankoubons", rawOption("获取归档所属单行本", "archive", SCHEMA_TANKOUBON_LIST))
    table.add("GET /api/archives/:id/download/parts", rawOption("获取归档下载分片信息", "archive", SCHEMA_DOWNLOAD_PARTS))
    let archiveDownloadOption = binaryOption("下载归档文件", "archive", "application/octet-stream")
    archiveDownloadOption.withParam(ParamSpec("part", ParamLocation.Query, description: "分卷下载序号", required: false, dataType: "integer"))
    table.add("GET /api/archives/:id/download", archiveDownloadOption)
    let archivePageOption = binaryOption("读取归档页面图片", "archive", "application/octet-stream")
    archivePageOption.withParam(ParamSpec("path", ParamLocation.Query, description: "归档内页面路径", required: true, dataType: "string"))
    table.add("GET /api/archives/:id/page", archivePageOption)
    table.add("HEAD /api/archives/:id/page", RouteOption()
        .withSummary("探测归档页面元信息")
        .withTag("archive")
        .withParam(ParamSpec("path", ParamLocation.Query, description: "归档内页面路径", required: true, dataType: "string"))
        .withResponse(ResponseSpec(200, description: "页面可读（无响应体）")))
    table.add("GET /api/archives/:id/cover", binaryOption("读取归档封面", "archive", "image/*"))
    table.add("DELETE /api/archives/:id", rawOption("删除归档", "archive", SCHEMA_OP_RESULT))
    table.add("PUT /api/archives/:id/isnew", rawOption("设置归档未读标记", "archive", SCHEMA_OP_RESULT))
    table.add("DELETE /api/archives/:id/isnew", rawOption("清除归档未读标记", "archive", SCHEMA_OP_RESULT))
    table.add("PUT /api/archives/:id/progress/:page", rawOption("更新归档阅读进度", "archive", SCHEMA_OP_RESULT))
    table.add("PUT /api/archives/:id/favorite", rawOption("收藏归档", "archive", SCHEMA_OP_RESULT))
    table.add("DELETE /api/archives/:id/favorite", rawOption("取消收藏归档", "archive", SCHEMA_OP_RESULT))
    table.add("POST /api/download_url", rawBodyOption("从 URL 下载归档（入任务队列）", "archive", SCHEMA_JOB_RESULT, SCHEMA_FREE_OBJECT))
    table.add("POST /api/metadata_plugin", rawBodyOption("执行元数据插件（入任务队列）", "archive", SCHEMA_JOB_RESULT, SCHEMA_FREE_OBJECT))

    // ---- search（1）----
    let searchOption = rawOption("搜索归档", "search", SCHEMA_SEARCH_PAGE)
    searchOption.withParam(ParamSpec("page", ParamLocation.Query, description: "页码（从 1 开始）", required: false, dataType: "integer", example: "1"))
    searchOption.withParam(ParamSpec("pageSize", ParamLocation.Query, description: "每页条数", required: false, dataType: "integer", example: "20"))
    searchOption.withParam(ParamSpec("sortby", ParamLocation.Query, description: "排序字段", required: false, dataType: "string", example: "title"))
    searchOption.withParam(ParamSpec("order", ParamLocation.Query, description: "排序方向 asc/desc", required: false, dataType: "string", example: "asc"))
    searchOption.withParam(ParamSpec("filter", ParamLocation.Query, description: "搜索表达式", required: false, dataType: "string", example: ""))
    searchOption.withParam(ParamSpec("category", ParamLocation.Query, description: "分类过滤", required: false, dataType: "string", example: ""))
    searchOption.withParam(ParamSpec("newonly", ParamLocation.Query, description: "仅未读", required: false, dataType: "boolean", example: "false"))
    searchOption.withParam(ParamSpec("favoriteonly", ParamLocation.Query, description: "仅收藏", required: false, dataType: "boolean", example: "false"))
    searchOption.withParam(ParamSpec("cursor", ParamLocation.Query, description: "keyset 分页游标", required: false, dataType: "string", example: ""))
    searchOption.withParam(ParamSpec("category_ids", ParamLocation.Query, description: "逗号分隔的分类 ID", required: false, dataType: "string", example: ""))
    searchOption.withParam(ParamSpec("date_from", ParamLocation.Query, description: "起始日期过滤", required: false, dataType: "string", example: ""))
    searchOption.withParam(ParamSpec("date_to", ParamLocation.Query, description: "结束日期过滤", required: false, dataType: "string", example: ""))
    searchOption.withParam(ParamSpec("untaggedonly", ParamLocation.Query, description: "仅无标签", required: false, dataType: "boolean", example: "false"))
    searchOption.withParam(ParamSpec("groupby_tanks", ParamLocation.Query, description: "按单行本聚合", required: false, dataType: "boolean", example: "false"))
    searchOption.withParam(ParamSpec("tankoubon_id", ParamLocation.Query, description: "单行本过滤", required: false, dataType: "string", example: ""))
    searchOption.withParam(ParamSpec("aggregate_by", ParamLocation.Query, description: "聚合维度（如 category）", required: false, dataType: "string", example: ""))
    searchOption.withParam(ParamSpec("lang", ParamLocation.Query, description: "标签翻译语言", required: false, dataType: "string", example: ""))
    table.add("GET /api/search", searchOption)

    // ---- tankoubons（9）----
    let createTankoubon = rawOption("创建单行本", "tankoubon", SCHEMA_TANKOUBON_OP)
    createTankoubon.withParam(ParamSpec("name", ParamLocation.Query, description: "单行本名称", required: true, dataType: "string", example: "My Tankoubon"))
    table.add("PUT /api/tankoubons", createTankoubon)
    let tankoubonListOption = rawOption("列出单行本", "tankoubon", SCHEMA_TANKOUBON_LIST)
    tankoubonListOption.withParam(ParamSpec("limit", ParamLocation.Query, description: "keyset 分页条数", required: false, dataType: "integer"))
    tankoubonListOption.withParam(ParamSpec("cursor", ParamLocation.Query, description: "keyset 游标（tankoubons.id）", required: false, dataType: "string"))
    tankoubonListOption.withParam(ParamSpec("order", ParamLocation.Query, description: "排序方向 asc/desc", required: false, dataType: "string"))
    table.add("GET /api/tankoubons", tankoubonListOption)
    table.add("GET /api/tankoubons/:id/metadata", rawOption("获取单行本元数据", "tankoubon", SCHEMA_TANKOUBON_METADATA))
    table.add("PUT /api/tankoubons/:id/metadata", apiBodyOption("更新单行本元数据", "tankoubon", SCHEMA_TANKOUBON_OP, SCHEMA_FREE_OBJECT))
    table.add("DELETE /api/tankoubons/:id", rawOption("删除单行本", "tankoubon", SCHEMA_TANKOUBON_OP))
    table.add("PUT /api/tankoubons/:id/:archive", rawOption("向单行本添加归档", "tankoubon", SCHEMA_TANKOUBON_OP))
    table.add("DELETE /api/tankoubons/:id/:archive", rawOption("从单行本移除归档", "tankoubon", SCHEMA_TANKOUBON_OP))
    table.add("PUT /api/tankoubons/:id/favorite", rawOption("收藏单行本", "tankoubon", SCHEMA_TANKOUBON_OP))
    table.add("DELETE /api/tankoubons/:id/favorite", rawOption("取消收藏单行本", "tankoubon", SCHEMA_TANKOUBON_OP))

    // ---- assets（4）----
    table.add("GET /api/assets/:id", binaryOption("读取资源文件", "asset", "application/octet-stream"))
    let uploadInitOption = apiBodyOption("初始化分片上传", "asset", SCHEMA_UPLOAD_INIT, SCHEMA_UPLOAD_INIT_REQUEST)
    uploadInitOption.withResponse(ResponseSpec(409, description: "目标文件已存在", contentType: "application/json", schema: envelope(SCHEMA_FREE_OBJECT)))
    table.add("POST /api/assets/upload/init", uploadInitOption)
    let uploadChunkOption = RouteOption()
        .withSummary("上传分片")
        .withTag("asset")
        .withParam(ParamSpec("taskId", ParamLocation.Query, description: "上传任务 ID", required: true, dataType: "string"))
        .withParam(ParamSpec("chunkIndex", ParamLocation.Query, description: "分片序号", required: true, dataType: "integer"))
        .withParam(ParamSpec("totalChunks", ParamLocation.Query, description: "分片总数", required: true, dataType: "integer"))
        .withRequestBody(RequestBodySpec(contentType: "application/octet-stream", schema: SCHEMA_BINARY, required: true))
        .withResponse(ResponseSpec(200, description: "成功", contentType: "application/json", schema: envelope(SCHEMA_FREE_OBJECT)))
    table.add("PUT /api/assets/upload/chunk", uploadChunkOption)
    table.add("DELETE /api/assets/upload/:taskId", apiOption("取消分片上传", "asset", SCHEMA_NULL))

    table
}

/**
 * 把集中表的 RouteOption 挂到已注册路由上，并补全：
 * - operationId（method + 路径派生，稳定可用于后续代码生成）；
 * - 路径参数 ParamSpec（来自 ignite 已解析的 route.paramNames）。
 *
 * 返回挂载成功的路由数，导出模式用它与路由总数对账。
 */
public func attachContractMetadata(app: App): Int64 {
    let table = buildContractOptions()
    var applied = 0i64
    for (route in app.router.getRoutes()) {
        let key = "${route.method} ${route.path}"
        match (table.get(key)) {
            case Some(opt) =>
                if (opt.operationId.size == 0) {
                    opt.operationId = deriveOperationId(route.method, route.path)
                }
                for (name in route.paramNames) {
                    if (name == "*") {
                        continue
                    }
                    opt.withParam(ParamSpec(name, ParamLocation.Path, description: "路径参数", required: true, dataType: "string"))
                }
                route.option = opt
                applied += 1
            case None => ()
        }
    }
    applied
}

func deriveOperationId(method: String, path: String): String {
    var id = method.trimAscii().toAsciiLower()
    for (segment in path.split("/")) {
        let trimmed = segment.trimAscii()
        if (trimmed.size == 0) {
            continue
        }
        var normalized = trimmed.replace(":", "by_").replace("*", "wildcard")
        normalized = normalized.replace("-", "_").replace(".", "_")
        id += "_" + normalized
    }
    id
}
