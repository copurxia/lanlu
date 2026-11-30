package lanlu_client_next.net

import qwest.{HttpTimeoutException}
import std.collection.ArrayList
import std.fs.{File, Path, remove}
import std.sync.Mutex
import std.time.MonoTime

// ---- 纯策略：退避/可重试状态 ----

@Test
func retryPolicyUsesExponentialBackoffAndCap(): Unit {
    let policy = RetryPolicy(3, baseDelayMs: 1000, maxDelayMs: 8000)
    @Expect(policy.delayMs(0), 0)
    @Expect(policy.delayMs(1), 1000)
    @Expect(policy.delayMs(2), 2000)
    @Expect(policy.delayMs(3), 4000)
    @Expect(policy.delayMs(4), 8000)
    @Expect(policy.delayMs(9), 8000)
}

@Test
func retryPolicyOnlyRetriesTransientHttpStatuses(): Unit {
    let policy = RetryPolicy(3)
    @Expect(policy.shouldRetry(408u16, 0), true)
    @Expect(policy.shouldRetry(429u16, 0), true)
    @Expect(policy.shouldRetry(500u16, 0), true)
    @Expect(policy.shouldRetry(503u16, 0), true)
    @Expect(policy.shouldRetry(400u16, 0), false)
    @Expect(policy.shouldRetry(401u16, 0), false)
    @Expect(policy.shouldRetry(404u16, 0), false)
    // 次数用尽：即使 500 也不再重试。
    @Expect(policy.shouldRetry(500u16, 3), false)
}

// ---- 假时钟 ----

private class SleepRecorder {
    private let lock = Mutex()
    private let values = ArrayList<Int64>()

    func sleep(duration: Duration): Unit {
        synchronized(lock) {
            values.add(duration.toMilliseconds())
        }
    }

    func snapshot(): ArrayList<Int64> {
        synchronized(lock) {
            values.clone()
        }
    }
}

private class RetryServerState {
    private let lock = Mutex()
    private var chunkCalls: Int64 = 0
    private var taskCalls: Int64 = 0

    func nextChunkStatus(): UInt16 {
        synchronized(lock) {
            chunkCalls += 1
            if (chunkCalls <= 2) {
                500u16
            } else {
                200u16
            }
        }
    }

    // 固定状态（4xx）用例也要计入请求次数：状态不走 nextChunkStatus 的重试分支。
    func recordChunk(): Unit {
        synchronized(lock) {
            chunkCalls += 1
        }
    }

    func nextTaskStatus(): String {
        synchronized(lock) {
            taskCalls += 1
            if (taskCalls == 1) {
                "running"
            } else {
                "completed"
            }
        }
    }

    func chunks(): Int64 {
        synchronized(lock) {
            chunkCalls
        }
    }

    func tasks(): Int64 {
        synchronized(lock) {
            taskCalls
        }
    }
}

private func uploadInitBody(): String {
    "{\"code\":0,\"message\":\"\",\"data\":{\"taskId\":42}}"
}

private func uploadTaskBody(status: String): String {
    let progress = if (status == "completed") {
        100
    } else {
        0
    }
    "{\"id\":42,\"status\":\"${status}\",\"progress\":${progress},\"message\":\"\",\"result\":\"\"}"
}

private func makeUploadServer(state: RetryServerState, chunkStatus!: ?UInt16 = None): FakeHttpServer {
    FakeHttpServer({ req =>
        if (req.method == "POST" && req.path == "/api/assets/upload/init") {
            FakeHttpResponse(200, body: uploadInitBody())
        } else if (req.method == "GET" && req.path == "/api/admin/taskpool/42") {
            FakeHttpResponse(200, body: uploadTaskBody(state.nextTaskStatus()))
        } else if (req.method == "PUT" && req.path.startsWith("/api/assets/upload/chunk")) {
            let status = match (chunkStatus) {
                case Some(fixed) =>
                    state.recordChunk()
                    fixed
                case None => state.nextChunkStatus()
            }
            if (status == 200u16) {
                FakeHttpResponse(200, body: "{\"code\":0,\"message\":\"\",\"data\":null}")
            } else {
                FakeHttpResponse(status, contentType: "text/plain", body: "transient")
            }
        } else {
            FakeHttpResponse(404, contentType: "text/plain", body: "unexpected ${req.method} ${req.path}")
        }
    })
}

