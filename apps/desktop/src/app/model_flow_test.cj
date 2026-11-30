package lanlu_client_next.app

import lanlu_client_next.net.{CategoryItem, LanluApi, OfflineCache}
import std.collection.ArrayList
import std.convert.Parsable
import std.env.getVariable
import std.fs.{Directory, File, Path, exists, remove}
import std.net.{IPSocketAddress, TcpServerSocket, TcpSocket}
import std.sync.Mutex
import std.time.MonoTime

// ---- 测试基础设施：fake HTTP + 临时目录 + 轮询 ----

private func appTestTempDir(): Path {
    for (name in ["TMPDIR", "TEMP", "TMP", "HOME"]) {
        match (getVariable(name)) {
            case Some(value) =>
                if (value.size > 0 && exists(Path(value))) {
                    return Directory.createTemp(Path(value))
                }
            case None => ()
        }
    }
    throw Exception("no writable temp base (TMPDIR/TEMP/TMP/HOME are all unset)")
}

private class AppFakeRequest {
    let method: String
    let path: String
    let body: Array<UInt8>

    init(method: String, path: String, body: Array<UInt8>) {
        this.method = method
        this.path = path
        this.body = body
    }
}

private class AppFakeResponse {
    let status: UInt16
    let contentType: String
    let body: String
    let stallMs: Int64

    init(status: UInt16, body!: String = "", contentType!: String = "application/json", stallMs!: Int64 = 0) {
        this.status = status
        this.body = body
        this.contentType = contentType
        this.stallMs = stallMs
    }
}

private class AppFakeServer <: Resource {
    private let server: TcpServerSocket
    private let task: Future<Unit>
    private var closed = false
    let port: UInt16

    init(handler: (AppFakeRequest) -> AppFakeResponse) {
        server = TcpServerSocket(bindAt: IPSocketAddress("127.0.0.1", 0u16))
        server.bind()
        port = match (server.localAddress as IPSocketAddress) {
            case Some(address) => address.port
            case None => throw Exception("fake server has no port")
        }
        let listener = server
        let h = handler
        task = spawn {
            while (true) {
                let connection = try {
                    listener.accept()
                } catch (_: Exception) {
                    break
                }
                try {
                    match (readAppRequest(connection)) {
                        case Some(req) =>
                            let response = h(req)
                            if (response.stallMs > 0) {
                                sleep(Duration.millisecond * response.stallMs)
                            }
                            writeAppResponse(connection, response)
                        case None => ()
                    }
                } catch (_: Exception) {
                    ()
                } finally {
                    try {
                        connection.close()
                    } catch (_: Exception) {
                        ()
                    }
                }
            }
        }
    }

    func url(path: String): String {
        "http://127.0.0.1:${port}${path}"
    }

    public func close(): Unit {
        if (closed) {
            return
        }
        closed = true
        try {
            server.close()
        } catch (_: Exception) {
            ()
        }
        task.get()
    }

    public func isClosed(): Bool {
        closed
    }
}

private func readAppRequest(connection: TcpSocket): ?AppFakeRequest {
    let head = ArrayList<UInt8>()
    let one = Array<UInt8>(1, repeat: 0u8)
    while (true) {
        let n = try {
            connection.read(one)
        } catch (_: Exception) {
            return None
        }
        if (n <= 0) {
            return None
        }
        head.add(one[0])
        let size = head.size
        if (size >= 4 && head[size - 4] == 13u8 && head[size - 3] == 10u8 && head[size - 2] == 13u8 &&
            head[size - 1] == 10u8) {
            break
        }
    }
    let headText = String.fromUtf8(head.toArray())
    let lines = headText.split("\r\n")
    let requestLine = if (lines.size > 0) {
        lines[0]
    } else {
        ""
    }
    let parts = requestLine.split(" ")
    let method = if (parts.size > 0) {
        parts[0]
    } else {
        ""
    }
    let path = if (parts.size > 1) {
        parts[1]
    } else {
        ""
    }
    var contentLength: Int64 = 0
    for (line in headText.toAsciiLower().split("\r\n")) {
        if (line.startsWith("content-length:")) {
            contentLength = Int64.tryParse(line[15..].trimAscii()) ?? 0
        }
    }
    let body = ArrayList<UInt8>()
    var left = contentLength
    let buffer = Array<UInt8>(8192, repeat: 0u8)
    while (left > 0) {
        let want = if (left < buffer.size) {
            left
        } else {
            buffer.size
        }
        let n = try {
            connection.read(buffer[0..want])
        } catch (_: Exception) {
            return None
        }
        if (n <= 0) {
            return None
        }
        body.add(all: buffer[0..n])
        left -= n
    }
    Some(AppFakeRequest(method, path, body.toArray()))
}

