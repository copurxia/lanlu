# 兰鹿 API 本地压测报告

- 测试日期：2026-12-06
- 环境：本机（Ubuntu 24.04 容器，14 核）、**本地 PostgreSQL 16.15**、服务端真实二进制 `apps/server/target/release/bin/main`（非 mock）
- 数据规模：13,435 个归档 / 2,319 个合集 / 13,435 条合集成员 / 44,943 条标签关联 / 55 个标签（与线上实测报告 `docs/api-performance-report.md` 的量级一致）
- 压测工具：`wrk -t4 -c16 -d15s --latency`（并发）+ `curl`（冷首请求 / 单线程 keep-alive）
- 归因工具：`pg_stat_statements`（每请求 SQL 条数与 DB 耗时）、`/proc/<pid>/stat`（每请求 CPU 时间）、只读 RocksDB 遍历（缓存条目数与大小）
- **全程仅在本机操作，未触碰任何实机实例与实机数据**；压测库为独立创建的 `lanlu_bench`

## 一、结论

1. **绝大多数读接口是健康的**：`/api/search` 系列单请求 1~2ms、并发 4,700~10,000 rps；`/api/auth/me` 1.3ms。线上报告里「`/api/search` 1.4~8.2s」的根因（对非物化视图做 COUNT）已被 V029 的 `archive_search_docs` 反范式表 + GIN 索引解决，本地实测深分页（`page=600`）与首页耗时相同。
2. **`/api/tankoubons` 是唯一显著瓶颈**：无分页时一次返回 2,319 个合集 / 1.16MB，单请求 111~156ms、并发 16 下 avg 445~771ms、仅 11~18 rps。它**不是 SQL 问题**（每请求仅 4 条 SQL、DB 耗时 3ms），是**进程内 CPU 问题**。
3. **本轮发现并修复了一个真实根因**：`packages/rocksdb_ffi` 在 release 构建里**没有开启 `-O2`**（其它包都有），导致所有 KV 读走未优化的逐元素闭包。修复后 KV 点查 4.8~16× 加速，`/api/search` 吞吐约翻倍、`/api/tankoubons` 并发延迟降 42%。详见第五节。
4. 剩余瓶颈是 `/api/tankoubons` 的**响应序列化**（每请求 ~119ms CPU，其中 KV 读已降到约 21ms）。接口**已支持 `?limit=&cursor=` 游标分页**，`?limit=100` 时单请求 CPU 仅 7ms（17× 便宜），但桌面端 `apps/desktop/src/net/lanlu_api.cj:596` 仍在拉全量。

## 二、基线压测结果（调优默认，未开 `-O2`）

服务端启动参数（来自启动日志）：`kv_memory_mb=16 block_cache_mb=64 max_write_buffer_number=4 max_open_files=256 max_background_jobs=2 allow_mmap_reads=false compression=lz4`。

| 接口 | 冷首请求 | 单线程热请求 | wrk avg | wrk p50 | wrk p99 | rps | 响应体积 |
| :-- | --: | --: | --: | --: | --: | --: | --: |
| `/api/info` | 1.9ms | 1.9ms | 1.74ms | 1.62ms | 3.47ms | 8,143 | 307B |
| `/api/auth/me` | 11.8ms | 1.4ms | 2.69ms | 1.89ms | 26.73ms | 7,887 | 104B |
| `/api/categories` | 7.2ms | 10.6ms | 16.83ms | 15.83ms | 35.82ms | 955 | 5.6KB |
| **`/api/tankoubons`** | **407ms** | **156ms** | **771ms** | **693ms** | **1.80s** | **10.98** | **1.16MB** |
| `/api/search` | 26.3ms | 1.6ms | 6.73ms | 2.26ms | 33.22ms | 4,742 | 9.9KB |
| `/api/search?filter=作品` | 104.6ms | 1.0ms | 11.68ms | 2.37ms | 256.87ms | 4,513 | 9.9KB |
| `/api/search?groupby_tanks=true` | 55.2ms | 1.7ms | 7.31ms | 2.52ms | 35.88ms | 4,282 | 10.9KB |
| `/api/tags/cloud` | 47.8ms | 1.0ms | 5.33ms | 1.52ms | 34.57ms | 8,117 | 2.0KB |
| `/api/tankoubons/TANK00001/metadata` | 7.4ms | 8.8ms | 22.10ms | 21.71ms | 37.85ms | 723 | 1.4KB |

