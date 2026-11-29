# Issue #25 方案设计

## 最小变更方案

### 1. 生产代码抽取（不改变行为）

| 变更 | 目的 |
| --- | --- |
| 新增 `src/infrastructure/migrations/bootstrap.cj`：`MigrationBootstrap.registerAll()` | `main()` 与测试共用同一份迁移注册表，避免两处漂移 |
| `MigrationRegistry` / `ExtensionMigrationRegistry.register()` 按 version 去重 | 测试可重复调用 `registerAll()`；主程序行为不变 |
| `MigrationRunner.runPendingMigrationsOn(db)`、`ExtensionMigrationRunner.runReadyMigrationsOn(db)` | 支持在独立 schema 的 `Database` 上直接跑迁移（migrations 测试） |
| `MigrationHelpers` 的 table/column/index/view 探测改用 `current_schema()` | 支持 search_path 指向测试 schema；search_path=public 时等价原行为 |
| 新增 `src/app.cj`：`buildLanluApp(appVersion, tlsCertFile, tlsKeyFile)` | 测试与 `main()` 共用完全相同的中间件/路由配置 |

### 2. 测试基座（新增 `src/shared/testing/test_server_base.cj`）

`bootstrapForTest(): Option<TestServer>`：

1. 取得 `TestDbGate` 全局互斥（DB 测试串行，避免单例连接池被并发替换）。
2. 在 `public` 幂等安装 `pg_trgm` / `unaccent`（CI 已预装，重复调用为 no-op）。
3. 生成 `lanlu_it_<ms>_<seq>` 独立 schema。
4. 把 `DB_STRING` 包装为 `...&options=-csearch_path%3Dschema%2Cpublic`，
   调用生产路径 `DatabaseConfig.initializePool()`。
5. `CREATE SCHEMA` → `MigrationBootstrap.registerAll()` →
   `MigrationRunner.runPendingMigrations()` → `ExtensionMigrationRunner.runReadyMigrations()`。
6. 种入 admin/普通用户与 API token（`UserDao` / `UserTokenDao`）。
7. `buildLanluApp()` 构造 app，返回 token/schema/DB 句柄。

`TestServer.close()`：`ConnectionPool.shutdown()` → 用独立 cleanup 连接
`DROP SCHEMA ... CASCADE` → 恢复 `DatabaseConfig.dbString` → 释放 gate。

`withTestServer(body)` 封装 try/finally，任何断言失败都能清理。

### 3. 测试

| 文件 | 类型 | 覆盖 |
| --- | --- | --- |
| `src/routes/api/http_p0_integration_test.cj` | L2（Integration tag） | archive/search/tankoubon/asset/smart_filter + auth 401/403/200 + login |
| `src/infrastructure/migrations/migrations_empty_schema_test.cj` | L2（Integration tag） | 空库 up（版本数/顺序/核心表）+ V009 down/up |
| `src/contexts/plugin/domain/wasm_host_fixture_test.cj` | L1 | host-call fixture（请求 JSON → dispatch → 响应/错误） |
| `src/contexts/user/interfaces/http/auth_dto_test.cj`、`src/contexts/smart_filter/interfaces/http/smart_filter_dto_test.cj`、`src/shared/views/api_response_test.cj` | L1 | P0 DTO 序列化/反序列化 |
| `src/contexts/archive/domain/search_doc_test.cj`、`src/contexts/tankoubon/domain/tankoubon_list_test.cj` | 既有测试改造 | 改用 `withTestServer`，获得隔离 schema |

### 4. CI（`.gitea/workflows/build.yaml` server-test）

- 主测试 step 加 `--exclude-tags Integration`：既有测试保持 blocking。
- 新增 step：`cjpm test --include-tags Integration ...`，`continue-on-error: true`
  （2026-12-07 前 non-blocking），日志单独 `[skip]` 守卫。
- 一周后：删除 `continue-on-error` 并把该 step 纳入 required。

## 替代方案

- **fake repository**：否决。controller 直接依赖静态 DAO，伪造 repository 需要先做
  接口化（issue 非目标）。
- **事务回滚隔离**：DAO 从连接池各自借连接，无法让所有 DAO 共享同一事务；否决。
- **每个测试独立数据库**：需要 `CREATEDB` 权限且成本高于 schema；否决。
- **WASM 运行时 fixture**：CI 的 WasmEdge 初始化成本高且本地不可用；改为
  `WasmHostBridge.handleHostCall` 的 host-call fixture，覆盖请求解析/dispatch/
  响应，不触发 WasmEdge。

## 回滚

- 生产代码抽取均为等价重构；`git revert` 单个 commit 即可。
- 测试文件与 CI step 独立；回滚 CI step 不影响既有 server-test。

## 兼容性

- `MigrationHelpers` 在 search_path=public 下 `current_schema()` 仍是 `public`，
  DDL 行为不变。
- `DatabaseConfig.dbString` 只在测试进程内被改写，测试结束恢复；生产启动路径不变。
