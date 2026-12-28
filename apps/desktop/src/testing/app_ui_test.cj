package lanlu_client_next.testing

import cui.*
import lanlu_client_next.app.*
import lanlu_client_next.net.CategoryItem
import lanlu_client_next.net.{SearchItem, SearchItemView}
import lanlu_client_next.net.SubtitleAttachment
import std.collection.ArrayList
import std.convert.Parsable
import std.env.getVariable
import std.fs.{Directory, File, OpenMode, Path, remove}
import std.sync.Mutex
import std.time.MonoTime

// 页面级 UI 自动化用例：通过 AppHarness（cui_kittest.Harness + 真实 appShell）驱动
// 指针/键盘/文本事件，断言模型状态与语义节点。网络流程使用 FakeServer，其余走离线 fixture。

private class RecordedRequest {
    let method: String
    let path: String
    let body: String

    init(method: String, path: String, body: String) {
        this.method = method
        this.path = path
        this.body = body
    }
}

private func fakeQueryParam(path: String, key: String): String {
    let begin = match (path.indexOf("?")) {
        case Some(i) => i + 1
        case None => return ""
    }
    let query = path[begin..]
    for (part in query.split("&")) {
        let kv = part.split("=")
        if (kv.size >= 2 && kv[0] == key) {
            return kv[1]
        }
    }
    ""
}

private func fakeParseIds(body: String): Array<Int64> {
    let out = ArrayList<Int64>()
    let open = match (body.indexOf("[")) {
        case Some(i) => i
        case None => return out.toArray()
    }
    let close = match (body.indexOf("]")) {
        case Some(i) => i
        case None => return out.toArray()
    }
    if (close > open + 1) {
        for (part in body[(open + 1)..close].split(",")) {
            match (Int64.tryParse(part.trimAscii())) {
                case Some(v) => out.add(v)
                case None => ()
            }
        }
    }
    out.toArray()
}

private class UiFake {
    // success | invalid | totp
    var loginMode: String = "success"
    var totpMode: String = "success"
    // step-up 校验模式：success | invalid
    var stepUpMode: String = "success"
    // login/me 返回的账号头像资产 ID（0 = 未设置头像）
    var loginAvatarAssetId: Int64 = 0
    // empty | paged | unauthorized | fail
    var searchMode: String = "empty"
    // suggest | empty | unauthorized
    var autocompleteMode: String = "suggest"
    // 书架搜索（pageSize=1000）的剩余失败次数：>0 时下一次书架请求返回 500。
    var shelfFailRemaining: Int64 = 0
    var totpEnabled: Bool = true
    var cronRunning: Bool = true
    // missing_task | conflict
    var uploadInitMode: String = "missing_task"
    // 资源上传统一成功（metadata_asset/tag_icon/...）：init 返回 taskId=99，任务首轮 running 后 completed。
    var assetUploadSuccess: Bool = false
    // AI 助手状态与聊天响应模式：ok | sse_error | http_error | stall
    var assistantEnabled: Bool = true
    var assistantConfigured: Bool = true
    var assistantAvailable: Bool = true
    var assistantModel: String = "test-model"
    var assistantChatMode: String = "ok"
    // /api/info 返回 500（测试连接失败路径）
    var infoFail: Bool = false
    // PUT metadata 返回 500（元数据保存失败路径）
    var metadataPutFail: Bool = false
    // 插件列表中 hdoujin 是否已启用（元数据插件选择/切换路径）
    var hdoujinEnabled: Bool = false
    // ARC_R1 收藏态（阅读器收藏切换后回填）
    var r1Favorite: Bool = false
    private let lock = Mutex()
    private let log = ArrayList<RecordedRequest>()
    private var favoriteCallsValue: Int64 = 0
    private var favoriteMethodValue: String = ""
    private var metadataCallsValue: Int64 = 0
    private var isNewValue: Bool = false
    private var isNewCallsValue: Int64 = 0
    private var deleteCallsValue: Int64 = 0
    private var tankAddCallsValue: Int64 = 0
    private var lastTotpBodyValue: String = ""
    private var filterOrder: Array<Int64> = [1, 2, 3]
    private var uploadTaskPollsValue: Int64 = 0

    private func loginBody(token: String): String {
        "{\"code\":0,\"message\":\"\",\"data\":{\"token\":{\"token\":\"${token}\"}," +
            "\"user\":{\"id\":7,\"username\":\"alice\",\"isAdmin\":true,\"avatarAssetId\":${loginAvatarAssetId}}}}"
    }

    private func record(method: String, path: String, body: String): Unit {
        synchronized(lock) {
            log.add(RecordedRequest(method, path, body))
        }
    }

    private func okBody(): FakeResponse {
        FakeResponse(200, body: "{\"code\":0,\"message\":\"\",\"data\":null}")
    }

    func requestCount(method: String, pathContains: String): Int64 {
        synchronized(lock) {
            var n = 0
            for (r in log) {
                if ((method.size == 0 || r.method == method) && r.path.contains(pathContains)) {
                    n += 1
                }
            }
            n
        }
    }

    func pathCount(pathContains: String): Int64 {
        requestCount("", pathContains)
    }

    func lastPath(method: String, pathContains: String): String {
        synchronized(lock) {
            var found = ""
            for (r in log) {
                if ((method.size == 0 || r.method == method) && r.path.contains(pathContains)) {
                    found = r.path
                }
            }
            found
        }
    }

    func lastBody(method: String, pathContains: String): String {
        synchronized(lock) {
            var found = ""
            for (r in log) {
                if ((method.size == 0 || r.method == method) && r.path.contains(pathContains)) {
                    found = r.body
                }
            }
            found
        }
    }

    func bodiesFor(method: String, pathContains: String): ArrayList<String> {
        let out = ArrayList<String>()
        synchronized(lock) {
            for (r in log) {
                if ((method.size == 0 || r.method == method) && r.path.contains(pathContains)) {
                    out.add(r.body)
                }
            }
        }
        out
    }

    func pathUris(): Array<String> {
        synchronized(lock) {
            let out = ArrayList<String>()
            for (r in log) {
                out.add("${r.method} ${r.path}")
            }
            out.toArray()
        }
    }

    // ---- 旧用例使用的计数 getter（保持兼容） ----
    func favoriteCalls(): Int64 {
        synchronized(lock) {
            favoriteCallsValue
        }
    }

    func favoriteMethod(): String {
        synchronized(lock) {
            favoriteMethodValue
        }
    }

    func metadataCalls(): Int64 {
        synchronized(lock) {
            metadataCallsValue
        }
    }

    func isNewCalls(): Int64 {
        synchronized(lock) {
            isNewCallsValue
        }
    }

    func deleteCalls(): Int64 {
        synchronized(lock) {
            deleteCallsValue
        }
    }

    func tankAddCalls(): Int64 {
        synchronized(lock) {
            tankAddCallsValue
        }
    }

    func lastTotpBody(): String {
        synchronized(lock) {
            lastTotpBodyValue
        }
    }

    private func autocompleteBody(): String {
        "{\"code\":0,\"message\":\"\",\"data\":{\"suggestions\":[" +
            "{\"value\":\"artist:alpha\",\"label\":\"alpha\",\"display\":\"alpha\"}," +
            "{\"value\":\"tag:beta\",\"label\":\"beta\",\"display\":\"beta\"}]}}"
    }

    private func shelfSearchBody(path: String): String {
        let favoriteOnly = path.contains("favoriteonly=1")
        let title = if (favoriteOnly) {
            "收藏条目"
        } else {
            "历史条目"
        }
        "{\"data\":[{\"arcid\":\"ARC_SHELF1\",\"title\":\"${title}\",\"pagecount\":24," +
            "\"progress\":3,\"isnew\":false,\"isfavorite\":${favoriteOnly},\"archivetype\":\"doujinshi\"," +
            "\"assets\":{\"cover\":0}}],\"page\":1,\"pageSize\":1000,\"recordsFiltered\":1,\"recordsTotal\":1}"
    }

    private func pagedSearchBody(page: Int64): String {
        "{\"data\":[{\"arcid\":\"ARC_P${page}\",\"title\":\"分页结果第${page}页\",\"pagecount\":30," +
            "\"progress\":0,\"isnew\":false,\"isfavorite\":false,\"archivetype\":\"doujinshi\"," +
            "\"assets\":{\"cover\":0}}],\"page\":${page},\"pageSize\":40,\"recordsFiltered\":80,\"recordsTotal\":80}"
    }

    private func assistantSseBody(): String {
        "event: status\ndata: {\"stage\":\"thinking\"}\n\n" +
            "event: step\ndata: {\"stage\":\"thinking\",\"round\":1}\n\n" +
            "event: step\ndata: {\"stage\":\"tool_start\",\"round\":2,\"tool\":\"lanlu_search\",\"arguments\":\"query=sea\"}\n\n" +
            "event: step\ndata: {\"stage\":\"tool_end\",\"round\":2,\"tool\":\"lanlu_search\",\"ok\":true," +
            "\"resultPreview\":\"找到 1 个档案\",\"attachments\":[{\"kind\":\"archive\",\"id\":\"ARC_D1\"," +
            "\"title\":\"海边的故事\",\"summary\":\"简介\",\"tags\":\"parody:东方\",\"coverAssetId\":\"42\"," +
            "\"pagecount\":\"24\"},{\"kind\":\"\",\"id\":\"bad\"}]}\n\n" +
            "event: delta\ndata: {\"content\":\"你好\"}\n\n" +
            "event: delta\ndata: {\"content\":\"！\"}\n\n" +
            "event: done\ndata: {\"toolCalls\":[\"lanlu_search\"],\"attachments\":[{\"kind\":\"archive\"," +
            "\"id\":\"ARC_D1\",\"title\":\"海边的故事\",\"summary\":\"简介\",\"tags\":\"parody:东方\"," +
            "\"coverAssetId\":\"42\",\"pagecount\":\"24\"}]}\n\n"
    }

    private func taskSnapshotBody(status: String): String {
        let running = "{\"id\":1,\"name\":\"扫描任务\",\"status\":\"running\",\"phase\":\"scan\"," +
            "\"message\":\"进行中\",\"task_type\":\"scan\",\"plugin_namespace\":\"\",\"progress\":50," +
            "\"priority\":1,\"trigger_source\":\"manual\",\"created_at\":\"2026-07-19 10:00:00\"," +
            "\"started_at\":\"2026-07-19 10:00:01\"}"
        let failed = "{\"id\":2,\"name\":\"失败任务\",\"status\":\"failed\",\"phase\":\"fail\"," +
            "\"message\":\"失败\",\"task_type\":\"metadata_plugin\",\"plugin_namespace\":\"ehmeta\"," +
            "\"progress\":0,\"priority\":2,\"trigger_source\":\"cron\",\"created_at\":\"2026-07-19 09:00:00\"," +
            "\"completed_at\":\"2026-07-19 09:01:00\"}"
        var tasks = ""
        var total: Int64 = 0
        if (status == "running") {
            tasks = running
            total = 1
        } else if (status == "failed") {
            tasks = failed
            total = 1
        } else if (status == "all" || status.size == 0) {
            tasks = "${running},${failed}"
            total = 2
        }
        "event: snapshot\ndata: {\"v\":2,\"event_type\":\"snapshot\",\"data\":{\"tasks\":[${tasks}],\"total\":${total}}}\n\n"
    }

    private func sysSettingsBody(): String {
        "{\"code\":0,\"message\":\"\",\"data\":[" +
            "{\"key\":\"STORAGE_ENABLED\",\"value\":\"true\",\"valueType\":\"boolean\",\"category\":\"storage\"," +
            "\"description\":{\"zh\":\"启用存储\",\"en\":\"Enable storage\"}}," +
            "{\"key\":\"STORAGE_ROOT\",\"value\":\"/data/archives\",\"valueType\":\"string\",\"category\":\"storage\"," +
            "\"description\":{\"zh\":\"存储根目录\",\"en\":\"Storage root\"}}," +
            "{\"key\":\"CACHE_TTL\",\"value\":\"3600\",\"valueType\":\"long\",\"category\":\"storage\"," +
            "\"description\":{\"zh\":\"缓存时长\",\"en\":\"Cache ttl\"}}," +
            "{\"key\":\"TASKPOOL_WORKERS\",\"value\":\"4\",\"valueType\":\"long\",\"category\":\"performance\"," +
            "\"description\":{\"zh\":\"工作线程\",\"en\":\"Workers\"}}," +
            "{\"key\":\"ROCKSDB_COMPRESSION\",\"value\":\"lz4\",\"valueType\":\"string\",\"category\":\"performance\"," +
            "\"description\":{\"zh\":\"压缩算法\",\"en\":\"Compression\"}}," +
            "{\"key\":\"SERVER_PORT\",\"value\":\"8080\",\"valueType\":\"long\",\"category\":\"server\"," +
            "\"description\":{\"zh\":\"服务端口\",\"en\":\"Port\"}}," +
            "{\"key\":\"SSL_ENABLED\",\"value\":\"false\",\"valueType\":\"boolean\",\"category\":\"ssl\"," +
            "\"description\":{\"zh\":\"启用SSL\",\"en\":\"SSL\"}}," +
            "{\"key\":\"ENABLE_INITIAL_SCAN\",\"value\":\"false\",\"valueType\":\"boolean\",\"category\":\"startup\"," +
            "\"description\":{\"zh\":\"启动扫描\",\"en\":\"Startup scan\"}}" + "]}"
    }

    private func tokenPermissionsBody(): String {
        let keys = ["read", "write", "categories", "files", "sources", "scrape", "plugins", "tasks", "ai",
            "users", "system"]
        let labels = ["读取", "写入", "分类", "文件", "在线源", "刮削", "插件", "任务", "AI", "用户", "系统"]
        let labelsEn = ["Read", "Write", "Categories", "Files", "Sources", "Scrape", "Plugins", "Tasks", "AI",
            "Users", "System"]
        var parts = ""
        for (i in 0..keys.size) {
            if (i > 0) {
                parts += ","
            }
            parts += "{\"key\":\"${keys[i]}\",\"label\":\"${labels[i]}\",\"label_en\":\"${labelsEn[i]}\"," +
                "\"description\":\"权限 ${keys[i]}\",\"description_en\":\"Permission ${keys[i]}\"}"
        }
        "{\"code\":0,\"message\":\"\",\"data\":{\"permissions\":[${parts}]}}"
    }

    private func smartFilterJson(id: Int64): String {
        match (id) {
            case 1 => "{\"id\":1,\"name\":\"本周新增\",\"icon\":\"\",\"query\":\"\",\"sort_by\":\"date_added\"," +
                "\"sort_order\":\"desc\",\"newonly\":true,\"untaggedonly\":false,\"sort_order_num\":1,\"enabled\":true}"
            case 2 => "{\"id\":2,\"name\":\"待补标签\",\"icon\":\"\",\"query\":\"\",\"sort_by\":\"\"," +
                "\"sort_order\":\"desc\",\"newonly\":false,\"untaggedonly\":true,\"sort_order_num\":2,\"enabled\":true}"
            case _ => "{\"id\":3,\"name\":\"高分\",\"icon\":\"\",\"query\":\"score>8\",\"sort_by\":\"\"," +
                "\"sort_order\":\"desc\",\"newonly\":false,\"untaggedonly\":false,\"sort_order_num\":3,\"enabled\":false}"
        }
    }

    func handle(req: FakeRequest): FakeResponse {
        record(req.method, req.path, req.body)
        let path = req.path
        let method = req.method
        if (path == "/api/info") {
            if (infoFail) {
                return FakeResponse(500, body: "{\"code\":500,\"message\":\"info failure\"}")
            }
            return FakeResponse(200,
                body: "{\"name\":\"Fake Server\",\"version\":\"2.0.0\",\"version_name\":\"Test\"," +
                    "\"versionName\":\"Test\",\"motd\":\"fake motd\",\"total_archives\":321," +
                    "\"total_pages_read\":654,\"totalArchives\":321,\"totalPagesRead\":654," +
                    "\"db_extensions\":[{\"name\":\"sqlite\",\"enabled\":true,\"version\":\"3.0\"}]}")
        }
        if (method == "POST" && path == "/api/auth/login") {
            match (loginMode) {
                case "invalid" => return FakeResponse(401, body: "{\"code\":401,\"message\":\"invalid credentials\"}")
                case "totp" => return FakeResponse(202,
                    body: "{\"code\":202,\"message\":\"totp required\",\"data\":{\"requiresTotp\":true," +
                        "\"challengeId\":\"ch-1\",\"methods\":[\"totp\"]}}")
                case _ => return FakeResponse(200, body: loginBody("tok-1"))
            }
        }
        if (method == "POST" && path == "/api/auth/login/totp/verify") {
            synchronized(lock) {
                lastTotpBodyValue = req.body
            }
            if (totpMode == "invalid") {
                return FakeResponse(401, body: "{\"code\":401,\"message\":\"invalid totp\"}")
            }
            return FakeResponse(200, body: loginBody("tok-totp"))
        }
        if (method == "GET" && path == "/api/auth/me") {
            return FakeResponse(200,
                body: "{\"code\":0,\"message\":\"\",\"data\":{\"user\":{\"id\":7,\"username\":\"alice\"," +
                    "\"isAdmin\":true,\"avatarAssetId\":${loginAvatarAssetId}}}}")
        }
        if (method == "POST" && path == "/api/auth/logout") {
            return okBody()
        }
        if (method == "GET" && path == "/api/auth/step-up/options") {
            let methods = if (totpEnabled) {
                "[\"password\",\"totp\"]"
            } else {
                "[\"password\"]"
            }
            return FakeResponse(200, body: "{\"code\":0,\"message\":\"\",\"data\":{\"methods\":${methods}}}")
        }
        if (method == "POST" && path == "/api/auth/step-up/password") {
            if (stepUpMode == "invalid") {
                return FakeResponse(401, body: "{\"code\":401,\"message\":\"当前密码错误\"}")
            }
            return FakeResponse(200, body: "{\"code\":0,\"message\":\"step up verified\",\"data\":null}")
        }
        if (method == "POST" && path == "/api/auth/step-up/totp") {
            if (stepUpMode == "invalid") {
                return FakeResponse(401, body: "{\"code\":401,\"message\":\"验证码错误\"}")
            }
            return FakeResponse(200, body: "{\"code\":0,\"message\":\"step up verified\",\"data\":null}")
        }
        if (method == "GET" && path == "/api/auth/token-permissions") {
            return FakeResponse(200, body: tokenPermissionsBody())
        }
        if (method == "POST" && path == "/api/auth/totp/enroll/start") {
            return FakeResponse(200,
                body: "{\"code\":0,\"message\":\"ok\",\"data\":{\"challengeId\":\"ch-enroll\"," +
                    "\"secret\":\"JBSWY3DPEHPK3PXP\",\"manualEntryKey\":\"JBSWY3DPEHPK3PXP\"," +
                    "\"otpauthUri\":\"otpauth://totp/Lanlu:alice?secret=JBSWY3DPEHPK3PXP\"," +
                    "\"issuer\":\"Lanlu\",\"accountName\":\"alice\"}}")
        }
        if (method == "POST" && path == "/api/auth/totp/enroll/confirm") {
            synchronized(lock) {
                totpEnabled = true
            }
            return FakeResponse(200,
                body: "{\"code\":0,\"message\":\"ok\",\"data\":{\"recoveryCodes\":[\"ENROLL-1111\",\"ENROLL-2222\"]}}")
        }
        if (method == "GET" && path.startsWith("/api/auth/avatar/")) {
            return FakeResponse(404, body: "{\"code\":404,\"message\":\"avatar not found\"}")
        }
        // ---- AI 助手 ----
        if (method == "GET" && path == "/api/assistant/status") {
            let en = if (assistantEnabled) {
                "true"
            } else {
                "false"
            }
            let cfg = if (assistantConfigured) {
                "true"
            } else {
                "false"
            }
            let av = if (assistantAvailable) {
                "true"
            } else {
                "false"
            }
            return FakeResponse(200,
                body: "{\"code\":0,\"message\":\"\",\"data\":{\"enabled\":" + en + ",\"configured\":" + cfg +
                    ",\"available\":" + av + ",\"model\":\"" + assistantModel + "\"}}")
        }
        if (method == "POST" && path == "/api/assistant/chat") {
            if (assistantChatMode == "http_error") {
                return FakeResponse(500, body: "{\"code\":500,\"message\":\"余额不足\"}")
            }
            if (assistantChatMode == "sse_error") {
                return FakeResponse(200,
                    body: "event: status\ndata: {\"stage\":\"thinking\"}\n\n" +
                        "event: error\ndata: {\"message\":\"模型请求失败\"}\n\n",
                    contentType: "text/event-stream")
            }
            let stall = if (assistantChatMode == "stall") {
                450
            } else {
                0
            }
            return FakeResponse(200, body: assistantSseBody(), contentType: "text/event-stream", stallMs: stall)
        }
        // ---- 账户安全 ----
        if (method == "GET" && path == "/api/auth/totp/status") {
            let en = if (totpEnabled) {
                "true"
            } else {
                "false"
            }
            return FakeResponse(200,
                body: "{\"code\":0,\"message\":\"\",\"data\":{\"enabled\":${en}," +
                    "\"credentialName\":\"认证器应用\",\"createdAt\":\"2026-03-18\",\"recoveryCodesRemaining\":8}}")
        }
        if (method == "DELETE" && path == "/api/auth/totp") {
            synchronized(lock) {
                totpEnabled = false
            }
            return okBody()
        }
        if (method == "POST" && path == "/api/auth/totp/recovery-codes/regenerate") {
            return FakeResponse(200,
                body: "{\"code\":0,\"message\":\"ok\",\"data\":{\"recoveryCodes\":[\"RECOVERY-AAAA\",\"RECOVERY-BBBB\"]}}")
        }
        if (method == "GET" && path == "/api/auth/sessions") {
            return FakeResponse(200,
                body: "{\"code\":0,\"message\":\"\",\"data\":[" +
                    "{\"id\":11,\"name\":\"Windows · Chrome\",\"prefix\":\"lanlu_Kd82\"," +
                    "\"createdAt\":\"2026-07-12\",\"lastUsedAt\":\"2026-07-19 10:00\",\"lastUsedIp\":\"192.168.1.23\",\"current\":true}," +
                    "{\"id\":9,\"name\":\"Android\",\"prefix\":\"lanlu_3fE0\"," +
                    "\"createdAt\":\"2026-06-28\",\"lastUsedAt\":\"2026-07-18 22:41\",\"lastUsedIp\":\"192.168.1.45\",\"current\":false}]}")
        }
        if (method == "POST" && path == "/api/auth/sessions/revoke-others") {
            return okBody()
        }
        if (method == "DELETE" && path.startsWith("/api/auth/sessions/")) {
            return okBody()
        }
        if (method == "GET" && path == "/api/auth/tokens") {
            return FakeResponse(200,
                body: "{\"code\":0,\"message\":\"\",\"data\":{\"tokens\":[{\"id\":3,\"name\":\"sync脚本\"," +
                    "\"prefix\":\"lanlu_t0k3n\",\"permissions\":[\"read\",\"write\"]}]}}")
        }
        if (method == "POST" && path == "/api/auth/tokens") {
            return FakeResponse(200,
                body: "{\"code\":0,\"message\":\"created\",\"data\":{\"token\":{\"id\":5,\"name\":\"新Token\"," +
                    "\"prefix\":\"lanlu_new\",\"token\":\"lanlu_secret_token\",\"permissions\":[\"read\"]}}}")
        }
        if (method == "PUT" && path.startsWith("/api/auth/tokens/") && path.endsWith("/permissions")) {
            return okBody()
        }
        if (method == "DELETE" && path.startsWith("/api/auth/tokens/")) {
            return okBody()
        }
        if (method == "GET" && path == "/api/auth/webauthn/credentials") {
            return FakeResponse(200,
                body: "{\"code\":0,\"message\":\"\",\"data\":[{\"id\":7,\"name\":\"我的工作电脑\"," +
                    "\"credentialId\":\"9f3a21c7\",\"algorithm\":\"ES256\",\"userVerified\":true," +
                    "\"lastUsedAt\":\"2026-07-19 09:58\"}]}")
        }
        if (method == "DELETE" && path.startsWith("/api/auth/webauthn/credentials/")) {
            return okBody()
        }
        if ((method == "POST" && path == "/api/auth/username") || (method == "POST" && path == "/api/auth/password")) {
            return okBody()
        }
        // ---- 用户管理 ----
        if (method == "GET" && path == "/api/auth/admin/users") {
            return FakeResponse(200,
                body: "{\"code\":0,\"message\":\"\",\"data\":{\"users\":[" +
                    "{\"id\":1,\"username\":\"alice\",\"isAdmin\":false,\"createdAt\":\"2026-01-01\"}," +
                    "{\"id\":2,\"username\":\"admin\",\"isAdmin\":true,\"createdAt\":\"2025-12-01\"}]}}")
        }
        if (method == "POST" && path == "/api/auth/admin/users") {
            return FakeResponse(200,
                body: "{\"code\":0,\"message\":\"\",\"data\":{\"username\":\"bob\",\"password\":\"InitPass#2026\"}}")
        }
        if (method == "POST" && path.contains("/reset-password")) {
            return FakeResponse(200, body: "{\"code\":0,\"message\":\"\",\"data\":{\"password\":\"ResetPass#2026\"}}")
        }
        if (method == "PUT" && path.startsWith("/api/auth/admin/users/")) {
            return okBody()
        }
        if (method == "DELETE" && path.startsWith("/api/auth/admin/users/")) {
            return okBody()
        }
        // ---- 系统设置 / 分类管理 ----
        if (method == "GET" && path == "/api/admin/system/settings") {
            return FakeResponse(200, body: sysSettingsBody())
        }
        if (method == "PUT" && path == "/api/admin/system/settings/batch") {
            return okBody()
        }
        if (method == "GET" && path == "/api/admin/categories") {
            return FakeResponse(200,
                body: "{\"code\":0,\"message\":\"\",\"data\":[" +
                    "{\"id\":1,\"catid\":\"doujinshi\",\"name\":\"同人志\",\"scan_path\":\"/content/doujinshi\"," +
                    "\"description\":\"同人志分类\",\"sort_order\":1,\"enabled\":true,\"plugins\":[],\"cover_asset_id\":0,\"archive_count\":486}," +
                    "{\"id\":2,\"catid\":\"artbook\",\"name\":\"画集\",\"scan_path\":\"/content/artbook\"," +
                    "\"description\":\"画集分类\",\"sort_order\":2,\"enabled\":false,\"plugins\":[],\"cover_asset_id\":0,\"archive_count\":74}]}")
        }
        if (method == "POST" && path == "/api/categories/scan") {
            return okBody()
        }
        if (method == "POST" && path.startsWith("/api/categories/") && path.endsWith("/scan")) {
            return okBody()
        }
        if (method == "POST" && path == "/api/categories") {
            return okBody()
        }
        if (method == "PUT" && path.startsWith("/api/categories/")) {
            return okBody()
        }
        if (method == "DELETE" && path.startsWith("/api/categories/")) {
            return okBody()
        }
        if (path.startsWith("/api/categories")) {
            return FakeResponse(200,
                body: "{\"code\":0,\"message\":\"\",\"data\":[" +
                    "{\"id\":1,\"catid\":\"cat1\",\"name\":\"分类一\",\"archive_count\":2}]}")
        }
        // ---- 标签管理 / 统计 ----
        if (method == "GET" && path.startsWith("/api/tags/autocomplete")) {
            if (autocompleteMode == "unauthorized") {
                return FakeResponse(401, body: "{\"code\":401,\"message\":\"登录状态已失效，请重新登录\"}")
            }
            if (autocompleteMode == "empty") {
                return FakeResponse(200, body: "{\"code\":0,\"message\":\"\",\"data\":{\"suggestions\":[]}}")
            }
            return FakeResponse(200, body: autocompleteBody())
        }
        if (method == "GET" && path == "/api/tags/namespaces") {
            return FakeResponse(200,
                body: "{\"code\":0,\"message\":\"\",\"data\":{\"namespaces\":[\"parody\",\"female\"]}}")
        }
        if (method == "GET" && path.startsWith("/api/tags/cloud")) {
            return FakeResponse(200,
                body: "{\"code\":0,\"message\":\"\",\"data\":{\"items\":[{\"tag\":\"汉化\",\"display\":\"汉化\",\"count\":44}," +
                    "{\"tag\":\"原创\",\"display\":\"原创\",\"count\":38}],\"total\":2}}")
        }
        if (method == "GET" && (path == "/api/tags" || path.startsWith("/api/tags?"))) {
            let offset = fakeQueryParam(path, "offset")
            if (offset == "20") {
                return FakeResponse(200,
                    body: "{\"code\":0,\"message\":\"\",\"data\":{\"items\":[" +
                        "{\"id\":21,\"namespace\":\"parody\",\"name\":\"second_page\",\"links\":\"\"," +
                        "\"translations\":{\"zh\":{\"text\":\"第二页标签\"},\"en\":{\"text\":\"Second Page\"}}}]," +
                        "\"total\":45,\"limit\":20,\"offset\":20}}")
            }
            return FakeResponse(200,
                body: "{\"code\":0,\"message\":\"\",\"data\":{\"items\":[" +
                    "{\"id\":1,\"namespace\":\"parody\",\"name\":\"touhou_project\",\"links\":\"\"," +
                    "\"translations\":{\"zh\":{\"text\":\"东方Project\"},\"en\":{\"text\":\"Touhou Project\"}}}," +
                    "{\"id\":2,\"namespace\":\"female\",\"name\":\"sole_female\",\"links\":\"\"," +
                    "\"translations\":{\"zh\":{\"text\":\"纯女主\"},\"en\":{\"text\":\"Sole Female\"}}}]," +
                    "\"total\":45,\"limit\":20,\"offset\":0}}")
        }
        if (method == "GET" && path == "/api/admin/tags/export") {
            return FakeResponse(200,
                body: "{\"code\":0,\"message\":\"\",\"data\":{\"generated_at\":\"2026-01-01T00:00:00Z\",\"tags\":[" +
                    "{\"namespace\":\"parody\",\"name\":\"touhou_project\",\"translations\":{\"zh\":{\"text\":\"东方Project\",\"intro\":\"\"}},\"links\":\"\"}]}}")
        }
        if (method == "POST" && path == "/api/admin/tags/import/init") {
            return FakeResponse(200,
                body: "{\"code\":0,\"message\":\"\",\"data\":{\"success\":1,\"job\":7,\"chunk_size\":1024}}")
        }
        if (method == "PUT" && path.startsWith("/api/admin/tags/import/chunk")) {
            return okBody()
        }
        if (method == "POST" && path.startsWith("/api/admin/tags/import/complete")) {
            return FakeResponse(200, body: "{\"code\":0,\"message\":\"\",\"data\":{\"success\":1,\"job\":7}}")
        }
        if ((method == "POST" || method == "PUT" || method == "DELETE") && path.startsWith("/api/admin/tags")) {
            return okBody()
        }
        if (method == "GET" && path == "/api/user/stats") {
            return FakeResponse(200,
                body: "{\"code\":0,\"message\":\"\",\"data\":{\"favoriteCount\":5,\"readCount\":7," +
                    "\"totalPagesRead\":123,\"totalArchives\":45}}")
        }
        if (method == "GET" && path.startsWith("/api/user/trend")) {
            return FakeResponse(200,
                body: "{\"code\":0,\"message\":\"\",\"data\":{\"trend\":[{\"date\":\"2026-07-01\",\"count\":2}," +
                    "{\"date\":\"2026-07-02\",\"count\":4}]}}")
        }
        // ---- 智能分类 ----
        if (method == "GET" && path == "/api/smart_filters") {
            let parts = ArrayList<String>()
            let order = synchronized(lock) {
                filterOrder
            }
            for (id in order) {
                if (id != 3) {
                    parts.add(smartFilterJson(id))
                }
            }
            let joined = String.join(parts.toArray(), delimiter: ",")
            return FakeResponse(200, body: "{\"code\":0,\"message\":\"\",\"data\":{\"items\":[${joined}]}}")
        }
        if (method == "GET" && path == "/api/admin/smart_filters") {
            let parts = ArrayList<String>()
            let order = synchronized(lock) {
                filterOrder
            }
            for (id in order) {
                parts.add(smartFilterJson(id))
            }
            let joined = String.join(parts.toArray(), delimiter: ",")
            return FakeResponse(200, body: "{\"code\":0,\"message\":\"\",\"data\":{\"items\":[${joined}]}}")
        }
        if (method == "POST" && path == "/api/admin/smart_filters/reorder") {
            let ids = fakeParseIds(req.body)
            if (ids.size > 0) {
                synchronized(lock) {
                    filterOrder = ids
                }
            }
            return okBody()
        }
        if (method == "POST" && path == "/api/admin/smart_filters") {
            return okBody()
        }
        if (method == "POST" && path.startsWith("/api/admin/smart_filters/")) {
            return okBody()
        }
        if ((method == "PUT" || method == "DELETE") && path.startsWith("/api/admin/smart_filters/")) {
            return okBody()
        }
        // ---- 插件管理 ----
        if (method == "GET" && path == "/api/admin/plugins") {
            let hdoujin = if (hdoujinEnabled) {
                "true"
            } else {
                "false"
            }
            return FakeResponse(200,
                body: "{\"code\":0,\"message\":\"\",\"data\":[{" +
                    "\"name\":\"EhMeta\",\"namespace\":\"ehmeta\",\"version\":\"1.4.2\",\"plugin_type\":\"metadata\"," +
                    "\"author\":\"lanlup\",\"description\":\"E站元数据\",\"update_url\":\"https://store.example/ehmeta\"," +
                    "\"enabled\":true,\"installed\":true,\"has_schema\":true}," +
                    "{\"name\":\"Hdoujin\",\"namespace\":\"hdoujin\",\"version\":\"0.9.0\",\"plugin_type\":\"metadata\"," +
                    "\"author\":\"community\",\"description\":\"Hdoujin 元数据下载\",\"enabled\":${hdoujin},\"installed\":true,\"has_schema\":false}," +
                    "{\"name\":\"Downloader\",\"namespace\":\"dl\",\"version\":\"1.0\",\"plugin_type\":\"download\"," +
                    "\"author\":\"x\",\"description\":\"下载器\",\"enabled\":false,\"installed\":true,\"has_schema\":false}]}")
        }
        if (method == "GET" && path == "/api/admin/plugins/catalog") {
            return FakeResponse(200,
                body: "{\"code\":0,\"message\":\"\",\"data\":{\"sources\":[" +
                    "{\"url\":\"https://store.example/releases\",\"ok\":true,\"error\":\"\",\"catalog\":{\"plugins\":[" +
                    "{\"plugin\":\"demo\",\"namespace\":\"demo\",\"name\":\"Demo Plugin\",\"version\":\"1.2.0\"," +
                    "\"type\":\"metadata\",\"description\":\"演示商店插件\",\"author\":\"store\",\"asset\":\"demo-wasip1.wasm\"}]}}," +
                    "{\"url\":\"https://bad.example/releases\",\"ok\":false,\"error\":\"timeout\"}]}}")
        }
        if (method == "POST" && path == "/api/admin/plugins/install") {
            return FakeResponse(200,
                body: "{\"code\":0,\"message\":\"\",\"data\":{\"success\":1,\"message\":\"插件安装成功\"}}")
        }
        if (method == "POST" && path.endsWith("/check_update")) {
            return FakeResponse(200,
                body: "{\"success\":1,\"has_update\":true,\"old_version\":\"1.4.2\",\"new_version\":\"1.5.0\"}")
        }
        if (method == "POST" && path.endsWith("/update")) {
            return FakeResponse(200,
                body: "{\"success\":1,\"message\":\"插件更新成功\"}")
        }
        if (method == "GET" && path == "/api/admin/plugins/ehmeta/config") {
            return FakeResponse(200,
                body: "{\"code\":0,\"message\":\"\",\"data\":{\"has_schema\":true,\"parameters\":[" +
                    "{\"name\":\"cookie\",\"type\":\"string\",\"desc\":\"Cookie\",\"default_value\":\"abc\",\"value\":\"\"}," +
                    "{\"name\":\"timeout\",\"type\":\"int\",\"desc\":\"Timeout\",\"default_value\":\"30\",\"value\":\"30\"}," +
                    "{\"name\":\"enabled\",\"type\":\"bool\",\"desc\":\"Enabled\",\"default_value\":\"false\",\"value\":\"true\"}]}}")
        }
        if (method == "GET" && path.startsWith("/api/admin/plugins/") && path.endsWith("/config")) {
            return FakeResponse(200, body: "{\"code\":0,\"message\":\"\",\"data\":[]}")
        }
        if ((method == "PUT" || method == "DELETE") && path.startsWith("/api/admin/plugins/")) {
            return okBody()
        }
        // ---- 定时任务 ----
        if (method == "GET" && path == "/api/admin/cron/status") {
            let running = if (synchronized(lock) {
                cronRunning
            }) {
                "true"
            } else {
                "false"
            }
            return FakeResponse(200,
                body: "{\"code\":0,\"message\":\"\",\"data\":{\"running\":${running},\"totalTasks\":2,\"enabledTasks\":2}}")
        }
        if (method == "POST" && path == "/api/admin/cron/stop") {
            synchronized(lock) {
                cronRunning = false
            }
            return okBody()
        }
        if (method == "POST" && path == "/api/admin/cron/start") {
            synchronized(lock) {
                cronRunning = true
            }
            return okBody()
        }
        if (method == "GET" && path == "/api/admin/cron/task-types") {
            return FakeResponse(200,
                body: "{\"code\":0,\"message\":\"\",\"data\":{\"types\":[{\"value\":\"scan_all_categories\",\"label\":\"全库扫描\"}]}}")
        }
        if (method == "POST" && path == "/api/admin/cron/validate") {
            return FakeResponse(200,
                body: "{\"code\":0,\"message\":\"\",\"data\":{\"valid\":true,\"error\":\"\",\"nextRuns\":[\"2026-07-20 06:00:00\"]}}")
        }
        if (method == "GET" && path == "/api/admin/cron/tasks") {
            return FakeResponse(200,
                body: "{\"code\":0,\"message\":\"\",\"data\":{\"tasks\":[" +
                    "{\"id\":1,\"name\":\"每日元数据补全\",\"cronExpression\":\"0 6 * * *\",\"taskType\":\"metadata_plugin\"," +
                    "\"taskParameters\":\"{}\",\"enabled\":true,\"priority\":3,\"timeoutSeconds\":3600,\"runCount\":42," +
                    "\"lastRunAt\":\"2026-07-19 06:00:00\",\"lastRunSuccess\":true,\"nextRunAt\":\"2026-07-20 06:00:00\"}," +
                    "{\"id\":2,\"name\":\"每周缓存清理\",\"cronExpression\":\"0 3 * * 0\",\"taskType\":\"clear_cache\"," +
                    "\"taskParameters\":\"\",\"enabled\":true,\"priority\":1,\"timeoutSeconds\":600,\"runCount\":12}]}}")
        }
        if (method == "POST" && path == "/api/admin/cron/tasks") {
            return okBody()
        }
        if (method == "PUT" && path.startsWith("/api/admin/cron/tasks/")) {
            return okBody()
        }
        if (method == "DELETE" && path.startsWith("/api/admin/cron/tasks/")) {
            return okBody()
        }
        if (method == "POST" && path.startsWith("/api/admin/cron/tasks/")) {
            return okBody()
        }
        // ---- 任务池（SSE 快照 + 取消/重试） ----
        if (method == "GET" && path.startsWith("/api/admin/taskpool/tasks")) {
            let status = fakeQueryParam(path, "status")
            return FakeResponse(200, body: taskSnapshotBody(status), contentType: "text/event-stream")
        }
        if (method == "GET" && path == "/api/admin/taskpool/99") {
            let running = synchronized(lock) {
                uploadTaskPollsValue += 1
                uploadTaskPollsValue <= 1
            }
            if (running) {
                return FakeResponse(200,
                    body: "{\"id\":99,\"name\":\"资源上传\",\"task_type\":\"upload\",\"status\":\"running\"," +
                        "\"progress\":0,\"message\":\"\"}")
            }
            return FakeResponse(200,
                body: "{\"id\":99,\"name\":\"资源上传\",\"task_type\":\"upload\",\"status\":\"completed\"," +
                    "\"progress\":100,\"message\":\"\",\"result\":" +
                    "\"{\\\"success\\\":1,\\\"assetId\\\":555,\\\"avatarAssetId\\\":555}\"}")
        }
        if (method == "POST" && path.startsWith("/api/admin/taskpool/")) {
            return okBody()
        }
        // ---- 搜索（含书架大页与合集成员） ----
        if (path.startsWith("/api/search")) {
            if (path.contains("tankoubon_id=")) {
                return FakeResponse(200,
                    body: "{\"data\":[{\"arcid\":\"ARC_M0\",\"title\":\"第1话 相遇\",\"pagecount\":24," +
                        "\"progress\":24,\"isnew\":false,\"isfavorite\":false,\"archivetype\":\"doujinshi\"," +
                        "\"assets\":{\"cover\":0}},{\"arcid\":\"ARC_M1\",\"title\":\"第2话 暗流\",\"pagecount\":28," +
                        "\"progress\":0,\"isnew\":false,\"isfavorite\":false,\"archivetype\":\"doujinshi\"," +
                        "\"assets\":{\"cover\":0}}],\"page\":1,\"pageSize\":256,\"recordsFiltered\":2,\"recordsTotal\":2}")
            }
            if (path.contains("pageSize=1000")) {
                let shouldFail = synchronized(lock) {
                    if (shelfFailRemaining > 0) {
                        shelfFailRemaining -= 1
                        true
                    } else {
                        false
                    }
                }
                if (shouldFail) {
                    return FakeResponse(500, body: "{\"code\":500,\"message\":\"shelf failure\"}")
                }
                return FakeResponse(200, body: shelfSearchBody(path))
            }
            if (searchMode == "unauthorized") {
                return FakeResponse(401, body: "{\"code\":401,\"message\":\"登录状态已失效，请重新登录\"}")
            }
            if (searchMode == "fail") {
                return FakeResponse(500, body: "{\"code\":500,\"message\":\"search failure\"}")
            }
            if (searchMode == "paged") {
                let page = match (Int64.tryParse(fakeQueryParam(path, "page"))) {
                    case Some(v) => v
                    case None => 1
                }
                return FakeResponse(200, body: pagedSearchBody(page))
            }
            return FakeResponse(200,
                body: "{\"data\":[],\"page\":1,\"pageSize\":0,\"recordsFiltered\":0,\"recordsTotal\":0}")
        }
        // ---- 详情档案 ----
        if (method == "GET" && path.startsWith("/api/archives/ARC_D1/metadata")) {
            synchronized(lock) {
                metadataCallsValue += 1
            }
            let isNewText = synchronized(lock) {
                if (isNewValue) {
                    "true"
                } else {
                    "false"
                }
            }
            return FakeResponse(200,
                body: "{\"arcid\":\"ARC_D1\",\"title\":\"detail\",\"pagecount\":24,\"isfavorite\":false," +
                    "\"isnew\":${isNewText}}")
        }
        if (method == "PUT" && path.startsWith("/api/archives/ARC_D1/metadata")) {
            if (metadataPutFail) {
                return FakeResponse(500, body: "{\"code\":500,\"message\":\"metadata failure\"}")
            }
            return okBody()
        }
        if ((method == "PUT" || method == "DELETE") && path == "/api/archives/ARC_D1/isnew") {
            synchronized(lock) {
                isNewValue = (method == "PUT")
                isNewCallsValue += 1
            }
            return okBody()
        }
        if ((method == "PUT" || method == "DELETE") && path.startsWith("/api/archives/") && path.endsWith("/isnew")) {
            synchronized(lock) {
                isNewCallsValue += 1
            }
            return okBody()
        }
        if (method == "GET" && path.startsWith("/api/archives/ARC300/metadata")) {
            return FakeResponse(200,
                body: "{\"arcid\":\"ARC300\",\"title\":\"卡片档案300\",\"description\":\"卡片简介\",\"pagecount\":20," +
                    "\"progress\":0,\"isnew\":false,\"isfavorite\":false,\"tags\":[\"tag:card\"],\"assets\":[]}")
        }
        if (method == "PUT" && path.startsWith("/api/archives/ARC300/metadata")) {
            return okBody()
        }
        if (method == "GET" && path.startsWith("/api/archives/ARC300/files")) {
            return FakeResponse(200, body: "{\"pages\":[]}")
        }
        if (method == "DELETE" && path.startsWith("/api/archives/") && !path.endsWith("/favorite") &&
            !path.endsWith("/isnew")) {
            synchronized(lock) {
                deleteCallsValue += 1
            }
            return okBody()
        }
        if (method == "GET" && path.startsWith("/api/archives/") && path.contains("/tankoubons")) {
            return FakeResponse(200,
                body: "{\"filtered\":1,\"result\":[{\"tankoubon_id\":\"TANK_1\",\"title\":\"测试合集\"," +
                    "\"children\":[\"ARC_D1\"],\"archive_count\":1,\"pagecount\":24,\"progress\":0}],\"total\":1}")
        }
        if (method == "GET" && path.startsWith("/api/tankoubons/TANK_CTX/metadata")) {
            return FakeResponse(200,
                body: "{\"id\":\"TANK_CTX\",\"tankoubon_id\":\"TANK_CTX\",\"title\":\"菜单合集\",\"name\":\"菜单合集\"," +
                    "\"description\":\"合集菜单简介\",\"tags\":[\"tag:tank\"],\"children\":[\"ARC300\"]," +
                    "\"archive_count\":1,\"pagecount\":20,\"progress\":0,\"assets\":{\"cover\":0}}")
        }
        if (method == "GET" && path.startsWith("/api/tankoubons/TANK_1/metadata")) {
            return FakeResponse(200,
                body: "{\"id\":\"TANK_1\",\"tankoubon_id\":\"TANK_1\",\"title\":\"某个合集\",\"name\":\"某个合集\"," +
                    "\"description\":\"合集简介\",\"archive_count\":2,\"pagecount\":52,\"progress\":12.0," +
                    "\"tags\":[\"parody:原作名\"],\"children\":[\"ARC_M0\",\"ARC_M1\"]," +
                    "\"assets\":{\"cover\":0},\"created_at\":\"2024-06-12 10:00:00\",\"updated_at\":\"2024-11-02 22:14:00\"}")
        }
        if (method == "GET" && path.startsWith("/api/recommendations")) {
            return FakeResponse(200,
                body: "{\"scene\":\"tankoubon_related\",\"data\":[],\"page\":1,\"pageSize\":12," +
                    "\"recordsFiltered\":0,\"recordsTotal\":0}")
        }
        if (method == "PUT" && path.startsWith("/api/tankoubons?name=")) {
            return FakeResponse(200, body: "{\"success\":true,\"tankoubon_id\":\"TANK_NEW\"}")
        }
        if (method == "PUT" && path.startsWith("/api/tankoubons/TANK_1/metadata") && metadataPutFail) {
            return FakeResponse(500, body: "{\"code\":500,\"message\":\"metadata failure\"}")
        }
        if (method == "PUT" && path.startsWith("/api/tankoubons/TANK_1/favorite")) {
            return FakeResponse(200, body: "{\"success\":true}")
        }
        if (method == "PUT" && path.startsWith("/api/tankoubons/")) {
            synchronized(lock) {
                tankAddCallsValue += 1
            }
            return FakeResponse(200, body: "{\"success\":true}")
        }
        if (method == "DELETE" && path.startsWith("/api/tankoubons/")) {
            return FakeResponse(200, body: "{\"success\":true}")
        }
        if (method == "GET" && path.startsWith("/api/tankoubons")) {
            return FakeResponse(200,
                body: "{\"filtered\":1,\"result\":[{\"tankoubon_id\":\"TANK_1\",\"title\":\"测试合集\"," +
                    "\"children\":[\"ARC_D1\"],\"archive_count\":1,\"pagecount\":24,\"progress\":0}],\"total\":1}")
        }
        if (method == "GET" && path.startsWith("/api/archives/ARC_R1/metadata")) {
            let fav = if (synchronized(lock) {
                r1Favorite
            }) {
                "true"
            } else {
                "false"
            }
            return FakeResponse(200,
                body: "{\"arcid\":\"ARC_R1\",\"title\":\"reader\",\"pagecount\":25,\"isfavorite\":${fav}," +
                    "\"isnew\":false}")
        }
        if (method == "GET" && path.startsWith("/api/archives/ARC_M0/metadata")) {
            return FakeResponse(200,
                body: "{\"arcid\":\"ARC_M0\",\"title\":\"第1话 相遇\",\"pagecount\":24,\"isfavorite\":false," +
                    "\"isnew\":false,\"description\":\"成员简介\",\"tags\":[\"tag:member\"]}")
        }
        if (method == "GET" && path.startsWith("/api/archives/ARC_M0/files")) {
            return FakeResponse(200,
                body: "{\"pages\":[{\"id\":\"page_001.avif\",\"type\":\"image\",\"title\":\"第1页\"," +
                    "\"metadata\":{\"title\":\"成员页1\",\"description\":\"页面简介\",\"order_index\":1}}]}")
        }
        if (method == "PUT" && path.startsWith("/api/archives/ARC_M0/metadata")) {
            return okBody()
        }
        if (method == "GET" && path.startsWith("/api/archives/ARC402/metadata")) {
            return FakeResponse(200,
                body: "{\"arcid\":\"ARC402\",\"title\":\"原题402\",\"description\":\"原简介402\"," +
                    "\"isnew\":false,\"isfavorite\":false,\"tags\":[\"keep2\"],\"assets\":[]}")
        }
        if (method == "PUT" && path.startsWith("/api/archives/ARC402/metadata")) {
            return okBody()
        }
        if (method == "GET" && path.startsWith("/api/archives/ARC405/metadata")) {
            return FakeResponse(200,
                body: "{\"arcid\":\"ARC405\",\"title\":\"原题405\",\"description\":\"原简介405\"," +
                    "\"isnew\":true,\"isfavorite\":false,\"tags\":[\"oldtag\",\"keep\"]," +
                    "\"assets\":[{\"key\":\"cover\",\"value\":88},{\"key\":\"backdrop\",\"value\":0}]}")
        }
        if (method == "PUT" && path.startsWith("/api/archives/ARC405/metadata")) {
            return okBody()
        }
        if (method == "GET" && path.startsWith("/api/archives/") && path.endsWith("/download/parts")) {
            return FakeResponse(200, body: "{\"parts\":[]}")
        }
        if (method == "GET" && path.startsWith("/api/archives/") && path.contains("/download")) {
            return FakeResponse(200, body: "archive-bytes")
        }
        if ((method == "PUT" || method == "DELETE") && path.startsWith("/api/archives/") && path.endsWith("/favorite")) {
            synchronized(lock) {
                favoriteCallsValue += 1
                favoriteMethodValue = method
                if (path.contains("/ARC_R1/")) {
                    r1Favorite = (method == "PUT")
                }
            }
            return okBody()
        }
        if (method == "POST" && path == "/api/metadata_plugin") {
            return FakeResponse(200, body: "{\"job\":77}")
        }
        if (method == "POST" && path == "/api/assets/upload/init") {
            if (uploadInitMode == "conflict") {
                return FakeResponse(409, body: "{\"code\":409,\"message\":\"文件已存在\"}")
            }
            if (assetUploadSuccess) {
                synchronized(lock) {
                    uploadTaskPollsValue = 0
                }
                return FakeResponse(200,
                    body: "{\"code\":0,\"message\":\"\",\"data\":{\"taskId\":99}}")
            }
            // missing_task：空包络让客户端走“服务器未返回上传任务 ID”失败分支。
            return FakeResponse(200, body: "{}")
        }
        if (method == "PUT" && path.startsWith("/api/assets/upload/chunk")) {
            return okBody()
        }
        if (method == "GET" && path.startsWith("/api/assets/")) {
            return FakeResponse(404, body: "{\"code\":404,\"message\":\"asset not found\"}")
        }
        // 未知端点：空包络 200，避免误触发 401 全局登出。
        FakeResponse(200, body: "{}")
    }
}

private func selectedToken(model: AppModel): String {
    match (model.selectedProfile()) {
        case Some(p) => p.token
        case None => ""
    }
}

private func findSearchItemById(model: AppModel, id: String): ?SearchItem {
    for (it in model.items.value) {
        if (it.arcid == id || it.tankoubonId == id) {
            return Some(it)
        }
    }
    None<SearchItem>
}

private func rightClickTestId(app: AppHarness, testId: String): Unit {
    let node = app.harness.getByTestId(testId)
    let b = node.bounds
    app.harness.rightClickAt(b.x + b.w / 2.0, b.y + b.h / 2.0)
    app.settle()
}

private func clickMenuItem(app: AppHarness, label: String): Unit {
    app.harness.getByRoleAndLabel(SemanticsRole.MenuItem, label).click()
    app.settle()
}

private func enterText(app: AppHarness, testId: String, text: String): Unit {
    app.harness.getByTestId(testId).click()
    app.harness.run()
    app.harness.typeText(text)
    app.harness.run()
}

private func fillLogin(app: AppHarness, username: String, password: String): Unit {
    enterText(app, "login.username", username)
    enterText(app, "login.password", password)
}

// ---- 登录页 ----

@Test
func loginSuccessTransitionsToLibrary(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "login", serverUsername: "")
    try {
        app.settle()
        fillLogin(app, "alice", "secret")
        app.harness.getByTestId("login.submit").click()
        let ok = app.pumpUntil({=> pageEquals(app.model.page.value, Page.Library)})
        @Expect(ok, true)
        @Expect(app.model.isAdmin.value, true)
        @Expect(app.model.api.isSome(), true)
        @Expect(selectedToken(app.model), "tok-1")
        @Expect(app.model.loginError.value, "")
        @Expect(app.model.accountUserId.value, 7)
    } finally {
        app.close()
    }
}

@Test
func loginAvatarDebounceAndAccountIdentity(): Unit {
    let fake = UiFake()
    fake.loginAvatarAssetId = 555
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "login", serverUsername: "")
    try {
        app.settle()
        let clock = State<Int64>(1000)
        app.model.reader.clock = {=> clock.value}
        // 输入用户名 400ms 防抖后才请求免登录头像接口。
        enterText(app, "login.username", "alice")
        @Expect(app.model.loginAvatarName.value, "")
        clock.value = 1399
        app.model.pump()
        @Expect(fake.requestCount("GET", "/api/auth/avatar/alice"), 0)
        clock.value = 1400
        app.model.pump()
        let fetched = app.pumpUntil({=> app.model.loginAvatarName.value == "alice" &&
            fake.requestCount("GET", "/api/auth/avatar/alice") >= 1})
        @Expect(fetched, true)
        @Expect(app.harness.queryByTestId("login.avatar").isSome(), true)
        // 登录响应里的 avatarAssetId 写入账号资料，并预取头像资源与用户 ID。
        enterText(app, "login.password", "secret")
        app.harness.getByTestId("login.submit").click()
        let ok = app.pumpUntil({=> pageEquals(app.model.page.value, Page.Library) &&
            app.model.avatarAssetId.value == 555 && app.model.accountUserId.value == 7})
        @Expect(ok, true)
        @Expect(app.pumpUntil({=> fake.requestCount("GET", "/api/assets/555") >= 1}), true)
    } finally {
        app.close()
    }
}

@Test
func loginFailureShowsErrorAndStaysOnLogin(): Unit {
    let fake = UiFake()
    fake.loginMode = "invalid"
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "login", serverUsername: "")
    try {
        app.settle()
        fillLogin(app, "alice", "wrong")
        app.harness.getByTestId("login.submit").click()
        let failed = app.pumpUntil({
            => !app.model.loading.value && app.model.loginError.value.size > 0
        })
        @Expect(failed, true)
        @Expect(pageEquals(app.model.page.value, Page.Login), true)
        @Expect(app.model.api.isNone(), true)
        @Expect(selectedToken(app.model), "")
    } finally {
        app.close()
    }
}

@Test
func loginTotpBranchSwitchesForm(): Unit {
    let fake = UiFake()
    fake.loginMode = "totp"
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "login", serverUsername: "")
    try {
        app.settle()
        fillLogin(app, "alice", "secret")
        app.harness.getByTestId("login.submit").click()
        let challenged = app.pumpUntil({=> app.model.totpChallengeId.value == "ch-1"})
        @Expect(challenged, true)
        @Expect(app.harness.queryByTestId("login.username").isNone(), true)
        @Expect(app.harness.queryByTestId("login.password").isNone(), true)
        @Expect(app.harness.queryByTestId("login.totp").isSome(), true)
        enterText(app, "login.totp", "123456")
        app.harness.getByTestId("login.verify").click()
        let ok = app.pumpUntil({=> pageEquals(app.model.page.value, Page.Library)})
        @Expect(ok, true)
        @Expect(app.model.totpChallengeId.value, "")
        @Expect(app.model.api.isSome(), true)
        @Expect(selectedToken(app.model), "tok-totp")
    } finally {
        app.close()
    }
}

// ---- 书库 ----

@Test
func librarySearchInputUpdatesQuery(): Unit {
    let app = AppHarness.offline(fixture: "library")
    try {
        app.settle()
        let field = app.harness.getByTestId("library.search")
        field.click()
        app.harness.run()
        app.harness.typeText("test")
        app.harness.run()
        app.harness.pressKey(Key.Enter)
        app.harness.run()
        @Expect(app.model.searchText.value, "test")
        @Expect(app.model.query.filter, "test")
        @Expect(app.harness.getByTestId("library.search").value, "test")
    } finally {
        app.close()
    }
}

@Test
func libraryCardClickOpensDetail(): Unit {
    let app = AppHarness.offline(fixture: "library")
    try {
        app.settle()
        app.harness.getByTestId("library.card.ARC402").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Detail("ARC402")), true)
        // 页面交叉淡化在本帧提交后应退出过渡态，不再持续请求帧。
        @Expect(app.model.pageTransitionPending, false)
        let idle = app.step()
        @Expect(idle.continuousRequested, false)
    } finally {
        app.close()
    }
}

// ---- 详情页 ----

@Test
func detailFavoriteToggleUpdatesApiAndButton(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "detail", token: "tok-1")
    try {
        app.settle()
        let before = app.harness.getByTestId("detail.fav")
        @Expect(before.label, app.model.t("detail.unfavorite"))
        @Expect(before.isSelected, true)
        before.click()
        let ok = app.pumpUntil({
            => match (app.model.meta.value) {
                case Some(m) => !m.isfavorite && fake.metadataCalls() > 0
                case None => false
            }
        })
        @Expect(ok, true)
        @Expect(fake.favoriteCalls(), 1)
        @Expect(fake.favoriteMethod(), "DELETE")
        @Expect(fake.metadataCalls() >= 1, true)
        let after = app.harness.getByTestId("detail.fav")
        @Expect(after.label, app.model.t("detail.favorite"))
        @Expect(after.isSelected, false)
    } finally {
        app.close()
    }
}

@Test
func detailPagePreviewOpensReader(): Unit {
    let app = AppHarness.offline(fixture: "detail")
    try {
        app.settle()
        app.harness.getByTestId("page.thumb.ARC_D1.1").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Reader("ARC_D1", 1)), true)
    } finally {
        app.close()
    }
}

// ---- 阅读器 ----

@Test
func readerPageTurnViaButtonsAndKeys(): Unit {
    let app = AppHarness.offline(fixture: "reader")
    try {
        app.settle()
        // 点按翻页默认关闭：先经设置抽屉打开，再验证左右点击区与方向键。
        app.harness.getByTestId("reader.settings").click()
        app.settle()
        app.harness.getByTestId("reader.tapTurnPage").click()
        app.settle()
        @Expect(app.model.reader.tapTurnPage, true)
        app.harness.pressKey(Key.Escape)
        app.settle()
        @Expect(app.model.readerSettingsOpen.value, false)
        let before = app.model.reader.displayPage
        app.harness.getByTestId("reader.next").click()
        app.settle()
        @Expect(app.model.reader.displayPage > before, true)
        @Expect(app.model.readerIndex.value, app.model.reader.displayPage)
        app.harness.getByTestId("reader.prev").click()
        app.settle()
        @Expect(app.model.reader.displayPage, before)
        app.harness.pressKey(Key.Right)
        app.settle()
        @Expect(app.model.reader.displayPage > before, true)
        app.harness.pressKey(Key.Left)
        app.settle()
        @Expect(app.model.reader.displayPage, before)
    } finally {
        app.close()
    }
}

@Test
func readerSettingsDrawerOpenToggleSwitchClose(): Unit {
    let app = AppHarness.offline(fixture: "reader")
    try {
        app.settle()
        @Expect(app.harness.queryByTestId("reader.doublePage").isNone(), true)
        app.harness.getByTestId("reader.settings").click()
        app.settle()
        @Expect(app.model.readerSettingsOpen.value, true)
        let toggle = app.harness.getByTestId("reader.doublePage")
        @Expect(toggle.isChecked, false)
        toggle.click()
        app.settle()
        @Expect(app.model.reader.doublePage, true)
        @Expect(app.harness.getByTestId("reader.doublePage").isChecked, true)
        app.harness.pressKey(Key.Escape)
        app.settle()
        @Expect(app.model.readerSettingsOpen.value, false)
        @Expect(app.harness.queryByTestId("reader.doublePage").isNone(), true)
    } finally {
        app.close()
    }
}

@Test
func readerSidebarDrawerOpenClose(): Unit {
    let app = AppHarness.offline(fixture: "reader")
    try {
        app.settle()
        @Expect(app.model.readerSidebarOpen.value, false)
        app.harness.getByTestId("reader.pageNav").click()
        app.settle()
        @Expect(app.model.readerSidebarOpen.value, true)
        app.harness.pressKey(Key.Escape)
        app.settle()
        @Expect(app.model.readerSidebarOpen.value, false)
    } finally {
        app.close()
    }
}

// ---- 设置页 ----

@Test
func settingsThemeSegmentSwitch(): Unit {
    let app = AppHarness.offline(fixture: "settings")
    try {
        app.settle()
        app.harness.getByTestId("settings.nav.appearance").click()
        app.settle()
        let seg = app.harness.getByTestId("settings.theme")
        let b = seg.bounds
        app.harness.clickAt(b.x + b.w * 0.75, b.y + b.h / 2.0)
        app.step()
        // 设置页分段切换没有指针来源，涟漪待处理期间主题尚未提交且原点回落到窗口中心。
        @Expect(app.model.themeRipplePending, true)
        @Expect(app.model.themeRippleTarget, "light")
        @Expect(app.model.settings.theme, "dark")
        @Expect(app.model.themeRippleX < 0.0, true)
        @Expect(app.model.themeRippleY < 0.0, true)
        app.settle()
        @Expect(app.model.settings.theme, "light")
        @Expect(app.model.themeRipplePending, false)
        @Expect(app.model.themeRippleTarget.isEmpty(), true)
        @Expect(app.harness.getByTestId("settings.theme").value, "亮色")
        let idle = app.step()
        @Expect(idle.continuousRequested, false)
    } finally {
        app.close()
    }
}

@Test
func settingsCacheClearShowsToast(): Unit {
    let app = AppHarness.offline(fixture: "settings")
    try {
        app.settle()
        app.harness.getByTestId("settings.nav.cache").click()
        app.settle()
        @Expect(app.model.toaster.count(), 0)
        app.harness.getByTestId("settings.cache.clear").click()
        // Toast 存活期间 ToastLayer 会持续请求帧，不能用 settle()，用泵轮询到 toast 出现。
        let ok = app.pumpUntil({=> app.model.toaster.count() > 0})
        @Expect(ok, true)
        @Expect(app.model.toaster.count() > 0, true)
        // 动画时钟推进超过存活时间后 Toast 自动移除，并停止持续请求帧。
        app.harness.advance(5000)
        @Expect(app.model.toaster.count(), 0)
        let idle = app.step()
        @Expect(idle.continuousRequested, false)
    } finally {
        app.close()
    }
}

// ---- 高级筛选 ----

@Test
func advancedFilterDraftIsolation(): Unit {
    let app = AppHarness.offline(fixture: "library")
    try {
        app.settle()
        app.harness.getByTestId("library.filter").click()
        app.settle()
        @Expect(app.model.advancedFilterOpen.value, true)
        app.harness.getByTestId("filter.new-only").click()
        app.settle()
        @Expect(app.model.advancedNewOnly.value, true)
        @Expect(app.model.newOnly.value, false)
        app.harness.getByTestId("filter.cancel").click()
        app.settle()
        @Expect(app.model.advancedFilterOpen.value, false)
        @Expect(app.model.newOnly.value, false)
        app.harness.getByTestId("library.filter").click()
        app.settle()
        @Expect(app.harness.getByTestId("filter.new-only").isChecked, false)
        @Expect(app.model.advancedNewOnly.value, false)
    } finally {
        app.close()
    }
}

@Test
func advancedFilterApplyPersistsConditions(): Unit {
    let app = AppHarness.offline(fixture: "library")
    try {
        app.settle()
        app.harness.getByTestId("library.filter").click()
        app.settle()
        app.harness.getByTestId("filter.new-only").click()
        app.settle()
        app.harness.getByTestId("filter.apply").click()
        app.settle()
        @Expect(app.model.newOnly.value, true)
        @Expect(app.model.advancedFilterOpen.value, false)
        @Expect(app.harness.queryByTestId("filter.new-only").isNone(), true)
    } finally {
        app.close()
    }
}

// ---- 上传抽屉与标题栏 ----

@Test
func uploadDrawerOpensFromUserMenuAndEscCloses(): Unit {
    let app = AppHarness.offline(fixture: "library")
    try {
        app.model.settings.username = "demo_user"
        app.settle()
        app.harness.getByTestId("titlebar.userMenu").click()
        app.harness.run()
        @Expect(app.harness.queryByTestId("titlebar.userMenu.upload").isSome(), true)
        app.harness.getByTestId("titlebar.userMenu.upload").click()
        app.settle()
        @Expect(app.model.uploadDrawerOpen.value, true)
        @Expect(app.harness.queryByTestId("upload.tabs").isSome(), true)
        @Expect(app.harness.queryByTestId("upload.dropZone").isSome(), true)
        app.harness.pressKey(Key.Escape)
        app.settle()
        @Expect(app.model.uploadDrawerOpen.value, false)
        @Expect(app.harness.queryByTestId("upload.tabs").isNone(), true)
    } finally {
        app.close()
    }
}

@Test
func titlebarThemeToggleFlipsTheme(): Unit {
    let app = AppHarness.offline(fixture: "settings")
    try {
        app.settle()
        @Expect(app.model.settings.theme, "dark")
        app.harness.getByTestId("titlebar:theme").click()
        app.settle()
        @Expect(app.model.settings.theme, "light")
    } finally {
        app.close()
    }
}

@Test
func serverModalOpenCancel(): Unit {
    let app = AppHarness.offline(fixture: "loginEmpty")
    try {
        app.settle()
        @Expect(app.harness.queryByTestId("login.addServer.empty").isSome(), true)
        app.harness.getByTestId("login.addServer.empty").click()
        app.settle()
        @Expect(app.model.serverModalOpen.value, true)
        @Expect(app.harness.queryByTestId("server.url").isSome(), true)
        app.harness.getByTestId("server.cancel").click()
        app.settle()
        @Expect(app.model.serverModalOpen.value, false)
        @Expect(app.harness.queryByTestId("server.url").isNone(), true)
    } finally {
        app.close()
    }
}

// ---- 扩展交互场景：下拉/筛选/弹窗/抽屉/阅读器 ----

@Test
func settingsAppearanceReflectsTitlebarThemeToggle(): Unit {
    let app = AppHarness.offline(fixture: "settings")
    try {
        app.settle()
        app.harness.getByTestId("settings.nav.appearance").click()
        app.settle()
        @Expect(app.harness.getByTestId("settings.theme").value, "暗色")
        app.harness.getByTestId("titlebar:theme").click()
        app.settle()
        @Expect(app.model.settings.theme, "light")
        @Expect(app.harness.getByTestId("settings.theme").value, "亮色")
    } finally {
        app.close()
    }
}

@Test
func libraryNavFiltersAndSortDropdownInteract(): Unit {
    let app = AppHarness.offline(fixture: "library")
    try {
        app.settle()
        app.harness.getByTestId("library.nav.favorites").click()
        app.settle()
        @Expect(app.model.favOnly.value, true)
        @Expect(app.model.isBrowseMode(), false)

        app.harness.getByTestId("library.nav.unread").click()
        app.settle()
        @Expect(app.model.newOnly.value, true)
        @Expect(app.model.favOnly.value, false)

        app.harness.getByTestId("library.nav.all").click()
        app.settle()
        @Expect(app.model.newOnly.value, false)
        @Expect(app.model.isBrowseMode(), true)

        app.harness.getByTestId("library.sort").click()
        app.settle()
        @Expect(app.harness.getByTestId("library.sort").isExpanded, true)
        let lastReadLabel = app.model.t("library.sort.lastRead")
        app.harness.getByRoleAndLabel(SemanticsRole.MenuItem, lastReadLabel).click()
        app.settle()
        @Expect(app.model.sortIndex.value, 3)
        @Expect(app.harness.getByTestId("library.sort").isExpanded, false)
        @Expect(pageEquals(app.model.page.value, Page.Library), true)
    } finally {
        app.close()
    }
}

@Test
func libraryHomeViewModeSwitchesLandingFeed(): Unit {
    let fake = UiFake()
    fake.searchMode = "paged"
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "library", token: "tok-1")
    try {
        app.settle()
        @Expect(app.harness.queryByTestId("library.row.more.resume").isSome(), true)
        @Expect(app.model.homeViewMode.value, "category-rows")
        let searchesBefore = fake.requestCount("GET", "/api/search")
        app.harness.getByTestId("library.viewMode").click()
        app.settle()
        app.harness.getByRoleAndLabel(SemanticsRole.MenuItem, "列表").click()
        let feedLoaded = app.pumpUntil({
            => app.model.homeViewMode.value == "list" && !app.model.loading.value &&
                fake.requestCount("GET", "/api/search") > searchesBefore && app.model.items.value.size == 1
        })
        @Expect(feedLoaded, true)
        @Expect(app.model.settings.homeViewMode, "list")
        @Expect(app.harness.queryByTestId("library.alt.select.ARC_P1").isSome(), true)
        @Expect(app.harness.queryByTestId("library.row.more.resume").isNone(), true)
        let feedPath = fake.lastPath("GET", "/api/search")
        @Expect(feedPath.contains("page=1"), true)
        @Expect(feedPath.contains("pageSize=40"), true)
        @Expect(feedPath.contains("groupby_tanks=true"), true)
        // 结果流内切换布局复用已加载首屏，不重复请求。
        app.harness.getByTestId("library.viewMode").click()
        app.settle()
        app.harness.getByRoleAndLabel(SemanticsRole.MenuItem, "推文").click()
        app.settle()
        @Expect(app.model.homeViewMode.value, "tweet")
        @Expect(fake.requestCount("GET", "/api/search"), searchesBefore + 1)
        @Expect(app.harness.queryByTestId("library.alt.select.ARC_P1").isSome(), true)
        // 结果流内修改排序触发重查并带 sortby。
        app.harness.getByTestId("library.sort").click()
        app.settle()
        app.harness.getByRoleAndLabel(SemanticsRole.MenuItem, app.model.t("library.sort.lastRead")).click()
        let sorted = app.pumpUntil({
            => fake.requestCount("GET", "/api/search") >= searchesBefore + 2 && !app.model.loading.value &&
                app.model.sortIndex.value == 3
        })
        @Expect(sorted, true)
        @Expect(fake.lastPath("GET", "/api/search").contains("sortby=lastread"), true)
        // 刷新走当前结果页重查，而不是重载分类行。
        let beforeRefresh = fake.requestCount("GET", "/api/search")
        app.harness.getByTestId("library.refresh").click()
        @Expect(app.pumpUntil({
            => fake.requestCount("GET", "/api/search") > beforeRefresh && !app.model.loading.value
        }), true)
        // 切回分类行：恢复浏览横排行。弹窗贴近顶栏时上方选项可能被裁进内部滚动区，
        // 用键盘上移到首项并确认（同时覆盖 Dropdown 键盘路径）。
        app.harness.getByTestId("library.viewMode").click()
        app.settle()
        @Expect(app.harness.getByTestId("library.viewMode").isExpanded, true)
        app.harness.pressKey(Key.Up)
        app.harness.run()
        app.harness.pressKey(Key.Up)
        app.harness.run()
        app.harness.pressKey(Key.Up)
        app.harness.run()
        app.harness.pressKey(Key.Enter)
        app.harness.run()
        app.settle()
        @Expect(app.model.homeViewMode.value, "category-rows")
        @Expect(app.harness.queryByTestId("library.row.more.resume").isSome(), true)
        @Expect(app.harness.queryByTestId("library.alt.select.ARC_P1").isNone(), true)
    } finally {
        app.close()
    }
}

@Test
func advancedFilterApplyAndResetRestoreDefaults(): Unit {
    let app = AppHarness.offline(fixture: "library")
    try {
        app.settle()
        app.harness.getByTestId("library.filter").click()
        app.settle()
        app.harness.getByTestId("filter.untagged-only").click()
        app.settle()
        app.harness.getByTestId("filter.favorite-only").click()
        app.settle()
        app.harness.getByTestId("filter.group-tanks").click()
        app.settle()
        @Expect(app.model.advancedUntaggedOnly.value, true)
        @Expect(app.model.advancedFavOnly.value, true)
        @Expect(app.model.advancedTankGroupIndex.value, 1)

        app.harness.getByTestId("filter.sort").click()
        app.settle()
        let pagesLabel = app.model.t("library.sort.pages")
        app.harness.getByRoleAndLabel(SemanticsRole.MenuItem, pagesLabel).click()
        app.settle()
        @Expect(app.model.advancedSortIndex.value, 4)
        clickSegment(app, "filter.order", 0, 2)
        @Expect(app.model.advancedOrderIndex.value, 0)

        app.harness.getByTestId("filter.apply").click()
        app.settle()
        @Expect(app.model.advancedFilterOpen.value, false)
        @Expect(app.model.untaggedOnly.value, true)
        @Expect(app.model.favOnly.value, true)
        @Expect(app.model.tankGroupIndex.value, 1)
        @Expect(app.model.sortIndex.value, 4)
        @Expect(app.model.orderIndex.value, 0)

        app.harness.getByTestId("library.filter").click()
        app.settle()
        @Expect(app.harness.getByTestId("filter.untagged-only").isChecked, true)
        @Expect(app.harness.getByTestId("filter.favorite-only").isChecked, true)
        app.harness.getByTestId("filter.reset").click()
        app.settle()
        @Expect(app.model.advancedFilterOpen.value, false)
        @Expect(app.model.favOnly.value, false)
        @Expect(app.model.newOnly.value, false)
        @Expect(app.model.untaggedOnly.value, false)
        @Expect(app.model.tankGroupIndex.value, 0)
        @Expect(app.model.sortIndex.value, 1)
        @Expect(app.model.orderIndex.value, 1)
        @Expect(app.model.isBrowseMode(), true)
    } finally {
        app.close()
    }
}

@Test
func serverModalRejectsEmptyAddressThenAddsServer(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "login")
    try {
        app.settle()
        let before = app.model.settings.servers.size
        let url = match (app.server) {
            case Some(s) => s.url("")
            case None => ""
        }
        app.harness.getByTestId("login.addServer").click()
        app.settle()
        @Expect(app.model.serverModalOpen.value, true)
        app.harness.getByTestId("server.save").click()
        app.settle()
        @Expect(app.model.testConnResult.value.size > 0, true)
        @Expect(app.model.serverModalOpen.value, true)
        @Expect(app.model.settings.servers.size, before)

        enterText(app, "server.name", "Fake Two")
        enterText(app, "server.url", url)
        app.harness.getByTestId("server.test").click()
        let tested = app.pumpUntil({=> app.model.testConnResult.value == "ok"})
        @Expect(tested, true)

        app.harness.getByTestId("server.save").click()
        let saved = app.pumpUntil({
            => app.model.settings.servers.size == before + 1 && !app.model.serverModalOpen.value
        })
        @Expect(saved, true)
        let pid = app.model.selectedServerId.value
        var addedName = ""
        var addedUrl = ""
        match (app.model.settings.profileById(pid)) {
            case Some(p) =>
                addedName = p.name
                addedUrl = p.baseUrl
            case None => ()
        }
        @Expect(addedName, "Fake Two")
        @Expect(addedUrl, url)
        let probed = app.pumpUntil({=> app.model.probeState(pid).value == "online"})
        @Expect(probed, true)
    } finally {
        app.close()
    }
}

@Test
func uploadDrawerDownloadTabValidatesAndQueuesTasks(): Unit {
    let app = AppHarness.offline(fixture: "library")
    try {
        app.model.settings.username = "demo_user"
        app.settle()
        app.harness.getByTestId("titlebar.userMenu").click()
        app.harness.run()
        app.harness.getByTestId("titlebar.userMenu.upload").click()
        app.settle()
        let tabs = app.harness.getByTestId("upload.tabs")
        let b = tabs.bounds
        app.harness.clickAt(b.x + b.w * 0.75, b.y + b.h / 2.0)
        app.settle()
        @Expect(app.model.uploadTabIndex.value, 1)
        @Expect(app.harness.queryByTestId("upload.addDownloads").isSome(), true)

        let urls = app.harness.getByKey("download:urls")
        urls.click()
        app.harness.run()
        app.harness.typeText("not-a-url")
        app.harness.run()
        @Expect(app.model.downloadUrlsText.value, "not-a-url")
        app.harness.getByTestId("upload.addDownloads").click()
        let warned = app.pumpUntil({=> app.model.toaster.count() > 0})
        @Expect(warned, true)
        @Expect(app.model.downloadTasks.value.size, 0)
        @Expect(app.model.downloadUrlsText.value, "not-a-url")

        app.model.downloadUrlsText.value = "http://example.com/a.zip\nhttp://example.com/b.zip"
        app.harness.run()
        app.harness.getByTestId("upload.addDownloads").click()
        let queued = app.pumpUntil({=> app.model.downloadTasks.value.size == 2})
        @Expect(queued, true)
        var queuedCount = 0
        for (t in app.model.downloadTasks.value) {
            if (t.status == "queued") {
                queuedCount += 1
            }
        }
        @Expect(queuedCount, 2)
        @Expect(app.model.downloadUrlsText.value, "")
    } finally {
        app.close()
    }
}

@Test
func uploadDrawerCategoryDropdownSupportsKeyboard(): Unit {
    let app = AppHarness.offline(fixture: "library")
    try {
        app.model.settings.username = "demo_user"
        app.settle()
        app.harness.getByTestId("titlebar.userMenu").click()
        app.harness.run()
        app.harness.getByTestId("titlebar.userMenu.upload").click()
        app.settle()
        @Expect(app.model.uploadCategoryIndex.value, 0)
        app.harness.getByTestId("upload.category").click()
        app.settle()
        @Expect(app.harness.getByTestId("upload.category").isExpanded, true)
        app.harness.pressKey(Key.Down)
        app.harness.run()
        app.harness.pressKey(Key.Enter)
        app.harness.run()
        @Expect(app.model.uploadCategoryIndex.value, 1)
        @Expect(app.harness.getByTestId("upload.category").isExpanded, false)
    } finally {
        app.close()
    }
}

@Test
func settingsLanguageDropdownSwitchesLocale(): Unit {
    let app = AppHarness.offline(fixture: "settings", language: "en")
    try {
        app.settle()
        app.harness.getByTestId("settings.nav.language").click()
        app.settle()
        app.harness.getByTestId("settings.language").click()
        app.settle()
        let chineseLabel = app.model.t("language.chinese")
        app.harness.getByRoleAndLabel(SemanticsRole.MenuItem, chineseLabel).click()
        let switched = app.pumpUntil({=> app.model.settings.languagePreference == "zh"})
        @Expect(switched, true)
        @Expect(app.model.language.value, "zh")
    } finally {
        app.close()
    }
}

@Test
func settingsLogoutConfirmModalNavigatesToLogin(): Unit {
    let app = AppHarness.offline(fixture: "settings")
    try {
        app.settle()
        app.harness.getByTestId("overview.logout").click()
        app.settle()
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isSome(), true)
        app.harness.getByRoleAndLabel(SemanticsRole.Button, "退出登录").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Login), true)
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isNone(), true)
    } finally {
        app.close()
    }
}

@Test
func readerModeCyclesAndAutoHideChromeRespondsToActivity(): Unit {
    let app = AppHarness.offline(fixture: "reader")
    try {
        app.settle()
        app.harness.getByTestId("reader.mode").click()
        app.settle()
        @Expect(app.model.reader.mode.toSettingString(), "single-rtl")
        @Expect(app.harness.getByTestId("reader.mode").value, app.model.t("reader.modeRtl"))

        app.harness.getByTestId("reader.settings").click()
        app.settle()
        app.harness.getByTestId("reader.autoHide").click()
        app.settle()
        @Expect(app.model.reader.autoHide, true)
        app.harness.pressKey(Key.Escape)
        app.settle()
        @Expect(app.model.readerSettingsOpen.value, false)

        app.harness.getByTestId("reader.toggleChrome").click()
        app.settle()
        @Expect(app.model.reader.chromeVisible, false)
        @Expect(app.harness.queryByTestId("reader.settings").isNone(), true)

        let center = app.harness.getByTestId("reader.toggleChrome")
        let b = center.bounds
        app.harness.hoverAt(b.x + b.w / 2.0, b.y + b.h / 2.0)
        app.settle()
        @Expect(app.model.reader.chromeVisible, true)
        @Expect(app.harness.queryByTestId("reader.settings").isSome(), true)
    } finally {
        app.close()
    }
}

@Test
func readerSidebarTabsAndPageNavigation(): Unit {
    let app = AppHarness.offline(fixture: "reader")
    try {
        app.settle()
        app.harness.getByTestId("reader.pageNav").click()
        app.settle()
        @Expect(app.model.readerSidebarOpen.value, true)
        @Expect(app.harness.queryByTestId("reader.sidebar.tab.1").isSome(), true)
        app.harness.getByTestId("reader.sidebar.tab.1").click()
        app.settle()
        @Expect(app.harness.queryByTestId("reader.page.0").isSome(), true)
        app.harness.getByTestId("reader.page.0").click()
        app.settle()
        @Expect(app.model.reader.displayPage, 1)
        @Expect(app.model.readerSidebarOpen.value, false)
    } finally {
        app.close()
    }
}

// ---- 扩展用户路径覆盖：书架/登录/详情/合集/书库/设置/阅读器/标题栏/上传 ----

@Test
func shelfTabsQuickFiltersAndSearch(): Unit {
    let app = AppHarness.offline(fixture: "shelf")
    try {
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Shelf), true)
        @Expect(app.harness.queryByTestId("library.card.ARC700").isSome(), true)
        app.harness.getByRoleAndLabel(SemanticsRole.Button, app.model.t("shelf.collectionsOnly")).click()
        app.settle()
        @Expect(app.model.shelfFilter.value, 2)
        @Expect(app.harness.queryByTestId("library.tank.TANK_S3").isSome(), true)
        @Expect(app.harness.queryByTestId("library.card.ARC700").isNone(), true)
        app.harness.getByRoleAndLabel(SemanticsRole.Button, app.model.t("shelf.collectionsOnly")).click()
        app.settle()
        @Expect(app.model.shelfFilter.value, 0)
        @Expect(app.harness.queryByTestId("library.card.ARC700").isSome(), true)
        app.harness.getByRoleAndLabel(SemanticsRole.Button, app.model.t("shelf.unfinished")).click()
        app.settle()
        @Expect(app.model.shelfFilter.value, 1)
        @Expect(app.harness.queryByTestId("library.card.ARC704").isSome(), true)
        @Expect(app.harness.queryByTestId("library.card.ARC702").isNone(), true)
        app.harness.getByRoleAndLabel(SemanticsRole.Button, app.model.t("shelf.unfinished")).click()
        app.settle()
        let search = app.harness.getByTestId("library.search")
        search.click()
        app.harness.run()
        app.harness.typeText("700")
        app.harness.run()
        app.settle()
        @Expect(app.model.shelfSearchText.value, "700")
        @Expect(app.harness.queryByTestId("library.card.ARC700").isSome(), true)
        @Expect(app.harness.queryByTestId("library.card.ARC701").isNone(), true)
    } finally {
        app.close()
    }
}

@Test
func shelfHistoryResumeAndBackNavigation(): Unit {
    let app = AppHarness.offline(fixture: "shelf")
    try {
        app.settle()
        app.harness.getByRoleAndLabel(SemanticsRole.Button, app.model.t("shelf.history")).click()
        app.settle()
        @Expect(app.model.shelfTab.value, 1)
        @Expect(app.harness.queryByTestId("library.card.ARC800").isSome(), true)
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.Button, app.model.t("shelf.continue")).isSome(), true)
        app.harness.getByRoleAndLabel(SemanticsRole.Button, app.model.t("shelf.continue")).click()
        app.settle()
        let arcid = match (app.model.page.value) {
            case Page.Reader(id, _) => id
            case _ => ""
        }
        @Expect(arcid, "ARC800")
        app.harness.getByTestId("reader.back").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Detail("ARC800")), true)
        app.harness.getByTestId("titlebar.back").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Shelf), true)
    } finally {
        app.close()
    }
}

@Test
func loginTotpFailureBackAndRecoverySubmission(): Unit {
    let fake = UiFake()
    fake.loginMode = "totp"
    fake.totpMode = "invalid"
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "login", serverUsername: "")
    try {
        app.settle()
        fillLogin(app, "alice", "secret")
        app.harness.getByTestId("login.submit").click()
        let challenged = app.pumpUntil({=> app.model.totpChallengeId.value == "ch-1"})
        @Expect(challenged, true)
        enterText(app, "login.totp", "000000")
        app.harness.getByTestId("login.verify").click()
        let failed = app.pumpUntil({=> !app.model.loading.value && app.model.loginError.value.size > 0})
        @Expect(failed, true)
        @Expect(pageEquals(app.model.page.value, Page.Login), true)
        @Expect(app.model.api.isNone(), true)
        app.harness.getByTestId("login.backPassword").click()
        app.settle()
        @Expect(app.model.totpChallengeId.value, "")
        @Expect(app.harness.queryByTestId("login.username").isSome(), true)
        app.harness.getByTestId("login.submit").click()
        let again = app.pumpUntil({=> app.model.totpChallengeId.value == "ch-1"})
        @Expect(again, true)
        enterText(app, "login.recovery", "REC-777")
        fake.totpMode = "success"
        app.harness.getByTestId("login.verify").click()
        let ok = app.pumpUntil({=> pageEquals(app.model.page.value, Page.Library)})
        @Expect(ok, true)
        @Expect(fake.lastTotpBody().contains("REC-777"), true)
        @Expect(selectedToken(app.model), "tok-totp")
    } finally {
        app.close()
    }
}

@Test
func loginServerEditCancelAndDeleteConfirmation(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "login", serverUsername: "")
    try {
        app.settle()
        let pid = app.model.selectedServerId.value
        @Expect(pid.size > 0, true)
        app.harness.getByTestId("login.server.edit.${pid}").click()
        app.settle()
        @Expect(app.model.serverModalOpen.value, true)
        @Expect(app.harness.getByTestId("server.name").value, "Fake Server")
        app.harness.getByTestId("server.cancel").click()
        app.settle()
        @Expect(app.model.serverModalOpen.value, false)
        app.harness.getByTestId("login.server.delete.${pid}").click()
        app.settle()
        @Expect(app.model.deleteConfirmId.value, pid)
        @Expect(app.harness.queryByTestId("login.server.confirmDelete.${pid}").isSome(), true)
        app.harness.getByTestId("login.server.confirmDelete.${pid}").click()
        app.settle()
        @Expect(app.model.settings.servers.size, 0)
        @Expect(app.harness.queryByTestId("login.addServer.empty").isSome(), true)
        @Expect(app.harness.queryByTestId("login.username").isNone(), true)
    } finally {
        app.close()
    }
}

@Test
func detailReadStatusEditDeleteAndAddToTank(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "detail", token: "tok-1", width: 1600)
    try {
        app.model.isAdmin.value = true
        app.settle()
        app.harness.getByTestId("detail.readStatus").click()
        let marked = app.pumpUntil({
            => fake.isNewCalls() > 0 && match (app.model.meta.value) {
                case Some(m) => m.isnew
                case None => false
            }
        })
        @Expect(marked, true)
        @Expect(app.harness.getByTestId("detail.readStatus").label, "标为已读")
        app.harness.getByTestId("detail.edit").click()
        app.settle()
        @Expect(app.model.metadataEditorOpen.value, true)
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isSome(), true)
        app.harness.pressKey(Key.Escape)
        app.settle()
        @Expect(app.model.metadataEditorOpen.value, false)
        app.harness.getByTestId("detail.addtank").click()
        app.settle()
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isSome(), true)
        let listed = app.pumpUntil({=> app.harness.queryByTestId("dlg.addtank.row:TANK_1").isSome()})
        @Expect(listed, true)
        let row = app.harness.getByTestId("dlg.addtank.row:TANK_1")
        @Expect(row.label, "测试合集")
        let rb = row.bounds
        app.harness.clickAt(rb.x + rb.w / 2.0, rb.y + rb.h / 2.0)
        let added = app.pumpUntil({=> fake.tankAddCalls() > 0})
        @Expect(added, true)
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isNone(), true)
        app.harness.getByTestId("detail.delete").click()
        app.settle()
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isSome(), true)
        app.harness.getByRoleAndLabel(SemanticsRole.Button, "取消").click()
        app.settle()
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isNone(), true)
        @Expect(pageEquals(app.model.page.value, Page.Detail("ARC_D1")), true)
        app.harness.getByTestId("detail.delete").click()
        app.settle()
        var confirmed = false
        for (b in app.harness.getAllByRoleAndLabel(SemanticsRole.Button, app.model.t("detail.delete"))) {
            if (b.isInModal) {
                b.click()
                confirmed = true
            }
        }
        @Expect(confirmed, true)
        let deleted = app.pumpUntil({
            => fake.deleteCalls() > 0 && pageEquals(app.model.page.value, Page.Library)
        })
        @Expect(deleted, true)
    } finally {
        app.close()
    }
}

@Test
func detailParentCollectionAndRelatedCardsNavigate(): Unit {
    let app = AppHarness.offline(fixture: "detail")
    try {
        app.settle()
        // 所属合集卡片位于详情主列下方，先滚动进视口再点击。
        app.harness.scrollBy(0.0, -480.0, x: 420.0, y: 500.0)
        app.settle()
        app.harness.getByTestId("library.tank.TANK_P1").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Tank("TANK_P1")), true)
    } finally {
        app.close()
    }
}

@Test
func tankDetailFavoriteEditDeleteFilterAndMemberOpen(): Unit {
    let opts = FixtureOptions()
    opts.tankMemberViewIndex = 1
    let app = AppHarness.offline(fixture: "tank", fixtureOptions: opts)
    try {
        app.model.isAdmin.value = true
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Tank("TANK_1")), true)
        @Expect(app.harness.queryByTestId("tank.fav").isSome(), true)
        @Expect(app.harness.queryByTestId("tank.edit").isSome(), true)
        @Expect(app.harness.queryByTestId("tank.delete").isSome(), true)
        app.harness.getByTestId("tank.fav").click()
        app.settle()
        match (app.model.tank.value) {
            case Some(t) => @Expect(t.isfavorite, true)
            case None => @Expect(false, true)
        }
        @Expect(app.harness.getByTestId("tank.fav").label, app.model.t("detail.unfavorite"))
        app.harness.getByTestId("tank.edit").click()
        app.settle()
        @Expect(app.model.metadataEditorOpen.value, true)
        app.harness.pressKey(Key.Escape)
        app.settle()
        @Expect(app.model.metadataEditorOpen.value, false)
        app.harness.getByTestId("tank.delete").click()
        app.settle()
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isSome(), true)
        app.harness.getByRoleAndLabel(SemanticsRole.Button, "取消").click()
        app.settle()
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isNone(), true)
        @Expect(pageEquals(app.model.page.value, Page.Tank("TANK_1")), true)
        enterText(app, "tank.filter", "第3话")
        app.settle()
        @Expect(app.model.tankFilter.value, "第3话")
        @Expect(app.harness.queryByTestId("member.row.ARC_M2").isSome(), true)
        @Expect(app.harness.queryByTestId("member.row.ARC_M0").isNone(), true)
        app.harness.getByTestId("member.row.ARC_M2").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Detail("ARC_M2")), true)
    } finally {
        app.close()
    }
}

@Test
func tankBatchSelectionToolbarAndDialogs(): Unit {
    let opts = FixtureOptions()
    opts.tankMemberViewIndex = 1
    let app = AppHarness.offline(fixture: "tank", fixtureOptions: opts)
    try {
        app.model.isAdmin.value = true
        app.settle()
        // 真实入口：列表行首勾选圆圈（左内边距 8 + 圈半径 9）。
        let row0 = app.harness.getByTestId("member.row.ARC_M0")
        let b0 = row0.bounds
        app.harness.clickAt(b0.x + 17.0, b0.y + b0.h / 2.0)
        app.settle()
        @Expect(app.model.selectionMode.value, true)
        @Expect(app.model.selectedCount(), 1)
        app.harness.getByTestId("member.row.ARC_M1").click()
        app.settle()
        @Expect(app.model.selectedCount(), 2)
        // 批量操作栏位于成员列表下方，先滚动进视口再操作。
        app.harness.scrollBy(0.0, -700.0, x: 420.0, y: 500.0)
        app.settle()
        app.harness.getByRoleAndLabel(SemanticsRole.Button, "批量编辑").click()
        app.settle()
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isSome(), true)
        app.harness.getByTestId("batchEdit.cancel").click()
        app.settle()
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isNone(), true)
        app.harness.getByRoleAndLabel(SemanticsRole.Button, "批量编辑").click()
        app.settle()
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isSome(), true)
        app.harness.pressKey(Key.Escape)
        app.settle()
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isNone(), true)
        app.harness.getByRoleAndLabel(SemanticsRole.Button, app.model.t("detail.removeFromCollection")).click()
        app.settle()
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isSome(), true)
        app.harness.getByRoleAndLabel(SemanticsRole.Button, "取消").click()
        app.settle()
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isNone(), true)
        app.harness.getByRoleAndLabel(SemanticsRole.Button, app.model.t("detail.exit")).click()
        app.settle()
        @Expect(app.model.selectionMode.value, false)
    } finally {
        app.close()
    }
}

@Test
func librarySidebarCategoryOrderAndGroupDropdowns(): Unit {
    let app = AppHarness.offline(fixture: "library")
    try {
        app.settle()
        app.harness.getByTestId("library.nav.untagged").click()
        app.settle()
        @Expect(app.model.untaggedOnly.value, true)
        app.harness.getByTestId("library.nav.category.0").click()
        app.settle()
        @Expect(app.model.categoryIndex.value, 1)
        app.harness.getByTestId("library.nav.all").click()
        app.settle()
        @Expect(app.model.untaggedOnly.value, false)
        @Expect(app.model.categoryIndex.value, 0)
        app.harness.getByTestId("library.order").click()
        app.settle()
        @Expect(app.harness.getByTestId("library.order").isExpanded, true)
        app.harness.getByRoleAndLabel(SemanticsRole.MenuItem, app.model.t("library.order.asc")).click()
        app.settle()
        @Expect(app.model.orderIndex.value, 0)
        @Expect(app.harness.getByTestId("library.order").isExpanded, false)
        app.harness.getByTestId("library.tankGroup").click()
        app.settle()
        app.harness.getByRoleAndLabel(SemanticsRole.MenuItem, app.model.t("library.group.off")).click()
        app.settle()
        @Expect(app.model.tankGroupIndex.value, 1)
        @Expect(pageEquals(app.model.page.value, Page.Library), true)
    } finally {
        app.close()
    }
}

@Test
func settingsAdminSectionsNavigateAndAboutActions(): Unit {
    let app = AppHarness.offline(fixture: "settings")
    try {
        app.settle()
        let sections = [
            ("settings.nav.security", "账户安全"),
            ("settings.nav.diagnostics", app.model.t("settings.diagnostics")),
            ("settings.nav.categories", "分类管理"),
            ("settings.nav.tags", "标签管理"),
            ("settings.nav.smartFilters", "智能分类"),
            ("settings.nav.users", "用户管理"),
            ("settings.nav.system", "系统设置"),
            ("settings.nav.tasks", "任务记录"),
            ("settings.nav.cron", "定时任务管理"),
            ("settings.nav.plugins", "插件管理"),
            ("settings.nav.stats", "统计信息")
        ]
        for ((nav, header) in sections) {
            app.harness.getByTestId(nav).click()
            app.settle()
            @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.Label, header).isSome(), true)
        }
        app.harness.getByTestId("settings.nav.about").click()
        app.settle()
        let aboutHeader = app.model.t("settings.about")
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.Label, aboutHeader).isSome(), true)
        @Expect(app.harness.queryByTestId("settings.about.project").isSome(), true)
        @Expect(app.harness.queryByTestId("settings.about.licenses").isSome(), true)
        @Expect(app.harness.queryByTestId("settings.about.checkUpdates").isSome(), true)
        app.harness.getByTestId("settings.about.project").click()
        let toasted = app.pumpUntil({=> app.model.toaster.count() > 0})
        @Expect(toasted, true)
    } finally {
        app.close()
    }
}

@Test
func settingsNonAdminHidesServerSectionsAndSwitchServerNavigates(): Unit {
    let app = AppHarness.offline(fixture: "settings")
    try {
        app.model.isAdmin.value = false
        app.settle()
        @Expect(app.harness.queryByTestId("settings.nav.categories").isNone(), true)
        @Expect(app.harness.queryByTestId("settings.nav.users").isNone(), true)
        @Expect(app.harness.queryByTestId("settings.nav.about").isSome(), true)
        @Expect(app.harness.queryByTestId("overview.switchServer").isSome(), true)
        app.harness.getByTestId("overview.switchServer").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Login), true)
    } finally {
        app.close()
    }
}

@Test
func readerSettingsAllOptionsAndSidebarTabsBack(): Unit {
    let app = AppHarness.offline(fixture: "reader")
    try {
        app.settle()
        app.harness.getByTestId("reader.settings").click()
        app.settle()
        let ids = [
            "reader.splitCover",
            "reader.longPage",
            "reader.doubleTapZoom",
            "reader.autoPlay",
            "reader.seamlessNext",
            "reader.showInfo"
        ]
        for (id in ids) {
            app.harness.getByTestId(id).click()
            app.settle()
        }
        @Expect(app.model.reader.splitCover, true)
        // longPage 默认开启，单次点击后应为关闭态。
        @Expect(app.model.reader.longPage, false)
        @Expect(app.harness.getByTestId("reader.longPage").isChecked, false)
        @Expect(app.model.reader.doubleTapZoom, true)
        @Expect(app.model.reader.autoPlay, true)
        @Expect(app.model.reader.seamlessNext, true)
        @Expect(app.model.readerShowInfo.value, true)
        @Expect(app.harness.getByTestId("reader.autoPlay").isChecked, true)
        app.harness.pressKey(Key.Escape)
        app.settle()
        @Expect(app.model.readerSettingsOpen.value, false)
        app.harness.getByTestId("reader.pageNav").click()
        app.settle()
        @Expect(app.harness.queryByTestId("reader.page.0").isSome(), true)
        app.harness.getByTestId("reader.page.1").click()
        app.settle()
        @Expect(app.model.reader.displayPage, 2)
        @Expect(app.model.readerSidebarOpen.value, false)
        app.harness.getByTestId("reader.pageNav").click()
        app.settle()
        app.harness.getByTestId("reader.sidebar.tab.2").click()
        app.settle()
        @Expect(app.harness.queryByTestId("reader.page.4").isSome(), true)
        app.harness.getByTestId("reader.page.4").click()
        app.settle()
        @Expect(app.model.reader.displayPage, 5)
        app.harness.getByTestId("reader.back").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Detail("ARC_R1")), true)
    } finally {
        app.close()
    }
}

@Test
func titlebarNavBackAndUserMenuLogout(): Unit {
    let app = AppHarness.offline(fixture: "library")
    try {
        app.settle()
        app.harness.getByTestId("nav.shelf").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Shelf), true)
        app.harness.getByTestId("nav.home").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Library), true)
        app.harness.getByTestId("library.card.ARC402").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Detail("ARC402")), true)
        app.harness.getByTestId("titlebar.back").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Library), true)
        app.open(Page.Settings)
        app.settle()
        @Expect(app.harness.queryByTestId("titlebar.back").isSome(), true)
        app.harness.getByTestId("titlebar.back").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Library), true)
    } finally {
        app.close()
    }
}

@Test
func titlebarUserMenuSettingsCancelAndConfirmLogout(): Unit {
    let app = AppHarness.offline(fixture: "settings")
    try {
        app.settle()
        app.harness.getByTestId("titlebar.userMenu").click()
        app.harness.run()
        @Expect(app.harness.queryByTestId("titlebar.userMenu.settings").isSome(), true)
        app.harness.getByTestId("titlebar.userMenu.settings").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Settings), true)
        app.harness.getByTestId("titlebar.userMenu").click()
        app.harness.run()
        app.harness.getByTestId("titlebar.userMenu.logout").click()
        app.settle()
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isSome(), true)
        app.harness.getByTestId("titlebar.logout.cancel").click()
        app.settle()
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isNone(), true)
        @Expect(pageEquals(app.model.page.value, Page.Settings), true)
        app.harness.getByTestId("titlebar.userMenu").click()
        app.harness.run()
        app.harness.getByTestId("titlebar.userMenu.logout").click()
        app.settle()
        app.harness.getByTestId("titlebar.logout.confirm").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Login), true)
    } finally {
        app.close()
    }
}

@Test
func uploadDrawerTabsToggleAndCloseButton(): Unit {
    let app = AppHarness.offline(fixture: "library")
    try {
        app.model.settings.username = "demo_user"
        app.settle()
        app.harness.getByTestId("titlebar.userMenu").click()
        app.harness.run()
        app.harness.getByTestId("titlebar.userMenu.upload").click()
        app.settle()
        let tabs = app.harness.getByTestId("upload.tabs")
        let b = tabs.bounds
        app.harness.clickAt(b.x + b.w * 0.75, b.y + b.h / 2.0)
        app.settle()
        @Expect(app.model.uploadTabIndex.value, 1)
        let tabs2 = app.harness.getByTestId("upload.tabs")
        let b2 = tabs2.bounds
        app.harness.clickAt(b2.x + b2.w * 0.25, b2.y + b2.h / 2.0)
        app.settle()
        @Expect(app.model.uploadTabIndex.value, 0)
        @Expect(app.harness.queryByTestId("upload.dropZone").isSome(), true)
        app.harness.getByTestId("upload.close").click()
        app.settle()
        @Expect(app.model.uploadDrawerOpen.value, false)
        @Expect(app.harness.queryByTestId("upload.tabs").isNone(), true)
    } finally {
        app.close()
    }
}

// ---- 语义快照与可访问名校验 ----

@Test
func semanticsSnapshotLoginEmpty(): Unit {
    let app = AppHarness.offline(fixture: "loginEmpty")
    try {
        app.settle()
        app.checkAccessibleNames()
        let _ = app.snapshotSemantics("login_empty")
    } finally {
        app.close()
    }
}

@Test
func semanticsSnapshotLibraryBrowse(): Unit {
    let app = AppHarness.offline(fixture: "library")
    try {
        app.settle()
        app.checkAccessibleNames()
        let _ = app.snapshotSemantics("library_browse")
    } finally {
        app.close()
    }
}

@Test
func semanticsSnapshotDetail(): Unit {
    let app = AppHarness.offline(fixture: "detail")
    try {
        app.settle()
        app.checkAccessibleNames()
        let _ = app.snapshotSemantics("detail")
    } finally {
        app.close()
    }
}

@Test
func semanticsSnapshotSettingsOverview(): Unit {
    let app = AppHarness.offline(fixture: "settings")
    try {
        app.settle()
        app.checkAccessibleNames()
        let _ = app.snapshotSemantics("settings_overview")
    } finally {
        app.close()
    }
}

// ---- 扩展覆盖：登录/全局失效/书库/搜索/筛选/自动补全/主题 ----

private func clickModalButton(app: AppHarness, label: String): Bool {
    for (b in app.harness.getAllByRoleAndLabel(SemanticsRole.Button, label)) {
        if (b.isInModal) {
            b.click()
            return true
        }
    }
    false
}

private func enterLabeledField(app: AppHarness, label: String, text: String): Unit {
    let field = app.harness.getByRoleAndLabel(SemanticsRole.TextField, label)
    field.click()
    app.harness.run()
    app.harness.typeText(text)
    app.harness.run()
}

// 断言请求日志里存在同时包含全部片段的方法+路径（并发行任务会让 lastPath 落到别的请求上）。
private func hasRequestPath(fake: UiFake, method: String, parts: Array<String>): Bool {
    for (p in fake.pathUris()) {
        if (!p.startsWith(method + " ")) {
            continue
        }
        var matched = true
        for (part in parts) {
            if (!p.contains(part)) {
                matched = false
            }
        }
        if (matched) {
            return true
        }
    }
    false
}

// 滚动主内容区，直到指定 testId 的节点落在可视窗口内（虚拟化列表只物化视口附近行，
// 语义节点存在但坐标在窗口外时点击无效，必须先滚动）。
private func scrollTestIdIntoView(app: AppHarness, testId: String, maxSteps!: Int64 = 240): Unit {
    // 浏览内容区从工具条下沿开始：用工具条里的稳定节点推算可视上边界，
    // 避免把被裁剪到工具条上方的行头误判为可见。其他页面（设置/详情滚动区）以顶栏下沿为准。
    let viewTop: Float32 = match (app.harness.queryByTestId("library.sort")) {
        case Some(t) => t.bounds.y + t.bounds.h + 36.0
        case None => 64.0
    }
    // 安全可视带：上下各留余量，避免节点中心恰好压在裁剪边界/工具条下沿导致点击丢失。
    let safeTop = viewTop + 24.0
    let safeBottom: Float32 = 860.0
    // 书库页主内容区在 x=700 命中 LazyColumn；详情/合集/设置页改在右侧空白列滚动，
    // 避免滚轮先被内容里嵌套的成员 LazyList/LazyColumn 吞掉导致外层页面不动。
    let scrollX: Float32 = if (app.harness.queryByTestId("library.sort").isSome()) {
        700.0
    } else {
        1340.0
    }
    var stuck = 0
    for (_ in 0..maxSteps) {
        match (app.harness.queryByTestId(testId)) {
            case Some(node) =>
                let b = node.bounds
                let cy = b.y + b.h / 2.0
                if (cy >= safeTop && cy <= safeBottom) {
                    return
                }
                let yBefore = b.y
                let dy: Float32 = if (cy > safeBottom) {
                    -1.0
                } else {
                    1.0
                }
                app.harness.scrollBy(0.0, dy, x: scrollX, y: 500.0)
                // 滚动可能带缓动：等到多帧后再量坐标，避免用中间帧位置点击。
                for (_ in 0..16) {
                    app.step()
                }
                // 到达滚动边界后继续滚不会改变位置：连续无位移即返回，避免空转整个步数。
                match (app.harness.queryByTestId(testId)) {
                    case Some(after) =>
                        let moved = after.bounds.y - yBefore
                        if (moved < 0.01 && moved > -0.01) {
                            stuck += 1
                            if (stuck >= 2) {
                                return
                            }
                        } else {
                            stuck = 0
                        }
                    case None => ()
                }
            case None =>
                app.harness.scrollBy(0.0, -1.0, x: scrollX, y: 500.0)
                for (_ in 0..16) {
                    app.step()
                }
        }
    }
}

// 元数据编辑弹窗的左侧表单是内部 ScrollView：先把目标控件滚进弹窗可视区再点击，
// 否则坐标会落在裁剪区/遮罩上导致事件丢失。
private func scrollMetadataFieldIntoView(app: AppHarness, testId: String, maxSteps!: Int64 = 80): Unit {
    for (_ in 0..maxSteps) {
        match (app.harness.queryByTestId(testId)) {
            case Some(node) =>
                let cy = node.bounds.y + node.bounds.h / 2.0
                if (cy >= 210.0 && cy <= 680.0) {
                    return
                }
                let dy: Float32 = if (cy > 680.0) {
                    -20.0
                } else {
                    20.0
                }
                app.harness.scrollBy(0.0, dy, x: 600.0, y: 450.0)
                for (_ in 0..10) {
                    app.step()
                }
            case None =>
                app.harness.scrollBy(0.0, -20.0, x: 600.0, y: 450.0)
                for (_ in 0..10) {
                    app.step()
                }
        }
    }
}

private func stepN(app: AppHarness, n: Int64): Unit {
    for (_ in 0..n) {
        app.step()
    }
}

private func typeIntoTestId(app: AppHarness, testId: String, text: String, replace!: Bool = false): Unit {
    app.harness.getByTestId(testId).click()
    stepN(app, 2)
    if (replace) {
        app.harness.pressKey(Key.Letter(65), ctrl: true)
        stepN(app, 2)
        app.harness.pressKey(Key.Backspace)
        stepN(app, 2)
    }
    app.harness.typeText(text)
    stepN(app, 2)
}

private func typeIntoLabel(app: AppHarness, label: String, text: String, replace!: Bool = false): Unit {
    app.harness.getByRoleAndLabel(SemanticsRole.TextField, label).click()
    stepN(app, 2)
    if (replace) {
        app.harness.pressKey(Key.Letter(65), ctrl: true)
        stepN(app, 2)
        app.harness.pressKey(Key.Backspace)
        stepN(app, 2)
    }
    app.harness.typeText(text)
    stepN(app, 2)
}

private func clickConfirmModal(app: AppHarness, label: String): Bool {
    stepN(app, 6)
    if (clickModalButton(app, label)) {
        stepN(app, 2)
        return true
    }
    false
}

// 完成一次 step-up 二次认证弹窗（默认密码方式）：等待弹窗就绪，填当前密码并确认。
private func completeStepUp(app: AppHarness, password!: String = "demo-pass"): Bool {
    let opened = app.pumpUntil({
        => app.model.stepUpOpen.value && app.harness.queryByTestId("stepup.confirm").isSome()
    })
    if (!opened) {
        return false
    }
    // 弹窗进场动画（180ms）期间坐标可能仍在位移，先推进到动画结束再输入。
    stepN(app, 20)
    typeIntoLabel(app, "当前密码", password)
    app.harness.getByTestId("stepup.confirm").click()
    app.pumpUntil({=> !app.model.stepUpOpen.value})
}

private func totpEnabledFlag(app: AppHarness): Bool {
    match (app.model.totpStatus.value) {
        case Some(tp) => tp.enabled
        case None => false
    }
}

private func clickSegment(app: AppHarness, testId: String, index: Int64, count: Int64): Unit {
    scrollTestIdIntoView(app, testId)
    let b = app.harness.getByTestId(testId).bounds
    app.harness.clickAt(b.x + b.w * (Float32(index) + 0.5) / Float32(count), b.y + b.h / 2.0)
    stepN(app, 3)
}

@Test
func loginTotpKeyboardEnterSubmits(): Unit {
    let fake = UiFake()
    fake.loginMode = "totp"
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "login", serverUsername: "")
    try {
        app.settle()
        fillLogin(app, "alice", "secret")
        app.harness.getByTestId("login.submit").click()
        let challenged = app.pumpUntil({=> app.model.totpChallengeId.value == "ch-1"})
        @Expect(challenged, true)
        enterText(app, "login.totp", "654321")
        app.harness.pressKey(Key.Enter)
        let ok = app.pumpUntil({=> pageEquals(app.model.page.value, Page.Library)})
        @Expect(ok, true)
        @Expect(fake.lastTotpBody().contains("654321"), true)
        @Expect(selectedToken(app.model), "tok-totp")
    } finally {
        app.close()
    }
}

@Test
func global401LogsOutToLogin(): Unit {
    let fake = UiFake()
    fake.searchMode = "unauthorized"
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "search", token: "tok-1")
    try {
        app.settle()
        @Expect(app.model.api.isSome(), true)
        app.harness.getByTestId("library.refresh").click()
        let ok = app.pumpUntil({=> pageEquals(app.model.page.value, Page.Login)})
        @Expect(ok, true)
        @Expect(fake.requestCount("GET", "/api/search") >= 1, true)
        @Expect(selectedToken(app.model), "")
        @Expect(app.model.api.isNone(), true)
        @Expect(app.harness.queryByTestId("login.submit").isSome(), true)
    } finally {
        app.close()
    }
}

@Test
func shelfRefreshSortAndFailureRetry(): Unit {
    let fake = UiFake()
    fake.shelfFailRemaining = 1
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "shelf", token: "tok-1")
    try {
        app.settle()
        app.model.shelfFavorites.value = SearchItemView.empty(queryKey: "empty", language: "en")
        app.harness.getByTestId("shelf.refresh").click()
        let failed = app.pumpUntil({=> app.model.shelfFavoritesFailed.value && !app.model.shelfFavoritesLoading.value})
        @Expect(failed, true)
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.Button, app.model.t("shelf.retry")).isSome(), true)
        let failedPath = fake.lastPath("GET", "pageSize=1000")
        @Expect(failedPath.contains("favoriteonly=1"), true)
        @Expect(failedPath.contains("sortby=created_at"), true)
        app.harness.getByRoleAndLabel(SemanticsRole.Button, app.model.t("shelf.retry")).click()
        let recovered = app.pumpUntil({
            => !app.model.shelfFavoritesFailed.value && app.model.shelfFavorites.value.size == 1 &&
                !app.model.shelfFavoritesLoading.value
        })
        @Expect(recovered, true)
        @Expect(fake.requestCount("GET", "pageSize=1000") >= 2, true)
        app.harness.getByTestId("shelf.sort").click()
        let expanded = app.pumpUntil({
            => match (app.harness.queryByTestId("shelf.sort")) {
                case Some(s) => s.isExpanded
                case None => false
            }
        })
        @Expect(expanded, true)
        app.harness.getByRoleAndLabel(SemanticsRole.MenuItem, app.model.t("library.sort.title")).click()
        let sorted = app.pumpUntil({
            => app.model.shelfFavoriteSortIndex.value == 1 && !app.model.shelfFavoritesLoading.value
        })
        @Expect(sorted, true)
        let sortedPath = fake.lastPath("GET", "pageSize=1000")
        @Expect(sortedPath.contains("sortby=title"), true)
        @Expect(sortedPath.contains("order=asc"), true)
    } finally {
        app.close()
    }
}

@Test
func libraryCardContextMenuActions(): Unit {
    let fake = UiFake()
    fake.searchMode = "paged"
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "search", token: "tok-1")
    try {
        app.model.isAdmin.value = true
        app.settle()
        @Expect(app.model.items.value.size, 18)
        // 档案卡右键菜单：多选/开始阅读/下载/标为未读/收藏/编辑/删除（管理员）。
        rightClickTestId(app, "library.card.ARC300")
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.MenuItem, app.model.t("source.select")).isSome(), true)
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.MenuItem, app.model.t("detail.startReading")).isSome(), true)
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.MenuItem, app.model.t("detail.download")).isSome(), true)
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.MenuItem, "标为未读").isSome(), true)
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.MenuItem, app.model.t("detail.favorite")).isSome(), true)
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.MenuItem, "编辑").isSome(), true)
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.MenuItem, app.model.t("detail.delete")).isSome(), true)
        // 多选菜单项进入选择模式并选中当前卡；选择模式下右键不再弹菜单。
        clickMenuItem(app, app.model.t("source.select"))
        @Expect(app.model.selectionMode.value, true)
        @Expect(app.model.isSelected("ARC300"), true)
        let selectedNode = app.harness.getByTestId("library.card.ARC300")
        let sb = selectedNode.bounds
        app.harness.rightClickAt(sb.x + sb.w / 2.0, sb.y + sb.h / 2.0)
        app.settle()
        @Expect(app.harness.queryByRole(SemanticsRole.MenuItem).isNone(), true)
        app.model.exitSelection()
        app.settle()
        // 收藏切换走右键菜单并乐观更新卡片状态。
        rightClickTestId(app, "library.card.ARC300")
        clickMenuItem(app, app.model.t("detail.favorite"))
        let favDone = app.pumpUntil(
            {=> fake.requestCount("PUT", "/api/archives/ARC300/favorite") >= 1})
        @Expect(favDone, true)
        match (findSearchItemById(app.model, "ARC300")) {
            case Some(it) => @Expect(it.isfavorite, true)
            case None => @Expect(false, true)
        }
        rightClickTestId(app, "library.card.ARC300")
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.MenuItem, app.model.t("detail.unfavorite")).isSome(), true)
        app.harness.pressKey(Key.Escape)
        app.settle()
        // 已读/未读切换：乐观更新标签并调用 PUT/DELETE /isnew。
        rightClickTestId(app, "library.card.ARC300")
        clickMenuItem(app, "标为未读")
        let readDone = app.pumpUntil(
            {=> fake.requestCount("PUT", "/api/archives/ARC300/isnew") >= 1})
        @Expect(readDone, true)
        match (findSearchItemById(app.model, "ARC300")) {
            case Some(it) => @Expect(it.isnew, true)
            case None => @Expect(false, true)
        }
        rightClickTestId(app, "library.card.ARC300")
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.MenuItem, "标为已读").isSome(), true)
        clickMenuItem(app, "标为已读")
        let unreadDone = app.pumpUntil(
            {=> fake.requestCount("DELETE", "/api/archives/ARC300/isnew") >= 1})
        @Expect(unreadDone, true)
        match (findSearchItemById(app.model, "ARC300")) {
            case Some(it) => @Expect(it.isnew, false)
            case None => @Expect(false, true)
        }
        // 编辑：从卡片直接打开元数据编辑器，先拉取元数据/页表再填充草稿。
        rightClickTestId(app, "library.card.ARC300")
        clickMenuItem(app, "编辑")
        let editOpened = app.pumpUntil({
            => app.model.metadataEditorOpen.value &&
                fake.requestCount("GET", "/api/archives/ARC300/metadata") >= 1 &&
                fake.requestCount("GET", "/api/archives/ARC300/files") >= 1 && app.model.metadataTitle.value == "卡片档案300"
        })
        @Expect(editOpened, true)
        @Expect(app.model.metadataEditorArchiveId, "ARC300")
        @Expect(app.model.metadataEditorLevel.value, 1)
        @Expect(app.model.metadataTitle.value, "卡片档案300")
        app.harness.getByTestId("metadata.cancel").click()
        let editClosed = app.pumpUntil({=> !app.model.metadataEditorOpen.value})
        @Expect(editClosed, true)
        // 删除：先弹确认框，确认后 DELETE 并刷新列表/提示。
        rightClickTestId(app, "library.card.ARC300")
        clickMenuItem(app, app.model.t("detail.delete"))
        @Expect(app.model.cardDeleteOpen.value, true)
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isSome(), true)
        let deletesBefore = fake.deleteCalls()
        @Expect(clickModalButton(app, app.model.t("detail.delete")), true)
        let deleted = app.pumpUntil({
            => fake.requestCount("DELETE", "/api/archives/ARC300") >= 1 &&
                fake.deleteCalls() > deletesBefore && !app.model.cardDeleteOpen.value
        })
        @Expect(deleted, true)
        @Expect(app.model.toaster.count() > 0, true)
        expireToasts(app)
    } finally {
        app.close()
    }
}

@Test
func libraryMediaViewsContextMenuAndStartReading(): Unit {
    let fake = UiFake()
    fake.searchMode = "empty"
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "search", token: "tok-1")
    try {
        app.model.isAdmin.value = true
        app.settle()
        // 列表/推文/频道视图行均挂同一右键菜单，且菜单动作生效。
        for (mode in ["list", "tweet", "channel"]) {
            app.model.setHomeViewMode(mode)
            app.settle()
            rightClickTestId(app, "library.card.ARC300")
            @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.MenuItem, app.model.t("detail.startReading")).isSome(),
                true)
            @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.MenuItem, app.model.t("detail.favorite")).isSome(),
                true)
            app.harness.pressKey(Key.Escape)
            app.settle()
        }
        // 菜单「开始阅读」进入阅读器，起始页按已读进度续读（ARC300 无进度 -> 第 1 页）。
        app.model.setHomeViewMode("list")
        app.settle()
        rightClickTestId(app, "library.card.ARC300")
        clickMenuItem(app, app.model.t("detail.startReading"))
        let reading = app.pumpUntil({
            => pageEquals(app.model.page.value, Page.Reader("ARC300", 1)) && app.model.readerArcid == "ARC300"
        })
        @Expect(reading, true)
    } finally {
        app.close()
    }
}

@Test
func libraryTankCardContextMenuEditAndOpen(): Unit {
    let fake = UiFake()
    fake.searchMode = "empty"
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "search", token: "tok-1")
    try {
        app.model.isAdmin.value = true
        app.settle()
        // 将首条改造成合集聚合卡片，验证合集专用菜单（无下载、可从首档案开始阅读/编辑）。
        match (findSearchItemById(app.model, "ARC300")) {
            case Some(it) =>
                it.itemType = "tankoubon"
                it.tankoubonId = "TANK_CTX"
                it.firstArchiveId = "ARC300"
                it.arcid = ""
                it.title = "菜单合集"
                it.isfavorite = false
                it.isnew = false
            case None => @Expect(false, true)
        }
        app.model.items.value = app.model.items.value
        app.settle()
        rightClickTestId(app, "library.tank.TANK_CTX")
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.MenuItem, app.model.t("detail.startReading")).isSome(), true)
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.MenuItem, app.model.t("detail.download")).isNone(), true)
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.MenuItem, app.model.t("detail.favorite")).isSome(), true)
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.MenuItem, "编辑").isSome(), true)
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.MenuItem, app.model.t("detail.delete")).isSome(), true)
        clickMenuItem(app, "编辑")
        let editOpened = app.pumpUntil({
            => app.model.metadataEditorOpen.value && app.model.metadataEditorLevel.value == 0 &&
                fake.requestCount("GET", "/api/tankoubons/TANK_CTX/metadata") >= 1 &&
                app.model.metadataDescription.value == "合集菜单简介"
        })
        @Expect(editOpened, true)
        @Expect(app.model.metadataEditorTankId, "TANK_CTX")
        @Expect(app.model.metadataTitle.value, "菜单合集")
        @Expect(app.model.metadataDescription.value, "合集菜单简介")
        app.harness.getByTestId("metadata.cancel").click()
        let editClosed = app.pumpUntil({=> !app.model.metadataEditorOpen.value})
        @Expect(editClosed, true)
        // 合集「开始阅读」打开首个成员档案。
        rightClickTestId(app, "library.tank.TANK_CTX")
        clickMenuItem(app, app.model.t("detail.startReading"))
        let reading = app.pumpUntil({
            => pageEquals(app.model.page.value, Page.Reader("ARC300", 1)) && app.model.readerArcid == "ARC300"
        })
        @Expect(reading, true)
    } finally {
        app.close()
    }
}

@Test
func libraryBrowseRowActions(): Unit {
    let fake = UiFake()
    fake.searchMode = "paged"
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "library", token: "tok-1")
    try {
        app.settle()
        app.harness.getByTestId("library.row.reshuffle.random").click()
        let reshuffled = app.pumpUntil({=> fake.pathCount("sortby=RANDOM") >= 1})
        @Expect(reshuffled, true)
        @Expect(fake.lastPath("GET", "sortby=RANDOM").contains("pageSize=12"), true)
        scrollTestIdIntoView(app, "library.row.retry.CAT_4")
        app.harness.getByTestId("library.row.retry.CAT_4").click()
        let retried = app.pumpUntil({
            => fake.pathCount("category_id=CAT_4") >= 1 && !app.model.browseRows.value[4].failed
        })
        @Expect(retried, true)
        scrollTestIdIntoView(app, "library.row.more.CAT_1")
        app.harness.getByTestId("library.row.more.CAT_1").click()
        let category = app.pumpUntil({=> app.model.categoryIndex.value == 1 && !app.model.loading.value})
        @Expect(category, true)
        @Expect(app.model.isBrowseMode(), false)
        @Expect(hasRequestPath(fake, "GET", ["/api/search", "category_id=CAT_1", "pageSize=40"]), true)
        app.harness.getByTestId("library.nav.all").click()
        let allMode = app.pumpUntil({=> app.model.isBrowseMode()})
        @Expect(allMode, true)
        scrollTestIdIntoView(app, "library.row.more.resume")
        app.harness.getByTestId("library.row.more.resume").click()
        let resume = app.pumpUntil({=> app.model.sortIndex.value == 3 && !app.model.loading.value})
        @Expect(resume, true)
        @Expect(hasRequestPath(fake, "GET", ["/api/search", "sortby=lastread", "order=desc", "pageSize=40"]), true)
    } finally {
        app.close()
    }
}

@Test
func librarySearchPaging(): Unit {
    let fake = UiFake()
    fake.searchMode = "paged"
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "search", token: "tok-1")
    try {
        app.settle()
        @Expect(app.model.currentPage.value, 1)
        @Expect(app.model.maxPage(), 2)
        @Expect(app.harness.getByTestId("library.next").isEnabled, true)
        @Expect(app.harness.getByTestId("library.prev").isEnabled, false)
        app.harness.getByTestId("library.next").click()
        let second = app.pumpUntil({=> app.model.currentPage.value == 2 && !app.model.loading.value})
        @Expect(second, true)
        let secondPath = fake.lastPath("GET", "/api/search")
        @Expect(secondPath.contains("page=2"), true)
        @Expect(secondPath.contains("pageSize=40"), true)
        @Expect(app.harness.getByTestId("library.next").isEnabled, false)
        @Expect(app.harness.getByTestId("library.prev").isEnabled, true)
        let beforeRefresh = fake.requestCount("GET", "/api/search")
        app.harness.getByTestId("library.refresh").click()
        let refreshed = app.pumpUntil(
            {=> fake.requestCount("GET", "/api/search") > beforeRefresh && !app.model.loading.value})
        @Expect(refreshed, true)
        @Expect(fake.lastPath("GET", "/api/search").contains("page=2"), true)
        app.harness.getByTestId("library.prev").click()
        let first = app.pumpUntil({=> app.model.currentPage.value == 1 && !app.model.loading.value})
        @Expect(first, true)
        @Expect(fake.lastPath("GET", "/api/search").contains("page=1"), true)
        @Expect(app.harness.getByTestId("library.prev").isEnabled, false)
    } finally {
        app.close()
    }
}

@Test
func libraryImageFailureRetryRequestsAsset(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "library", token: "tok-1")
    try {
        app.settle()
        @Expect(app.model.imageState("asset:1404").value, "error")
        app.harness.getByTestId("image.retry.asset:1404").click()
        let requested = app.pumpUntil({=> fake.requestCount("GET", "/api/assets/1404") >= 1})
        @Expect(requested, true)
        let failedAgain = app.pumpUntil({=> app.model.imageState("asset:1404").value == "error"})
        @Expect(failedAgain, true)
    } finally {
        app.close()
    }
}

@Test
func advancedFilterDateRangeApplyReset(): Unit {
    let app = AppHarness.offline(fixture: "library")
    try {
        app.settle()
        app.harness.getByTestId("library.filter").click()
        app.settle()
        enterText(app, "filter.date-from", "2026-01-01")
        enterText(app, "filter.date-to", "2026-03-31")
        app.harness.getByTestId("filter.apply").click()
        app.settle()
        @Expect(app.model.dateFrom.value, "2026-01-01")
        @Expect(app.model.dateTo.value, "2026-03-31")
        @Expect(app.model.query.dateFrom, "2026-01-01")
        @Expect(app.model.query.dateTo, "2026-03-31")
        @Expect(app.model.advancedFilterOpen.value, false)
        @Expect(app.model.isBrowseMode(), false)
        app.harness.getByTestId("library.filter").click()
        app.settle()
        @Expect(app.harness.getByTestId("filter.date-from").value, "2026-01-01")
        @Expect(app.harness.getByTestId("filter.date-to").value, "2026-03-31")
        app.harness.getByTestId("filter.reset").click()
        app.settle()
        @Expect(app.model.dateFrom.value, "")
        @Expect(app.model.dateTo.value, "")
        @Expect(app.model.query.dateFrom, "")
        @Expect(app.model.advancedFilterOpen.value, false)
        @Expect(app.model.isBrowseMode(), true)
        app.harness.getByTestId("library.filter").click()
        app.settle()
        @Expect(app.harness.getByTestId("filter.date-from").value, "")
    } finally {
        app.close()
    }
}

@Test
func searchAutocompleteDebounceAndKeyboardChoose(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "library", token: "tok-1")
    try {
        app.settle()
        app.harness.getByTestId("library.search").click()
        app.harness.run()
        app.harness.typeText("art")
        app.step()
        @Expect(fake.pathCount("/api/tags/autocomplete"), 0)
        @Expect(app.model.autocompleteVisible.value, false)
        app.harness.advance(250)
        let loaded = app.pumpUntil({
            => app.model.autocompleteSuggestions.value.size == 2 && !app.model.autocompleteLoading.value
        })
        @Expect(loaded, true)
        let reqPath = fake.lastPath("GET", "/api/tags/autocomplete")
        @Expect(reqPath.contains("q=art"), true)
        @Expect(reqPath.contains("require_bound=1"), true)
        @Expect(app.harness.getByTestId("autocomplete.item.0").label, "alpha")
        @Expect(app.harness.getByTestId("autocomplete.item.1").label, "beta")
        app.harness.pressKey(Key.Down)
        app.harness.pressKey(Key.Enter)
        app.harness.run()
        @Expect(app.model.searchText.value, "artist:alpha")
        @Expect(app.model.autocompleteVisible.value, false)
        @Expect(app.harness.queryByTestId("autocomplete.item.0").isNone(), true)
    } finally {
        app.close()
    }
}

@Test
func searchAutocompleteClickAndEscapeDismiss(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "library", token: "tok-1")
    try {
        app.settle()
        app.harness.getByTestId("library.search").click()
        app.harness.run()
        app.harness.typeText("be")
        app.step()
        app.harness.advance(250)
        let loaded = app.pumpUntil({
            => app.model.autocompleteSuggestions.value.size == 2 && !app.model.autocompleteLoading.value
        })
        @Expect(loaded, true)
        app.harness.getByTestId("autocomplete.item.1").click()
        app.harness.run()
        @Expect(app.model.searchText.value, "tag:beta")
        @Expect(app.model.autocompleteVisible.value, false)
        app.harness.typeText(" x")
        app.step()
        app.harness.advance(250)
        let again = app.pumpUntil({
            => app.model.autocompleteSuggestions.value.size == 2 && !app.model.autocompleteLoading.value && app
                .model
                .autocompleteVisible
                .value
        })
        @Expect(again, true)
        @Expect(app.harness.queryByTestId("autocomplete.item.0").isSome(), true)
        app.harness.pressKey(Key.Escape)
        app.harness.run()
        @Expect(app.model.autocompleteVisible.value, false)
        @Expect(app.harness.queryByTestId("autocomplete.item.0").isNone(), true)
        @Expect(app.model.searchText.value, "tag:beta x")
    } finally {
        app.close()
    }
}

@Test
func themeRippleDefersApplyAndRejectsOverlappingSwitch(): Unit {
    let app = AppHarness.offline(fixture: "settings")
    try {
        app.settle()
        let b = app.harness.getByTestId("titlebar:theme").bounds
        let cx = b.x + b.w / 2.0
        let cy = b.y + b.h / 2.0
        app.harness.clickAt(cx, cy)
        app.step()
        @Expect(app.model.themeRipplePending, true)
        @Expect(app.model.themeRippleTarget, "light")
        @Expect(app.model.settings.theme, "dark")
        // 涟漪圆心取实际点击点，图标形变中心取按钮中心（供 GPU 快照动画阶段使用）。
        @Expect(app.model.themeRippleX >= b.x && app.model.themeRippleX <= b.x + b.w, true)
        @Expect(app.model.themeRippleY >= b.y && app.model.themeRippleY <= b.y + b.h, true)
        @Expect(app.model.themeToggleX >= b.x && app.model.themeToggleX <= b.x + b.w, true)
        @Expect(app.model.themeToggleY >= b.y && app.model.themeToggleY <= b.y + b.h, true)
        // 涟漪待处理期间再次请求另一目标应被忽略。
        app.model.setTheme("dark")
        @Expect(app.model.themeRippleTarget, "light")
        app.harness.clickAt(cx, cy)
        app.step()
        @Expect(app.model.settings.theme, "light")
        @Expect(app.model.themeRipplePending, false)
        @Expect(app.model.themeRippleTarget, "")
        app.harness.clickAt(cx, cy)
        app.step()
        @Expect(app.model.themeRipplePending, true)
        @Expect(app.model.themeRippleTarget, "dark")
        app.step()
        @Expect(app.model.settings.theme, "dark")
        @Expect(app.model.themeRipplePending, false)
        @Expect(app.model.themeRippleTarget.isEmpty(), true)
        @Expect(app.model.themeRippleX < 0.0, true)
        app.settle()
        let idle = app.step()
        @Expect(idle.continuousRequested, false)
    } finally {
        app.close()
    }
}

@Test
func settingsAuthSecurityActions(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "settings", token: "tok-1")
    try {
        app.settle()
        app.harness.getByTestId("settings.nav.security").click()
        let loaded = app.pumpUntil({
            => app.model.sessions.value.size == 2 && app.model.apiTokens.value.size == 1 &&
                app.model.passkeys.value.size == 1 && app.model.sessions.value[0].id == 11 && totpEnabledFlag(app)
        })
        @Expect(loaded, true)
        @Expect(app.model.settings.username, "demo_user")
        // 修改凭据：改名 + 改密 → 先完成 step-up 二次认证 → 服务端撤销会话 → 客户端登出。
        typeIntoLabel(app, "用户名", "demo_renamed", replace: true)
        typeIntoLabel(app, "新密码", "NewPass#2026")
        app.harness.getByTestId("settings.auth.saveCred").click()
        @Expect(completeStepUp(app), true)
        let saved = app.pumpUntil({
            => app.model.settings.username == "demo_renamed" && fake.requestCount("POST", "/api/auth/username") >= 1 &&
                fake.requestCount("POST", "/api/auth/password") >= 1 && pageEquals(app.model.page.value, Page.Login)
        })
        @Expect(saved, true)
        @Expect(fake.lastBody("POST", "/api/auth/username").contains("\"newUsername\":\"demo_renamed\""), true)
        @Expect(fake.lastBody("POST", "/api/auth/password").contains("\"newPassword\":\"NewPass#2026\""), true)
        @Expect(app.pumpUntil({=> fake.requestCount("POST", "/api/auth/logout") >= 1}), true)
        // 重新登录后回到设置 → 账户安全继续验证其余操作。
        typeIntoTestId(app, "login.username", "demo_renamed", replace: true)
        typeIntoTestId(app, "login.password", "NewPass#2026", replace: true)
        app.harness.getByTestId("login.submit").click()
        @Expect(app.pumpUntil({=> pageEquals(app.model.page.value, Page.Library)}), true)
        app.open(Page.Settings)
        app.settle()
        app.harness.getByTestId("settings.nav.security").click()
        let reloaded = app.pumpUntil({
            => app.model.sessions.value.size == 2 && app.model.apiTokens.value.size == 1 &&
                app.model.passkeys.value.size == 1 && app.model.sessions.value[0].id == 11 && totpEnabledFlag(app)
        })
        @Expect(reloaded, true)
        // TOTP 恢复码重新生成（先输入当前验证码 → step-up）+ 刷新状态。
        scrollTestIdIntoView(app, "settings.auth.totp.regen")
        typeIntoLabel(app, "TOTP 验证码", "123456")
        app.harness.getByTestId("settings.auth.totp.regen").click()
        @Expect(completeStepUp(app), true)
        let regen = app.pumpUntil({
            => fake.requestCount("POST", "/api/auth/totp/recovery-codes/regenerate") >= 1 &&
                fake.requestCount("GET", "/api/auth/totp/status") >= 2 &&
                app.model.totpRecoveryCodes.value.size == 2
        })
        @Expect(regen, true)
        @Expect(fake.lastBody("POST", "/api/auth/totp/recovery-codes/regenerate").contains("123456"), true)
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.Label, "RECOVERY-AAAA").isSome(), true)
        let beforeRefresh = fake.requestCount("GET", "/api/auth/totp/status")
        app.harness.getByTestId("settings.auth.totp.refresh").click()
        let refreshed = app.pumpUntil({=> fake.requestCount("GET", "/api/auth/totp/status") > beforeRefresh})
        @Expect(refreshed, true)
        // 关闭双重验证（二次确认 → step-up）后状态转为未启用。
        scrollTestIdIntoView(app, "settings.auth.totp.disable")
        app.harness.getByTestId("settings.auth.totp.disable").click()
        @Expect(clickConfirmModal(app, "关闭"), true)
        @Expect(completeStepUp(app), true)
        let disabled = app.pumpUntil({
            => fake.requestCount("DELETE", "/api/auth/totp") >= 1 && !totpEnabledFlag(app) &&
                app.harness.queryByRoleAndLabel(SemanticsRole.Label, "双重验证未启用").isSome()
        })
        @Expect(disabled, true)
        // 未启用状态：开始绑定（step-up）→ 展示手动密钥与 URI → 输入验证码确认 → 展示恢复码。
        scrollTestIdIntoView(app, "settings.auth.totp.enroll.start")
        app.harness.getByTestId("settings.auth.totp.enroll.start").click()
        @Expect(completeStepUp(app), true)
        let enrollStarted = app.pumpUntil({
            => app.model.totpEnrollment.value.isSome() &&
                app.harness.queryByTestId("settings.auth.totp.secret").isSome()
        })
        @Expect(enrollStarted, true)
        @Expect(app.harness.getByTestId("settings.auth.totp.secret").label.contains("JBSWY3DPEHPK3PXP"), true)
        @Expect(fake.lastBody("POST", "/api/auth/totp/enroll/start").contains("桌面端认证器"), true)
        typeIntoLabel(app, "绑定验证码", "654321")
        scrollTestIdIntoView(app, "settings.auth.totp.confirm")
        app.harness.getByTestId("settings.auth.totp.confirm").click()
        let enrollDone = app.pumpUntil({
            => fake.requestCount("POST", "/api/auth/totp/enroll/confirm") >= 1 && totpEnabledFlag(app) &&
                app.model.totpRecoveryCodes.value.size == 2 &&
                app.harness.queryByRoleAndLabel(SemanticsRole.Label, "ENROLL-1111").isSome()
        })
        @Expect(enrollDone, true)
        @Expect(fake.lastBody("POST", "/api/auth/totp/enroll/confirm").contains("ch-enroll"), true)
        // 删除 Passkey（直接 step-up）。
        scrollTestIdIntoView(app, "settings.auth.passkey.delete.7")
        app.harness.getByTestId("settings.auth.passkey.delete.7").click()
        @Expect(completeStepUp(app), true)
        let passkeyGone = app.pumpUntil({
            => fake.requestCount("DELETE", "/api/auth/webauthn/credentials/7") >= 1 &&
                fake.requestCount("GET", "/api/auth/webauthn/credentials") >= 2
        })
        @Expect(passkeyGone, true)
        // 当前会话“登出”打开统一退出确认弹窗：取消不发请求、不退出。
        scrollTestIdIntoView(app, "settings.auth.session.logout.11")
        app.harness.getByTestId("settings.auth.session.logout.11").click()
        @Expect(app.pumpUntil({=> app.harness.queryByRoleAndLabel(SemanticsRole.Label, "退出登录？").isSome()}), true)
        @Expect(clickConfirmModal(app, "取消"), true)
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isNone(), true)
        // Modal 退场动画期间遮罩仍拦截事件，推进时间等浮层完全撤掉再继续操作。
        app.harness.advance(300)
        stepN(app, 2)
        @Expect(fake.pathCount("/api/auth/sessions/11") == 0, true)
        @Expect(app.model.api.isSome(), true)
        // 撤销其他设备会话与刷新会话列表。
        scrollTestIdIntoView(app, "settings.auth.session.revoke.9")
        let sessionsBeforeRevoke = fake.requestCount("GET", "/api/auth/sessions")
        app.harness.getByTestId("settings.auth.session.revoke.9").click()
        let revoked = app.pumpUntil({
            => fake.requestCount("DELETE", "/api/auth/sessions/9") >= 1 &&
                fake.requestCount("GET", "/api/auth/sessions") > sessionsBeforeRevoke
        })
        @Expect(revoked, true)
        let beforeSessionsReload = fake.requestCount("GET", "/api/auth/sessions")
        app.harness.getByTestId("settings.auth.sessions.refresh").click()
        let sessionsReloaded = app.pumpUntil({=> fake.requestCount("GET", "/api/auth/sessions") > beforeSessionsReload})
        @Expect(sessionsReloaded, true)
        app.harness.getByTestId("settings.auth.sessions.revokeOthers").click()
        @Expect(clickConfirmModal(app, "退出其他设备"), true)
        let othersRevoked = app.pumpUntil({
            => fake.requestCount("POST", "/api/auth/sessions/revoke-others") >= 1 &&
                fake.requestCount("GET", "/api/auth/sessions") > beforeSessionsReload + 1
        })
        @Expect(othersRevoked, true)
        // API Token：全选权限创建时省略 permissions 字段；取消勾选后按数组提交。
        scrollTestIdIntoView(app, "settings.auth.token.name")
        @Expect(app.model.tokenPermissions.value.size, 11)
        typeIntoLabel(app, "Token名称", "ci-token")
        app.harness.getByTestId("settings.auth.token.create").click()
        let tokenCreated = app.pumpUntil({
            => fake.requestCount("POST", "/api/auth/tokens") >= 1 && fake.requestCount("GET", "/api/auth/tokens") >= 2
        })
        @Expect(tokenCreated, true)
        @Expect(fake.lastBody("POST", "/api/auth/tokens").contains("ci-token"), true)
        @Expect(fake.lastBody("POST", "/api/auth/tokens").contains("\"permissions\""), false)
        @Expect(app.harness.getByTestId("settings.auth.token.name").value, "")
        // 取消勾选 read 后再创建：请求体带 permissions 数组且不含 read。
        scrollTestIdIntoView(app, "settings.auth.token.perm.new.read")
        app.harness.getByTestId("settings.auth.token.perm.new.read").click()
        stepN(app, 2)
        scrollTestIdIntoView(app, "settings.auth.token.name")
        typeIntoLabel(app, "Token名称", "ci-limited")
        let postsBeforeLimited = fake.requestCount("POST", "/api/auth/tokens")
        app.harness.getByTestId("settings.auth.token.create").click()
        let limitedCreated = app.pumpUntil({
            => fake.requestCount("POST", "/api/auth/tokens") > postsBeforeLimited
        })
        @Expect(limitedCreated, true)
        let limitedBody = fake.lastBody("POST", "/api/auth/tokens")
        @Expect(limitedBody.contains("ci-limited"), true)
        @Expect(limitedBody.contains("\"permissions\""), true)
        @Expect(limitedBody.contains("\"read\""), false)
        @Expect(limitedBody.contains("\"write\""), true)
        // 编辑 Token 权限：取消 read 后保存 → PUT permissions 仅剩 write。
        scrollTestIdIntoView(app, "settings.auth.token.edit.3")
        app.harness.getByTestId("settings.auth.token.edit.3").click()
        stepN(app, 2)
        scrollTestIdIntoView(app, "settings.auth.token.perm.edit.read")
        app.harness.getByTestId("settings.auth.token.perm.edit.read").click()
        stepN(app, 2)
        scrollTestIdIntoView(app, "settings.auth.token.perm.save.3")
        let tokensBeforePermSave = fake.requestCount("GET", "/api/auth/tokens")
        app.harness.getByTestId("settings.auth.token.perm.save.3").click()
        let permsSaved = app.pumpUntil({
            => fake.requestCount("PUT", "/api/auth/tokens/3/permissions") >= 1 &&
                fake.requestCount("GET", "/api/auth/tokens") > tokensBeforePermSave
        })
        @Expect(permsSaved, true)
        let permBody = fake.lastBody("PUT", "/api/auth/tokens/3/permissions")
        @Expect(permBody.contains("\"permissions\""), true)
        @Expect(permBody.contains("\"write\""), true)
        @Expect(permBody.contains("\"read\""), false)
        // 删除 Token。
        scrollTestIdIntoView(app, "settings.auth.token.delete.3")
        let tokensBeforeDelete = fake.requestCount("GET", "/api/auth/tokens")
        app.harness.getByTestId("settings.auth.token.delete.3").click()
        let tokenDeleted = app.pumpUntil({
            => fake.requestCount("DELETE", "/api/auth/tokens/3") >= 1 && fake.requestCount("GET", "/api/auth/tokens") >
                tokensBeforeDelete
        })
        @Expect(tokenDeleted, true)
        // 确认退出登录：清除本地会话、回到登录页，并在后台向服务器撤销当前会话。
        let logoutsBefore = fake.requestCount("POST", "/api/auth/logout")
        scrollTestIdIntoView(app, "settings.auth.session.logout.11")
        app.harness.getByTestId("settings.auth.session.logout.11").click()
        @Expect(app.pumpUntil({=> app.harness.queryByRoleAndLabel(SemanticsRole.Label, "退出登录？").isSome()}), true)
        @Expect(clickConfirmModal(app, "退出登录"), true)
        @Expect(app.pumpUntil({=> pageEquals(app.model.page.value, Page.Login)}), true)
        @Expect(selectedToken(app.model), "")
        @Expect(fake.pathCount("/api/auth/sessions/11") == 0, true)
        @Expect(app.pumpUntil({=> fake.requestCount("POST", "/api/auth/logout") > logoutsBefore}), true)
    } finally {
        app.close()
    }
}

@Test
func settingsStepUpTotpRecoveryErrorAndCancel(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "settings", token: "tok-1")
    try {
        app.settle()
        app.harness.getByTestId("settings.nav.security").click()
        let loaded = app.pumpUntil({=> app.model.sessions.value.size == 2 && app.model.passkeys.value.size == 1})
        @Expect(loaded, true)
        scrollTestIdIntoView(app, "settings.auth.passkey.delete.7")
        app.harness.getByTestId("settings.auth.passkey.delete.7").click()
        let opened = app.pumpUntil({
            => app.model.stepUpOpen.value && app.harness.queryByTestId("stepup.method.totp").isSome()
        })
        @Expect(opened, true)
        @Expect(app.model.stepUpPurpose.value, "删除 Passkey")
        @Expect(app.harness.queryByTestId("stepup.passkey.unavailable").isNone(), true)
        // 默认密码方式空提交走本地校验提示，不发请求。
        app.harness.advance(300)
        stepN(app, 2)
        app.harness.getByTestId("stepup.confirm").click()
        app.settle()
        @Expect(app.model.stepUpError.value, "请输入当前密码")
        @Expect(app.model.stepUpOpen.value, true)
        // 取消：关闭弹窗且不发验证/业务请求。
        app.harness.getByTestId("stepup.cancel").click()
        app.settle()
        @Expect(app.model.stepUpOpen.value, false)
        @Expect(fake.requestCount("POST", "/api/auth/step-up/"), 0)
        @Expect(fake.requestCount("DELETE", "/api/auth/webauthn/credentials/7"), 0)
        // Modal 退场动画期间遮罩仍拦截事件，推进时间等浮层完全撤掉再继续操作。
        app.harness.advance(300)
        stepN(app, 2)
        // 重开 → TOTP 方式：空提交走本地校验提示，不发请求。
        app.harness.getByTestId("settings.auth.passkey.delete.7").click()
        @Expect(app.pumpUntil({
            => app.model.stepUpOpen.value && app.harness.queryByTestId("stepup.method.totp").isSome()
        }), true)
        app.harness.advance(300)
        stepN(app, 2)
        app.harness.getByTestId("stepup.method.totp").click()
        app.settle()
        app.harness.getByTestId("stepup.confirm").click()
        app.settle()
        @Expect(app.model.stepUpError.value, "请输入验证码或恢复码")
        @Expect(app.model.stepUpOpen.value, true)
        @Expect(fake.requestCount("POST", "/api/auth/step-up/totp"), 0)
        // 服务端 401：弹窗内联展示错误、保持登录并允许重试。
        fake.stepUpMode = "invalid"
        typeIntoLabel(app, "TOTP 验证码", "000000")
        app.harness.getByTestId("stepup.confirm").click()
        let invalid = app.pumpUntil({=> app.model.stepUpError.value == "验证码错误" && !app.model.stepUpSubmitting.value})
        @Expect(invalid, true)
        @Expect(app.model.stepUpOpen.value, true)
        @Expect(app.model.api.isSome(), true)
        @Expect(fake.lastBody("POST", "/api/auth/step-up/totp").contains("\"code\":\"000000\""), true)
        // 恢复码方式校验通过：执行 pending 动作（删除 Passkey）并刷新列表。
        fake.stepUpMode = "success"
        app.harness.getByTestId("stepup.totp.mode.recovery").click()
        app.settle()
        typeIntoLabel(app, "恢复码", "RECOVERY-1")
        app.harness.getByTestId("stepup.confirm").click()
        let done = app.pumpUntil({
            => !app.model.stepUpOpen.value && fake.requestCount("DELETE", "/api/auth/webauthn/credentials/7") >= 1 &&
                fake.requestCount("GET", "/api/auth/webauthn/credentials") >= 2
        })
        @Expect(done, true)
        @Expect(fake.lastBody("POST", "/api/auth/step-up/totp").contains("\"recoveryCode\":\"RECOVERY-1\""), true)
        @Expect(fake.lastBody("POST", "/api/auth/step-up/totp").contains("\"code\":\"\""), true)
        @Expect(app.model.stepUpError.value, "")
    } finally {
        app.close()
    }
}

@Test
func settingsUsersCreateRoleResetDelete(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "settings", token: "tok-1")
    try {
        app.settle()
        app.harness.getByTestId("settings.nav.users").click()
        let loaded = app.pumpUntil({
            => app.model.adminUsers.value.size == 2 && app.model.adminUsers.value[0].username == "alice"
        })
        @Expect(loaded, true)
        // 创建管理员用户：输入用户名并打开“设为管理员”开关。
        scrollTestIdIntoView(app, "settings.users.create")
        typeIntoLabel(app, "用户名", "bob")
        @Expect(app.harness.getByTestId("settings.users.admin").isChecked, false)
        app.harness.getByTestId("settings.users.admin").click()
        stepN(app, 2)
        @Expect(app.harness.getByTestId("settings.users.admin").isChecked, true)
        let usersBeforeCreate = fake.requestCount("GET", "/api/auth/admin/users")
        app.harness.getByTestId("settings.users.create").click()
        let created = app.pumpUntil({
            => fake.requestCount("POST", "/api/auth/admin/users") >= 1 &&
                fake.requestCount("GET", "/api/auth/admin/users") > usersBeforeCreate
        })
        @Expect(created, true)
        let createBody = fake.lastBody("POST", "/api/auth/admin/users")
        @Expect(createBody.contains("bob"), true)
        @Expect(createBody.contains("\"isAdmin\":true"), true)
        // 切换用户角色。
        scrollTestIdIntoView(app, "settings.users.role.1")
        app.harness.getByTestId("settings.users.role.1").click()
        let roleUpdated = app.pumpUntil({=> fake.requestCount("PUT", "/api/auth/admin/users/1/role") >= 1})
        @Expect(roleUpdated, true)
        @Expect(fake.lastBody("PUT", "/api/auth/admin/users/1/role").contains("\"isAdmin\":true"), true)
        // 重置密码弹窗。
        scrollTestIdIntoView(app, "settings.users.reset.2")
        app.harness.getByTestId("settings.users.reset.2").click()
        let resetOpen = app.pumpUntil({=> app.harness.queryByRole(SemanticsRole.Dialog).isSome()})
        @Expect(resetOpen, true)
        typeIntoLabel(app, "新密码", "ResetSecret#1")
        app.harness.getByTestId("settings.users.resetConfirm").click()
        @Expect(completeStepUp(app), true)
        let resetDone = app.pumpUntil({
            => fake.requestCount("POST", "/api/auth/admin/users/2/reset-password") >= 1 &&
                app.harness.queryByRole(SemanticsRole.Dialog).isNone()
        })
        @Expect(resetDone, true)
        @Expect(fake.lastBody("POST", "/api/auth/admin/users/2/reset-password").contains("ResetSecret#1"), true)
        // 删除用户（二次确认）。
        scrollTestIdIntoView(app, "settings.users.delete.2")
        app.harness.getByTestId("settings.users.delete.2").click()
        @Expect(clickConfirmModal(app, "删除"), true)
        let deleted = app.pumpUntil({
            => fake.requestCount("DELETE", "/api/auth/admin/users/2") >= 1 &&
                app.harness.queryByRole(SemanticsRole.Dialog).isNone()
        })
        @Expect(deleted, true)
    } finally {
        app.close()
    }
}

@Test
func settingsSystemSaveBatchAndTabs(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "settings", token: "tok-1")
    try {
        app.settle()
        app.harness.getByTestId("settings.nav.system").click()
        let loaded = app.pumpUntil({
            => app.model.sysSettings.value.size == 8 && fake.requestCount("GET", "/api/admin/system/settings") >= 1
        })
        @Expect(loaded, true)
        @Expect(app.harness.queryByTestId("sys.STORAGE_ENABLED").isSome(), true)
        @Expect(app.harness.queryByTestId("sys.STORAGE_ROOT").isSome(), true)
        @Expect(app.harness.queryByTestId("sys.CACHE_TTL").isSome(), true)
        @Expect(app.harness.queryByTestId("sys.TASKPOOL_WORKERS").isNone(), true)
        scrollTestIdIntoView(app, "sys.STORAGE_ROOT")
        typeIntoTestId(app, "sys.STORAGE_ROOT", "/srv/archives", replace: true)
        let getsBeforeSave = fake.requestCount("GET", "/api/admin/system/settings")
        app.harness.getByTestId("settings.sys.save").click()
        let saved = app.pumpUntil({
            => fake.requestCount("PUT", "/api/admin/system/settings/batch") >= 1 &&
                fake.requestCount("GET", "/api/admin/system/settings") > getsBeforeSave
        })
        @Expect(saved, true)
        let firstBody = fake.lastBody("PUT", "/api/admin/system/settings/batch")
        @Expect(firstBody.contains("STORAGE_ROOT"), true)
        @Expect(firstBody.contains("/srv/archives"), true)
        @Expect(firstBody.contains("STORAGE_ENABLED"), true)
        @Expect(firstBody.contains("TASKPOOL_WORKERS"), false)
        // 切到性能设置标签：只显示性能项，保存只提交当前标签草稿。
        clickSegment(app, "settings.sys.tabs", 1, 4)
        @Expect(app.harness.queryByTestId("sys.TASKPOOL_WORKERS").isSome(), true)
        @Expect(app.harness.queryByTestId("sys.ROCKSDB_COMPRESSION").isSome(), true)
        @Expect(app.harness.queryByTestId("sys.STORAGE_ROOT").isNone(), true)
        typeIntoTestId(app, "sys.TASKPOOL_WORKERS", "8", replace: true)
        let getsBeforeSecond = fake.requestCount("GET", "/api/admin/system/settings")
        app.harness.getByTestId("settings.sys.save").click()
        let savedPerf = app.pumpUntil({
            => fake.requestCount("PUT", "/api/admin/system/settings/batch") >= 2 &&
                fake.requestCount("GET", "/api/admin/system/settings") > getsBeforeSecond
        })
        @Expect(savedPerf, true)
        let secondBody = fake.lastBody("PUT", "/api/admin/system/settings/batch")
        @Expect(secondBody.contains("TASKPOOL_WORKERS"), true)
        @Expect(secondBody.contains("8"), true)
        @Expect(secondBody.contains("STORAGE_ROOT"), false)
    } finally {
        app.close()
    }
}

@Test
func settingsCategoriesManageAndFilter(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "settings", token: "tok-1")
    try {
        app.settle()
        app.harness.getByTestId("settings.nav.categories").click()
        let loaded = app.pumpUntil({
            => app.model.adminCategories.value.size == 2 && !app.model.adminCategories.value[1].enabled &&
                app.model.adminCategories.value[1].catid == "artbook" &&
                fake.requestCount("GET", "/api/admin/categories") >= 1
        })
        @Expect(loaded, true)
        @Expect(app.harness.getByTestId("settings.cats.switch.artbook").isChecked, false)
        @Expect(app.harness.getByTestId("settings.cats.switch.doujinshi").isChecked, true)
        // 搜索过滤：输入“画”只保留画集卡片，替换为不存在关键字清空，再清空输入框恢复。
        typeIntoTestId(app, "settings.cats.search", "画")
        @Expect(app.harness.queryByTestId("settings.cats.switch.artbook").isSome(), true)
        @Expect(app.harness.queryByTestId("settings.cats.switch.doujinshi").isNone(), true)
        typeIntoTestId(app, "settings.cats.search", "zzz", replace: true)
        @Expect(app.harness.queryByTestId("settings.cats.switch.artbook").isNone(), true)
        @Expect(app.harness.queryByTestId("settings.cats.switch.doujinshi").isNone(), true)
        typeIntoTestId(app, "settings.cats.search", "", replace: true)
        @Expect(app.harness.queryByTestId("settings.cats.switch.artbook").isSome(), true)
        @Expect(app.harness.queryByTestId("settings.cats.switch.doujinshi").isSome(), true)
        // 状态筛选：已禁用仅剩 artbook，已启用仅剩 doujinshi，回到所有状态。
        clickSegment(app, "settings.cats.status", 2, 3)
        @Expect(app.harness.queryByTestId("settings.cats.switch.artbook").isSome(), true)
        @Expect(app.harness.queryByTestId("settings.cats.switch.doujinshi").isNone(), true)
        clickSegment(app, "settings.cats.status", 1, 3)
        @Expect(app.harness.queryByTestId("settings.cats.switch.artbook").isNone(), true)
        @Expect(app.harness.queryByTestId("settings.cats.switch.doujinshi").isSome(), true)
        clickSegment(app, "settings.cats.status", 0, 3)
        @Expect(app.harness.queryByTestId("settings.cats.switch.artbook").isSome(), true)
        @Expect(app.harness.queryByTestId("settings.cats.switch.doujinshi").isSome(), true)
        // 全库扫描与单分类扫描。
        let scansBefore = fake.requestCount("GET", "/api/admin/categories")
        app.harness.getByTestId("settings.cats.scanAll").click()
        let allScanned = app.pumpUntil({
            => fake.requestCount("POST", "/api/categories/scan") >= 1 &&
                fake.requestCount("GET", "/api/admin/categories") > scansBefore
        })
        @Expect(allScanned, true)
        scrollTestIdIntoView(app, "settings.cats.scan.doujinshi")
        let scansBeforeOne = fake.requestCount("GET", "/api/admin/categories")
        app.harness.getByTestId("settings.cats.scan.doujinshi").click()
        let oneScanned = app.pumpUntil({
            => fake.requestCount("POST", "/api/categories/doujinshi/scan") >= 1 &&
                fake.requestCount("GET", "/api/admin/categories") > scansBeforeOne
        })
        @Expect(oneScanned, true)
        // 分类启用开关。
        scrollTestIdIntoView(app, "settings.cats.switch.artbook")
        let togglesBefore = fake.requestCount("GET", "/api/admin/categories")
        app.harness.getByTestId("settings.cats.switch.artbook").click()
        let toggled = app.pumpUntil({
            => fake.requestCount("PUT", "/api/categories/artbook") >= 1 &&
                fake.requestCount("GET", "/api/admin/categories") > togglesBefore
        })
        @Expect(toggled, true)
        @Expect(fake.lastBody("PUT", "/api/categories/artbook").contains("\"enabled\":true"), true)
        // 编辑分类：弹窗回填字段并保存 PUT /api/categories/<catid>，保存后重拉列表。
        scrollTestIdIntoView(app, "settings.cats.edit.doujinshi")
        app.harness.getByTestId("settings.cats.edit.doujinshi").click()
        @Expect(app.pumpUntil({=> app.harness.queryByRoleAndLabel(SemanticsRole.Label, "编辑分类").isSome()}), true)
        @Expect(app.harness.getByRoleAndLabel(SemanticsRole.TextField, "名称").value, "同人志")
        @Expect(app.harness.getByRoleAndLabel(SemanticsRole.TextField, "扫描路径").value, "/content/doujinshi")
        typeIntoLabel(app, "描述", "同人志分类（已更新）", replace: true)
        let catPutsBefore = fake.requestCount("PUT", "/api/categories/doujinshi")
        let catGetsBeforeEdit = fake.requestCount("GET", "/api/admin/categories")
        app.harness.getByTestId("settings.cats.form.save").click()
        let catSaved = app.pumpUntil({
            => fake.requestCount("PUT", "/api/categories/doujinshi") > catPutsBefore &&
                fake.requestCount("GET", "/api/admin/categories") > catGetsBeforeEdit
        })
        @Expect(catSaved, true)
        let catEditBody = fake.lastBody("PUT", "/api/categories/doujinshi")
        @Expect(catEditBody.contains("同人志分类（已更新）"), true)
        @Expect(catEditBody.contains("\"scan_path\":\"/content/doujinshi\""), true)
        @Expect(app.pumpUntil({=> app.harness.queryByRole(SemanticsRole.Dialog).isNone()}), true)
        // 创建分类：填名称/扫描路径后 POST /api/categories，成功后重拉并关闭弹窗。
        scrollTestIdIntoView(app, "settings.cats.create")
        app.harness.getByTestId("settings.cats.create").click()
        @Expect(app.pumpUntil({=> app.harness.queryByRoleAndLabel(SemanticsRole.Label, "创建分类").isSome()}), true)
        typeIntoLabel(app, "名称", "新分类")
        typeIntoLabel(app, "扫描路径", "/content/new")
        let catPostsBefore = fake.requestCount("POST", "/api/categories")
        let catGetsBeforeCreate = fake.requestCount("GET", "/api/admin/categories")
        app.harness.getByTestId("settings.cats.form.save").click()
        let catCreated = app.pumpUntil({
            => fake.requestCount("POST", "/api/categories") > catPostsBefore &&
                fake.requestCount("GET", "/api/admin/categories") > catGetsBeforeCreate
        })
        @Expect(catCreated, true)
        let catCreateBody = fake.lastBody("POST", "/api/categories")
        @Expect(catCreateBody.contains("\"name\":\"新分类\""), true)
        @Expect(catCreateBody.contains("\"scan_path\":\"/content/new\""), true)
        @Expect(app.pumpUntil({=> app.harness.queryByRole(SemanticsRole.Dialog).isNone()}), true)
        // 删除分类（二次确认）后重拉列表。
        scrollTestIdIntoView(app, "settings.cats.delete.artbook")
        let beforeDelete = fake.requestCount("GET", "/api/admin/categories")
        app.harness.getByTestId("settings.cats.delete.artbook").click()
        @Expect(clickConfirmModal(app, "删除"), true)
        let deleted = app.pumpUntil({
            => fake.requestCount("DELETE", "/api/categories/artbook") >= 1 &&
                fake.requestCount("GET", "/api/admin/categories") > beforeDelete
        })
        @Expect(deleted, true)
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isNone(), true)
    } finally {
        app.close()
    }
}

@Test
func settingsTagsFilterPagingAndDelete(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "settings", token: "tok-1")
    try {
        app.settle()
        app.harness.getByTestId("settings.nav.tags").click()
        let loaded = app.pumpUntil({
            => match (app.model.tagPage.value) {
                case Some(p) => p.total == 45 && p.items.size == 2 && p.items[0].id == 1 &&
                    app.model.tagNs.value.size == 2
                case None => false
            }
        })
        @Expect(loaded, true)
        @Expect(fake.requestCount("GET", "/api/tags/namespaces") >= 1, true)
        @Expect(hasRequestPath(fake, "GET", ["/api/tags?", "offset=0", "limit=20"]), true)
        // 搜索：输入关键词后按 q 重新加载。
        let getsBeforeSearch = fake.requestCount("GET", "/api/tags?")
        typeIntoTestId(app, "settings.tags.search", "touhou")
        let searched = app.pumpUntil({
            => hasRequestPath(fake, "GET", ["/api/tags?", "q=touhou"]) && fake.requestCount("GET", "/api/tags?") >
                getsBeforeSearch
        })
        @Expect(searched, true)
        // 命名空间下拉筛选。
        app.harness.getByTestId("settings.tags.ns").click()
        stepN(app, 3)
        app.harness.getByRoleAndLabel(SemanticsRole.MenuItem, "parody").click()
        let nsFiltered = app.pumpUntil({
            => hasRequestPath(fake, "GET", ["/api/tags?", "q=touhou", "namespace=parody"])
        })
        @Expect(nsFiltered, true)
        // 清空恢复初始筛选与输入框。
        let getsBeforeClear = fake.requestCount("GET", "/api/tags?")
        app.harness.getByTestId("settings.tags.clear").click()
        let cleared = app.pumpUntil({
            => fake.requestCount("GET", "/api/tags?") > getsBeforeClear && fake
                .lastPath("GET", "/api/tags?")
                .contains("offset=0")
        })
        @Expect(cleared, true)
        let clearedPath = fake.lastPath("GET", "/api/tags?")
        @Expect(clearedPath.contains("q="), false)
        @Expect(clearedPath.contains("namespace="), false)
        @Expect(app.harness.getByTestId("settings.tags.search").value, "")
        // 编辑标签：弹窗回填翻译字段并保存 PUT /api/admin/tags/1，保存后按当前筛选重拉。
        app.harness.getByTestId("settings.tags.edit.1").click()
        @Expect(app.pumpUntil({=> app.harness.queryByRoleAndLabel(SemanticsRole.Label, "编辑标签").isSome()}), true)
        @Expect(app.harness.getByRoleAndLabel(SemanticsRole.TextField, "中文翻译").value, "东方Project")
        @Expect(app.harness.getByRoleAndLabel(SemanticsRole.TextField, "英文翻译").value, "Touhou Project")
        typeIntoLabel(app, "中文翻译", "东方Project改", replace: true)
        let tagPutsBefore = fake.requestCount("PUT", "/api/admin/tags/1")
        let tagGetsBeforeEdit = fake.requestCount("GET", "/api/tags?")
        app.harness.getByTestId("settings.tags.form.save").click()
        let tagSaved = app.pumpUntil({
            => fake.requestCount("PUT", "/api/admin/tags/1") > tagPutsBefore &&
                fake.requestCount("GET", "/api/tags?") > tagGetsBeforeEdit
        })
        @Expect(tagSaved, true)
        let tagEditBody = fake.lastBody("PUT", "/api/admin/tags/1")
        @Expect(tagEditBody.contains("\"text\":\"东方Project改\""), true)
        @Expect(app.pumpUntil({=> app.harness.queryByRole(SemanticsRole.Dialog).isNone()}), true)
        // 创建标签：填命名空间/名称/中文翻译后 POST /api/admin/tags，成功后关闭弹窗。
        app.harness.getByTestId("settings.tags.create").click()
        @Expect(app.pumpUntil({=> app.harness.queryByRoleAndLabel(SemanticsRole.Label, "创建新标签").isSome()}), true)
        typeIntoLabel(app, "命名空间", "artist")
        typeIntoLabel(app, "名称", "new_tag")
        typeIntoLabel(app, "中文翻译", "新标签")
        let tagPostsBefore = fake.requestCount("POST", "/api/admin/tags")
        let tagGetsBeforeCreate = fake.requestCount("GET", "/api/tags?")
        app.harness.getByTestId("settings.tags.form.save").click()
        let tagCreated = app.pumpUntil({
            => fake.requestCount("POST", "/api/admin/tags") > tagPostsBefore &&
                fake.requestCount("GET", "/api/tags?") > tagGetsBeforeCreate
        })
        @Expect(tagCreated, true)
        let tagCreateBody = fake.lastBody("POST", "/api/admin/tags")
        @Expect(tagCreateBody.contains("\"namespace\":\"artist\""), true)
        @Expect(tagCreateBody.contains("\"name\":\"new_tag\""), true)
        @Expect(tagCreateBody.contains("新标签"), true)
        @Expect(app.pumpUntil({=> app.harness.queryByRole(SemanticsRole.Dialog).isNone()}), true)
        // 分页：下一页取 offset=20，上一页回 offset=0。
        @Expect(app.harness.getByTestId("settings.tags.prev").isEnabled, false)
        @Expect(app.harness.getByTestId("settings.tags.next").isEnabled, true)
        app.harness.getByTestId("settings.tags.next").click()
        let secondPage = app.pumpUntil({
            => hasRequestPath(fake, "GET", ["/api/tags?", "offset=20"]) && match (app.model.tagPage.value) {
                case Some(p) => p.items.size == 1 && p.items[0].id == 21
                case None => false
            }
        })
        @Expect(secondPage, true)
        @Expect(app.harness.getByTestId("settings.tags.prev").isEnabled, true)
        app.harness.getByTestId("settings.tags.prev").click()
        let backFirst = app.pumpUntil({
            => match (app.model.tagPage.value) {
                case Some(p) => p.items.size == 2 && p.items[0].id == 1
                case None => false
            }
        })
        @Expect(backFirst, true)
        @Expect(app.harness.getByTestId("settings.tags.prev").isEnabled, false)
        // 删除标签（二次确认），视图清空 loadedKey 触发按当前筛选重拉。
        scrollTestIdIntoView(app, "settings.tags.delete.1")
        let getsBeforeDelete = fake.requestCount("GET", "/api/tags?")
        app.harness.getByTestId("settings.tags.delete.1").click()
        @Expect(clickConfirmModal(app, "删除"), true)
        let deleted = app.pumpUntil({
            => fake.requestCount("DELETE", "/api/admin/tags/1") >= 1 && fake.requestCount("GET", "/api/tags?") >
                getsBeforeDelete
        })
        @Expect(deleted, true)
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isNone(), true)
    } finally {
        app.close()
    }
}

@Test
func settingsSmartFiltersReorderToggleAndDelete(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "settings", token: "tok-1")
    try {
        app.settle()
        app.harness.getByTestId("settings.nav.smartFilters").click()
        let loaded = app.pumpUntil({
            => app.model.smartFilters.value.size == 3 && app.model.smartFilters.value[0].id == 1 &&
                app.model.smartFilters.value[2].id == 3 && fake.requestCount("GET", "/api/admin/smart_filters") >= 1
        })
        @Expect(loaded, true)
        @Expect(app.harness.getByTestId("settings.filters.up.1").isEnabled, false)
        @Expect(app.harness.getByTestId("settings.filters.down.1").isEnabled, true)
        @Expect(app.harness.getByTestId("settings.filters.up.3").isEnabled, true)
        @Expect(app.harness.getByTestId("settings.filters.down.3").isEnabled, false)
        // 下移第一项：本地换序立即反馈并提交全量顺序。
        let getsBeforeMove = fake.requestCount("GET", "/api/admin/smart_filters")
        app.harness.getByTestId("settings.filters.down.1").click()
        let movedDown = app.pumpUntil({
            => fake.requestCount("POST", "/api/admin/smart_filters/reorder") >= 1 &&
                fake.requestCount("GET", "/api/admin/smart_filters") > getsBeforeMove &&
                app.model.smartFilters.value[0].id == 2 && app.model.smartFilters.value[1].id == 1
        })
        @Expect(movedDown, true)
        @Expect(fake.lastBody("POST", "/api/admin/smart_filters/reorder").contains("[2,1,3]"), true)
        // 上移第二项（id=1）：顺序恢复 [1,2,3]。
        let getsBeforeMove2 = fake.requestCount("GET", "/api/admin/smart_filters")
        app.harness.getByTestId("settings.filters.up.1").click()
        let movedUp = app.pumpUntil({
            => fake.requestCount("POST", "/api/admin/smart_filters/reorder") >= 2 &&
                fake.requestCount("GET", "/api/admin/smart_filters") > getsBeforeMove2 &&
                app.model.smartFilters.value[0].id == 1 && app.model.smartFilters.value[1].id == 2
        })
        @Expect(movedUp, true)
        @Expect(fake.lastBody("POST", "/api/admin/smart_filters/reorder").contains("[1,2,3]"), true)
        // 启用开关：POST toggle 后重拉。
        let getsBeforeToggle = fake.requestCount("GET", "/api/admin/smart_filters")
        app.harness.getByTestId("settings.filters.toggle.1").click()
        let toggled = app.pumpUntil({
            => fake.requestCount("POST", "/api/admin/smart_filters/1/toggle") >= 1 &&
                fake.requestCount("GET", "/api/admin/smart_filters") > getsBeforeToggle
        })
        @Expect(toggled, true)
        @Expect(fake.lastBody("POST", "/api/admin/smart_filters/1/toggle").contains("{}"), true)
        // 编辑智能分类：弹窗回填字段并保存 PUT，成功后重拉列表。
        app.harness.getByTestId("settings.filters.edit.1").click()
        @Expect(app.pumpUntil({=> app.harness.queryByRoleAndLabel(SemanticsRole.Label, "编辑智能分类").isSome()}), true)
        @Expect(app.harness.getByRoleAndLabel(SemanticsRole.TextField, "名称（中文）").value, "本周新增")
        typeIntoLabel(app, "名称（中文）", "本周新增改", replace: true)
        typeIntoLabel(app, "关键词", "score>7", replace: true)
        let filterPutsBefore = fake.requestCount("PUT", "/api/admin/smart_filters/1")
        let filterGetsBeforeEdit = fake.requestCount("GET", "/api/admin/smart_filters")
        app.harness.getByTestId("settings.filters.form.save").click()
        let filterSaved = app.pumpUntil({
            => fake.requestCount("PUT", "/api/admin/smart_filters/1") > filterPutsBefore &&
                fake.requestCount("GET", "/api/admin/smart_filters") > filterGetsBeforeEdit
        })
        @Expect(filterSaved, true)
        let filterEditBody = fake.lastBody("PUT", "/api/admin/smart_filters/1")
        @Expect(filterEditBody.contains("\"name\":\"本周新增改\""), true)
        @Expect(filterEditBody.contains("\"query\":\"score>7\""), true)
        @Expect(filterEditBody.contains("\"newonly\":true"), true)
        @Expect(app.pumpUntil({=> app.harness.queryByRole(SemanticsRole.Dialog).isNone()}), true)
        // 添加智能分类：POST 保存并重拉列表。
        scrollTestIdIntoView(app, "settings.filters.add")
        app.harness.getByTestId("settings.filters.add").click()
        @Expect(app.pumpUntil({=> app.harness.queryByRoleAndLabel(SemanticsRole.Label, "添加智能分类").isSome()}), true)
        typeIntoLabel(app, "名称（中文）", "高分新番")
        typeIntoLabel(app, "关键词", "score>9")
        let filterPostsBefore = fake.requestCount("POST", "/api/admin/smart_filters")
        let filterGetsBeforeCreate = fake.requestCount("GET", "/api/admin/smart_filters")
        app.harness.getByTestId("settings.filters.form.save").click()
        let filterCreated = app.pumpUntil({
            => fake.requestCount("POST", "/api/admin/smart_filters") > filterPostsBefore &&
                fake.requestCount("GET", "/api/admin/smart_filters") > filterGetsBeforeCreate
        })
        @Expect(filterCreated, true)
        let filterCreateBody = fake.lastBody("POST", "/api/admin/smart_filters")
        @Expect(filterCreateBody.contains("\"name\":\"高分新番\""), true)
        @Expect(filterCreateBody.contains("\"query\":\"score>9\""), true)
        @Expect(app.pumpUntil({=> app.harness.queryByRole(SemanticsRole.Dialog).isNone()}), true)
        // 删除智能分类（二次确认）后重拉。
        scrollTestIdIntoView(app, "settings.filters.delete.3")
        let getsBeforeDelete = fake.requestCount("GET", "/api/admin/smart_filters")
        app.harness.getByTestId("settings.filters.delete.3").click()
        @Expect(clickConfirmModal(app, "删除"), true)
        let deleted = app.pumpUntil({
            => fake.requestCount("DELETE", "/api/admin/smart_filters/3") >= 1 &&
                fake.requestCount("GET", "/api/admin/smart_filters") > getsBeforeDelete
        })
        @Expect(deleted, true)
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isNone(), true)
    } finally {
        app.close()
    }
}

@Test
func settingsTasksStreamFilterActions(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "settings", token: "tok-1")
    try {
        app.settle()
        app.harness.getByTestId("settings.nav.tasks").click()
        let loaded = app.pumpUntil({
            => match (app.model.taskPage.value) {
                case Some(p) => p.tasks.size == 2 && p.tasks[0].id == 1 && p.tasks[1].id == 2
                case None => false
            }
        })
        @Expect(loaded, true)
        @Expect(fake.requestCount("GET", "/api/admin/taskpool/tasks") >= 1, true)
        @Expect(app.harness.queryByTestId("tasks.cancel.1").isSome(), true)
        @Expect(app.harness.queryByTestId("tasks.retry.2").isSome(), true)
        // 取消任务（二次确认）。
        app.harness.getByTestId("tasks.cancel.1").click()
        @Expect(clickConfirmModal(app, "取消任务"), true)
        let cancelled = app.pumpUntil({=> fake.requestCount("POST", "/api/admin/taskpool/1/cancel") >= 1})
        @Expect(cancelled, true)
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isNone(), true)
        // 重试失败任务。
        app.harness.getByTestId("tasks.retry.2").click()
        let retried = app.pumpUntil({=> fake.requestCount("POST", "/api/admin/taskpool/2/retry") >= 1})
        @Expect(retried, true)
        // 切到“失败”筛选：重建 SSE 流只返回失败任务。
        clickSegment(app, "tasks.tabs", 5, 6)
        let failedOnly = app.pumpUntil({
            => hasRequestPath(fake, "GET", ["/api/admin/taskpool/tasks", "status=failed"]) && match (app
                .model
                .taskPage
                .value) {
                case Some(p) => p.tasks.size == 1 && p.tasks[0].id == 2 && p.tasks[0].status == "failed"
                case None => false
            }
        })
        @Expect(failedOnly, true)
        @Expect(app.harness.queryByTestId("tasks.retry.2").isSome(), true)
        @Expect(app.harness.queryByTestId("tasks.cancel.1").isNone(), true)
        // 切到“执行中”：只返回运行中任务，并验证手动刷新重建流。
        clickSegment(app, "tasks.tabs", 2, 6)
        let runningOnly = app.pumpUntil({
            => hasRequestPath(fake, "GET", ["/api/admin/taskpool/tasks", "status=running"]) && match (app
                .model
                .taskPage
                .value) {
                case Some(p) => p.tasks.size == 1 && p.tasks[0].id == 1 && p.tasks[0].status == "running"
                case None => false
            }
        })
        @Expect(runningOnly, true)
        @Expect(app.harness.queryByTestId("tasks.cancel.1").isSome(), true)
        let runningRequests = fake.requestCount("GET", "status=running")
        app.harness.getByTestId("tasks.refresh").click()
        let refreshed = app.pumpUntil({
            => fake.requestCount("GET", "status=running") > runningRequests && match (app.model.taskPage.value) {
                case Some(p) => p.tasks.size == 1 && p.tasks[0].id == 1
                case None => false
            }
        })
        @Expect(refreshed, true)
        // 切到“待执行”：空列表提示。
        clickSegment(app, "tasks.tabs", 1, 6)
        let pendingEmpty = app.pumpUntil({
            => hasRequestPath(fake, "GET", ["/api/admin/taskpool/tasks", "status=pending"]) && match (app
                .model
                .taskPage
                .value) {
                case Some(p) => p.tasks.size == 0
                case None => false
            }
        })
        @Expect(pendingEmpty, true)
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.Label, "该状态下没有任务").isSome(), true)
    } finally {
        app.model.stopTaskStream()
        app.close()
    }
}

@Test
func settingsCronServiceEditorAndStartup(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "settings", token: "tok-1")
    try {
        app.settle()
        app.harness.getByTestId("settings.nav.cron").click()
        let loaded = app.pumpUntil({
            => match (app.model.cronStatus.value) {
                case Some(st) => st.running && app.model.cronTasks.value.size == 2 &&
                    app.model.sysSettings.value.size == 8
                case None => false
            }
        })
        @Expect(loaded, true)
        @Expect(fake.requestCount("GET", "/api/admin/cron/status") >= 1, true)
        // 停止/启动服务。
        let statusCount = fake.requestCount("GET", "/api/admin/cron/status")
        app.harness.getByTestId("cron.serviceToggle").click()
        let stopped = app.pumpUntil({
            => fake.requestCount("POST", "/api/admin/cron/stop") >= 1 &&
                fake.requestCount("GET", "/api/admin/cron/status") > statusCount && match (app.model.cronStatus.value) {
                case Some(st) => !st.running
                case None => false
            }
        })
        @Expect(stopped, true)
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.Button, "启动服务").isSome(), true)
        let statusCount2 = fake.requestCount("GET", "/api/admin/cron/status")
        app.harness.getByTestId("cron.serviceToggle").click()
        let started = app.pumpUntil({
            => fake.requestCount("POST", "/api/admin/cron/start") >= 1 &&
                fake.requestCount("GET", "/api/admin/cron/status") > statusCount2 && match (app.model.cronStatus.value) {
                case Some(st) => st.running
                case None => false
            }
        })
        @Expect(started, true)
        // 刷新与立即执行。
        let refreshBefore = fake.requestCount("GET", "/api/admin/cron/status")
        app.harness.getByTestId("cron.refresh").click()
        let refreshed = app.pumpUntil({=> fake.requestCount("GET", "/api/admin/cron/status") > refreshBefore})
        @Expect(refreshed, true)
        let tasksBeforeTrigger = fake.requestCount("GET", "/api/admin/cron/tasks")
        app.harness.getByTestId("cron.trigger.1").click()
        let triggered = app.pumpUntil({
            => fake.requestCount("POST", "/api/admin/cron/tasks/1/trigger") >= 1 &&
                fake.requestCount("GET", "/api/admin/cron/tasks") > tasksBeforeTrigger
        })
        @Expect(triggered, true)
        // 启用开关切换为禁用。
        let tasksBeforeToggle = fake.requestCount("GET", "/api/admin/cron/tasks")
        app.harness.getByTestId("cron.toggle.1").click()
        let toggled = app.pumpUntil({
            => fake.requestCount("POST", "/api/admin/cron/tasks/1/disable") >= 1 &&
                fake.requestCount("GET", "/api/admin/cron/tasks") > tasksBeforeToggle
        })
        @Expect(toggled, true)
        // 编辑任务并保存。
        app.harness.getByTestId("cron.edit.1").click()
        @Expect(app.pumpUntil({=> app.harness.queryByRole(SemanticsRole.Dialog).isSome()}), true)
        typeIntoLabel(app, "任务名称", "每日任务", replace: true)
        typeIntoLabel(app, "Cron 表达式", "0 7 * * *", replace: true)
        let tasksBeforeEdit = fake.requestCount("GET", "/api/admin/cron/tasks")
        app.harness.getByTestId("cron.save").click()
        let edited = app.pumpUntil({
            => fake.requestCount("PUT", "/api/admin/cron/tasks/1") >= 1 &&
                fake.requestCount("GET", "/api/admin/cron/tasks") > tasksBeforeEdit &&
                app.harness.queryByRole(SemanticsRole.Dialog).isNone()
        })
        @Expect(edited, true)
        let editBody = fake.lastBody("PUT", "/api/admin/cron/tasks/1")
        @Expect(editBody.contains("每日任务"), true)
        @Expect(editBody.contains("0 7 * * *"), true)
        // 取消编辑弹窗：不关数据、不发写请求。
        app.harness.getByTestId("cron.edit.1").click()
        @Expect(app.pumpUntil({=> app.harness.queryByRole(SemanticsRole.Dialog).isSome()}), true)
        let tasksBeforeCancel = fake.requestCount("GET", "/api/admin/cron/tasks")
        app.harness.getByTestId("cron.cancel").click()
        let cancelledEdit = app.pumpUntil({=> app.harness.queryByRole(SemanticsRole.Dialog).isNone()})
        @Expect(cancelledEdit, true)
        @Expect(fake.requestCount("PUT", "/api/admin/cron/tasks/1") >= 1, true)
        @Expect(fake.requestCount("GET", "/api/admin/cron/tasks"), tasksBeforeCancel)
        // 创建任务：空名称校验拦截，不关弹窗不发请求。
        app.harness.getByTestId("cron.create").click()
        @Expect(app.pumpUntil({=> app.harness.queryByRole(SemanticsRole.Dialog).isSome()}), true)
        let postsBeforeValidate = fake.requestCount("POST", "/api/admin/cron/tasks")
        let toastBeforeValidate = app.model.toaster.count()
        app.harness.getByTestId("cron.save").click()
        stepN(app, 3)
        @Expect(app.model.toaster.count() > toastBeforeValidate, true)
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isSome(), true)
        @Expect(fake.requestCount("POST", "/api/admin/cron/tasks"), postsBeforeValidate)
        typeIntoLabel(app, "任务名称", "新任务")
        let tasksBeforeCreate = fake.requestCount("GET", "/api/admin/cron/tasks")
        app.harness.getByTestId("cron.save").click()
        let created = app.pumpUntil({
            => fake.requestCount("POST", "/api/admin/cron/tasks") > postsBeforeValidate &&
                fake.requestCount("GET", "/api/admin/cron/tasks") > tasksBeforeCreate &&
                app.harness.queryByRole(SemanticsRole.Dialog).isNone()
        })
        @Expect(created, true)
        @Expect(fake.lastPath("POST", "/api/admin/cron/tasks"), "/api/admin/cron/tasks")
        let createBody = fake.lastBody("POST", "/api/admin/cron/tasks")
        @Expect(createBody.contains("新任务"), true)
        @Expect(createBody.contains("scan_all_categories"), true)
        // 删除定时任务（二次确认）。
        scrollTestIdIntoView(app, "cron.delete.2")
        let tasksBeforeDelete = fake.requestCount("GET", "/api/admin/cron/tasks")
        app.harness.getByTestId("cron.delete.2").click()
        @Expect(clickConfirmModal(app, "删除"), true)
        let deleted = app.pumpUntil({
            => fake.requestCount("DELETE", "/api/admin/cron/tasks/2") >= 1 &&
                fake.requestCount("GET", "/api/admin/cron/tasks") > tasksBeforeDelete
        })
        @Expect(deleted, true)
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isNone(), true)
        // 启动任务设置：切换开关即保存单键批量接口。
        clickSegment(app, "cron.tabs", 1, 2)
        @Expect(app.harness.queryByTestId("cron.startup.ENABLE_INITIAL_SCAN").isSome(), true)
        let settingsGetsBefore = fake.requestCount("GET", "/api/admin/system/settings")
        app.harness.getByTestId("cron.startup.ENABLE_INITIAL_SCAN").click()
        let startupSaved = app.pumpUntil({
            => fake.requestCount("PUT", "/api/admin/system/settings/batch") >= 1 &&
                fake.requestCount("GET", "/api/admin/system/settings") > settingsGetsBefore
        })
        @Expect(startupSaved, true)
        let startupBody = fake.lastBody("PUT", "/api/admin/system/settings/batch")
        @Expect(startupBody.contains("ENABLE_INITIAL_SCAN"), true)
        @Expect(startupBody.contains("true"), true)
        @Expect(app.harness.getByTestId("cron.startup.ENABLE_INITIAL_SCAN").isChecked, true)
    } finally {
        app.close()
    }
}

@Test
func settingsPluginsFilterConfigAndDelete(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "settings", token: "tok-1")
    try {
        app.settle()
        app.harness.getByTestId("settings.nav.plugins").click()
        let loaded = app.pumpUntil({
            => app.model.plugins.value.size == 3 && fake.requestCount("GET", "/api/admin/plugins") >= 1
        })
        @Expect(loaded, true)
        @Expect(app.harness.getByTestId("plugin.switch.ehmeta").isChecked, true)
        @Expect(app.harness.getByTestId("plugin.switch.hdoujin").isChecked, false)
        // 启用开关。
        let pluginGetsBeforeToggle = fake.requestCount("GET", "/api/admin/plugins")
        app.harness.getByTestId("plugin.switch.hdoujin").click()
        let toggled = app.pumpUntil({
            => fake.requestCount("PUT", "/api/admin/plugins/hdoujin/enabled") >= 1 &&
                fake.requestCount("GET", "/api/admin/plugins") > pluginGetsBeforeToggle
        })
        @Expect(toggled, true)
        @Expect(fake.lastBody("PUT", "/api/admin/plugins/hdoujin/enabled").contains("\"enabled\":true"), true)
        // 安装弹窗：打开即加载插件商店目录，商店条目与自定义 URL 安装均走 POST /api/admin/plugins/install。
        let catalogGetsBefore = fake.requestCount("GET", "/api/admin/plugins/catalog")
        app.harness.getByTestId("settings.plugins.install").click()
        let installReady = app.pumpUntil({
            => fake.requestCount("GET", "/api/admin/plugins/catalog") > catalogGetsBefore &&
                app.model.pluginCatalog.value.size == 2
        })
        @Expect(installReady, true)
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.Label, "安装插件").isSome(), true)
        @Expect(app.model.pluginCatalog.value[0].plugins.size == 1, true)
        @Expect(fake.requestCount("POST", "/api/admin/plugins/install") == 0, true)
        let storePostBefore = fake.requestCount("POST", "/api/admin/plugins/install")
        app.harness.getByTestId("settings.plugins.catalog.install.demo").click()
        let storeInstalled = app.pumpUntil({
            => fake.requestCount("POST", "/api/admin/plugins/install") > storePostBefore
        })
        @Expect(storeInstalled, true)
        @Expect(fake.lastBody("POST", "/api/admin/plugins/install").contains("https://store.example/releases/demo-wasip1.wasm"),
            true)
        // 自定义安装：URL 校验与提交，提交后关闭弹窗。
        clickSegment(app, "settings.plugins.install.tabs", 1, 2)
        @Expect(app.harness.queryByTestId("settings.plugins.installUrl").isSome(), true)
        typeIntoTestId(app, "settings.plugins.installUrl", "https://cdn.example/demo.wasm", replace: true)
        let urlPostBefore = fake.requestCount("POST", "/api/admin/plugins/install")
        app.harness.getByTestId("settings.plugins.installUrl.submit").click()
        let urlInstalled = app.pumpUntil({
            => fake.requestCount("POST", "/api/admin/plugins/install") > urlPostBefore
        })
        @Expect(urlInstalled, true)
        @Expect(fake.lastBody("POST", "/api/admin/plugins/install").contains("https://cdn.example/demo.wasm"), true)
        @Expect(app.pumpUntil({=> app.harness.queryByRole(SemanticsRole.Dialog).isNone()}), true)
        // 配置弹窗：加载参数 schema 表单，修改变量后保存回写全部 parameters。
        scrollTestIdIntoView(app, "plugin.config.ehmeta")
        app.harness.getByTestId("plugin.config.ehmeta").click()
        let cfgOpen = app.pumpUntil({
            => app.harness.queryByRole(SemanticsRole.Dialog).isSome() &&
                app.harness.queryByRoleAndLabel(SemanticsRole.Label, "配置插件 · ehmeta").isSome() &&
                app.model.pluginConfigParams.value.size == 3
        })
        @Expect(cfgOpen, true)
        typeIntoTestId(app, "plugin.param.0", "new-cookie", replace: true)
        let cfgPutsBefore = fake.requestCount("PUT", "/api/admin/plugins/ehmeta/config")
        app.harness.getByTestId("plugin.config.save").click()
        let cfgSaved = app.pumpUntil({
            => fake.requestCount("PUT", "/api/admin/plugins/ehmeta/config") > cfgPutsBefore
        })
        @Expect(cfgSaved, true)
        let cfgBody = fake.lastBody("PUT", "/api/admin/plugins/ehmeta/config")
        @Expect(cfgBody.contains("\"name\":\"cookie\""), true)
        @Expect(cfgBody.contains("new-cookie"), true)
        @Expect(cfgBody.contains("\"value\":true"), true)
        @Expect(app.pumpUntil({=> app.harness.queryByRole(SemanticsRole.Dialog).isNone()}), true)
        // 检查更新 / 更新按钮：各自发起对应 POST 并在更新后重拉插件列表。
        scrollTestIdIntoView(app, "plugin.check.ehmeta")
        app.harness.getByTestId("plugin.check.ehmeta").click()
        let checked = app.pumpUntil({=> fake.requestCount("POST", "/api/admin/plugins/ehmeta/check_update") >= 1 })
        @Expect(checked, true)
        expireToasts(app)
        let pluginGetsBeforeUpdate = fake.requestCount("GET", "/api/admin/plugins")
        app.harness.getByTestId("plugin.update.ehmeta").click()
        let updated = app.pumpUntil({
            => fake.requestCount("POST", "/api/admin/plugins/ehmeta/update") >= 1 &&
                fake.requestCount("GET", "/api/admin/plugins") > pluginGetsBeforeUpdate
        })
        @Expect(updated, true)
        expireToasts(app)
        // 类型筛选：下载只剩 dl，登录为空提示，元数据剩 ehmeta/hdoujin，全部恢复三张卡。
        clickSegment(app, "settings.plugins.tabs", 2, 6)
        @Expect(app.harness.queryByTestId("plugin.switch.dl").isSome(), true)
        @Expect(app.harness.queryByTestId("plugin.switch.ehmeta").isNone(), true)
        @Expect(app.harness.queryByTestId("plugin.switch.hdoujin").isNone(), true)
        clickSegment(app, "settings.plugins.tabs", 3, 6)
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.Label, "暂无插件").isSome(), true)
        clickSegment(app, "settings.plugins.tabs", 1, 6)
        @Expect(app.harness.queryByTestId("plugin.switch.ehmeta").isSome(), true)
        @Expect(app.harness.queryByTestId("plugin.switch.hdoujin").isSome(), true)
        @Expect(app.harness.queryByTestId("plugin.switch.dl").isNone(), true)
        clickSegment(app, "settings.plugins.tabs", 0, 6)
        @Expect(app.harness.queryByTestId("plugin.switch.dl").isSome(), true)
        // 删除插件（二次确认）。
        scrollTestIdIntoView(app, "plugin.delete.dl")
        let pluginGetsBeforeDelete = fake.requestCount("GET", "/api/admin/plugins")
        app.harness.getByTestId("plugin.delete.dl").click()
        @Expect(clickConfirmModal(app, "删除"), true)
        let deleted = app.pumpUntil({
            => fake.requestCount("DELETE", "/api/admin/plugins/dl") >= 1 &&
                fake.requestCount("GET", "/api/admin/plugins") > pluginGetsBeforeDelete
        })
        @Expect(deleted, true)
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isNone(), true)
    } finally {
        app.close()
    }
}

@Test
func settingsStatsInfoAndRefresh(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "settings", token: "tok-1")
    try {
        app.settle()
        app.harness.getByTestId("settings.nav.stats").click()
        let loaded = app.pumpUntil({
            => match (app.model.serverInfo.value) {
                case Some(info) => info.name == "Fake Server" && info.totalArchives == 321 && info.totalPagesRead == 654 &&
                    app.model.tagCloud.value.size == 2
                case None => false
            } && fake.requestCount("GET", "/api/tags/cloud") >= 1
        })
        @Expect(loaded, true)
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.Label, "Fake Server").isSome(), true)
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.Label, "321").isSome(), true)
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.Label, "654").isSome(), true)
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.Label, "sqlite 3.0").isSome(), true)
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.Label, "fake motd").isSome(), true)
        @Expect(app.model.tagCloud.value[0].tag, "汉化")
        // 刷新系统信息重新请求 /api/info。
        let infoBefore = fake.requestCount("GET", "/api/info")
        app.harness.getByTestId("stats.refresh").click()
        let refreshed = app.pumpUntil({=> fake.requestCount("GET", "/api/info") > infoBefore})
        @Expect(refreshed, true)
        @Expect(match (app.model.serverInfo.value) {
            case Some(info) => info.name == "Fake Server"
            case None => false
        }, true)
    } finally {
        app.close()
    }
}

// ---- 扩展覆盖辅助：详情菜单/合集/阅读器/上传 ----

private class UiTestRunner <: ProcessRunner {
    let log = ArrayList<String>()

    public func start(path: String, offsetSec: Float64, muted: Bool): Unit {
        log.add("start")
    }
    public func pause(): Unit {
        log.add("pause")
    }
    public func resume(): Unit {
        log.add("resume")
    }
    public func stop(): Unit {
        log.add("stop")
    }

    func label(): String {
        String.join(log.toArray(), delimiter: ",")
    }
}

private func expireToasts(app: AppHarness): Unit {
    if (app.model.toaster.count() > 0) {
        app.harness.advance(5000)
        stepN(app, 3)
    }
}

private func stepUntil(app: AppHarness, predicate: () -> Bool, maxSteps!: Int64 = 240): Bool {
    for (_ in 0..maxSteps) {
        if (predicate()) {
            return true
        }
        app.step()
    }
    predicate()
}

// 菜单项按纵坐标排序取 label（overlay MenuItem 节点发布顺序与视觉顺序一致，排序避免依赖树序）。
private func menuItemLabels(app: AppHarness): Array<String> {
    let nodes = app.harness.getAllByRole(SemanticsRole.MenuItem)
    let ys = ArrayList<Float32>()
    let labels = ArrayList<String>()
    for (n in nodes) {
        ys.add(n.bounds.y)
        labels.add(n.label)
    }
    for (i in 0..nodes.size) {
        var best = i
        for (j in (i + 1)..nodes.size) {
            if (ys[j] < ys[best]) {
                best = j
            }
        }
        if (best != i) {
            let ty = ys[i]
            ys[i] = ys[best]
            ys[best] = ty
            let tl = labels[i]
            labels[i] = labels[best]
            labels[best] = tl
        }
    }
    labels.toArray()
}

private func metaIsNew(app: AppHarness): Bool {
    match (app.model.meta.value) {
        case Some(m) => m.isnew
        case None => false
    }
}

private func metaIsFavorite(app: AppHarness): Bool {
    match (app.model.meta.value) {
        case Some(m) => m.isfavorite
        case None => false
    }
}

private func testTempDir(): Path {
    Directory.createTemp(Path("/tmp"))
}

private func readTextOrEmpty(path: String): String {
    try {
        String.fromUtf8(File.readFrom(Path(path)))
    } catch (_: Exception) {
        ""
    }
}

private func dialogHome(): String {
    getVariable("HOME") ?? "/tmp"
}

private func clearFileDialogBridge(): Unit {
    let home = dialogHome()
    try {
        remove(Path(home + "/filedlg_req.txt"))
    } catch (_: Exception) {}
    try {
        remove(Path(home + "/filedlg_result.txt"))
    } catch (_: Exception) {}
}

private func respondFileDialog(path: String): Bool {
    let home = dialogHome()
    let req = readTextOrEmpty(home + "/filedlg_req.txt").trimAscii()
    if (req.size == 0) {
        return false
    }
    let parts = req.split("|")
    if (parts.size == 0 || parts[0].size == 0) {
        return false
    }
    try {
        File.writeTo(Path(home + "/filedlg_result.txt"), (parts[0] + "|ok|" + path + "\n").toArray())
        true
    } catch (_: Exception) {
        false
    }
}

private func pumpForMs(app: AppHarness, ms: Int64): Unit {
    let start = MonoTime.now()
    while ((MonoTime.now() - start).toMilliseconds() < ms) {
        app.model.pump()
        app.harness.step()
    }
}

private func writeTempFile(dir: Path, name: String, size: Int64): String {
    let path = Path("${dir.toString()}/${name}")
    File.writeTo(path, Array<UInt8>(size, repeat: 65u8))
    path.toString()
}

private func openDetailMoreMenu(app: AppHarness, testId: String): Unit {
    app.harness.getByTestId(testId).click()
    stepN(app, 4)
}

// ---- 详情溢出菜单 / 页面预览重试 / 加入合集 ----

@Test
func detailOverflowMenuCompactActionsAndKeyboard(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "detail", token: "tok-1", width: 1200)
    try {
        app.model.isAdmin.value = true
        app.settle()
        // 常规桌面宽度：紧凑三按钮 + 更多，其余动作收入溢出菜单。
        @Expect(app.harness.queryByTestId("detail.addtank").isSome(), true)
        @Expect(app.harness.queryByTestId("detail.fav").isSome(), true)
        @Expect(app.harness.queryByTestId("detail.download").isSome(), true)
        @Expect(app.harness.queryByTestId("detail.readStatus").isNone(), true)
        @Expect(app.harness.queryByTestId("detail.edit").isNone(), true)
        @Expect(app.harness.queryByTestId("detail.delete").isNone(), true)
        let moreId = "detail-more:archive:ARC_D1:overflow:button"
        @Expect(app.harness.getByTestId(moreId).label, app.model.t("detail.moreActions"))
        openDetailMoreMenu(app, moreId)
        let labels = menuItemLabels(app)
        @Expect(labels.size, 3)
        @Expect(labels[0], "标为未读")
        @Expect(labels[1], "编辑")
        @Expect(labels[2], app.model.t("detail.delete"))
        // Esc 关闭菜单。
        app.harness.pressKey(Key.Escape)
        stepN(app, 2)
        @Expect(menuItemLabels(app).size, 0)
        // 键盘 Enter 激活首项：标为未读。
        openDetailMoreMenu(app, moreId)
        app.harness.pressKey(Key.Enter)
        let marked = app.pumpUntil({=> fake.isNewCalls() > 0 && metaIsNew(app)})
        @Expect(marked, true)
        @Expect(hasRequestPath(fake, "PUT", ["/api/archives/ARC_D1/isnew"]), true)
        // 重开首项文案随状态改变；Down + Enter 打开元数据编辑器。
        openDetailMoreMenu(app, moreId)
        let labelsAfter = menuItemLabels(app)
        @Expect(labelsAfter.size, 3)
        @Expect(labelsAfter[0], "标为已读")
        app.harness.pressKey(Key.Down)
        stepN(app, 1)
        app.harness.pressKey(Key.Enter)
        app.settle()
        @Expect(app.model.metadataEditorOpen.value, true)
        app.harness.pressKey(Key.Escape)
        app.settle()
        @Expect(app.model.metadataEditorOpen.value, false)
        // 点击删除菜单项打开确认框并可取消。
        openDetailMoreMenu(app, moreId)
        let delItem = app.harness.getByRoleAndLabel(SemanticsRole.MenuItem, app.model.t("detail.delete"))
        delItem.click()
        stepN(app, 6)
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isSome(), true)
        @Expect(clickModalButton(app, "取消"), true)
        stepN(app, 4)
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isNone(), true)
        @Expect(pageEquals(app.model.page.value, Page.Detail("ARC_D1")), true)
    } finally {
        app.close()
    }
}

@Test
func detailNarrowMoreMenuOrderAndActions(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "detail", token: "tok-1", width: 800)
    try {
        app.model.isAdmin.value = true
        app.settle()
        // 窄屏：所有动作收进单个“更多”菜单。
        @Expect(app.harness.queryByTestId("detail.addtank").isNone(), true)
        @Expect(app.harness.queryByTestId("detail.fav").isNone(), true)
        @Expect(app.harness.queryByTestId("detail.download").isNone(), true)
        let moreId = "detail-more:archive:ARC_D1:button"
        @Expect(app.harness.getByTestId(moreId).label, app.model.t("detail.moreActions"))
        openDetailMoreMenu(app, moreId)
        let labels = menuItemLabels(app)
        @Expect(labels.size, 6)
        @Expect(labels[0], app.model.t("detail.download"))
        @Expect(labels[1], app.model.t("detail.unfavorite"))
        @Expect(labels[2], "标为未读")
        @Expect(labels[3], "加入合集")
        @Expect(labels[4], "编辑")
        @Expect(labels[5], app.model.t("detail.delete"))
        // Down×3 + Enter 打开“加入合集”弹窗，点取消关闭。
        app.harness.pressKey(Key.Down)
        stepN(app, 1)
        app.harness.pressKey(Key.Down)
        stepN(app, 1)
        app.harness.pressKey(Key.Down)
        stepN(app, 1)
        app.harness.pressKey(Key.Enter)
        let listed = app.pumpUntil({=> app.harness.queryByTestId("dlg.addtank.row:TANK_1").isSome()})
        @Expect(listed, true)
        @Expect(fake.requestCount("GET", "/api/tankoubons") >= 1, true)
        app.harness.getByTestId("dlg.addtank.cancel").click()
        let closed = app.pumpUntil({=> app.harness.queryByRole(SemanticsRole.Dialog).isNone()})
        @Expect(closed, true)
        // 编辑菜单项打开元数据编辑器。
        openDetailMoreMenu(app, moreId)
        app.harness.getByRoleAndLabel(SemanticsRole.MenuItem, "编辑").click()
        stepN(app, 6)
        @Expect(app.model.metadataEditorOpen.value, true)
        app.harness.pressKey(Key.Escape)
        app.settle()
        @Expect(app.model.metadataEditorOpen.value, false)
        // 点击菜单外部关闭。
        openDetailMoreMenu(app, moreId)
        @Expect(menuItemLabels(app).size, 6)
        app.harness.clickAt(8.0, 420.0)
        stepN(app, 3)
        @Expect(menuItemLabels(app).size, 0)
        // 取消收藏后菜单第二项切换为“收藏”。
        openDetailMoreMenu(app, moreId)
        app.harness.getByRoleAndLabel(SemanticsRole.MenuItem, app.model.t("detail.unfavorite")).click()
        let unfav = app.pumpUntil({
            => fake.favoriteCalls() > 0 && fake.favoriteMethod() == "DELETE" && !metaIsFavorite(app)
        })
        @Expect(unfav, true)
        openDetailMoreMenu(app, moreId)
        let labels2 = menuItemLabels(app)
        @Expect(labels2.size, 6)
        @Expect(labels2[1], app.model.t("detail.favorite"))
        app.harness.pressKey(Key.Escape)
        stepN(app, 2)
        @Expect(menuItemLabels(app).size, 0)
        // 标为未读。
        openDetailMoreMenu(app, moreId)
        app.harness.getByRoleAndLabel(SemanticsRole.MenuItem, "标为未读").click()
        let marked = app.pumpUntil({=> fake.isNewCalls() > 0 && metaIsNew(app)})
        @Expect(marked, true)
    } finally {
        app.close()
    }
}

@Test
func detailPagesRetryReloadsDetailCards(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "detail", token: "tok-1")
    try {
        app.settle()
        app.model.detailPagesState.value = "error"
        app.model.detailPagesError.value = "页面预览加载失败"
        stepN(app, 2)
        @Expect(app.harness.queryByTestId("detail.pages.retry").isSome(), true)
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.Button, "重试").isSome(), true)
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.Label, "页面预览加载失败").isSome(), true)
        scrollTestIdIntoView(app, "detail.pages.retry")
        let metaBefore = fake.metadataCalls()
        let filesBefore = fake.requestCount("GET", "/api/archives/ARC_D1/files")
        let tanksBefore = fake.requestCount("GET", "/api/archives/ARC_D1/tankoubons")
        let relatedBefore = fake.requestCount("GET", "/api/recommendations")
        app.harness.getByTestId("detail.pages.retry").click()
        let reloaded = app.pumpUntil({
            => fake.metadataCalls() > metaBefore && fake.requestCount("GET", "/api/archives/ARC_D1/files") > filesBefore &&
                fake.requestCount("GET", "/api/archives/ARC_D1/tankoubons") > tanksBefore &&
                fake.requestCount("GET", "/api/recommendations") > relatedBefore && app.model.detailPagesState.value ==
                "ready" && app.model.detailLoadState.value == "ready"
        })
        @Expect(reloaded, true)
        @Expect(app.model.detailPagesState.value, "ready")
        @Expect(app.model.detailPagesError.value, "")
        @Expect(app.model.detailLoadState.value, "ready")
    } finally {
        app.close()
    }
}

@Test
func detailAddToTankCreateCancelAndExistingRow(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "detail", token: "tok-1", width: 1600)
    try {
        app.settle()
        @Expect(app.harness.queryByTestId("detail.addtank").isSome(), true)
        app.harness.getByTestId("detail.addtank").click()
        let listed = app.pumpUntil({=> app.harness.queryByTestId("dlg.addtank.row:TANK_1").isSome()})
        @Expect(listed, true)
        @Expect(fake.requestCount("GET", "/api/tankoubons") >= 1, true)
        app.harness.getByTestId("dlg.addtank.cancel").click()
        @Expect(app.pumpUntil({=> app.harness.queryByRole(SemanticsRole.Dialog).isNone()}), true)
        // 重开重新拉取合集列表。
        let listGets = fake.requestCount("GET", "/api/tankoubons")
        app.harness.getByTestId("detail.addtank").click()
        let relisted = app.pumpUntil({
            => app.harness.queryByTestId("dlg.addtank.row:TANK_1").isSome() &&
                fake.requestCount("GET", "/api/tankoubons") > listGets
        })
        @Expect(relisted, true)
        // 空名点创建：保持打开且不发请求。
        let addsBefore = fake.tankAddCalls()
        let createsBefore = fake.requestCount("PUT", "/api/tankoubons?name=")
        app.harness.getByTestId("dlg.addtank.create").click()
        stepN(app, 3)
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isSome(), true)
        @Expect(fake.tankAddCalls(), addsBefore)
        @Expect(fake.requestCount("PUT", "/api/tankoubons?name="), createsBefore)
        // 输入名称创建并加入。
        typeIntoTestId(app, "dlg.addtank.field:ARC_D1", "新合集")
        app.harness.getByTestId("dlg.addtank.create").click()
        let created = app.pumpUntil({
            => fake.requestCount("PUT", "/api/tankoubons?name=") > createsBefore && fake.tankAddCalls() > addsBefore &&
                app.model.toaster.count() > 0 && app.harness.queryByRole(SemanticsRole.Dialog).isNone()
        })
        @Expect(created, true)
        @Expect(hasRequestPath(fake, "PUT", ["/api/tankoubons/TANK_NEW/ARC_D1"]), true)
        expireToasts(app)
        // 重开：名称输入框复位。
        app.harness.getByTestId("detail.addtank").click()
        let reopened = app.pumpUntil({=> app.harness.queryByTestId("dlg.addtank.row:TANK_1").isSome()})
        @Expect(reopened, true)
        @Expect(app.harness.getByTestId("dlg.addtank.field:ARC_D1").value, "")
        // 点击已有合集行：加入并关闭。
        let addsBeforeRow = fake.tankAddCalls()
        app.harness.getByTestId("dlg.addtank.row:TANK_1").click()
        let added = app.pumpUntil({
            => fake.tankAddCalls() > addsBeforeRow && app.model.toaster.count() > 0 &&
                app.harness.queryByRole(SemanticsRole.Dialog).isNone()
        })
        @Expect(added, true)
        @Expect(hasRequestPath(fake, "PUT", ["/api/tankoubons/TANK_1/ARC_D1"]), true)
        expireToasts(app)
    } finally {
        app.close()
    }
}

// ---- 合集详情：添加档案对话框与批量操作 ----

private func scrollRowIntoViewTop(app: AppHarness, testId: String, maxSteps!: Int64 = 80): Unit {
    for (_ in 0..maxSteps) {
        match (app.harness.queryByTestId(testId)) {
            case Some(node) =>
                let b = node.bounds
                let cy = b.y + b.h / 2.0
                if (cy >= 96.0 && cy <= 850.0) {
                    return
                }
                let dy: Float32 = if (cy > 850.0) {
                    -20.0
                } else {
                    20.0
                }
                app.harness.scrollBy(0.0, dy, x: 420.0, y: 500.0)
                stepN(app, 16)
            case None =>
                app.harness.scrollBy(0.0, 20.0, x: 420.0, y: 500.0)
                stepN(app, 16)
        }
    }
}

private func addCountLabel(app: AppHarness, count: String): String {
    app.model.t("dialog.addCount", params: [("count", count)])
}

@Test
func tankAddArchivesDialogSearchPickConfirmAndReset(): Unit {
    let fake = UiFake()
    fake.searchMode = "paged"
    let opts = FixtureOptions()
    opts.tankMemberViewIndex = 1
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "tank", token: "tok-1", fixtureOptions: opts)
    try {
        app.settle()
        app.harness.getByRoleAndLabel(SemanticsRole.Button, "添加档案").click()
        let opened = app.pumpUntil({
            => app.harness.queryByTestId("dlg.tankadd.row:ARC_P1").isSome() && fake.requestCount("GET", "/api/search") >=
                1
        })
        @Expect(opened, true)
        @Expect(hasRequestPath(fake, "GET", ["/api/search", "pageSize=100"]), true)
        @Expect(app.harness.getByTestId("dlg.tankadd.confirm").label, addCountLabel(app, "0"))
        // 输入筛选词搜索。
        let searchesBefore = fake.requestCount("GET", "/api/search")
        typeIntoTestId(app, "dlg.tankadd.field:TANK_1", "alpha")
        app.harness.getByTestId("dlg.tankadd.search").click()
        let searched = app.pumpUntil({
            => fake.requestCount("GET", "/api/search") > searchesBefore &&
                app.harness.queryByTestId("dlg.tankadd.row:ARC_P1").isSome()
        })
        @Expect(searched, true)
        @Expect(fake.lastPath("GET", "/api/search").contains("alpha"), true)
        // 点选/取消/再点选，确认按钮计数同步。
        app.harness.getByTestId("dlg.tankadd.row:ARC_P1").click()
        stepN(app, 3)
        @Expect(app.harness.getByTestId("dlg.tankadd.confirm").label, addCountLabel(app, "1"))
        app.harness.getByTestId("dlg.tankadd.row:ARC_P1").click()
        stepN(app, 3)
        @Expect(app.harness.getByTestId("dlg.tankadd.confirm").label, addCountLabel(app, "0"))
        app.harness.getByTestId("dlg.tankadd.row:ARC_P1").click()
        stepN(app, 3)
        @Expect(app.harness.getByTestId("dlg.tankadd.confirm").label, addCountLabel(app, "1"))
        let addsBefore = fake.tankAddCalls()
        app.harness.getByTestId("dlg.tankadd.confirm").click()
        let confirmed = app.pumpUntil({
            => fake.tankAddCalls() > addsBefore && app.model.toaster.count() > 0 &&
                app.harness.queryByRole(SemanticsRole.Dialog).isNone()
        })
        @Expect(confirmed, true)
        @Expect(hasRequestPath(fake, "PUT", ["/api/tankoubons/TANK_1/ARC_P1"]), true)
        expireToasts(app)
        // 重开：搜索词与已选清空并重新拉取。
        let searchGetsBeforeReopen = fake.requestCount("GET", "/api/search")
        app.harness.getByRoleAndLabel(SemanticsRole.Button, "添加档案").click()
        let reopened = app.pumpUntil({
            => app.harness.queryByTestId("dlg.tankadd.row:ARC_P1").isSome() && fake.requestCount("GET", "/api/search") >
                searchGetsBeforeReopen
        })
        @Expect(reopened, true)
        @Expect(app.harness.getByTestId("dlg.tankadd.field:TANK_1").value, "")
        @Expect(app.harness.getByTestId("dlg.tankadd.confirm").label, addCountLabel(app, "0"))
        // 再搜 beta，选中后点取消：不提交，重开仍复位。
        let searchesBeforeBeta = fake.requestCount("GET", "/api/search")
        typeIntoTestId(app, "dlg.tankadd.field:TANK_1", "beta")
        app.harness.getByTestId("dlg.tankadd.search").click()
        let betaSearched = app.pumpUntil({
            => fake.requestCount("GET", "/api/search") > searchesBeforeBeta && hasRequestPath(fake, "GET",
                ["/api/search", "filter=beta"]) && app.harness.queryByTestId("dlg.tankadd.row:ARC_P1").isSome()
        })
        @Expect(betaSearched, true)
        app.harness.getByTestId("dlg.tankadd.row:ARC_P1").click()
        stepN(app, 3)
        @Expect(app.harness.getByTestId("dlg.tankadd.confirm").label, addCountLabel(app, "1"))
        app.harness.getByTestId("dlg.tankadd.cancel").click()
        @Expect(app.pumpUntil({=> app.harness.queryByRole(SemanticsRole.Dialog).isNone()}), true)
        @Expect(fake.tankAddCalls(), addsBefore + 1)
        app.harness.getByRoleAndLabel(SemanticsRole.Button, "添加档案").click()
        let reopenedAgain = app.pumpUntil({=> app.harness.queryByTestId("dlg.tankadd.row:ARC_P1").isSome()})
        @Expect(reopenedAgain, true)
        @Expect(app.harness.getByTestId("dlg.tankadd.field:TANK_1").value, "")
        @Expect(app.harness.getByTestId("dlg.tankadd.confirm").label, addCountLabel(app, "0"))
        @Expect(fake.tankAddCalls(), addsBefore + 1)
    } finally {
        app.close()
    }
}

@Test
func tankBatchFavoriteReadEditRemoveDelete(): Unit {
    let fake = UiFake()
    let opts = FixtureOptions()
    opts.tankMemberViewIndex = 1
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "tank", token: "tok-1", fixtureOptions: opts)
    try {
        app.model.isAdmin.value = true
        app.settle()
        // 行首圆圈进入选择模式，再点另一行整行加入选择。
        let row0 = app.harness.getByTestId("member.row.ARC_M0")
        let b0 = row0.bounds
        app.harness.clickAt(b0.x + 17.0, b0.y + b0.h / 2.0)
        stepN(app, 2)
        @Expect(app.model.selectionMode.value, true)
        @Expect(app.model.selectedCount(), 1)
        app.harness.getByTestId("member.row.ARC_M1").click()
        stepN(app, 2)
        @Expect(app.model.selectedCount(), 2)
        scrollTestIdIntoView(app, "tank.batch.favorite")
        // 批量收藏。
        @Expect(app.harness.getByTestId("tank.batch.favorite").label, app.model.t("detail.favorite"))
        app.harness.getByTestId("tank.batch.favorite").click()
        let favDone = app.pumpUntil({
            => fake.requestCount("PUT", "/api/archives/ARC_M0/favorite") >= 1 &&
                fake.requestCount("PUT", "/api/archives/ARC_M1/favorite") >= 1 && app.model.toaster.count() > 0
        })
        @Expect(favDone, true)
        @Expect(app.model.selectionMode.value, true)
        expireToasts(app)
        // 批量标为未读。
        app.harness.getByRoleAndLabel(SemanticsRole.Button, "标为未读").click()
        let readDone = app.pumpUntil({
            => fake.requestCount("PUT", "/api/archives/ARC_M0/isnew") >= 1 &&
                fake.requestCount("PUT", "/api/archives/ARC_M1/isnew") >= 1 && app.model.toaster.count() > 0
        })
        @Expect(readDone, true)
        @Expect(app.model.selectionMode.value, true)
        expireToasts(app)
        // 批量编辑元数据：加标签/移标签/追加简介（新弹窗需勾选对应字段）。
        app.harness.getByTestId("tank.batch.edit").click()
        stepN(app, 6)
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isSome(), true)
        app.harness.getByTestId("batchEdit.updateTags").click()
        app.harness.getByTestId("batchEdit.updateSummary").click()
        stepN(app, 2)
        typeIntoTestId(app, "batchEdit.tagsAdd", "newtag")
        typeIntoTestId(app, "batchEdit.tagsRemove", "oldtag")
        typeIntoTestId(app, "batchEdit.summaryValue", "追加简介")
        app.harness.getByTestId("batchEdit.apply").click()
        let editDone = app.pumpUntil({
            => fake.requestCount("PUT", "/api/archives/ARC_M0/metadata") >= 1 &&
                fake.requestCount("PUT", "/api/archives/ARC_M1/metadata") >= 1 && app.model.toaster.count() > 0 &&
                app.harness.queryByRole(SemanticsRole.Dialog).isNone()
        })
        @Expect(editDone, true)
        let metaBody = fake.lastBody("PUT", "/api/archives/ARC_M0/metadata")
        @Expect(metaBody.contains("追加简介"), true)
        @Expect(metaBody.contains("newtag"), true)
        @Expect(app.model.selectionMode.value, true)
        expireToasts(app)
        // 批量从合集移除（二次确认）。
        app.harness.getByTestId("tank.batch.remove").click()
        @Expect(clickConfirmModal(app, app.model.t("detail.remove")), true)
        let removeDone = app.pumpUntil({
            => fake.requestCount("DELETE", "/api/tankoubons/TANK_1/ARC_M0") >= 1 &&
                fake.requestCount("DELETE", "/api/tankoubons/TANK_1/ARC_M1") >= 1 && !app.model.selectionMode.value &&
                app.model.toaster.count() > 0
        })
        @Expect(removeDone, true)
        expireToasts(app)
        // 回到列表顶部重新选择两行，批量删除（二次确认）。
        scrollRowIntoViewTop(app, "member.row.ARC_M0")
        let rowA = app.harness.getByTestId("member.row.ARC_M0")
        let ba = rowA.bounds
        app.harness.clickAt(ba.x + 17.0, ba.y + ba.h / 2.0)
        stepN(app, 2)
        app.harness.getByTestId("member.row.ARC_M1").click()
        stepN(app, 2)
        @Expect(app.model.selectionMode.value, true)
        @Expect(app.model.selectedCount(), 2)
        scrollTestIdIntoView(app, "tank.batch.delete")
        let deletesBefore = fake.deleteCalls()
        app.harness.getByTestId("tank.batch.delete").click()
        @Expect(clickConfirmModal(app, app.model.t("detail.delete")), true)
        let deleteDone = app.pumpUntil({
            => fake.deleteCalls() >= deletesBefore + 2 && fake.requestCount("DELETE", "/api/archives/ARC_M0") >= 1 &&
                fake.requestCount("DELETE", "/api/archives/ARC_M1") >= 1 && !app.model.selectionMode.value &&
                app.model.toaster.count() > 0
        })
        @Expect(deleteDone, true)
        expireToasts(app)
    } finally {
        app.close()
    }
}

// ---- 阅读器 dock / 上传抽屉扩展 ----

@Test
func readerDockBookControlsSeekAndZoom(): Unit {
    let app = AppHarness.offline(fixture: "reader")
    try {
        app.settle()
        @Expect(app.model.reader.displayPage, 12)
        @Expect(app.harness.queryByTestId("reader.dock").isSome(), true)
        @Expect(app.harness.getByTestId("reader.dock.tab.Book").isSelected, true)
        @Expect(app.harness.getByTestId("reader.dock.seek").value, "12/25")
        app.harness.getByTestId("reader.dock.next").click()
        stepN(app, 2)
        @Expect(app.model.reader.displayPage, 13)
        app.harness.getByTestId("reader.dock.prev").click()
        stepN(app, 2)
        @Expect(app.model.reader.displayPage, 12)
        let sb = app.harness.getByTestId("reader.dock.seek").bounds
        app.harness.clickAt(sb.x + sb.w * 0.5, sb.y + sb.h / 2.0)
        stepN(app, 2)
        @Expect(app.model.reader.displayPage, 13)
        @Expect(app.harness.getByTestId("reader.dock.seek").value, "13/25")
        // 双击缩放默认关闭：双击舞台不改变缩放态。
        app.harness.advance(700)
        app.step()
        @Expect(app.harness.getByTestId("reader.stage").value, "fit")
        app.harness.getByTestId("reader.stage").doubleClick()
        stepN(app, 3)
        @Expect(app.harness.getByTestId("reader.stage").value, "fit")
        // 在阅读设置抽屉开启双击缩放后，双击舞台在 1×/2× 切换。
        app.harness.getByTestId("reader.settings").click()
        app.settle()
        app.harness.getByTestId("reader.doubleTapZoom").click()
        app.settle()
        @Expect(app.model.reader.doubleTapZoom, true)
        app.harness.pressKey(Key.Escape)
        app.settle()
        app.harness.advance(700)
        app.step()
        app.harness.getByTestId("reader.stage").doubleClick()
        stepN(app, 3)
        @Expect(app.harness.getByTestId("reader.stage").value, "zoomed")
        app.harness.advance(700)
        app.step()
        app.harness.getByTestId("reader.stage").doubleClick()
        stepN(app, 3)
        @Expect(app.harness.getByTestId("reader.stage").value, "fit")
    } finally {
        app.close()
    }
}

@Test
func readerAudioDockControlsAndVolume(): Unit {
    let opts = FixtureOptions()
    opts.readerAudio = true
    let app = AppHarness.offline(fixture: "reader", fixtureOptions: opts)
    try {
        app.settle()
        @Expect(app.model.reader.displayPage, 6)
        @Expect(app.harness.getByTestId("reader.dock.tab.Audio.5").isSelected, true)
        @Expect(app.harness.getByTestId("reader.dock.tab.Book").isSelected, false)
        @Expect(app.harness.getByTestId("reader.dock.back").label, "后退5秒")
        @Expect(app.harness.getByTestId("reader.dock.play").label, "播放")
        @Expect(app.harness.getByTestId("reader.dock.play").value, "paused")
        @Expect(app.harness.getByTestId("reader.dock.fwd").label, "前进5秒")
        @Expect(app.harness.getByTestId("reader.dock.mute").value, "on")
        @Expect(app.harness.getByTestId("reader.dock.audioSeek").isEnabled, false)
        let muteBounds = app.harness.getByTestId("reader.dock.mute").bounds
        let muteX = muteBounds.x + muteBounds.w / 2.0
        let muteY = muteBounds.y + muteBounds.h / 2.0
        let runner = UiTestRunner()
        app.model.playback.processRunner = Some(runner)
        app.model.playback.loaded = true
        app.model.playback.durationSec = 100.0
        app.model.playback.mediaKey = "ARC_R1:5"
        app.model.playback.isVideo = false
        stepN(app, 2)
        @Expect(app.harness.getByTestId("reader.dock.audioSeek").isEnabled, true)
        @Expect(app.harness.getByTestId("reader.dock.audioSeek").value, "00:00/01:40")
        // 播放 / 暂停切换与 runner 调用。
        app.harness.getByTestId("reader.dock.play").click()
        stepN(app, 2)
        @Expect(app.model.playback.playing, true)
        @Expect(app.harness.getByTestId("reader.dock.play").label, "暂停")
        @Expect(app.harness.getByTestId("reader.dock.play").value, "playing")
        @Expect(runner.label().contains("start"), true)
        app.harness.getByTestId("reader.dock.play").click()
        stepN(app, 2)
        @Expect(app.model.playback.playing, false)
        @Expect(app.harness.getByTestId("reader.dock.play").label, "播放")
        @Expect(app.harness.getByTestId("reader.dock.play").value, "paused")
        @Expect(runner.label().contains("pause"), true)
        // 进度滑条定位到 50%。
        let asb = app.harness.getByTestId("reader.dock.audioSeek").bounds
        app.harness.clickAt(asb.x + asb.w * 0.5, asb.y + asb.h / 2.0)
        stepN(app, 2)
        @Expect(app.model.playback.positionSec > 49.0 && app.model.playback.positionSec < 51.0, true)
        // 后退 / 前进 5 秒。
        app.harness.getByTestId("reader.dock.back").click()
        stepN(app, 2)
        @Expect(app.model.playback.positionSec > 44.0 && app.model.playback.positionSec < 46.0, true)
        app.harness.getByTestId("reader.dock.fwd").click()
        stepN(app, 2)
        @Expect(app.model.playback.positionSec > 49.0 && app.model.playback.positionSec < 51.0, true)
        // 静音按钮打开音量面板。
        app.harness.clickAt(muteX, muteY)
        stepN(app, 40)
        @Expect(app.harness.queryByTestId("reader.dock.volume").isSome(), true)
        @Expect(app.harness.getByTestId("reader.dock.volume").value, "100%")
        // 滑条点击到 25%：音量更新且解除静音。
        let vb = app.harness.getByTestId("reader.dock.volume").bounds
        app.harness.clickAt(vb.x + vb.w * 0.25, vb.y + vb.h / 2.0)
        stepN(app, 2)
        @Expect(app.model.playback.volume > 0.23 && app.model.playback.volume < 0.27, true)
        @Expect(app.model.playback.muted, false)
        @Expect(app.harness.getByTestId("reader.dock.volume").value, "25%")
        // 面板打开时点 dock 静音按钮：切换静音，面板保持打开；MouseUp 不得穿透。
        app.harness.clickAt(muteX, muteY)
        stepN(app, 2)
        @Expect(app.model.playback.muted, true)
        @Expect(app.harness.queryByTestId("reader.dock.volume").isSome(), true)
        @Expect(app.harness.getByTestId("reader.dock.volume").value, "Muted")
        app.harness.clickAt(muteX, muteY)
        stepN(app, 2)
        @Expect(app.model.playback.muted, false)
        @Expect(app.harness.getByTestId("reader.dock.volume").value, "25%")
        // Esc 关闭音量面板（等收起动画结束再操作 dock）。
        app.harness.pressKey(Key.Escape)
        stepN(app, 20)
        @Expect(app.harness.queryByTestId("reader.dock.volume").isNone(), true)
        // 切到 Book lane：只切换展开控制组，不翻页。
        app.harness.getByTestId("reader.dock.tab.Book").click()
        let bookShown = stepUntil(app, {
            => app.harness.queryByTestId("reader.dock.prev").isSome() &&
                app.harness.queryByTestId("reader.dock.seek").isSome() &&
                app.harness.queryByTestId("reader.dock.play").isNone()
        }, maxSteps: 260)
        @Expect(bookShown, true)
        // 等 body 展开弹簧停稳后再操作 tab（展开中 frame 宽度变化会让旧 bounds 失效）。
        stepN(app, 60)
        @Expect(app.harness.getByTestId("reader.dock.tab.Book").isSelected, true)
        @Expect(app.harness.getByTestId("reader.dock.tab.Audio.5").isSelected, false)
        @Expect(app.harness.getByTestId("reader.dock.seek").value, "6/25")
        @Expect(app.model.reader.displayPage, 6)
        // 切回 Audio lane。
        app.harness.getByTestId("reader.dock.tab.Audio.5").click()
        let audioShown = stepUntil(app, {
            => app.harness.queryByTestId("reader.dock.play").isSome() &&
                app.harness.queryByTestId("reader.dock.prev").isNone()
        }, maxSteps: 260)
        @Expect(audioShown, true)
        @Expect(app.harness.getByTestId("reader.dock.tab.Audio.5").isSelected, true)
    } finally {
        app.close()
    }
}

@Test
func readerVideoDockSubtitlePopup(): Unit {
    let opts = FixtureOptions()
    let app = AppHarness.offline(fixture: "reader", fixtureOptions: opts)
    try {
        app.settle()
        let runner = UiTestRunner()
        app.model.playback.processRunner = Some(runner)
        for (_ in 0..7) {
            app.harness.pressKey(Key.Left)
            stepN(app, 1)
        }
        app.step()
        @Expect(app.model.reader.displayPage, 5)
        let videoShown = stepUntil(app, {=> app.harness.queryByTestId("reader.dock.subtitle").isSome()}, maxSteps: 260)
        @Expect(videoShown, true)
        // 等 body 展开弹簧停稳，保证控件 bounds 与可见热区一致。
        stepN(app, 60)
        @Expect(app.harness.getByTestId("reader.dock.tab.Video.4").isSelected, true)
        app.model.playback.isVideo = true
        app.model.playback.mediaKey = "ARC_R1:4"
        app.model.playback.loaded = true
        app.model.playback.durationSec = 100.0
        let subs = ArrayList<SubtitleAttachment>()
        let sub = SubtitleAttachment()
        sub.assetId = 501
        sub.kind = "srt"
        sub.name = "zh.srt"
        sub.language = "zh"
        subs.add(sub)
        app.model.playback.loadSubtitles(subs)
        stepN(app, 2)
        app.harness.getByTestId("reader.dock.subtitle").click()
        stepN(app, 40)
        @Expect(app.harness.queryByTestId("reader.dock.subtitle.off").isSome(), true)
        @Expect(app.harness.getByTestId("reader.dock.subtitle.off").isSelected, true)
        @Expect(app.harness.getByTestId("reader.dock.subtitle.item.1").label, "zh · srt")
        @Expect(app.harness.getByTestId("reader.dock.subtitle.item.1").isSelected, false)
        // 点选外挂字幕：选中并保持面板打开，MouseUp 不穿透。
        app.harness.getByTestId("reader.dock.subtitle.item.1").click()
        stepN(app, 2)
        @Expect(app.model.playback.activeSubtitleIndexes.size, 1)
        @Expect(app.model.playback.activeSubtitleIndexes[0], 0)
        @Expect(app.harness.getByTestId("reader.dock.subtitle.item.1").isSelected, true)
        @Expect(app.harness.getByTestId("reader.dock.subtitle.off").isSelected, false)
        @Expect(app.harness.queryByTestId("reader.dock.subtitle.item.1").isSome(), true)
        // Off 清空选中。
        app.harness.getByTestId("reader.dock.subtitle.off").click()
        stepN(app, 2)
        @Expect(app.model.playback.activeSubtitleIndexes.size, 0)
        @Expect(app.harness.getByTestId("reader.dock.subtitle.off").isSelected, true)
        @Expect(app.harness.getByTestId("reader.dock.subtitle.item.1").isSelected, false)
        // 再选一次，Esc 关闭面板且保留选中。
        app.harness.getByTestId("reader.dock.subtitle.item.1").click()
        stepN(app, 2)
        @Expect(app.model.playback.activeSubtitleIndexes.size, 1)
        app.harness.pressKey(Key.Escape)
        stepN(app, 3)
        @Expect(app.harness.queryByTestId("reader.dock.subtitle.item.1").isNone(), true)
        @Expect(app.harness.queryByTestId("reader.dock.subtitle.off").isNone(), true)
        @Expect(app.model.playback.activeSubtitleIndexes.size, 1)
    } finally {
        app.close()
    }
}

@Test
func readerHtmlDockFontMarginAndPageScroll(): Unit {
    let opts = FixtureOptions()
    opts.readerHtml = true
    let app = AppHarness.offline(fixture: "reader", height: 600, fixtureOptions: opts)
    try {
        let ready = app.pumpUntil({=> app.model.htmlPage.state == "ready"})
        @Expect(ready, true)
        app.settle()
        @Expect(app.model.reader.displayPage, 25)
        @Expect(app.harness.getByTestId("reader.dock.tab.Html.24").isSelected, true)
        @Expect(app.harness.getByTestId("reader.dock.fontUp").value, "16px")
        @Expect(app.harness.getByTestId("reader.dock.fontUp").isEnabled, true)
        @Expect(app.harness.getByTestId("reader.dock.fontDown").isEnabled, true)
        @Expect(app.harness.getByTestId("reader.dock.marginUp").value, "48px")
        @Expect(app.harness.getByTestId("reader.dock.marginUp").isEnabled, true)
        @Expect(app.harness.getByTestId("reader.dock.marginDown").isEnabled, true)
        // 字号档位 16 → 19 → 22（上限禁用），再降回 19 并升回 22。
        app.harness.getByTestId("reader.dock.fontUp").click()
        stepN(app, 2)
        @Expect(app.model.reader.htmlFontSize, 19)
        @Expect(app.harness.getByTestId("reader.dock.fontUp").value, "19px")
        app.harness.getByTestId("reader.dock.fontUp").click()
        stepN(app, 2)
        @Expect(app.model.reader.htmlFontSize, 22)
        @Expect(app.harness.getByTestId("reader.dock.fontUp").isEnabled, false)
        @Expect(app.harness.getByTestId("reader.dock.fontDown").isEnabled, true)
        app.harness.getByTestId("reader.dock.fontUp").click()
        stepN(app, 2)
        @Expect(app.model.reader.htmlFontSize, 22)
        app.harness.getByTestId("reader.dock.fontDown").click()
        stepN(app, 2)
        @Expect(app.model.reader.htmlFontSize, 19)
        @Expect(app.harness.getByTestId("reader.dock.fontDown").value, "19px")
        app.harness.getByTestId("reader.dock.fontUp").click()
        stepN(app, 2)
        @Expect(app.model.reader.htmlFontSize, 22)
        // 页边距档位 48 → 72（上限禁用）→ 48 → 24（下限禁用）→ 48。
        app.harness.getByTestId("reader.dock.marginUp").click()
        stepN(app, 2)
        @Expect(app.model.reader.htmlMargin, 72)
        @Expect(app.harness.getByTestId("reader.dock.marginUp").isEnabled, false)
        app.harness.getByTestId("reader.dock.marginUp").click()
        stepN(app, 2)
        @Expect(app.model.reader.htmlMargin, 72)
        app.harness.getByTestId("reader.dock.marginDown").click()
        stepN(app, 2)
        @Expect(app.model.reader.htmlMargin, 48)
        app.harness.getByTestId("reader.dock.marginDown").click()
        stepN(app, 2)
        @Expect(app.model.reader.htmlMargin, 24)
        @Expect(app.harness.getByTestId("reader.dock.marginDown").isEnabled, false)
        @Expect(app.harness.getByTestId("reader.dock.marginDown").value, "24px")
        app.harness.getByTestId("reader.dock.marginDown").click()
        stepN(app, 2)
        @Expect(app.model.reader.htmlMargin, 24)
        app.harness.getByTestId("reader.dock.marginUp").click()
        stepN(app, 2)
        @Expect(app.model.reader.htmlMargin, 48)
        stepN(app, 5)
        @Expect(app.model.htmlPage.state, "ready")
        let maxOff = app.model.htmlPage.maxReadingOffset()
        @Expect(maxOff > 0.0, true)
        @Expect(app.model.htmlPage.scrollY() >= -0.5f32 && app.model.htmlPage.scrollY() <= 0.5f32, true)
        // 空格 / PageDown 向下页内滚动，PageUp 向上。
        app.harness.pressKey(Key.Space)
        stepN(app, 2)
        let s1 = app.model.htmlPage.scrollY()
        @Expect(s1 > 1.0, true)
        app.harness.pressKey(Key.PageDown)
        stepN(app, 2)
        let s2 = app.model.htmlPage.scrollY()
        @Expect(s2 > s1, true)
        app.harness.pressKey(Key.PageUp)
        stepN(app, 2)
        let s3 = app.model.htmlPage.scrollY()
        @Expect(s3 < s2 && s3 >= 0.0f32, true)
        // 页内进度条定位：80% → 滚动到可读范围 80%，5% → 回到开头附近。
        let hs = app.harness.getByTestId("reader.dock.htmlSeek").bounds
        app.harness.clickAt(hs.x + hs.w * 0.8, hs.y + hs.h / 2.0)
        stepN(app, 2)
        let seekHigh = app.model.htmlPage.scrollY()
        @Expect(seekHigh > maxOff * 0.6, true)
        let hs2 = app.harness.getByTestId("reader.dock.htmlSeek").bounds
        app.harness.clickAt(hs2.x + hs2.w * 0.05, hs2.y + hs2.h / 2.0)
        stepN(app, 2)
        let seekLow = app.model.htmlPage.scrollY()
        @Expect(seekLow < maxOff * 0.2, true)
        @Expect(app.model.reader.displayPage, 25)
    } finally {
        app.close()
    }
}

@Test
func readerDoublePageSpreadNavigation(): Unit {
    let opts = FixtureOptions()
    opts.readerDouble = true
    let app = AppHarness.offline(fixture: "reader", fixtureOptions: opts)
    try {
        app.settle()
        @Expect(app.model.reader.doublePage, true)
        @Expect(app.model.reader.displayPage, 11)
        @Expect(app.model.reader.spreadPages().size, 2)
        @Expect(app.harness.getByTestId("reader.dock.seek").value, "11/25")
        app.harness.getByTestId("reader.dock.next").click()
        stepN(app, 2)
        @Expect(app.model.reader.displayPage, 13)
        @Expect(app.model.reader.spreadPages().size, 2)
        @Expect(app.harness.getByTestId("reader.dock.seek").value, "13/25")
        app.harness.getByTestId("reader.dock.prev").click()
        stepN(app, 2)
        @Expect(app.model.reader.displayPage, 11)
        @Expect(app.model.reader.spreadPages().size, 2)
    } finally {
        app.close()
    }
}

@Test
func readerRtlKeyNavigation(): Unit {
    let opts = FixtureOptions()
    opts.readerRtl = true
    let app = AppHarness.offline(fixture: "reader", fixtureOptions: opts)
    try {
        app.settle()
        @Expect(app.model.reader.mode.toSettingString(), "single-rtl")
        @Expect(app.model.reader.displayPage, 12)
        app.harness.pressKey(Key.Left)
        stepN(app, 2)
        @Expect(app.model.reader.displayPage, 13)
        app.harness.pressKey(Key.Right)
        stepN(app, 2)
        @Expect(app.model.reader.displayPage, 12)
    } finally {
        app.close()
    }
}

// ---- 上传抽屉：拖放校验 / 重试 / 冲突覆盖 ----

@Test
func uploadDrawerDropValidationAndUploadErrorRetryAndClear(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "library", token: "tok-1")
    let dir = testTempDir()
    try {
        app.model.settings.username = "demo_user"
        app.settle()
        app.harness.getByTestId("titlebar.userMenu").click()
        app.harness.run()
        app.harness.getByTestId("titlebar.userMenu.upload").click()
        app.settle()
        @Expect(app.model.uploadDrawerOpen.value, true)
        let newCbz = writeTempFile(dir, "book.cbz", 32)
        let emptyCbz = writeTempFile(dir, "empty.cbz", 0)
        let badTxt = writeTempFile(dir, "note.txt", 16)
        let initCalls0 = fake.requestCount("POST", "/api/assets/upload/init")
        // 抽屉外拖放：不添加、不提示。
        app.harness.dropFile(newCbz, 2.0, 2.0)
        stepN(app, 3)
        @Expect(app.model.uploadFiles.value.size, 0)
        @Expect(app.model.toaster.count(), 0)
        @Expect(fake.requestCount("POST", "/api/assets/upload/init"), initCalls0)
        // 无可用分类：拒绝并提示。
        let savedCats = app.model.categories.value
        app.model.categories.value = ArrayList<CategoryItem>()
        stepN(app, 2)
        var dz = app.harness.getByTestId("upload.dropZone").bounds
        app.harness.dropFile(newCbz, dz.x + dz.w / 2.0, dz.y + dz.h / 2.0)
        stepN(app, 2)
        @Expect(app.model.uploadFiles.value.size, 0)
        @Expect(app.model.toaster.count() > 0, true)
        @Expect(fake.requestCount("POST", "/api/assets/upload/init"), initCalls0)
        expireToasts(app)
        app.model.categories.value = savedCats
        stepN(app, 2)
        // 键盘选择第二个分类。
        app.harness.getByTestId("upload.category").click()
        app.settle()
        app.harness.pressKey(Key.Down)
        app.settle()
        app.harness.pressKey(Key.Enter)
        app.settle()
        @Expect(app.model.uploadCategoryIndex.value, 1)
        dz = app.harness.getByTestId("upload.dropZone").bounds
        let dzx = dz.x + dz.w / 2.0
        let dzy = dz.y + dz.h / 2.0
        // 不支持的扩展名。
        app.harness.dropFile(badTxt, dzx, dzy)
        stepN(app, 2)
        @Expect(app.model.uploadFiles.value.size, 0)
        @Expect(app.model.toaster.count() > 0, true)
        @Expect(fake.requestCount("POST", "/api/assets/upload/init"), initCalls0)
        expireToasts(app)
        // 空文件。
        app.harness.dropFile(emptyCbz, dzx, dzy)
        stepN(app, 2)
        @Expect(app.model.uploadFiles.value.size, 0)
        @Expect(app.model.toaster.count() > 0, true)
        @Expect(fake.requestCount("POST", "/api/assets/upload/init"), initCalls0)
        expireToasts(app)
        // 同帧重复拖入同一文件：只入队一次，重复提示。
        app.harness.dropFile(newCbz, dzx, dzy)
        app.harness.dropFile(newCbz, dzx, dzy)
        stepN(app, 2)
        @Expect(app.model.uploadFiles.value.size, 1)
        @Expect(app.model.uploadFiles.value[0].status, "queued")
        @Expect(app.model.toaster.count() > 0, true)
        expireToasts(app)
        // 有活动任务：清空与关闭均被拒绝。
        let activeBefore = app.model.toaster.count()
        app.harness.getByTestId("upload.clearAll").click()
        stepN(app, 2)
        @Expect(app.model.uploadFiles.value.size, 1)
        @Expect(app.model.toaster.count() > activeBefore, true)
        expireToasts(app)
        let closeBefore = app.model.toaster.count()
        app.harness.getByTestId("upload.close").click()
        stepN(app, 2)
        @Expect(app.model.uploadDrawerOpen.value, true)
        @Expect(app.model.toaster.count() > closeBefore, true)
        expireToasts(app)
        // 服务器返回缺少 taskId：任务失败、显示错误消息并 toast。
        let failed = app.pumpUntil({
            => app.model.uploadFiles.value.size == 1 && app.model.uploadFiles.value[0].status == "error" &&
                fake.requestCount("POST", "/api/assets/upload/init") >= 1
        })
        @Expect(failed, true)
        @Expect(app.model.uploadFiles.value[0].message.size > 0, true)
        @Expect(app.model.toaster.count() > 0, true)
        expireToasts(app)
        // 重试：立即回到排队态，再次失败。
        let initBeforeRetry = fake.requestCount("POST", "/api/assets/upload/init")
        app.harness.getByRoleAndLabel(SemanticsRole.Button, "重试").click()
        stepN(app, 2)
        @Expect(app.model.uploadFiles.value.size, 1)
        @Expect(app.model.uploadFiles.value[0].status, "queued")
        let failedAgain = app.pumpUntil({
            => fake.requestCount("POST", "/api/assets/upload/init") > initBeforeRetry &&
                app.model.uploadFiles.value.size == 1 && app.model.uploadFiles.value[0].status == "error"
        })
        @Expect(failedAgain, true)
        expireToasts(app)
        // 移除失败任务。
        app.harness.getByRoleAndLabel(SemanticsRole.Button, "移除").click()
        stepN(app, 2)
        @Expect(app.model.uploadFiles.value.size, 0)
        // 重新拖入并清空全部。
        app.harness.dropFile(newCbz, dzx, dzy)
        let failedThird = app.pumpUntil({
            => app.model.uploadFiles.value.size == 1 && app.model.uploadFiles.value[0].status == "error"
        })
        @Expect(failedThird, true)
        expireToasts(app)
        app.harness.getByTestId("upload.clearAll").click()
        stepN(app, 2)
        @Expect(app.model.uploadFiles.value.size, 0)
    } finally {
        app.close()
        try {
            remove(dir, recursive: true)
        } catch (_: Exception) {
            ()
        }
    }
}

@Test
func uploadDrawerConflictForceOverwriteAndRemove(): Unit {
    let fake = UiFake()
    fake.uploadInitMode = "conflict"
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "library", token: "tok-1")
    let dir = testTempDir()
    try {
        app.model.settings.username = "demo_user"
        app.settle()
        app.harness.getByTestId("titlebar.userMenu").click()
        app.harness.run()
        app.harness.getByTestId("titlebar.userMenu.upload").click()
        app.settle()
        let file = writeTempFile(dir, "dup.cbz", 64)
        let dz = app.harness.getByTestId("upload.dropZone").bounds
        app.harness.dropFile(file, dz.x + dz.w / 2.0, dz.y + dz.h / 2.0)
        let conflict = app.pumpUntil({
            => app.model.uploadFiles.value.size == 1 && app.model.uploadFiles.value[0].status == "fileExists" &&
                fake.requestCount("POST", "/api/assets/upload/init") >= 1
        })
        @Expect(conflict, true)
        @Expect(app.model.uploadFiles.value[0].message, "文件已存在")
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.Button, "强制覆盖").isSome(), true)
        @Expect(fake.lastBody("POST", "/api/assets/upload/init").contains("\"overwrite\":false"), true)
        let initBefore = fake.requestCount("POST", "/api/assets/upload/init")
        app.harness.getByRoleAndLabel(SemanticsRole.Button, "强制覆盖").click()
        stepN(app, 2)
        @Expect(app.model.uploadFiles.value.size, 1)
        @Expect(app.model.uploadFiles.value[0].status, "queued")
        let overwritten = app.pumpUntil({
            => fake.requestCount("POST", "/api/assets/upload/init") > initBefore && app.model.uploadFiles.value.size == 1 &&
                app.model.uploadFiles.value[0].status == "fileExists"
        })
        @Expect(overwritten, true)
        @Expect(fake.lastBody("POST", "/api/assets/upload/init").contains("\"overwrite\":true"), true)
        expireToasts(app)
        app.harness.getByRoleAndLabel(SemanticsRole.Button, "移除").click()
        stepN(app, 2)
        @Expect(app.model.uploadFiles.value.size, 0)
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.Button, "强制覆盖").isNone(), true)
    } finally {
        app.close()
        try {
            remove(dir, recursive: true)
        } catch (_: Exception) {
            ()
        }
    }
}

@Test
func detailMetadataEditorPagePluginAndRootSave(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "detail", token: "tok-1", width: 1600)
    try {
        app.model.isAdmin.value = true
        app.settle()
        // 打开元数据编辑器（详情页编辑按钮），等待管理员插件列表到货。
        app.harness.getByTestId("detail.edit").click()
        let opened = app.pumpUntil({
            => app.model.metadataEditorOpen.value && app.model.plugins.value.size == 3
        })
        @Expect(opened, true)
        @Expect(app.harness.queryByTestId("metadata.page.4").isSome(), true)
        // 页级编辑：进入第 5 页，修改标题/简介/发布日期/排序并隐藏。
        app.harness.getByTestId("metadata.page.4").click()
        app.settle()
        @Expect(app.model.metadataEditorLevel.value, 2)
        @Expect(app.model.metadataTitle.value, "名场面：抉择")
        typeIntoTestId(app, "metadata.title", "名场面：修改后", replace: true)
        typeIntoTestId(app, "metadata.description", "修改后的页面简介", replace: true)
        typeIntoTestId(app, "metadata.release", "2025-01-02", replace: true)
        typeIntoTestId(app, "metadata.order", "2", replace: true)
        scrollMetadataFieldIntoView(app, "metadata.hidden")
        app.settle()
        app.harness.getByTestId("metadata.hidden").click()
        stepN(app, 2)
        @Expect(app.model.metadataHiddenInFiles.value, true)
        @Expect(app.model.metadataEditorDirty.value, true)
        let puts0 = fake.requestCount("PUT", "/api/archives/ARC_D1/metadata")
        app.harness.getByTestId("metadata.save").click()
        let pageSaved = app.pumpUntil({
            => fake.requestCount("PUT", "/api/archives/ARC_D1/metadata") > puts0 && !app.model.metadataEditorOpen.value
        })
        @Expect(pageSaved, true)
        let pageBody = fake.lastBody("PUT", "/api/archives/ARC_D1/metadata")
        @Expect(pageBody.contains("\"page_number\":5"), true)
        @Expect(pageBody.contains("\"entry_path\":\"第14章/page_005.avif\""), true)
        @Expect(pageBody.contains("\"title\":\"名场面：修改后\""), true)
        @Expect(pageBody.contains("\"description\":\"修改后的页面简介\""), true)
        @Expect(pageBody.contains("\"release_at\":\"2025-01-02\""), true)
        @Expect(pageBody.contains("\"order_index\":2"), true)
        @Expect(pageBody.contains("\"hidden_in_files\":true"), true)
        @Expect(app.model.toaster.count() > 0, true)
        expireToasts(app)
        app.settle()
        // 重新打开编辑器，运行元数据插件任务。
        app.harness.getByTestId("detail.edit").click()
        let reopened = app.pumpUntil({
            => app.model.metadataEditorOpen.value && app.model.metadataEditorLevel.value == 1
        })
        @Expect(reopened, true)
        scrollMetadataFieldIntoView(app, "metadata.plugin.run")
        app.settle()
        typeIntoTestId(app, "metadata.plugin.param", "12345")
        app.harness.getByTestId("metadata.plugin.run").click()
        let pluginRan = app.pumpUntil({
            => fake.requestCount("POST", "/api/metadata_plugin") >= 1 && app.model.metadataPluginPreview.value &&
                !app.model.metadataPluginRunning.value
        })
        @Expect(pluginRan, true)
        let pluginBody = fake.lastBody("POST", "/api/metadata_plugin")
        @Expect(pluginBody.contains("\"target_type\":\"archive\""), true)
        @Expect(pluginBody.contains("\"target_id\":\"ARC_D1\""), true)
        @Expect(pluginBody.contains("\"namespace\":\"ehmeta\""), true)
        @Expect(pluginBody.contains("\"param\":\"12345\""), true)
        @Expect(app.model.toaster.count() > 0, true)
        expireToasts(app)
        // 根级编辑：修改标题/简介/发布日期/标签并保存。
        scrollMetadataFieldIntoView(app, "metadata.title")
        app.settle()
        typeIntoTestId(app, "metadata.title", "新标题", replace: true)
        scrollMetadataFieldIntoView(app, "metadata.description")
        app.settle()
        typeIntoTestId(app, "metadata.description", "新简介内容", replace: true)
        scrollMetadataFieldIntoView(app, "metadata.release")
        app.settle()
        typeIntoTestId(app, "metadata.release", "2025-01-02", replace: true)
        scrollMetadataFieldIntoView(app, "metadata.tags")
        app.settle()
        typeIntoTestId(app, "metadata.tags", "artist:测试, parody:新作", replace: true)
        @Expect(app.model.metadataEditorDirty.value, true)
        let puts1 = fake.requestCount("PUT", "/api/archives/ARC_D1/metadata")
        app.harness.getByTestId("metadata.save").click()
        let rootSaved = app.pumpUntil({
            => fake.requestCount("PUT", "/api/archives/ARC_D1/metadata") > puts1 && !app.model.metadataEditorOpen.value
        })
        @Expect(rootSaved, true)
        let rootBody = fake.lastBody("PUT", "/api/archives/ARC_D1/metadata")
        @Expect(rootBody.contains("\"title\":\"新标题\""), true)
        @Expect(rootBody.contains("\"description\":\"新简介内容\""), true)
        @Expect(rootBody.contains("\"release_at\":\"2025-01-02\""), true)
        @Expect(rootBody.contains("\"tags\":[\"artist:测试\",\"parody:新作\"]"), true)
        expireToasts(app)
        app.settle()
        // 空标题校验：保存被拒绝，编辑器保持打开且不发 PUT。
        app.harness.getByTestId("detail.edit").click()
        let reopened2 = app.pumpUntil({=> app.model.metadataEditorOpen.value})
        @Expect(reopened2, true)
        scrollMetadataFieldIntoView(app, "metadata.title")
        app.settle()
        typeIntoTestId(app, "metadata.title", "", replace: true)
        @Expect(app.model.metadataTitle.value, "")
        let puts2 = fake.requestCount("PUT", "/api/archives/ARC_D1/metadata")
        let toastsBefore = app.model.toaster.count()
        app.harness.getByTestId("metadata.save").click()
        stepN(app, 4)
        @Expect(app.model.metadataEditorOpen.value, true)
        @Expect(app.model.metadataEditorSaving.value, false)
        @Expect(fake.requestCount("PUT", "/api/archives/ARC_D1/metadata"), puts2)
        @Expect(app.model.toaster.count() > toastsBefore, true)
        expireToasts(app)
        // 取消按钮关闭编辑器。
        app.harness.getByTestId("metadata.cancel").click()
        let canceled = app.pumpUntil({=> !app.model.metadataEditorOpen.value})
        @Expect(canceled, true)
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isNone(), true)
    } finally {
        app.close()
    }
}

@Test
func tankMetadataEditorSaveUpdatesTank(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "tank", token: "tok-1")
    try {
        app.model.isAdmin.value = true
        app.settle()
        app.harness.getByTestId("tank.edit").click()
        let opened = app.pumpUntil({
            => app.model.metadataEditorOpen.value && app.model.metadataEditorLevel.value == 0
        })
        @Expect(opened, true)
        @Expect(app.model.metadataTitle.value, "某个合集")
        typeIntoTestId(app, "metadata.title", "合集新标题", replace: true)
        typeIntoTestId(app, "metadata.description", "合集新简介", replace: true)
        @Expect(app.model.metadataEditorDirty.value, true)
        app.harness.getByTestId("metadata.save").click()
        let saved = app.pumpUntil({
            => fake.requestCount("PUT", "/api/tankoubons/TANK_1/metadata") >= 1 && !app.model.metadataEditorOpen.value
        })
        @Expect(saved, true)
        let body = fake.lastBody("PUT", "/api/tankoubons/TANK_1/metadata")
        @Expect(body.contains("\"title\":\"合集新标题\""), true)
        @Expect(body.contains("\"description\":\"合集新简介\""), true)
        @Expect(app.model.toaster.count() > 0, true)
    } finally {
        app.close()
    }
}

@Test
func settingsFontDropdownSelectsFontAndSystemDefault(): Unit {
    let app = AppHarness.offline(fixture: "settings")
    try {
        app.settle()
        app.harness.getByTestId("settings.nav.appearance").click()
        app.settle()
        @Expect(app.harness.queryByTestId("settings.font").isSome(), true)
        @Expect(app.model.settings.fontPath, "")
        app.harness.getByTestId("settings.font").click()
        app.settle()
        let labels = menuItemLabels(app)
        var picked = ""
        for (label in labels) {
            if (label != "系统默认" && picked.size == 0) {
                picked = label
            }
        }
        if (picked.size > 0) {
            app.harness.getAllByRoleAndLabel(SemanticsRole.MenuItem, picked)[0].click()
            let selectedFont = app.pumpUntil({=> app.model.settings.fontPath.size > 0})
            @Expect(selectedFont, true)
            expireToasts(app)
            app.settle()
            app.harness.getByTestId("settings.font").click()
            app.settle()
            app.harness.getAllByRoleAndLabel(SemanticsRole.MenuItem, "系统默认")[0].click()
            let restored = app.pumpUntil({=> app.model.settings.fontPath.size == 0})
            @Expect(restored, true)
            expireToasts(app)
        } else {
            app.harness.pressKey(Key.Escape)
            app.settle()
        }
    } finally {
        app.close()
    }
}

@Test
func uploadDrawerDownloadTaskAndUploadCompletedClearActions(): Unit {
    let app = AppHarness.offline(fixture: "library")
    try {
        app.model.settings.username = "demo_user"
        app.settle()
        app.harness.getByTestId("titlebar.userMenu").click()
        app.harness.run()
        app.harness.getByTestId("titlebar.userMenu.upload").click()
        app.settle()
        // 切换到“在线下载”标签。
        let tabs = app.harness.getByTestId("upload.tabs").bounds
        app.harness.clickAt(tabs.x + tabs.w * 0.75, tabs.y + tabs.h / 2.0)
        app.settle()
        @Expect(app.model.uploadTabIndex.value, 1)
        // 构造排队/已完成/失败三条下载任务，覆盖清理与单条移除。
        let downloads = ArrayList<DownloadTaskItem>()
        let d1 = DownloadTaskItem()
        d1.id = "d1"
        d1.url = "https://example.com/1.cbz"
        d1.status = "queued"
        let d2 = DownloadTaskItem()
        d2.id = "d2"
        d2.url = "https://example.com/2.cbz"
        d2.status = "success"
        let d3 = DownloadTaskItem()
        d3.id = "d3"
        d3.url = "https://example.com/3.cbz"
        d3.status = "error"
        d3.message = "下载失败"
        downloads.add(d1)
        downloads.add(d2)
        downloads.add(d3)
        app.model.downloadTasks.value = downloads
        stepN(app, 3)
        @Expect(app.model.downloadTasks.value.size, 3)
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.Button, "清除已完成").isSome(), true)
        // 有进行中任务：清除全部被拒绝并提示。
        let toast0 = app.model.toaster.count()
        app.harness.getByRoleAndLabel(SemanticsRole.Button, "清除全部").click()
        stepN(app, 2)
        @Expect(app.model.downloadTasks.value.size, 3)
        @Expect(app.model.toaster.count() > toast0, true)
        expireToasts(app)
        // 清除已完成只删除成功任务。
        app.harness.getByRoleAndLabel(SemanticsRole.Button, "清除已完成").click()
        stepN(app, 2)
        @Expect(app.model.downloadTasks.value.size, 2)
        @Expect(app.model.downloadTasks.value[0].id, "d1")
        @Expect(app.model.downloadTasks.value[1].id, "d3")
        // 单条移除失败任务（排队中任务无移除按钮）。
        app.harness.getByRoleAndLabel(SemanticsRole.Button, "移除").click()
        stepN(app, 2)
        @Expect(app.model.downloadTasks.value.size, 1)
        @Expect(app.model.downloadTasks.value[0].id, "d1")
        // 剩余任务成功后清除全部清空。
        let only = app.model.downloadTasks.value[0]
        only.status = "success"
        let next = ArrayList<DownloadTaskItem>()
        next.add(only)
        app.model.downloadTasks.value = next
        stepN(app, 3)
        app.harness.getByRoleAndLabel(SemanticsRole.Button, "清除全部").click()
        stepN(app, 2)
        @Expect(app.model.downloadTasks.value.size, 0)
        // 切回上传标签，构造排队/成功/失败三条上传任务。
        let tabs2 = app.harness.getByTestId("upload.tabs").bounds
        app.harness.clickAt(tabs2.x + tabs2.w * 0.25, tabs2.y + tabs2.h / 2.0)
        app.settle()
        @Expect(app.model.uploadTabIndex.value, 0)
        let uploads = ArrayList<UploadFileItem>()
        let u1 = UploadFileItem()
        u1.id = "u1"
        u1.name = "queue.cbz"
        u1.size = 1024
        u1.status = "queued"
        let u2 = UploadFileItem()
        u2.id = "u2"
        u2.name = "done.cbz"
        u2.size = 2048
        u2.status = "success"
        let u3 = UploadFileItem()
        u3.id = "u3"
        u3.name = "fail.cbz"
        u3.size = 4096
        u3.status = "error"
        u3.message = "上传失败"
        uploads.add(u1)
        uploads.add(u2)
        uploads.add(u3)
        app.model.uploadFiles.value = uploads
        stepN(app, 3)
        @Expect(app.model.uploadFiles.value.size, 3)
        let toast1 = app.model.toaster.count()
        app.harness.getByTestId("upload.clearAll").click()
        stepN(app, 2)
        @Expect(app.model.uploadFiles.value.size, 3)
        @Expect(app.model.toaster.count() > toast1, true)
        expireToasts(app)
        app.harness.getByRoleAndLabel(SemanticsRole.Button, "清除已完成").click()
        stepN(app, 2)
        @Expect(app.model.uploadFiles.value.size, 2)
        @Expect(app.model.uploadFiles.value[0].id, "u1")
        @Expect(app.model.uploadFiles.value[1].id, "u3")
        app.harness.getByRoleAndLabel(SemanticsRole.Button, "移除").click()
        stepN(app, 2)
        @Expect(app.model.uploadFiles.value.size, 1)
        @Expect(app.model.uploadFiles.value[0].id, "u1")
        let onlyUpload = app.model.uploadFiles.value[0]
        onlyUpload.status = "error"
        let nextUploads = ArrayList<UploadFileItem>()
        nextUploads.add(onlyUpload)
        app.model.uploadFiles.value = nextUploads
        stepN(app, 3)
        app.harness.getByTestId("upload.clearAll").click()
        stepN(app, 2)
        @Expect(app.model.uploadFiles.value.size, 0)
        @Expect(app.harness.queryByTestId("upload.clearAll").isNone(), true)
    } finally {
        app.close()
    }
}

@Test
func readerAutoPlayIntervalTapTurnAndWebtoonScroll(): Unit {
    let app = AppHarness.offline(fixture: "reader")
    try {
        app.settle()
        // 默认关闭点按翻页：左右热点不挂载。
        @Expect(app.harness.queryByTestId("reader.next").isNone(), true)
        @Expect(app.harness.queryByTestId("reader.prev").isNone(), true)
        let now = State<Int64>(0)
        app.model.reader.clock = {=> now.value}
        // 打开设置：启用点按翻页与自动播放，拖动间隔滑条。
        app.harness.getByTestId("reader.settings").click()
        app.settle()
        app.harness.getByTestId("reader.tapTurnPage").click()
        app.settle()
        @Expect(app.model.reader.tapTurnPage, true)
        @Expect(app.harness.getByTestId("reader.tapTurnPage").isChecked, true)
        app.harness.getByTestId("reader.autoPlay").click()
        app.settle()
        @Expect(app.model.reader.autoPlay, true)
        @Expect(app.harness.queryByTestId("reader.autoPlayInterval").isSome(), true)
        var sb = app.harness.getByTestId("reader.autoPlayInterval").bounds
        app.harness.clickAt(sb.x + sb.w * 0.98, sb.y + sb.h / 2.0)
        app.settle()
        @Expect(app.model.reader.autoPlayIntervalSec, 10)
        @Expect(app.model.settings.readerAutoPlayInterval, 10)
        sb = app.harness.getByTestId("reader.autoPlayInterval").bounds
        app.harness.clickAt(sb.x + sb.w * 0.02, sb.y + sb.h / 2.0)
        app.settle()
        @Expect(app.model.reader.autoPlayIntervalSec, 1)
        @Expect(app.model.settings.readerAutoPlayInterval, 1)
        app.harness.pressKey(Key.Escape)
        app.settle()
        @Expect(app.model.readerSettingsOpen.value, false)
        // 注入时钟推进 1 秒触发第一次自动翻页，再推进 1 秒触发第二次。
        let start = app.model.reader.displayPage
        now.value = 1000
        let turnedOnce = app.pumpUntil({=> app.model.reader.displayPage > start}, timeoutMs: 2000)
        @Expect(turnedOnce, true)
        let afterFirst = app.model.reader.displayPage
        now.value = 2000
        let turnedTwice = app.pumpUntil({=> app.model.reader.displayPage > afterFirst}, timeoutMs: 2000)
        @Expect(turnedTwice, true)
        // 关闭自动播放，避免干扰后续条漫滚动断言。
        app.harness.getByTestId("reader.settings").click()
        app.settle()
        app.harness.getByTestId("reader.autoPlay").click()
        app.settle()
        @Expect(app.model.reader.autoPlay, false)
        app.harness.pressKey(Key.Escape)
        app.settle()
        // 点按左右热点翻页。
        let beforeTap = app.model.reader.displayPage
        app.harness.getByTestId("reader.next").click()
        app.settle()
        @Expect(app.model.reader.displayPage > beforeTap, true)
        let afterNext = app.model.reader.displayPage
        app.harness.getByTestId("reader.prev").click()
        app.settle()
        @Expect(app.model.reader.displayPage < afterNext, true)
        // 循环切换到条漫模式：忽略按键翻页，滚轮驱动页码推进。
        for (_ in 0..3) {
            app.harness.getByTestId("reader.mode").click()
            app.settle()
        }
        @Expect(app.model.reader.mode.toSettingString(), "webtoon")
        @Expect(app.harness.queryByTestId("reader.next").isNone(), true)
        @Expect(app.harness.queryByTestId("reader.prev").isNone(), true)
        let startPage = app.model.reader.displayPage
        app.harness.pressKey(Key.Right)
        app.settle()
        @Expect(app.model.reader.displayPage, startPage)
        // 图片已就绪后条漫按真实宽高比重算页高（fixture 为 48x64，宽度适配后单页高于估算值），
        // 一次手势需要滚过当前页 30% 阈值才会推进页码。
        app.harness.scrollBy(0.0, -20.0, x: 720.0, y: 450.0)
        let scrolled = stepUntil(app, {=> app.model.reader.displayPage > startPage}, maxSteps: 120)
        @Expect(scrolled, true)
    } finally {
        app.close()
    }
}

// ---- 补齐：卡片浮层/批量选择/空态、书架切换、详情与合集主操作/错误重试/右键菜单 ----

@Test
func libraryCardHoverActionsSelectionBatchAndEmptyReload(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "library", token: "tok-1")
    try {
        app.settle()
        let card = app.harness.getByTestId("library.card.ARC402")
        let b = card.bounds
        app.harness.hoverAt(b.x + b.w / 2.0, b.y + b.h / 2.0)
        stepN(app, 3)
        app.settle()
        let details = app.harness.getByTestId("card.hover.details:arc:ARC402")
        let favorite = app.harness.getByTestId("card.hover.favorite:arc:ARC402")
        let select = app.harness.getByTestId("card.hover.select:arc:ARC402")
        @Expect(details.label, app.model.t("reader.viewDetails"))
        @Expect(favorite.label, app.model.t("detail.favorite"))
        @Expect(select.label, app.model.t("common.select"))
        favorite.click()
        let favDone = app.pumpUntil({=> fake.requestCount("PUT", "/api/archives/ARC402/favorite") >= 1})
        @Expect(favDone, true)
        expireToasts(app)
        app.harness.getByTestId("library.card.ARC402").hover()
        stepN(app, 3)
        app.settle()
        @Expect(app.harness.getByTestId("card.hover.favorite:arc:ARC402").label,
            app.model.t("detail.unfavorite"))
        // 多选入口进入选择模式并选中本卡；选择模式下点卡片切换选中。
        app.harness.getByTestId("card.hover.select:arc:ARC402").click()
        stepN(app, 2)
        @Expect(app.model.selectionMode.value, true)
        @Expect(app.model.isSelected("ARC402"), true)
        @Expect(app.harness.queryByLabel("已选 1 项").isSome(), true)
        app.harness.getByTestId("library.card.ARC403").click()
        stepN(app, 2)
        @Expect(app.model.selectedCount(), 2)
        app.harness.getByTestId("library.card.ARC403").click()
        stepN(app, 2)
        @Expect(app.model.selectedCount(), 1)
        @Expect(app.model.isSelected("ARC403"), false)
        // 加入合集打开对话框，取消后保留选择态。
        app.harness.getByRoleAndLabel(SemanticsRole.Button, "加入合集").click()
        let dialogOpened = app.pumpUntil({
            => app.harness.queryByRole(SemanticsRole.Dialog).isSome() &&
                app.harness.queryByLabel(app.model.t("dialog.addToCollection")).isSome()
        })
        @Expect(dialogOpened, true)
        @Expect(clickModalButton(app, app.model.t("common.cancel")), true)
        @Expect(app.pumpUntil({=> app.harness.queryByRole(SemanticsRole.Dialog).isNone()}), true)
        @Expect(app.model.selectionMode.value, true)
        // 点「退出」清除选择。
        app.harness.getByRoleAndLabel(SemanticsRole.Button, "退出").click()
        stepN(app, 2)
        @Expect(app.model.selectionMode.value, false)
        @Expect(app.model.selectedCount(), 0)
        // 再从另一张卡的多选入口进入选择态，做批量收藏/取消收藏/删除。
        let card4 = app.harness.getByTestId("library.card.ARC405")
        let b4 = card4.bounds
        app.harness.hoverAt(b4.x + b4.w / 2.0, b4.y + b4.h / 2.0)
        stepN(app, 3)
        app.settle()
        app.harness.getByTestId("card.hover.select:arc:ARC405").click()
        stepN(app, 2)
        @Expect(app.model.selectionMode.value, true)
        @Expect(app.model.isSelected("ARC405"), true)
        // 批量取消收藏/收藏（完成后刷新书库但保留选择栏）。
        app.harness.getByRoleAndLabel(SemanticsRole.Button, "取消收藏").click()
        let unfavDone = app.pumpUntil({
            => fake.requestCount("DELETE", "/api/archives/ARC405/favorite") >= 1 && app.model.toaster.count() > 0
        })
        @Expect(unfavDone, true)
        expireToasts(app)
        app.harness.getByRoleAndLabel(SemanticsRole.Button, "收藏").click()
        let favBatchDone = app.pumpUntil({
            => fake.requestCount("PUT", "/api/archives/ARC405/favorite") >= 1 && app.model.toaster.count() > 0
        })
        @Expect(favBatchDone, true)
        expireToasts(app)
        // 批量删除走二次确认并退出选择。
        app.harness.getByRoleAndLabel(SemanticsRole.Button, "删除").click()
        @Expect(clickConfirmModal(app, app.model.t("library.delete")), true)
        let delDone = app.pumpUntil({
            => hasRequestPath(fake, "DELETE", ["/api/archives/ARC405"]) && !app.model.selectionMode.value &&
                app.model.toaster.count() > 0
        })
        @Expect(delDone, true)
        expireToasts(app)
        // 空搜索态点“重新加载”重新请求。
        app.model.query.filter = "zzz"
        app.model.searchText.value = "zzz"
        app.model.items.value = SearchItemView.empty(queryKey: "empty", language: "")
        app.model.recordsTotal.value = 0
        app.model.loading.value = false
        app.settle()
        @Expect(app.harness.queryByTestId("library.empty.reload").isSome(), true)
        @Expect(app.harness.getByTestId("library.empty.reload").isEnabled, true)
        let beforeReload = fake.requestCount("GET", "/api/search")
        app.harness.getByTestId("library.empty.reload").click()
        let reloaded = app.pumpUntil({
            => fake.requestCount("GET", "/api/search") > beforeReload && !app.model.loading.value
        })
        @Expect(reloaded, true)
    } finally {
        app.close()
    }
}

@Test
func shelfToolbarTabsNewOnlyAndHistoryCardNavigation(): Unit {
    let app = AppHarness.offline(fixture: "shelf")
    try {
        app.settle()
        clickSegment(app, "shelf.tabs", 1, 2)
        @Expect(app.model.shelfTab.value, 1)
        @Expect(app.harness.queryByTestId("library.card.ARC800").isSome(), true)
        clickSegment(app, "shelf.tabs", 0, 2)
        @Expect(app.model.shelfTab.value, 0)
        // 快捷筛选「新入库」。
        app.harness.getByTestId("shelf.nav.newOnly").click()
        app.settle()
        @Expect(app.model.shelfFilter.value, 3)
        @Expect(app.harness.queryByTestId("library.card.ARC701").isSome(), true)
        @Expect(app.harness.queryByTestId("library.card.ARC700").isNone(), true)
        // 叠加搜索词制造无匹配空态。
        enterText(app, "library.search", "zzz")
        app.settle()
        @Expect(app.harness.queryByLabel(app.model.t("shelf.noMatch")).isSome(), true)
        @Expect(app.harness.queryByLabel(app.model.t("shelf.adjustFilter")).isSome(), true)
        // 清空筛选与搜索，切历史并改排序。
        app.harness.getByTestId("shelf.nav.newOnly").click()
        app.harness.getByTestId("library.search").click()
        app.harness.run()
        app.harness.pressKey(Key.Letter(65), ctrl: true)
        app.harness.run()
        app.harness.pressKey(Key.Backspace)
        app.harness.run()
        app.settle()
        @Expect(app.model.shelfSearchText.value, "")
        app.harness.getByTestId("shelf.nav.history").click()
        app.settle()
        @Expect(app.model.shelfTab.value, 1)
        app.harness.getByTestId("shelf.sort").click()
        let expanded = app.pumpUntil({
            => match (app.harness.queryByTestId("shelf.sort")) {
                case Some(s) => s.isExpanded
                case None => false
            }
        })
        @Expect(expanded, true)
        app.harness.getByRoleAndLabel(SemanticsRole.MenuItem, app.model.t("library.sort.title")).click()
        app.settle()
        @Expect(app.model.shelfHistorySortIndex.value, 1)
        // 点击历史卡片标题区进入详情（封面区可能被失败重试层覆盖）。
        let histCard = app.harness.getByTestId("library.card.ARC800")
        let hb = histCard.bounds
        app.harness.clickAt(hb.x + hb.w / 2.0, hb.y + hb.h - 12.0)
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Detail("ARC800")), true)
    } finally {
        app.close()
    }
}

@Test
func detailPrimaryPreviewModesAndLoadRetry(): Unit {
    let app = AppHarness.offline(fixture: "detail")
    try {
        app.settle()
        // 页面预览：切到列表态并点页进入阅读器。
        app.harness.getByTestId("pv-seg:1").click()
        app.settle()
        @Expect(app.model.pageViewIndex.value, 1)
        @Expect(app.harness.queryByTestId("page.row.1").isSome(), true)
        app.harness.getByTestId("page.row.5").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Reader("ARC_D1", 5)), true)
        // 重新种入详情页数据后再测树态。
        seedArchiveDetail(app.model)
        app.settle()
        app.harness.getByTestId("pv-seg:2").click()
        app.settle()
        @Expect(app.model.pageViewIndex.value, 2)
        app.harness.getByTestId("page.row.1").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Reader("ARC_D1", 1)), true)
        // 重新种入详情后点 hero 主按钮开始/继续阅读。
        seedArchiveDetail(app.model)
        app.settle()
        let primary = app.harness.getByTestId("detail.primary")
        @Expect(primary.label, app.model.t("detail.continueReading").replace("{page}", "15"))
        primary.click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Reader("ARC_D1", 15)), true)
    } finally {
        app.close()
    }
    // 元数据加载失败面板的“重试”重新拉取并恢复。
    let fake = UiFake()
    let retryApp = AppHarness.withServer({req => fake.handle(req)}, fixture: "detail", token: "tok-1")
    try {
        retryApp.settle()
        retryApp.model.meta.value = None
        retryApp.model.detailLoadState.value = "error"
        retryApp.model.detailLoadError.value = "boom"
        retryApp.settle()
        @Expect(retryApp.harness.queryByLabel("boom").isSome(), true)
        retryApp.harness.getByTestId("detail.load.retry").click()
        let recovered = retryApp.pumpUntil({
            => retryApp.model.detailLoadState.value == "ready" && retryApp.model.meta.value.isSome()
        })
        @Expect(recovered, true)
        @Expect(retryApp.harness.queryByTestId("detail.primary").isSome(), true)
    } finally {
        retryApp.close()
    }
}

@Test
func tankPrimaryEmptyRetryMembersAndContextMenus(): Unit {
    let app = AppHarness.offline(fixture: "tank")
    try {
        app.settle()
        // 合集 hero 主按钮打开“添加档案”对话框。
        let primary = app.harness.getByTestId("detail.primary")
        @Expect(primary.label, "添加档案")
        primary.click()
        let opened = app.pumpUntil({
            => app.harness.queryByRole(SemanticsRole.Dialog).isSome() &&
                app.harness.queryByLabel(app.model.t("dialog.addArchives")).isSome()
        })
        @Expect(opened, true)
        @Expect(clickModalButton(app, app.model.t("common.cancel")), true)
        @Expect(app.pumpUntil({=> app.harness.queryByRole(SemanticsRole.Dialog).isNone()}), true)
        // 网格态多选入口进入选择模式并点选/取消成员。
        let member = app.harness.getByTestId("library.card.ARC_M0")
        let mb = member.bounds
        app.harness.hoverAt(mb.x + mb.w / 2.0, mb.y + mb.h / 2.0)
        stepN(app, 3)
        app.settle()
        @Expect(app.harness.getByTestId("card.hover.select:arc:ARC_M0").label, app.model.t("common.select"))
        app.harness.getByTestId("card.hover.select:arc:ARC_M0").click()
        stepN(app, 2)
        @Expect(app.model.selectionMode.value, true)
        @Expect(app.model.isSelected("ARC_M0"), true)
        @Expect(app.harness.queryByTestId("member.select.ARC_M1").isSome(), true)
        app.harness.getByTestId("member.select.ARC_M1").click()
        stepN(app, 2)
        @Expect(app.model.selectedCount(), 2)
        app.harness.getByTestId("member.select.ARC_M1").click()
        stepN(app, 2)
        @Expect(app.model.selectedCount(), 1)
        scrollTestIdIntoView(app, "tank.batch.favorite")
        app.harness.getByRoleAndLabel(SemanticsRole.Button, app.model.t("detail.exit")).click()
        stepN(app, 2)
        @Expect(app.model.selectionMode.value, false)
        // 切到列表态，行卡片点击打开详情。
        scrollRowIntoViewTop(app, "mb-seg:1")
        app.harness.getByTestId("mb-seg:1").click()
        app.settle()
        @Expect(app.model.tankMemberViewIndex.value, 1)
        scrollRowIntoViewTop(app, "member.row.ARC_M0")
        @Expect(app.harness.queryByTestId("member.row.ARC_M0").isSome(), true)
        app.harness.getByTestId("member.row.ARC_M0").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Detail("ARC_M0")), true)
        // 返回合集，右键成员卡片打开上下文菜单并选“打开详情”。
        app.harness.pressKey(Key.Escape)
        app.settle()
        app.model.page.value = Page.Tank("TANK_1")
        app.model.meta.value = None
        app.model.detailLoadState.value = "idle"
        app.model.tankMembersState.value = "ready"
        seedTankDetail(app.model)
        app.settle()
        scrollRowIntoViewTop(app, "member.row.ARC_M0")
        let row = app.harness.getByTestId("member.row.ARC_M0")
        let rb = row.bounds
        app.harness.rightClickAt(rb.x + rb.w / 2.0, rb.y + rb.h / 2.0)
        app.settle()
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.MenuItem, "标为已读").isSome(), true)
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.MenuItem, "从合集移除").isSome(), true)
        app.harness.pressKey(Key.Escape)
        app.settle()
        @Expect(app.harness.queryByRole(SemanticsRole.MenuItem).isNone(), true)
        app.harness.rightClickAt(rb.x + rb.w / 2.0, rb.y + rb.h / 2.0)
        app.settle()
        app.harness.getByRoleAndLabel(SemanticsRole.MenuItem, "打开详情").click()
        app.settle()
        @Expect(pageEquals(app.model.page.value, Page.Detail("ARC_M0")), true)
    } finally {
        app.close()
    }
    // 合集/成员加载失败重试与空成员“添加档案”。
    let fake = UiFake()
    let retryApp = AppHarness.withServer({req => fake.handle(req)}, fixture: "tank", token: "tok-1")
    try {
        retryApp.settle()
        retryApp.model.tank.value = None
        retryApp.model.tankLoadState.value = "error"
        retryApp.model.tankLoadError.value = "tank boom"
        retryApp.settle()
        @Expect(retryApp.harness.queryByLabel("tank boom").isSome(), true)
        retryApp.harness.getByTestId("detail.load.retry").click()
        let tankOk = retryApp.pumpUntil({
            => retryApp.model.tankLoadState.value == "ready" && retryApp.model.tank.value.isSome()
        })
        @Expect(tankOk, true)
        // 成员加载失败重试。
        retryApp.model.tankMembersState.value = "error"
        retryApp.model.tankMembersError.value = "members boom"
        retryApp.settle()
        @Expect(retryApp.harness.queryByTestId("tank.members.retry").isSome(), true)
        retryApp.harness.getByTestId("tank.members.retry").click()
        let membersOk = retryApp.pumpUntil({
            => retryApp.model.tankMembersState.value == "ready" && retryApp.model.tankMembers.value.size > 0
        })
        @Expect(membersOk, true)
        // 空成员引导与“添加档案”按钮。
        retryApp.model.tankMembers.value = SearchItemView.empty(queryKey: "empty-members", language: "en")
        retryApp.model.tankMembersState.value = "ready"
        retryApp.settle()
        @Expect(retryApp.harness.queryByTestId("tank.empty.add").isSome(), true)
        retryApp.harness.getByTestId("tank.empty.add").click()
        let addOpen = retryApp.pumpUntil({
            => retryApp.harness.queryByRole(SemanticsRole.Dialog).isSome() &&
                retryApp.harness.queryByLabel(retryApp.model.t("dialog.addArchives")).isSome()
        })
        @Expect(addOpen, true)
    } finally {
        retryApp.close()
    }
}

// ---- 交互补齐：登录/标题栏/设置/元数据 ----

@Test
func loginPasswordRevealConnectionFailuresAndServerSwitch(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "login", serverUsername: "alice")
    try {
        app.settle()
        let url = match (app.server) {
            case Some(s) => s.url("")
            case None => ""
        }
        let firstId = app.model.selectedServerId.value
        @Expect(firstId.size > 0, true)
        let second = app.model.settings.upsertServer("", "Second Server", url)
        second.username = "bob"
        app.model.serversVersion.value = app.model.serversVersion.value + 1
        app.settle()
        // 密码明文/掩码切换（trailing 眼睛热区，不进焦不改值）。
        enterText(app, "login.username", "alice")
        enterText(app, "login.password", "secret")
        @Expect(app.harness.getByTestId("login.password").value, "••••")
        let pb = app.harness.getByTestId("login.password").bounds
        app.harness.clickAt(pb.x + pb.w - 12.0, pb.y + pb.h / 2.0)
        stepN(app, 2)
        @Expect(app.harness.getByTestId("login.password").value, "secret")
        let pb2 = app.harness.getByTestId("login.password").bounds
        app.harness.clickAt(pb2.x + pb2.w - 12.0, pb2.y + pb2.h / 2.0)
        stepN(app, 2)
        @Expect(app.harness.getByTestId("login.password").value, "••••")
        // 添加服务器弹窗：空地址校验 + /api/info 失败时的连接测试失败反馈。
        fake.infoFail = true
        app.harness.getByTestId("login.addServer").click()
        stepN(app, 2)
        @Expect(app.model.serverModalOpen.value, true)
        app.harness.getByTestId("server.test").click()
        stepN(app, 2)
        @Expect(app.model.testConnResult.value, "请输入服务器地址")
        @Expect(app.harness.queryByLabel("请输入服务器地址").isSome(), true)
        enterText(app, "server.name", "Third Server")
        enterText(app, "server.url", url)
        app.harness.getByTestId("server.test").click()
        stepN(app, 2)
        @Expect(app.model.testConnResult.value, "testing")
        let testFailed = app.pumpUntil({
            => app.model.testConnResult.value.size > 0 && app.model.testConnResult.value != "testing" &&
                app.model.testConnResult.value != "ok"
        })
        @Expect(testFailed, true)
        @Expect(app.harness.queryByLabel(app.model.testConnResult.value).isSome(), true)
        app.harness.getByTestId("server.cancel").click()
        let modalClosed = app.pumpUntil(
            {=> app.model.serverModalOpen.value == false && app.harness.queryByRole(SemanticsRole.Dialog).isNone()})
        @Expect(modalClosed, true)
        // 登录在 info 探测失败时保持登录页并展示内联错误条。
        app.harness.getByTestId("login.submit").click()
        let loginFailed = app.pumpUntil({=> !app.model.loading.value && app.model.loginError.value.size > 0})
        @Expect(loginFailed, true)
        @Expect(pageEquals(app.model.page.value, Page.Login), true)
        @Expect(app.model.api.isNone(), true)
        @Expect(app.harness.queryByLabel(app.model.loginError.value).isSome(), true)
        // 服务器卡片切换：账号表单按服务器档案初始化（切服重建，不串用未提交输入）。
        app.harness.getByTestId("login.server.${second.id}").click()
        stepN(app, 2)
        @Expect(app.model.selectedServerId.value, second.id)
        @Expect(app.harness.getByTestId("login.username").value, "bob")
        @Expect(app.harness.getByTestId("login.password").value, "")
        app.harness.getByTestId("login.server.${firstId}").click()
        stepN(app, 2)
        @Expect(app.model.selectedServerId.value, firstId)
        @Expect(app.harness.getByTestId("login.username").value, "alice")
        // 服务恢复后重试登录成功进入书库。
        fake.infoFail = false
        app.harness.getByTestId("login.submit").click()
        let ok = app.pumpUntil({=> pageEquals(app.model.page.value, Page.Library)})
        @Expect(ok, true)
        @Expect(selectedToken(app.model), "tok-1")
        @Expect(app.model.settings.activeServerId, firstId)
    } finally {
        app.close()
    }
}

@Test
func titlebarSearchKeysAndUserMenuKeyboardServerSwitch(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "library", token: "tok-1",
        serverUsername: "alice")
    try {
        app.model.settings.username = "alice"
        let url = match (app.server) {
            case Some(s) => s.url("")
            case None => ""
        }
        let firstId = app.model.settings.servers.at(0).id
        let second = app.model.settings.upsertServer("", "Second Server", url)
        second.username = "alice"
        second.token = "tok-2"
        app.model.serversVersion.value = app.model.serversVersion.value + 1
        app.settle()
        // 「/」快捷键聚焦顶栏搜索框且不把斜杠写进内容。
        let focusIdle = app.harness.uiSession().focusId
        @Expect(focusIdle, "")
        app.harness.pressKey(Key.RawScancode(56))
        app.harness.typeText("/")
        app.harness.run()
        let focusSlash = app.harness.uiSession().focusId
        @Expect(focusSlash, "titlebar-search")
        @Expect(app.model.searchText.value, "")
        @Expect(app.harness.getByTestId("library.search").isFocused, true)
        // Enter 提交搜索条件。
        app.harness.typeText("abc")
        app.harness.run()
        @Expect(app.model.searchText.value, "abc")
        app.harness.pressKey(Key.Enter)
        app.harness.run()
        @Expect(app.model.query.filter, "abc")
        // Esc 失焦；再次聚焦后斜杠作为普通字符输入。
        app.harness.pressKey(Key.Escape)
        app.harness.run()
        let focusAfterEsc = app.harness.uiSession().focusId
        @Expect(focusAfterEsc, "")
        app.harness.getByTestId("library.search").click()
        app.harness.run()
        let focusClick = app.harness.uiSession().focusId
        @Expect(focusClick, "titlebar-search")
        app.harness.pressKey(Key.RawScancode(56))
        app.harness.typeText("/")
        app.harness.run()
        @Expect(app.model.searchText.value, "abc/")
        // 自动补全浮层存在时首次 Esc 先关闭建议，再按一次才让搜索框失焦。
        app.harness.pressKey(Key.Escape)
        app.harness.run()
        app.harness.pressKey(Key.Escape)
        app.harness.run()
        let focusAfterSecondEsc = app.harness.uiSession().focusId
        @Expect(focusAfterSecondEsc, "")
        // 用户菜单键盘：Down×3 到「切换服务器」，Right 展开子菜单并跳过当前服务器。
        app.harness.getByTestId("titlebar.userMenu").click()
        app.harness.run()
        @Expect(app.harness.queryByTestId("titlebar.userMenu.upload").isSome(), true)
        app.harness.pressKey(Key.Down)
        app.harness.run()
        app.harness.pressKey(Key.Down)
        app.harness.run()
        app.harness.pressKey(Key.Down)
        app.harness.run()
        app.harness.pressKey(Key.Right)
        app.harness.run()
        @Expect(app.harness.queryByTestId("titlebar.userMenu.server.${second.id}").isSome(), true)
        @Expect(app.harness.getByTestId("titlebar.userMenu.server.${second.id}").isSelected, false)
        @Expect(app.harness.getByTestId("titlebar.userMenu.server.${firstId}").isSelected, true)
        app.harness.pressKey(Key.Down)
        app.harness.run()
        app.harness.pressKey(Key.Up)
        app.harness.run()
        app.harness.pressKey(Key.Left)
        app.harness.run()
        @Expect(app.harness.queryByTestId("titlebar.userMenu.server.${second.id}").isNone(), true)
        @Expect(app.harness.queryByTestId("titlebar.userMenu.upload").isSome(), true)
        // 重新展开并用 Enter 切换到第二台服务器（带已存会话，静默恢复进书库）。
        app.harness.pressKey(Key.Right)
        app.harness.run()
        @Expect(app.harness.queryByTestId("titlebar.userMenu.server.${second.id}").isSome(), true)
        app.harness.pressKey(Key.Enter)
        let switched = app.pumpUntil({
            => app.model.settings.activeServerId == second.id && pageEquals(app.model.page.value, Page.Library)
        })
        @Expect(switched, true)
        @Expect(app.model.selectedServerId.value, second.id)
        @Expect(hasRequestPath(fake, "GET", ["/api/auth/me"]), true)
        // 鼠标路径：用户菜单 → 切换服务器 → 第一台服务器切回。
        app.harness.getByTestId("titlebar.userMenu").click()
        app.settle()
        app.harness.getByTestId("titlebar.userMenu.switchServer").click()
        app.settle()
        @Expect(app.harness.queryByTestId("titlebar.userMenu.server.${firstId}").isSome(), true)
        app.harness.getByTestId("titlebar.userMenu.server.${firstId}").click()
        let back = app.pumpUntil({
            => app.model.settings.activeServerId == firstId && pageEquals(app.model.page.value, Page.Library)
        })
        @Expect(back, true)
        @Expect(app.model.selectedServerId.value, firstId)
        // Esc 关闭用户菜单；点击外部关闭。
        app.harness.getByTestId("titlebar.userMenu").click()
        app.settle()
        @Expect(app.harness.queryByTestId("titlebar.userMenu.upload").isSome(), true)
        app.harness.pressKey(Key.Escape)
        app.settle()
        @Expect(app.harness.queryByTestId("titlebar.userMenu.upload").isNone(), true)
        app.harness.getByTestId("titlebar.userMenu").click()
        app.settle()
        app.harness.clickAt(700.0, 500.0)
        app.settle()
        @Expect(app.harness.queryByTestId("titlebar.userMenu.upload").isNone(), true)
    } finally {
        app.close()
    }
}

@Test
func settingsRemainingCancelValidationAndPlaceholders(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "settings", token: "tok-1")
    try {
        app.settle()
        let _ = app.pumpUntil({=> false}, timeoutMs: 60)
        // 「关于」三处占位交互：各弹一次 toast，不发请求。
        app.harness.getByTestId("settings.nav.about").click()
        app.settle()
        for (id in ["settings.about.project", "settings.about.licenses", "settings.about.checkUpdates"]) {
            scrollTestIdIntoView(app, id)
            let before = fake.pathUris().size
            app.harness.getByTestId(id).click()
            let toasted = app.pumpUntil({=> app.model.toaster.count() > 0})
            @Expect(toasted, true)
            @Expect(fake.pathUris().size, before)
            expireToasts(app)
        }
        // 账户安全：空凭据/短密码守卫，TOTP 关闭与撤销其他设备确认取消。
        app.harness.getByTestId("settings.nav.security").click()
        let loaded = app.pumpUntil({
            => app.model.sessions.value.size == 2 && app.model.apiTokens.value.size == 1 &&
                app.model.passkeys.value.size == 1 && app.model.sessions.value[0].id == 11 && totpEnabledFlag(app)
        })
        @Expect(loaded, true)
        let pwPosts = fake.requestCount("POST", "/api/auth/password")
        let namePosts = fake.requestCount("POST", "/api/auth/username")
        typeIntoLabel(app, "用户名", "", replace: true)
        @Expect(app.harness.getByRoleAndLabel(SemanticsRole.TextField, "用户名").value, "")
        app.harness.getByTestId("settings.auth.saveCred").click()
        stepN(app, 4)
        @Expect(fake.requestCount("POST", "/api/auth/password"), pwPosts)
        @Expect(fake.requestCount("POST", "/api/auth/username"), namePosts)
        typeIntoLabel(app, "新密码", "123")
        app.harness.getByTestId("settings.auth.saveCred").click()
        stepN(app, 4)
        @Expect(fake.requestCount("POST", "/api/auth/password"), pwPosts)
        @Expect(fake.requestCount("POST", "/api/auth/username"), namePosts)
        @Expect(app.harness.getByRoleAndLabel(SemanticsRole.TextField, "新密码").value, "••••")
        scrollTestIdIntoView(app, "settings.auth.totp.disable")
        app.harness.getByTestId("settings.auth.totp.disable").click()
        @Expect(app.pumpUntil({=> app.harness.queryByRoleAndLabel(SemanticsRole.Label, "关闭双重验证？").isSome()}), true)
        @Expect(clickConfirmModal(app, "取消"), true)
        app.settle()
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isNone(), true)
        @Expect(totpEnabledFlag(app), true)
        @Expect(fake.requestCount("DELETE", "/api/auth/totp") == 0, true)
        scrollTestIdIntoView(app, "settings.auth.sessions.revokeOthers")
        app.harness.getByTestId("settings.auth.sessions.revokeOthers").click()
        stepN(app, 6)
        @Expect(clickModalButton(app, "取消"), true)
        app.settle()
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isNone(), true)
        @Expect(fake.requestCount("POST", "/api/auth/sessions/revoke-others") == 0, true)
        scrollTestIdIntoView(app, "settings.auth.token.name")
        app.harness.getByTestId("settings.auth.token.create").click()
        stepN(app, 4)
        @Expect(fake.requestCount("POST", "/api/auth/tokens") == 0, true)
        // 用户管理：自身行操作禁用；空用户名不创建；重置密码取消/短密码不提交；删除确认取消。
        app.model.settings.username = "alice"
        app.settle()
        app.harness.getByTestId("settings.nav.users").click()
        stepN(app, 4)
        let usersLoaded = app.pumpUntil({
            => app.model.adminUsers.value.size == 2 && app.model.adminUsers.value[0].username == "alice"
        })
        @Expect(usersLoaded, true)
        app.settle()
        @Expect(app.harness.getByTestId("settings.users.reset.1").isEnabled, false)
        @Expect(app.harness.getByTestId("settings.users.role.1").isEnabled, false)
        @Expect(app.harness.getByTestId("settings.users.delete.1").isEnabled, false)
        let userPosts = fake.requestCount("POST", "/api/auth/admin/users")
        app.harness.getByTestId("settings.users.create").click()
        stepN(app, 4)
        @Expect(fake.requestCount("POST", "/api/auth/admin/users"), userPosts)
        scrollTestIdIntoView(app, "settings.users.reset.2")
        let resetPosts = fake.requestCount("POST", "/api/auth/admin/users/2/reset-password")
        app.harness.getByTestId("settings.users.reset.2").click()
        let resetOpen = app.pumpUntil({=> app.harness.queryByRole(SemanticsRole.Dialog).isSome()})
        @Expect(resetOpen, true)
        @Expect(clickModalButton(app, "取消"), true)
        app.settle()
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isNone(), true)
        app.harness.getByTestId("settings.users.reset.2").click()
        let resetOpen2 = app.pumpUntil({=> app.harness.queryByRole(SemanticsRole.Dialog).isSome()})
        @Expect(resetOpen2, true)
        typeIntoLabel(app, "新密码", "123")
        app.harness.getByTestId("settings.users.resetConfirm").click()
        stepN(app, 4)
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isSome(), true)
        @Expect(fake.requestCount("POST", "/api/auth/admin/users/2/reset-password"), resetPosts)
        @Expect(clickModalButton(app, "取消"), true)
        app.settle()
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isNone(), true)
        scrollTestIdIntoView(app, "settings.users.delete.2")
        let deletes = fake.requestCount("DELETE", "/api/auth/admin/users/2")
        app.harness.getByTestId("settings.users.delete.2").click()
        stepN(app, 6)
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isSome(), true)
        @Expect(clickModalButton(app, "取消"), true)
        app.settle()
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isNone(), true)
        @Expect(fake.requestCount("DELETE", "/api/auth/admin/users/2"), deletes)
    } finally {
        app.close()
    }
}

@Test
func metadataAssetsHoverPlaceholdersCloseAndBreadcrumbBack(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "detail", token: "tok-1", width: 1600)
    try {
        app.model.isAdmin.value = true
        app.settle()
        app.harness.getByTestId("detail.edit").click()
        let opened = app.pumpUntil({
            => app.model.metadataEditorOpen.value && app.model.plugins.value.size == 3
        })
        @Expect(opened, true)
        // 资产热区常驻语义；悬停前不发布操作钮，悬停后按槽位发布并支持占位点击。
        @Expect(app.harness.getByTestId("metadata.assetSlot.0").label, "横幅背景")
        @Expect(app.harness.getByTestId("metadata.assetSlot.1").label, "封面")
        @Expect(app.harness.getByTestId("metadata.assetSlot.2").label, "标志")
        @Expect(app.harness.queryByTestId("metadata.asset.0.0").isNone(), true)
        app.harness.getByTestId("metadata.assetSlot.0").hover()
        stepN(app, 3)
        @Expect(app.harness.getByTestId("metadata.asset.0.0").label, "上传资产")
        @Expect(app.harness.getByTestId("metadata.asset.0.1").label, "从页面选择横幅")
        @Expect(app.harness.getByTestId("metadata.asset.0.2").label, "清除资产")
        app.harness.getByTestId("metadata.asset.0.1").click()
        let pickerOpen = app.pumpUntil({
            => app.model.metadataBackdropPickerOpen.value &&
                app.harness.queryByRoleAndLabel(SemanticsRole.Label, "从页面选择横幅").isSome()
        })
        @Expect(pickerOpen, true)
        @Expect(fake.requestCount("PUT", "/api/archives") == 0, true)
        app.harness.getByTestId("metadata.backdrop.cancel").click()
        @Expect(app.pumpUntil({=> !app.model.metadataBackdropPickerOpen.value}), true)
        app.harness.getByTestId("metadata.assetSlot.1").hover()
        stepN(app, 3)
        @Expect(app.harness.queryByTestId("metadata.asset.0.0").isNone(), true)
        @Expect(app.harness.getByTestId("metadata.asset.1.0").label, "上传资产")
        @Expect(app.harness.getByTestId("metadata.asset.1.1").label, "清除资产")
        app.harness.getByTestId("metadata.asset.1.1").click()
        stepN(app, 2)
        @Expect(app.model.metadataCoverAssetId.value, 0)
        @Expect(app.model.metadataEditorDirty.value, true)
        app.harness.hoverAt(800.0, 420.0)
        stepN(app, 3)
        @Expect(app.harness.queryByTestId("metadata.asset.1.0").isNone(), true)
        // 侧栏不再暴露无后端实现的占位「+」按钮。
        @Expect(app.harness.queryByTestId("metadata.side.add").isNone(), true)
        @Expect(fake.requestCount("POST", "/api/metadata_plugin") == 0, true)
        // 进入页级编辑：缩略图/附件占位，不触发保存或插件请求。
        app.harness.getByTestId("metadata.page.0").click()
        stepN(app, 2)
        @Expect(app.model.metadataEditorLevel.value, 2)
        let crumb0Label = app.harness.getByTestId("metadata-crumbs:crumb:0").label
        @Expect(crumb0Label.contains("档案 ·"), true)
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.Button, crumb0Label).isSome(), true)
        @Expect(app.harness.getByTestId("metadata-crumbs:crumb:1").label, "P.1")
        @Expect(app.harness.getByTestId("metadata-crumbs:crumb:1").isSelected, true)
        app.harness.getByTestId("metadata.thumb.replace").click()
        stepN(app, 2)
        @Expect(app.model.assetUploadDialog.value.isSome(), true)
        @Expect(app.model.metadataAssetUploading.value, false)
        scrollMetadataFieldIntoView(app, "metadata.attachments.add")
        app.harness.getByTestId("metadata.attachments.add").click()
        stepN(app, 2)
        @Expect(app.model.assetUploadDialog.value.isSome(), true)
        @Expect(fake.requestCount("PUT", "/api/archives") == 0, true)
        // 修改标题后点面包屑返回档案级：草稿重置且脏标记清除。
        scrollMetadataFieldIntoView(app, "metadata.title")
        typeIntoTestId(app, "metadata.title", "临时页标题", replace: true)
        @Expect(app.model.metadataEditorDirty.value, true)
        app.harness.getByTestId("metadata-crumbs:crumb:0").click()
        stepN(app, 2)
        @Expect(app.model.metadataEditorLevel.value, 1)
        @Expect(app.model.metadataEditorDirty.value, false)
        @Expect(app.model.metadataTitle.value.contains("とても長い"), true)
        @Expect(app.harness.getByTestId("metadata-crumbs:crumb:0").isSelected, true)
        @Expect(app.harness.queryByTestId("metadata-crumbs:crumb:1").isNone(), true)
        // 关闭按钮与 Esc 关闭均可退出编辑器。
        app.harness.getByTestId("metadata.close").click()
        let closed = app.pumpUntil({=> !app.model.metadataEditorOpen.value})
        @Expect(closed, true)
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isNone(), true)
        app.harness.getByTestId("detail.edit").click()
        let reopened = app.pumpUntil({=> app.model.metadataEditorOpen.value})
        @Expect(reopened, true)
        app.harness.pressKey(Key.Escape)
        let dismissed = app.pumpUntil({=> !app.model.metadataEditorOpen.value})
        @Expect(dismissed, true)
        @Expect(app.harness.queryByRole(SemanticsRole.Dialog).isNone(), true)
    } finally {
        app.close()
    }
}

@Test
func metadataPluginSelectSecondTankSideDrillAndSaveFailure(): Unit {
    let fake = UiFake()
    fake.hdoujinEnabled = true
    fake.metadataPutFail = true
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "tank", token: "tok-1")
    try {
        app.model.isAdmin.value = true
        app.settle()
        app.harness.getByTestId("tank.edit").click()
        let opened = app.pumpUntil({
            => app.model.metadataEditorOpen.value && app.model.metadataEditorLevel.value == 0 &&
                app.model.plugins.value.size == 3
        })
        @Expect(opened, true)
        @Expect(app.harness.getByTestId("metadata-crumbs:crumb:0").label, "合集 · 某个合集")
        @Expect(app.harness.getByTestId("metadata-crumbs:crumb:0").isSelected, true)
        @Expect(app.harness.queryByRoleAndLabel(SemanticsRole.Button, "合集 · 某个合集").isNone(), true)
        // 插件下拉：选择第二个元数据插件并运行任务，请求体带目标与参数。
        scrollMetadataFieldIntoView(app, "metadata.plugin")
        app.settle()
        app.harness.getByTestId("metadata.plugin").click()
        let popup = app.pumpUntil({=> app.harness.queryByTestId("metadata.plugin.item.1").isSome()})
        @Expect(popup, true)
        @Expect(app.harness.getByTestId("metadata.plugin.item.0").label, "EhMeta")
        @Expect(app.harness.getByTestId("metadata.plugin.item.0").isSelected, true)
        @Expect(app.harness.getByTestId("metadata.plugin.item.1").label, "Hdoujin")
        app.harness.getByTestId("metadata.plugin.item.1").click()
        let closed = app.pumpUntil({=> app.harness.queryByTestId("metadata.plugin.item.0").isNone()})
        @Expect(closed, true)
        @Expect(app.harness.getByTestId("metadata.plugin").value, "Hdoujin")
        scrollMetadataFieldIntoView(app, "metadata.plugin.run")
        app.settle()
        typeIntoTestId(app, "metadata.plugin.param", "tank-42")
        app.harness.getByTestId("metadata.plugin.run").click()
        let ran = app.pumpUntil({
            => fake.requestCount("POST", "/api/metadata_plugin") >= 1 && app.model.metadataPluginPreview.value &&
                !app.model.metadataPluginRunning.value
        })
        @Expect(ran, true)
        let body = fake.lastBody("POST", "/api/metadata_plugin")
        @Expect(body.contains("tankoubon"), true)
        @Expect(body.contains("TANK_1"), true)
        @Expect(body.contains("hdoujin"), true)
        @Expect(body.contains("tank-42"), true)
        @Expect(body.contains("write_back"), true)
        @Expect(app.model.toaster.count() > 0, true)
        expireToasts(app)
        // 侧栏下钻到成员档案，再返回合集，再下钻到成员页。
        app.harness.getByTestId("metadata.tank.0").click()
        stepN(app, 2)
        let memberLoaded = app.pumpUntil({
            => app.model.metadataEditorLevel.value == 1 && app.model.metadataTitle.value == "第1话 相遇" &&
                app.model.metadataDescription.value == "成员简介" && app.model.metadataEditorPages.value.size == 1
        })
        @Expect(memberLoaded, true)
        @Expect(fake.requestCount("GET", "/api/archives/ARC_M0/metadata") >= 1, true)
        @Expect(fake.requestCount("GET", "/api/archives/ARC_M0/files") >= 1, true)
        @Expect(app.model.metadataVolumeNo.value, "1")
        @Expect(app.harness.getByTestId("metadata-crumbs:crumb:0").label, "合集 · 某个合集")
        @Expect(app.harness.getByTestId("metadata-crumbs:crumb:1").label, "第1话 相遇")
        @Expect(app.harness.getByTestId("metadata-crumbs:crumb:1").isSelected, true)
        app.harness.getByTestId("metadata-crumbs:crumb:0").click()
        stepN(app, 2)
        @Expect(app.model.metadataEditorLevel.value, 0)
        @Expect(app.model.metadataTitle.value, "某个合集")
        @Expect(app.model.metadataVolumeNo.value, "")
        @Expect(app.harness.getByTestId("metadata-crumbs:crumb:0").isSelected, true)
        app.harness.getByTestId("metadata.tank.0").click()
        stepN(app, 2)
        let memberAgain = app.pumpUntil({
            => app.model.metadataEditorLevel.value == 1 && app.model.metadataDescription.value == "成员简介" &&
                app.model.metadataEditorPages.value.size == 1
        })
        @Expect(memberAgain, true)
        app.harness.getByTestId("metadata.page.0").click()
        stepN(app, 2)
        @Expect(app.model.metadataEditorLevel.value, 2)
        @Expect(app.model.metadataTitle.value, "成员页1")
        @Expect(app.model.metadataDescription.value, "页面简介")
        @Expect(app.model.metadataOrderIndex.value, "1")
        @Expect(app.harness.getByTestId("metadata-crumbs:crumb:0").label, "合集 · 某个合集")
        @Expect(app.harness.getByTestId("metadata-crumbs:crumb:1").label, "档案 · 第1话 相遇")
        @Expect(app.harness.getByTestId("metadata-crumbs:crumb:2").label, "P.1 · 成员页1")
        @Expect(app.harness.getByTestId("metadata-crumbs:crumb:2").isSelected, true)
        app.harness.getByTestId("metadata-crumbs:crumb:1").click()
        stepN(app, 2)
        @Expect(app.model.metadataEditorLevel.value, 1)
        @Expect(app.model.metadataTitle.value, "第1话 相遇")
        @Expect(app.model.metadataDescription.value, "成员简介")
        @Expect(app.model.metadataTags.value, "tag:member")
        @Expect(app.model.metadataVolumeNo.value, "1")
        @Expect(app.model.metadataEditorDirty.value, false)
        scrollMetadataFieldIntoView(app, "metadata.volume")
        app.settle()
        @Expect(app.harness.getByTestId("metadata.volume").value, "1")
        app.harness.getByTestId("metadata-crumbs:crumb:0").click()
        stepN(app, 2)
        @Expect(app.model.metadataEditorLevel.value, 0)
        @Expect(app.model.metadataTitle.value, "某个合集")
        @Expect(app.harness.queryByTestId("metadata.volume").isNone(), true)
        // 保存失败保留草稿并可重试成功。
        scrollMetadataFieldIntoView(app, "metadata.title")
        app.settle()
        typeIntoTestId(app, "metadata.title", "合集失败标题", replace: true)
        @Expect(app.model.metadataEditorDirty.value, true)
        app.harness.getByTestId("metadata.save").click()
        let failed = app.pumpUntil({
            => fake.requestCount("PUT", "/api/tankoubons/TANK_1/metadata") >= 1 && !app
                .model
                .metadataEditorSaving
                .value
        })
        @Expect(failed, true)
        @Expect(app.model.metadataEditorOpen.value, true)
        @Expect(app.model.metadataEditorDirty.value, true)
        @Expect(app.model.metadataTitle.value, "合集失败标题")
        @Expect(app.model.toaster.count() > 0, true)
        expireToasts(app)
        fake.metadataPutFail = false
        let puts = fake.requestCount("PUT", "/api/tankoubons/TANK_1/metadata")
        app.harness.getByTestId("metadata.save").click()
        let saved = app.pumpUntil({
            => fake.requestCount("PUT", "/api/tankoubons/TANK_1/metadata") > puts && !app
                .model
                .metadataEditorOpen
                .value && !app.model.metadataEditorSaving.value
        })
        @Expect(saved, true)
        @Expect(app.model.metadataEditorDirty.value, false)
        @Expect(app.model.toaster.count() > 0, true)
        @Expect(pageEquals(app.model.page.value, Page.Tank("TANK_1")), true)
    } finally {
        app.close()
    }
}

@Test
func readerFavoriteEndPageMediaInfoAndDockKeyboardSeek(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "reader", token: "tok-1")
    try {
        app.settle()
        // 顶栏收藏切换：DELETE 取消收藏后元数据刷新为未收藏，PUT 恢复收藏。
        @Expect(app.harness.getByTestId("reader.fav").label, app.model.t("detail.unfavorite"))
        @Expect(app.harness.getByTestId("reader.fav").isSelected, true)
        app.harness.getByTestId("reader.fav").click()
        let unfavored = app.pumpUntil({
            => !metaIsFavorite(app) && fake.favoriteCalls() >= 1 &&
                fake.requestCount("GET", "/api/archives/ARC_R1/metadata") >= 1
        })
        @Expect(unfavored, true)
        @Expect(fake.favoriteMethod(), "DELETE")
        @Expect(app.harness.getByTestId("reader.fav").label, app.model.t("detail.favorite"))
        @Expect(app.harness.getByTestId("reader.fav").isSelected, false)
        app.harness.getByTestId("reader.fav").click()
        let refavored = app.pumpUntil({=> metaIsFavorite(app) && fake.favoriteCalls() >= 2})
        @Expect(refavored, true)
        @Expect(fake.favoriteMethod(), "PUT")
        @Expect(app.harness.getByTestId("reader.fav").label, app.model.t("detail.unfavorite"))
        @Expect(app.harness.getByTestId("reader.fav").isSelected, true)
        // 媒体信息浮层：设置抽屉开启后展示当前页信息，方向键翻页同步刷新。
        @Expect(app.harness.queryByTestId("reader.mediaInfo").isNone(), true)
        app.harness.getByTestId("reader.settings").click()
        app.settle()
        @Expect(app.model.readerShowInfo.value, false)
        app.harness.getByTestId("reader.showInfo").click()
        app.settle()
        @Expect(app.model.readerShowInfo.value, true)
        app.harness.pressKey(Key.Escape)
        app.settle()
        @Expect(app.model.readerSettingsOpen.value, false)
        @Expect(app.harness.getByTestId("reader.mediaInfo").label.startsWith("p.12 · image"), true)
        app.harness.pressKey(Key.Right)
        stepN(app, 2)
        @Expect(app.model.reader.displayPage, 13)
        @Expect(app.harness.getByTestId("reader.mediaInfo").label.startsWith("p.13"), true)
        // dock 获得焦点后的键盘翻页：←/→ 单页、PgUp/PgDn 十页、Home/End 首末页。
        app.harness.getByTestId("reader.dock").focus()
        stepN(app, 2)
        @Expect(app.harness.uiSession().focusId, "reader:dock")
        @Expect(app.harness.getByTestId("reader.dock").isFocused, true)
        app.harness.pressKey(Key.Right)
        stepN(app, 2)
        @Expect(app.model.reader.displayPage, 14)
        @Expect(app.harness.uiSession().focusId, "reader:dock")
        @Expect(app.harness.getByTestId("reader.dock.seek").value, "14/25")
        app.harness.pressKey(Key.Left)
        stepN(app, 2)
        @Expect(app.model.reader.displayPage, 13)
        app.harness.pressKey(Key.PageDown)
        stepN(app, 2)
        @Expect(app.model.reader.displayPage, 23)
        app.harness.pressKey(Key.PageUp)
        stepN(app, 2)
        @Expect(app.model.reader.displayPage, 13)
        app.harness.pressKey(Key.End)
        stepN(app, 2)
        @Expect(app.model.reader.displayPage, 25)
        let htmlLane = app.pumpUntil({=> app.harness.queryByTestId("reader.dock.htmlSeek").isSome()})
        @Expect(htmlLane, true)
        @Expect(app.harness.getByTestId("reader.dock.tab.Html.24").isSelected, true)
        @Expect(app.harness.getByTestId("reader.dock.htmlSeek").label, "页内进度")
        app.harness.pressKey(Key.Home)
        let backToFirst = app.pumpUntil({
            => app.model.reader.displayPage == 1 && app.harness.queryByTestId("reader.dock.seek").isSome() &&
                app.harness.getByTestId("reader.dock.seek").value == "1/25"
        })
        @Expect(backToFirst, true)
        @Expect(app.harness.uiSession().focusId, "reader:dock")
    } finally {
        app.close()
    }
    // 虚拟结束页：无候选时“打开下一档案”禁用；结束页无媒体信息；可查看详情。
    let endOpts = FixtureOptions()
    endOpts.readerEnd = true
    let endApp = AppHarness.offline(fixture: "reader", fixtureOptions: endOpts)
    try {
        endApp.settle()
        @Expect(endApp.model.reader.onVirtualEnd, true)
        @Expect(endApp.harness.getByTestId("reader.end.open").label, endApp.model.t("reader.openNext"))
        @Expect(endApp.harness.getByTestId("reader.end.open").isEnabled, false)
        @Expect(endApp.harness.getByTestId("reader.end.detail").label, endApp.model.t("reader.viewDetails"))
        @Expect(endApp.harness.getByTestId("reader.end.detail").isEnabled, true)
        endApp.harness.getByTestId("reader.end.open").click()
        stepN(endApp, 2)
        @Expect(endApp.model.hasNextCandidate(), false)
        @Expect(pageEquals(endApp.model.page.value, Page.Reader("ARC_R1", 12)), true)
        @Expect(endApp.harness.queryByTestId("reader.mediaInfo").isNone(), true)
        endApp.harness.getByTestId("reader.settings").click()
        endApp.settle()
        endApp.harness.getByTestId("reader.showInfo").click()
        endApp.settle()
        @Expect(endApp.model.readerShowInfo.value, true)
        endApp.harness.pressKey(Key.Escape)
        endApp.settle()
        @Expect(endApp.harness.queryByTestId("reader.mediaInfo").isNone(), true)
        endApp.harness.getByTestId("reader.end.detail").click()
        let detailOpened = endApp.pumpUntil({=> pageEquals(endApp.model.page.value, Page.Detail("ARC_R1"))})
        @Expect(detailOpened, true)
    } finally {
        endApp.close()
    }
}

@Test
func readerModeSegmentsAudioStageTransportAndVolume(): Unit {
    let opts = FixtureOptions()
    opts.readerAudio = true
    let app = AppHarness.offline(fixture: "reader", fixtureOptions: opts)
    try {
        app.settle()
        @Expect(app.model.reader.displayPage, 6)
        app.harness.getByTestId("reader.settings").click()
        app.settle()
        @Expect(app.model.readerSettingsOpen.value, true)
        @Expect(app.harness.getByTestId("reader.modeSeg.0").label, app.model.t("reader.ltr"))
        @Expect(app.harness.getByTestId("reader.modeSeg.1").label, app.model.t("reader.rtl"))
        @Expect(app.harness.getByTestId("reader.modeSeg.2").label, app.model.t("reader.vertical"))
        @Expect(app.harness.getByTestId("reader.modeSeg.3").label, app.model.t("reader.webtoon"))
        @Expect(app.harness.getByTestId("reader.modeSeg.0").isSelected, true)
        app.harness.getByTestId("reader.modeSeg.1").click()
        stepN(app, 10)
        @Expect(app.model.reader.mode.toSettingString(), "single-rtl")
        @Expect(app.harness.getByTestId("reader.modeSeg.1").isSelected, true)
        @Expect(app.harness.getByTestId("reader.modeSeg.0").isSelected, false)
        app.harness.getByTestId("reader.modeSeg.3").click()
        stepN(app, 10)
        @Expect(app.model.reader.mode.toSettingString(), "webtoon")
        app.harness.getByTestId("reader.modeSeg.0").click()
        stepN(app, 10)
        @Expect(app.model.reader.mode.toSettingString(), "single-ltr")
        @Expect(app.harness.getByTestId("reader.modeSeg.0").isSelected, true)
        app.harness.pressKey(Key.Escape)
        app.settle()
        @Expect(app.model.readerSettingsOpen.value, false)
        @Expect(app.model.reader.displayPage, 6)
        // 音频舞台 Transport：播放/暂停、拖动进度、±5 秒、静音与拖动音量。
        let runner = UiTestRunner()
        app.model.playback.processRunner = Some(runner)
        app.model.playback.loaded = true
        app.model.playback.durationSec = 100.0
        app.model.playback.mediaKey = "ARC_R1:5"
        app.model.playback.isVideo = false
        stepN(app, 2)
        @Expect(app.harness.getByTestId("reader.stage.back").label, "后退5秒")
        @Expect(app.harness.getByTestId("reader.stage.fwd").label, "前进5秒")
        @Expect(app.harness.getByTestId("reader.stage.seek").isEnabled, true)
        @Expect(app.harness.getByTestId("reader.stage.seek").value, "00:00/01:40")
        @Expect(app.harness.getByTestId("reader.stage.mute").value, "on")
        @Expect(app.harness.getByTestId("reader.stage.volume").value, "100%")
        app.harness.getByTestId("reader.stage.play").click()
        stepN(app, 2)
        @Expect(app.model.playback.playing, true)
        @Expect(runner.label().contains("start"), true)
        @Expect(app.harness.getByTestId("reader.stage.play").label, "暂停")
        @Expect(app.harness.getByTestId("reader.stage.play").value, "playing")
        app.harness.getByTestId("reader.stage.play").click()
        stepN(app, 2)
        @Expect(app.model.playback.playing, false)
        @Expect(runner.label().contains("pause"), true)
        @Expect(app.harness.getByTestId("reader.stage.play").label, "播放")
        @Expect(app.harness.getByTestId("reader.stage.play").value, "paused")
        let sb = app.harness.getByTestId("reader.stage.seek").bounds
        let scy = sb.y + sb.h / 2.0
        app.harness.dragAt(sb.x + sb.w * 0.5, scy, sb.x + sb.w * 0.75, scy)
        stepN(app, 2)
        @Expect(app.model.playback.positionSec > 73.0 && app.model.playback.positionSec < 77.0, true)
        @Expect(app.harness.getByTestId("reader.stage.seek").value, "01:15/01:40")
        app.harness.getByTestId("reader.stage.back").click()
        stepN(app, 2)
        @Expect(app.model.playback.positionSec > 68.0 && app.model.playback.positionSec < 72.0, true)
        app.harness.getByTestId("reader.stage.fwd").click()
        stepN(app, 2)
        @Expect(app.model.playback.positionSec > 73.0 && app.model.playback.positionSec < 77.0, true)
        app.harness.getByTestId("reader.stage.mute").click()
        stepN(app, 2)
        @Expect(app.model.playback.muted, true)
        @Expect(app.harness.getByTestId("reader.stage.mute").value, "muted")
        app.harness.getByTestId("reader.stage.mute").click()
        stepN(app, 2)
        @Expect(app.model.playback.muted, false)
        @Expect(app.harness.getByTestId("reader.stage.mute").value, "on")
        let vb = app.harness.getByTestId("reader.stage.volume").bounds
        let vcy = vb.y + vb.h / 2.0
        app.harness.dragAt(vb.x + vb.w * 0.25, vcy, vb.x + vb.w * 0.5, vcy)
        stepN(app, 2)
        @Expect(app.model.playback.volume > 0.49 && app.model.playback.volume < 0.51, true)
        @Expect(app.harness.getByTestId("reader.stage.volume").value, "50%")
    } finally {
        app.close()
    }
}

@Test
func readerHtmlDragRetryAndWebtoonZoomScrollbarDrag(): Unit {
    let htmlOpts = FixtureOptions()
    htmlOpts.readerHtml = true
    let htmlApp = AppHarness.offline(fixture: "reader", height: 600, fixtureOptions: htmlOpts)
    try {
        let ready = htmlApp.pumpUntil({=> htmlApp.model.htmlPage.state == "ready"})
        @Expect(ready, true)
        htmlApp.settle()
        @Expect(htmlApp.model.reader.displayPage, 25)
        let stage = htmlApp.harness.getByTestId("reader.stage").bounds
        let cx = stage.x + stage.w / 2.0
        // 舞台内上下拖动滚动 html 正文；反向拖动回滚。
        htmlApp.harness.dragAt(cx, stage.y + stage.h * 0.65, cx, stage.y + stage.h * 0.2)
        stepN(htmlApp, 2)
        let afterDragDown = htmlApp.model.htmlPage.scrollY()
        @Expect(afterDragDown > 1.0, true)
        htmlApp.harness.dragAt(cx, stage.y + stage.h * 0.2, cx, stage.y + stage.h * 0.65)
        stepN(htmlApp, 2)
        let afterDragUp = htmlApp.model.htmlPage.scrollY()
        @Expect(afterDragUp < afterDragDown, true)
        // 模拟加载失败后点击舞台重试恢复。
        let key = htmlApp.model.htmlPage.pageKey
        @Expect(key.contains("ch14.xhtml"), true)
        htmlApp.model.htmlPage.htmlFailed(key, "html boom")
        htmlApp.model.readerVersion.value += 1
        stepN(htmlApp, 2)
        @Expect(htmlApp.model.htmlPage.state, "error")
        htmlApp.harness.getByTestId("reader.stage").click()
        stepN(htmlApp, 2)
        @Expect(htmlApp.model.htmlPage.state, "ready")
    } finally {
        htmlApp.close()
    }
    // 条漫：双击缩放开关、滚轮翻页与滚动条滑块拖动。
    let app = AppHarness.offline(fixture: "reader")
    try {
        app.settle()
        @Expect(app.model.reader.displayPage, 12)
        app.harness.getByTestId("reader.settings").click()
        app.settle()
        app.harness.getByTestId("reader.doubleTapZoom").click()
        app.settle()
        @Expect(app.model.reader.doubleTapZoom, true)
        app.harness.pressKey(Key.Escape)
        app.settle()
        for (_ in 0..3) {
            app.harness.getByTestId("reader.mode").click()
            stepN(app, 4)
        }
        @Expect(app.model.reader.mode.toSettingString(), "webtoon")
        @Expect(app.model.reader.displayPage, 12)
        @Expect(app.harness.getByTestId("reader.stage").value, "fit")
        app.harness.getByTestId("reader.stage").doubleClick()
        stepN(app, 3)
        @Expect(app.harness.getByTestId("reader.stage").value, "zoomed")
        app.harness.advance(700)
        app.step()
        app.harness.getByTestId("reader.stage").doubleClick()
        stepN(app, 3)
        @Expect(app.harness.getByTestId("reader.stage").value, "fit")
        var tries = 0
        while (app.model.reader.displayPage == 12 && tries < 12) {
            app.harness.scrollBy(0.0, -12.0, x: 720.0, y: 450.0)
            stepN(app, 12)
            tries += 1
        }
        @Expect(app.model.reader.displayPage > 12, true)
        @Expect(app.harness.getByTestId("reader.stage.webtoonThumb").label, "条漫滚动条")
        let tb = app.harness.getByTestId("reader.stage.webtoonThumb").bounds
        let beforeDragPage = app.model.reader.displayPage
        let tx = tb.x + tb.w / 2.0
        let ty = tb.y + tb.h / 2.0
        app.harness.dragAt(tx, ty, tx, ty + 180.0)
        let dragged = stepUntil(app, {=> app.model.reader.displayPage > beforeDragPage}, maxSteps: 120)
        @Expect(dragged, true)
    } finally {
        app.close()
    }
}

// ---- AI 助手 / 标签导入导出 / 元数据资源上传 ----

@Test
func assistantPanelStreamsStepsAttachmentsAndHistory(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "settings", token: "tok-1")
    try {
        app.settle()
        app.model.loadAssistantStatus()
        let statusLoaded = app.pumpUntil({
            => app.model.assistantStatus.value.available && app.model.assistantStatus.value.model == "test-model"
        })
        @Expect(statusLoaded, true)
        @Expect(app.harness.queryByTestId("titlebar.assistant").isSome(), true)
        app.harness.getByTestId("titlebar.assistant").click()
        let panelOpen = app.pumpUntil({
            => app.model.assistantOpen.value && app.harness.queryByTestId("assistant.input").isSome()
        })
        @Expect(panelOpen, true)
        // 建议项填充输入框（验证参数写入 State 不会被优化掉）。
        app.harness.getByTestId("assistant.suggestion.0").click()
        stepN(app, 2)
        @Expect(app.model.assistantInput.value.size > 0, true)
        typeIntoTestId(app, "assistant.input", "找海边的故事", replace: true)
        @Expect(app.harness.getByTestId("assistant.send").isEnabled, true)
        app.harness.getByTestId("assistant.send").click()
        let done = app.pumpUntil({
            => fake.requestCount("POST", "/api/assistant/chat") >= 1 && !app.model.assistantSending.value &&
                app.model.assistantMessages.value.size == 2 && !app.model.assistantMessages.value[1].pending
        })
        @Expect(done, true)
        let firstBody = fake.lastBody("POST", "/api/assistant/chat")
        @Expect(firstBody.contains("\"message\":\"找海边的故事\""), true)
        @Expect(firstBody.contains("当前页面路径: /settings"), true)
        @Expect(firstBody.contains("\"history\":[]"), true)
        let msgs = app.model.assistantMessages.value
        @Expect(msgs[0].role, "user")
        @Expect(msgs[0].content, "找海边的故事")
        let reply = msgs[1]
        @Expect(reply.pending, false)
        @Expect(reply.content, "你好！")
        @Expect(reply.steps.size, 2)
        @Expect(reply.steps[0].kind, "thinking")
        @Expect(reply.steps[0].status, "done")
        @Expect(reply.steps[1].kind, "tool")
        @Expect(reply.steps[1].tool, "lanlu_search")
        @Expect(reply.steps[1].status, "done")
        @Expect(reply.steps[1].resultPreview, "找到 1 个档案")
        @Expect(reply.attachments.size, 1)
        @Expect(reply.attachments[0].id, "ARC_D1")
        @Expect(reply.attachments[0].coverAssetId, 42)
        @Expect(reply.attachments[0].pagecount, 24)
        @Expect(reply.toolCalls.size, 1)
        @Expect(app.harness.queryByTestId("assistant.attachment.ARC_D1").isSome(), true)
        let msgId = reply.id
        app.harness.getByTestId("assistant.process." + msgId).click()
        let expanded = app.pumpUntil({
            => app.harness.queryByRoleAndLabel(SemanticsRole.Label, "找到 1 个档案").isSome()
        })
        @Expect(expanded, true)
        // 点击附件卡片关闭面板并跳转详情页。
        app.harness.getByTestId("assistant.attachment.ARC_D1").click()
        let detail = app.pumpUntil({
            => pageEquals(app.model.page.value, Page.Detail("ARC_D1")) && !app.model.assistantOpen.value
        })
        @Expect(detail, true)
        @Expect(app.harness.queryByTestId("assistant.input").isNone(), true)
        // 重新打开面板，第二轮请求携带上一轮历史与详情页上下文。
        app.harness.getByTestId("titlebar.assistant").click()
        @Expect(app.pumpUntil({=> app.model.assistantOpen.value}), true)
        let sendsBefore = fake.requestCount("POST", "/api/assistant/chat")
        typeIntoTestId(app, "assistant.input", "继续找", replace: true)
        app.harness.getByTestId("assistant.send").click()
        let secondDone = app.pumpUntil({
            => fake.requestCount("POST", "/api/assistant/chat") > sendsBefore && !app.model.assistantSending.value &&
                app.model.assistantMessages.value.size == 4 && !app.model.assistantMessages.value[3].pending
        })
        @Expect(secondDone, true)
        let secondBody = fake.lastBody("POST", "/api/assistant/chat")
        @Expect(secondBody.contains("\"role\":\"user\",\"content\":\"找海边的故事\""), true)
        @Expect(secondBody.contains("\"role\":\"assistant\",\"content\":\"你好！\""), true)
        @Expect(secondBody.contains("/archive?id=ARC_D1"), true)
        // 清空消息与关闭面板。
        app.harness.getByTestId("assistant.clear").click()
        stepN(app, 2)
        @Expect(app.model.assistantMessages.value.size, 0)
        @Expect(app.harness.getByTestId("assistant.clear").isEnabled, false)
        app.harness.getByTestId("assistant.close").click()
        stepN(app, 2)
        @Expect(app.model.assistantOpen.value, false)
    } finally {
        app.close()
    }
}

@Test
func assistantUnavailableHidesEntryAndErrorsSurface(): Unit {
    let fake = UiFake()
    fake.assistantEnabled = false
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "settings", token: "tok-1")
    try {
        app.settle()
        app.model.loadAssistantStatus()
        let unavailable = app.pumpUntil({
            => app.model.assistantStatus.value.model == "test-model" && !app.model.assistantStatus.value.available
        })
        @Expect(unavailable, true)
        @Expect(app.harness.queryByTestId("titlebar.assistant").isNone(), true)
        app.model.assistantOpenPanel()
        @Expect(app.model.assistantOpen.value, false)
        // 重新启用后：SSE error 事件写入消息错误并结束发送态。
        fake.assistantEnabled = true
        fake.assistantChatMode = "sse_error"
        app.model.loadAssistantStatus()
        @Expect(app.pumpUntil({=> app.model.assistantStatus.value.available}), true)
        app.model.assistantOpenPanel()
        stepN(app, 2)
        @Expect(app.model.assistantOpen.value, true)
        typeIntoTestId(app, "assistant.input", "触发错误", replace: true)
        app.harness.getByTestId("assistant.send").click()
        let errored = app.pumpUntil({
            => !app.model.assistantSending.value && app.model.assistantError.value == "模型请求失败" &&
                app.model.assistantMessages.value.size == 2 && !app.model.assistantMessages.value[1].pending
        })
        @Expect(errored, true)
        @Expect(app.model.assistantMessages.value[1].error, "模型请求失败")
        @Expect(app.model.assistantMessages.value[1].steps.size, 0)
        expireToasts(app)
        // HTTP 错误响应：解析 message 作为消息错误，不触发全局登出。
        fake.assistantChatMode = "http_error"
        app.model.assistantClearMessages()
        stepN(app, 2)
        typeIntoTestId(app, "assistant.input", "再试一次", replace: true)
        app.harness.getByTestId("assistant.send").click()
        let failed = app.pumpUntil({
            => !app.model.assistantSending.value && app.model.assistantError.value.contains("余额不足") &&
                app.model.assistantMessages.value.size == 2 && !app.model.assistantMessages.value[1].pending
        })
        @Expect(failed, true)
        @Expect(app.model.assistantMessages.value[1].error.contains("余额不足"), true)
        @Expect(pageEquals(app.model.page.value, Page.Settings), true)
    } finally {
        app.close()
    }
}

@Test
func assistantStopCancelsStreamingAndIgnoresLateEvents(): Unit {
    let fake = UiFake()
    fake.assistantChatMode = "stall"
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "settings", token: "tok-1")
    try {
        app.settle()
        app.model.loadAssistantStatus()
        @Expect(app.pumpUntil({=> app.model.assistantStatus.value.available}), true)
        app.model.assistantOpenPanel()
        stepN(app, 2)
        typeIntoTestId(app, "assistant.input", "慢请求", replace: true)
        app.harness.getByTestId("assistant.send").click()
        let streaming = app.pumpUntil({
            => fake.requestCount("POST", "/api/assistant/chat") >= 1 && app.model.assistantSending.value
        })
        @Expect(streaming, true)
        @Expect(app.harness.queryByTestId("assistant.stop").isSome(), true)
        @Expect(app.model.assistantMessages.value.size, 2)
        @Expect(app.model.assistantMessages.value[1].pending, true)
        app.harness.getByTestId("assistant.stop").click()
        stepN(app, 2)
        @Expect(app.model.assistantSending.value, false)
        @Expect(app.model.assistantMessages.value.size, 1)
        @Expect(app.harness.queryByTestId("assistant.stop").isNone(), true)
        // 等待被取消请求的响应到达，迟到事件不得写回消息或恢复发送态。
        pumpForMs(app, 700)
        @Expect(app.model.assistantMessages.value.size, 1)
        @Expect(app.model.assistantSending.value, false)
        @Expect(app.model.assistantMessages.value[0].content, "慢请求")
        // 取消后下一轮可正常发送并收到流式回包。
        fake.assistantChatMode = "ok"
        typeIntoTestId(app, "assistant.input", "重新发送", replace: true)
        app.harness.getByTestId("assistant.send").click()
        let done = app.pumpUntil({
            => !app.model.assistantSending.value && app.model.assistantMessages.value.size == 3 &&
                app.model.assistantMessages.value[2].content == "你好！"
        })
        @Expect(done, true)
    } finally {
        app.close()
    }
}

@Test
func settingsTagsExportImportThroughFileDialog(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "settings", token: "tok-1")
    let dir = testTempDir()
    let home = dialogHome()
    let exportPath = dir.toString() + "/tags-export.json"
    let importPath = dir.toString() + "/tags-import.json"
    clearFileDialogBridge()
    try {
        app.settle()
        app.harness.getByTestId("settings.nav.tags").click()
        let loaded = app.pumpUntil({
            => match (app.model.tagPage.value) {
                case Some(p) => p.total == 45 && p.items.size == 2
                case None => false
            }
        })
        @Expect(loaded, true)
        // 导出：保存对话框请求 → 写回路径 → GET /api/admin/tags/export 并把 data 负载落盘。
        app.harness.getByTestId("settings.tags.export").click()
        stepN(app, 2)
        let exportReq = readTextOrEmpty(home + "/filedlg_req.txt")
        @Expect(exportReq.contains("|save|"), true)
        @Expect(respondFileDialog(exportPath), true)
        let exported = app.pumpUntil({
            => fake.requestCount("GET", "/api/admin/tags/export") >= 1 &&
                readTextOrEmpty(exportPath).contains("touhou_project")
        })
        @Expect(exported, true)
        let raw = readTextOrEmpty(exportPath)
        @Expect(raw.contains("\"generated_at\""), true)
        @Expect(raw.contains("\"namespace\":\"parody\""), true)
        expireToasts(app)
        // 导入：打开对话框请求 → 写回 JSON 路径 → init/chunk/complete 分片上传。
        File.writeTo(Path(importPath), "{\"tags\":[{\"namespace\":\"parody\",\"name\":\"x\"}]}".toArray())
        app.harness.getByTestId("settings.tags.import").click()
        stepN(app, 2)
        let importReq = readTextOrEmpty(home + "/filedlg_req.txt")
        @Expect(importReq.contains("|open|"), true)
        @Expect(respondFileDialog(importPath), true)
        let imported = app.pumpUntil({
            => fake.requestCount("POST", "/api/admin/tags/import/init") >= 1 &&
                fake.requestCount("PUT", "/api/admin/tags/import/chunk") >= 1 &&
                fake.requestCount("POST", "/api/admin/tags/import/complete") >= 1
        })
        @Expect(imported, true)
        let chunkPath = fake.lastPath("PUT", "/api/admin/tags/import/chunk")
        @Expect(chunkPath.contains("job=7"), true)
        @Expect(chunkPath.contains("chunkIndex=0"), true)
        @Expect(chunkPath.contains("totalChunks=1"), true)
        let completePath = fake.lastPath("POST", "/api/admin/tags/import/complete")
        @Expect(completePath.contains("job=7"), true)
        @Expect(completePath.contains("totalChunks=1"), true)
    } finally {
        app.close()
        clearFileDialogBridge()
        try {
            remove(dir, recursive: true)
        } catch (_: Exception) {}
    }
}

@Test
func metadataAssetUploadSuccessAttachmentAndThumb(): Unit {
    let fake = UiFake()
    fake.assetUploadSuccess = true
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "detail", token: "tok-1", width: 1600)
    let dir = testTempDir()
    let home = dialogHome()
    let imagePath = writeTempFile(dir, "cover.png", 8)
    let attachmentPath = writeTempFile(dir, "sub.srt", 8)
    clearFileDialogBridge()
    try {
        app.model.isAdmin.value = true
        app.settle()
        app.harness.getByTestId("detail.edit").click()
        @Expect(app.pumpUntil({=> app.model.metadataEditorOpen.value && app.model.plugins.value.size == 3}), true)
        // 封面上传成功：文件对话框 → init → running 轮询 → 分片 → completed 返回 assetId=555。
        app.harness.getByTestId("metadata.assetSlot.1").hover()
        stepN(app, 3)
        app.harness.getByTestId("metadata.asset.1.0").click()
        stepN(app, 2)
        let uploadReq = readTextOrEmpty(home + "/filedlg_req.txt")
        @Expect(uploadReq.contains("|open|"), true)
        @Expect(respondFileDialog(imagePath), true)
        let uploaded = app.pumpUntil({
            => app.model.metadataCoverAssetId.value == 555 && !app.model.assetUploading.value &&
                !app.model.metadataAssetUploading.value
        })
        @Expect(uploaded, true)
        @Expect(app.model.metadataEditorDirty.value, true)
        let initBody = fake.lastBody("POST", "/api/assets/upload/init")
        @Expect(initBody.contains("\"target_type\":\"metadata_asset\""), true)
        @Expect(initBody.contains("\"content_type\":\"image/png\""), true)
        @Expect(fake.requestCount("PUT", "/api/assets/upload/chunk") >= 1, true)
        @Expect(fake.requestCount("GET", "/api/admin/taskpool/99") >= 2, true)
        expireToasts(app)
        // 页级附件上传成功与移除。
        app.harness.getByTestId("metadata.page.0").click()
        stepN(app, 2)
        @Expect(app.model.metadataEditorLevel.value, 2)
        scrollMetadataFieldIntoView(app, "metadata.attachments.add")
        app.harness.getByTestId("metadata.attachments.add").click()
        stepN(app, 2)
        @Expect(app.model.assetUploadDialog.value.isSome(), true)
        @Expect(respondFileDialog(attachmentPath), true)
        let attached = app.pumpUntil({
            => app.model.metadataAttachments.value.size == 1 && !app.model.assetUploading.value
        })
        @Expect(attached, true)
        @Expect(app.model.metadataAttachments.value[0].slot, "subtitle")
        @Expect(app.model.metadataAttachments.value[0].name, "sub.srt")
        @Expect(app.model.metadataAttachments.value[0].assetId, 555)
        expireToasts(app)
        app.harness.getByTestId("metadata.attachments.remove.0").click()
        stepN(app, 2)
        @Expect(app.model.metadataAttachments.value.size, 0)
        // 缩略图上传成功并清除回自动缩略图。
        scrollMetadataFieldIntoView(app, "metadata.thumb.replace")
        app.harness.getByTestId("metadata.thumb.replace").click()
        stepN(app, 2)
        @Expect(app.model.assetUploadDialog.value.isSome(), true)
        @Expect(respondFileDialog(imagePath), true)
        let thumb = app.pumpUntil({
            => app.model.metadataThumbAssetId.value == 555 && !app.model.assetUploading.value
        })
        @Expect(thumb, true)
        @Expect(app.harness.queryByTestId("metadata.thumb.clear").isSome(), true)
        app.harness.getByTestId("metadata.thumb.clear").click()
        stepN(app, 2)
        @Expect(app.model.metadataThumbAssetId.value, 0)
    } finally {
        app.close()
        clearFileDialogBridge()
        try {
            remove(dir, recursive: true)
        } catch (_: Exception) {}
    }
}

// ---- 书库首页批量操作（批量编辑/下载/已读状态）与合集批量编辑插件分支 ----

private func selectLibraryCardsForBatch(app: AppHarness): Unit {
    let card = app.harness.getByTestId("library.card.ARC402")
    let b = card.bounds
    app.harness.hoverAt(b.x + b.w / 2.0, b.y + b.h / 2.0)
    stepN(app, 3)
    app.settle()
    app.harness.getByTestId("card.hover.select:arc:ARC402").click()
    stepN(app, 2)
    app.harness.getByTestId("library.card.ARC405").click()
    stepN(app, 2)
}

@Test
func libraryBatchEditFieldsScopeAndSummaryModes(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "library", token: "tok-1")
    try {
        app.model.isAdmin.value = true
        app.settle()
        selectLibraryCardsForBatch(app)
        @Expect(app.model.selectionMode.value, true)
        @Expect(app.model.selectedCount(), 2)
        // 打开批量编辑弹窗：作用范围选「仅合集」时无目标，应用按钮禁用。
        app.harness.getByTestId("lib.batch.edit").click()
        @Expect(app.pumpUntil({=> app.harness.queryByTestId("batchEdit.apply").isSome()}), true)
        @Expect(app.harness.queryByLabel("已选 2 项").isSome(), true)
        @Expect(app.harness.queryByLabel("档案: 2 / 合集: 0").isSome(), true)
        app.harness.getByTestId("batchEdit.scope:2").click()
        stepN(app, 2)
        @Expect(app.harness.queryByLabel("将应用到 0 项").isSome(), true)
        @Expect(app.harness.getByTestId("batchEdit.apply").isEnabled, false)
        app.harness.getByTestId("batchEdit.scope:0").click()
        stepN(app, 2)
        // 勾选标题/简介/标签并填值（追加模式）。
        app.harness.getByTestId("batchEdit.updateTitle").click()
        app.harness.getByTestId("batchEdit.updateSummary").click()
        app.harness.getByTestId("batchEdit.updateTags").click()
        stepN(app, 2)
        scrollMetadataFieldIntoView(app, "batchEdit.titlePrefix")
        typeIntoTestId(app, "batchEdit.titlePrefix", "[P] ")
        scrollMetadataFieldIntoView(app, "batchEdit.titleSuffix")
        typeIntoTestId(app, "batchEdit.titleSuffix", " [S]")
        scrollMetadataFieldIntoView(app, "batchEdit.summaryValue")
        typeIntoTestId(app, "batchEdit.summaryValue", "追加简介")
        scrollMetadataFieldIntoView(app, "batchEdit.tagsAdd")
        typeIntoTestId(app, "batchEdit.tagsAdd", "newtag")
        scrollMetadataFieldIntoView(app, "batchEdit.tagsRemove")
        typeIntoTestId(app, "batchEdit.tagsRemove", "oldtag")
        @Expect(app.harness.getByTestId("batchEdit.apply").isEnabled, true)
        app.harness.getByTestId("batchEdit.apply").click()
        let applied = app.pumpUntil({
            => fake.requestCount("PUT", "/api/archives/ARC402/metadata") >= 1 &&
                fake.requestCount("PUT", "/api/archives/ARC405/metadata") >= 1 && app.model.toaster.count() > 0 &&
                app.harness.queryByRole(SemanticsRole.Dialog).isNone() && !app.model.batchEditApplying.value
        })
        @Expect(applied, true)
        let body405 = fake.lastBody("PUT", "/api/archives/ARC405/metadata")
        @Expect(body405.contains("[P] 原题405 [S]"), true)
        @Expect(body405.contains("原简介405"), true)
        @Expect(body405.contains("追加简介"), true)
        @Expect(body405.contains("keep"), true)
        @Expect(body405.contains("newtag"), true)
        @Expect(body405.contains("oldtag"), false)
        @Expect(body405.contains("cover"), true)
        @Expect(body405.contains("88"), true)
        let body402 = fake.lastBody("PUT", "/api/archives/ARC402/metadata")
        @Expect(body402.contains("[P] 原题402 [S]"), true)
        @Expect(body402.contains("keep2"), true)
        @Expect(body402.contains("newtag"), true)
        // 批量编辑不清空选择，便于继续操作。
        @Expect(app.model.selectedCount(), 2)
        expireToasts(app)
        // 第二次：简介替换模式。
        app.harness.getByTestId("lib.batch.edit").click()
        @Expect(app.pumpUntil({=> app.harness.queryByTestId("batchEdit.apply").isSome()}), true)
        app.harness.getByTestId("batchEdit.updateSummary").click()
        stepN(app, 2)
        app.harness.getByTestId("batchEdit.summaryMode:1").click()
        stepN(app, 2)
        scrollMetadataFieldIntoView(app, "batchEdit.summaryValue")
        typeIntoTestId(app, "batchEdit.summaryValue", "替换简介")
        let beforeReplace = fake.requestCount("PUT", "/api/archives/ARC405/metadata")
        app.harness.getByTestId("batchEdit.apply").click()
        let replaced = app.pumpUntil({
            => fake.requestCount("PUT", "/api/archives/ARC405/metadata") > beforeReplace &&
                app.model.toaster.count() > 0 && app.harness.queryByRole(SemanticsRole.Dialog).isNone()
        })
        @Expect(replaced, true)
        let bodyReplace = fake.lastBody("PUT", "/api/archives/ARC405/metadata")
        @Expect(bodyReplace.contains("替换简介"), true)
        @Expect(bodyReplace.contains("原简介405"), false)
        expireToasts(app)
        // 第三次：简介清空模式（不显示输入框）。
        app.harness.getByTestId("lib.batch.edit").click()
        @Expect(app.pumpUntil({=> app.harness.queryByTestId("batchEdit.apply").isSome()}), true)
        app.harness.getByTestId("batchEdit.updateSummary").click()
        stepN(app, 2)
        app.harness.getByTestId("batchEdit.summaryMode:2").click()
        stepN(app, 2)
        @Expect(app.harness.queryByTestId("batchEdit.summaryValue").isNone(), true)
        let beforeClear = fake.requestCount("PUT", "/api/archives/ARC405/metadata")
        app.harness.getByTestId("batchEdit.apply").click()
        let cleared = app.pumpUntil({
            => fake.requestCount("PUT", "/api/archives/ARC405/metadata") > beforeClear &&
                app.model.toaster.count() > 0 && app.harness.queryByRole(SemanticsRole.Dialog).isNone()
        })
        @Expect(cleared, true)
        let bodyClear = fake.lastBody("PUT", "/api/archives/ARC405/metadata")
        @Expect(bodyClear.contains("\"description\":\"\""), true)
        @Expect(bodyClear.contains("原简介405"), false)
    } finally {
        app.close()
    }
}

@Test
func libraryBatchPluginConfirmDownloadAndReadStatus(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "library", token: "tok-1")
    let dir = testTempDir()
    let home = dialogHome()
    clearFileDialogBridge()
    try {
        app.model.isAdmin.value = true
        app.settle()
        selectLibraryCardsForBatch(app)
        // 批量已读/未读：ARC402 未读、ARC405 未读 -> 全部未读时显示「标为已读」；这里混合态显示「标为未读」。
        @Expect(app.harness.getByTestId("lib.batch.read").label, "标为未读")
        app.harness.getByTestId("lib.batch.read").click()
        let readDone = app.pumpUntil({
            => fake.requestCount("PUT", "/api/archives/ARC402/isnew") >= 1 &&
                fake.requestCount("PUT", "/api/archives/ARC405/isnew") >= 1 && app.model.toaster.count() > 0
        })
        @Expect(readDone, true)
        @Expect(app.model.selectedCount(), 2)
        expireToasts(app)
        // 批量下载：目录选择器 → 逐条下载落盘到所选目录下的档案子目录。
        app.harness.getByTestId("lib.batch.download").click()
        stepN(app, 2)
        let dlReq = readTextOrEmpty(home + "/filedlg_req.txt")
        @Expect(dlReq.contains("|folder|"), true)
        @Expect(respondFileDialog(dir.toString()), true)
        let dlDone = app.pumpUntil({
            => fake.requestCount("GET", "/api/archives/ARC402/download") >= 1 &&
                fake.requestCount("GET", "/api/archives/ARC405/download") >= 1 && app.model.toaster.count() > 0
        })
        @Expect(dlDone, true)
        @Expect(readTextOrEmpty(dir.toString() + "/ARC402/ARC402"), "archive-bytes")
        @Expect(readTextOrEmpty(dir.toString() + "/ARC405/ARC405"), "archive-bytes")
        expireToasts(app)
        // 批量编辑元数据插件：勾选后首次应用弹确认框，取消返回保留填写的状态，确认后逐条入队。
        app.harness.getByTestId("lib.batch.edit").click()
        @Expect(app.pumpUntil({
            => app.harness.queryByTestId("batchEdit.apply").isSome() && app.model.plugins.value.size == 3
        }), true)
        scrollMetadataFieldIntoView(app, "batchEdit.runPlugin")
        app.harness.getByTestId("batchEdit.runPlugin").click()
        stepN(app, 2)
        scrollMetadataFieldIntoView(app, "batchEdit.plugin")
        @Expect(app.harness.getByTestId("batchEdit.plugin").label, "EhMeta (ehmeta)")
        scrollMetadataFieldIntoView(app, "batchEdit.pluginParam")
        typeIntoTestId(app, "batchEdit.pluginParam", "k=v")
        app.harness.getByTestId("batchEdit.apply").click()
        @Expect(app.pumpUntil({=> app.harness.queryByLabel("确认运行元数据插件").isSome()}), true)
        @Expect(app.harness.queryByTestId("batchEdit.cancel").isNone(), true)
        // 取消确认回到批量编辑弹窗，已填写参数保留。
        app.harness.getByTestId("batchEdit.confirm.cancel").click()
        @Expect(app.pumpUntil({=> app.harness.queryByTestId("batchEdit.cancel").isSome()}), true)
        @Expect(app.harness.getByTestId("batchEdit.pluginParam").value, "k=v")
        app.harness.getByTestId("batchEdit.apply").click()
        @Expect(app.pumpUntil({=> app.harness.queryByTestId("batchEdit.confirm.ok").isSome()}), true)
        app.harness.getByTestId("batchEdit.confirm.ok").click()
        let pluginDone = app.pumpUntil({
            => fake.requestCount("POST", "/api/metadata_plugin") >= 2 && app.model.toaster.count() > 0 &&
                app.harness.queryByRole(SemanticsRole.Dialog).isNone()
        })
        @Expect(pluginDone, true)
        let bodies = fake.bodiesFor("POST", "/api/metadata_plugin")
        var joined = ""
        for (body in bodies) {
            joined += body
        }
        @Expect(joined.contains("ARC402"), true)
        @Expect(joined.contains("ARC405"), true)
        let lastPluginBody = fake.lastBody("POST", "/api/metadata_plugin")
        @Expect(lastPluginBody.contains("\"target_type\":\"archive\""), true)
        @Expect(lastPluginBody.contains("\"namespace\":\"ehmeta\""), true)
        @Expect(lastPluginBody.contains("\"param\":\"k=v\""), true)
        @Expect(lastPluginBody.contains("\"write_back\":1"), true)
        @Expect(fake.requestCount("PUT", "/metadata") == 0, true)
    } finally {
        app.close()
        clearFileDialogBridge()
        try {
            remove(dir, recursive: true)
        } catch (_: Exception) {}
    }
}

@Test
func batchEditTankScopeUpdatesTankMetadata(): Unit {
    let fake = UiFake()
    let app = AppHarness.withServer({req => fake.handle(req)}, fixture: "library", token: "tok-1")
    try {
        app.settle()
        let req = BatchEditRequest()
        req.scope = "tankoubon"
        req.updateTitle = true
        req.titlePrefix = "P-"
        req.titleSuffix = "-S"
        req.updateTags = true
        let addTags = ArrayList<String>()
        addTags.add("nt")
        req.tagsAdd = addTags
        let removeTags = ArrayList<String>()
        removeTags.add("parody:原作名")
        req.tagsRemove = removeTags
        let tanks = ArrayList<String>()
        tanks.add("TANK_1")
        app.model.applyBatchEdit(ArrayList<String>(), tanks, req)
        let done = app.pumpUntil({
            => fake.requestCount("PUT", "/api/tankoubons/TANK_1/metadata") >= 1 &&
                !app.model.batchEditApplying.value && app.model.toaster.count() > 0
        })
        @Expect(done, true)
        let body = fake.lastBody("PUT", "/api/tankoubons/TANK_1/metadata")
        @Expect(body.contains("P-某个合集-S"), true)
        @Expect(body.contains("nt"), true)
        @Expect(body.contains("parody:原作名"), false)
    } finally {
        app.close()
    }
}
