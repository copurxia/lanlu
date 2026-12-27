# 兰鹿四端测试与自动化维护路线图

> 状态：方案已通过“现状盘点 → 能力调研 → 架构设计 → red-team → 文档核验”五道工序。本文是后续实施与验收的基线文档。

**TL;DR**
现状是“测试能力够用、执行链不完整”：服务端根包、MCP、Web 与桌面 Windows 的关键测试没有真正进入 CI，且工具链、lock、未跟踪依赖让结果难以绑定到固定提交。
| 阶段 | 一句话目标 | 量化退出线 |
|---|---|---|
| Phase 0 | 先让构建和测试可复现 | 新 clone 可构建；工具链与 lock 唯一；无未跟踪必需依赖 |
| Phase 1 | 统一入口，让已有测试真跑 | 服务端 12、桌面 261、移动 114（原 32 + Phase 2B 起新增 82）、MCP 30、lcodec 17、Web 至少 4 个现有用例进入 CI |
| Phase 2（2A+2B） | 补契约与四端 P0 空白 | 2A 契约 6–8 人日，2B 四端 14–20 人日；P0 模块逐项有确定性测试 |
| Phase 3 | 分层门禁与 nightly | PR p50 ≤12 分钟；nightly ≤60 分钟；依赖闭包自动触发 |
| Phase 4 | E2E、设备、性能与 ratchet | 关键路径 nightly 稳定；覆盖率和性能有基线门禁 |
三个立即行动项：① 先做 Phase 0，收敛工具链、lock、嵌套仓和分支头克隆；② 建 `justfile` + Python `tools/xtask`，让现有测试真跑；③ 固定 `summary.json` 与 XML 适配层，之后的 CI、AI 修复和覆盖率都复用它。

**版本脚注**：本文引用的 cjpm/unittest 能力，除特别说明外，锚定 **cjpm 1.2.0 手册 / std 1.0.5 文档**。桌面 CI 与桌面 manifest 均已升到 Cangjie 1.2.0（`client-next.yml` 的 Linux / Windows 两处 `setup-cangjie`；`apps/desktop/cjpm.toml:2` 仍写 1.1.0，属最低版本而非 CI 安装版本），服务端为 1.2.0（主构建 `.github/workflows/build.yml:225`，`server-test` 为 `:120`），版本事实源为 `toolchain/versions.toml`。因此 Phase 0 应对 1.2.0 做一次实测，确认 `--include-tags`、`--parallel`、`--coverage` 与 `prop_test` 的行为与文档一致；确认前，不把新能力写成硬门禁。**实测结论（issue #33，2026-12-06，本机 cjv 安装的 cjc/cjpm 1.2.0，`packages/lcodec` 18 例实测）**：
1. `--include-tags <tag>`：CLI 接受并正常退出（0 用例命中时 TOTAL 0、success）；与 `--include-tags xyz` 过滤配合正常。
2. `--parallel <N>`：`--parallel 4` 正常，18 例全绿。
3. `--coverage`：命令被接受且测试正常执行退出 0；但**未产出 `*.cjcov` 文件**（lcodec 下 find 无命中）——覆盖率产物依赖 `--experimental-coverage` 类开关或运行时环境，采集链路仍以 `coverage.yml` + `xtask coverage` 的实际产出来校准（见 issue #34），不在 manifest 层启用。
4. `prop_test`：**可用**。库 `libcangjie-std-unittest.prop_test.a/.so` 随 1.2.0 工具链分发；语法为方法级参数化宏 `@Test[x in random<Int64>()]`（class 级 `@Test` 不支持参数，报 "macro failed to expand"），实测 `propProbe` 用例 PASSED。注意：`@RandomSource` 不是 1.2.0 的宏名（undeclared identifier），文档若引用需更正。
5. 附带：`cjpm bench --baseline-path <dir>` CLI 形态存在（`cjpm bench --help`），实测在缺 SDL 系统库的环境下链接失败，能力本身未否定；bench 门禁仍按 D-07 只报告不阻断。

## 1. 背景与问题

### 1.1 四端与 CI 的现状

| 端 | 现有测试资产 | CI 真实执行情况 | 主要缺口 |
|---|---|---|---|
| 服务端 | 5 个测试文件、12 个 `@Test`，位于 `apps/server/src/contexts/archive/domain/`、`apps/server/src/infrastructure/kv/`、`apps/server/src/shared/config/` | 根包 `cjpm test` 已由独立 `server-test` job 执行（Gitea `build.yaml` 实测通过，run 1482 `PASSED: 12, SKIPPED: 0`）；子包 csorm / pg-driver 为 `:78`、`:84` | routes/controller/auth/migration/WASM host/DTO 基本零测试；无 HTTP 集成与 E2E |
| 桌面端 | 35 个测试文件、283 个 `@Test`，集中在 `apps/desktop/src/net/`、`app/`、`ui/`、`storage/`、`img/`、`i18n/` | Linux 执行 `cjpm test --parallel 1 --timeout-each 60s --report-format xml`（Gitea `build.yaml` 的 `client-next-test`；GitHub `client-next.yml` 同参）；Windows 只执行 `rocksdb_ffi`（`:554`） | `model.cj` 状态机、API 重试/超时、离线崩溃恢复已由 #26 补齐；UI 关键路径与真实交互 E2E、Windows GUI 仍缺 |
| Web | 3 个测试文件、19 个用例 | 已执行 frozen install + typecheck + test:ci（`.github/workflows/build.yml:323`、`:328`、`:333`），随后 build（`:338`） | 19 例已全部迁移到 Vitest 并接入 CI（`frontend/package.json:7` 起有 `typecheck`/`test`/`test:ci`）；仍无组件交互与 E2E 测试 |
| 移动端 | 13 个测试文件、114 个用例（原 8 文件/32 例 + 新增 5 文件/82 例：`a9fff46a` 46、`36803ef6` 9、`1eb69a58` 19、`19bdd372` 8），Jest | **执行 `npm test -- --runInBand --ci`**（`.github/workflows/client.yml:60`、`.gitea/workflows/client.yml:61`） | Phase 2B 已覆盖 6 个 offline store、进度队列重放、`api/client.ts` 拦截器与服务器地址校验；IPv6/协议相对/无 server 场景已覆盖；`api/lanlu.ts`、`api/admin.ts`、session/storage、25 个 screen 仍缺测试；无 Detox/Maestro E2E |
| extension | 4 个测试文件、61 例（Vitest：background 19 + logic 18 + protocol 10 + lib 14） | **执行 `pnpm test` + build + typecheck**（`.gitea/workflows/extension.yaml`、`.github/workflows/extension.yml`，issue #27） | 浏览器 API fake、background/SSE/消息协议已覆盖；扩展 E2E 仍缺（Ph4） |
| MCP | 6 个文件、30 个 Rust 用例 | **构建后执行 `cargo test --locked`**（Gitea `mcp` job 实测通过，run 2468 #6184；GitHub `.github/workflows/cli.yml:35-41` 待镜像修复；`.gitea` 的 `cli.yaml`、`build.yaml` 同步） | 测试已接线；无 stdio/tool 集成测试 |

服务端 `apps/server/cjpm.toml`、桌面 `apps/desktop/cjpm.toml`、Web `apps/web/package.json`、移动 `apps/mobile/package.json` 是四端各自的构建事实源；目前没有统一的本地/CI 任务入口。

### 1.2 可复现性缺陷会污染测试结论

- **（已解决）** `packages/cangjie-gui` 曾是独立 Git 仓库且被 `.gitignore:26` 隐藏，CI 通过 `git clone --branch lanlu-client-next` 取分支头而非固定提交。`87a3887c` 把源码按工作树状态收编进主仓（468 文件），`912fe24c` 删除 `.gitignore:26` 与 `.github/workflows/client-next.yml` 的 Linux/Windows 两处 clone（grep `git clone` 计数 0）；上游 46 个提交历史未进主仓，见 §10.1.5。
- 本轮审计时 `packages/lbase`、`packages/lwindow/src/backend/`、`packages/lwindow/src/displays/` 曾为未跟踪路径；现已由 HEAD `b25f846` 跟踪（分别为 6、1、3 个文件），干净 checkout 不再缺少这些路径。Phase 0 仍需用干净 clone 验证完整性，而不是重新跟踪。
- `apps/server/cjpm.lock` 不是空文件：`[requires]` 锁了 14 条 git 依赖的 commitId（8 直接 + 6 传递），但整体是 v0 旧格式（`version = 0`）；`apps/desktop/cjpm.lock` 及其余 21 个包 lock 为空属正常态——纯 path 依赖不生成锁条目。服务端 CI 在 `apps/server` 内执行 `cjpm update` 并守卫该 lock（三平台同款），仍不是只读安装。实测（Codex 用 1.2.0 在全新 `HOME` 与空 `~/.cjpm` 的冷缓存下执行）：`cjpm update` 退出码 0，`cjpm.lock` SHA256 不变（`1594a8b6…d8f21417`），`version` 仍为 `0`，14 条 commitId 全部未漂移——1.2.0 既不自动升级 v0→v1，也不刷新已锁 commit。
- 工具链已统一：服务端与桌面 CI（Linux/Windows）都是 1.2.0（`toolchain/versions.toml`）；`apps/desktop/cjpm.toml:2` 的 `cjc-version = "1.1.0"` 是最低要求，不是 CI 安装版本。
- 桌面路径白名单（`.github/workflows/client-next.yml:5`、`:30`）已补齐依赖闭包：`push` 与 `pull_request` 两处各 23 条，原漏掉的 10 个包及 `tools/`、`toolchain/`、`justfile` 均已纳入，无重复条目；完整的 affected matrix 已由 issue #23 接入 Gitea CI（`.gitea/workflows/build.yaml` 的 `plan` / `ci-required`）。
- `cangjie-repo.toml` 只是中心仓 registry 配置，与工具链版本无关；它不应出现在工具链裁决或测试缓存 key 的核心语义里。

### 1.3 测试能力不是瓶颈

仓颉/cjpm 已具备过滤、标签、并行、超时、XML 报告、覆盖率、mock、参数化/属性测试和 bench 基线对比。真正的限制有三类：流水线未接入；设备侧缺少官方自动化驱动；本仓部分内部依赖尚未接口化，导致测试替身无法注入。

## 2. 目标与非目标

### 2.1 目标

1. 新同学执行 `git clone` 后，只需 `just setup && just build`，不手工 clone 依赖。
2. 本地与 CI 共用同一任务入口和同一套退出码。
3. 已有测试先真正执行，再补空白；覆盖率先采基线，再 ratchet。
4. PR 只承担快速、确定性的 L0–L3；慢测试下沉 nightly/release。
5. 所有机器结果可落到 `summary.json`，失败可定位到 target、test_id、文件与行号。
6. Windows、OHOS 按可兑现的能力分档，不承诺“全平台自动全绿”。

### 2.2 非目标

- 短期不引入 mutation testing。
- 不建设“一套平台统管四端 E2E”的重型方案；先用各端原生工具。
- v1 不用仓颉重写 xtask；仓颉版只保留给后续需要类型系统、测试运行时或包图深度集成的任务。
- 不在本轮把 OpenAPI 3.0 升级为 3.1；3.1 单独立项。
- 不把 `frontend`、`extension`、React Native `client` 的 pnpm workspace/包管理器迁移与测试门禁混做；RN 迁移风险高，延后。
- 不要求所有服务端 context 立刻完成 repository 接口化；“真 Postgres + `handleForTest`”先落地，接口化单列前置改造。
- 不把 OHOS 设备测试写成 PR 自动门禁；只承诺 TestClass 粒度可跑和 release 前置检查。

## 3. 决策记录

| ID | 决策 | 理由与边界 |
|---|---|---|
| D-01 | v1 的 `tools/xtask` 用 Python 实现 | 解决 bootstrap：`setup/doctor` 必须在仓颉工具链缺失时仍能运行；CI 已依赖 Python；Windows 行为比 shell 稳定。要求 Python ≥3.11，CI 显式固定 3.12 |
| D-02 | Python xtask 只做编排与守卫 | 包图、任务选择、报告汇总、依赖守卫、退出码归 xtask；具体测试逻辑留在各端原生框架。`setup/doctor` 永久保留非仓颉实现 |
| D-03 | 仓颉版 xtask 作为远期候选 | 保留给三类任务：需要包图/类型系统耦合的分析；需要与测试运行时同进程的 reporter/覆盖合并/fixture 生成；长期替代 Python 编排层 |
| D-04 | PR 门禁固定为 L0–L3 | L0 全局；L1/L2 按 affected 包；L3 契约变更必跑。L4/L5 不进 PR |
| D-05 | 工具链单一事实源放 `toolchain/` | 允许按 target 声明例外：server 1.2.0，desktop 暂留 1.1.x。`xtask doctor` 校验 workflow、manifest、lock 与事实源一致。Phase 0 做一次 desktop 升 1.2.0 的验证性构建，成功则消除例外 |
| D-06 | 覆盖率先测基线，再 ratchet | 禁止现在拍 70%。先出报告，再按包锁 baseline，最后对增量/核心包阻断。`--branches` 只报告 |
| D-07 | Windows/OHOS 分档承诺 | Windows 承诺编译 + FFI 子集 + 无 GUI 冒烟；OHOS 主机逻辑自动化，设备侧 TestClass 粒度 + `ability_delegator`（SA 65866）就绪性前置检查 + release 人工清单。后者仅单例社区报告，未证实为普遍约束 |
| D-08 | 契约复用 ignite，而不是另写一套描述 | 用 `app.interfaceSpecs()` + `SwaggerGenerator` 导出；**3.1 已升级（issue #43，2026-12-06，方案 B）**：生成器仍出 3.0.0，`contract write` 的 canonical 流水线统一 `upgrade_spec_31` 后处理（nullable→类型数组），入库 artifact 为 3.1.0；breaking 两侧归一后比较，跨版本基线不误报 |
| D-09 | 服务端 L2 用同进程真实 HTTP + 真 Postgres | 抽出 `bootstrapForTest()`，调用 `handleForTest`。controller 当前直接依赖静态 DAO，不能假装已有 fake repository 缝隙 |
| D-10 | 统一报告消费层 | `summary.json` 是 CI、PR 评论和 AI 自诊断的机器接口；cjpm XML 非 JUnit 同构，必须自建适配器 |
| D-11 | pnpm 版本先统一到 10.33.0 | `frontend/package.json:6` 与 `apps/extension/package.json:6` 已声明 10.33.0，`extension.yml:19` 已在工作树改为 10.33.0；workspace 迁移另开 PR |

## 4. 测试分层与矩阵

### 4.1 L0–L5

| 层 | 测什么 | 工具 | 单次预算 | 触发 | 进 PR |
|---|---|---|---|---|---|
| L0 静态/契约 | 格式、lint、类型、依赖白名单、生成物无 diff、OpenAPI breaking diff | `cjfmt`、`cjlint`、`tsc`、eslint、`cargo fmt/clippy`、`xtask check` | ≤2 分钟 | 每 PR | 是，全局 |
| L1 单测 | 纯函数、DTO、状态机、重试/超时、解析器；禁真实网络与时钟 | `cjpm test`、Jest、Vitest、`cargo test` | ≤5 分钟/分片 | PR、merge queue、nightly | 是，按包 |
| L2 模块集成 | 路由 + 真 PG、鉴权中间件、迁移、临时目录存储、fake HTTP | `cjpm test`、Postgres service、MSW、Jest fake timers | ≤12 分钟/分片 | PR、merge queue、nightly | 是，按模块 |
| L3 跨端契约 | wire fixture、DTO 双向序列化、版本兼容 | OpenAPI JSON、golden fixtures、`xtask contract` | ≤3 分钟 | PR、nightly | 是，契约变更必跑 |
| L4 系统冒烟 | 桌面 Xvfb/Weston、Web Playwright、Android debug 启动、MCP stdio | Xvfb、Weston、Playwright、Detox、`cargo run` | 45–60 分钟 | nightly、release | 否 |
| L5 设备/性能 | OHOS 真机、Windows GUI、GPU、soak、benchmark | `hdc`、Windows runner、lavapipe、`cjpm bench` | 90–120 分钟 | nightly 可选、release | 否 |