private func appStatusReason(status: UInt16): String {
    match (status) {
        case 200u16 => "OK"
        case 202u16 => "Accepted"
        case 400u16 => "Bad Request"
        case 401u16 => "Unauthorized"
        case 404u16 => "Not Found"
        case 409u16 => "Conflict"
        case 500u16 => "Internal Server Error"
        case _ => "Status"
    }
}

private func writeAppResponse(connection: TcpSocket, response: AppFakeResponse): Unit {
    let body = response.body.toArray()
    let head = "HTTP/1.1 ${response.status} ${appStatusReason(response.status)}\r\n" +
        "Connection: close\r\nContent-Type: ${response.contentType}\r\nContent-Length: ${body.size}\r\n\r\n"
    connection.write(head.toArray())
    if (body.size > 0) {
        connection.write(body)
    }
}

// ModelFake 模拟服务端：所有可变配置在服务器启动前写入，计数器在 handler 内加锁。
private class ModelFake {
    // success | invalid | totp
    var loginMode: String = "success"
    // success | fail
    var meMode: String = "success"
    var meUsername: String = "alice"
    // success | exists | fail
    var uploadInitMode: String = "success"
    // 分片前 N 次返回 500。
    var chunkFailures: Int64 = 0

    private let lock = Mutex()
    private var meCalls: Int64 = 0
    private var taskCalls: Int64 = 0
    private var chunkCalls: Int64 = 0

    private func loginBody(token: String): String {
        "{\"code\":0,\"message\":\"\",\"data\":{\"token\":{\"token\":\"${token}\"}," +
            "\"user\":{\"id\":7,\"username\":\"alice\",\"isAdmin\":true}}}"
    }

    private func meBody(): String {
        "{\"code\":0,\"message\":\"\",\"data\":{\"user\":{\"id\":7,\"username\":\"${meUsername}\",\"isAdmin\":true}}}"
    }

    private func uploadTasksBody(status: String): String {
        let progress = if (status == "completed") {
            100
        } else {
            0
        }
        "{\"id\":42,\"status\":\"${status}\",\"progress\":${progress},\"message\":\"\",\"result\":\"\"}"
    }

    private func sseSnapshot(total: Int64): String {
        "event: snapshot\ndata: {\"v\":2,\"event_type\":\"snapshot\",\"data\":{\"tasks\":[],\"total\":${total}}}\n\n"
    }

    func meCallCount(): Int64 {
        synchronized(lock) {
            meCalls
        }
    }

    func taskCallCount(): Int64 {
        synchronized(lock) {
            taskCalls
        }
    }

    func chunkCallCount(): Int64 {
        synchronized(lock) {
            chunkCalls
        }
    }