服务端进程 RSS：压测前 137,972KB → 压测后 259,688KB。

**RocksDB 参数对照**（同一套压测，把 `ROCKSDB_ALLOW_MMAP_READS=true` / `KV_MEMORY_MB=64` / `COMPRESSION=none` 用 env 覆盖后重启）：

| 接口 | 调优默认 rps | 旧默认 rps | 差异 |
| :-- | --: | --: | :-- |
| `/api/tankoubons` | 10.98 | 10.65 | ±3% |
| `/api/search` | 4,742 | 4,414 | ±7% |
| `/api/tags/cloud` | 8,117 | 8,905 | ±10% |
| 压测后 RSS | 259,688KB | 270,936KB | −4% |

→ **RocksDB 打开参数对这些 API 的延迟几乎没有影响**（差值在噪声内）：这些接口的 KV 负载很小（每次请求几百 KB 缓存），RocksDB 调优的收益体现在 KV 密集场景与待机内存（见 `docs/rocksdb-audit-report.md` 第十三节），不是这些 API。

## 三、SQL 归因（`pg_stat_statements`，单请求）

| 接口 | SQL 条数 | DB 耗时 | HTTP 耗时 |
| :-- | --: | --: | --: |
| `/api/info` | 5 | 0.54ms | 1.7ms |
| `/api/auth/me` | 4 | 0.11ms | 1.5ms |
| `/api/categories` | 4 | 8.65ms | 10.6ms |
| **`/api/tankoubons`** | **4** | **3.07ms** | **122ms** |
| `/api/search` | 2 | 0.09ms | 1.4ms |
| `/api/search?filter=作品` | 2 | 0.10ms | 1.6ms |
| `/api/search?groupby_tanks=true` | 2 | 0.09ms | 1.5ms |
| `/api/tags/cloud` | 2 | 0.09ms | 1.0ms |
| `/api/tankoubons/TANK00001/metadata` | 16 | 0.50ms | 8.6ms |
| `/api/archives/ARC000001/metadata` | 14 | 3.12ms | 5.8ms |

→ `/api/tankoubons` 只执行 4 条 SQL（合集列表 + 批量聚合元数据 + 批量成员 + 收藏状态），**N+1 已被消除**（线上报告里是 1.1 万条查询）。DB 只占 3ms，其余 119ms 全在进程内。

## 四、CPU 归因

每请求 CPU 时间（`/proc/<pid>/stat` utime+stime，20 次请求取平均）：

| 接口 | 单请求 wall | 单请求 CPU | 响应体积 |
| :-- | --: | --: | --: |
| `/api/tankoubons` | 146.7ms | **158.0ms** | 1.16MB |
| `/api/tankoubons?limit=100` | 14.2ms | 9.0ms | 50KB |
| `/api/search` | 5.6ms | 2.0ms | 9.9KB |
| `/api/categories` | 12.7ms | 1.5ms | 5.6KB |

→ `/api/tankoubons` 是**纯 CPU 密集**（CPU ≥ wall），单进程（`Prefork Disabled`）下并发无法靠多核缓解。

只读遍历服务端 RocksDB（`.rocksdb-audit/kvstat`）得到该请求实际读取的缓存：