### 4.2 服务端与桌面端矩阵

图例：CI = 当前真实执行；有 = 有测试但未执行；坏 = 有测试但不可运行；无 = 零测试。

| 端/模块 | L0 | L1 | L2 | L3 | L4 | L5 | 阶段 |
|---|---|---|---|---|---|---|---|
| 服务端 routes/controller | route 清单/OpenAPI diff｜部分（#24） | handler 纯逻辑、DTO 序列化｜`cjpm test`｜有（#25） | `bootstrapForTest` + `handleForTest` + 真 PG｜有（#25：archive/search/tankoubon/asset/smart_filter） | 响应 golden fixture｜部分（#24） | 黑盒 API 冒烟｜无 | 负载/soak｜无 | Ph2 |
| 服务端 auth/session | 权限矩阵 lint｜无 | token 过期/刷新/撤销｜无 | 401/403 中间件集成｜有（#25：匿名 401/普通 403/admin 200/login） | cookie/header fixture｜无 | 登录链路 E2E｜无 | — | Ph2 |
| 服务端 migrations | 顺序/lint｜有（#25 排序/去重） | 版本解析｜有（#25） | 空库 up/down + 事务｜有（#25：全量 up + V009 down/up，schema teardown 兜底） | schema snapshot｜无 | 空库启动｜无 | 升级 soak｜无 | Ph2 |
| 服务端 WASM host/plugin | capability manifest｜无 | 沙箱边界单测｜无 | wasm fixture host｜有（#25：host-call fixture，无需 WasmEdge） | host ABI fixture｜有（#25 请求/参数逐字节） | 插件 E2E｜无 | fuzz/soak｜无 | Ph2 |
| 服务端 DTO/interfaces | OpenAPI diff｜部分（#24） | 序列化单测｜有（#25：auth/smart_filter/envelope） | 路由响应快照｜部分（#24 fixture） | golden fixtures｜有（#24） | — | — | Ph2 |
| `csorm`/`postgresql-driver` | schema lint｜部分 | 24 + 87 例｜CI | PG container｜部分 | — | 启动冒烟｜无 | — | Ph1/Ph2 |
| 桌面 `net/` | DTO/API lint｜无 | 重试/超时/假时钟｜有（#26：重试策略/分片重试/read timeout/离线回退 6 例，假时钟） | fake HTTP server｜有（#26：`FakeHttpServer` 127.0.0.1 临时端口） | 服务端 fixture｜部分（#24 契约 fixture 4 例） | — | 断网 soak｜无 | Ph2 |
| 桌面 `app/model.cj` | 状态枚举 lint｜无 | 登录/切服/上传/taskpool 状态机｜有（#26：`model_flow_test.cj` 10 例） | fake net/storage｜有（#26：fake HTTP + 注入临时 OfflineCache） | — | headless 场景｜无 | — | Ph2 |
| 桌面 storage/offline | schema/version｜有（`db_schema_test`） | 临时目录 CRUD｜有（`offline_cache_test` 等） | 崩溃/重启恢复｜有（#26：运行中 DB 目录快照重开 2 例，含 WAL/progress retry 状态） | schema fixture｜无 | — | 长时 soak｜无 | Ph2 |
| 桌面 ui reader/library/login | `cjlint`｜baseline 门禁（#31） | helper/logic｜5 个测试文件 + CUI 语义/路由单测（`ui_session_test.cj` 8 例）+ `cui_kittest` 自测 15 例 | 页面级 UI 自动化｜`AppHarness` 97 例（登录/书库/书架/搜索补全/详情与溢出菜单/合集/阅读器及 dock/设置各板块/高级筛选/上传拖放与冲突/元数据编辑器与资产/字体/传输清理/自动播放与条漫/音频/主题/语言/服务器弹窗/标题栏；4 个语义快照 + 可访问名检查） | 语义快照｜4 页 golden（`tests/snapshots/semantics/`） | Xvfb snapshot/Weston｜部分 | 视觉差异/性能｜无 | Ph3/Ph4 |
| 桌面 lcodec/lwindow/lgpu | ABI/符号｜部分 | 17/47 等现有例｜部分 | stub FFI/离屏渲染｜部分 | 协议 fixture｜无 | render smoke｜部分 | GPU/真机｜无 | Ph1/Ph4 |

### 4.3 Web、移动端、extension、MCP 矩阵

| 端/模块 | L0 | L1 | L2 | L3 | L4 | L5 | 阶段 |
|---|---|---|---|---|---|---|---|
| Web layout hooks | `tsc`/eslint｜无 | 4 例 `node:test` 可跑；3 例 vitest 坏 | RTL 组件测试｜无 | — | Playwright｜无 | 性能｜无 | Ph1/Ph4 |
| Web unified-menu | `tsc`/eslint｜无 | 12 例 vitest 坏 | RTL 交互｜无 | — | Playwright｜无 | — | Ph1/Ph2 |
| Web 页面/API client | typecheck｜无 | 无 | MSW 网络 mock｜无 | OpenAPI fixture｜无 | 关键路径 Playwright｜无 | — | Ph2/Ph4 |
| 移动 offline stores | eslint/tsc｜CI | 6 个 store｜CI 28 例（2 套件，`a9fff46a`） | fake timers/队列重放/持久化恢复｜已覆盖 | — | Detox｜无 | 电池/soak｜无 | Ph2 |
| 移动 api/lanlu.ts/拦截器 | typecheck｜CI | 1186 行客户端｜无 | axios mock/MSW｜`client/src/api/client.test.ts` 40 例（同源解析器、拦截器、URL 工具）；`api/lanlu.ts` 业务端点仍无 | fixture｜无 | Detox｜无 | — | Ph2 |
| 移动 screens | typecheck｜CI | 仅 4 个 reader helper｜CI | 渲染测试｜无 | — | Detox｜无 | — | Ph2/Ph4 |
| extension | typecheck/build｜CI | 61 例 4 套件（Vitest）｜CI `pnpm test` | 浏览器 API fake（storage/tabs/runtime/messaging/alarms）｜61 例 | SSE v2 payload/队列持久化 fixture｜`test/fixtures/message-protocol.json` | 扩展 Playwright｜无 | — | Ph2/Ph4 |
| MCP | `cargo fmt/clippy`｜无 | 30 例存在｜CI 跑（Gitea 实测通过，run 2468） | stdio/tool 集成｜无 | tool schema｜无 | 客户端冒烟｜无 | — | Ph1/Ph2 |

### 4.4 桌面三档

| 档位 | 范围 | 门禁 |
|---|---|---|
| Linux 全量 | L0–L3 全部桌面测试；L4 Xvfb/Weston 冒烟 | PR 跑 affected L1/L2；nightly 跑全量与 headless 冒烟 |
| Windows 子集 | L0 编译/格式；`rocksdb_ffi` 现有 10 例；后续最多扩到可离屏的纯逻辑包 | nightly/release；**不承诺 GUI 自动化** |
| OHOS 手工门禁 | 主机侧纯逻辑用 `cjpm test`；设备侧 TestClass 粒度结果与清单；`ability_delegator`（SA 65866）就绪性检查（仅单例社区报告，未证实为普遍约束） | release 前置检查；**不承诺 PR 自动全绿** |

## 5. CI 架构

### 5.1 四条流水线

| 流水线 | 触发 | 内容 | 预算 | required |
|---|---|---|---|---|
| PR 快速门禁 | 所有 PR；docs-only 走空计划（不用 paths-ignore，required 才有结论） | L0 全局；L1/L2 受影响包；L3 契约 | p50 10–12 分钟，p95 ≤15 | 单一 `ci-required` 聚合 |
| Merge queue | `merge_group` | 同 PR，强制受影响 L2 | ≤18 分钟 | 同一聚合检查 |
| Nightly | 每日定时 + 手动 | 全量 L0–L4、覆盖率、Windows 子集、Web E2E、Android debug、MCP | 45–60 分钟 | 失败通知，不阻塞 PR |
| Release | tag/手动 | 全量、签名产物、OHOS 人工清单、性能/bench | 90–120 分钟 | release gate |

**Gitea runner 约束（实测）**：Gitea（`git.copur.xyz/copur/lanlu`）只有 **`ubuntu-latest`** 在线，且标签精确匹配、不回落——`runs-on` 写 `windows`、`self-hosted`、`ubuntu-24.04` 等只会让任务停在 `waiting`。因此拓扑定为：**Gitea = ubuntu 快速门禁镜像；Windows 与平台专属验证（`windows-build`、OHOS、GPU、soak）只在 GitHub Actions**。`.gitea/workflows/**` 现有 9 个 job（`build.yaml` 5、`cli.yaml` 1、`client.yml` 2、`extension.yaml` 1）全部 `runs-on: ubuntu-latest`；`build.yaml` 的拓扑为 `orm-test` → `server-test` → `build`（26.04 容器内构建 + lcodec 17 例）→ `package`（镜像 smoke + RocksDB soname）与 `mcp`；其中 `build.yaml` 的 `build` job 用 `container: ubuntu:26.04@sha256:6a0611…` 固定到运行镜像同一快照（用于验证链接 ABI，`:225-226`），因镜像不自带 Node，首个 step 先装 `nodejs git ca-certificates` 再 `actions/checkout`（`:230-243`）；原 `.gitea/workflows/windows-ffi.yaml` 已由 `13b54ae4` 删除，其“编译 bridge → `cjpm test` → 打 PASS”是 GitHub `windows-build` 的真子集，无覆盖缺口。取证：仓库级/站点级 runner API 无权限，改用任务历史——最近 500 条任务中 `build.yaml` 312、`extension.yaml` 146、`client.yml` 37、`cli.yaml` 5，`windows-ffi.yaml` 0 且 run `2411` 自 21:03 起停在 `waiting`。另经只读核对并已修正：`.gitea/workflows/client.yml` 的 `android-release`（`:73`）在 `f9faad3e` 之前**不是 tag 门控**——push/PR（`client/**`、工作流自身）、`workflow_dispatch` 与每日 20:30 UTC `schedule`（`:4-16`）都会在 `quality` 通过后构建 release APK，job 级超时 60 分钟。`f9faad3e` 起该 job 加 `if: ${{ github.event_name == 'schedule' || github.event_name == 'workflow_dispatch' }}`（`:77`）、`timeout-minutes: 30`（`:80`）；push/PR 只跑 `quality`（`:30`，`timeout-minutes: 20`），nightly release 发布仍限定 schedule/dispatch（`:200`）。实测 run 2472（`bf176a55`）：`quality` 1m5s success、`Android release APK` **skipped**，降频生效。

### 5.1.1 CI 环境约束与已知问题（2026-11-20 实测）

| 约束 | 实测表现 | 影响与处置 |
|---|---|---|
| 单 runner 串行 | Gitea 只有 `ubuntu-latest` 一个在线 runner，job 严格串行。run 2466 的 `Android release APK` 卡在 `configureCMakeRelWithDebInfo[arm64-v8a]` 46 分钟后失败（总 57m44s），期间 run 2468 的 `build.yaml` 一直排队 | 长 job 不得与快速门禁同队列；Android 已降频（`:77`）并收紧到 30 分钟（`:80`）；不要假设“提交了就会立即跑” |
| 出口网络不稳定 | run 2471（`bf176a55`）三个 job 同时因网络红：`orm-test` 的 `archive.ubuntu.com`/`packagecloud.io` apt 超时（`postgresql-client-16 : Depends: postgresql-client-common (>= 182~) but it is not installable`）；`build` 在 `Set up job` 拉 `https://github.com/actions/checkout` 报 `TLS connect error: unexpected eof while reading`；`mcp` 报 `E: Unable to locate package musl-tools`。run 2466 另有 `repo.reactnative.dev` 读超时 46 分钟 | 此类红不作为代码回归信号；失败原样上报，不用自动重试掩盖；重活避免在断网窗口串行依赖外网 |
| 无 cancel/rerun API（当前 token 无权限） | 实例 swagger 的 actions 命名空间只有 runs `get`、tasks `get`、runners/secrets/variables/dispatch，**无 cancel 路由**；`DELETE` 返回 405，web `POST /actions/runs/{n}/cancel` 返回 `Not found.`，job 页面 `canCancel:false`；`canRerun:false` | 僵死 job 只能等自身失败或硬超时；不设计依赖 cancel/rerun 的自动化，需要人工介入时交 owner |
| 僵尸 run | `windows-ffi.yaml` 已由 `13b54ae4` 删除，但 `/actions/runs` 仍统计到 **13 条 `waiting`**（另有 9 条 `cancelled`），无 cancel 通道 | **需 owner 清理**；清理前这些 run 永久占位，会干扰“排队是否正常”的判断 |
| GitHub 镜像阻塞 | `github.com/copurxia/lanlu` 的 `refs/heads/main` 自 2026-11-20 起停在 `cd914c29b514c2809e75ae0b1fcdb374f85920f1`，未追到 `ba90f32e`/`bf176a55`；`/repos/copur/lanlu/push_mirrors` 返回 403（需 owner 或 admin write），仓库元信息 `mirror:false`、`original_url:""` | `.github/workflows/**`（`client-next.yml` 桌面/Windows 链路）**无法用当前代码验证**，需 owner 修复镜像后重跑；在此之前 GitHub 侧任何结论只对旧代码成立。**2026-11-29 更新：镜像已恢复同步（全分支在位），GitHub Actions 正常触发。**服务端根测试与 lcodec 已迁到 Gitea（`294bb31c`、`129b470b`），不再依赖 GitHub 验证 |
| smoke soname 可观测性 | `bf176a55` 在 smoke 成功路径加了 `linked RocksDB library:` 打印，但此后 `build.yaml`（run 2471）在 `build` 阶段断网失败、`package` skipped，该行**尚未在真实容器中出现过** | `.so.9.11` 仍属推断（构建容器装 `librocksdb-dev`、运行镜像装 `librocksdb9.11`），**待下一次 `package` 实跑确认** |
| 残留 `uses:` 仍单点依赖 github.com | `bfe7b753` 已把 11 处 `actions/checkout` 换成本地 clone（`github.server_url` + token），run 1506/1511 实证 `checked out … (1091 commits)` 且不再访问 github.com。但 `.gitea/workflows/**` 仍有 **23 处**活跃 `uses:`（`build.yaml` 14、`client.yml` 6、`extension.yaml` 2、`cli.yaml` 1），按 action 拆：`upload-artifact` 7、`setup-node` 4、`setup-cangjie` 3、`build-push-action` 2、`cache` 2，`setup-buildx`/`login`/`setup-python`/`setup-java`/`download-artifact` 各 1 | 任一 action 取不到，job 在 `Set up job` 阶段即失败：run 1511 的 `guards`(3s) 与 `package`(1s) 就是 04:33 runner→github 代理断线（`192.168.0.202` 连不上，日志停在 `git fetch 'https://github.com/actions/setup-python'` 与 `actions/download-artifact`），同一窗口 extension run 1512 的 7 个 job 全挂，而 run 1509 的 `guards` 为 success——**瞬时断线，不是配置回归**。缓解：后续改动不新引 `uses:`；action 缓存/镜像属 owner 配置 |
| 外部 git 依赖无重试、无 pin | 构建期直接 clone 两个外部仓库：`cjpm.toml:15` 的 `ignite`（`gitcode.com/copur/ignite-cangjie.git`，`branch = "stdx"`）与 `.gitea/workflows/build.yaml:270`、`:448` 的 WasmEdge（`github.com/WasmEdge/WasmEdge`）。run 1511 的 `server-test` 因 gitcode 瞬时 reset 失败（同 run 的 `build` 用同一套依赖成功）；WasmEdge 在 run 1490/1506 各静默挂起一次（后者 22 分钟，占死单 runner） | WasmEdge 侧已由 `ba1747e9` 加 `timeout 300` + 单次重试，run 1511 实测 clone 10–13s、**重试未触发**；gitcode 侧仍无看门狗。两者都跟分支头而非固定提交。推荐方案：vendored tarball + sha256 校验（独立 PR，代价是仓库体积与升级流程）；次选 runner 侧镜像缓存（需 owner）。在此之前，此类失败按基础设施失败归类 |

