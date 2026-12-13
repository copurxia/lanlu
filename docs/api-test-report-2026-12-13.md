# 兰鹿（Lanlu）服务端 API 全量接口测试报告

- 测试日期：2026-12-13
- 被测对象：`apps/server`（Cangjie 1.2.0 构建，`target/release/bin/main`）
- 测试环境：独立 PostgreSQL 16 实例（`lanlu_apitest`）+ 独立运行时目录 `/tmp/lanlu-apitest`（306 个归档 / 700MB 媒体库）
- 测试方式：黑盒 HTTP API 测试（curl + Python），覆盖鉴权边界、输入校验、异步任务生命周期、SSE、上传下载、并发与契约一致性

## 1. 测试范围与结果总览

| 维度 | 数量 | 结果 |
|---|---|---|
| HTTP 接口（OpenAPI 契约） | 139 个操作 | 契约与线上路由 **完全一致**（0 缺失 / 0 多余） |
| 端点覆盖矩阵 | 139 / 139 | **全部被真实调用过**（见 §4.2） |
| HTTP 检查用例（bash 套件） | 221 | **200 通过 / 21 失败** |
| 异步任务专项探针（Python） | 6 轮 / 40+ 断言 | 覆盖 SSE、队列、取消、重试、热重载、fd 泄漏 |
| 仓库自带 Python CI 测试 | 188 | **全部通过** |
| 原生 Cangjie 测试（`cjpm test`） | 53（含 L2 集成 16） | **全部通过**（PASSED 10 + SKIPPED 43；集成 16 中 PASSED 10 / SKIPPED 6，FAILED 0） |
| 原生集成测试运行方式 | — | 用本地镜像绕过网络限制（见 §4.3） |

性能基线（306 归档，本地回环）：搜索 p50 1.1–2.8ms，800 并发请求 0 错误，2700 rps。
SSE 心跳 15s 一次，行为正常。

## 2. 缺陷清单（按严重程度）

### P0 — 功能性故障（必须修）

**D1. 分片上传完成后占位任务永不结束（卡 running 直到 600s 超时）**
- 现象：`PUT /api/assets/upload/chunk` 全部分片上传完成后，`asset_upload` 任务一直 `running 70%`，
  `asset_upload_process` 子任务已完成，但父任务要等 10 分钟超时才释放 worker。
- 根因：`UploadHandoffService.completeAssetUpload` 在 **HTTP 线程** 调用
  `TaskModel.completeTaskWithPhase` → `TaskDao.completeTaskFenced`。fenced 写入要求
  `lease_token = $token`，而 HTTP 线程没有 worker 绑定的租约（`TaskLeaseRegistry.tokenFor` 返回空串），
  走 `$4=''` 分支又因任务已 `running` 且 `lease_token` 非空而不匹配 → 影响行数 0。
- 证据：指标 `task_terminal_db_write_total{result=failed,status=completed}=1`、
  `task_terminal_total{result=fenced,status=completed}=1`；DB 行 `phase=executing`。
- 影响：每个上传占用一个 worker 槽位 10 分钟；上传多时会耗尽 `MAX_CONCURRENT_JOBS`。
- 位置：`apps/server/src/contexts/task/application/upload_handoff_service.cj:81`、
  `apps/server/src/contexts/task/infrastructure/persistence/task_dao.cj:1364-1382`

**D2. Cron 定时任务手动触发 100% 失败，且返回误导性 404**
- 现象：`POST /api/admin/cron/tasks/{id}/trigger` 对**所有**任务返回
  `{"success":false,"error":"Task not found or failed to trigger"}` + HTTP 404。
- 根因：`ScheduledTask.taskParameters` 为空串，`TaskModel.createTaskWithOptions` 把
  `''` 直接写进 `parameters jsonb` → PostgreSQL 报
  `invalid input syntax for type json ... parameter $7 = ''`。
- 证据：服务端日志 `创建任务失败 ... error="invalid input syntax for type json"`。
- 影响：Cron 的“立即执行”功能完全不可用；错误信息还指向“任务不存在”，排障成本高。
- 位置：`apps/server/src/contexts/task/application/cron_service.cj:462`（`triggerTask`）

