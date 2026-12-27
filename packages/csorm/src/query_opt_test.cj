package csorm

import std.unittest.*
import std.unittest.testmacro.*
import std.collection.*
import std.time.*

// ===== 查询构建 / 分页 / 可观测性优化回归单测 =====

@Test
func test_quote_ident_fast_and_escape() {
    @Assert(quoteIdent("orders"), "\"orders\"")
    @Assert(quoteIdent("a\"b"), "\"a\"\"b\"")
    @Assert(quoteTable(Some("s"), "t"), "\"s\".\"t\"")
}

@Test
func test_expr_multi_digit_placeholder_render() {
    let e = expr("id").isIn([vint(1), vint(2), vint(3), vint(4), vint(5), vint(6), vint(7), vint(8), vint(9), vint(10), vint(11), vint(12)])
    let q = selectQuery("t").filter(exprCond(e)).limit(5)
    let (sql, params) = q.build()
    @Assert(sql.contains("$12"), true)
    @Assert(sql.contains("$13"), true)  // LIMIT 续编到第 13 个占位符
    @Assert(params.size, 13)
}

@Test
func test_clone_preserves_cte_lateral_distinct_on() {
    let sub = selectQuery("orders")
        .select(["id", "user_id"])
        .filter(col("status").eq("paid"))
        .limit(10)
    let lateral = selectQuery("events")
        .select(["id"])
        .filter(col("user_id").eq(7))
    let base = selectQuery("users")
        .selectExpr(expr("name"), alias: "n")
        .withCte("recent", sub)
        .joinLateral(JoinKind.Left, lateral, "ev", on: "ev.\"id\" = \"users\".\"id\"")
        .distinctOn(["\"users\".\"id\""])
        .orderByRaw("\"users\".\"id\"", Order.Asc)
        .filter(col("active").eq(true))
    let (sql1, params1) = base.build()
    let (sql2, params2) = base.clone().build()
    @Assert(sql1 == sql2, true)
    @Assert(params1.size == params2.size, true)
    @Assert(sql2.contains("WITH"), true)
    @Assert(sql2.contains("LATERAL"), true)
    @Assert(sql2.contains("DISTINCT ON"), true)
}

@Test
func test_paginator_num_items_and_pages_single_count() {
    let mock = MockDatabase()
    let db = Database(mock)
    let p = Paginator<Int64>(db, selectQuery("t"), 10, { r => r.getInt64(0) })
    let (items, pages) = p.numItemsAndPages()
    @Assert(items, 0)
    @Assert(pages, 0)
    var countQueries = 0
    for (c in mock.calls()) {
        if (c.contains("COUNT(*)")) { countQueries += 1 }
    }
    @Assert(countQueries, 1)
}

@Test
func test_metric_fast_path_toggle() {
    let count = Array<Int64>(1, { _ => 0 })
    DatabaseMetric.clearMetricCallback()
    DatabaseMetric.record("SELECT 0", [], Duration.microsecond, false, "off")
    @Assert(count[0], 0)
    DatabaseMetric.setMetricCallback({ info =>
        count[0] = count[0] + 1
    })
    DatabaseMetric.record("SELECT 1", [], Duration.microsecond, false, "on")
    @Assert(count[0], 1)
    DatabaseMetric.clearMetricCallback()
    DatabaseMetric.record("SELECT 2", [], Duration.microsecond, false, "off-again")
    @Assert(count[0], 1)
}

@Test
func test_connect_options_parse_and_build() {
    var opts = ConnectOptions.parse("postgres://u@h/db?pool.max=17&sslmode=disable")
    @Assert(opts.poolSize, 17)
    opts.statementTimeoutMs = 3000
    opts.sslMode = "require"
    let cs = opts.toConnectionString()
    @Assert(cs.contains("pool.max=17"), true)
    @Assert(cs.contains("options=-c statement_timeout=3000"), true)
    @Assert(cs.contains("&sslmode=require"), true)
    @Assert(cs.contains("??"), false)
    var plain = ConnectOptions("postgres://u@h/db")
    plain.statementTimeoutMs = 1500
    let cs2 = plain.toConnectionString()
    @Assert(cs2.contains("?pool.max=10"), true)
    @Assert(cs2.contains("&options=-c statement_timeout=1500"), true)
}
