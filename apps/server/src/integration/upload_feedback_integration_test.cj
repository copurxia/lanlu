package lanlu.integration

import std.unittest.*
import std.unittest.testmacro.*
import std.collection.*
import std.convert.*
import std.fs.*
import csorm.{vtext}
import lanlu.shared.testing.*
import lanlu.shared.config.*
import lanlu.shared.utils.*
import lanlu.contexts.user.infrastructure.persistence.*
import lanlu.contexts.task.*
import lanlu.contexts.task.domain.*
import lanlu.contexts.task.infrastructure.persistence.*
import lanlu.infrastructure.kv.*

private func findJsonStringValue(body: String, key: String): String {
    let marker = "\"${key}\":\""
    match (body.indexOf(marker)) {
        case Some(idx) =>
            let rest = body[(idx + marker.size)..]
            match (rest.indexOf("\"")) {
                case Some(end) => return rest[0..end]
                case None => return ""
            }
        case None => return ""
    }
}

private func bearerHeaders(token: String, contentType!: String = ""): Array<(String, String)> {
    let headers = ArrayList<(String, String)>()
    headers.add(("Authorization", "Bearer ${token}"))
    if (contentType.size > 0) {
        headers.add(("Content-Type", contentType))
    }
    headers.toArray()
}

private func buildInitBody(filename: String, fileSize: Int64, chunkSize: Int64, totalChunks: Int64, checksum: String): String {
    return "{\"filename\":\"${filename}\",\"filesize\":${fileSize},\"chunk_size\":${chunkSize},\"total_chunks\":${totalChunks},\"category_id\":\"CAT_IT_UPLOAD\",\"target_type\":\"archive\",\"target_id\":\"\",\"overwrite\":true,\"content_type\":\"application/zip\",\"file_checksum\":\"${checksum}\"}"
}

private func resetUploadDir(taskIdStr: String): Unit {
    let dir = Path("./data/cache/task/${taskIdStr}")
    try {
        if (exists(dir)) {
            remove(dir, recursive: true)
        }
    } catch (_: Exception) {}
    Directory.create(dir, recursive: true)
    let part = File(Path("./data/cache/task/${taskIdStr}/final.part"), Write)
    try {
        part.flush()
    } finally {
        part.close()
    }
}