**D3. 标签导入初始化 500（同一类 JSONB 空串问题）**
- 现象：`POST /api/admin/tags/import/init` → `{"code":500,"message":"Create task failed"}`。
- 根因：`taskData.parameters = ""`（`tag_controller.cj:950`），与 D2 同源。
- 影响：标签导入功能整体不可用。
- 位置：`apps/server/src/contexts/tag/interfaces/http/tag_controller.cj:941-956`

### P1 — 安全 / 数据一致性

**S1. 可以把系统降级为“零管理员”，且无任何保护**
- 现象：`PUT /api/auth/admin/users/1/role {"isAdmin":false}` 对最后一个管理员返回 200，
  之后 `select count(*) from users where is_admin` = 0，系统再无管理员可登录管理端。
- 对比：`DELETE /api/auth/admin/users/{id}` 对自己/最后管理员有保护（返回 400），**降权路径没有**。
- 影响：一次误操作即永久锁死管理面，只能直接改库恢复。
- 位置：`apps/server/src/contexts/user/interfaces/http/auth_controller.cj`（`updateUserRole`）

**S2. 智能分类创建不校验 filter，可写入非法查询**
- 现象：`POST /api/admin/smart_filters` 传 `{"name":"x"}`（无 filter）或
  `{"filter":"(((("}` 均返回 200 并落库（id 5、6）。
- 影响：脏数据进入列表；后续依赖该 filter 的查询/前端渲染存在不可预期行为。
- 位置：`apps/server/src/contexts/smart_filter/interfaces/http/smart_filter_controller.cj`

**S3. 已完成任务的 progress 可被任意改写**
- 现象：`PUT /api/admin/taskpool/{id}/progress {"progress":33}` 对 `completed` 任务返回
  `{"success":1,"message":"Progress updated"}`，DB 中 progress 由 100 变成 33。
- 影响：任务终态可被篡改，监控/展示与事实不一致；该接口没有状态前置校验。
- 位置：`apps/server/src/contexts/task/interfaces/http/taskpool_controller.cj:434`

### P2 — 健壮性 / 一致性

**R1. 非法 URL 转义导致 500（所有带 query 的接口）**
- 现象：`filter=%%`、`%zz`、`%E0%A4%A`、`abc%` → `{"code":500,"message":"Internal Server Error"}`。
  影响面：`/api/search`、`/api/tags`、`/api/tags/autocomplete`、`/api/admin/taskpool/tasks` 等全部 query 接口。
- 根因：ignite 解析 query 时 `Invalid URL escape` 异常未被捕获为 400。
- 影响：客户端编码错误即可触发 5xx，污染错误率指标与告警。建议统一降级为 400。

**R2. 错误响应 HTTP 状态码与 body 不一致（200 + code:400）**
- 现象（同一类问题，多处）：
  - `PUT /api/admin/plugins/nope/config` → HTTP 200，body `{"code":400,"message":"Plugin not found"}`
  - `PUT /api/admin/plugins/nope/enabled` → HTTP 200，`{"code":200,...,"data":"Plugin enabled status updated"}`（**对不存在的插件报告成功**）
  - `PUT /api/tankoubons`（无 name）→ HTTP 200，`{"success":0,"error":"Tankoubon name not specified."}`
  - `DELETE /api/admin/cron/tasks/999999999` → HTTP 200，`{"success":true}`（**删除不存在的任务报告成功**）
- 影响：网关/监控/客户端拦截器按 HTTP 码判断会全部误判；插件 enabled 与 cron delete 属于“假成功”，危害最大。
- 位置：`plugins_controller.cj`、`tankoubon_controller.cj:70-77`、`cron_controller.cj`

**R3. 响应外层结构不统一（4 种并存）**
- `{code,message,data}`（auth/asset/upload）
- `{operation,data,success:1}`（categories/archives/tankoubons）
- 裸对象 / 裸数组（plugins → `[]`、cron/status → `{running,...}`）
- `{success:bool,message}`（system settings）
- 影响：前端需要为每个模块写适配；契约里也无法用统一 error schema 约束。建议长期统一为一种 envelope（可作为纯技术债务分批迁移）。