    func handle(req: AppFakeRequest): AppFakeResponse {
        let path = req.path
        if (path == "/api/info") {
            return AppFakeResponse(200, body: "{\"name\":\"fake\",\"version\":\"1.0\"}")
        }
        if (req.method == "POST" && path == "/api/auth/login") {
            match (loginMode) {
                case "invalid" => return AppFakeResponse(401, body: "{\"code\":401,\"message\":\"invalid credentials\"}")
                case "totp" => return AppFakeResponse(202,
                    body: "{\"code\":202,\"message\":\"totp required\",\"data\":{\"requiresTotp\":true," +
                        "\"challengeId\":\"ch-1\",\"methods\":[\"totp\"]}}")
                case _ => return AppFakeResponse(200, body: loginBody("tok-1"))
            }
        }
        if (req.method == "POST" && path == "/api/auth/login/totp/verify") {
            return AppFakeResponse(200, body: loginBody("tok-totp"))
        }
        if (req.method == "GET" && path == "/api/auth/me") {
            synchronized(lock) {
                meCalls += 1
            }
            if (meMode == "fail") {
                return AppFakeResponse(401, body: "{\"code\":401,\"message\":\"session expired\"}")
            }
            return AppFakeResponse(200, body: meBody())
        }
        if (path.startsWith("/api/categories")) {
            return AppFakeResponse(200,
                body: "{\"code\":0,\"message\":\"\",\"data\":[" +
                    "{\"id\":1,\"catid\":\"cat1\",\"name\":\"分类一\",\"archive_count\":2}]}")
        }
        if (path.startsWith("/api/search")) {
            return AppFakeResponse(200,
                body: "{\"data\":[],\"page\":1,\"pageSize\":0,\"recordsFiltered\":0,\"recordsTotal\":0}")
        }
        if (req.method == "POST" && path == "/api/assets/upload/init") {
            match (uploadInitMode) {
                case "exists" => return AppFakeResponse(409,
                    body: "{\"code\":409,\"message\":\"file exists\"}")
                case "fail" => return AppFakeResponse(500,
                    body: "{\"code\":500,\"message\":\"upload backend unavailable\"}")
                case _ => return AppFakeResponse(200,
                    body: "{\"code\":0,\"message\":\"\",\"data\":{\"taskId\":42}}")
            }
        }
        if (req.method == "GET" && path == "/api/admin/taskpool/42") {
            let first = synchronized(lock) {
                taskCalls += 1
                taskCalls == 1
            }
            return AppFakeResponse(200, body: uploadTasksBody(if (first) {
                "running"
            } else {
                "completed"
            }))
        }
        if (req.method == "PUT" && path.startsWith("/api/assets/upload/chunk")) {
            let fail = synchronized(lock) {
                chunkCalls += 1
                if (chunkFailures > 0) {
                    chunkFailures -= 1
                    true
                } else {
                    false
                }
            }
            if (fail) {
                return AppFakeResponse(500, contentType: "text/plain", body: "transient")
            }
            return AppFakeResponse(200, body: "{\"code\":0,\"message\":\"\",\"data\":null}")
        }
        if (path.startsWith("/api/admin/taskpool/tasks")) {
            let total = if (path.contains("status=running")) {
                1
            } else {
                3
            }
            return AppFakeResponse(200, body: sseSnapshot(total), contentType: "text/event-stream")
        }
        // 未知端点：返回空 200，避免误触发 401 全局登出。
        AppFakeResponse(200, body: "{}")
    }
}

private func newSettings(url: String, token!: String = ""): (AppSettings, String) {
    let settings = AppSettings()
    let profile = settings.upsertServer("", "fake", url)
    profile.token = token
    profile.username = "alice"
    settings.activeServerId = profile.id
    (settings, profile.id)
}

private func newModel(settings: AppSettings, cacheDir: Path): AppModel {
    let prewarm: Future<?OfflineCache> = spawn {
        OfflineCache.open(cacheDir.toString())
    }
    AppModel(settings, persistSettings: {_ => ()}, offlineCachePrewarm: Some(prewarm))
}

private func pumpUntil(model: AppModel, timeoutMs: Int64, condition: () -> Bool): Bool {
    let started = MonoTime.now()
    while ((MonoTime.now() - started).toMilliseconds() < timeoutMs) {
        model.pump()
        if (condition()) {
            return true
        }
        sleep(Duration.millisecond * 10)
    }
    model.pump()
    condition()
}

private func pumpToLibrary(model: AppModel, timeoutMs: Int64): Bool {
    let reached = pumpUntil(model, timeoutMs, {=> model.pageTransitionPending || pageEquals(model.page.value, Page.Library)})
    if (model.pageTransitionPending) {
        model.commitPendingPage()
    }
    model.pump()
    reached && pageEquals(model.page.value, Page.Library)
}

private func closeApi(model: AppModel): Unit {
    match (model.api) {
        case Some(api) => api.close()
        case None => ()
    }
}

// ---- 登录状态机 ----

@Test
func loginSuccessTransitionsToLibraryAndStoresSession(): Unit {
    let fake = ModelFake()
    try (server = AppFakeServer({req => fake.handle(req)})) {
        let cacheDir = appTestTempDir()
        let (settings, profileId) = newSettings(server.url(""))
        let model = newModel(settings, cacheDir)
        model.loginSelected("alice", "secret")
        @Expect(model.loading.value, true)
        @Expect(model.loginError.value, "")
        @Expect(pumpToLibrary(model, 8000), true)
        @Expect(model.isAdmin.value, true)
        @Expect(model.api.isSome(), true)
        let profile = settings.profileById(profileId).getOrThrow()
        @Expect(profile.token, "tok-1")
        @Expect(profile.username, "alice")
        @Expect(settings.activeServerId, profileId)
        closeApi(model)
    }
}

