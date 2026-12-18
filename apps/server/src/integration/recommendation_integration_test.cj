package lanlu.integration

import std.unittest.*
import std.unittest.testmacro.*
import csorm.{Value, vtext, vint}
import lanlu.shared.config.*
import lanlu.shared.testing.*

private func recScalarInt64(sql: String, params: Array<Value>): Int64 {
    match (DatabaseConfig.getDatabase()) {
        case Some(db) => return db.rawOne<Int64>(sql, params, { r => r.getOrNullInt64(0) ?? 0 }) ?? 0
        case None => return 0
    }
}

private func cleanupRecommendationFixture(arcids: Array<String>, catids: Array<String>): Unit {
    match (DatabaseConfig.getDatabase()) {
        case Some(db) =>
            for (arcid in arcids) {
                try { db.execRaw("DELETE FROM archives WHERE arcid = $1", [vtext(arcid)]) } catch (_: Exception) {}
                try { db.execRaw("DELETE FROM metadata_objects WHERE entity_type='archive' AND entity_id = $1", [vtext(arcid)]) } catch (_: Exception) {}
            }
            for (catid in catids) {
                try { db.execRaw("DELETE FROM categories WHERE catid = $1", [vtext(catid)]) } catch (_: Exception) {}
            }
        case None => ()
    }
}

/**
 * 相关推荐 SQL 下推回归：
 * - seed 与候选没有任何公共标签、且 seed 是分类中唯一归档时，仍应返回其它已启用归档；
 * - 覆盖 string_to_array + unnest 修复（此前 btrim(text[]) 让查询异常并静默返回空）。
 */
@Test
func archiveRelatedRecommendationsFallbackWhenCategoryHasSingleArchiveTest() {
    withTestServer({ ts =>
        let seedArc = "ARC_REC_SINGLE_SEED"
        let otherArc = "ARC_REC_OTHER"
        cleanupRecommendationFixture([seedArc, otherArc], ["CAT_REC_SINGLE", "CAT_REC_OTHER"])
        match (DatabaseConfig.getDatabase()) {
            case None => throw Exception("test database handle missing")
            case Some(db) =>
                db.execRaw("INSERT INTO categories (catid, name, scan_path) VALUES ('CAT_REC_SINGLE','单本分类','/tmp') ON CONFLICT DO NOTHING", [])
                db.execRaw("INSERT INTO categories (catid, name, scan_path) VALUES ('CAT_REC_OTHER','其它分类','/tmp') ON CONFLICT DO NOTHING", [])
                db.execRaw("""
                    INSERT INTO archives (arcid, filename, category_id, relative_path, pagecount, thumbhash, file_size)
                    VALUES ($1, 'rec_seed.zip', (SELECT id FROM categories WHERE catid='CAT_REC_SINGLE'), '', 3, 'th', 1024)
                """, [vtext(seedArc)])
                db.execRaw("""
                    INSERT INTO archives (arcid, filename, category_id, relative_path, pagecount, thumbhash, file_size)
                    VALUES ($1, 'rec_other.zip', (SELECT id FROM categories WHERE catid='CAT_REC_OTHER'), '', 3, 'th', 1024)
                """, [vtext(otherArc)])
                db.execRaw("""
                    INSERT INTO metadata_objects (entity_type, entity_id, title, description)
                    VALUES ('archive', $1, '单本分类种子', 'seed')
                    ON CONFLICT (entity_type, entity_id) DO UPDATE SET title = EXCLUDED.title
                """, [vtext(seedArc)])
                db.execRaw("""
                    INSERT INTO metadata_objects (entity_type, entity_id, title, description)
                    VALUES ('archive', $1, '其它分类候选', 'other')
                    ON CONFLICT (entity_type, entity_id) DO UPDATE SET title = EXCLUDED.title
                """, [vtext(otherArc)])
                let seedMetaId = recScalarInt64("SELECT id FROM metadata_objects WHERE entity_type='archive' AND entity_id = $1", [vtext(seedArc)])
                let otherMetaId = recScalarInt64("SELECT id FROM metadata_objects WHERE entity_type='archive' AND entity_id = $1", [vtext(otherArc)])
                db.execRaw("INSERT INTO metadata_tags (metadata_id, tag) VALUES ($1, 'seed-only-tag') ON CONFLICT DO NOTHING", [vint(seedMetaId)])
                db.execRaw("INSERT INTO metadata_tags (metadata_id, tag) VALUES ($1, 'other-only-tag') ON CONFLICT DO NOTHING", [vint(otherMetaId)])

                let response = ts.get("/api/recommendations?scene=archive_related&archive_id=${seedArc}&count=8&lang=zh", token: ts.userToken)
                @Expect(response.status, 200u16)
                @Assert(response.body.contains(otherArc))
                cleanupRecommendationFixture([seedArc, otherArc], ["CAT_REC_SINGLE", "CAT_REC_OTHER"])
        }
    })
}

/**
 * 发现推荐在“分类只有一本且已读”时不能因为没有未读候选而返回空，
 * 应回退到（包含已读的）分类归档候选。
 */
@Test
func discoverRecommendationsFallsBackToReadArchiveInSingleArchiveCategoryTest() {
    withTestServer({ ts =>
        let onlyArc = "ARC_REC_ONLY_READ"
        cleanupRecommendationFixture([onlyArc], ["CAT_REC_ONLY"])
        match (DatabaseConfig.getDatabase()) {
            case None => throw Exception("test database handle missing")
            case Some(db) =>
                db.execRaw("INSERT INTO categories (catid, name, scan_path) VALUES ('CAT_REC_ONLY','唯一归档分类','/tmp') ON CONFLICT DO NOTHING", [])
                db.execRaw("""
                    INSERT INTO archives (arcid, filename, category_id, relative_path, pagecount, thumbhash, file_size)
                    VALUES ($1, 'rec_only.zip', (SELECT id FROM categories WHERE catid='CAT_REC_ONLY'), '', 2, 'th', 512)
                """, [vtext(onlyArc)])
                db.execRaw("""
                    INSERT INTO metadata_objects (entity_type, entity_id, title, description)
                    VALUES ('archive', $1, '已读唯一归档', 'desc')
                    ON CONFLICT (entity_type, entity_id) DO UPDATE SET title = EXCLUDED.title
                """, [vtext(onlyArc)])
                let archiveInternalId = recScalarInt64("SELECT id FROM archives WHERE arcid = $1", [vtext(onlyArc)])
                db.execRaw("""
                    INSERT INTO user_archive_status (user_id, archive_id, is_new, progress)
                    VALUES ($1, $2, false, 2)
                    ON CONFLICT (user_id, archive_id) DO UPDATE SET is_new = false, progress = 2
                """, [vint(ts.userId), vint(archiveInternalId)])
                let categoryId = recScalarInt64("SELECT id FROM categories WHERE catid = 'CAT_REC_ONLY'", [])

                let response = ts.get("/api/recommendations?scene=discover&category_id=${categoryId.toString()}&count=8", token: ts.userToken)
                @Expect(response.status, 200u16)
                @Assert(response.body.contains(onlyArc))
                cleanupRecommendationFixture([onlyArc], ["CAT_REC_ONLY"])
        }
    })
}
