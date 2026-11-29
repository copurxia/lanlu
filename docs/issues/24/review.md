# Issue #24 审查记录

审查对象：本 lane diff（契约导出 + P0 元数据 + fixture + CI 接线）。
审查方式：自查 diff / AGENTS 约束（仓库无 AGENTS.md，按 docs/skills/issue-pipeline.md）/
错误处理 / 安全 / 性能 / 兼容性 / CI 稳定性。

## 1. 设计一致性

| 检查项 | 结论 |
| --- | --- |
| 契约单一事实源是 ignite RouteOption，未手写第二份 OpenAPI | ✅ 生成链 `Routes.register → app.router.getRoutes() → SwaggerGenerator` |
| 导出不依赖数据库 | ✅ `main()` 在 `.env` 加载后、`DatabaseConfig`/迁移前按 `LANLU_EXPORT_CONTRACT` 早退；实测本机导出于无 PostgreSQL 环境（137 routes） |
| 生成物可复现 | ✅ 导出后由 xtask 键排序规范化；两次独立导出 `--check` 零 diff |
| P0 覆盖可执行化 | ✅ `contract check` 断言 64 条 P0 的 summary/tags/2xx schema；非 P0 不伪造 |
| v1 只追加 | ✅ 内置 breaking 规则（删 path/method/response/property、改 type、新增 required、收紧 enum）；`OASDIFF_BIN`/`OASDIFF_URL` 可选委托 |
| OpenAPI 3.1 不越界 | ✅ 生成 3.0.0，文档记录后续独立 issue |

## 2. 正确性

- `attachContractMetadata` 以 `METHOD /path` 为 key 在注册后挂载；64 条表项全部命中
  （脚本对账：table keys 64 / spec missing 0）。
- operationId 由 method+path 派生，64 个唯一（artifact 校验无重复）。
- 路径参数由 ignite 已解析的 `route.paramNames` 自动补 `ParamSpec`，避免逐个手写遗漏。
- 认证域响应类型逐条对照 controller 的 `reply<T>`：
  - 201：`POST /api/auth/tokens`、`POST /api/auth/admin/users`；
  - `ApiResponse<String>(..., None)`（data=null）：logout / step-up 三个 verify /
    webauthn register verify / admin role / reset-password 等；
  - TOTP start 补全 challengeId/secret/manualEntryKey/otpauthUri/issuer/accountName。
- archive/tankoubon/search 的 raw JSON 形状来自 controller 的 `JsonWriter` 写入点与
  桌面 `dto_test.cj` 既有断言，未凭猜测编字段。
- fixture：login 响应由服务端测试用同一 DTO 构造后逐字节比对（golden），桌面端用
  同一文件反序列化；请求 fixture 由服务端 DTO 解码；search/archive/tankoubon fixture
  由桌面既有解析器消费并由 Python schema 校验。

## 3. 错误处理

- `contract write/check/breaking` 的失败均为 exit 1（校验失败）或 exit 2
  （文件缺失/不可解析，`ContractError <: ConfigError`），不会抛裸 traceback。
- CI 中 oasdiff 下载失败降级为内置检查并 `::warning::`，不让仓库外依赖拖红门禁。
- `--base` 指向的提交没有 artifact（首次引入）时输出 warning 并跳过 breaking，
  P0/schema/fixture 校验仍然执行。

## 4. 安全

- fixture 中 token 为明显假值（例如 "fixture-token-0001"），不含真实凭证。
- 导出模式只读 env `LANLU_EXPORT_CONTRACT` 并写指定路径；不监听端口、不连接 DB、
  不做网络请求。
- 未提交 `web/dist`、`data/`、`master.key`、SQLite、日志、截图或凭证。
- CI 新增步骤不打印 token；oasdiff URL 来自仓库变量，不硬编码外部地址。

## 5. 性能