### 5.1.2 nightly 分支策略（2026-11-29 修订：每周合并窗口，模仿 Linux merge window）

分支默认合并到 `nightly` 做集成验证；`main` 只在每周固定合并窗口内接收 nightly 累计的变更，窗口外保持冻结：

1. **默认合入 nightly**：PR 创建后，把 head 分支合并到 `nightly`；合并前先把最新 `main` 同步进 `nightly`，避免 nightly 长期偏离主线。
2. **每周合并窗口**：`.gitea/workflows/merge-window.yml` 在**每周一 06:30（北京时间）**触发，窗口持续到**周二 06:30**。窗口内把 `nightly` 合入 `main`；窗口外 `main` 冻结，不做自动合并。
3. **窗口边界用 merge commit**：即使 `main` 是 `nightly` 的祖先也使用 `--no-ff`，提交信息带 `merge window YYYY-Www` 标记，便于按窗口审计；任何环节**绝不 force push**。
4. **一个窗口只合一次**：成功后推送 `merge-window/YYYY-Www` 注解 tag 作为窗口完成标记；同一窗口重复触发直接跳过。
5. **入场门禁**：只有 nightly HEAD 的所有 Actions run 全部 `success` 才合并（等价于 linux-next 先跑绿）；拿不到结论、仍在排队或未全绿一律跳过，不合并半绿状态。`actions/runs` 拉取按 5s/15s 退避最多重试 3 次（HTTP 554、超时、0 字节响应均视为失败）；重试耗尽仍拿不到结论时**不合并**，且 workflow 以 `::error::` + 非零退出让窗口失败可见（不再静默成功；2026-W49 因 554 静默丢窗口，见 issue #52）。
6. **基线一致**：`main` 必须是 `nightly` 的祖先。若 `main` 有 nightly 未包含的提交（例如窗口外紧急修复），窗口跳过，先手工把 `main` 合入 `nightly` 并重新跑绿。
7. **紧急合并**：窗口外只有手动 dispatch 且 `force=true` + `reason` 非空时才执行；其余窗口外触发一律拒绝。
8. **完成的分支即收尾**：某批改动已随窗口进入 `main` 后，对应 PR 关闭（注明由合并窗口带入）、远端分支删除；合并冲突或推送失败不强行覆盖，跳过并在 issue 与 PR 注明原因。
9. **工具注意**：本实例（Forgejo，gitea-1.22 兼容层）没有 `POST /repos/{owner}/{repo}/merges` 端点（实测 404 page not found）；自动合并改用 `POST /repos/{owner}/{repo}/pulls/{index}/merge`，或本地 `git merge` + push 兜底。Forgejo Actions 的 `schedule` 只扫描**默认分支**上的 workflow，因此 `merge-window.yml` 落到 `main` 后才会定时触发；首次激活需要先把它带入 `main`。Clone 阶段的 `git fetch` 对 HTTP 554、`expected 'packfile'`、`RPC failed`（以及不可达等传输失败）最多重试 3 次，退避 5s/15s；每次失败先清理 `.git/refs/remotes` 与 `FETCH_HEAD` 再试，最终失败输出 `::error::` 并非零退出。fetch/错误输出统一走 stdout：Forgejo 会丢 stderr，2026-W49 run 1736 因此只剩无错误文本的 exit 1（issue #52）。
10. **回流通配**：workflow 推送用 `secrets.NIGHTLY_SYNC_TOKEN`（带 `main` 写权限的 PAT），未配置时退回 Actions 默认 token；若 `main` 设了分支保护，需为该 token 放行。

GitHub 镜像 `copurxia/lanlu` 已恢复同步（2026-11-29 实测：全部分支在镜像上，含 `nightly`，但比 Gitea 落后数个 merge，非实时）。GitHub Actions 已随 nightly 推送自动触发且通过（`Build` #185/#179、`Build lanlu-mcp` #25 实测绿）。已知红点（2026-12-04 逐条核验日志并修复）：

- `Client CI` 定时构建的发布步骤偶发 `Too many retries.`（GitHub API 瞬时故障）。原「重试一次」在 12-01/02 实测**重试成功但 job 仍因首次失败而红**；已改为首次发布 `continue-on-error` + 按 `steps.publish-nightly.outcome` 触发重试（重试成功即绿，两次都失败仍红）。
- `Client Next CI` 的 `Build client-next on Windows`：`apps/desktop/build.cj` 只有非 Windows 的 `buildLwpNative()`，`main()` 却无条件调用 → Windows 编译 build 脚本报 `undeclared identifier 'buildLwpNative'`；已补 Windows no-op 变体（mingw 目标不链接 lwp 原生库）。
- `Client Next CI` 的 `Run lwindow backend.lwp tests`：`packages/lwindow/cjpm.toml` 缺 `-rpath`，且 job 级 `LD_LIBRARY_PATH` 用 `${{ github.workspace }}`（容器内工作目录其实是 `/__w/...`）→ `liblwp_native.so` 加载失败 exit 127；已补 `-rpath`（同 `packages/lwp`）并改为 checkout 后按 `$PWD` 写入 `GITHUB_ENV`。
- `Client Next CI` 的 `Build client-next on Windows`（镜像同步后实测 run 47385264269，第 12 步）：补上 `buildLwpNative` 的 Windows 变体后越过编译，下一环暴露——MSYS2 UCRT64 把 freetype 头装在 `<prefix>/include/freetype2`，而 Windows 版 `buildSubtitleNative()` 编译 ass 桥时没带 `-I` → `lanlu_ass_bridge.c:19: fatal error: ft2build.h: No such file or directory`；已补 Windows 版 `freetypeCflags()`（`<prefix>` 由 `MINGW_LIBRARY_PATH` 反推，也可用 `MINGW_FREETYPE_INCLUDE_DIR` 直接指定；取不到时保持空数组，让编译以原始报错失败）。`apps/desktop` 修好后，**包级 pre-build**（`packages/libass_ffi/build.cj` 的 `compileBridge`）以同样的报错接棒（run 47446736252 第 12 步实测）——ass 桥有两条独立编译路径，两处都要带 `-I`；Windows link-option 同时预防性补上 `-lfreetype -lharfbuzz -lfribidi`（lld 不自动拉 libass 的传递依赖）。
- `Client Next CI` 的 `Run lwindow backend.lwp tests`（同 run，第 18 步）：`-rpath` 修好后测试真的跑起来了，但录制/回放两个用例仍红——用例把录制文件写死到开发者本机路径 `/workspace/lanlu/tmp/lwpt`，CI 里该目录不存在 → native `fopen` 失败 → `traceOpen` 返回 false（`[ FAILED ] CASE: replayEventDecodesAndReplays`）；已改为包内 `target/lwpt`（按需创建目录，`target/` 已 gitignore），本机与 CI 行为一致。
- `Client Next CI` 的 `Run headless snapshot smoke test`（run 47446736252 第 23 步）：lwindow/客户端测试全部通过后，首次执行到 smoke——`beginScene: 需要渲染后端（SDL 路径已移除）`。这是 **P5 渲染迁移的历史欠账**（11-20 收编 cangjie-gui 时删除了 SDL 渲染路径），不是新回归：renderer 只认 lgpu Canvas 后端，而无壳环境（Xvfb、无 OHOS 壳、无 `LANLU_*_SURFACE_ID`）下 `installLgpuBackendIfRequested` 拿不到 surface，首帧必崩。Client Next CI 在 GitHub 上从未跑到过这一步（更早的步骤一直红），欠账今天才暴露。修复需要 lgpu 离屏渲染（offscreen surface）支持，属产品级工作；在此之前该步骤保持 `continue-on-error: true`（失败可见但不阻塞），契约测试防止悄悄转正。注意其后第一次真正执行的 Wayland smoke 与 Linux deb 打包可能继续暴露问题。
- `Quality report` 的 cjfmt advisory：build.cj 系列已按 `cjfmt -c apps/desktop/cangjie-format.toml` 全文件格式化，存量差异清零；该步骤仍是 advisory（`continue-on-error`），转正待 baseline 全量格式化后。
- Gitea 侧 `build.yaml` 的 `orm-test` / `server-test`：`scripts/setup-cangjie-toolchain.sh` 只把 `<sdk>/bin` 写进 `GITHUB_PATH`，而 `cjpm` 在 `<sdk>/tools/bin` → `cjpm: command not found`（exit 127）；已补导出 `tools/bin`。

已知但尚未修复（2026-12-05 核验 Gitea run 3161/3163/3167/3169 的 job 日志后记录）：

- Gitea `build.yaml` 的 `ci-required` 不用 `needs`，会先抢到唯一的 runner，再轮询其他 job 的 commit status（`scripts/ci_wait_statuses.py --timeout 2100`，约 35 分钟）；单 runner 下它等的那些 job 排在它后面，永远起不来 → 每个新提交白等 35 分钟后失败（run 3161/3163 与本次改动无关，`a67dcf3c` 同样是 35m13s）。要根治得加 runner 或改门禁结构（如把 `ci-required` 改成 `needs` 聚合），后者在本实例上有过「Blocked by required conditions」的历史问题，未贸然改。
- Gitea `build.yaml` 的 `build` job 在编译 WasmEdge 时被 OOM 杀掉（`c++: fatal error: Killed signal terminated program cc1plus`），属 runner 内存上限问题，与代码无关。

### 5.2 affected 依赖闭包

测试 workflow 不再手写 `paths` 白名单。每个 PR 先跑轻量 `plan` job：

1. `python3 -m tools.xtask affected --base <sha>` 读取 `cjpm.toml`、`Cargo.toml`、`package.json`、lock 与 path 映射。
2. 建包图，按依赖反向闭包。示例：`lbase` → `lgpu/lwindow/portcheck/client-next`；`lcodec` → `portcheck/client-next`；`lwp` → `lwindow`。
3. 输出 `plan.json` / `matrix.json`，GitHub `fromJSON` 直接消费。
4. 守卫：path 依赖目标不存在时，`build_graph` 默认记 `missing_path_dep: <pkg> -> <path>` warning 并跳过该边（`tools/xtask/graph.py:268-274`），`--strict` 下才抛 `ConfigError`（exit 2）；目标目录存在但未被 Git 跟踪时，`doctor` 记 warning（`tools/xtask/doctor.py:144-147`），`--strict` 下提升为 error（`doctor.py:150-152`）。CI guards 不带 `--strict`，干净 checkout 不会因此变红。

至少纳入以下曾被漏掉的依赖：`lbase`、`lcodec`、`lwindow`、`lwp`、`lgpu`、`portcheck`、`lplatform-ohos`、`lplatform-wayland`、`lpack-ohos`、`sdl_stub_ffi`。以后新增包只改 manifest，不改 workflow 清单；依赖图缓存到 job artifact，允许一键回退“全量模式”。

**Phase 3 落地（issue #23）**：`.gitea/workflows/build.yaml` 新增 `plan`、`wayland-test`、
`ci-required` 三个 job。`plan` 运行 `python3 -m tools.xtask plan --github-matrix --base <sha>`
并输出 `ci.orm/server/build/desktop/mcp/wayland/...` 布尔，`plan.json` / `matrix.json`
作为 `ci-plan` artifact 入库；base 不可用、plan 失败或非 docs 的空计划自动回退全量。
`lplatform-ohos`（无 manifest）与 `lplatform-wayland`（Cargo）已补进包图。
各测试 job 用 `needs.plan.outputs.<group>` 门控，成功后由 `scripts/ci-summary.sh`
写 `summary.json` 并上传；`ci-required` **不使用 `needs`**（旧版 needs 聚合 job 曾延迟
约 19 分钟才调度，形态同 go-gitea#27906 报告），改为自己重算 plan +
`scripts/ci_wait_statuses.py` 轮询 commit status，再以
`xtask gate-result --needs --plan` 聚合；
plan 要求运行却被跳过的 job 也判红。PR 触发新增 `pull_request`（不用 `paths-ignore`：
docs-only 走空计划，保证 required check 有结论），`package`（镜像）在 PR 跳过；
普通分支 push 不再触发重型 build。

### 5.3 缓存、产物与并发

| 项 | 规则 |
|---|---|
| Cangjie 缓存 | `key = cangjie-${os}-${hashFiles('**/cjpm.lock','**/cjpm.toml')}-${matrix.pkg}`；**不放 `cangjie-repo.toml`** |
| Node 缓存 | pnpm store 按各自 lock；npm 按 `client/package-lock.json` |
| Rust 缓存 | 按 `**/Cargo.lock` 与 `rust-toolchain.toml` |
| 产物 | `test-results/**/*.xml`、`coverage/{merged.json,html,xml}`、`screenshots/{actual,expected,diff}`、`summary.json`、`logs/*.log` |
| 并发 | `concurrency.group = ci-${pr_number || ref}`，`cancel-in-progress: true` |
| fork PR | 仅 GitHub-hosted runner；不注入 secrets；不做签名发布 |
| required | `ci-required` 只读取 `summary.json` 和 job 结果，不承载业务测试 |

### 5.4 可执行骨架

```yaml
# PR 门禁（伪代码）
on:
  pull_request:
    paths-ignore: ["docs/**", "**/*.md"]
  merge_group:
concurrency:
  group: ci-${{ github.event.pull_request.number || github.ref }}
  cancel-in-progress: true
jobs:
  plan:
    runs-on: ubuntu-24.04
    outputs:
      matrix: ${{ steps.p.outputs.matrix }}
    steps:
      - uses: actions/checkout@v4
        with: { fetch-depth: 0 }
      - id: p
        run: |
          python3 -m tools.xtask affected --base "${{ github.event.pull_request.base.sha || 'HEAD^' }}" > plan.json
          echo "matrix=$(cat plan.json)" >> "$GITHUB_OUTPUT"
  static:
    runs-on: ubuntu-24.04
    steps:
      - run: python3 -m tools.xtask lint --layer L0
  cangjie:
    needs: plan
    if: fromJSON(needs.plan.outputs.matrix).cangjie != '[]'
    strategy:
      matrix:
        pkg: ${{ fromJSON(needs.plan.outputs.matrix).cangjie }}
    runs-on: ubuntu-24.04
    steps:
      - run: python3 -m tools.xtask test --layer L1 --package "${{ matrix.pkg }}"
  clients:
    needs: plan
    if: fromJSON(needs.plan.outputs.matrix).clients != '[]'
    strategy:
      matrix:
        target: ${{ fromJSON(needs.plan.outputs.matrix).clients }}
    runs-on: ubuntu-24.04
    steps:
      - run: python3 -m tools.xtask test --layer L1-L2 --target "${{ matrix.target }}"
  contracts:
    runs-on: ubuntu-24.04
    steps:
      - run: python3 -m tools.xtask contract check
  required:
    if: always()
    needs: [static, cangjie, clients, contracts]
    runs-on: ubuntu-24.04
    steps:
      - run: python3 -m tools.xtask gate-result '${{ toJSON(needs) }}'
```

