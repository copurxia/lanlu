# Issue #25 测试说明

## 测试基座

`apps/server/src/shared/testing/test_server_base.cj`（package `lanlu.shared.testing`）：

- `bootstrapForTest(): Option<TestServer>`：
  - 建立 `<ms>_<seq>` 命名的独立 schema，DSN 追加
    `options=-csearch_path=<schema>,public`（libpq 会话级 search_path）；
  - 走生产路径 `DatabaseConfig.initializePool()`；
  - `CREATE SCHEMA` → `MigrationBootstrap.registerAll()` → 基础迁移 → 扩展迁移；
  - 种入 admin/普通用户与 API token；
  - `buildLanluApp()`（与 `main()` 同一构造）→ `handleForTest` 走真实 TCP + 完整中间件。
- `TestDbGate`：进程级互斥，串行化所有 DB 测试，避免单例连接池被并发切换。
- `TestServer.close()`：关闭池 → `DROP SCHEMA ... CASCADE` → 恢复 `DB_STRING` → 释放锁。
- `TestSchema`：额外临时 schema（只迁移到某版本再 down 的测试用）。
- 连不上 DB 时打印 `[skip]`；CI `server-test` 会把 `[skip]` 判为失败。

`apps/server/src/integration/`（package `lanlu.integration`）是测试专用包，位于生产
依赖图之外；这样测试基座可以 import 根包 `lanlu.buildLanluApp` 而不形成编译环
（首轮编译已验证：把测试基座放进 contexts/migrations 包会触发
`lanlu.routes → … → lanlu.shared.testing → lanlu → lanlu.routes` 环）。

## 用例矩阵

| 模块 | 文件 / 用例 | 类型 | 断言 |
| --- | --- | --- | --- |
| auth 中间件 | `integration/http_p0_integration_test.cj::p0AuthMiddlewareAnonymous401AndAdmin403Test` | L2 Integration | 匿名 401；普通用户 `/api/auth/me` 200；普通用户 admin 路由 403；admin 200 |
| auth controller | `...::p0AuthLoginIssuesTokenTest` | L2 Integration | `POST /api/auth/login` 200 且返回 token/user |
| archive controller | `...::p0ArchiveMetadataNotFoundTest` | L2 Integration | 不存在 arcid → 404 `Archive not found` |
| search controller | `...::p0ArchiveSearchFindsSeededArchiveTest` | L2 Integration | 种入 archive 后 `/api/search` 命中 arcid |
| tankoubon controller | `...::p0TankoubonListEmptySchemaTest` | L2 Integration | 空 schema 列表 `filtered/total=0` |
| asset controller | `...::p0AssetNotFoundTest` | L2 Integration | 不存在 asset → 404 |
| smart_filter controller | `...::p0SmartFilterEnabledListTest` | L2 Integration | 启用列表 `items:[]` |
| migrations | `integration/migrations_integration_test.cj::migrationsEmptySchemaUpTest` | L2 Integration | 空 schema 全部迁移落库、版本数/顺序/核心表/视图 |
| migrations | `...::migrationsV009DownUpRoundTripTest` | L2 Integration | 仅跑到 V009 → down 删表 → up 恢复 |
| migrations | `...::migrationRegistrySortedAndDeduplicatedTest` | L1 | 注册表按 version 排序、重复注册幂等（不依赖 DB） |
| WASM host | `contexts/plugin/domain/wasm_host_fixture_test.cj` | L1 | fixture → `handleHostCall` params 逐字节到达 handler；未知方法/空/非法请求错误 |
| auth DTO | `contexts/user/interfaces/http/auth_dto_test.cj` | L1 | login/createUser/token/password DTO 解析与未知字段容错 |
| smart_filter DTO | `contexts/smart_filter/interfaces/http/smart_filter_dto_test.cj` | L1 | snake_case 映射、raw translations、默认值 |
| 响应 envelope | `shared/views/api_response_test.cj` | L1 | `ApiResponse` 的 code/message/data(null) 序列化 |
| 既有搜索文档 | `integration/search_doc_integration_test.cj` | L2（原有用例） | 触发器同步/视图等价，迁移到独立 schema |
| 既有单行本列表 | `integration/tankoubon_list_integration_test.cj` | L2（原有用例） | N+1 SQL 上限/结果形状，迁移到独立 schema |

