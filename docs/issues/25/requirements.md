# Issue #25 需求分析（Phase 2B 服务端：L2 测试基座）

来源：`docs/testing-roadmap.md` §4.2 / §9.1 / D-09（Phase 2B 服务端部分）。

## 问题

服务端目前只有 12 个根包测试，集中在 domain/KV/config；routes、controller、auth、
migration、WASM host、DTO 基本零测试。controller 直接调用静态 DAO，没有 fake
repository 缝隙（D-09 已明确不假装有），因此 L2 只能走「同进程真实 HTTP +
真 Postgres」。

同时，现有 DB 测试各自初始化连接池/注册迁移，测试之间共享 public schema，
受执行顺序影响；迁移只测到「能跑」，没有空库 up/down 的可重复验证。

## 验收标准

1. `bootstrapForTest()` 可用：初始化连接池、在独立 schema 中跑全部迁移、返回可
   直接 `handleForTest()` 的 `App`；在 Gitea `server-test` 同环境（PG service +
   `DB_STRING`）可复用。
2. 每个 P0 模块至少 1 个确定性集成测试：
   - routes/controller：archive / search / tankoubon / asset / smart_filter；
   - auth：401 / 403 中间件集成；
   - migrations：空库 up（全部迁移落库）+ 可执行的 down 验证；
   - WASM host fixture：无需 WasmEdge 运行时的 host-call fixture（防 #13 类
     占位符/字段错位回归）；
   - P0 端点 DTO 序列化单测（auth / smart_filter / 公共响应 envelope）。
3. 测试可重复、互不依赖：每个 DB 测试使用独立 schema，结束时清理。
4. 新 L2 测试先 non-blocking 一周（2026-12-07 前），之后转 required；不能通过
   skip/注释断言规避失败。
5. 回填 `docs/testing-roadmap.md` §4.2 服务端行。

## 边界

- 不改 repository 接口化（前置改造另立 issue）。
- 不做负载/soak；不做契约 fixture（issue #24 已负责）。
- 不引入新的境外依赖；WASM 测试不要求在 CI 初始化 WasmEdge。
- 不改变生产启动语义：`main()` 仍先导出契约，再初始化 DB/迁移/KV/TaskPool。

## 风险与假设

| 风险/假设 | 处理 |
| --- | --- |
| 迁移 helper 硬编码 `public` schema | 改为 `current_schema()`，search_path=public 时行为不变 |
| 测试并行执行共享单例连接池 | `TestDbGate` 互斥串行化所有 DB 测试；每个测试独立 schema |
| extension（pg_trgm/unaccent）缺失 | bootstrap 先在 public 幂等安装；失败时测试 `[skip]`，CI 的 `[skip]` 守卫会显式失败 |
| `cjpm test --include-tags/--exclude-tags` 标签 | 用 `@Tag[Integration]` 标记新 L2；CI 中独立 non-blocking step |
| 本机 SDK 为 1.3.0-alpha（仓库要求 1.2.0） | 仅本地验证用；CI 仍用仓库变量安装 1.2.0 |

## 假设

- `DB_STRING` 指向可建 schema / 安装扩展的测试库（CI 的 `pgtest` 是 superuser）。
- 迁移的 down 只有 V009 实现（其余迁移接口无 down）；「down」验收按
  「可执行迁移的 down + schema 级 teardown」验证，并在 tests.md 说明。
