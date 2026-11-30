# Issue #26 审查记录

## 自查项

| 项目 | 结论 |
| --- | --- |
| 是否只改与 issue 相关文件 | 是：桌面 `net/` 测试缝隙与测试、`app/model_flow_test.cj`、img 临时目录、perf bench 输出、issue 文档与 roadmap |
| 生产行为是否变化 | `LanluApi` 默认 30s/600s 读超时、真实 `sleep` 与既有调用点语义不变；仅新增可选参数 |
| 上传重试语义 | 由「400/404 立即失败、其他状态最多重试 3 次」收敛为「408/429/5xx 最多重试 3 次、指数退避 1s/2s/4s」；4xx/3xx 不再无意义重放 |
| 线程安全 | Fake server 的请求状态用 `Mutex` 保护；模型测试仍经真实 `ApiWorker` 线程 + `pump()` 回 UI 线程，不直接写模型 State |
| fake server 边界 | 只绑 `127.0.0.1:0`，每请求 `Connection: close`；无公网、无固定端口 |
| 临时目录 | 新增 helper 只在 TMPDIR/TEMP/TMP/HOME 下建目录；全部不可用直接失败，不回退 cwd |
| 崩溃恢复测试 | 快照在写入后立即复制、数据量小、无并发写者；断言 response/progress/对象视图与账号隔离 |
| 超时测试稳定性 | 客户端 100–150ms、服务端 stall 900ms；断言 `HttpTimeoutException` 且耗时 ≥100ms，避免「连接拒绝也算过」 |
| 假时钟 | 只替换 `sleepFn`；重试次数、状态判定、请求序列由真实 `uploadArchive` 路径产生 |
| 安全 | 测试不写凭证/真实 token；fake 响应只含固定字符串；无外部网络 |
| 性能 | 新增 18 例；模型测试等待真实 worker，单例约 10–100ms（上传轮询因 sleepFn 不 sleep）；崩溃测试复制小 DB |
| 兼容性 | 新参数都有默认值；`*_test.cj` 仅测试构建可见；`retry.cj` 无新依赖 |
| CI | 未改 workflow，除非串行/并行数据支持恢复 nCores；数据见 roadmap |

## 重点风险

1. **并行恢复不彻底**：`packages/lcodec` 生产兜底 `Path(".")` 仍存在（TMPDIR/HOME 都缺失时）；
   不属于桌面 14 处写者，但在极端环境下仍可能落 cwd。已在 roadmap 记录为剩余项。
2. **RocksDB 快照复制**：测试依赖「写入后无 compaction/WAL 轮转」；当前数据量极小。
   若未来在快照前写入大量数据，需先 `flush` 或改为子进程崩溃 + 重开。
3. **fake server 顺序 accept**：并发请求会排队；模型测试的端点都很短，不影响断言；
   但不要在该 server 上测并发吞吐。
4. **本地环境差异**：本机 24.04 无 SDL3，使用桩库；CI 26.04 为真实 SDL3。ui/绘制类
   用例的本地结果不代表 CI；本 issue 的新用例不依赖 SDL。
5. **`--parallel nCores`**：是否恢复以实测数据为准；若并行有收益但仍有未知挂起风险，
   保留串行并在 roadmap 说明。

## 审查中发现的缺陷

`OfflineCache.markProgressFailed` 原先只写 `retry_count/next_attempt_at/last_error`，
重写记录时丢掉 `page/queued_at`。后果：离线阅读进度补报失败一次后，队列页码变 0，
网络恢复后会把 0 页补报给服务端。该缺陷由崩溃恢复用例稳定复现（`entries[0].page == 0`），
本 issue 已修复为保留原字段，并保留回归用例。这是测试先行发现真实数据缺陷的案例，
不是为通过测试而放宽断言。

另一处 `uploadChunkDoesNotRetryClientError` 首跑失败是测试 harness 计数缺口（固定 4xx
分支未累加请求数），补 `recordChunk()` 后通过，非生产缺陷。

## 结论

- 编译：`cjpm test --no-run --skip-script -j 8 --parallel 1` success（Cangjie 1.2.0，
  仅既有警告）。
- 执行：串行 283/283（13.03s）；`--parallel 4` 283/283（7.63s）；
  `--parallel nCores` 3 轮 283/283（6.58–6.76s）。
- 仓库策略：`tests` 112 例 OK，`tools/xtask/tests` 99 例 OK；
  `tools.xtask test --package lanlu_client_next` status=passed。
- 生产改动仅 `LanluApi` 可选超时/sleeper、分片重试策略与 `markProgressFailed` 字段保留；
  默认行为不变，回滚可按 commit 粒度。
- 未改 CI workflow：串行/并行数据见 roadmap；决定保留 `--parallel 1` 的理由已写明。
- 本地构建副本临时加的 `--allow-multiple-definition` 与 SDL3 桩库均未入库。
