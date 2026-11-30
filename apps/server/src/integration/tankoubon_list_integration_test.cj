package lanlu.integration

import std.unittest.*
import std.unittest.testmacro.*
import lanlu.shared.config.*
import lanlu.shared.testing.*
import lanlu.contexts.tankoubon.domain.*

/**
 * getAllTankoubonsWithUser 批量路径回归测试。
 *
 * 核心断言：SQL 条数上限（N+1 防线）——全量列表的 SQL 必须有界，
 * 旧逐条路径为 合集数×4+ 条（实测 2319 合集 ≈ 1.15 万条/请求）。
 *
 * issue #25：改用 bootstrapForTest 的独立 schema + 真 PG；每个用例互不依赖。
 */
@Test
func tankoubonListSqlCountTest() {
    withTestServer({ _ =>
        let counter = SqlCounter.install()
        try {
            let result = TankoubonModel.getAllTankoubonsWithUser(1)
            let _ = result
            // 基础行 1 + 聚合 miss(主查询+2 类标签批查) + children 1 + 收藏 1 + 版本号 ≤2
            @Assert(counter.total() <= 8)
            // 逐条聚合路径的标志 SQL（含 has_new_archives 的单条聚合查询）不应再出现
            @Assert(counter.countOf("has_new_archives") <= 1)
        } finally {
            counter.uninstall()
        }
    })
}

@Test
func tankoubonListResultShapeTest() {
    withTestServer({ _ =>
        let list = TankoubonModel.getAllTankoubonsWithUser(1)
        for (t in list) {
            @Assert(t.id.size > 0)
            @Assert(t.assets_raw.size > 0)
        }
    })
}