| key 前缀 | 条数 | 平均 value | 合计 |
| :-- | --: | --: | --: |
| `tankoubon_aggregated_metadata` | 2,319 | 521B | 1.21MB |
| `tankoubon_children_cache` | 2,319 | 139B | 0.32MB |
| `search_result_cache` | 7 | 15,933B（最大 54.9KB） | 112KB |
| `tag_cloud_cache` | 1 | 1,875B | 1.9KB |

→ 一次 `/api/tankoubons` 要做 **4,638 次 KV 点查**（1.53MB）。按修复前实测的 30~35us/KB 封装开销估算约 67ms，占该请求 158ms CPU 的四成多——这正是下一节要修的东西。

## 五、根因：`rocksdb_ffi` 未开启 `-O2`（已修）

### 现象与定位

用真实封装 `OptimisticRocksDb.getResult` 做点查（20000 键、值大小固定），命中读延迟与值大小呈线性：

| 值大小 | 修复前命中读 avg | 修复后（`-O2` + memcpy） | 加速 |
| --: | --: | --: | --: |
| 64B | 3.45us | — | — |
| 1KB | 32.5us | **6.60us** | 4.9× |
| 4KB | 133.8us | **27.6us** | 4.8× |
| 16KB | 510.4us | **39.5us** | 12.9× |
| 混合分布（均值 66KB，8000 键） | 2,256.7us | **141.5us** | **16×** |
| 混合分布 p99 | 39,134us | **1,984us** | 19.7× |

未命中读不变（1.2~1.4us），说明 RocksDB 本身很快，慢在封装。

分段计时（临时插桩，测完已删除）把 4KB 读拆开：`rocksdb_get` 16.8us、**native→Array 拷贝 110.9us**、`rocksdb_free` 0.04us。而同样的「分配 4KB 数组 + memcpy」在独立微基准里只要 **1us/次**——差 100 倍，说明不是算法问题而是**编译优化级别**问题。

`packages/rocksdb_ffi/cjpm.toml` 原本**没有 `compile-option`**，而 `apps/server` 下的包在 release 构建里都带 `-O2`（见 `cjpm build -V` 的 cjc 命令行）。于是这个 FFI 包以未优化代码参与 release 构建，逐元素闭包（`Array<UInt8>(n, {i => (ptr+i).read()})`）没有被优化成批量操作。

### 修复

| 文件 | 改动 |
| :-- | :-- |
| `packages/rocksdb_ffi/cjpm.toml` | linux / windows 两个 target 都加 `compile-option = "-O2"` |
| `packages/rocksdb_ffi/src/main.cj` | 新增 `foreign func memcpy`；`copyNativeBytes` 由逐字节闭包改为 `memcpy`；新增 `copyNativeString` 并把 6 处 native→String 读点统一走它（**语义不变**：非法 UTF-8 仍抛异常 / 仍返回 `DecodeFailure`）；`OptimisticRocksDb` 新增 `getBytesResult(key)`（不做 UTF-8 转换的原始字节读，供字节消费者使用） |

验证：`packages/rocksdb_ffi` `cjpm test` **10/10 通过**（含「非法 UTF-8 必须返回 `DecodeFailure`」用例）；`apps/server` `cjpm build success`。

### 修复后 API 端到端效果（同一套压测、同一份数据）

| 接口 | 修复前 avg / rps | 修复后 avg / rps | 变化 |
| :-- | --: | --: | :-- |
| `/api/tankoubons` | 771ms / 10.98 | **445ms / 17.84** | 延迟 −42%，吞吐 +63% |
| `/api/search` | 6.73ms / 4,742 | **4.89ms / 9,702** | 吞吐 +105% |
| `/api/search?filter=作品` | 11.68ms / 4,513 | **11.86ms / 8,827** | 吞吐 +96% |
| `/api/search?groupby_tanks=true` | 7.31ms / 4,282 | **5.34ms / 9,230** | 吞吐 +116% |
| `/api/tags/cloud` | 5.33ms / 8,117 | **5.33ms / 10,107** | 吞吐 +25% |
| `/api/info` / `/api/auth/me` / `/api/categories` | — | — | 无变化（不走 KV 读） |

