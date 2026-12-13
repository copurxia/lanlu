# 兰鹿 API 缺陷修复方案（非业务影响部分）

> 配套 `docs/api-test-report-2026-12-13.md`。本文件只列**不改变对外业务语义**的修复，
> 每条都给出落点、做法、风险与回归方式。会改变客户端可见行为的修复单列在 §B，需与前端对齐后再动。

## A. 零业务影响（可直接合入）

判断标准：只修错误处理、状态机内部一致性、缺失的基础设施能力；**请求/响应字段、业务规则、
权限模型、数据含义都不变**。已通过的 200 个黑盒用例在修复后必须仍全绿。

### A1 上传收尾卡死（报告 D1）

- 落点：`contexts/task/application/upload_handoff_service.cj:81`、
  `contexts/task/application/runners/upload_placeholder_task_runner.cj`、`task_dao.cj`
- 做法（不改 API 契约，只改终态由谁写）：
  1. HTTP 线程不再调用 `completeTaskWithPhase`（它没有租约，必然被 fenced 拒绝）。
  2. 新增 `TaskDao.updateTaskPhaseAndProgress(id, phase, progress, message)`，
     HTTP 线程只把 `phase='handoff_completed'`、`progress=70` 写进去。
  3. `UploadPlaceholderTaskRunner.waitFinalization` 检测到 `phase=='handoff_completed'` 时，
     由**持租约的 worker 线程**自己调用 `TaskModel.completeTaskWithPhase(taskId, output, "handoff_completed")`，然后 return。
  4. 删除/降级现有的 `completeTaskFenced` 失败分支告警（保留指标）。
- 为什么零业务影响：分片上传的请求/响应、`asset_upload_process` 子任务行为全部不变，
  只是父任务从“等 600s 超时”变成“秒级正常收尾”。
- 风险：低。唯一需要小心的是幂等——worker 侧 complete 前先判 `isTerminalStatus`。
- 回归：`04_io.sh` 上传用例 + 手工验证 `asset_upload` 在 2s 内 `completed`，
  且 `task_terminal_db_write_total{result=failed}` 不再增长。

### A2 JSONB 空串（报告 D2 / D3）

- 落点：`packages/csorm/src/value.cj:65`（`vjson`），以及 `task_dao.cj` 的两处 insert。
- 做法：
  1. `vjson(s)` 内部归一化：`s.trimAscii().size == 0 ? "{}" : s`。
  2. 防御性再补一层：`TaskModel.createTaskWithOptions` / `TaskDao.createTaskData` 里
     `parameters` 空串同样归一化为 `"{}"`。
- 为什么零业务影响：空串本来就不是合法 JSON，写 jsonb 只会抛错；
  归一化后行为等价于“没有参数”，不新增任何字段含义。
- 风险：`csorm` 是共享包，需同时跑 `csorm` / `csorm_macros` / `postgresql-driver` 三包测试。
- 回归：`POST /api/admin/cron/tasks/{id}/trigger` → 200；`POST /api/admin/tags/import/init` → 200；
  两者都应真实创建出任务行。

### A3 非法 URL 转义导致 500（报告 R1）

- 落点：`infrastructure/middleware/observability.cj` 的 `recoverMiddleware.customHandler`。
- 做法：在 customHandler 最前面识别 `e.message` 含 `Invalid URL escape` / `percent-encoding`，
  直接 `ctx.status(400)` + `ResponseView.errorJson(ctx, "invalid URL encoding", 400)`。
- 为什么零业务影响：这类请求本来就无法被正确解析，只是把 5xx 降级为 4xx。
- 风险：极低。
- 回归：`filter=%%` / `%zz` / `abc%` 全部 400，且 `/api/search` 正常查询仍 200。

### A4 完成任务 phase 残留 executing（报告 R7）

- 落点：`task_dao.cj` `completeTaskFenced`（`phase=$3` 的取值处）。
- 做法：入参 `phase` 为空时改用 `defaultPhaseForStatus("completed")`（即 `"completed"`），
  不再回退成 `data.phase`（`"executing"`）。
- 为什么零业务影响：`phase` 是内部观测字段，`status` 才是对外状态；API 响应里两者都有，
  但只修正了“已完成却显示 executing”的自相矛盾。
- 风险：低。历史数据可选做一次性 `UPDATE tasks SET phase='completed' WHERE status='completed' AND phase='executing'`，
  不做也不影响功能。
- 回归：跑一轮扫描，所有 completed 任务 `phase=completed`。

### A5 唯一键冲突返回 500（报告 R9）

- 落点：`contexts/tag/interfaces/http/tag_controller.cj` `adminCreate` / `adminUpdate`。
- 做法：catch 分支里判断异常文本含 `duplicate key value violates unique constraint`（可抽
  `shared/utils/sql_error.cj: isUniqueViolation(e)`），命中则 `409` + `"tag already exists"`。
- 为什么零业务影响：成功路径不变；失败从 500 变成 409，属于纠正错误分类。
- 风险：低（只影响错误码）。
- 回归：重复 name 创建 → 409；新 name → 200。

