package csorm

import std.collection.*
import std.time.*

/**
 * csorm 查询构建热路径的 1.2.0 @Bench 基准（纯函数、无 DB/IO 依赖）。
 * 覆盖：完整 SELECT 构建、复用查询 build()、Expr 条件渲染、多行 INSERT、
 * 克隆构建（Paginator 路径）、标识符引号、空回调 metric 记录。
 */
@Test
class CsormQueryBench {
    var sqlSink: String = ""
    var intSink: Int64 = 0

    let reusedQuery: SelectQuery = makeSelectQuery(32)

    @Bench
    func benchBuildSelectQuery() {
        let (sql, params) = makeSelectQuery(32).build()
        sqlSink = sql
        intSink = params.size
    }

    @Bench
    func benchReusedQueryBuild() {
        let (sql, params) = reusedQuery.build()
        sqlSink = sql
        intSink = params.size
    }

    @Bench
    func benchCloneAndBuild() {
        let (sql, params) = reusedQuery.clone().build()
        sqlSink = sql
        intSink = params.size
    }

    @Bench
    func benchBuildExprConditions() {
        let q = selectQuery("events")
            .filter(all([
                exprCond(expr("score").add(exprLit(vint(10))).gteExpr(exprLit(vint(50)))),
                exprCond(expr("name").upper().like("A%")),
                exprCond(expr("id").isIn([vint(1), vint(2), vint(3), vint(4)])),
                exprCond(expr("tag").eq(vtext("alpha")).ne(vtext("beta")))
            ]))
            .limit(20)
        let (sql, params) = q.build()
        sqlSink = sql
        intSink = params.size
    }

    @Bench
    func benchBuildMultiRowInsert() {
        let q = insertQuery("orders")
            .columns(["a", "b", "c", "d", "e", "f", "g", "h"])
        for (i in 0..4) {
            q.values([
                vint(i), vtext("v" + i.toString()), vbool(true), vfloat(1.5),
                vint(i + 1), vtext("x"), vint(i + 2), vtext("y")
            ])
        }
        q.onConflictDoUpdateExcluded(["a"], ["b", "c", "d"])
        let (sql, params) = q.build()
        sqlSink = sql
        intSink = params.size
    }

    @Bench
    func benchQuoteIdent() {
        sqlSink = quoteIdent("orders_user_id_created_at_index")
    }

    @Bench
    func benchMetricRecordNoCallback() {
        DatabaseMetric.clearMetricCallback()
        var i = 0
        while (i < 16) {
            DatabaseMetric.record("SELECT 1", Array<Value>(), Duration.microsecond, false, "bench")
            i += 1
        }
        intSink = i
    }
}

func makeSelectQuery(pageSize: Int64): SelectQuery {
    selectQuery("orders")
        .select(["id", "user_id", "status", "amount", "created_at", "updated_at"])
        .leftJoin("users", "\"users\".\"id\" = \"orders\".\"user_id\"")
        .filter(all([
            col("status").eq("paid"),
            col("amount").between(100, 500),
            col("user_id").isIn([1, 2, 3, 4, 5, 6, 7, 8]),
            any([col("note").like("%vip%"), col("note").isNull()]),
            rawCond("\"deleted_at\" IS NULL OR \"deleted_at\" > ?", [vtext("2026-01-01")])
        ]))
        .andWhereExpr(expr("amount").add(exprLit(vint(1))).gteExpr(exprLit(vint(200))))
        .groupBy(["user_id", "status"])
        .having(col("amount").gt(0))
        .orderBy("created_at", Order.Desc)
        .limit(pageSize)
        .offset(0)
}