`clients` 是 Web、Mobile、extension、MCP 的统一 affected job；`xtask` 根据 target 选择 Jest、Vitest、TypeScript、Cargo 等原生命令，并在 L1/L2 内执行受影响测试。

```yaml
# Nightly（伪代码）
on:
  schedule: [{ cron: "30 20 * * *" }]
  workflow_dispatch:
jobs:
  full:
    strategy:
      matrix:
        shard: [server-pg, desktop-headless, windows-subset, web-e2e, mobile-jest, mcp-rust]
    runs-on: ${{ matrix.shard == 'windows-subset' && 'windows-2025' || 'ubuntu-24.04' }}
    steps:
      - run: python3 -m tools.xtask nightly --shard "${{ matrix.shard }}"
  coverage:
    runs-on: ubuntu-24.04
    steps:
      - run: python3 -m tools.xtask coverage --ratchet
  summary:
    if: always()
    needs: [full, coverage]
    steps:
      - run: python3 -m tools.xtask gate-result '${{ toJSON(needs) }}'
```

### 5.5 预算

| 档位 | 并发 job | 冷启动 p50 | p95 | runner 峰值 |
|---|---:|---:|---:|---:|
| PR | 7 | 10–12 分钟 | 15 分钟 | 8 |
| Merge queue | 8 | 12 分钟 | 18 分钟 | 9 |
| Nightly | 9 | 45–55 分钟 | 60 分钟 | 10 |
| Release | 10 | 90–120 分钟 | 150 分钟 | 12 |

## 6. 契约测试

### 6.1 现有基础与结论

服务端已经使用 ignite，并在 `apps/server/src/main.cj:230` 开启 `enableSwagger: true`。ignite 提供 `app.interfaceSpecs()`（`~/.cjpm/git/ignite/887723.../src/app.cj:314`）和 `SwaggerGenerator.generate()`（`~/.cjpm/git/ignite/887723.../src/swagger.cj:269`），`RouteOption` 支持 summary、tags、parameters、requestBody、responses、security（`swagger.cj:6`）。

但当前契约是空壳：137 个路由没有任何 `RouteOption`/`withResponse`/`withRequestBody`；响应大量使用 `ctx.json`/`JsonRaw`；生成器在无 responses 时写死 `200 OK`（`swagger.cj:433`），并写死 `"openapi": "3.0.0"`（`swagger.cj:272`）。全仓共有 39 个 `<: JsonSerializable` 响应 DTO 和 23 个 `<: JsonDeserializable` 请求 DTO；响应 DTO 均手写 `toJson`，例如 `apps/server/src/shared/views/api_response.cj:21`。

**决策**：契约单一事实源复用 ignite 的路由元数据和生成器，不在仓库里另维护一份 controller 描述；先接受 OpenAPI 3.0.0，3.1 单独立项。

### 6.2 导出方向与目录

```text
contracts/
├── openapi/lanlu.v1.json          # 生成物，入库并做 diff
├── fixtures/v1/
│   ├── auth/login.request.json
│   └── auth/login.response.json
├── generated/ts/api.d.ts          # openapi-typescript 生成
├── generated/cj/contract_ids.json # 仓颉侧契约 ID/版本映射
└── reports/breaking.json
```

生成链：`tools/contract-export` 调 `Routes.register(app)` → `app.interfaceSpecs()` → `SwaggerGenerator`，不需要数据库。TS 从 OpenAPI 生成类型；桌面 `dto.cj` 先保留手写，但必须通过同一批 fixture 的双向序列化测试，稳定后再评估生成仓颉 DTO。

### 6.3 版本、失败形态与工作量

- v1 只允许追加字段；删字段/改类型必须升 v2，服务端双版本并存；CI 用 `oasdiff breaking` 阻断。
- 失败信息必须机器可读：`pointer=/data/items/0/id expected=string actual=number fixture=contracts/fixtures/v1/...`。
- golden fixture 是 wire 行为锁，OpenAPI 是 schema 源；两者都不能省。

| 工作项 | 人日（1 人） |
|---|---:|
| 契约导出器：`Routes.register` → `interfaceSpecs()` → `SwaggerGenerator` | 1.5–2 |
| 137 个路由补 `RouteOption` 或维护路由清单并做集合相等守卫 | 3–4 |
| 39 个响应 DTO + ad-hoc view/raw JSON 的 response schema（23 个请求 DTO 的 fixture 校验另计） | 5–7（全量 response 口径） |
| OpenAPI 3.1 支持：改 ignite fork 或后处理 | 0.5–1 |
| 关键端点 request/response fixture + 双端反序列化 | 3–5 |

P0 端点（auth/archive/search/tankoubon/asset，约 40 条）先做：**6–8 人日**；137 条全量：**12–16 人日**。3.1 不在 P0 范围内。

## 7. 覆盖率与性能

### 7.1 覆盖率先基线后门禁

当前覆盖率基线不可信：服务端根 `cjpm test` 虽已在 CI 执行（12 例），但覆盖面极低；Web 15 个用例不可运行。顺序必须是：

1. Phase 1 让所有现有可运行测试进入 CI。
2. 首次采集按包 baseline，只报告，不阻断。
3. Phase 3 按包锁 baseline，启用 ratchet。
4. Phase 4 对核心包和变更行阻断，外围包保持包级 ratchet。

**2026-11-29 落地（Phase 2 首步：采集+基线，不阻断）**：

- `python3 -m tools.xtask coverage [--package lanlu]`：按包执行 `cjpm test --coverage`（无 `--parallel`）+ `cjcov --html-details`，输出 `target/coverage/merged.json` 与 HTML。百分比从输出解析，**解析不到一律置 null，不编造数字**；cjpm/cjcov 缺失按 runner 惯例记 `config_error`（exit 2）。
- `.gitea/workflows/coverage.yml`：每周六 07:00（北京时间）+ 手动 dispatch，环境与 server-test 同源（PostgreSQL、原生 FFI 依赖），并复用 server-test 的 `[skip]` 防线——连不上库的"覆盖率"直接失败。产物经 Packages API 上传（`coverage-<ISO周>`）。
- `--write-baseline`（默认 `coverage/baseline.json`）固化基线，需人工提交入库；`--ratchet` 对比基线只允许上升或持平（exit 1），**暂未接入任何门禁**，等基线跑稳后进入 Phase 3。
- 单元测试：`tools/xtask/tests/test_coverage.py`（解析/对比/落盘逻辑，不依赖仓颉工具链）。

### 7.2 采集与合并

- v1 覆盖率作业按包执行，**不使用 `--parallel`**；`cjpm test --coverage` 产生原始数据，`cjcov --root=./ --html-details -o html_output` 生成报告。
- “多轮 capture 取行并集”目前只是社区实践，官方未确认；`-k` 保留中间文件会导致执行次数累加并影响准确性。Phase 2 必须实测后再决定是否合并、如何合并。
- `--branches` 是实验特性，只进报告，不阻断。
- 门禁公式：`threshold(pkg) = baseline(pkg) - 0.5pp`。核心包 `net/storage/decode/protocol` 额外要求变更行覆盖；外围包只做包级 ratchet。
- 新增核心包若无覆盖率数据，直接失败，避免“新包绕过门禁”。

### 7.2.1 新增代码测试守卫（2026-11-29 落地）

覆盖率门禁就位前的兜底：`guards` job 新增 `python3 tools/check-new-tests.py`——以 `merge-base(HEAD, origin/main)` 为基线，凡**新增**产品源码文件（`apps/*`、`packages/*` 的 `.cj`/`.ts`/`.tsx`/`.js`/`.rs` 等）必须伴随同区域测试证据：

- 证据：同区域新增/修改 `*_test.cj` / `*.spec.ts(x)` / `*.test.ts(x)` / `__tests__/`；Rust 亦接受文件内 `#[cfg(test)]`。
- 豁免：`docs/ .gitea/ .github/ scripts/ tests/ tools/`、web 的 Next.js 约定文件（page/layout/route 等）与 `*.d.ts`。
- 显式逃生口：提交信息注明 `No-Test-Needed: <理由>`（CI 放行，理由留痕）；基线不可判定时 fail-open（警告 exit 0），不烧 CI。
- 单元测试：`tests/test_new_tests_guard.py`。

### 7.3 性能

`@Bench` + `cjpm bench --baseline-path` 作为 nightly/性能任务；基线入库，退化超过阈值失败。GPU、OHOS、Windows GUI 性能只做 release 记录，不进 PR。

## 8. xtask 设计

### 8.1 形态与边界

```text
justfile                 # 薄入口：setup/ci/test/lint/contract/coverage/nightly
tools/xtask/             # Python 3.11+ 标准库包；不做业务测试实现
├── __main__.py          # 命令路由与退出码
├── affected.py          # 包图、依赖闭包、path_map
├── test.py              # 选择 target、调用各端测试、收集 XML
├── contract.py          # 导出/openapi diff/fixture 校验
├── coverage.py          # 按包采集、报告、ratchet
└── report.py            # summary.json、XML 适配器、gate-result
```

`setup/doctor` 永久留在非仓颉侧；Python 只做编排与守卫。`tools/` 现有脚本已使用 `tomllib`，最低 Python 3.11；CI 必须加 `actions/setup-python` 固定 3.12，并在 `xtask doctor` 校验版本。

### 8.2 命令清单

| 命令 | 语义 |
|---|---|
| `just setup` | `xtask doctor` + 构建 native、pnpm install、校验 SDL/vips；工具链缺失时先给安装指引 |
| `just ci` | 本地与 CI 唯一入口，串起 L0–L3 |
| `just test` | 默认 `xtask test --changed` |
| `just lint` | `cjlint` + `cjpm build -l` + eslint + `tools/check-*.py` |
| `just contract` | `xtask contract check` |
| `just coverage` | `xtask coverage --ratchet` |
| `just nightly` | `xtask nightly`，按 shard 运行 |

xtask 子命令至少包括：`doctor`、`setup`、`affected`、`build <target>`、`test <layer> [--changed]`、`lint`、`fmt --check`、`contract check`、`coverage [--ratchet]`、`bench [--baseline]`、`nightly --shard`、`gate-result`。

### 8.3 报告契约

`summary.json` 是稳定接口，至少包含：

```json
{
  "version": 1,
  "run_id": "pr-123-abcd",
  "status": "failed",
  "layers": ["L0", "L1", "L3"],
  "duration_ms": 412000,
  "targets": [
    {
      "target": "client-next",
      "tool": "cjpm",
      "status": "failed",
      "total": 261,
      "passed": 258,
      "failed": 2,
      "skipped": 1,
      "flaky": 0,
      "report": "target/test-results/client-next.xml",
      "failures": [
        {
          "test_id": "net.lanlu_api_test.timeout",
          "kind": "assertion",
          "message": "expected retry_count=3, actual=2",
          "file": "client-next/src/net/lanlu_api_test.cj",
          "line": 88
        }
      ]
    }
  ]
}
```

**cjpm XML 非 JUnit 同构，`summary.json` 消费层必须自建适配器**；不能直接喂标准 JUnit 解析器。退出码约定：0 通过；1 测试断言失败；2 配置/依赖/工具链错误；3 基础设施失败；4 被 quarantine 且不阻塞；未知错误统一非零并在 summary 标 `kind=internal`。

## 9. 工程规范

### 9.1 测试与 fixture

| 规范 | 要求 |
|---|---|
| 仓颉测试位置 | 只允许 `src/**/*_test.cj`；`test/` 目录不会被 cjpm 发现。新增测试必须能被对应 `cjpm test` 选中 |
| 标签 | `Smoke`：PR 快速；`Integration`：需要 fake service/container；`Slow`：nightly；`Device`：真机/模拟器；`Quarantine`：带 owner 和到期日期 |
| 单测边界 | 禁真实网络、真实时钟、随机顺序依赖、全局可变状态；时间注入 clock；网络用 fake transport/HTTP server；随机固定 seed |
| fixture | golden fixture 只放 `contracts/` 或包内 `fixtures/`；禁止写仓库源码路径；临时文件用 test-scoped 目录并在 teardown 清理 |
| DB | 每 case 独立 schema 或事务回滚；迁移测试从空库 + fixture SQL 开始；禁止依赖前一个测试的状态 |
| 快照 | 快照入库；更新必须单独说明；CI 不自动提交；本地需显式 `SNAPSHOT_UPDATE=1` 后 review diff |
| 服务端 L2 | `bootstrapForTest()` 初始化连接池/迁移；`handleForTest` 走真实 TCP 与完整中间件；repository 接口化作为后续前置改造，不用假 DAO 冒充 |

### 9.2 AI 代理提交前条款

建议写入 `AGENTS.md` / `CLAUDE.md`：

```text
提交前必须：
1. 改动后运行 `python3 -m tools.xtask fmt --check`、`lint --changed`、`test --changed`。
2. 触碰 workflow、xtask、contracts、toolchain、依赖规则时，必须运行 `just ci`。
3. 失败先读 target/test-results/*.xml 与 summary.json，按 test_id/file/line 定位。
4. 禁止用 skip、注释断言、降低阈值来“修复”失败；quarantine 必须带 owner 和到期日。
5. 不得修改 .gitignore 隐藏必需依赖，不得新增嵌套 Git 仓库。
6. 不能确认基础设施失败时，不得把断言失败归因于 flaky。
```

### 9.3 lint 从 advisory 转 blocking

| 阶段 | 规则 |
|---|---|
| Phase 1 | `cjfmt`/`cjlint` 出机器可读报告，继续 advisory；现有问题建 baseline |
| Phase 2 | 新增文件必须通过格式/ lint；存量按包 baseline |
| Phase 3 | 按包 ratchet；触碰的包若恶化则失败 |
| Phase 4 | 核心包全量 blocking；例外必须 CODEOWNERS 审批并有到期日 |

**现状（issue #31，2026-11-30）**：Phase 1 + Phase 2 已接入 Gitea 桌面侧。

- `tools/check-lint.py` 按 GitHub quality job 同款命令跑 cjfmt/cjlint，产出
  `lint-report.json` / `cjfmt.diff` / `cjlint.json` / `summary.md`；
  `client-next-test`（已有 1.2.0 SDK）负责执行并上传 `lint-report` artifact。
- 存量按 `tools/lint-baseline.toml` 的包计数冻结：计数与 baseline 的差异只报告，
  **新增 `.cj` 文件违规才判红**（Phase 2）。Phase 3 的按包 ratchet 暂缓——实测
  cjlint 1.2.0 的跨文件规则输出顺序相关（G.FUN.03 会在孪生测试文件间移动），
  计数不可稳定复现，待输出归一化后再启用。
- 覆盖范围与 GitHub 桌面 quality job 一致（`apps/desktop/src` + `build.cj`）；
  服务端/`packages/**` 的同类门禁是后续项。
- 工具链升级（如 1.2.0 → 新版本）必须重跑 `--write-baseline` 并提交，
  否则脚本 exit 2（禁止跨版本比较计数）。

### 9.4 自动化治理

- flaky：同一用例 24 小时内最多自动复跑一次；连续 2 次同结果才隔离。隔离必须带 owner、到期日、关联 issue。
- 覆盖率 ratchet：由 `xtask coverage --ratchet` 比较当前与 `coverage/baseline.json`，只允许上升或持平；下降需显式 `--allow-drop` 并记录理由。
- 工具链：`toolchain/` 单一事实源；workflow、manifest、lock 由 `doctor` 校验。`cjpm.lock` 必须入库；CI 中 `cjpm update` 仅作为依赖获取步骤保留（wasmedge 补丁依赖其先 clone），其后必须跑 `git diff --exit-code -- cjpm.lock`，漂移即失败。
- 文档一致性：`check-docs-consistency.py` 扩展校验命令、版本、路径真实存在。
- CODEOWNERS：保护 `.github/workflows/**`、`.gitea/workflows/**`、`tools/xtask/**`、`contracts/**`、`toolchain/**`、`justfile`、依赖规则文件。

