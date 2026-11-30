package lanlu.integration

import std.unittest.*
import std.unittest.testmacro.*
import std.io.{ByteBuffer, readToEnd}
import stdx.encoding.json.stream.*
import csorm.{vtext}
import lanlu.shared.testing.*

private func loginRequestBody(username: String, password: String): String {
    let out = ByteBuffer()
    let w = JsonWriter(out)
    w.startObject()
    w.writeName("username").writeValue(username)
    w.writeName("password").writeValue(password)
    w.writeName("tokenName").writeValue("it-login")
    w.endObject()
    w.flush()
    String.fromUtf8(readToEnd(out))
}

/**
 * P0 路由/控制器 L2 集成测试（issue #25）。
 *
 * 每个用例走 `bootstrapForTest` 的独立 schema + 真实 TCP（ignite `handleForTest`），
 * 覆盖完整中间件链（request-id/recover/auth）与静态 DAO → 真 PG。
 * 标记 Integration：CI 中先 non-blocking 一周（见 .gitea/workflows/build.yaml）。
 */
@Test
@Tag[Integration]
func p0AuthMiddlewareAnonymous401AndAdmin403Test(): Unit {
    withTestServer({ ts =>
        let anonymous = ts.get("/api/auth/me")
        @Expect(anonymous.status, 401u16)
        @Assert(anonymous.body.contains("This API is protected and requires login."))

        let me = ts.get("/api/auth/me", token: ts.userToken)
        @Expect(me.status, 200u16)
        @Assert(me.body.contains(ts.username))
        @Assert(me.body.contains("\"isAdmin\":false"))

        let forbidden = ts.get("/api/auth/admin/users", token: ts.userToken)
        @Expect(forbidden.status, 403u16)
        @Assert(forbidden.body.contains("Administrator privileges required"))

        let adminOk = ts.get("/api/auth/admin/users", token: ts.adminToken)
        @Expect(adminOk.status, 200u16)
        @Assert(adminOk.body.contains(ts.adminUsername))
    })
}

@Test
@Tag[Integration]
func p0AuthLoginIssuesTokenTest(): Unit {
    withTestServer({ ts =>
        let body = loginRequestBody(ts.adminUsername, ts.adminPassword)
        let response = ts.postJson("/api/auth/login", body)
        @Expect(response.status, 200u16)
        @Assert(response.body.contains("\"token\""))
        @Assert(response.body.contains("\"username\":\"${ts.adminUsername}\""))
    })
}

@Test
@Tag[Integration]
func p0ArchiveMetadataNotFoundTest(): Unit {
    withTestServer({ ts =>
        let response = ts.get("/api/archives/ARC_ISSUE25_MISSING/metadata", token: ts.userToken)
        @Expect(response.status, 404u16)
        @Assert(response.body.contains("Archive not found"))
    })
}

@Test
@Tag[Integration]
func p0ArchiveSearchFindsSeededArchiveTest(): Unit {
    withTestServer({ ts =>
        let db = match (ts.database()) {
            case Some(handle) => handle
            case None => throw Exception("test database handle missing")
        }
        let arcid = "ARC_ISSUE25_SEARCH"
        db.execRaw("INSERT INTO categories (catid, name, scan_path) VALUES ('CAT_ISSUE25','issue25','/tmp') ON CONFLICT DO NOTHING", [])
        db.execRaw("""
            INSERT INTO archives (arcid, filename, category_id, relative_path, pagecount, thumbhash, file_size)
            VALUES ($1, 'issue25_search_fixture.zip', (SELECT id FROM categories WHERE catid='CAT_ISSUE25'), '', 3, 'th', 1024)
        """, [vtext(arcid)])

        let response = ts.get("/api/search?filter=ISSUE25&page=1&pageSize=10", token: ts.userToken)
        @Expect(response.status, 200u16)
        @Assert(response.body.contains("\"recordsFiltered\""))
        @Assert(response.body.contains(arcid))
    })
}

@Test
@Tag[Integration]
func p0TankoubonListEmptySchemaTest(): Unit {
    withTestServer({ ts =>
        let response = ts.get("/api/tankoubons", token: ts.userToken)
        @Expect(response.status, 200u16)
        @Assert(response.body.contains("\"filtered\":0"))
        @Assert(response.body.contains("\"result\":[]"))
        @Assert(response.body.contains("\"total\":0"))
    })
}

@Test
@Tag[Integration]
func p0AssetNotFoundTest(): Unit {
    withTestServer({ ts =>
        let response = ts.get("/api/assets/999999999", token: ts.userToken)
        @Expect(response.status, 404u16)
        @Assert(response.body.contains("asset not found"))
    })
}

@Test
@Tag[Integration]
func p0SmartFilterEnabledListTest(): Unit {
    withTestServer({ ts =>
        let response = ts.get("/api/smart_filters", token: ts.userToken)
        @Expect(response.status, 200u16)
        // V001 会种入 3 个默认启用的智能分类（未读/无标签/最近一周）。
        @Assert(response.body.contains("\"items\":["))
        @Assert(response.body.contains("未读档案"))
    })
}