### A6 健康检查端点（报告 R4）

- 落点：`routes/api/index.cj`（新增一条免鉴权路由）+ `Dockerfile` HEALTHCHECK。
- 做法：`GET /api/health` 返回
  `{"status":"ok","db":"ok|down","kv":"ok|down","version":...}`；
  DB 用 `SELECT 1`，KV 用一次轻量读；任一 down → 503。超时 2s。
- 为什么零业务影响：纯新增只读端点，不改任何既有路由。
- 风险：低。注意**不要**放进 `AuthMiddleware` 分组。
- 回归：`/api/health` 200；停 PG 后 503。

### A7 安全响应头（报告 R5）

- 落点：`infrastructure/middleware/observability.cj`。
- 做法：统一 `setHeader`：`X-Content-Type-Options: nosniff`、
  `X-Frame-Options: SAMEORIGIN`、`Referrer-Policy: same-origin`。
  CSP 先不加（需要前端配合，建议后续以 report-only 起步）。
- 为什么零业务影响：只增加响应头，不改变 body/状态码。
- 风险：低。若前端存在 iframe 嵌站需求，`SAMEORIGIN` 会拦截，可先做成配置项。

### A8 API 404 返回 JSON（报告 O7）

- 落点：`bootstrap/app.cj:62` 的 `app.notFound`。
- 做法：`ctx.path.startsWith("/api/")` 时输出 `{"code":404,"message":"Not Found","data":null}`；
  其余路径维持空 handler，交给 `frontendFallbackMiddleware`。
- 为什么零业务影响：只改 404 的 body 形态；前端 fallback 行为不变。
- 风险：低。
- 回归：`/api/nope` → JSON 404；`/` → 仍由前端 fallback 处理。

### A9 上传 init 错误提示（报告 O6）

- 落点：`contexts/asset/interfaces/http/asset_upload_controller.cj:80-95`。
- 做法：把合并的 `invalid upload meta` 拆成逐字段提示
  （`filename is required` / `filesize must be > 0` / `chunk_size must be > 0` / `total_chunks must be > 0`），
  仍返回 400。
- 为什么零业务影响：只改错误文案。
- 风险：极低。
- 回归：缺字段逐个请求，确认提示准确。

## B. 会改变对外可见行为（需要前端/产品对齐后再动）

这些不是“业务规则调整”，但会改变客户端能看到的状态码/字段/接受度，
直接合入可能让现有前端表现变化，所以单列：

| 编号 | 修复 | 为什么需要对齐 |
|---|---|---|
| B1 | R2：HTTP 状态码纠正（200+body code:400 → 真实 4xx） | 前端若按 200 判断成功会误判；需同步改拦截器 |
| B2 | R3：统一响应 envelope | 影响所有前端解析逻辑，建议按模块灰度 |
| B3 | S1：禁止降权最后一个管理员 | 属产品策略（是否允许零管理员），需确认 |
| B4 | S2：智能分类 filter 必填 + 语法校验 | 会让既有脏数据无法再保存，需先清理 |
| B5 | S3：终态任务拒绝改 progress | 可能影响 wasm/回调写进度的既有用法 |
| B6 | O1：`/page` 支持只传 page | 纯增强，但属新行为，需前端确认优先级 |
| B7 | O2：条目不存在返回 404（现 500） | 前端可能按 500 分支处理 |
| B8 | O3：recommendations 缺省 scene | 默认值选择属产品语义 |
| B9 | O4：tankoubon 创建支持 body | 兼容增强，需确认与 query 的优先级 |
| B10 | O5：分类字段类型解析统一 | 可能改变非法输入的接受度 |
| B11 | R6：CORS 落地 | 安全面变更，需确定默认策略（建议默认同源 + 白名单） |

## C. 建议落地顺序

1. **A2 → A1**：先把“任务创建/收尾”这条主链修好，cron 与上传两个 P0 一起消失。
2. **A3 → A5 → A4**：错误分类与状态一致性，改动小、回归快。
3. **A6 → A7 → A8 → A9**：基础设施补齐，纯新增。
4. B 组按“前端排期”分批，B1/B3 优先（影响面最大）。

每批完成后跑 `tools/api-smoke/` 全套 + `coverage.py`，确认 139 端点仍全部可达、
5xx 数量不增加。

## D. 落地状态（2026-12-13 已全部实施并验证）

用户决策：**全部修复**（含 B3 / S1 零管理员保护，用户先放弃后要求补上）；
**CORS 可配置但默认 `*`**（避免用户不理解）。

### D.1 已完成

