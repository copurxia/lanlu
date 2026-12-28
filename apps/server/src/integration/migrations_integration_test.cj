package lanlu.integration

import std.unittest.*
import std.unittest.testmacro.*
import csorm.*
import lanlu.shared.testing.*
import lanlu.infrastructure.migrations.*
import lanlu.infrastructure.migrations.bootstrap.*
import lanlu.infrastructure.migrations.versions.{V009_ArchivePageMetadata}

private func scalarInt64(db: Database, sql: String, params: Array<Value>): Int64 {
    db.rawOne<Int64>(sql, params, { row => row.getOrNullInt64(0) ?? 0 }) ?? 0
}

private func scalarText(db: Database, sql: String, params: Array<Value>): String {
    db.rawOne<String>(sql, params, { row => row.getOrNullText(0) ?? "" }) ?? ""
}

/**
 * 迁移注册表顺序/去重（纯逻辑，不依赖 DB）。
 * main() 与测试基座都会调用 registerAll()，重复注册必须不产生重复项。
 */
@Test
func migrationRegistrySortedAndDeduplicatedTest(): Unit {
    MigrationBootstrap.registerAll()
    let firstCount = MigrationRegistry.getAll().size
    MigrationBootstrap.registerAll()
    let secondCount = MigrationRegistry.getAll().size
    @Expect(secondCount, firstCount)
    @Assert(firstCount >= 29)

    let all = MigrationRegistry.getAll()
    var i = 1
    while (i < all.size) {
        @Assert(all[i - 1].version() < all[i].version())
        i += 1
    }
    @Expect(all[0].version(), "V001")
    // 维护约定：新增迁移版本时同步更新这里的期望值（否则本用例会因陈旧而失败）。
    @Expect(all[all.size - 1].version(), "V034")
}

/**
 * 空 schema 从零跑完全部迁移：版本数与注册表一致、核心表/视图存在、顺序正确。
 */
@Test
@Tag[Integration]
func migrationsEmptySchemaUpTest(): Unit {
    withTestServer({ ts =>
        let db = match (ts.database()) {
            case Some(handle) => handle
            case None => throw Exception("test database handle missing")
        }
        let registered = MigrationRegistry.getAll()
        @Assert(registered.size >= 29)

        let applied = scalarInt64(db, "SELECT COUNT(*) FROM schema_migrations WHERE version LIKE 'V%'", [])
        @Expect(applied, Int64(registered.size))
        for (migration in registered) {
            let count = scalarInt64(
                db,
                "SELECT COUNT(*) FROM schema_migrations WHERE version = $1",
                [vtext(migration.version())]
            )
            @Expect(count, 1)
        }

        @Assert(MigrationHelpers.tableExists(db, "archives"))
        @Assert(MigrationHelpers.tableExists(db, "users"))
        @Assert(MigrationHelpers.tableExists(db, "user_tokens"))
        @Assert(MigrationHelpers.columnExists(db, "user_tokens", "permissions"))
        @Assert(MigrationHelpers.tableExists(db, "plugins"))
        @Assert(MigrationHelpers.tableExists(db, "archive_search_docs"))
        @Assert(MigrationHelpers.tableExists(db, "source_library_items"))
        @Assert(MigrationHelpers.tableExists(db, "assistant_conversations"))
        @Assert(MigrationHelpers.tableExists(db, "assistant_messages"))
        @Assert(MigrationHelpers.viewExists(db, "archive_metadata_search"))

        @Expect(
            scalarText(db, "SELECT version FROM schema_migrations WHERE version LIKE 'V%' ORDER BY version ASC LIMIT 1", []),
            "V001"
        )
        // 维护约定同上：新增迁移版本时同步更新这里的期望值（V034 已注册，见 registry）。
        @Expect(
            scalarText(db, "SELECT version FROM schema_migrations WHERE version LIKE 'V%' ORDER BY version DESC LIMIT 1", []),
            "V034"
        )
    })
}

/**
 * 空 schema 只迁移到 V009，执行 V009.down 后表消失，再 up 可恢复。
 *
 * 说明：Migration 接口当前只有 V009 提供 down()（其余迁移按“只前进”设计），
 * 因此整体回滚由测试基座的 DROP SCHEMA teardown 承担；这里锁定唯一可执行
 * down 的真实语义，防止“down 只是空实现”。
 */
@Test
@Tag[Integration]
func migrationsV009DownUpRoundTripTest(): Unit {
    withTestServer({ ts =>
        let temp = match (TestSchema.create(ts.baseDsn(), label: "mig")) {
            case Some(handle) => handle
            case None => throw Exception("failed to create temporary migration schema")
        }
        try {
            let db = temp.database
            var ran: Int64 = 0
            for (migration in MigrationRegistry.getAll()) {
                if (migration.version() > "V009") {
                    continue
                }
                @Assert(migration.up(db))
                ran += 1
            }
            @Expect(ran, 8)
            @Assert(MigrationHelpers.tableExists(db, "archive_page_metadata"))

            let v009 = V009_ArchivePageMetadata()
            @Assert(v009.down(db))
            @Assert(!MigrationHelpers.tableExists(db, "archive_page_metadata"))

            @Assert(v009.up(db))
            @Assert(MigrationHelpers.tableExists(db, "archive_page_metadata"))
        } finally {
            temp.close()
        }
    })
}