## 10. 路线图

### 10.1 Phase 0 重审（HEAD `b25f846`）

| Phase 0 待办 | 状态 | 证据 | 剩余动作 |
|---|---|---|---|
| `packages/lbase`、`lwindow/src/backend/`、`lwindow/src/displays/` 缺失跟踪 | **已在 b25f846 解决** | HEAD 跟踪数分别为 6、1、3 | ~~用干净 clone 验证~~ **已完成（issue #33，2026-12-06）**：`git clone --branch nightly file://<主仓> /tmp/lanlu-clean` 干净副本 0 改动、关键路径齐全；`apps/server` 冷副本 `cjpm build` 退出码 0（仅既有 warning）；仓库级 `xtask doctor` errors=0（warnings 3 条均为本机环境：cargo 缺失 / pnpm 版本 / lcodec-rehearsal 重复 target，与文件完整性无关） |
| `packages/cangjie-gui` 嵌套独立仓 | **已收编（`87a3887c`）** | 468 文件 / 56,998 行按工作树状态入库，`target/`、`cjpm.lock`、`.so/.dll/.hap`、`lgui/` 均零命中（最大文件 `images/gallery.jpg` 1.3MB）；嵌套 `.git` 已删，备份 `cangjie-gui-git-backup-20261120-124332.tar`（19M，`sha256=8a6f55fc…9a46b`）；顺带修正包内唯一失效依赖 `bench/harness` 的 `lgui → cui`。路径依赖（`client-next/cjpm.toml:12`、`packages/portcheck/cjpm.toml:17`）现指向被跟踪目录 | ~~备份在 `/tmp` 下，非持久~~ **（issue #33 更新，2026-12-06）**：原 `cangjie-gui-git-backup-20261120-124332.tar` 已随宿主机 /tmp 清理**丢失**（全盘 find 无命中；roadmap 记录的 sha256 `8a6f55fc…9a46b` 仍可用作事后比对）。上游 46 提交历史确已不可从本机恢复，**owner 动作**：如 GitHub 镜像侧仍有 fork/分支残留，可从 `git.copur.xyz` 或旧 CI 缓存找回；否则接受历史丢失（源码已按 `87a3887c` 全量入库，功能不受影响），并在下表中销项。`packages/cangjie-gui-p0` 的 worktree 指针已删（`bd9aeb27`），目录降级为普通未跟踪目录，仍由 `.gitignore:46` 挡住 |
| lock 文件停留在 v0 旧格式 | **已定案（不迁移）** | 1.2.0 冷缓存实测：`cjpm update` 不升级 v0→v1、不刷新 commitId；lock SHA256 `1594a8b6…d8f21417` 不变 | 守卫定位改为“漂移探测器”而非“迁移门禁”：lock 保持 v0 可接受；若未来工具链改变行为，守卫会先红，届时按需显式解析并单独提交 |
| 桌面 CI 克隆分支头而非固定提交 | **已消除（`912fe24c`）** | 收编后 `.github/workflows/client-next.yml` 已无 `git clone`（计数 0），源码随 checkout 直接可用；`client-next/README.md:8`、`:101` 已改为“源码随主仓提供，CI 不再单独克隆” | 无需再改固定提交；嵌套仓守卫由 `doctor` 的 nested-git 检查承担 |
| 工具链三处不一致 | **部分解决（工作树）** | 已建 `toolchain/versions.toml` 作为事实源；当前值：服务端 `build.yml:225` 1.2.0、桌面 CI（Linux/Windows）1.2.0、桌面 manifest `apps/desktop/cjpm.toml:2` 最低 1.1.0、服务端 manifest `apps/server/cjpm.toml:2` 1.2.0 | 由 `doctor` 持续校验事实源与 workflow 一致；桌面已升 1.2.0，待 push 后 CI 实测 |
| 无效 submodule 步骤 | **已解决** | 三侧均无 `submodules: true`：`.github/workflows/build.yml`、`.gitea/workflows/build.yaml`、`.cnb.yml`；仓库无 `.gitmodules` | 保持；新增嵌套仓守卫（待办） |
| 服务端 CI 执行 `cjpm update` | **已解决（守卫生效）** | 三侧 update 后均有 `git diff --exit-code -- cjpm.lock`：`build.yml:176`（守卫 `:177`，主构建 update `:296`/守卫 `:297`）、`.gitea/workflows/build.yaml:173`（守卫 `:174`）、`.cnb.yml:120`（守卫 `:121`）；冷缓存实测无漂移 | 保留 update（wasmedge 补丁依赖其先 clone）；若未来实测刷新 commitId，再把刷新作为显式提交 |
| 桌面 1.1.3 能力一致性未实测 | **仍待办** | 本文版本脚注所列四项能力 | Phase 0 实测 `--include-tags`、`--parallel`、`--coverage`、`prop_test` |
| xtask 接入 CI | **已接线（干净 checkout 实测通过）** | `.github/workflows/client-next.yml:70-87` 的 guards job 已加 `setup-python@v5`/3.12（`:79`）与 `doctor --json`（`:84`）、`test --package xtask`（`:87`），均**不带 `--strict`** | 收编后完整树在干净 checkout 里即存在（实测 `missing_path_dep` 为零）；`--strict` 仍留给 nightly 全量校验 |
| 服务端根包测试 job | **Gitea 侧已实测通过（12/12，0 skip）** | `294bb31c` 在 Gitea `build.yaml` 新增 `server-test` job：与 `orm-test` 同款 PG service、`DB_STRING`/`PG_DSN`，并在跑测前预建 `pg_trgm`/`unaccent`（缺扩展会让搜索用例报 `function unaccent(text) does not exist`）；命令为在 `apps/server` 内执行 `cjpm test --timeout-each 60s --show-all-output --report-path target/test-results/server --report-format xml`（PR6 迁移后），`[skip]` 硬失败，`if: always()` 上传 `server-test-results`。`129b470b` 修掉 `set -u` 下 `envsetup.sh` 展开 `$LD_LIBRARY_PATH` 的 unbound variable。实测 run 1482（`129b470b`）`server-test` #6297：`PASSED: 12, SKIPPED: 0, ERROR: 0`，`[skip]` 出现 0 次 | Gitea 侧已闭环；GitHub `build.yml:90` 的同名 job 仍受镜像阻塞，仅作冗余 |

Phase 0 退出标准只保留仍待办项：干净 clone 可构建；无嵌套 `.git`；`cjpm.lock` 守卫三侧生效且实测无漂移（lock 保持 v0 亦可）；`doctor` 通过且 CI 不 clone 分支头；无效 submodule 步骤移除；desktop 1.2.0 验证完成，或 target 例外有明确到期日。

**缺失 path 依赖策略**：path 依赖目标不存在时，xtask 默认记 `missing_path_dep: <pkg> -> <path>` warning 并跳过该边（`tools/xtask/graph.py:268-274`，`:269` 判 `strict`、`:273` 记 warning），`doctor` 退出 0、`affected` 与 `test --package` 仍能产出计划；`--strict` 才把该 warning 提升为 error（exit 2）。收编后 `packages/cangjie-gui` 在干净 checkout 中即存在（`git archive HEAD` 导出的副本实测 `missing_path_dep` 为零、`doctor` errors 0），该容错仍保留给未来新增 path 依赖；`--strict` 留给 nightly 全量校验。回归测试 `tools/xtask/tests/test_missing_dep.py` 用临时 git 仓模拟干净 checkout。

### 10.1.1 Phase 1 接线状态（截至 `0f1d812d`）

| 项 | 状态 | 证据与验证 |
|---|---|---|
| MCP 30 例 | **Gitea 侧已实测通过** | Gitea `build.yaml` 的 `mcp` job：`cargo test --locked` 30/30。实测 run 2468（`57582eee`）`mcp` #6184 success；`.gitea/workflows/cli.yaml:33-39`、`build.yaml:327-331` 同步，发布链路不绕过门禁。GitHub `cli.yml` 仍因镜像阻塞未验证，待修复后复核 |
| lcodec 17 例 | **Gitea 侧已实测通过（17/17）** | `294bb31c` 在 `.gitea/workflows/build.yaml:326` 的 `build` job 构建完成后加 `Run lcodec tests`：`source cangjie/envsetup.sh` 后 `cd packages/lcodec && cjpm test --no-color --timeout-each 60s`；实测 run 1482（`129b470b`）`build` #6298：`PASSED: 17, SKIPPED: 0, ERROR: 0`。GitHub `client-next.yml:362-363` 保留同一命令 | 保留 GitHub 侧作为桌面链路的一环 |
| 移动端 Jest | **已接线（`--ci` 硬化）** | `.github/workflows/client.yml:60`、`.gitea/workflows/client.yml:61`；本地 13 suites / 114 tests 通过（Phase 2B 起新增 5 套件 / 82 例：`a9fff46a` 46、`36803ef6` 9、`1eb69a58` 19、`19bdd372` 8） |
| 桌面路径过滤闭包 | **Gitea 侧已实测生效** | `.github/workflows/client-next.yml:5`、`:30` 各 23 条，无重复；Gitea `client.yml` 实测：run 2472 的改动只涉及 `scripts/` 与 `.gitea/workflows/client.yml`，`quality` 仍触发（工作流自身在过滤内），`android-release` 被 `if` 跳过。GitHub 侧触发行为待镜像修复后观察 |
| affected matrix | **已接线（issue #23），待 CI 实测** | `.gitea/workflows/build.yaml` 的 `plan` 产出 `ci` 分组与 `plan.json`/`matrix.json` artifact；各测试 job 按 `needs.plan.outputs.*` 门控，`ci-required` 聚合 needs + summary + plan。10 个曾漏包的闭包由 `tools/xtask/tests/test_real_repo_closure.py` 锁定；PR p50 与全绿结论仍需实际 run 记录 |

### 10.1.2 移动端测试现状与已知问题（Phase 2B 测试审计）

**现状**：移动端合计 **13 套件 / 114 例**（既有 8 套件 / 32 例 + Phase 2B 起新增 5 套件 / 82 例：`a9fff46a` 46、`36803ef6` 9、`1eb69a58` 19、`19bdd372` 8），全部用 fake timers + mock axios/MMKV，不触真实网络：`client/src/stores/offlineStores.test.ts`（18 例，offline 仓库字段合并、条数淘汰、持久化恢复）、`client/src/stores/offlineProgressQueue.test.ts`（10 例，入队/重放/部分失败/按账号隔离）、`client/src/api/client.test.ts`（44 例，同源解析器、拦截器、URL 工具与凭据出口）、`client/src/storage/servers.test.ts`（7 例，服务器地址校验与历史非法条目）、`client/src/utils/httpOrigin.test.ts`（3 例，独立解析器与凭据门禁）。

**已知问题**（测试按现状或明确契约编写，未改生产代码；“待决策/后续”不等于已修复）：

| 问题 | 证据 | 影响 | 处置 |
|---|---|---|---|
| 授权头跨域泄漏 | 起始缺陷：`buildAuthorizedImageSource`/`buildAuthorizedUri` 修复前用 `uri.startsWith(server.baseUrl)` 判同源，`https://lanlu.example.evil.com/x` 会命中；同类出口还有 `ArchiveDetailScreen` 侧栏缩略图手工拼头 | Bearer token 可被发往攻击者域名 | **已修复：`36803ef6`（中间版本，存在 RN IPv6 绕过，勿引用为终态）→ `1eb69a58`（显式 authority 解析器 + 拦截器同源收敛）→ `19bdd372`（全量凭据出口清理，含 `ArchiveDetailScreen.tsx:108`）**。唯一 `Bearer` 构造点在 `client/src/utils/httpOrigin.ts:128`，`client/src/api/client.ts:49`/`:126`/`:166` 为三处集中出口，业务文件无散点拼头；已按类复核 `Authorization`/`auth_token`/`Bearer`/`Cookie` 与 FastImage/VLC/WebView/上传/SSE 出口，本机 13 套件 / 114 例全绿 |
| 无自动重试/退避/上限 | `client/src/stores/offlineProgressQueue.ts:46-60` 的 `flushQueue` 失败条目仅留在队列，需外部再次调用 | 离线恢复依赖调用时机，弱网下可能长期不同步 | 待产品决策（重试策略、退避曲线、最大次数） |
| `flushQueue` 无并发上限，不处理 flush 期间新入队 | `client/src/stores/offlineProgressQueue.ts:51` 一次性 `Promise.allSettled` 全部条目 | 队列积压时会瞬时打满服务端；flush 期间新条目延后一轮 | 待产品决策（并发上限、分批） |
| 上传状态不持久化 | `client/src/stores/uploadStore.ts:82-85` 的 `partialize` 强制 `uploadFiles: []` | 重启后待上传列表丢失 | 若是为规避本地 URI 失效，需注释说明；否则待修复 |
| `\|\|` 默认值吞掉 0 | `client/src/stores/offlineFeedStore.ts:55-56`：`total: feed.total \|\| feed.items.length`、`page: feed.page \|\| 1` | 显式 `total: 0` 被改写，`page: 0` 变 1 | 待修复（改 `??`），需契约确认 |
| `clearGeneralCache` 不重置 `lastServerId` | `client/src/stores/offlineGeneralStore.ts:57-66` 只清 `favorites` | 清空后仍指向旧 serverId，切服可能读到过期上下文 | 待修复 |

**经验（安全评审）**：RN 运行时用自建 `URL` polyfill 覆盖全局（`client/node_modules/react-native/Libraries/Core/setUpXHR.js:35`），其 `hostname` getter 用 `([^:/?#]+)` 截取（`client/node_modules/react-native/Libraries/Blob/URL.js:142-144`），遇到 IPv6 字面量的 `[` 后即在第一个 `:` 处截断，`https://[::1]/` 与 `https://[::2]/` 都归一成 `https://[`。Jest 跑在 Node 的 WHATWG `URL` 上，所以 Node 侧全绿不能证明设备侧同源安全；鉴权类判定必须用不依赖运行时 `URL` 的显式 authority 解析器，并用纯解析器驱动的对抗用例回归。

### 10.1.3 Gitea 侧实测结果（2026-11-20，commit `57582eee`）

run 2468（`build.yaml`）+ run 2469（`extension.yaml`）**5/5 全绿**，作为 Phase 0/1 的 Gitea 侧基线：

| job | 结论 | 耗时 | 说明 |
|---|---|---|---|
| `orm-test` #6182 | success | 1m18s | psql 修复生效；此前红是 `postgresql-client` 装不上/连通问题 |
| `build` #6183 | success | 10m03s | 26.04 容器内构建：先在容器里 `apt-get install nodejs git ca-certificates` 再 `actions/checkout`，Node 22.22.1 满足 checkout 要求；链接链路（含 RocksDB）通过 |
| `mcp` #6184 | success | 1m48s | `cargo test --locked` 30/30 |
| `package` #6188 | success | 7m38s | 镜像构建后 smoke 输出 `image smoke test passed`；`binary: unbound variable` 引号缺陷已由 `57582eee` 修复。**该次 smoke 未打印 soname**，故这是“无未解析库”的证据，不是 `.so.9.11` 的直接证据 |
| `build-extension` #6185 | success | 29s | — |

补充：run 2465/2466（`ba90f32e`）`build.yaml` 的 `orm-test`/`build`/`mcp` 已绿，`package` 死于 smoke 引号缺陷（`binary: unbound variable`），正是 `57582eee` 修掉的那处；`client.yml` 的 `quality` success（≈1m26s），`android-release` 跑完 SDK 三段（下载→许可→安装，共 49s）后卡在 Gradle 达 57m44s。run 2472（`bf176a55`）`quality` 1m5s success、`android-release` skipped。