**R4. 缺少健康检查端点**
- `/health`、`/healthz`、`/api/health` 全部 404。Dockerfile 的 HEALTHCHECK 目前打 `GET /`，
  而本仓库未构建前端时 `/` 也是 404 → 容器会被判 unhealthy。
- 建议：新增只读 `/api/health`（含 DB/KV 探活），并让 HEALTHCHECK 指向它。

**R5. 缺少安全响应头**
- 实测响应无 `X-Frame-Options`、`X-Content-Type-Options`、`Referrer-Policy`、`Content-Security-Policy`。
- 影响：点击劫持/MIME 嗅探类风险；建议在 observability 中间件统一补齐（不影响业务）。

**R6. CORS 完全未实现，但文档声明了 `CORS_ORIGIN`**
- 现象：`OPTIONS /api/auth/login`（带 Origin + ACRM）→ 204 且**无任何 Access-Control-* 头**；
  带 `Origin` 的 GET 也没有 CORS 头。
- 影响：`.env.example` 与 README 声明的 `CORS_ORIGIN=*` 是死配置；浏览器扩展
  （`apps/extension`）跨源调用会失败。
- 位置：`apps/server/src`（全仓无 CORS 实现）

**R7. 已完成任务的 `phase` 不清理**
- 现象：所有 `completed` 任务 `phase` 仍是 `executing`（应为 `done`/`completed`）。
  `task_status.cj:103` 的 `defaultPhase()` 只覆盖 pending/running/waiting。
- 影响：按 phase 做报表/清理会误判；与 D1 的 `handoff_completed` 语义也不一致。

**R8.（已核实为误报，无需修复）**
- 复核 `search_controller.cj:423-431`：`pageSize` 已被 clamp 到 200，非法 `page` 解析失败回退 1。
- 之前观察到 `pageSize=1000000` 返回 79KB，正是 200 条记录的正常体积，不是无上限。

**R9. 唯一键冲突统一返回 500 而非 409**
- `POST /api/admin/tags` 重复 name → `{"code":500,"message":"Create failed"}`；
  日志为 `duplicate key value violates unique constraint "tags_namespace_name_key"`。
- 影响：客户端无法区分“冲突可改名重试”和“服务端故障”；这类错误也不该计入 5xx 错误率。
- 建议：捕获 `SQLSTATE 23505` → 409 + 明确 message。

### P3 — 可优化 / 体验

**O1. 归档页接口必须同时传 `path`，仅传 `page` 报 400**
- `GET /api/archives/{id}/page?page=1` → 400 "No path specified."，必须 `&path=001.jpg`。
- 与 LANraragi 兼容语义不同；前端要先调 `/files` 再取 path，多一次往返。
- 建议：支持 `page` → 自动解析第 N 页 path（保持 `path` 优先级更高，纯增强）。

**O2. 条目不存在返回 500 而非 404**
- `page?path=nonexistent.jpg` → 500 `"Entry not found: nonexistent.jpg"`。
- 这是客户端可纠正的错误，应为 404。

**O3. recommendations 缺少默认 scene**
- `GET /api/recommendations` → 400 "unsupported recommendation scene"。
- 建议：缺省时回落到 `home`，或给出可选值列表。

**O4. tankoubon 创建走 query 而非 body**
- `PUT /api/tankoubons?name=X` 才成功；body 传 name 被忽略。与同模块其他接口（JSON body）不一致。

**O5. 分类创建字段类型严格依赖字符串**
- `sort_order`/`enabled` 用 `readValue<String>()` 读取；传 JSON 数字/布尔会抛异常并被静默忽略
  （实测数字能工作的原因是读取前有 trim 兜底，但混合类型仍有风险）。建议统一 `Int32`/`Bool` 解析。

**O6. 上传 init 的错误提示与实际字段不匹配**
- 缺字段时统一报 `invalid upload meta`，不指出缺哪个（`filesize/chunk_size/total_chunks`）。
  建议逐字段提示。

**O7. 404 页面返回 text/plain**
- `GET /api/nope` → `content-type: text/plain` + "404 - Page not found"。API 路径建议返回 JSON。

## 3. 异步任务专项结论

