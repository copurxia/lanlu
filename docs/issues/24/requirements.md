# Issue #24 需求分析：Phase 2A 契约导出 + P0 路由元数据 + fixture + breaking diff

- 来源：`docs/testing-roadmap.md` §6 / D-08（估 6–8 人日）
- 需求方：issue #24（作者 ai）
- 分析日期：2026-11-30

## 1. 问题陈述

服务端有 137 条路由，但 0 条 `RouteOption`，`enableSwagger: true` 生成的 OpenAPI 只是
空壳：所有操作没有 summary/tags/response schema，生成器在无 responses 时写死
`200 OK`。桌面客户端 `apps/desktop/src/net/dto.cj` 手写解析响应，与服务端 wire 行为
之间没有任何自动锁。结果是：

- 路由/字段变更没有机器可读的契约，前端与桌面端只能靠人工对读；
- 契约漂移无法在 CI 阻断；
- 后续 TS/仓颉类型生成没有可靠输入。

## 2. 目标（对应 issue 范围）

1. **契约导出器**：`Routes.register(app)` → `app.router.getRoutes()` →
   `SwaggerGenerator.generate()`，导出 `contracts/openapi/lanlu.v1.json`。
   导出不依赖数据库/外部服务；生成物入库，CI 校验重新生成无 diff。
2. **P0 路由元数据**：auth / archive / search / tankoubon / asset 五个域的路由补
   `RouteOption`（summary/tags/response；关键请求补 requestBody），P0 路由数 ≥ 40
   （实际登记 64 条，含 2 条 `/api/...` 根级路由）。
3. **golden fixture**：`contracts/fixtures/v1/` 保存关键端点 request/response JSON；
   服务端从 fixture 反序列化请求、序列化响应并与 fixture 做语义比对；桌面端用同一
   批 fixture 反序列化（双向锁 wire 行为）。
4. **breaking diff + 版本规则**：v1 只允许追加；CI 在契约变更时跑 breaking 检查
   （内置 append-only 检查器；`OASDIFF_BIN`/`--oasdiff` 可委托给 oasdiff）。
5. **OpenAPI 3.1 升级**：按 issue 要求**不在本期实现**，以独立 issue 记录。

## 3. 验收标准映射

| issue 验收项 | 本实现 | 可验证方式 |
| --- | --- | --- |
| 导出链可运行、无需数据库 | 服务端 `LANLU_EXPORT_CONTRACT=<path>` 早退分支，在 DB 初始化前返回 | 本机以仓颉 1.3.0-alpha + 1.3.0-alpha stdx 实跑导出（仓库 CI 用 1.2.0）；`python3 -m tools.xtask contract check` |
| 生成物 diff 守卫生效 | `contract export`/`contract check` 规范化后比对；CI build job 重新生成并 `git diff --exit-code` | 本机生成 artifact 后二次导出无 diff；单测覆盖规范化与 diff 逻辑 |
| P0 约 40 条路由有 response schema | `contract_metadata.cj` 为 64 条 P0 路由登记 response（含 binary/raw/envelope） | `contract check` 断言 P0 路由集合每条的 `responses.*.content.*.schema` 非空 |
| fixture 双向序列化测试通过 | 服务端 `contract_fixture_test.cj`（login 请求解码 + login 响应编码）、桌面 `contract_fixture_test.cj`（同批 fixture 解码） | 本机 `cjpm test`（服务端）；桌面侧见测试记录 |
| OpenAPI 3.1 独立 issue | 设计文档记录后续项，本期生成 3.0.0 | review/设计文档 |

## 4. 范围与假设

### 4.1 本期范围

- 五个 P0 域共 64 条路由的 `RouteOption`（集中表，见 design）。
- 导出器 + 规范化/校验/breaking 工具（stdlib Python，无新依赖）。
- 5 组 fixture（login 请求/响应、search 响应、archive metadata 响应、tankoubon list 响应）
  与 manifest。
- CI：build job 重新生成并 diff；guards job 跑契约校验与 breaking（L3 仅在契约相关
  变更上产生于 affected 闭包，见 design）。
- issue 文档与本流水线 skill 补充（skill 变更走独立 docs lane）。

### 4.2 不在本期范围（issue 明示或依赖外部）

- 全量 137 条路由的 response schema（非 P0 路由以默认 `200 OK` 出现在 artifact 中）。
- `contracts/generated/ts` 类型生成链。
- OpenAPI 3.1（需改 ignite fork 或后处理）。
- oasdiff 二进制分发：CI 出口到 GitHub 不稳定，内置 append-only 检查为默认门禁；
  `vars.OASDIFF_URL` 配置后自动下载并优先使用 oasdiff（见 design §7）。

### 4.3 假设

1. 仓库没有 `AGENTS.md` / `docs/worktree.md` / `scripts/worktree.sh`（已核实），沿用
   `docs/skills/issue-pipeline.md` 的 worktree 约定与 xtask 入口。
2. issue lane 基于 `nightly`（`origin/main` 在冻结期落后 nightly，且 #24 依赖 nightly 上
   的 affected 门禁与 CI 结构）；PR 合并目标为 `nightly`。
3. 本机无 1.2.0 官方 SDK；用缓存的 `1.3.0-alpha.20261115001016` SDK +
   同版本 stdx 做编译/导出验证。CI 仍用 `vars.CANGJIE_URL` 指向的 1.2.0。
   语言特性在 1.2.0 上均为既有用法，不引入 1.3 特性。
4. P0 路由清单以当前 route 源码为准（64 条）；新增 P0 路由若未登记元数据，
   `contract check` 会因默认 200 OK 无 schema 而失败。
5. fixture 的语义比对使用 `json.loads` 后结构比较（键序/空白不敏感），因为
   `JsonWriter` 的字段顺序固定但不应成为契约。

## 5. 风险

| 风险 | 影响 | 缓解 |
| --- | --- | --- |
| 1.2.0 与 1.3.0-alpha 编译差异 | 本机验证不等于 CI 1.2.0 | 只用 1.2.0 已有语法/API；CI build job 会重新生成并 diff；types 由两版共同接受 |
| ignite 生成器 HashMap 路径顺序不稳定 | artifact diff 抖动 | xtask 规范化为键排序 JSON 后入库/比对 |
| 64 条元数据手写错误 | 契约与实现不符 | schema 只描述已核对的字段；单测 + 运行时导出对照；非 P0 不伪造 |
| CI 单 runner/串行队列时间 | 新步骤拉长 build/guards | 导出复用 build job 已编译二进制；guards 仅 stdlib Python；不新增 job |
| oasdiff 无法国内获取 | 验收项打折扣 | 内置 append-only 检查默认生效；`OASDIFF_BIN`/`vars.OASDIFF_URL` 为可选增强，文档明示 |

## 6. 回滚

- 运行期行为无变化（RouteOption 只影响 Swagger 文档）；回滚 = revert 本 PR。
- 删除 `contracts/` 与 `contract_metadata.cj` 即可完全恢复；无数据库迁移、无配置变更。
- CI 新增步骤均为只读校验；移除对应 step 即可。
