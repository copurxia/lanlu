package postgresql_driver

// ===== libpq FFI 声明 =====
// 调用方需 link -lpq。所有 foreign 函数调用须在 unsafe 块内。
// 不透明句柄 PGconn/PGresult/PGcancel 统一用 CPointer<Unit> 表达。

// 连接管理
foreign func PQconnectdb(conninfo: CString): CPointer<Unit>
foreign func PQstatus(conn: CPointer<Unit>): Int32
// 连接的事务状态(PQTRANS_*)：用于判定"当前语句是否位于显式事务块内"。
// 语句缓存必须在事务块内保持保守——见 connection.cj 的 prepareStmt/execCached。
foreign func PQtransactionStatus(conn: CPointer<Unit>): Int32
foreign func PQerrorMessage(conn: CPointer<Unit>): CString
foreign func PQfinish(conn: CPointer<Unit>): Unit

// 执行：无参数(DDL / 简单语句)
foreign func PQexec(conn: CPointer<Unit>, command: CString): CPointer<Unit>

// 执行：带参数(text 协议, resultFormat=0)。占位符 $1..$n。
foreign func PQexecParams(conn: CPointer<Unit>, command: CString, nParams: Int32,
    paramTypes: CPointer<UInt32>, paramValues: CPointer<CString>,
    paramLengths: CPointer<Int32>, paramFormats: CPointer<Int32>,
    resultFormat: Int32): CPointer<Unit>

// ===== prepared statement（阻塞调用，严禁 @FastNative）=====
// PQprepare：命名语句（连接内唯一），nParams<=0 时参数类型由首次执行推断。
foreign func PQprepare(conn: CPointer<Unit>, stmtName: CString, query: CString, nParams: Int32,
    paramTypes: CPointer<UInt32>): CPointer<Unit>
// PQexecPrepared：按语句名执行（paramTypes 传 NULL 使用 prepare 时的类型）。
foreign func PQexecPrepared(conn: CPointer<Unit>, stmtName: CString, nParams: Int32,
    paramValues: CPointer<CString>, paramLengths: CPointer<Int32>,
    paramFormats: CPointer<Int32>, resultFormat: Int32): CPointer<Unit>
// PQdescribePrepared：只返回结果列元信息（不执行语句），用于在执行前判定列类型
// 是否全部命中二进制解码白名单，避免"先二进制执行一遍、发现不可解码再文本重发"的重复执行。
foreign func PQdescribePrepared(conn: CPointer<Unit>, stmtName: CString): CPointer<Unit>

// 结果元信息（纯内存访问器：短耗时、无阻塞、不回调仓颉，符合 @FastNative 约束；
// 物化循环每格调用 2~3 次，是本包 FFI 调用量最大的路径。
// 注意：PQexec/PQexecParams/PQconnectdb 等阻塞调用严禁加此标注）
@FastNative
foreign func PQresultStatus(res: CPointer<Unit>): Int32
foreign func PQresultErrorMessage(res: CPointer<Unit>): CString
foreign func PQresultErrorField(res: CPointer<Unit>, fieldcode: Int32): CString
@FastNative
foreign func PQntuples(res: CPointer<Unit>): Int32
@FastNative
foreign func PQnfields(res: CPointer<Unit>): Int32
@FastNative
foreign func PQfname(res: CPointer<Unit>, col: Int32): CString
@FastNative
foreign func PQftype(res: CPointer<Unit>, col: Int32): Int32
@FastNative
foreign func PQgetvalue(res: CPointer<Unit>, row: Int32, col: Int32): CString
@FastNative
foreign func PQgetisnull(res: CPointer<Unit>, row: Int32, col: Int32): Int32
@FastNative
foreign func PQcmdTuples(res: CPointer<Unit>): CString
// 结果是否为二进制格式（resultFormat=1 时为 1）。
@FastNative
foreign func PQbinaryTuples(res: CPointer<Unit>): Int32
foreign func PQclear(res: CPointer<Unit>): Unit

// 查询取消(线程安全：PGcancel 独立于 PGconn，可跨线程调用)
foreign func PQgetCancel(conn: CPointer<Unit>): CPointer<Unit>
foreign func PQcancel(pgcancel: CPointer<Unit>, errbuf: CPointer<UInt8>, errbufsize: Int32): Int32
foreign func PQfreeCancel(pgcancel: CPointer<Unit>): Unit

// ===== libpq 状态码 =====
const PG_CONNECTION_OK: Int32 = 0
const PGRES_EMPTY_QUERY: Int32 = 0
const PGRES_COMMAND_OK: Int32 = 1
const PGRES_TUPLES_OK: Int32 = 2
const PGRES_BAD_RESPONSE: Int32 = 4
const PGRES_FATAL_ERROR: Int32 = 7

// ===== PQtransactionStatus 返回值(libpq-fe.h)=====
const PQTRANS_IDLE: Int32 = 0      // 空闲：不在事务块内，可安全 DEALLOCATE 语句
const PQTRANS_ACTIVE: Int32 = 1    // 命令执行中
const PQTRANS_INTRANS: Int32 = 2   // 显式事务块内，状态正常
const PQTRANS_INERROR: Int32 = 3   // 事务块内且已中止：后续语句只会得到 25P02
const PQTRANS_UNKNOWN: Int32 = 4   // 连接已坏

// ===== PQresultErrorField 字段码(libpq-fe.h，ASCII 字符)=====
let PG_DIAG_SEVERITY: Int32 = 83            // 'S'
let PG_DIAG_SQLSTATE: Int32 = 67            // 'C'
let PG_DIAG_MESSAGE_PRIMARY: Int32 = 77     // 'M'
let PG_DIAG_MESSAGE_DETAIL: Int32 = 68      // 'D'
let PG_DIAG_MESSAGE_HINT: Int32 = 72        // 'H'
let PG_DIAG_SCHEMA_NAME: Int32 = 115        // 's'
let PG_DIAG_TABLE_NAME: Int32 = 116         // 't'
let PG_DIAG_COLUMN_NAME: Int32 = 99         // 'c'
let PG_DIAG_CONSTRAINT_NAME: Int32 = 110    // 'n'
