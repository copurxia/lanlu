# Issue #26 需求分析（Phase 2B 桌面：model/net/storage P0 测试与并行恢复前置）

来源：`docs/testing-roadmap.md` §4.2 桌面行 / §10.1.7。issue：#26。

## 问题

桌面端已有 261 例测试（net 114 / app 91 / storage 29 / ui 15 / img 10 / i18n 2），
但 Phase 2B 要求的三个 P0 模块仍缺确定性测试：

1. **`app/model.cj` 状态机**：登录、TOTP、切服恢复、上传任务的生命周期只靠真实界面
   手工验证；`AppModel` 直接构造 `LanluApi`、直接打开 `OfflineCache`，没有可注入的
   fake net/storage 缝隙。
2. **`net/` 重试/超时**：`uploadArchiveChunk` 的重试退避硬编码 `sleep(1s * attempt)`，
   不可用假时钟驱动；`LanluApi` 的 read timeout 固定 30s/600s，无法用 fake HTTP
   server 在秒级验证超时行为。
3. **`storage/offline` 崩溃重启恢复**：现有测试都是 `close()` 后重开（优雅退出），
   没有覆盖「进程被 kill、未 checkpoint 的 WAL 目录重开」。
4. **并行恢复前置**：CI 因 run 1509 的 48 分钟零输出将 `cjpm test` 固定为
   `--parallel 1`。代码里仍有共享工作目录写者：`net/perf_bench_test.cj` 写固定
   `/tmp/lanlu-bench-<n>.txt`，`img/image_cache_test.cj`（9 处）与
   `img/vips_decode_test.cj`（5 处）的 `Directory.createTemp(Path("."))` 落在仓库
   工作目录。roadmap 要求先清零这些写者，再附串行/并行对比数据决定是否恢复 nCores。

## 验收标准

- [ ] `app/model.cj` 状态机 ≥1 套确定性测试（登录成功/失败、TOTP、切服、上传）。
- [ ] `net/` 重试/超时、`storage/offline` 崩溃恢复各有测试。
- [ ] 共享工作目录写者清零，串行/并行对比数据回填 `docs/testing-roadmap.md`。

## 边界

- 不做 UI 视觉/Xvfb/真机验证（Phase 4 issue）；不做 Windows GUI 测试。
- 不改登录/上传/切服的业务语义；只为测试增加可注入的时间源与超时参数。
- 不把网络测试放到公网：fake HTTP server 只绑 `127.0.0.1` 临时端口。
- 不引入新的境外依赖；测试只用 std/qwest/现有 RocksDB。
- 是否恢复 `--parallel nCores` 由实测数据决定；若无收益或仍有未知风险，保留
  `--parallel 1` 并在 roadmap 写明理由。

## 关键假设

| 假设 | 依据 |
| --- | --- |
| `AppModel` 可通过 `settings.servers` + fake HTTP server 驱动真实登录/切服路径 | 模型按 profile.baseUrl 现场构造 `LanluApi`，不需要绕过生产代码 |
| 离线缓存可用 `AppModel(..., offlineCachePrewarm)` 注入临时目录实例 | 构造参数已存在，`main.cj` 生产路径同样使用 |
| 上传分片重试可用注入 sleeper 做假时钟 | 只替换 `sleep` 调用，不改变重试次数/状态判定 |
| 「崩溃恢复」可用运行中 DB 目录快照（不 close）重开模拟 | RocksDB 写默认 WAL 开启、`sync=0`；快照包含未 checkpoint 的 WAL |
| 本地用 Cangjie 1.3.0-alpha + 系统 24.04 库验证 | CI 仍是 1.2.0 + 26.04 容器；本机结论只用于开发反馈 |

## 风险

| 风险 | 处理 |
| --- | --- |
| fake HTTP server 引入 flaky 端口/并发 | 绑 0 号端口取临时端口；每用例独立 server；响应带 `Connection: close` |
| 真实 worker 线程与 1s 轮询使模型测试变慢 | 注入 sleeper 后上传轮询瞬时；登录/切服只等状态变化，不 sleep 固定时长 |
| 快照复制与 RocksDB 后台 compaction 竞争 | 写入后立即单线程快照；数据量极小，WAL 单文件不轮转 |
| 本地 24.04 无 SDL3，ui 用例可能受桩库影响 | 记录桩库/环境；对比数据注明与 CI 26.04 真实 SDL3 的差异 |
| 恢复 nCores 再次触发 run 1509 类挂起 | 只有数据支持且并行稳定才改；否则保留串行并写明 |

## 实施中发现并修复的缺陷

崩溃恢复用例发现 `OfflineCache.markProgressFailed` 在「补报失败」路径重写进度记录时
丢掉了 `page` 与 `queued_at`（只写 retry_count/next_attempt_at/last_error）。后果是：
离线阅读进度第一次补报失败后，队列中的页码被写成 0，网络恢复后会把 0 页当成进度
补报给服务端。该缺陷属于 issue 验收项（离线恢复）直接暴露的数据丢失，随本 issue
一并修复（保留原字段），并由 `offline_cache_crash_test.cj` 回归锁定。