| 编号 | 报告项 | 落点 | 状态 |
|---|---|---|---|
| A1 | D1 上传任务卡死 | `task_dao.cj`（`updateTaskPhaseAndProgress`）、`upload_handoff_service.cj`、`upload_placeholder_task_runner.cj` | ✅ HTTP 线程只写 phase，终态由持租约 worker 写 |
| A2 | D2/D3 JSONB 空串 | `packages/csorm/src/value.cj`（`vjson` 空串→`{}`） | ✅ cron trigger / tag import init 均 200 |
| A3 | R1 非法 URL 转义 | `infrastructure/middleware/observability.cj` | ✅ `%%` / `%zz` / `abc%` / `%E0%A4%A` 全 400 |
| A4 | R7 phase 残留 | `contexts/task/domain/task.cj` | ✅ 终态 phase 不再是 `executing` |
| A5 | R9 唯一键冲突 | `tag_controller.cj` | ✅ 重复 tag → 409 |
| A6 | R4 健康检查 | `routes/api/index.cj` + `Dockerfile` HEALTHCHECK | ✅ `/api/health` 200/503，容器探活改指该路径 |
| A7 | R5 安全响应头 | `infrastructure/middleware/observability.cj` | ✅ nosniff / SAMEORIGIN / same-origin |
| A8 | O7 API 404 | `bootstrap/app.cj` + `middleware/frontend_fallback.cj` | ✅ `/api/*` 404 返回 JSON（静态回退不再覆盖） |
| A9 | O6 上传 init 提示 | `asset_upload_controller.cj` | ✅ 逐字段提示 |
| B1 | R2 状态码不一致 | `shared/views/response.cj` 中心化 + 逐点修正 | ✅ 错误码同步到 HTTP 状态（4xx/5xx） |
| B4 | S2 智能分类校验 | `smart_filter_controller.cj` | ✅ `query` 必填且 ≤2000 |
| B5 | S3 终态 progress | `taskpool_controller.cj` | ✅ 终态任务 → 409，progress 不被改写 |
| B6 | O1 只传 page | `archive_controller.cj`（`resolveEntryPathByPage`） | ✅ `?page=N` 直接命中第 N 页 |
| B7 | O2 条目不存在 | `archive_controller.cj` | ✅ 404（按错误文本判定） |
| B8 | O3 默认 scene | `recommendation_controller.cj` | ✅ 缺省回落 `discover`，错误信息列出可用 scene |
| B9 | O4 tankoubon body | `tankoubon_controller.cj` | ✅ 支持 body `name`，缺名 → 400 |
| B10 | O5 分类字段类型 | `category_controller.cj`（`readScalarText`） | ✅ 数字/字符串布尔都接受 |
| B11 | R6 CORS | 新增 `infrastructure/middleware/cors.cj` | ✅ `CORS_ORIGIN` 默认 `*`，可配白名单，预检 204 |
| B3 | S1 零管理员保护 | `user_dao.cj`（`updateUserRoleGuarded` / `deleteUserGuarded`）、`auth_controller.cj` | ✅ 事务 + `SELECT ... FOR UPDATE` 行锁保证并发安全；降权/删除最后一个管理员 → 409 / 400 |

### D.2 零管理员保护（用户先放弃、后要求补上，已实现）

- **B3 / S1**：最终决策为**增加保护**。DAO 在事务内 `SELECT ... FOR UPDATE` 锁定目标行后
  统计管理员数：降权最后一个管理员返回 409（`cannot demote the last administrator`），
  删除最后一个管理员返回 400。有后备管理员时降权/删除仍正常放行；
  并发两个管理员互相降权也会被行锁串行化，不会归零。
  专项验证：`tools/api-smoke/admin_guard.py`（10 项）+ `admin_guard_extra.py`（5 项）全绿。

### D.3 顺带修掉的两个真实故障（测试期间新发现）

1. **重复 arcid 让扫描任务整批失败**：`scan_archive_task_runner.cj`
   —— 同一文件被第二个分类再次扫描时撞 `archives_arcid_key` 唯一键，
   任务重试 3 次后进死信。现在按“已存在”跳过（`scan_skip_total{reason=duplicate_arcid}`）。
2. **插件删除/更新/查更新对不存在的插件报 500**：`plugins_controller.cj`
   —— 现在先查存在性，不存在 → 404。

### D.4 验证

- `tools/api-smoke/fix_regression.py`：24 项修复断言全绿。
- `tools/api-smoke/admin_guard.py` / `admin_guard_extra.py`：零管理员保护 15 项断言全绿。
- `tools/api-smoke/01..04_*.sh`：224 例（69+70+68+17）全绿。
- `tools/api-smoke/coverage.py`：139/139 端点覆盖，**0 个 5xx**。
- `tools/api-smoke/contract_check.py`：注册路由与 OpenAPI 契约一一对应
  （`GET /api/health` 为基础设施端点，不属于 v1 业务契约）。
- `tools/api-smoke/async_probe*.py`：异步任务 6 轮探针全绿（33+16+15+8+4+15 = 91 项），
  `upload_async.py` 验证上传收尾 < 2s 完成。
- 原生 `cjpm test --include-tags Integration`：TOTAL 53 / PASSED 10 / SKIPPED 43 / FAILED 0。
- 仓库 Python CI：`python3 -m unittest discover -s tests` → 188 tests OK。