单请求 CPU：`/api/tankoubons` 158.0ms → **119.0ms**（−25%）。

## 六、剩余瓶颈与建议

`/api/tankoubons` 修复后仍需 119ms CPU / 请求。按修复后的 KV 读成本（1KB≈6.6us、139B≈2.5us）估算，4,638 次点查约 21ms（占 18%），其余约 98ms 是 **1.16MB 响应的对象构造与 JSON 序列化**。

| 调用方式 | 单请求 CPU | 响应体积 | 说明 |
| :-- | --: | --: | :-- |
| `/api/tankoubons`（无参数） | 119.0ms | 1.16MB | 全量 2,319 条 |
| `/api/tankoubons?limit=100` | **7.0ms** | 50KB | 已有游标分页（`limit` + `cursor`），**便宜 17×** |

建议（**未实施**，涉及前端/协议行为，需要产品决策）：

1. 桌面端 `apps/desktop/src/net/lanlu_api.cj:596` 的 `listTankoubons()` 改为走 `?limit=` 游标分页（服务端已支持，行为兼容）；
2. 或服务端给无 `limit` 的请求加默认上限（例如 500）并在响应里带 `next_cursor`，把「全量拉取」变成显式行为；
3. 序列化层可考虑缓存已序列化的 JSON 片段（合集聚合内容有版本号 `tankoubon_aggregated_content_version`，适合做整段缓存）。

## 七、复现方式

```bash
# 1) 准备压测库（本机 PostgreSQL 16）
su postgres -c "psql -c \"CREATE ROLE lanlu_bench LOGIN PASSWORD 'bench'\""
su postgres -c "createdb -O lanlu_bench lanlu_bench"
# 启动服务端会自己跑迁移；灌数据用 .rocksdb-audit/apibench/seed.sql

# 2) 启动服务端（仅本机）
cd .rocksdb-audit/apibench && ./run-server.sh          # 调优默认
# ./run-server-legacy.sh                                # 旧 RocksDB 默认（env 覆盖）

# 3) 压测
./bench.sh tuned        # 冷首请求 + 单线程 + wrk 并发，日志在 logs/bench-tuned.log
./sqlcount.sh           # pg_stat_statements：每请求 SQL 条数与 DB 耗时

# 4) 归因
.rocksdb-audit/kvstat .rocksdb-audit/apibench/cache/rocksdb   # 只读统计缓存条目与大小
```

原始日志：`.rocksdb-audit/apibench/logs/`（`bench-tuned.log` / `bench-legacy.log` / `bench-o2.log` / `sqlcount.log` / `server-*.log`）、`.rocksdb-audit/run_cj_vsize*.log`、`.rocksdb-audit/run_cj_tuned_o2.log`。

## 八、注意事项与未验证项

- 压测数据是**合成数据**（无真实封面/资源文件），因此 `/api/archives/:id/cover`、`/api/assets/*` 等涉及文件与图片的接口未纳入；标签词云的分布也比真实库均匀。
- 压测库上必须关闭启动校验任务，否则 `check_database` 会把「磁盘上没有对应文件」的归档删掉（实测两次启动把 13,435 条删到 6,700 条）。本次通过 `system_settings` 把 `ENABLE_INITIAL_DB_CHECK` / `ENABLE_INITIAL_SCAN` / `ENABLE_INITIAL_PLUGIN_SCAN` 设为 `false` 规避——这也验证了「用户改过的设置不会被默认值覆盖」。
- 本机为 PostgreSQL 16.15；线上实例的 PG 版本与数据分布不同，绝对值需在真实实例上复核。
- 压测为单机 loopback，未包含 TLS 与真实网络；线上报告里的 ~50ms TLS 握手开销不适用。
