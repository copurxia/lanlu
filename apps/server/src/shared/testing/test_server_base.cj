package lanlu.shared.testing

import std.collection.*
import std.sync.Mutex
import std.time.DateTime
import ignite.*
import csorm.*
import postgresql_driver.PgConn
import lanlu.bootstrap.buildLanluApp
import lanlu.shared.config.*
import lanlu.shared.utils.*
import lanlu.infrastructure.migrations.*
import lanlu.infrastructure.migrations.bootstrap.*
import lanlu.contexts.user.infrastructure.persistence.*

/**
 * 服务端 L2 测试基座（issue #25，D-09）。
 *
 * 设计：
 * - 每次 bootstrap 创建一个独立 schema（`lanlu_it_<ms>_<seq>`），连接串通过 libpq
 *   `options=-csearch_path=<schema>,public` 指向它；测试结束 DROP SCHEMA CASCADE。
 * - 所有需要 DB 的测试经 [TestDbGate] 串行执行：`DatabaseConfig` 是进程级单例，
 *   并发切换连接池会让 DAO 读到别的测试的 schema。
 * - 应用通过生产同款 [buildLanluApp] 构造，`handleForTest` 走真实 TCP + 完整中间件。
 * - 扩展（pg_trgm/unaccent）先在 public 幂等安装；CI 的 server-test 已预装。
 *
 * 连接不上数据库（本地未起 PG）时打印 `[skip]`；CI 的 server-test 把 `[skip]`
 * 视为失败，避免“看起来绿其实没跑”。
 */
public class TestServer {
    public let app: App
    public let schema: String
    public let adminUserId: Int64
    public let userId: Int64
    public let adminUsername: String
    public let username: String
    public let adminPassword: String
    public let adminToken: String
    public let userToken: String
    private let baseDbString: String
    private var closed: Bool = false

    public init(
        app: App,
        schema: String,
        adminUserId: Int64,
        userId: Int64,
        adminUsername: String,
        username: String,
        adminPassword: String,
        adminToken: String,
        userToken: String,
        baseDbString: String
    ) {
        this.app = app
        this.schema = schema
        this.adminUserId = adminUserId
        this.userId = userId
        this.adminUsername = adminUsername
        this.username = username
        this.adminPassword = adminPassword
        this.adminToken = adminToken
        this.userToken = userToken
        this.baseDbString = baseDbString
    }

    /** 当前测试 schema 的数据库句柄（单例连接池已指向该 schema）。 */
    public func database(): Option<Database> {
        DatabaseConfig.getDatabase()
    }

    /** 未附加 search_path 的原始 DSN（用于创建额外的临时 schema）。 */
    public func baseDsn(): String {
        baseDbString
    }

    public func authHeaders(token: String): Array<(String, String)> {
        [("Authorization", "Bearer ${token}")]
    }

    public func get(path: String, token!: String = ""): AppTestResponse {
        if (token.size > 0) {
            return app.handleForTest("GET", path, headers: authHeaders(token))
        }
        return app.handleForTest("GET", path)
    }

    public func postJson(path: String, body: String, token!: String = ""): AppTestResponse {
        var headers = ArrayList<(String, String)>()
        headers.add(("Content-Type", "application/json"))
        if (token.size > 0) {
            headers.add(("Authorization", "Bearer ${token}"))
        }
        app.handleForTest("POST", path, body: body, headers: headers.toArray())
    }

    /** 关闭连接池、清理 schema 并释放测试串行锁（幂等）。 */
    public func close(): Unit {
        if (closed) {
            return
        }
        closed = true
        try {
            ConnectionPool.getInstance().shutdown()
            DatabaseConfig.dbString = baseDbString
            dropSchema(baseDbString, schema)
        } finally {
            TestDbGate.release()
        }
    }
}

/**
 * 进程级 DB 测试串行锁。`DatabaseConfig`/`ConnectionPool` 是全局单例，
 * 每个测试切换连接池前必须独占。
 */
public class TestDbGate {
    private static let mutex = Mutex()
    private static var sequence: Int64 = 0

    static func acquire(): Int64 {
        mutex.lock()
        sequence += 1
        return sequence
    }

    static func release(): Unit {
        mutex.unlock()
    }
}

private func nowMillis(): Int64 {
    DateTime.now().toUnixTimeStamp().toMilliseconds()
}

private func appendSearchPathOption(dsn: String, schema: String): String {
    let trimmed = dsn.trimAscii()
    if (trimmed.contains("://")) {
        let option = "-csearch_path%3D${schema}%2Cpublic"
        if (trimmed.contains("?")) {
            return "${trimmed}&options=${option}"
        }
        return "${trimmed}?options=${option}"
    }
    // libpq keyword 形式：追加 options 键（schema 名不含空格，无需引号）。
    " ${trimmed} options=-csearch_path=${schema},public".trimAscii()
}

private func dropSchema(baseDbString: String, schema: String): Unit {
    try {
        let admin = Database(PgConn(baseDbString))
        try {
            let _ = MigrationHelpers.execUpdate(admin, "DROP SCHEMA IF EXISTS ${schema} CASCADE")
        } finally {
            admin.close()
        }
    } catch (_: Exception) {
        // 清理失败不掩盖测试结论；残留 schema 只影响脏库，不影响断言。
    }
}

/**
 * 手动创建的临时 schema（用于「只迁移到某个版本再 down」这类需要空库起点的测试）。
 * 不触碰单例连接池，因此调用方仍应持有 [TestDbGate]（通常经 [withTestServer]）。
 */
public class TestSchema {
    public let schema: String
    public let database: Database
    private let baseDbString: String
    private var closed: Bool = false
    private static let seqMutex = Mutex()
    private static var schemaSeq: Int64 = 0