@Test
func loginFailureKeepsLoginPageAndShowsInlineError(): Unit {
    let fake = ModelFake()
    fake.loginMode = "invalid"
    try (server = AppFakeServer({req => fake.handle(req)})) {
        let cacheDir = appTestTempDir()
        let (settings, profileId) = newSettings(server.url(""))
        let model = newModel(settings, cacheDir)
        model.loginSelected("alice", "wrong")
        let failed = pumpUntil(model, 5000, {=> !model.loading.value && model.loginError.value.size > 0})
        @Expect(failed, true)
        @Expect(pageEquals(model.page.value, Page.Login), true)
        @Expect(model.api.isNone(), true)
        @Expect(settings.profileById(profileId).getOrThrow().token, "")
        closeApi(model)
    }
}

@Test
func totpChallengeThenVerifyTransitionsToLibrary(): Unit {
    let fake = ModelFake()
    fake.loginMode = "totp"
    try (server = AppFakeServer({req => fake.handle(req)})) {
        let cacheDir = appTestTempDir()
        let (settings, profileId) = newSettings(server.url(""))
        let model = newModel(settings, cacheDir)
        model.loginSelected("alice", "secret")
        let challenged = pumpUntil(model, 5000, {=> model.totpChallengeId.value == "ch-1"})
        @Expect(challenged, true)
        @Expect(model.loading.value, false)
        @Expect(model.api.isNone(), true) // 202 不发布 api 实例
        @Expect(pageEquals(model.page.value, Page.Login), true)
        model.verifyTotp("123456", "")
        @Expect(pumpToLibrary(model, 8000), true)
        @Expect(model.totpChallengeId.value, "")
        let profile = settings.profileById(profileId).getOrThrow()
        @Expect(profile.token, "tok-totp")
        @Expect(model.api.isSome(), true)
        closeApi(model)
    }
}

// ---- 切服状态机 ----

@Test
func selectServerRestoresStoredSessionAndActivatesProfile(): Unit {
    let fake = ModelFake()
    fake.meUsername = "bob"
    try (server = AppFakeServer({req => fake.handle(req)})) {
        let cacheDir = appTestTempDir()
        let (settings, firstId) = newSettings(server.url(""), token: "tok-a")
        let second = settings.upsertServer("", "second", server.url(""))
        second.token = "tok-b"
        second.username = "bob"
        let model = newModel(settings, cacheDir)
        @Expect(model.selectedServerId.value, firstId)
        model.selectServer(second.id)
        @Expect(model.selectedServerId.value, second.id)
        @Expect(pumpToLibrary(model, 8000), true)
        @Expect(model.settings.activeServerId, second.id)
        @Expect(model.settings.profileById(second.id).getOrThrow().token, "tok-b")
        @Expect(fake.meCallCount(), 1)
        closeApi(model)
    }
}

@Test
func selectServerWithRejectedTokenClearsOnlyThatProfileSession(): Unit {
    let fake = ModelFake()
    fake.meMode = "fail"
    try (server = AppFakeServer({req => fake.handle(req)})) {
        let cacheDir = appTestTempDir()
        let (settings, _) = newSettings(server.url(""), token: "tok-a")
        let second = settings.upsertServer("", "second", server.url(""))
        second.token = "tok-bad"
        let model = newModel(settings, cacheDir)
        model.selectServer(second.id)
        let cleared = pumpUntil(model, 5000, {=> settings.profileById(second.id).getOrThrow().token.size == 0})
        @Expect(cleared, true)
        @Expect(pageEquals(model.page.value, Page.Login), true)
        @Expect(settings.profileById(second.id).getOrThrow().token, "")
        @Expect(settings.profileById(settings.activeServerId).getOrThrow().token, "")
        closeApi(model)
    }
}

@Test
func selectServerSameIdIsNoOp(): Unit {
    let fake = ModelFake()
    try (server = AppFakeServer({req => fake.handle(req)})) {
        let cacheDir = appTestTempDir()
        let (settings, profileId) = newSettings(server.url(""), token: "tok-a")
        let model = newModel(settings, cacheDir)
        model.selectServer(profileId)
        model.pump()
        @Expect(fake.meCallCount(), 0)
        closeApi(model)
    }
}