- 启动期多构建一次 64 项 HashMap，可忽略；RouteOption 只在 Swagger 生成时读取。
- 导出二进制复用 build job 已编译产物，新增步骤仅一次进程启动 + 130KB 文件比对。
- guards 校验纯 stdlib，parse 130KB JSON 为毫秒级；不新增 job/runner。

## 6. 兼容性

- 只使用仓颉 1.2.0 已存在的语法与 ignite 公开 API（`App.router.getRoutes()`、
  `RouteOption.withResponse/withParam`），未引入 1.3 特性。
- 本机因无 1.2.0 SDK，使用 1.3.0-alpha.20261115001016 + 同版本 stdx 编译验证；
  CI 仍走 `vars.CANGJIE_URL` 的 1.2.0。风险与缓解见 requirements §5。
- `apps/server/cjpm.lock` 被本机 alpha cjpm 改写为 version=1 格式，已 `git checkout`
  还原，未入库。

## 7. 测试审查

- 新增/修改测试不会在无 DB 环境误报：服务端 fixture 测试只读文件与 DTO；
  Python 测试纯 stdlib。
- 先红后绿证据见 `tests.md` §1/§2。
- 桌面 fixture 测试本机未编译（缺 SDL3/libvlc/libass），已 `cjfmt` 语法校验并接入
  CI `client-next-test`（contracts 变更 → desktop 受影响）。

## 8. 遗留问题与后续

1. OpenAPI 3.1：ignite 生成器写死 3.0.0；需 fork 或后处理，单独立项（issue #24 验收项）。
2. 非 P0 73 条路由仍无 schema（issue 明确非目标）；后续按域补表项即可。
3. oasdiff 二进制默认不下载；owner 配置 `OASDIFF_URL` 后自动优先使用。
4. `contracts/generated/ts` 类型生成链未实现（issue 非目标）。
5. 本机桌面侧未能编译验证，需首轮 CI `client-next-test` 结果确认。

## 9. code-review 回合（2026-11-30）

对 diff 跑 `code-review` skill（medium），10 条意见逐条对源码核实后处理：

| # | 意见 | 核实 | 处理 |
| --- | --- | --- | --- |
| 1 | archive 写接口实际返回裸 `{operation,success}`，非包络 | ✅ controller `ResponseView.json` 证实 | `rawOption`/`rawBodyOption` + `SCHEMA_OP_RESULT` |
| 2 | tankoubon 列表与 metadata 形状不同 | ✅ `Tankoubon.writeJson` vs `buildTankoubonMetadataObjectJson` | 拆 `SCHEMA_TANKOUBON_LIST_ITEM` / `SCHEMA_TANKOUBON_METADATA`，fixture 同步 |
| 3 | archive/search 时间戳实际为字符串 | ✅ `release_at: String` + `writeValue(String)` | schema 改 string，fixture 改 ISO 时间 |
| 4 | upload init 字段是 `filesize`，且请求含 title/tags 等额外字段 | ✅ `parseInitJson` + 桌面 `lanlu_api.cj` | `filesize` required、`additionalProperties:true`、`category_id` 不限类型 |
| 5 | upload chunk 用 query 参数 + octet-stream body | ✅ controller 读 query/taskId 等 | 三个必填 query 参数 + `application/octet-stream` binary body |
| 6 | 多个端点缺必要 query 参数 | ✅ getPage/`path`、download/`part`、files、tankoubons、search | 补 `ParamSpec`（含 `path` required） |
| 7 | breaking 未比较 format/nullable | ✅ | 增加 format 变化、nullable 收紧；补单测 |
| 8 | oasdiff 不可执行时裸 traceback | ✅ | `try_oasdiff` OSError 降级内置检查 |
| 9 | CI 测试断言误用全局 `git diff` | ✅ 仅命中 cjpm.lock 检查 | 改为提取契约 step 块断言 `--check` |
| 10 | 无基线时 CI 无提示 | ✅ | guards shell 输出 `::warning::` |

修复后重新生成 artifact；`contract check` / 单测见 `tests.md` 更新记录。
