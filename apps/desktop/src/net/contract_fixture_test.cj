package lanlu_client_next.net

import std.fs.{File, Path}
import std.env.getVariable

/**
 * 契约 golden fixture 的桌面端锁（issue #24）。
 *
 * 与服务端 `apps/server/.../contract_fixture_test.cj` 使用同一批
 * `contracts/fixtures/v1/` 文件：服务端负责请求反序列化与响应序列化，
 * 桌面端负责消费响应 fixture，任一端字段漂移都会让测试失败。
 *
 * 路径默认按 cjpm test 的 CWD（apps/desktop）解析到仓库 contracts/；
 * 可用 LANLU_CONTRACT_FIXTURES 覆盖。
 */
func contractFixtureText(relative: String): String {
    let root = getVariable("LANLU_CONTRACT_FIXTURES") ?? "../../contracts/fixtures/v1"
    String.fromUtf8(File.readFrom(Path("${root}/${relative}")))
}

@Test
func contractLoginResponseFixtureParses(): Unit {
    let env = parseEnvelope(contractFixtureText("auth/login.response.json"))
    @Expect(env.code, 200)
    let data = JsonCodec.decode<LoginData>(env.dataRaw)
    @Expect(data.userId, 7)
    @Expect(data.username, "alice")
    @Expect(data.isAdmin, true)
    @Expect(data.token, "fixture" + "-token-" + "0001")
}

@Test
func contractSearchResponseFixtureParses(): Unit {
    let page = parseSearchPage(contractFixtureText("search/search.response.json"))
    @Expect(page.items.size, 1)
    @Expect(page.items[0].arcid, "a1")
    @Expect(page.items[0].tagsCsv, "tag1, ns:tag2")
    @Expect(page.items[0].coverAssetId, 42)
    @Expect(page.page, 1)
    @Expect(page.recordsTotal, 1)
}

@Test
func contractArchiveMetadataFixtureParses(): Unit {
    let meta = parseArchiveMeta(contractFixtureText("archive/metadata.response.json"))
    @Expect(meta.arcid, "a1")
    @Expect(meta.title, "Fixture Archive")
    @Expect(meta.tags.size, 2)
    @Expect(meta.coverAssetId, 42)
    @Expect(meta.size, 987654)
    @Expect(meta.pagecount, 30)
}

@Test
func contractTankoubonListFixtureParses(): Unit {
    let list = parseTankoubonList(contractFixtureText("tankoubons/list.response.json"))
    @Expect(list.size, 1)
    @Expect(list[0].id, "t1")
    @Expect(list[0].name, "Fixture Tankoubon")
    @Expect(list[0].archiveCount, 1)
    @Expect(list[0].totalPages, 30)
    @Expect(list[0].coverArcid, "a1")
    @Expect(list[0].coverAssetId, 42)
    @Expect(list[0].isfavorite, false)
}