// ---- 上传任务状态机 ----

private func prepareUploadModel(server: AppFakeServer, cacheDir: Path): (AppModel, String, Path) {
    let (settings, _) = newSettings(server.url(""))
    let model = newModel(settings, cacheDir)
    model.api = Some(LanluApi(server.url("")))
    let category = CategoryItem()
    category.id = 1
    category.catid = "cat1"
    category.name = "分类一"
    let categories = ArrayList<CategoryItem>()
    categories.add(category)
    model.categories.value = categories
    model.uploadCategoryIndex.value = 0
    let fileDir = appTestTempDir()
    let archivePath = "${fileDir}/archive.zip"
    File.writeTo(Path(archivePath), Array<UInt8>(32, repeat: 5u8))
    (model, archivePath, fileDir)
}

private func uploadStatus(model: AppModel): String {
    if (model.uploadFiles.value.size == 0) {
        return ""
    }
    model.uploadFiles.value[0].status
}

@Test
func uploadRunsQueuedToSuccessThroughWorkerAndPump(): Unit {
    let fake = ModelFake()
    try (server = AppFakeServer({req => fake.handle(req)})) {
        let (model, archivePath, fileDir) = prepareUploadModel(server, appTestTempDir())
        model.addUploadPath(archivePath)
        @Expect(model.uploadFiles.value.size, 1)
        @Expect(uploadStatus(model), "queued")
        let finished = pumpUntil(model, 8000, {=> uploadStatus(model) == "success" || uploadStatus(model) == "error" ||
            uploadStatus(model) == "fileExists"})
        @Expect(finished, true)
        @Expect(uploadStatus(model), "success")
        @Expect(model.uploadFiles.value[0].progress, 100)
        @Expect(fake.chunkCallCount(), 1)
        closeApi(model)
        remove(fileDir, recursive: true)
    }
}

@Test
func uploadFileExistsMapsToDedicatedStatus(): Unit {
    let fake = ModelFake()
    fake.uploadInitMode = "exists"
    try (server = AppFakeServer({req => fake.handle(req)})) {
        let (model, archivePath, fileDir) = prepareUploadModel(server, appTestTempDir())
        model.addUploadPath(archivePath)
        let finished = pumpUntil(model, 5000, {=> uploadStatus(model) == "fileExists" || uploadStatus(model) == "error"})
        @Expect(finished, true)
        @Expect(uploadStatus(model), "fileExists")
        @Expect(model.uploadFiles.value[0].message.contains("exists"), true)
        closeApi(model)
        remove(fileDir, recursive: true)
    }
}

@Test
func uploadServerErrorMapsToErrorStatus(): Unit {
    let fake = ModelFake()
    fake.uploadInitMode = "fail"
    try (server = AppFakeServer({req => fake.handle(req)})) {
        let (model, archivePath, fileDir) = prepareUploadModel(server, appTestTempDir())
        model.addUploadPath(archivePath)
        let finished = pumpUntil(model, 5000, {=> uploadStatus(model) == "error"})
        @Expect(finished, true)
        @Expect(model.uploadFiles.value[0].message.size > 0, true)
        closeApi(model)
        remove(fileDir, recursive: true)
    }
}

// ---- 任务池 SSE 状态机 ----

@Test
func taskStreamSnapshotAppliesAndRestartByStatusResetsPage(): Unit {
    let fake = ModelFake()
    try (server = AppFakeServer({req => fake.handle(req)})) {
        let cacheDir = appTestTempDir()
        let (settings, _) = newSettings(server.url(""))
        let model = newModel(settings, cacheDir)
        model.api = Some(LanluApi(server.url("")))
        model.page.value = Page.Settings
        model.ensureTaskStream("all")
        let allApplied = pumpUntil(model, 5000, {
            => match (model.taskPage.value) {
                case Some(page) => page.total == 3
                case None => false
            }
        })
        @Expect(allApplied, true)
        model.restartTaskStream("running")
        @Expect(model.taskPage.value.isNone(), true)
        let runningApplied = pumpUntil(model, 5000, {
            => match (model.taskPage.value) {
                case Some(page) => page.total == 1
                case None => false
            }
        })
        @Expect(runningApplied, true)
        model.stopTaskStream()
        closeApi(model)
    }
}