@Test
func uploadChunkRetriesTransientErrorsWithFakeClock(): Unit {
    let dir = testTempDir()
    let archivePath = "${dir}/archive.zip"
    File.writeTo(Path(archivePath), Array<UInt8>(64, repeat: 7u8))
    let state = RetryServerState()
    let recorder = SleepRecorder()
    try (server = makeUploadServer(state)) {
        let api = LanluApi(server.url(""), sleepFn: {d => recorder.sleep(d)})
        let result = api.uploadArchive(archivePath, 1, false, { _, _, _ => () })
        @Expect(result.success, true)
        @Expect(result.taskId, 42)
        // 500 → 500 → 200：两次重试，退避 1s/2s 由假时钟记录，测试本身不 sleep。
        @Expect(state.chunks(), 3)
        @Expect(state.tasks(), 2)
        let sleeps = recorder.snapshot()
        @Expect(sleeps.size, 2)
        @Expect(sleeps[0], 1000)
        @Expect(sleeps[1], 2000)
        api.close()
    }
    remove(dir, recursive: true)
}

@Test
func uploadChunkDoesNotRetryClientError(): Unit {
    let dir = testTempDir()
    let archivePath = "${dir}/archive.zip"
    File.writeTo(Path(archivePath), Array<UInt8>(64, repeat: 9u8))
    let state = RetryServerState()
    let recorder = SleepRecorder()
    try (server = makeUploadServer(state, chunkStatus: Some(404u16))) {
        let api = LanluApi(server.url(""), sleepFn: {d => recorder.sleep(d)})
        var failed = false
        try {
            let _ = api.uploadArchive(archivePath, 1, false, { _, _, _ => () })
        } catch (_: Exception) {
            failed = true
        }
        @Expect(failed, true)
        @Expect(state.chunks(), 1) // 4xx 不重试
        @Expect(recorder.snapshot().size, 0)
        api.close()
    }
    remove(dir, recursive: true)
}

// ---- read timeout + 离线回退 ----

@Test
func lanluApiReadTimeoutFiresAgainstStalledServer(): Unit {
    try (server = FakeHttpServer({ _ =>
        FakeHttpResponse(200, body: "{\"name\":\"slow\"}", stallMs: 900)
    })) {
        let api = LanluApi(server.url(""), readTimeout: Duration.millisecond * 150)
        let started = MonoTime.now()
        var timedOut = false
        try {
            let _ = api.info()
        } catch (_: HttpTimeoutException) {
            timedOut = true
        }
        let elapsedMs = (MonoTime.now() - started).toMilliseconds()
        @Expect(timedOut, true)
        // 证明是「等响应等到超时」，不是立即失败。
        @Expect(elapsedMs >= 100, true)
        @Expect(elapsedMs < 5000, true)
        api.close()
    }
}

private class CategoryPhase {
    private let lock = Mutex()
    private var calls: Int64 = 0
    private var fallback = false

    func nextIsSlow(): Bool {
        synchronized(lock) {
            calls += 1
            calls > 1
        }
    }

    func callsSeen(): Int64 {
        synchronized(lock) {
            calls
        }
    }

    func markFallback(): Unit {
        synchronized(lock) {
            fallback = true
        }
    }

    func fallbackSeen(): Bool {
        synchronized(lock) {
            fallback
        }
    }
}

@Test
func readTimeoutFallsBackToCachedResponse(): Unit {
    let cacheDir = testTempDir()
    let cache = OfflineCache.open(cacheDir.toString()).getOrThrow()
    let phase = CategoryPhase()
    let categoryBody = "{\"code\":0,\"message\":\"\",\"data\":[" +
        "{\"id\":1,\"catid\":\"cat1\",\"name\":\"分类一\",\"archive_count\":2}]}"
    try (server = FakeHttpServer({ req =>
        if (req.path.startsWith("/api/categories")) {
            if (phase.nextIsSlow()) {
                FakeHttpResponse(200, body: categoryBody, stallMs: 900)
            } else {
                FakeHttpResponse(200, body: categoryBody)
            }
        } else {
            FakeHttpResponse(404, contentType: "text/plain", body: "unexpected")
        }
    })) {
        let api = LanluApi(server.url(""),
            readTimeout: Duration.millisecond * 150,
            offlineCache: Some(cache),
            serverHash: "srv",
            accountScope: "acct",
            onOfflineFallback: {=> phase.markFallback()})
        let first = api.categories()
        @Expect(first.size, 1)
        @Expect(first[0].name, "分类一")
        // 第二次：服务端故意拖过 readTimeout，客户端应回退到第一次写入的响应快照。
        let second = api.categories()
        @Expect(second.size, 1)
        @Expect(second[0].catid, "cat1")
        @Expect(phase.fallbackSeen(), true)
        @Expect(phase.callsSeen(), 2)
        api.close()
    }
    cache.close()
    remove(cacheDir, recursive: true)
}