### 10.1.4 Android APK 产出待办（独立项，不被降频掩盖）

| 项 | 事实 | 待办 |
|---|---|---|
| 历史成功率 | Gitea 上 `Android release APK` 累计 20 次 job **0 次成功**；失败原因含 `repo.reactnative.dev` 的 `react-android-0.88.1-release.aar` 读超时、`services.gradle.org` 超时、`dl.google.com` ECONNRESET、`Gradle build daemon disappeared`（疑似 OOM） | 需要一次完整成功的构建作为基线 |
| 当前配置的边界 | `f9faad3e` 起仅在 `schedule`/`workflow_dispatch` 构建，`timeout-minutes: 30`（`:80`）；而 run 2466 冷缓存跑到 57m44s 仍停在 `configureCMakeRelWithDebInfo[arm64-v8a]` | 30 分钟可能不足以完成冷缓存 `assembleRelease`；下次 schedule 触发先测时，必要时对 schedule 单独放宽到 45–60 分钟 |
| 未验证链路 | `upload-artifact` 的 APK 产物、nightly release 发布（`:200`）**从未被真实执行成功过** | 一次成功构建后核对 artifact 内容与 release 附件 |
| 网络依赖 | Gradle 依赖来自 `repo.reactnative.dev`、`dl.google.com`、`services.gradle.org`，与 Gitea 出口网络冲突 | 评估 Gradle 镜像源与 `GRADLE_USER_HOME` 缓存预热；或改由 GitHub 承担 APK 验证（受 §5.1.1 镜像阻塞） |

降频只降低对单 runner 队列的伤害，**不构成对 APK 产出能力的验证**。

### 10.1.5 `cangjie-gui` 收编结果与带出的待办（2026-11-20）

**收编方式**：按工作树状态入库（`87a3887c`，468 文件 / 56,998 行），目录名保持 `packages/cangjie-gui` 以免改所有 manifest 路径；上游 `lanlu-client-next` 领先的 **46 个提交历史未进主仓**，只有最终状态。验证：`git archive HEAD` 导出的干净副本（2089 个跟踪文件）`doctor --json` errors 0、无 `missing_path_dep`，`check-no-sdl`/`check-layering`/`check-deps`/`check-platform-isolation` 全绿；`check-image-decode` 仍报既有的 2 处注释误报（`packages/lgpu/src/lgpu.cj:337`、`packages/cangjie-gui/src/base/texture.cj:260`），收编前即存在且未接入 CI。

**连带清理**：`.gitignore` 第 26 行（隐藏收编目录）删除，worktree 条目（现 `.gitignore:46`）保留；`tools/land-focus-interactions.sh`、`tools/rehearse-merge.sh` 随嵌套仓消失而删除（`bd9aeb27`，`tools/README.md:58` 留说明）；`tools/check-audit-numbers.sh` 的守卫改为 `[ -d "$GUI/.git" ]`，无嵌套仓时跳过并 exit 0。

| 新待办 | 事实 | 待办 |
|---|---|---|
| SDL3 供给已定案（2026-11-21） | 主树内**没有任何 SDL3 运行库**，且不再需要：Linux 用 26.04 apt 的 `libsdl3-dev`/`libsdl3-ttf-dev`（3.4.2 / 3.2.2，soname `libSDL3.so.0.4.2`、`libSDL3_ttf.so.0.2.2` 与原期望一致），Windows 用 MSYS2 `mingw-w64-ucrt-x86_64-sdl3{,-ttf}`；`.github/workflows/client-next.yml` 的 8 处 `packages/cangjie-gui/sdl/.sdl3` 已全部删除（非注释引用 0；仅剩 2 处解释性注释） | Gitea run 1511 已用该方案跑出 **261/261 PASSED**；GitHub 侧为同一配方，待 push 后验证 |
| 平台隔离基线 13→64 | `tools/quality-baseline.toml` 的 `[platform] keys` 由 13 涨到 64，其中 **51 条来自 `packages/cangjie-gui/src/`**（cui 的 SDL 实现本体，如 `src/base/sdl_*.cj`）；同次修正了 `tools/check-platform-isolation.py:61` 的失效前缀 `lgui/examples/ → examples/` | **已解决（issue #35）**：`check-platform-isolation.py` 增加 `FRAMEWORK_EXEMPT_PREFIXES` 目录级豁免（`packages/cangjie-gui/src/` + `packages/sdl_stub_ffi/src/`，框架本体职责即平台实现），基线重算回落到 **12 条**（≤13 达标）；正反例实测——豁免外新增 SDL 文件被拦（exit 1），豁免内新增不计债（exit 0） |

### 10.1.6 `client-next` 结构决策与桌面 CI 前置顺序（2026-11-20）

**决策**：`client-next` 继续作为根目录桌面应用，不收进 `packages/`。它是 `output-type = "executable"` 的端应用（`client-next/cjpm.toml:6`），依赖 11 个可复用包（`client-next/cjpm.toml:11-22`）；全仓没有 manifest 以 path 依赖反向引用它，根服务端 `cjpm.toml:14-34` 也不依赖它。`xtask` 递归发现所有 `cjpm.toml`（`tools/xtask/graph.py:83-93`），目录位置不影响包图与 affected 闭包。若未来统一应用目录，目标是 `apps/desktop/`（纯路径迁移 PR，0.5–1 人日）；`packages/client-next/` 方案否决，因为它会把应用错位成可复用库，且应用内 `../packages/*` 依赖与链接路径都要改写。

**桌面 CI 前置顺序（已全部完成）**：① SDL3 供给已定案（系统包，见 §10.1.5）；② 桌面测试已接 Gitea，run 1511 得 261/261；③ 目录已迁到 `apps/desktop`。三件事分 PR 完成，未合并。

### 10.1.7 桌面 261 例绿基线（2026-11-21，`ba1747e9`）

run **1511**（`build.yaml`）的 `client-next-test` **success，13m03s，261/261 PASSED（SKIPPED 0 / ERROR 0）**。这是桌面测试第一次真正执行完——run 1506 首跑止步于 `Pre-generate FFI bridges` 的 `ft2build.h` 缺失，261 例一个都没跑。

| step | 位置 | 耗时 | 命令与要点 |
|---|---|---:|---|
| `Compile client-next tests` | `.gitea/workflows/build.yaml:938` | **1m29s** | `timeout 1800 cjpm test --no-run -V --no-color --parallel 1`；`--no-run` 把编译与执行拆开，`-V` 让每条 `cjc` 命令落到日志，挂起时能直接停到最后一条 |
| `Run client-next tests` | `.gitea/workflows/build.yaml:947` | **18s** | `timeout 900 cjpm test --skip-build --parallel 1 --no-color --no-capture-output --timeout-each 60s --show-all-output --report-path target/test-results --report-format xml`；用例本体 16.87s |

分包：net 114（15.27s）、app 91（0.60s）、storage 29（0.69s）、ui 15（4.6ms）、img 10（0.22s）、i18n 2（1.5ms）。

**`--parallel 1` 定案（暂不恢复 `nCores`）**：诊断 step（`:927`）实测 `nproc=16`、内存 31837MB（可用 19056）、swap 0，资源不是瓶颈；串行全量只需 18 秒，恢复 16 路并行的收益趋近于零，却要重新承担 run 1509 那次 48 分钟零输出暴露的未定论竞争面——代码里确有共享工作目录的写者：`client-next/src/net/perf_bench_test.cj:64` 写固定路径 `/tmp/lanlu-bench-${n}.txt`，另有 14 处 `Directory.createTemp(Path("."))` 落在仓库工作目录（`img/image_cache_test.cj` 9 处、`img/vips_decode_test.cj` 5 处）。run 1509 的具体挂起点仍未取到（日志被 runner 以 `context deadline exceeded` 截断），因此**并行是否是唯一原因尚未证实**。**要恢复并行，先消除上述共享状态，作为独立变更并附串行/并行对比数据。**

配套前提均在本 run 中实证：SDL3 供给、Cangjie 1.2.0 工具链、三个 C 桥预生成（libass 桥自 `bfe7b753` 起注入 `pkg-config --cflags freetype2`，见 `build.yaml:914`）、LWP 环境、job 级 `SDL_AUDIODRIVER: dummy`（`:790`）与 `timeout-minutes: 90`（`:780`）。

**同 run 其余 job**：`orm-test` success 1m43s、`build` success 11m01s、`mcp` success 2m39s、`server-test` failure（gitcode reset）、`package` 1s 与 `guards` 3s failure（04:33 断线窗口，见 §5.1.1）。

### 10.1.8 服务端 L2 测试基座（Phase 2B，issue #25）

- 测试基座在 `apps/server/src/shared/testing/test_server_base.cj`（package
  `lanlu.shared.testing`）：`bootstrapForTest()` 为每次测试创建独立 schema
  （DSN `options=-csearch_path=<schema>,public`），跑完全部迁移并种入 admin/普通
  用户 token；`TestServer.close()` 关池、`DROP SCHEMA ... CASCADE`、恢复 DSN。
  `TestDbGate` 串行化所有 DB 测试（`DatabaseConfig`/`ConnectionPool` 是进程单例）。
- L2 用例集中在 `apps/server/src/integration/`（package `lanlu.integration`），位于
  生产依赖图之外，避免 `routes → contexts → testing` 形成编译环。
- 应用构造在 `apps/server/src/bootstrap/app.cj::buildLanluApp`（package
  `lanlu.bootstrap`），`main()` 与测试共用；`handleForTest` 走真实 TCP + 完整中间件。
  **包布局约束（issue #53）**：`apps/server` 根包是 `output-type = "executable"`，
  `cjpm build` 时子包拿不到根包 `.cjo`，因此任何子包不得 import 根包符号。
  原 `test_server_base.cj` 的 `import lanlu.buildLanluApp` 只在 `cjpm build`
  暴露（`cjpm test` 以库方式编译根包，长期全绿掩盖）；共享代码统一放子包，
  依赖方向只能 root → subpackage。静态守卫：
  `tools/check-server-package-layout.py`（GitHub `Build backend` 直接执行，
  Gitea guards 经 `tests/test_server_package_layout.py` 覆盖）。
- 覆盖：archive/search/tankoubon/asset/smart_filter 路由、auth 401/403/200 +
  login、迁移空库 up + V009 down/up、WASM host-call fixture、auth/smart_filter/
  envelope DTO。既有 `search_doc` / `tankoubon_list` DB 测试迁入同一基座。
- 迁移 helper 的 table/column/index/view 探测改用 `current_schema()`（search_path=
  public 时等价），使独立 schema 可用。
- CI：`server-test` 主 step `--exclude-tags Integration` 保持 blocking；新增
  `Run P0 L2 integration tests (non-blocking)` step（`--include-tags Integration`），
  观察期至 **2026-12-07**，到期转 required。详见 `docs/issues/25/tests.md`。

### 10.1.9 桌面 P0 补测与并行前置（2026-11-30，issue #26）

- **新增 18 例**：`app/model_flow_test.cj` 10 例（登录成功/失败、TOTP、切服成功/401/
  幂等、上传成功/fileExists/失败、taskpool SSE 快照与换筛选）；`net/retry_timeout_test.cj`
  6 例（退避纯函数、408/429/5xx 重试、4xx 不重试、假时钟分片重试、read timeout、超时后
  离线回退）；`net/offline_cache_crash_test.cj` 2 例（运行中 DB 目录快照重开，响应/进度
  重试状态/搜索对象恢复）。桌面现为 **283 例**（net 126 / app 101 / ui 29 / img 15 /
  storage 10 / i18n 2）。
- **修复**：`OfflineCache.markProgressFailed` 原实现重写进度记录时丢掉
  `page/queued_at`，补报失败一次后页码变 0；崩溃恢复用例复现并已修复。
- **共享工作目录写者清零**：`img/image_cache_test.cj` 9 处、`img/vips_decode_test.cj`
  5 处 `Directory.createTemp(Path("."))` 改为 `testTempDir()`（TMPDIR/TEMP/TMP/HOME，
  全部不可用即失败，不回退 cwd）；`net/perf_bench_test.cj` 固定
  `/tmp/lanlu-bench-<n>.txt` 改为独立临时目录。桌面范围内 `createTemp(Path("."))`
  与固定 `/tmp` 输出均为 0。
- **串行/并行对比**（本机 14 核、Cangjie 1.2.0、SDL3 桩库；同一测试二进制，仅执行阶段）：

  | 模式 | 耗时 | 结果 |
  | --- | ---: | --- |
  | `--parallel 1` | 13.03s | 283/283 PASSED |
  | `--parallel 4` | 7.63s | 283/283 PASSED |
  | `--parallel nCores` ×3 | 6.58–6.76s | 283/283 PASSED（3/3 稳定） |

- **决定：暂不恢复 CI 的 `nCores`，保留 `--parallel 1`。** 理由：并行在本机确实快约
  6.3 秒，但 CI 的 `client-next-test` 是 13 分钟级的编译+准备 job，6 秒相对收益可忽略；
  run 1509 的 48 分钟零输出挂起根因始终未取到（日志被 runner 截断），共享写者只是
  已证实存在的竞争面，不能证明并行安全。共享写者清零后，恢复 nCores 已不再有已知
  阻断项，建议作为独立 CI 实验（先观察 1–2 次 nightly/PR run）再改。
- **剩余同类写者（不在本 issue 范围）**：`packages/lcodec/src/decode.cj` 在
  TMPDIR/HOME 都缺失时回退 `Path(".")`（生产降级路径）；
  `packages/lcodec-rehearsal` 仍有 10 处 `createTemp(Path("."))`（不在桌面 CI 测试链）。
- 本机验证环境：Ubuntu 24.04 + 系统 libvips/rocksdb/ffmpeg/libass/vlc + SDL3 桩库；
  CI 仍是 Ubuntu 26.04 + 真实 SDL3。本 issue 新增用例不依赖 SDL 绘制。
  详见 `docs/issues/26/{requirements,design,tests,review}.md`。

### 10.1.10 client-next UI 自动化测试体系（2026-12-26，P1–P3）

- **计划与落地**：按 `docs/client-next-ui-automation-plan.md` 实施 egui_kittest 风格分层——
  `packages/cangjie-gui` 增加语义节点树（`core/semantics.cj`）、标准控件/浮层语义发布、
  `.testId/.semantics` 修饰器与公开帧驱动 `UiSession`（`desktop/ui_session.cj`，`DesktopApp.run` 委托同一路由）；
  新增独立包 `packages/cangjie-kittest`（`cui_kittest`，仅依赖 `cui` + std），提供 `HarnessBuilder` /
  `Harness` / `Node` 查询、真实 UiEvent 动作、`run/runUntil` 稳定等待、可访问名检查、语义快照与诊断；
  自测 15 例通过（Button/Checkbox/TextField/Tab 焦点/Modal 遮挡与 Esc/Dropdown 浮层选项与外部点击/
  选中释放不穿透底层控件/懒加载列表滚动/右键 ContextMenu 与拖动坐标/Tooltip 延迟/焦点动作/诊断/无障碍/快照格式）。
- **CUI 路由回归**：新增 `packages/cangjie-gui/src/desktop/ui_session_test.cj` 8 例，覆盖 Tab/Shift+Tab、
  Modal 遮挡与背景点击拦截/Esc、Dropdown 浮层优先与外部点击关闭、标准控件语义与 `.testId`、
  Drawer 关闭后语义清空、双击计数、hover 单赢家、WindowResized 重排；另在 `controls_test.cj` 新增
  `overlayPressSwallowsReleaseAfterClosing` 回归浮层按压归属；本机 SDL 桩基线下新增全通过。
