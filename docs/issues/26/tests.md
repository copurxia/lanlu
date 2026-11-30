# Issue #26 测试说明

## 测试基座

| 文件 | 作用 |
| --- | --- |
| `apps/desktop/src/net/fake_http_server_test.cj` | `FakeHttpServer`：127.0.0.1:0 裸 TCP HTTP/1.1 server；解析请求行/头/Content-Length body；handler 返回状态/头/body/可配置 stall；`FakeRequestLog` 记录端点序列 |
| `apps/desktop/src/net/test_temp_test.cj` | `testTempDir()`：TMPDIR/TEMP/TMP/HOME 依次尝试，全部不可用时失败，**不回退 cwd** |
| `apps/desktop/src/app/model_flow_test.cj` | `AppFakeServer` + `ModelFake`：模拟 info/login/TOTP/me/categories/search/upload/taskpool/SSE 端点；用 `AppModel(..., offlineCachePrewarm: 临时 OfflineCache)` 走真实生产路径 |
| `apps/desktop/src/net/offline_cache_crash_test.cj` | `copyDbTree()`：运行中 DB 目录快照；不 close 原实例即复制 WAL，重开快照验证 recovery |

## 用例矩阵

| 验收项 | 文件 / 用例 | 断言 |
| --- | --- | --- |
| 登录成功 | `model_flow_test.cj::loginSuccessTransitionsToLibraryAndStoresSession` | loading→false、page→Library、api 发布、profile token/username/activeServerId 落库、isAdmin 同步 |
| 登录失败 | `...::loginFailureKeepsLoginPageAndShowsInlineError` | 停留 Login、`loginError` 内联错误、不写 token、api=None |
| TOTP | `...::totpChallengeThenVerifyTransitionsToLibrary` | 202 只置 `totpChallengeId`（api 不发布）；verify 后 token=tok-totp、page=Library |
| 切服恢复 | `...::selectServerRestoresStoredSessionAndActivatesProfile` | 选中 id 立即切换；me 成功后才改 `activeServerId`；token 保留 |
| 切服 401 | `...::selectServerWithRejectedTokenClearsOnlyThatProfileSession` | me 401 清已存会话、停留 Login |
| 切服幂等 | `...::selectServerSameIdIsNoOp` | 同 id 不发起 me 请求 |
| 上传成功 | `...::uploadRunsQueuedToSuccessThroughWorkerAndPump` | queued→(progress 上报)→success/100、chunk 1 次 |
| 上传已存在 | `...::uploadFileExistsMapsToDedicatedStatus` | 409 → `fileExists` + 服务端 message |
| 上传失败 | `...::uploadServerErrorMapsToErrorStatus` | 500 → `error` + 非空 message |
| taskpool SSE | `...::taskStreamSnapshotAppliesAndRestartByStatusResetsPage` | 快照 total=3 落 taskPage；restart 换 status 清页并只接受新 status 帧 total=1 |
| 退避策略 | `retry_timeout_test.cj::retryPolicyUsesExponentialBackoffAndCap` | 1s/2s/4s/8s 上限 |
| 可重试状态 | `...::retryPolicyOnlyRetriesTransientHttpStatuses` | 408/429/5xx 重试；4xx 不重试；次数用尽停止 |
| 分片重试 + 假时钟 | `...::uploadChunkRetriesTransientErrorsWithFakeClock` | 500→500→200：3 次 PUT、睡眠记录 [1000,2000]ms、测试本身不 sleep |
| 4xx 不重试 | `...::uploadChunkDoesNotRetryClientError` | 404：1 次 PUT、0 次 sleep、抛异常 |
| read timeout | `...::lanluApiReadTimeoutFiresAgainstStalledServer` | 服务端 stall 900ms、客户端 150ms：抛 `HttpTimeoutException`，耗时 ≥100ms |
| 超时后离线回退 | `...::readTimeoutFallsBackToCachedResponse` | 首次在线写缓存；第二次超时回退同一响应并触发 fallback 通知 |
| 崩溃恢复（响应/进度） | `offline_cache_crash_test.cj::offlineCacheRecoversUnclosedResponseAndProgressFromDirectorySnapshot` | 不 close 的目录快照重开后 response 逐字节一致；progress 页码/retryCount/backoff/lastError 保留 |
| 崩溃恢复（对象） | `...::offlineCacheRecoversUnclosedSearchObjectsFromDirectorySnapshot` | 大对象视图 3 条完整恢复，账号/服务器隔离仍生效 |

## 与验收标准对应

1. **model 状态机 ≥1 套确定性测试**：`model_flow_test.cj` 10 例，覆盖登录/失败/TOTP/切服/上传/taskpool。
2. **net 重试/超时、storage 崩溃恢复**：`retry_timeout_test.cj` 6 例（含假时钟与服务端 stall），
   `offline_cache_crash_test.cj` 2 例（运行中目录快照重开）。
