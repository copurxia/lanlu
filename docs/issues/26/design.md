# Issue #26 方案设计

## 最小变更方案

### 1. 测试缝隙（生产代码只加可选参数，默认行为不变）

| 变更 | 用途 |
| --- | --- |
| 新增 `apps/desktop/src/net/retry.cj`：`RetryPolicy` + `UPLOAD_CHUNK_RETRY_POLICY` | 重试次数/退避/可重试状态集中为纯函数，假时钟可直接断言 |
| `LanluApi` 构造增加 `readTimeout` / `uploadReadTimeout` / `writeTimeout` / `sleepFn` 可选参数 | 测试用 100ms 超时 + 记录式 sleeper；生产默认值保持 30s/30s/600s |
| `uploadArchiveChunk` 用 `UPLOAD_CHUNK_RETRY_POLICY` 与 `sleepFn` | 重试判定从硬编码 400/404 改为 408/429/5xx；退避 1s/2s/4s（上限 8s） |
| `waitForUploadReady` / `waitForTerminalTask` 的轮询 sleep 改走 `sleepFn` | 假时钟下上传状态机测试瞬时完成 |
| 修复 `OfflineCache.markProgressFailed` 丢页码 | 原实现重写进度记录时只写 retry 字段，丢掉 `page`/`queued_at`；失败一次后补报页码变 0。崩溃恢复用例暴露，改为保留原字段 |

不新增 `AppModel` 注入接口：fake net 走 `LanluApi` 的真实 HTTP 路径（127.0.0.1
fake server），fake storage 走已有的 `offlineCachePrewarm` 参数。

### 2. 测试基座

| 文件 | 内容 |
| --- | --- |
| `apps/desktop/src/net/fake_http_server_test.cj` | `FakeHttpServer`：TcpServerSocket 绑 127.0.0.1:0，解析请求行/头/Content-Length body，按 handler 返回状态/头/body；记录请求计数 |
| `apps/desktop/src/app/model_flow_test.cj` | 用 fake server + 临时 OfflineCache 驱动 `AppModel`：登录成功、凭据错误、TOTP、切服恢复成功/失败、上传成功/fileExists/失败、任务流快照与切筛选重置 |
| `apps/desktop/src/net/retry_timeout_test.cj` | 退避纯函数；fake server 500→500→200 分片重试；404 不重试；read timeout；超时后离线回退 |
| `apps/desktop/src/net/offline_cache_crash_test.cj` | 写入后不 close，复制 DB 目录，重开快照验证响应/进度/重试状态/搜索对象全部恢复 |

### 3. 共享工作目录写者清零

| 位置 | 现状 | 改为 |
| --- | --- | --- |
| `img/image_cache_test.cj`（9 处） | `Directory.createTemp(Path("."))` | `testTempDir()`（TMPDIR/TEMP/HOME → 失败即报错，不回退 cwd） |
| `img/vips_decode_test.cj`（5 处） | 同上 | 同上 |
| `net/perf_bench_test.cj` | 固定 `/tmp/lanlu-bench-<n>.txt` | 每用例独立 `Directory.createTemp` 下的结果文件 |
| `packages/lcodec/src/decode.cj` 的 `Path(".")` 兜底 | 生产代码 TMPDIR/HOME 都缺失时的最后兜底 | **不改**：不在 issue 范围（桌面 14 处），且是生产降级路径 |

### 4. 串行/并行对比

在 issue lane 内用同一份测试二进制跑：

```bash
# 串行
cjpm test --skip-build --parallel 1 --timeout-each 120s --no-color --no-capture-output
# 并行
cjpm test --skip-build --parallel nCores --timeout-each 120s --no-color --no-capture-output
```

记录总耗时、PASSED/FAILED/ERROR 与失败名册；同时跑 `--parallel 4` 作为中等并发样本。
数据回填 `docs/testing-roadmap.md` §10.1.7。**只有并行稳定且收益明确才把 CI 的
`--parallel 1` 改成 `nCores`；否则保留串行并在 roadmap 写明「收益接近零 + 未知挂起
风险」的结论。**

## 涉及文件

- 生产：`apps/desktop/src/net/retry.cj`（新）、`apps/desktop/src/net/lanlu_api.cj`。
- 测试：上述 4 个新测试文件；`img/*_test.cj`、`net/perf_bench_test.cj`。
- 文档：`docs/issues/26/*`、`docs/testing-roadmap.md`。
- 不修改 CI workflow（除非并行数据支持恢复）。

## 替代方案

| 方案 | 不采用原因 |
| --- | --- |
| 给 `AppModel` 抽 `ApiClient` 接口 + fake 实现 | 需要改动 6500 行模型与全部调用点；fake HTTP server 已能覆盖真实协议路径，收益/风险比更好 |
| 每个测试起独立进程模拟崩溃 | Cangjie 无 fork/last-exit API，另建 helper 可执行文件成本高；运行中目录快照等价覆盖 WAL 恢复 |
| 直接恢复 `--parallel nCores` 不测数据 | roadmap 明确要求先消写者并附对比数据；违反 issue 验收 |
| 用 qwest 自带测试替代 desktop net 测试 | qwest 测的是 HTTP 原语，不覆盖 `LanluApi` 的重试/超时/离线回退组合 |

## 回滚

- `retry.cj` 与 `LanluApi` 可选参数均为独立 commit，可单独 `git revert`。
- 测试文件/临时目录辅助独立；回滚后生产行为与 261 例基线不变。
- 未改 CI 时无部署风险；若恢复并行，回滚只需把 workflow 的 `--parallel` 改回 1。

## 兼容性

- `LanluApi` 新参数都有默认值，既有 4 处构造点（model / probe / testconn / 测试）
  无需修改。
- 分片重试从「400/404 立即失败、其他状态重试」收敛为「408/429/5xx 重试」：更符合
  HTTP 语义，且 3xx/4xx 不再被无意义重试。
- 测试文件改名不影响生产包；`*_test.cj` 仅测试构建可见。