    private init(database: Database, schema: String, baseDbString: String) {
        this.database = database
        this.schema = schema
        this.baseDbString = baseDbString
    }

    private static func nextSeq(): Int64 {
        seqMutex.lock()
        schemaSeq += 1
        let value = schemaSeq
        seqMutex.unlock()
        value
    }

    public static func create(baseDbString: String, label!: String = "mig"): Option<TestSchema> {
        let schema = "lanlu_${label}_${nowMillis()}_${nextSeq()}"
        try {
            let db = Database(PgConn(appendSearchPathOption(baseDbString, schema)))
            if (!MigrationHelpers.execUpdate(db, "CREATE SCHEMA IF NOT EXISTS ${schema}")) {
                db.close()
                return None
            }
            return Some(TestSchema(db, schema, baseDbString))
        } catch (_: Exception) {
            return None
        }
    }

    public func close(): Unit {
        if (closed) {
            return
        }
        closed = true
        try {
            database.close()
        } finally {
            dropSchema(baseDbString, schema)
        }
    }
}

private func seedUser(username: String, password: String, isAdmin: Bool): Option<(Int64, String)> {
    match (UserDao.createUser(username, password, AuthConfig.tokenPepper, isAdmin)) {
        case Some(userId) =>
            match (UserTokenDao.createToken(userId, "issue25-l2", "api", AuthConfig.tokenPepper)) {
                case Some(created) => Some((userId, created.token))
                case None => None
            }
        case None => None
    }
}

/**
 * 初始化一个隔离 schema + 全部迁移 + 已登录用户，返回可直接发请求的测试服务。
 * 返回 None 仅表示数据库不可用（含 `[skip]` 提示）；迁移/种子失败会抛异常。
 */
public func bootstrapForTest(): Option<TestServer> {
    let sequence = TestDbGate.acquire()
    let originalDsn = DatabaseConfig.dbString
    var committed = false
    var schemaName = ""
    var poolReady = false
    try {
        if (originalDsn.trimAscii().size == 0) {
            println("[skip] bootstrapForTest: DB_STRING is empty")
            return None
        }

        // 扩展必须先于迁移安装到 public，避免 CREATE EXTENSION 落进测试 schema
        // 后随 DROP SCHEMA 一起消失、却仍被 pg_extension 记录为已安装。
        try {
            let admin = Database(PgConn(originalDsn))
            try {
                let _ = MigrationHelpers.ensureExtensionInstalled(admin, "pg_trgm")
                let _ = MigrationHelpers.ensureExtensionInstalled(admin, "unaccent")
            } finally {
                admin.close()
            }
        } catch (e: Exception) {
            println("[skip] bootstrapForTest: cannot connect test database: ${e.message}")
            return None
        }

        schemaName = "lanlu_it_${nowMillis()}_${sequence}"
        DatabaseConfig.dbString = appendSearchPathOption(originalDsn, schemaName)
        poolReady = DatabaseConfig.initializePool()
        if (!poolReady) {
            println("[skip] bootstrapForTest: cannot initialize connection pool")
            return None
        }

        let db = match (DatabaseConfig.getDatabase()) {
            case Some(handle) => handle
            case None => throw Exception("bootstrapForTest: pool initialized but no database handle")
        }
        if (!MigrationHelpers.execUpdate(db, "CREATE SCHEMA IF NOT EXISTS ${schemaName}")) {
            throw Exception("bootstrapForTest: failed to create schema ${schemaName}")
        }

        MigrationBootstrap.registerAll()
        if (!MigrationRunner.runPendingMigrations()) {
            throw Exception("bootstrapForTest: base migrations failed")
        }
        if (!ExtensionMigrationRunner.runReadyMigrations()) {
            throw Exception("bootstrapForTest: extension migrations failed")
        }

        let adminUsername = "it_admin_${sequence}"
        let username = "it_user_${sequence}"
        let adminPassword = "ItPassw0rdAdmin" + sequence.toString()
        let userPassword = "ItPassw0rdUser" + sequence.toString()
        let (adminUserId, adminToken) = match (seedUser(adminUsername, adminPassword, true)) {
            case Some(pair) => pair
            case None => throw Exception("bootstrapForTest: failed to seed admin user")
        }
        let (userId, userToken) = match (seedUser(username, userPassword, false)) {
            case Some(pair) => pair
            case None => throw Exception("bootstrapForTest: failed to seed normal user")
        }

        let app = buildLanluApp("issue25-test-${schemaName}")
        let server = TestServer(
            app,
            schemaName,
            adminUserId,
            userId,
            adminUsername,
            username,
            adminPassword,
            adminToken,
            userToken,
            originalDsn
        )
        committed = true
        return Some(server)
    } finally {
        if (!committed) {
            if (poolReady) {
                try {
                    ConnectionPool.getInstance().shutdown()
                } catch (_: Exception) {
                    ()
                }
            }
            DatabaseConfig.dbString = originalDsn
            if (schemaName.size > 0) {
                dropSchema(originalDsn, schemaName)
            }
            TestDbGate.release()
        }
    }
}

/**
 * 在隔离测试服务中执行 body，结束后必定关闭连接池并删除 schema。
 * bootstrap 失败（无 DB）时打印 `[skip]`；CI 会把 `[skip]` 判红。
 */
public func withTestServer(body: (TestServer) -> Unit): Unit {
    match (bootstrapForTest()) {
        case Some(server) =>
            try {
                body(server)
            } finally {
                server.close()
            }
        case None =>
            println("[skip] no test database for L2 integration test")
    }
}
