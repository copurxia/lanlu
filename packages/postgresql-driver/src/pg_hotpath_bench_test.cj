package postgresql_driver

import std.time.*
import csorm.Dialect

/**
 * 驱动热路径纯函数微基准（无 DB 依赖）：
 * SQL 分类/缓存判定、语句名、标识符引号、时间文本归一化、数组/字节十六进制解析。
 */
@Test
class PgHotPathBench {
    var sqlSink: String = ""
    var intSink: Int64 = 0
    var boolSink: Bool = false

    let dialect = PgDialect()
    let stmtCache = StmtCache()
    let tsRow = PgRowData(
        ["created_at"],
        [OID_TIMESTAMP],
        ["2026-07-14 06:52:35.23705+08"],
        [false]
    )
    let hexInput = "\\xdeadbeef00112233445566778899aabbccddeeff0102030405060708090a0b0c0d0e0f"

    @Bench
    func benchQuoteIdent() {
        sqlSink = dialect.quoteIdent("orders_user_id_created_at_index")
    }

    @Bench
    func benchSqlIsWriteStatement() {
        boolSink = PGDatabase.sqlIsWriteStatement(
            "WITH claimed AS (SELECT id FROM tasks WHERE status = $1 FOR UPDATE SKIP LOCKED) SELECT id FROM claimed"
        )
    }

    @Bench
    func benchSqlIsCacheable() {
        boolSink = PGDatabase.sqlIsCacheable(
            "SELECT id, user_id, status, amount FROM orders WHERE status = $1 AND user_id = ANY($2) ORDER BY created_at DESC LIMIT $3"
        )
    }

    @Bench
    func benchStmtNameRepeatedSql() {
        sqlSink = stmtCache.stmtName(
            "SELECT id, user_id, status, amount FROM orders WHERE status = $1 AND user_id = $2 LIMIT $3", 3
        )
    }

    @Bench
    func benchNormalizeTimestampText() {
        sqlSink = tsRow.getText(0)
    }

    @Bench
    func benchParsePgArrayText() {
        let arr = parsePgArrayText("{\"alpha\",\"beta,gamma\",123,NULL}")
        intSink = arr.size
    }

    @Bench
    func benchParseByteaHex() {
        intSink = parseByteaHex(hexInput).size
    }

    @Bench
    func benchBytesToHex() {
        let data = Array<UInt8>(32, { i => UInt8(i * 7) })
        sqlSink = bytesToHex(data)
    }
}