@Test
@Tag[Integration]
func uploadFeedbackInitVisibilityAndChecksumTest(): Unit {
    withTestServer({ ts =>
        let db = match (ts.database()) {
            case Some(handle) => handle
            case None => throw Exception("test database handle missing")
        }
        @Assert(LocalKVService.initializeFromSettings())
        let catid = "CAT_IT_UPLOAD"
        let scanPath = "/tmp/lanlu-it-upload-scan-${ts.schema}"
        db.execRaw(
            "INSERT INTO categories (catid, name, scan_path) VALUES ('CAT_IT_UPLOAD','it upload','${scanPath}') ON CONFLICT DO NOTHING",
            []
        )

        let contentLen = 10000
        let chunkSize = 4096
        let totalChunks = (contentLen + chunkSize - 1) / chunkSize
        let content = Array<UInt8>(contentLen, { i => 65 + UInt8(i % 26) })
        let contentStr = String.fromUtf8(content)
        let contentSha = AuthUtils.sha256Hex(contentStr)

        // 非法校验和必须在 init 阶段被拒绝，而不是静默忽略
        let badInit = ts.postJson(
            "/api/assets/upload/init",
            buildInitBody("it_bad_checksum.cbz", contentLen, chunkSize, totalChunks, "deadbeef-not-sha256"),
            token: ts.userToken
        )
        @Expect(badInit.status, 400u16)

        let initResp = ts.postJson(
            "/api/assets/upload/init",
            buildInitBody("it_upload_feedback.cbz", contentLen, chunkSize, totalChunks, "sha256:${contentSha}"),
            token: ts.userToken
        )
        @Expect(initResp.status, 200u16)
        let taskIdStr = findJsonStringValue(initResp.body, "taskId")
        @Assert(taskIdStr.size > 0)
        let taskId = Int64.parse(taskIdStr)
        resetUploadDir(taskIdStr)
        @Assert(initResp.body.contains("\"fileSize\":${contentLen}"))
        @Assert(initResp.body.contains("\"totalChunks\":${totalChunks}"))
        @Assert(initResp.body.contains("\"checksumAlgorithm\":\"sha256\""))
        @Assert(initResp.body.contains(contentSha))

        // 普通用户只能看到自己的任务；其他用户 403；管理员仍可访问
        let ownerDetail = ts.get("/api/admin/taskpool/${taskIdStr}", token: ts.userToken)
        @Expect(ownerDetail.status, 200u16)
        let adminDetail = ts.get("/api/admin/taskpool/${taskIdStr}", token: ts.adminToken)
        @Expect(adminDetail.status, 200u16)
        let ownerList = ts.get("/api/admin/taskpool/tasks?page=1&pageSize=1", token: ts.userToken)
        @Expect(ownerList.status, 403u16)

        // 第二个普通用户
        let otherName = "it_other_${ts.schema}"
        let otherUserId = match (UserDao.createUser(otherName, "ItPassw0rdOther1!", AuthConfig.tokenPepper, false)) {
            case Some(id) => id
            case None => throw Exception("failed to create other user")
        }
        let otherToken = match (UserTokenDao.createToken(otherUserId, "it-other", "api", AuthConfig.tokenPepper)) {
            case Some(created) => created.token
            case None => throw Exception("failed to create other token")
        }
        let otherDetail = ts.get("/api/admin/taskpool/${taskIdStr}", token: otherToken)
        @Expect(otherDetail.status, 403u16)

        // 让上传任务进入 running（TaskPool 不随测试基座启动）
        let marked = TaskDao.updateTaskStatus(taskId, TaskStatus.Running, "it running", 0)
        @Assert(marked)

        // 跨用户分片/取消均被拒绝
        let crossChunk = ts.app.handleForTest(
            "PUT",
            "/api/assets/upload/chunk?taskId=${taskIdStr}&chunkIndex=0&totalChunks=${totalChunks}",
            body: contentStr[0..chunkSize],
            headers: bearerHeaders(otherToken, contentType: "application/octet-stream")
        )
        @Expect(crossChunk.status, 403u16)
        let crossCancel = ts.app.handleForTest(
            "DELETE",
            "/api/assets/upload/${taskIdStr}",
            headers: bearerHeaders(otherToken)
        )
        @Expect(crossCancel.status, 403u16)

        // 分片长度/校验和不匹配时不推进 KV
        let shortChunk = ts.app.handleForTest(
            "PUT",
            "/api/assets/upload/chunk?taskId=${taskIdStr}&chunkIndex=0&totalChunks=${totalChunks}",
            body: contentStr[0..(chunkSize - 10)],
            headers: bearerHeaders(ts.userToken, contentType: "application/octet-stream")
        )
        @Expect(shortChunk.status, 400u16)
        let wrongSumHeaders = ArrayList<(String, String)>()
        wrongSumHeaders.add(("Authorization", "Bearer ${ts.userToken}"))
        wrongSumHeaders.add(("Content-Type", "application/octet-stream"))
        wrongSumHeaders.add(("X-Chunk-Sha256", "0000000000000000000000000000000000000000000000000000000000000000"))
        let wrongChunkSum = ts.app.handleForTest(
            "PUT",
            "/api/assets/upload/chunk?taskId=${taskIdStr}&chunkIndex=0&totalChunks=${totalChunks}",
            body: contentStr[0..chunkSize],
            headers: wrongSumHeaders.toArray()
        )
        @Expect(wrongChunkSum.status, 400u16)

        let firstChunk = contentStr[0..chunkSize]
        let firstChunkSha = AuthUtils.sha256Hex(firstChunk)
        let okHeaders = ArrayList<(String, String)>()
        okHeaders.add(("Authorization", "Bearer ${ts.userToken}"))
        okHeaders.add(("Content-Type", "application/octet-stream"))
        okHeaders.add(("X-Chunk-Sha256", firstChunkSha))
        let chunk0 = ts.app.handleForTest(
            "PUT",
            "/api/assets/upload/chunk?taskId=${taskIdStr}&chunkIndex=0&totalChunks=${totalChunks}",
            body: firstChunk,
            headers: okHeaders.toArray()
        )
        @Expect(chunk0.status, 200u16)
        @Assert(chunk0.body.contains("\"uploadedChunks\":1"))
        @Assert(chunk0.body.contains("\"etag\":\"${firstChunkSha}\""))
        @Assert(chunk0.body.contains("\"progress\":40"))

        // 重复分片返回完整状态与同一 ETag，不再是空对象
        let dup = ts.app.handleForTest(
            "PUT",
            "/api/assets/upload/chunk?taskId=${taskIdStr}&chunkIndex=0&totalChunks=${totalChunks}",
            body: firstChunk,
            headers: okHeaders.toArray()
        )
        @Expect(dup.status, 200u16)
        @Assert(dup.body.contains("\"duplicate\":true"))
        @Assert(dup.body.contains("\"uploadedChunks\":1"))
        @Assert(dup.body.contains(firstChunkSha))

        // 上传完最后一块前先测一次错误整文件校验和的失败路径
        let badInit2 = ts.postJson(
            "/api/assets/upload/init",
            buildInitBody("it_upload_badsum.cbz", contentLen, chunkSize, totalChunks, "sha256:" + String.fromUtf8(Array<UInt8>(64, {_ => 97}))),
            token: ts.userToken
        )
        @Expect(badInit2.status, 200u16)
        let badTaskIdStr = findJsonStringValue(badInit2.body, "taskId")
        let badTaskId = Int64.parse(badTaskIdStr)
        resetUploadDir(badTaskIdStr)
        @Assert(TaskDao.updateTaskStatus(badTaskId, TaskStatus.Running, "it running", 0))
        var badLastStatus = 200u16
        var badLastBody = ""
        for (i in 0..totalChunks) {
            let start = i * chunkSize
            let end = if (start + chunkSize < contentLen) { start + chunkSize } else { contentLen }
            let resp = ts.app.handleForTest(
                "PUT",
                "/api/assets/upload/chunk?taskId=${badTaskIdStr}&chunkIndex=${i}&totalChunks=${totalChunks}",
                body: contentStr[start..end],
                headers: bearerHeaders(ts.userToken, contentType: "application/octet-stream")
            )
            badLastStatus = resp.status
            badLastBody = resp.body
        }
        @Expect(badLastStatus, 400u16)
        @Assert(badLastBody.contains("\"checksumStatus\":\"mismatch\""))
        let failedTask = TaskDao.getTaskDataById(badTaskId)
        @Expect(failedTask.status, "failed")
        @Assert(!exists(Path("./data/cache/task/${badTaskIdStr}")))

        // 正确整文件校验和：最后一块完成 handoff
        var lastStatus = 200u16
        var lastBody = ""
        for (i in 1..totalChunks) {
            let start = i * chunkSize
            let end = if (start + chunkSize < contentLen) { start + chunkSize } else { contentLen }
            let resp = ts.app.handleForTest(
                "PUT",
                "/api/assets/upload/chunk?taskId=${taskIdStr}&chunkIndex=${i}&totalChunks=${totalChunks}",
                body: contentStr[start..end],
                headers: bearerHeaders(ts.userToken, contentType: "application/octet-stream")
            )
            lastStatus = resp.status
            lastBody = resp.body
        }
        @Expect(lastStatus, 200u16)
        @Assert(lastBody.contains("\"complete\":true"))
        @Assert(lastBody.contains("\"progress\":100"))
        @Assert(lastBody.contains("\"checksumStatus\":\"verified\""))
        @Assert(lastBody.contains("\"processTaskId\":"))
        try {
            remove(Path("./data/cache/task/${taskIdStr}"), recursive: true)
        } catch (_: Exception) {}

        // 取消自己的上传：标记 failed 并清理临时目录
        let cancelInit = ts.postJson(
            "/api/assets/upload/init",
            buildInitBody("it_upload_cancel.cbz", contentLen, chunkSize, totalChunks, ""),
            token: ts.userToken
        )
        @Expect(cancelInit.status, 200u16)
        let cancelTaskIdStr = findJsonStringValue(cancelInit.body, "taskId")
        let cancelTaskId = Int64.parse(cancelTaskIdStr)
        resetUploadDir(cancelTaskIdStr)
        @Assert(TaskDao.updateTaskStatus(cancelTaskId, TaskStatus.Running, "it running", 0))
        let cancelResp = ts.app.handleForTest(
            "DELETE",
            "/api/assets/upload/${cancelTaskIdStr}",
            headers: bearerHeaders(ts.userToken)
        )
        @Expect(cancelResp.status, 200u16)
        @Assert(cancelResp.body.contains("\"canceled\":true"))
        @Assert(TaskDao.getTaskDataById(cancelTaskId).status == "failed")
        @Assert(!exists(Path("./data/cache/task/${cancelTaskIdStr}")))
    })
}