3. **共享工作目录写者清零**：`image_cache_test.cj` 9 处、`vips_decode_test.cj` 5 处改为
   `testTempDir()`；`perf_bench_test.cj` 固定 `/tmp/lanlu-bench-<n>.txt` 改为独立临时目录。
   对比数据见 `docs/testing-roadmap.md` §10.1.7。

## 运行命令

```bash
# 本机（Cangjie 1.3.0-alpha，SDL3 桩库；见 design.md）
cd apps/desktop
# 编译
cjpm test --no-run -j 4 --parallel 1 --no-color
# 串行
cjpm test --skip-build --parallel 1 --timeout-each 120s --no-color --no-capture-output
# 并行
cjpm test --skip-build --parallel nCores --timeout-each 120s --no-color --no-capture-output
# 仅新用例（可选）
cjpm test --skip-build --parallel 1 --filter 'loginSuccessTransitionsToLibraryAndStoresSession' --no-color
```

## 红/绿说明

新增测试依赖的测试缝隙（`LanluApi(readTimeout:, sleepFn:)`、`retry.cj`）在实现前不存在，
因此「先失败」表现为**编译失败**（无法构造测试对象）；实现后转入绿灯。没有通过
注释断言/`skip` 规避任何失败。

## 实际结果

### 环境

- 本机 Ubuntu 24.04.5，Cangjie **1.2.0**（`/workspace/.cjv/toolchains/sts-1.2.0`，复制到本地盘
  运行以避免 FUSE 工作区 stat 开销）；`CANGJIE_STDX_PATH` 为配套 `sts-1.2.0/static/stdx`。
- 系统库：libvips 8.15、librocksdb 8.9、libavformat/avcodec/avutil 6.1、libass 0.17、
  libvlc 3.0；SDL3/TTF 用 `tools/verify-cui-interactions.sh` 同款桩库。
- 本地 Rust 静态库来自不同 rustc 版本（lgpu 由 `0ef1bc`、fontkit/webview 由 `20ddd0`
  构建），链接报 `rust_eh_personality` 重复定义；仅在本机构建副本
  `apps/desktop/cjpm.toml` 临时加 `--allow-multiple-definition`，**不入库**。CI 用同一
  rustc 构建，无此冲突。

### 编译

```bash
cd apps/desktop
cjpm test --no-run --skip-script -j 8 --parallel 1 --no-color
# cjpm test success；仅既有 unused/deprecated 警告
```

### 测试执行（同一测试二进制）

| 模式 | 耗时 | 结果 |
| --- | ---: | --- |
| `--parallel 1`（串行） | **13.03s** | 283 PASSED / 0 FAILED / 0 ERROR / 0 SKIPPED |
| `--parallel 4` | **7.63s** | 283 PASSED / 0 FAILED / 0 ERROR |
| `--parallel nCores`（nproc=14）run 1 | **6.76s** | 283 PASSED / 0 FAILED / 0 ERROR |
| `--parallel nCores` run 2 | **6.58s** | 283 PASSED / 0 FAILED / 0 ERROR |
| `--parallel nCores` run 3 | **6.75s** | 283 PASSED / 0 FAILED / 0 ERROR |

分包（当前基线）：net 126、app 101、ui 29、img 15、storage 10、i18n 2，合计 283。
其中 issue #26 新增 18 例（net +8、app +10）；net 另含 issue #24 契约 fixture 4 例。

### 失败→修复记录

1. `offlineCacheRecoversUnclosedResponseAndProgressFromDirectorySnapshot` 首次失败：
   `entries[0].page == 0`（期望 7）。定位为 `OfflineCache.markProgressFailed` 重写进度
   记录时丢掉 `page`/`queued_at` 的**真实缺陷**；修复后通过（见 requirements/design）。
2. `uploadChunkDoesNotRetryClientError` 首次失败：`state.chunks() == 0`。测试 harness
   在固定 4xx 分支未累加请求计数；补 `recordChunk()` 后通过（非生产缺陷）。

### 仓库策略 / xtask

```bash
python3 -m unittest discover -s tests          # Ran 112 tests OK
python3 -m unittest discover -s tools/xtask/tests -t .  # Ran 99 tests OK
python3 -m tools.xtask test --package lanlu_client_next --json
# status=passed, duration=15890ms；cjpm 1.2 的 --report-path 是目录，
# xtask 按单文件解析导致 total=0（既有兼容性差异，退出码/状态仍为 passed）
```

### 与 CI 的差异

- CI 的 `client-next-test` 在 Ubuntu 26.04 容器内用真实 SDL3（3.4.2 / ttf 3.2.2），
  本机用桩库；本 issue 新增用例不调用 SDL，差异只影响既有 ui 用例的本地可执行性。
- CI 每次从干净 checkout 编译，耗时以分钟计；本表是**测试执行**对比，不含编译。