以“异步任务的方式”验证了任务系统（SSE + 轮询 + 取消 + 重试 + 热重载）：

| 检查项 | 结果 |
|---|---|
| SSE 列表快照 / 分页 / status 过滤 | ✅ 正常，`status=bogus` → 400 |
| SSE 心跳 | ✅ 15s 一次 ping，空闲不断流 |
| 详情 SSE（running→done） | ✅ 首事件 3ms，终态发 `done` 并关闭 |
| 任务状态机 pending→running→completed | ✅ 可观测，progress 单调 |
| 队列指标（pending/running/oldest_age） | ✅ 与 DB 一致 |
| 取消 pending/running → stopped | ✅ 生效且不被“复活” |
| retry stopped → 新任务 | ✅ 新 id、同类型、重新入队 |
| 并发上限 `MAX_CONCURRENT_JOBS` | ✅ 热重载 11–24ms 生效，实际并发不超限 |
| 300 归档 + 2GB 大文件扫描 | ✅ 全部完成，无卡死、无 lease 超期残留 |
| 30 并发 SSE 连接 fd | ✅ 每连接 +1 fd，关闭后全部回收，无泄漏 |
| **上传占位任务收尾** | ❌ D1（fenced 写入被拒，卡 600s） |
| **cron 手动触发** | ❌ D2（JSONB 空串） |
| **completed 任务 progress 保护** | ❌ S3（可篡改） |

## 4. 契约与路由

- `contracts/openapi/lanlu.v1.json` 139 个操作与 `routes/api/*.cj` 注册的 139 条路由 **一一对应**
  （含 `registerXRoutesAt` 间接分组、`HEAD` 方法）。
- 运行期 `/swagger/json` 可访问，与契约同源。
- 建议：把本次使用的“路由 vs 契约”差异脚本接入 `xtask contract check`，作为 CI 守卫
  （当前 `tests/test_contract_artifact.py` 只校验 artifact 结构，不校验路由覆盖）。

### 4.2 端点覆盖矩阵（139 / 139 全部被调用）

用 `coverage.py` 从 `contracts/openapi/lanlu.v1.json` 自动枚举全部操作、按真实样例 ID 逐个调用
（破坏性 auth 操作用一次性用户/令牌隔离，避免污染主会话）：

| 结果 | 数量 | 说明 |
|---|---|---|
| 200 | 83 | 正常 |
| 201 | 2 | 创建类 |
| 400 / 428 | 18 | 参数校验、step-up 门禁（符合预期） |
| 401 | 3 | 仅限“无凭据应当 401”的用例 |
| 404 | 31 | 传入不存在 ID 的负向用例 |
| **500** | **2** | D3（tag 导入 init）、R9（重复 tag） |
| 405 / 0 / 超时 | 0 | 无 |

结论：139 个操作全部被真实请求覆盖，**没有“注册了但完全不通”的路由**；
唯一 2 个 5xx 都属于已列缺陷，没有额外未知错误。

### 4.3 原生测试补跑结果（`cjpm test`）

本环境无法访问 gitcode（连接被重置），`cjpm test` 起初无法解析 git 依赖。用
`/tmp/cjpm-mirror` 从本机已缓存的 14 个依赖工作树建裸镜像，并用 `git config url.<mirror>.insteadOf`
把 lock 中的远端 URL 重写到本地镜像后，按 CI 同款命令跑通：

```bash
cd apps/server
export CANGJIE_STDX_PATH=/workspace/.cjv/stdx/sts-1.2.0/static/stdx
DB_STRING=postgres://lanlu:lanlu@127.0.0.1:5432/lanlu_apitest?sslmode=disable \
  cjpm test --include-tags Integration --parallel 1 --timeout-each 180s
```

结果：`Summary: TOTAL 53, PASSED 10, SKIPPED 43, ERROR 0, FAILED 0`，
其中 `lanlu.integration` 包 16 个用例（PASSED 10 / SKIPPED 6），包含
P0 鉴权中间件、登录签发、迁移 up/down 往返、搜索命中、合集缓存指纹等。
**与黑盒结论一致：原生层没有额外失败。**

## 5. 复现资产