- **client-next 接入**：`appRoot` 迁入 `src/ui/root_view.cj`；`src/testing/` 提供 `AppHarness`（离线 fixture 与
  `withServer` + 共享 `FakeServer`）、从 `snapshot_harness.cj` 收敛的 fixture 数据、`pumpUntil` 后台 worker 泵；
  `app_ui_test.cj` 97 条页面级用例覆盖登录成功/失败/TOTP 与 TOTP 失败返回/恢复码重提、服务器弹窗空地址校验/新增探测/
  编辑取消/删除确认、书库搜索/卡片跳转/导航筛选/排序下拉/侧栏分类与分组下拉、书架标签页快捷筛选/搜索/历史续读与返回、
  详情收藏/已读切换/编辑/删除/加入合集/页面预览/所属合集与相关推荐跳转、合集详情收藏/编辑/删除/筛选/成员打开、
  合集成员多选/批量栏与批量编辑/移除确认、阅读器点击与键盘翻页/模式切换/自动隐藏/设置与侧栏抽屉/页缩略图跳转、
  阅读设置全部开关与侧栏标签返回、设置主题与外观同步/语言切换/缓存清理 Toast/退出登录确认/管理员各板块跳转与关于页操作/
  非管理员隐藏服务器板块与切换服务器、高级筛选草稿隔离/Apply/Reset 与弹窗内下拉、上传抽屉（上传/下载页、URL 校验、
  任务入队、分类键盘选择、标签切换与关闭）、标题栏主题切换/返回/用户菜单设置与退出确认，以及 4 个语义快照
  （`login_empty`/`library_browse`/`detail`/`settings_overview`）与可访问名检查；
  `KITTEST_UPDATE_SNAPSHOTS=1` 更新 golden，常规运行逐字比对。
- **过程中修复的真实 UI 缺陷**：`add_to_tank_dialog.cj` 每帧无条件写 `addtank.wasopen` State 导致空闲态
  持续 `stateChanged=true`（library 页 `settle()` 永不收敛）；`Drawer` 关闭滑出末帧仍布局内容导致语义节点残留；
  `ThemeToggleButton` 写普通字段后未请求下一帧导致 headless 帧循环提前停在待处理主题；Dropdown 弹层选项与
  Tooltip 未发布语义节点；设置外观页分段控件缓存 `settings.themeIdx` 未跟随标题栏主题切换（改为每帧由
  `model.settings.theme`/待处理目标派生）；Modal 内 Dropdown 浮层菜单项在 draw 阶段发布语义被误标
  `occluded=true`（`Overlay` 增加 modal 标记，`drawActiveOverlay` 为 modal 及其上层浮层维护语义作用域）；
  浮层 MouseDown 选中后立即移除导致同批 MouseUp 穿透到底层 MouseUp-only 自绘控件（`UiContext.dispatchOverlay`
  记录按压归属 owner，浮层已关闭时吞掉对应释放）；`FocusTarget` 在 MouseDown 命中自身后提前返回导致嵌套
  `ClickArea`/内部按钮永远收不到事件（改为子树优先消费事件，整块区域仅在子树未处理时触发）；
  元数据编辑器无可用插件时插件下拉每帧重复写入同值 State 导致空闲态持续 `stateChanged=true`（改为仅在选中项
  非零且越界时归零）。
- **后续扩展（2026-12-26，第三轮，共 80 条）**：在既有 46 条基础上补齐剩余用户可操作路径——详情溢出菜单
  （紧凑布局与键盘）、详情窄屏更多菜单顺序与操作、页面预览失败重试、加入合集新建/取消、合集成员批量收藏/已读/
  编辑/移除/删除、加入合集档案对话框搜索选择确认与重置、阅读器 dock 书页控制与双击缩放、音频 dock 播放/进度/音量
  弹窗/跨 tab 保持、视频字幕弹窗选择/关闭、HTML 正文字号与边距/键盘与滚动条跳转、双页跨页与 RTL 方向键导航、
  书库分页/行操作/图片失败重试、搜索自动补全防抖/键盘/点击/Esc、书架刷新排序与失败重试、高级筛选日期范围、
  主题波纹切主延迟与重叠拒绝、设置认证安全与用户/系统/分类/标签/智能筛选/任务流/定时任务/插件/统计各板块、
  上传抽屉拖放路径校验/空文件与扩展名拒绝/上传错误重试与移除/冲突强制覆盖/清空确认、标题栏用户菜单等。新增用例
  全部走真实 UI 事件（点击、键盘、滚轮、拖放、坐标、双击）并断言模型与可见语义。同步修复的真实缺陷：阅读器
  字幕弹窗与音量弹窗 MouseUp 未消费导致事件穿透（关闭弹窗/拖动后误触发下层 dock 控件）；`startArchiveUpload`
  失败重试时未重置任务状态为 queued；`logout` 与凭据变更/上传启动路径中 `?? return` 紧跟 if 语句的解析陷阱
  清理；设置表单与 `switchBindKeyed`、`users.role` 的 rememberState key 增加动态状态段避免切换后状态陈旧；
  `MiniSeg` 每段发布语义节点；`TextField` 增加外部文本同步（`observedText`/`syncExternalText`）以反映模型侧
  重置后的输入框显示。
- **后续扩展（2026-12-26，第四轮，共 85 条）**：补齐已识别的操作路径缺口——元数据编辑器页级编辑
  （标题/简介/发布日期/排序/文件列表隐藏 + 保存请求体）、根级字段编辑与保存请求体、元数据插件任务创建与预览提示、
  空标题保存校验、取消关闭、合集元数据保存；设置字体下拉切换与恢复系统默认；上传/下载任务清理
  （清除已完成只删成功项、单条移除、有活动任务时拒绝清除全部并提示、清空全部）；阅读器点按翻页热点显隐与
  左右翻页、自动播放开关/间隔滑条 1–10 秒与定时推进、条漫模式忽略按键翻页并由滚轮推进页码；同时在既有高级筛选/
  合集批量/定时任务用例中补排序方向、批量取消与编辑取消断言。为上述控件补稳定 testId（元数据编辑器关闭/字段/开关/
  侧栏行/取消保存、阅读器自动播放间隔滑条），新增用例全部经真实 UI 事件驱动并断言模型状态与请求体。
- **后续扩展（2026-12-26，第五轮，共 97 条）**：针对“除系统原生接口外的全部用户交互”做收口——补齐登录连接失败/切换服务器与档案回填、标题栏搜索键盘提交/Esc 失焦与用户菜单键盘切换服务器、设置页剩余取消/校验/占位反馈、元数据资产悬停占位与面包屑多级返回、元数据插件选择/第二合集侧栏钻取/保存失败重试、阅读器收藏切换/结束页/媒体信息/dock 键盘 seek、阅读模式分段/音频 stage 播放进度与音量、HTML 拖动重试与条漫缩放滚动条拖动；同时新增 `cangjie-kittest` 的 `rightClickAt`/`dragAt` 动作与自测。为本轮自绘控件补真实语义节点（`metadata.assetSlot.*`/`metadata.asset.*`、`reader.modeSeg.*`、`reader.stage.*`、`reader.end.*`、`reader.mediaInfo`、`titlebar.userMenu.server.*`、`Breadcrumb` 分段与 `MenuItem`），语义快照 `detail.txt` 仅将详情主按钮更新为 `detail.primary`。修复的真实缺陷：阅读器 dock 语义 id 与焦点身份不一致（`reader.dock` → `reader:dock`）、`seekPageBy(delta)` 未按当前显示页相对计算、阅读器方向键在 dock 聚焦时被拦截（新增 `ReaderKeyRouter` 将 Left/Right 放行给 dock 并支持 Up/Down 翻页）、`FocusTarget` 悬停认领早于子树导致内层悬停操作条不出现。新增用例全部走真实 UI 事件并断言模型状态、可见语义与请求体；动画交互同步收口：明暗主题涟漪（标题栏与设置分段的待处理/重叠拒绝/点击与按钮坐标/回退完成/停帧）、页面交叉淡化提交与空闲停帧、Toast 动画时钟自动过期与停帧均有断言，`Spring`/`Tween`/缓动/续帧由 `cui.core` 动画单测覆盖、`Modal`/`Drawer`/`Toast` 动画退出由 `cui.controls` 组件测试覆盖（GPU 快照逐像素动画不在 headless 自动化范围）。桌面端全量 380/380（UI 97/97）、`cangjie-kittest` 15/15 通过，`cangjie-gui` 受改动影响的 breadcrumb/menu/focus 用例通过（其余无渲染后端 error 为既有桩环境基线）。
- **接线**：`tools/deps-rules.toml` 登记 `cui_kittest`（`lanlu_client_next` allowed_deps 增加 `cui_kittest`）；
  `.github/workflows/client-next.yml` push/PR paths 补 `packages/cangjie-gui/**`、`packages/cangjie-kittest/**`，
  依赖完整性检查加入新包，Linux build-test 增加 `cui_kittest` 自测步骤；xtask 真实仓库闭包测试补两个新路径
  （`desktop` 分组与 `lanlu_client_next` 下游传播）；README/新包 README/本路线图同步。
- **边界**：第一版不做像素截图比对（仍受 lgpu 离屏 surface 阻塞）；不承诺 Windows GUI 自动化（D-07）；
  `--snapshot` BMP 冒烟保留为独立 advisory 链路。系统原生/外部边界不纳入 UI 自动化：原生文件选择器、
  WebAuthn/系统验证、TOTP 扫码、真实 libvlc/libass 媒体解码与窗口/OS 级控制；元数据资产槽位等尚未接真实能力的入口
  仅断言 `todoToast` 占位反馈。

### 10.2 五阶段路线图

| 阶段 | 范围 | 角色 | 人日 | 退出标准 | 指标 | 回滚 |
|---|---|---|---:|---|---|---|
| Phase 0 可复现性前置 | 验证 b25f846 已跟踪完整性；处理嵌套仓；工具链单一事实源；lock 守卫三侧生效（不要求迁移 v1）；移除无效 submodule；desktop 1.2.0 验证构建 | 平台/构建 + 桌面 owner | 2–3 | 干净 clone 可构建；无嵌套 `.git`；lock 守卫生效且实测无漂移；doctor 通过；CI 不 clone 分支头；无效 submodule 移除 | 依赖完整性 100%；工具链版本唯一 | 每项独立 PR；工具链/lock 可单独 revert |
| Phase 1 统一入口 + 已有测试真跑 | `justfile` + Python xtask；服务端根测试、MCP `cargo test`、Web test runner、移动维持 Jest、`packages/lcodec` 17 例、XML + summary | 平台 + 各端 owner | 3–5 | 服务端 12、桌面 261、移动 114（原 32 + Phase 2B 起新增 82）、MCP 30、lcodec 17 执行；Web 至少 4 例；summary 上传。若 lcodec 原生依赖阻断，必须在 issue 与 summary 中记录原因并显式延后 | 新增执行用例数；XML 上传率 100% | 可临时回落旧 workflow，但 required 保持旧命令 |
| Phase 2A 契约 | OpenAPI 3.0 导出、P0 约 40 条路由元数据、关键 request/response fixture | 契约 owner + 服务端 owner | 6–8 | 契约导出可运行；P0 端点 fixture 入库；3.1 有独立 issue | 契约 diff 接入；P0 fixture 覆盖率 | 导出器 non-blocking；3.1 不反向阻塞 3.0 |
| Phase 2B 其余四端 P0 | 服务端 HTTP/auth/migration/WASM/DTO；桌面 model/offline/net；移动 offline/api/拦截器；extension | 各端 owner | 14–20（并行） | 每个 P0 模块至少 1 个确定性测试；服务端已完成（#25：bootstrapForTest + handleForTest + 真 PG，覆盖 archive/search/tankoubon/asset/smart_filter/auth 401/403/migrations/WASM host/DTO）；移动 offline/拦截器已覆盖（`a9fff46a` 3 套件 46 例，`36803ef6`、`1eb69a58` 补同源解析器与地址校验，`19bdd372` 收敛全部凭据出口，移动合计 114 例）；桌面 P0 已覆盖（#26：model 状态机 10 例、net 重试/超时 6 例、离线崩溃恢复 2 例，桌面 283 例）；extension 已覆盖 61 例（issue #27：background 事件/SSE/badge/auto-close + 消息协议 fixture） | P0 空白清零；新增测试数 | 新测试先 non-blocking 一周（服务端 L2 观察期至 2026-12-07） |
| Phase 3 分层门禁 + nightly | affected 闭包；PR L0–L3；merge queue；nightly Windows 子集、覆盖率基线、桌面 headless | 平台 owner + CI reviewer | 5–8 | 10 个漏包可正确触发；PR p50 ≤12 分钟；nightly ≤60 分钟；单一 required | 误触发/漏触发；PR p50/p95 | plan 支持全量兜底；新 required 观察一周 |
| Phase 4 E2E/设备/性能/ratchet | Web Playwright、桌面视觉/交互、移动 Detox、MCP stdio、bench、覆盖率阻断、OHOS 清单 | 各端 owner + QA | 10–15 | 关键路径 nightly 稳定；bench 有基线；核心包 ratchet；OHOS release 清单自动收集 | nightly 成功率、flaky 率、覆盖率增量 | E2E/ratchet 默认不阻塞 PR |

Phase 2 合计 **20–28 人日**（2A 6–8 + 2B 14–20）。

**串并行关系**：Phase 0 必须先完成；Phase 1 可在 Phase 0 的“工具链 + lock”独立 PR 后开始；Phase 2A 先定 schema/导出链，2B 可在契约骨架稳定后并行；Phase 3 必须等 summary 稳定；Phase 4 后半可与 Phase 3 并行，但不进 PR required。

## 11. 风险清单与未决问题