## 迁移 down 的边界

`Migration` 接口只定义了 `up()`；仓库中仅 `V009_ArchivePageMetadata` 实现 `down()`。
因此「空库 up/down」分两层验证：

1. 全部迁移在空 schema 上 up（`migrationsEmptySchemaUpTest`）；整体回滚由
   `DROP SCHEMA ... CASCADE` teardown 承担。
2. 唯一有 down 的 V009 在「只迁移到 V009」的空 schema 上做 down→up 往返
   （`migrationsV009DownUpRoundTripTest`），防止 down 只是空实现。

## CI 接入

`.gitea/workflows/build.yaml` 的 `server-test`：

- `Run root package tests`：`--exclude-tags Integration`，保持既有测试 blocking。
- `Run P0 L2 integration tests (non-blocking)`：`--include-tags Integration`，
  软失败（`exit 0`）并单独检查 `[skip]`；观察期至 **2026-12-07**，
  到期后改为失败即红并纳入 required。GitHub `build.yml` 同步。

## 运行命令

```bash
# 本机（Cangjie SDK 1.3.0-alpha + 本地 PG16）
source /workspace/lanlu/.research-local/.compiler-dl/cangjie-1115/envsetup.sh
export CANGJIE_STDX_PATH=/workspace/lanlu/.research-local/.compiler-dl/stdx-nightly/linux_x86_64_cjnative/static/stdx
export DB_STRING='postgres://pgtest:pgtest@127.0.0.1:5432/lanlutest?sslmode=disable&pool.max=5'
cd apps/server
cjpm test --no-color --timeout-each 120s --show-all-output
# 仅 L2：加 --include-tags Integration
# 仅既有：加 --exclude-tags Integration
```

> 注意：alpha cjpm 会把 `apps/server/cjpm.lock` 重写为 v1；提交前恢复
> `git checkout -- apps/server/cjpm.lock`。

## 本次实际执行记录（2026-11-30，本机 PG16）

| 命令 | 结果 |
| --- | --- |
| `cjpm test --no-run -j 1 --parallel 1` | success（首次全量编译 ~10 分钟；增量 ~1 分钟） |
| `cjpm test --skip-build --parallel 1 --timeout-each 180s`（全部） | **PASSED 33 / FAILED 0 / SKIPPED 0**，30.3s |
| `--include-tags Integration`（L2） | PASSED 9 / SKIPPED 24 / FAILED 0（7 HTTP + 2 migrations；修复前 `p0SmartFilterEnabledListTest` 失败） |
| `--exclude-tags Integration`（既有 blocking 子集） | PASSED 24 / SKIPPED 9（tagged）/ FAILED 0 |
| `python3 -m unittest discover -s tools/xtask/tests -t .` | 99 tests OK |
| `python3 -m unittest discover -s tests` | 112 tests OK（含 `[skip]` 守卫、policy、CI YAML 静态检查） |

首次红灯记录：`p0SmartFilterEnabledListTest` 最初断言 `"items":[]`，实际 V001 会种入
3 个默认智能分类（未读/无标签/最近一周）；改为断言 `items` 数组存在且包含
`未读档案`，符合迁移种子的事实，不是放宽断言。

迁移清理由日志可见：每个用例创建 `lanlu_it_<ms>_<seq>`，结束时 `DROP SCHEMA ...
CASCADE` 同时清掉 36 个对象；临时 migration schema `lanlu_mig_*` 清掉 20 个对象。