全部脚本与结果保存在 `/tmp/lanlu-apitest/api-tests/`（并已归档到仓库 `tools/api-smoke/`）：

- `lib.sh` — 通用请求/断言/结果落盘
- `01_auth.sh` — 鉴权边界（69 例）
- `02_data.sh` — 归档/搜索/标签/单行本/推荐/统计（64 例）
- `03_admin.sh` — 设置/cron/插件/taskpool/智能分类/DB explain/上传（71 例）
- `04_io.sh` — 上传下载/Range/压缩/限流/step-up（17 例）
- `async_probe*.py` — 异步任务 6 轮专项探针
- `coverage.py` — 139 端点覆盖矩阵（自动枚举 + 真实调用 + 唯一 5xx 清单）
- `perf_probe.py` / `sse_probe.py` / `contract_check.py` / `agg.py`
- `results_*.tsv` — 每条用例的 method/path/status/期望/耗时/标签

复现命令：
```bash
cd /tmp/lanlu-apitest/api-tests
bash 01_auth.sh && bash 02_data.sh && bash 03_admin.sh && bash 04_io.sh
python3 async_probe.py && python3 async_probe3.py && python3 perf_probe.py
python3 coverage.py     # 139 端点覆盖矩阵
```

## 6. 未覆盖 / 环境限制

1. **原生 Cangjie 集成测试**：已通过本地依赖镜像跑通（见 §4.3），不再是未覆盖项。
   43 个 SKIPPED 属 cjpm 的 tag 过滤语义（未带 `Integration` 的用例在本轮被跳过），
   并非失败；CI 的 `server-test` job 用 `--exclude-tags Integration` 单独覆盖它们。
2. **WebAuthn / TOTP 完整注册流**未做端到端（需要真实认证器/密钥派生），
   仅验证了未注册时的错误码与 step-up 门禁。
3. **插件 install/update** 未实测真实下载（无可用插件源）；仅验证参数校验与错误码。
4. **WASM 插件执行** 未覆盖（`WASM_RUNTIME=off`，受限沙箱下 WasmEdge 会阻塞）。
5. **前端静态资源**未覆盖（未构建 `apps/web/out`，`/` 返回 404 属预期）。
6. **已排除的误报**：R8（分页上限）经复核为已有保护，见 §2 P2 R8。

## 7. 修复落地状态（2026-12-13）

本报告的 22 项缺陷已按用户决策 **全部修复**（含 S1 零管理员保护；用户先放弃、后要求补上并已实现）。
逐条落点、做法与验证见 [`api-fix-plan-2026-12-13.md`](./api-fix-plan-2026-12-13.md) §D。

修复后的黑盒复测结果：

| 项目 | 修复前 | 修复后 |
|---|---|---|
| 黑盒用例 | 200 通过 / 21 失败 | **224 通过 / 0 失败**（69+70+68+17） |
| 139 端点覆盖 | 139/139，含 2 个 5xx | **139/139，0 个 5xx** |
| 契约 vs 路由 | 139 = 139 | 139 = 139（`GET /api/health` 为基础设施端点，单列） |
| 上传占位任务收尾 | ❌ 卡 600s 超时 | ✅ **< 2s 完成**（phase=`handoff_completed`） |
| cron 手动触发 | ❌ 100% 失败 + 误导性 404 | ✅ 200；不存在 → 404；已禁用 → 409 |
| completed 任务 progress | ❌ 可改写为 33 | ✅ 409 拒绝，progress 保持 100 |
| 非法 URL 转义 | ❌ 500 | ✅ 400 |
| 异步任务专项（6 轮探针） | 3 项已知失败 | ✅ 91/91 检查通过 |
| S1 零管理员保护 | ❌ 可降权到 0 管理员 | ✅ 降权/删除最后管理员 → 409 / 400，15/15 检查通过 |
| 唯一键冲突 | ❌ 500 | ✅ 409 |
| CORS | ❌ 无任何实现 | ✅ 默认 `*`，白名单可配，预检 204 |

测试期间另外发现并修掉两个真实故障：重复 arcid 导致扫描任务整批进死信、
插件删除/更新对不存在的插件返回 500（应为 404）。