| 风险/未决项 | 影响 | 缓解 |
|---|---|---|
| 依赖闭包解析器漂移 | 漏触发或误触发 | v1 只解析已声明 path/workspace 依赖；结果入库为 `plan.json`；path 目标必须被 Git 跟踪；支持全量兜底 |
| PR 中跑 PG 不稳定 | 拖慢门禁、产生假失败 | 服务端拆 unit/db-integration shard；独立 schema；健康检查；只重试基础设施启动，不重试业务断言 |
| cjcov 合并未证实 | 覆盖率数字不可信 | v1 串行分包；“行并集”标为社区实践，Phase 2 实测后再定 |
| Windows/OHOS 不可全自动 | 承诺无法兑现 | 按 D-07 分档；OHOS release 前置检查 `ability_delegator`（SA 65866，仅单例社区报告）；不写入 PR required |
| Gitea runner 只有 `ubuntu-latest`、标签精确匹配 | 非 ubuntu job（`windows`、`self-hosted`、`ubuntu-24.04`）永不执行，形成“看起来有门禁”的死配置 | `.gitea/workflows/**` 只保留 `ubuntu-latest` job；`windows-ffi.yaml` 已删（`13b54ae4`）；Windows/平台验证只在 GitHub（`.github/workflows/client-next.yml:436` 起 `windows-build`） |
| Gitea 单 runner + 出口网络不稳定 | 长 job 堵住队列（run 2466 的 Android 卡 57m44s，run 2468 排队）；apt/github/maven 超时造成假红（run 2471 三个 job 同时红，与代码无关） | Android 降频 + `timeout-minutes: 30`（`f9faad3e`）；失败原样上报不自动重试；断网窗口内的红不当作回归。详见 §5.1.1 |
| 无 cancel/rerun API（当前 token 无权限） | 僵死 job 只能等自身失败或硬超时，期间占住唯一 runner | 收紧 job 超时；不设计依赖 cancel/rerun 的自动化；需要时交 owner |
| GitHub 镜像停在 `cd914c29` | `.github` 侧全部门禁（`server-test`、桌面、Windows）无法验证当前代码，结论只对旧代码成立 | owner 检查 push mirror 配置/凭据/周期（`push_mirrors` API 403）；修复前不在 GitHub 侧下结论。**2026-11-29 已恢复同步** |
| flaky 与 agent 绕过 | 门禁失效 | 限制自动复跑；quarantine 有 owner/到期；CODEOWNERS 保护关键文件；AI 必须交 summary |
| 服务端静态 DAO | 当前无法 fake repository | 先 `handleForTest` + 真 PG；repository 接口化列为 §4/§10 的前置改造 |
| OpenAPI 3.0 与 3.1 | Alice 原方案过强 | 先接受 3.0.0；3.1 单独立项 |
| `cangjie-repo.toml` 误用 | 噪声缓存、错误版本源 | 从工具链事实源、缓存 key 语义和路径过滤中移除 |
| Python 版本分叉 | 本地/CI 行为不同 | doctor 要求 ≥3.11；CI `setup-python` 固定 3.12 |
| cjpm XML 非 JUnit | 报告解析错误 | 自建适配器；`summary.json` 是唯一消费接口 |
| lock 格式与工具链行为不一致 | 手册称解析时升级 v1；1.2.0 实测不升级，后人可能误以为可自动迁移 | 守卫三侧只报漂移不隐式更新；未来需升级时显式解析并单独提交（`--locked`/`--frozen` 文档未载） |
| 服务端 5 例 DB 测试静默跳过 | CI 无 PG 仍全绿，通过数虚高 | `server-test` job 提供 PG service，并以 `--show-all-output` + `grep -Fq '[skip]'` 硬失败（`.github/workflows/build.yml:90-208`） |
| `cjpm test` 默认吞测试 stdout | 通过的用例里 `println("[skip]")` 不进日志，skip 守卫会永远不触发 | 必须加 `--show-all-output`；Kimi 以 1.2.0 最小工程复现（默认 grep 计 0，加参数后计 1） |
| `--report-path` 语义是目录 | 按文件名传入会生成同名目录，产物错位 | 传目录；XML 落在 `<dir>/tests/test-<pkg>.<case>.xml`；Kimi 以 1.2.0 最小工程复现 |
| 1.1.3 能力未实测 | 新门禁可能幻觉 | Phase 0 实测 `--include-tags`、`--parallel`、`--coverage`、`prop_test` |
| 本机有 `packages/cangjie-gui`、CI 干净 checkout 没有（`87a3887c` 已消除） | 收编前本地 `doctor`/`affected` 全绿、CI 干净 checkout 因缺失 path 依赖误报 error（exit 2），门禁假红 | 收编后两侧同构；缺失默认降级为 warning、`--strict` 才报错的机制保留给新依赖；`tools/xtask/tests/test_missing_dep.py` 用临时仓模拟干净 checkout 防复发 |

## 12. 验收清单

### 12.1 对照用户原始诉求

| 用户诉求 | 本文对应章节 | 验收证据 |
|---|---|---|
| 分析移动、服务端、Web、桌面现状 | §1、§4 | 四端测试资产表、CI 执行事实、P0 空白矩阵 |
| 调研仓颉测试与工程化特性 | §2、§4、§7、§13 | L0–L5 能力映射、覆盖率/标签/mock/平台限制、官方来源 |
| 给出 xtask 方案 | §3、§8 | Python xtask 决策、边界、命令、summary 契约 |
| 建立全自动维护的测试与规范 | §3、§5、§9、§10 | 分层门禁、affected 闭包、AI 提交条款、五阶段路线图 |

### 12.2 技术与流程验收

- [ ] 新机器 `git clone` 后 `just setup && just build` 可构建，无需手工 clone 依赖。
- [ ] `git status` 干净；`find` 找不到嵌套 `.git`；`.gitignore` 不再隐藏必需依赖。
- [ ] CI 不使用分支头；`cjpm.lock` 守卫三侧生效且实测无漂移（保持 v0 亦可）；工具链由 `toolchain/` 单一事实源管理，Phase 0 例外有到期日。
- [ ] 服务端根 `cjpm test`、MCP `cargo test`、Web 的现有可运行测试均进入 CI；mobile Jest 执行（114 例，含 Phase 2B 起新增 82 例）；`packages/lcodec` 17 例已在 Gitea `build` job 实跑（run 1482，`PASSED: 17, SKIPPED: 0`），服务端根测试 12 例在 Gitea `server-test` 实跑（`PASSED: 12, SKIPPED: 0`）。
- [ ] `xtask affected` 对 10 个曾漏包给出正确闭包；新增包只改 manifest。
- [ ] PR required 只有 `ci-required` 聚合；L4/L5 不阻塞 PR。
- [ ] `summary.json` 可被 CI、PR 评论和 AI 代理消费；XML 由自建适配器转换。
- [ ] 契约导出可运行，P0 端点 fixture 入库；OpenAPI 3.0 可 diff，3.1 有独立 issue。
- [ ] 服务端 L2 使用 `bootstrapForTest` + `handleForTest` + 真 PG；repository 接口化有独立计划。
- [ ] 覆盖率先有 baseline 再 ratchet；“行并集”标注为待实测，不作为已证实能力。
- [ ] Windows 只承诺编译 + FFI 子集 + 无 GUI 冒烟；OHOS 设备侧只承诺 TestClass 粒度、`ability_delegator`（SA 65866）就绪性前置检查与 release 清单，不承诺自动全绿。

## 13. 附录

### 13.1 证据索引

| 路径 | 用途 |
|---|---|
| `.github/workflows/build.yml:78`、`:84` | 服务端 CI 执行 csorm 与 postgresql-driver 两个子包测试 |
| `.github/workflows/build.yml:90-208` | 服务端根包 `server-test` job：PG service、`DB_STRING`、`--show-all-output`、`[skip]` 硬失败、产物上传 |
| `.github/workflows/build.yml:176`、`:177` | 服务端 server-test 执行 `cjpm update`，其后为 lock 漂移守卫 |
| `.gitea/workflows/build.yaml:87`（`294bb31c`） | Gitea `server-test` job：PG service + `PG_DSN`/`DB_STRING` + `pg_trgm`/`unaccent` 预建 + `--report-path target/test-results/server --report-format xml` + `[skip]` 硬失败 + artifact 上传 |
| `.gitea/workflows/build.yaml:326`（`294bb31c`） | Gitea `build` job 的 `Run lcodec tests`：`cd packages/lcodec && cjpm test --no-color --timeout-each 60s` |
| Gitea run 1482（`129b470b`） | `server-test` #6297 `PASSED: 12, SKIPPED: 0`；`build` #6298 lcodec `PASSED: 17, SKIPPED: 0`；同 run `orm-test`/`mcp`/`package`/`build-extension` 均 success |
| `.github/workflows/build.yml:296`、`:297` | 主构建执行 `cjpm update`，其后为 lock 漂移守卫 |
| `.github/workflows/build.yml:323`、`:328`、`:333`、`:338` | Web CI frozen 安装、typecheck、test:ci、build |
| `.github/workflows/client-next.yml:70-87` | guards job 接入 `setup-python@v5`/3.12（`:79`）与 xtask `doctor`（`:84`）、自测（`:87`） |
| `.gitea/workflows/build.yaml:173`、`:174` | 发布链路 `cjpm update` 与 lock 漂移守卫 |
| `.cnb.yml:120`、`:121` | CNB 构建 `cjpm update` 与 lock 漂移守卫 |
| `.github/workflows/client-next.yml`（行号随本轮改版漂移，仅列文件） | 桌面 CI（Linux / Windows）安装 Cangjie 1.2.0 |
| `.github/workflows/client-next.yml`（`912fe24c`，`2026-11-21` 更新） | 桌面 CI（Linux / Windows）clone 分支头的两处步骤已删除；`git clone` 计数 0。`sdl/.sdl3` 的 8 处已删除，改由系统/MSYS2 提供 SDL3（见 §10.1.5） |
| `.github/workflows/client-next.yml:372-377` | 桌面测试命令与 XML 报告 |
| `.github/workflows/client-next.yml:554` | Windows 只跑 `rocksdb_ffi` |
| `.github/workflows/client-next.yml:436`、`:438`、`:512` | `windows-build`（`windows-latest`）：装 MSYS2 `mingw-w64-x86_64-rocksdb` 并构建，承担全部 Windows 验证 |
| `.gitea/workflows/**`（9 个 job） | 全部 `runs-on: ubuntu-latest`；`build.yaml:225` 的 `build` job 用 `container: ubuntu:26.04@sha256:6a0611…`，`:230-243` 预装 Node 供 `actions/checkout`；`windows-ffi.yaml` 已由 `13b54ae4` 删除（Gitea 无 Windows runner） |
| Gitea run 2468 / 2469（`57582eee`） | `build.yaml` 4 job + `extension.yaml` 1 job 全绿：`orm-test` #6182 1m18s、`build` #6183（26.04 容器）10m03s、`mcp` #6184、`package` #6188 7m38s（smoke 输出 `image smoke test passed`）、`build-extension` #6185 |
| Gitea run 2472 / 2473（`bf176a55`） | `client.yml` `quality` 1m5s success、`Android release APK` skipped（降频生效）；`extension.yaml` success |
| Gitea run 2471（`bf176a55`） | `build.yaml` 断网失败：`orm-test` apt 超时（`postgresql-client-16 ... not installable`）、`build` 在 `Set up job` 拉 `actions/checkout` 报 TLS `unexpected eof`、`mcp` 报 `E: Unable to locate package musl-tools`、`package` skipped |
| `/repos/copur/lanlu/actions/runs` | `windows-ffi.yaml` 仍有 13 条 `waiting`（另有 9 条 `cancelled`）；无 cancel 通道，待 owner 清理 |
| `github.com/copurxia/lanlu` 的 `refs/heads/main` | 停在 `cd914c29b514c2809e75ae0b1fcdb374f85920f1`；`/repos/copur/lanlu/push_mirrors` 403、仓库 `mirror:false` |
| `.github/workflows/client.yml:60` | 移动端真实执行 Jest（`--runInBand --ci`） |
| `.gitea/workflows/client.yml:61` | Gitea 移动端 Jest 同步加 `--ci` |
| `.gitea/workflows/client.yml:4-16`、`:77`、`:80`、`:200` | client 触发条件与 `android-release` 门控：`f9faad3e` 起 job 级 `if` 仅 schedule/dispatch（`:77`）、超时 30 分钟（`:80`）；push/PR 只跑 `quality`（`:33`，20 分钟）；nightly 发布限定 schedule/dispatch（`:200`） |
| `client/src/stores/offlineStores.test.ts`、`client/src/stores/offlineProgressQueue.test.ts`、`client/src/api/client.test.ts`、`client/src/storage/servers.test.ts`、`client/src/utils/httpOrigin.test.ts` | Phase 2B 起移动端新增 5 套件 / 82 例（`a9fff46a` 46、`36803ef6` 9、`1eb69a58` 19、`19bdd372` 8）：offline 仓库、进度队列、同源解析器/axios 拦截器、服务器地址校验、凭据门禁 |
| `.github/workflows/extension.yml:19`、`:29`、`:34` | extension pnpm 版本与只 build/typecheck |
| `.github/workflows/cli.yml:35-41` | MCP 构建后执行 `cargo test --locked`；`.gitea/workflows/cli.yaml:33-39`、`build.yaml:327-331` 同步 |
| `.github/workflows/client-next.yml:362-363` | 桌面 build-test 执行 `packages/lcodec` 17 例 |
| `.github/workflows/client-next.yml:5`、`:30` | 桌面 `push`/`pull_request` 路径闭包，各 23 条 |
| `packages/cangjie-gui/**`（`87a3887c`） | 收编进主仓的 468 文件（examples 228、src 197、bench 29、docs 7、根 6、images 1）；含 `bench/harness` 的 `lgui → cui` 修正 |
| `.gitignore`、`tools/quality-baseline.toml`、`tools/check-platform-isolation.py:61`（`912fe24c`） | `.gitignore` 删第 26 行；平台隔离基线 13→64（cangjie-gui 51 条）；`examples/` 跳过前缀修正 |
| `tools/README.md:58`、`tools/check-audit-numbers.sh`（`bd9aeb27`） | 删除 `land-focus-interactions.sh`、`rehearse-merge.sh`；审计守卫改判 `$GUI/.git` |
| `frontend/package.json:7` | Web 测试脚本：`typecheck:12`、`test:13`、`test:ci:15`，随 `da4c58e1` 入库 |
| `client/package.json:11` | 移动端 `test` = jest |
| `apps/extension/package.json:6` | extension 声明 pnpm 10.33.0 |
| `client-next/cjpm.toml:2` | 桌面 manifest 写 1.1.0 |
| `apps/server/src/main.cj:230` | 服务端开启 Swagger |
| `apps/server/src/shared/views/api_response.cj:21` | 手写 `toJson` 的代表 |
| `~/.cjpm/git/ignite/887723.../src/app.cj:314` | `interfaceSpecs()` |
| `~/.cjpm/git/ignite/887723.../src/app.cj:495` | `handleForTest` |
| `~/.cjpm/git/ignite/887723.../src/swagger.cj:269` | `SwaggerGenerator.generate()` |
| `~/.cjpm/git/ignite/887723.../src/swagger.cj:272` | 写死 OpenAPI 3.0.0 |
| `~/.cjpm/git/ignite/887723.../src/swagger.cj:433` | 默认 200 OK |
| `cangjie-repo.toml:1` | registry 配置，不锁工具链 |
| `tools/check-deps.py:24` | 使用 `tomllib`，要求 Python ≥3.11 |

### 13.2 官方与能力来源

- [cjpm 手册](https://raw.gitcode.com/Cangjie/cangjie_docs/raw/main/docs/tools/source_zh_cn/cmd-tools/cjpm_manual.md)：workspace、test、bench、filter、tag、parallel、coverage、report。
- [std.unittest 包概览](https://docs.cangjie-lang.cn/docs/1.0.5/libs/std/unittest/unittest_package_overview.html)：`@Test`、`@Bench`、断言、prop_test 重导出。
- [unittest_testmacro 概览](https://docs.cangjie-lang.cn/docs/1.0.5/libs/std/unittest_testmacro/unittest_testmacro_package_overview.html)：参数化、策略、`@Tag`。
- [cjcov 手册](https://docs.cangjie-lang.cn/docs/1.0.0/tools/source_zh_cn/tools/cjcov_manual_cjnative.html)：覆盖率报告、`--branches` 实验标记。
- [unittest_mock 入门](https://docs.cangjie-lang.cn/docs/1.0.0/libs/std/unittest_mock/unittest_mock_samples/mock_framework_getting_started.html)：可打桩与不可打桩边界。
- [OHOS 测试框架指南](https://github.com/super3001/harmonyos_testfwk_cangjie_api/blob/38644ec883f33620503c14d3ffbbccb8c0e179dc/docs/zh_cn/cj-arkxtest-guidelines.md)：`aa test`、TestClass 粒度。
- [Cangjie 1.2.0 发布说明](https://cangjie-lang.cn/en/article/classify/16893)：版本时间与升级注意。

### 13.3 术语

| 术语 | 含义 |
|---|---|
| L0–L5 | 从静态检查到设备/性能的测试分层 |
| affected | 根据改动文件反向计算需运行的包/任务 |
| ratchet | 只允许覆盖率或质量指标变好、不允许无声下降 |
| quarantine | 被隔离的 flaky 测试，必须带 owner 和到期日 |
| wire fixture | 跨端真实 JSON 请求/响应样例，用于锁定序列化行为 |
| bootstrap | 工具链尚未安装时仍能运行 setup/doctor 的能力 |
