package lanlu.integration

import std.unittest.*
import std.unittest.testmacro.*
import csorm.{vtext}
import lanlu.shared.testing.*
import lanlu.contexts.tankoubon.infrastructure.persistence.TankoubonDao
import lanlu.contexts.metadata.infrastructure.persistence.MetadataDao
import lanlu.contexts.tag.infrastructure.persistence.TagDao

/**
 * 合集列表「整段 result 缓存」的失效契约测试。
 *
 * 为什么不断言 HTTP 响应的新鲜度：集成测试基座不初始化 RocksDB（`LocalKVService.getStore()`
 * 返回 None），`PersistentCacheService` 是 no-op，列表缓存根本不落盘——端到端新鲜度断言会是
 * 空验证（改前改后都必然通过）。因此这里断言**缓存 key 的数据派生指纹必须随每次写入变化**：
 * 只要指纹变化，任何漏 bump 版本号的写路径都无法让缓存继续返回旧数据。
 * 版本号 bump 本身与端到端实时性由本地真实服务探针验证（见 docs/api-loadtest-report.md）。
 *
 * 覆盖的写路径（对应审计缺口编号）：
 * - A-1 合集标题/简介/标签（`applyRootMetadataAndTags("tankoubon", …)`）
 * - D-1 成员归档标签（合集 tags = 自身标签 + 成员归档标签）
 * - A-3 仅 touch `updated_at`
 * - D-2 标签合并（改写 `metadata_tags`）
 */
@Test
@Tag[Integration]
func tankoubonListCacheFingerprintChangesOnEveryWritePathTest(): Unit {
    withTestServer({ ts =>
        let db = match (ts.database()) {
            case Some(handle) => handle
            case None => throw Exception("test database handle missing")
        }

        db.execRaw("INSERT INTO categories (catid, name, scan_path) VALUES ('CAT_LC','lc','/tmp') ON CONFLICT DO NOTHING", [])
        let arcid = "ARC_LC_INVALIDATION"
        db.execRaw("""
            INSERT INTO archives (arcid, filename, category_id, relative_path, pagecount, thumbhash, file_size)
            VALUES ($1, 'lc_fixture.zip', (SELECT id FROM categories WHERE catid='CAT_LC'), '', 3, 'th', 1024)
        """, [vtext(arcid)])

        let tankoubonId = TankoubonDao.createTankoubon("LC_INIT_TITLE")
        @Assert(tankoubonId.size > 0)
        let added = TankoubonDao.addArchiveToTankoubon(tankoubonId, arcid, 1)
        @Assert(added)

        let baseline = TankoubonDao.getListCacheFingerprint()
        @Assert(baseline.size > 0)

        // A-1：合集标题/简介/自身标签
        let titleOk = MetadataDao.applyRootMetadataAndTags("tankoubon", tankoubonId, "LC_TITLE_V2", "LC_SUMMARY_V2",
            tags: Some(["lc_tag_a"]))
        @Assert(titleOk)
        let afterTitle = TankoubonDao.getListCacheFingerprint()
        @Assert(baseline != afterTitle)

        // D-1：成员归档标签（会传导到合集 tags）
        let archiveOk = MetadataDao.applyRootMetadataAndTags("archive", arcid, "LC_ARCHIVE_TITLE", "",
            tags: Some(["lc_tag_b"]))
        @Assert(archiveOk)
        let afterArchiveTags = TankoubonDao.getListCacheFingerprint()
        @Assert(afterTitle != afterArchiveTags)

        // A-3：只 touch updated_at
        let touched = MetadataDao.touchRootMetadataObject("tankoubon", tankoubonId)
        @Assert(touched)
        let afterTouch = TankoubonDao.getListCacheFingerprint()
        @Assert(afterArchiveTags != afterTouch)

        // D-2：标签合并（把归档上的 lc_tag_b 合并到合集的 lc_tag_a）
        let sourceId = db.rawOne<Int64>("SELECT id FROM tags WHERE namespace = '' AND name = $1",
            [vtext("lc_tag_b")], { r => r.getOrNullInt64(0) ?? 0 }) ?? 0
        let targetId = db.rawOne<Int64>("SELECT id FROM tags WHERE namespace = '' AND name = $1",
            [vtext("lc_tag_a")], { r => r.getOrNullInt64(0) ?? 0 }) ?? 0
        @Assert(sourceId > 0)
        @Assert(targetId > 0)
        let merged = TagDao.mergeById(sourceId, targetId, false)
        @Assert(merged)
        let afterMerge = TankoubonDao.getListCacheFingerprint()
        @Assert(afterTouch != afterMerge)

        // 兜底：写入本身必须落库（无缓存环境下也成立，防止「指纹变了但数据没写进去」）。
        let response = ts.get("/api/tankoubons", token: ts.userToken)
        @Expect(response.status, 200u16)
        @Assert(response.body.contains("LC_TITLE_V2"))
        @Assert(response.body.contains("lc_tag_a"))
    })
}
