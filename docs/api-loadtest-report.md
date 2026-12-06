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
4. **剩余瓶颈已处理**：`/api/tankoubons` 修复后仍需 119ms CPU / 请求（其中 KV 读约 21ms，其余约 98ms 是 1.16MB 响应的对象构造与 JSON 序列化）。本轮已把「整段 result 数组 JSON」做成缓存（**无表迁移、响应逐字节不变**），并发 avg 510ms → 121ms、吞吐 16.4 → 56.3 rps，详见第九节。
5. **命中路径的拷贝放大已处理**：第九节的缓存命中时仍有 5 份 1.16MB 整份拷贝，且 TTL 的 JSON 包装让存储膨胀 108%。本轮改为缓存**完整响应体** + KV 字节通道 + 二进制 TTL 头（**仍无表迁移、响应逐字节不变**）：单线程 40.0 → 28.4ms（−29%）、吞吐 +40%；带 brotli 的真实客户端口径下 c=4 −23% / +28%、c=16 −13% / +34%。详见第十一节。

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
3. ~~序列化层可考虑缓存已序列化的 JSON 片段~~ → **已实施**（第九节）：全量路径缓存整段 result 数组；桌面端分页方案实测更慢（需要全量的调用方：全量单次 82~113ms vs 分 5 页 141~174ms），已撤回。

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

## 九、已实施：合集列表「整段 result 数组」缓存

### 方案

`GET /api/tankoubons`（无 `limit` 的全量路径）把**已序列化的整段 `result` 数组 JSON** 缓存成一个键，命中时跳过对象装配与序列化，只做 1 次 KV 读 + 响应写出：

| 项 | 内容 |
| :-- | :-- |
| 命名空间 | `tankoubon_list_result`（RocksDB，**无表迁移**） |
| key | `cv{内容版本}:uv{用户版本}:chv{成员版本}:fv{收藏版本}:u{userId}:n{行数}:h{有序 tankoubon_id 哈希}` |
| value | 整段 `result` 数组 JSON（2,319 条 ≈ 1.16MB） |
| TTL | 24 小时（兜底；正常由版本失效 + 指针回收） |
| 存储上界 | 每个用户只保留一个条目：写入前按 `current:u{userId}` 指针删除上一版键，避免版本频繁 bump 时堆积 |
| 响应内容 | 与逐条 `writeJson` **逐字节一致**（同一 `writeJson`、同一字段顺序） |

失效维度全部复用既有版本号，**唯一新增的是收藏版本**（`user_favorite` 命名空间）：`isfavorite` 由 `user_favorites` 派生，而此前收藏变更不 bump 任何版本。已在 6 个收藏写路径补齐（`user_favorite_dao` 的 add/remove/deleteByUserId/deleteByArchiveId，`user_tankoubon_favorite_dao` 的 add/remove）。

顺带修掉一个既有失效缺口：**分类删除**会级联删归档（连带收藏、阅读状态、合集成员），但此前只失效了归档路径缓存，现在同时 bump 合集聚合内容 / 成员 / 搜索结果版本。

### 效果（同一份数据、同一套压测；旧二进制 = 改动前 commit `d46d63af` 编出的对照二进制）

> 注：对照二进制取自 `d46d63af`，比本次改动前的 HEAD（`5a8167db fix(driver): 事务内语句名冲突…`）少一个提交；该提交只涉及驱动层事务语句命名，且下方「逐字节对比」已覆盖它（对比结果为一致）。

| 指标 | 旧二进制 | 整段缓存（本轮） | 变化 |
| :-- | --: | --: | --: |
| wrk avg（t4 c16 15s） | 510.27ms | **121.13ms** | −76% |
| wrk p50 | 478.27ms | **106.79ms** | −78% |
| wrk p99 | 1.06s | **425.14ms** | −60% |
| wrk 吞吐 | 16.44 rps | **56.33 rps** | **3.4×** |
| 单线程热请求（warm5） | 81.8ms | **32.8ms** | −60% |
| 压测后 RSS | 240,504KB | 260,252KB | +8% |

全冷首请求（清空缓存 → 启动 → 第 1 次请求，两轮各测一次）：

| 轮次 | 旧二进制 冷 / 热 | 整段缓存 冷 / 热 |
| :-- | --: | --: |
| 1 | 420.9ms / 74.0ms | 565.0ms / 57.6ms |
| 2 | 482.9ms / 109.3ms | 489.3ms / 53.0ms |

→ 冷路径与旧版基本持平（未命中时序列化次数与旧路径相同，只多一次 1.16MB KV 写），热路径与并发吞吐显著更好。

### 被否决的中间方案（实测更差，已撤回）

先试过「每个合集一个已序列化片段」的缓存：热路径有效，但**未命中时每个条目要各自建 writer/缓冲区并做一次 native→String 转换**，冷首请求 111ms → 516ms；改成批量 `multiGet`/`putMany` 后仍有 418ms。整段缓存把未命中的额外序列化降到 0，因此最终采用整段方案，分页路径（`?limit=`）保持原有逐条 `writeJson` 实现（页请求本来就只有几毫秒，且避免 2,319 个键的存储膨胀）。

### 正确性验证（本机压测环境，脚本与日志见 `.rocksdb-audit/apibench/`）

- **新旧二进制逐字节对比**：`/api/tankoubons`、`?limit=20`、`?limit=20&order=desc`、`?limit=500` 四条路径响应体 `cmp` 全部 IDENTICAL（1,160,068B / 10,047B / 9,766B / 251,650B）；
- **冷/热一致**：同一二进制下首次（装配+序列化）与后续（缓存命中）响应逐字节一致；
- **收藏失效**：对 `TANK00001` 执行 `PUT` → `DELETE` `/api/tankoubons/:id/favorite`，列表中 `isfavorite` 依次为 `False → True → False`，即收藏变更后立即生效；
- **分页与全量一致**：`?limit=20`（正序/倒序）返回条目与全量列表中同 id 条目逐字段相同，`next_cursor` 与 `total` 正确；
- `apps/server` 全量 `cjpm test` **50/50 通过**。

原始日志：`logs/bench-old-frag.log`、`logs/bench-new-result.log`、`logs/coldcmp-{old,new}{1,2}.log`、`logs/verify-result.log`、新旧对比结果见本节数据（`/tmp` 中的对比文件为临时产物）。

## 十、缓存实时性审计与失效修复（2026-12-06）

### 问题：加了缓存之后，实时性被削弱了

第九节的整段缓存把列表响应缓存 24 小时，失效**完全依赖写路径 bump 版本号**。按「失效契约」逐条清点全部写路径（自审 + 全仓清点），发现 5 处真实缺口——这些写路径改了列表响应内容，但没有任何版本号变化，于是缓存继续返回旧数据：

| 编号 | 写路径 | 影响 |
| :-- | :-- | :-- |
| A-1 | `MetadataPatchService.applyTankoubonMetadataPatch` → `MetadataDao.applyRootMetadataAndTags` | 改合集标题/简介/标签后，列表仍是旧值（HTTP `PUT /api/tankoubons/:id/metadata` 与插件回调均受影响） |
| A-2 | `MetadataDao.upsertRootMetadataObject` | 同上（写入成功但无失效） |
| A-3 | `MetadataDao.touchRootMetadataObject` | 只改 `updated_at`，而它出现在列表响应里 |
| D-1 | `MetadataPatchService.applyArchiveMetadataPatch` | 改**成员归档**标签后，合集 tags 不更新（合集 tags = 自身标签 + 成员归档标签） |
| D-2 | `TagDao.mergeById` | 标签合并/改名改写 `metadata_tags`，只失效了翻译搜索缓存 |

根因：`invalidateAssetDerivedCaches` 此前只在 `replaceMetadataAssets` / `setMetadataAssetId` 两个资源（asset）写路径被调用，**元数据字段本身的变化完全没有失效动作**；且它只对 `tankoubon` 类型 bump 合集内容版本，忽略了「归档标签会传导到合集 tags」这一层。

另有两处被误报为缺口、核对后确认**不是**缺口：归档/分类级联删收藏虽未 bump `user_favorite`，但同时 bump 了内容版本，整段 key 已变化；`user_archive_status` 的 `deleteBy*` 此前被归档删除的内容 bump 掩盖（本次仍补齐了按用户的精确 bump）。

### 修复：补 bump + 缓存 key 加数据指纹（双保险）

1. **补齐写路径 bump**（第一重保险）：
   - `metadata_dao.cj`：`invalidateAssetDerivedCaches` 改为**两种实体类型都 bump 合集内容版本**（归档侧写入也会传导到合集 tags）；新增 `invalidateAssetDerivedCachesBatch`（批量删除整批只 bump 一次，避免 KV 写放大）；在 `upsertRootMetadataObject`、`touchRootMetadataObject`、`replaceMetadataTags`、`applyRootMetadataAndTags`、`deleteEntity`、`deleteEntitiesBatch` 成功后失效。失效调用统一放在**事务提交之后**，避免并发请求在提交前重建出旧数据条目。
   - `tag_dao.cj`：`mergeById` 在 COMMIT 后补 `bumpTankoubonAggregatedContentVersion` + `bumpSearchResultVersion`。
   - `user_archive_status_dao.cj`：`deleteByUserId` 补该用户版本 bump；`deleteByArchiveId` 先查受影响 `user_id` 再逐个 bump。
2. **缓存 key 加数据派生指纹**（第二重保险，不依赖写路径自觉）：`TankoubonDao.getListCacheFingerprint()` 直接从数据侧算两个廉价聚合并拼进 key（`:d{hash}`）：
   - 合集 `metadata_objects`：`COUNT(*)` + `MAX(updated_at)` + `SUM(hashtext(title|description|release_at))`；
   - 全局 `metadata_tags`：`COUNT(*)` + `SUM(hashtext(tag))`（覆盖合集自身标签与成员归档标签）。
   - **指纹不可用（DB 异常）时返回空串，调用方完全绕过缓存读写**——宁可退回慢路径，也不返回陈旧数据。

指纹开销实测（bench 库 2,319 合集 / 44,943 条标签关联，`psql \timing`）：合集 metadata 聚合 1.287ms、全局标签聚合 1.928ms，合计约 3.2ms；join 版（`metadata_tags JOIN metadata_objects`）6.305ms，因太慢弃用。`metadata_assets` 不入指纹（已有 bump 覆盖）。

### 验证

**端到端探针**（`.rocksdb-audit/apibench/verify_invalidation.py`，同一份数据、同一脚本，分别跑修复前 `4d28ee7d` 与修复后二进制，结束前恢复数据）：

| 断言 | 修复前（`4d28ee7d`） | 修复后 |
| :-- | :-- | :-- |
| A-1 改合集标题后列表立即更新 | **FAIL**（仍返回 `合集 1 作品集`） | PASS |
| D-1 改成员归档标签后列表 tags 含新标签 | **FAIL**（缺 `probe_tag_x`） | PASS |
| F 收藏 toggle 回归（`True` → `False`） | PASS | PASS |
| 恢复后列表标题回到原值 | **FAIL**（缓存仍返回探针值） | PASS |

日志：`logs/verify-invalidation-fixbase.log`（修复前）、`logs/verify-invalidation-fixed.log`（修复后）。

**集成测试**（新增 `apps/server/src/integration/tankoubon_list_cache_invalidation_test.cj`）：断言 A-1 / D-1 / A-3 / D-2 四条写路径后指纹**必须变化**，并兜底断言写入已落库。

> 为什么集成测试不断言 HTTP 新鲜度：测试基座不初始化 RocksDB（`LocalKVService.getStore()` 返回 None），`PersistentCacheService` 是 no-op，列表缓存根本不落盘，端到端新鲜度断言会是空验证（改前改后都必然通过）。因此测试断言指纹变化，端到端实时性交给上面的真实服务探针。

`apps/server` 全量 `cjpm test`：**51/51 通过**（含新增 1 条）。

### 性能复测（指纹带来的额外开销）

| 指标 | 整段缓存（无指纹） | + 指纹 + bump 补齐 |
| :-- | --: | --: |
| wrk avg（t4 c16 15s） | 121.13ms | 132.02ms（含噪声，见下） |
| wrk avg（t4 c16 30s，两轮） | — | **111.37ms / 110.08ms** |
| wrk p50（30s） | 106.79ms | 107.29ms / 104.20ms |
| wrk p99（30s） | 425.14ms | 410.11ms / 411.28ms |
| wrk 吞吐 | 56.33 rps | 56.06 rps（15s）/ 49.01–53.38 rps（30s） |
| 单线程 warm5 | 32.8ms | 37.3ms |

结论：单线程热路径 +4.5ms（与指纹 3.2ms 的实测开销吻合，仍比无缓存的 81.8ms 快 54%）；并发下指纹开销被连接池并行摊薄，吞吐与 p50/p99 均在同一量级，未见退化。日志：`logs/bench-fix-fingerprint.log`、`logs/bench-fix-fingerprint-30s.log`。

## 十一、已实施：缓存完整响应体 + KV 字节通道（2026-12-06）

### 11.1 为什么命中路径还有 5 份整份拷贝

第九节的整段缓存命中时并不是「1 次 KV 读 + 写出」。当时的控制器是这样写的：

```cangjie
let (resultJson, count) = TankoubonModel.getAllTankoubonResultJson(userId)
w.startObject()
w.writeName("filtered").writeValue(count)
w.writeName("result").jsonValue(resultJson)   // ← 这里
w.writeName("total").writeValue(count)
w.writeName("next_cursor").writeValue("")
w.endObject()
w.flush()
ctx.json(String.fromUtf8(readToEnd(out)))
```

先澄清一个容易误读的点：**`jsonValue` 并没有「走 json value 解析」**，它是 `JsonWriter`（json stream）上的**原样字节拼接**方法。探针实测（`.rocksdb-audit/allocprobe/src/jsonvalue_probe.cj`）：

| 调用 | 输出 |
| :-- | :-- |
| `writeName("result").jsonValue("{\"a\":1,\"b\":\"x\"}")` | `{"result":{"a":1,"b":"x"}}` |
| `writeName("result").writeValue("{\"a\":1,\"b\":\"x\"}")` | `{"result":"{\"a\":1,\"b\":\"x\"}"}` |
| `writeName("result").jsonValue("这不是JSON")` | `{"result":这不是JSON}`（不校验、不抛异常） |

即：命中缓存时手里已经有一整段 result 数组 JSON，外层只需再包 `filtered`/`total`/`next_cursor`。用 `writeValue(String)` 会把它当字符串转义（膨胀 108% + 整份拷贝），`jsonValue` 是零解析拼接——所以当时选它是对的。

但「零解析」不等于「零拷贝」。命中路径实测（探针，`std.runtime.getAllocatedHeapSize()`，1.16MB value）仍然是 5 段整份拷贝：

| 段 | 位置 | 分配 | 耗时 |
| :-- | :-- | --: | --: |
| A | 缓存读 bytes→String | +1188KB | 1.6ms |
| B | `jsonValue` 写 ByteBuffer | +1192KB | 1.3ms |
| C | `readToEnd` | +1188KB | 0.6ms |
| D | `fromUtf8` | +1188KB | 1.7ms |
| E | `toArray` | +1188KB | 0.6ms |
| 合计 | | ≈5.9MB | ≈16ms |

更大的放大源是 **TTL 的 JSON 包装**：1.16MB value 存进 RocksDB 时被转义成 `{"ttl_seconds":…,"value":"…"}`，record 膨胀 108%。实测读一次（`fromUtf8` + decode）分配 7.9MB / 16.1ms，写一次 encode 分配 6.6MB / 7.0ms。

### 11.2 方案

1. **缓存粒度从「result 数组」改为完整响应体**（含 `filtered`/`result`/`total`/`next_cursor`），命中时控制器直接 `ctx.json(response)`——B/C/D/E 四段全部消失，全量路径**不再有 `JsonWriter`**；
2. **KV 字节通道**：`OptimisticRocksDb.putBytesResult` / `getBytesResult` → `LocalKVStore.getBytes` / `putBytes` → `PersistentCacheService.getBytes` / `setBytes`；
3. **二进制 TTL 记录** `KvTtlBytesCodec`：magic `"CJT1"`(4B) + createdAt(Int64 小端) + ttlSeconds(Int64 小端) + payload，头 20 字节，替代 JSON 转义包装；读到非 magic 的历史 JSON 记录时回退字符串解码（**无需迁移**）；
4. **缓存 key 追加 `:r2`**：旧条目存的是裸 result 数组，bytes 通道的 JSON 兼容回退会把它当完整响应体返回，必须靠 key 版本隔离；
5. 逐条缓存（aggregated/children，4,638 条）的 codec `decode` 去掉 `trimAscii()` + `rawData()` 两次多余拷贝。

**被否决的方案**：`ctx.send(bytes)` 直接写字节。ignite 的 `Ctx.send(Array<UInt8>)` 不设置 `_responseBody`，而 brotli/gzip 中间件只对 `ctx.responseBody`（String）生效（`/root/.cjpm/git/brotli_middleware/1c4d0eeb…/src/main.cj:66`），走字节直出会让列表响应不再压缩——属业务行为变化，放弃。

### 11.3 效果（`-O2` 生产二进制；串行、每轮清空缓存、交替顺序；服务端 `http_access` 口径）

未压缩（wrk 默认不发 `Accept-Encoding`，响应 1.16MB 裸体）：

| 档位 | 旧（HEAD `8cb37acc`） | 本轮 | 变化 |
| :-- | --: | --: | --: |
| c=1 服务端 avg（2 轮） | 40.29 / 39.76ms | 28.52 / 28.19ms | **−29%** |
| c=1 吞吐 | 24.2 / 24.5 rps | 33.9 / 34.3 rps | **+40%** |
| c=4 服务端 avg（4 轮） | 80.01 / 79.63 / 81.41 / 86.35ms | 68.68 / 69.19 / 68.56 / 69.29ms | **−16%** |
| c=4 吞吐 | 49.2 / 49.2 / 48.2 / 45.3 rps | 57.2 / 56.3 / 57.0 / 56.6 rps | **+18%** |
| c=16 服务端 avg（4 轮） | 174.64 / 141.18 / 124.22 / 154.73ms | 168.83 / 227.47 / 239.29 / 254.98ms | **+50%** |
| c=16 吞吐 | 50.4 / 57.2 / 56.4 / 52.8 rps | 66.9 / 61.1 / 65.0 / 60.8 rps | **+17%** |
| 对照 `?limit=20` c=16（未改动路径） | 6.68 / 6.40 / 6.54 / 7.46ms | 6.88 / 6.88 / 6.83 / 6.55ms | 持平 |

带 brotli（`Accept-Encoding: br`，响应 45,241B，真实客户端）：

| 档位 | 旧 | 本轮 | 变化 |
| :-- | --: | --: | --: |
| c=4 服务端 avg（2 轮） | 96.31 / 102.77ms | 77.41 / 76.95ms | **−23%** |
| c=4 吞吐 | 40.7 / 38.0 rps | 50.3 / 50.7 rps | **+28%** |
| c=16 服务端 avg（2 轮） | 146.87 / 165.60ms | 148.59 / 124.09ms | **−13%** |
| c=16 吞吐 | 50.5 / 53.9 rps | 68.2 / 71.3 rps | **+34%** |

### 11.4 关于「并发延迟变差」的结论：测量假象，不是退化

首轮复测曾出现「c=16 改动后延迟 +70%」的反常数据。严格复测后确认是**测量假象**：

1. **饱和**：未压缩场景下 c=4 已达 56.8 rps，c=16 只有 63.5 rps——4 倍并发只换来 +12% 吞吐，机器已饱和（1.16MB × 60rps ≈ 70MB/s 环回，4 个 wrk 线程还抢同一批 CPU）。饱和区里延迟由负载发生器与本机共同决定；
2. **顺序偏置**：首轮每对都是「新→旧」，已用反向顺序（旧→新）复测，模式一致（c=4：新 69.29ms/566 req，旧 86.35ms/453 req）；
3. **压缩口径**：真实客户端走 brotli（45KB），压缩后 c=16 新版延迟与吞吐**双双更好**，反常消失。

饱和区的量化解释：in-handler 并发 = rps × handler 时长。未压缩 c=16 下新 63.5 × 0.2226 ≈ 14.1、旧 54.2 × 0.1487 ≈ 8.1——新版把省下的 CPU 换成更高吞吐，于是更多请求同时进入 handler，单请求延迟自然上升，但**容量（rps）提升 17%**。

错误/断连不是原因：两版 `Socket is closed` 均约 35 次，`Broken pipe` 新 18–19 次 vs 旧 10–21 次。

### 11.5 正确性验证

- **逐字节对比**（改动后 vs HEAD `8cb37acc` 编出的对照二进制）：`/api/tankoubons` 1,160,068B、`?limit=20` 10,047B、`?limit=20&order=desc` 9,766B、`?limit=500` 251,650B —— 全部 IDENTICAL；冷/热响应 IDENTICAL；
- **压缩行为一致**：两者均 `vary: Accept-Encoding` / `content-encoding: br` / `content-length: 45241`；
- **失效探针** `verify_invalidation.py` 全 PASS（A-1 / D-1 / F / 恢复），日志 `logs/verify-invalidation-bytes.log`；
- **bytes 通道确认生效**：`cache/rocksdb/000004.log` 中有 `CJT1`；逐条缓存仍有 4,649 条 `"ttl_seconds"` JSON 记录（未改，验证兼容回退）；
- `apps/server` 全量 `cjpm test` **53/53 通过**。

### 11.6 口径提醒：探针是 `-O0`，端到端是 `-O2`

`apps/server` 与 `packages/rocksdb_ffi` 的 x86_64 目标都带 `-O2`，但 `.rocksdb-audit/allocprobe` 下的独立探针用 `cjc` 默认选项编译（`-O0`）。同一段 1.16MB 拷贝循环的实测对比：

| | `-O0` | `-O2` |
| :-- | --: | --: |
| 逐元素循环拷贝耗时 | 23.1ms | 0.53ms |
| 切片赋值拷贝耗时 | 相对基线为负（噪声内） | 0.50ms |
| 逐元素循环分配 | 1325KB/次 | 1136KB/次 |
| 切片赋值分配 | — | 1136KB/次 |

即 **`-O0` 探针的绝对耗时会被放大几十倍**（上例约 43×），分配口径也不稳定。因此：

- 11.1 的分配/耗时表只用于比较**拷贝次数的相对差异**，不要当成生产耗时；
- 生产结论一律以 11.3 的 `-O2` 端到端 A/B 为准；
- 顺带确认：`KvTtlBytesCodec.encode` 的逐元素循环在 `-O2` 下与切片赋值**耗时（0.53 vs 0.50ms）与分配（1136 vs 1136KB）均无差异**，无需改写——不要被 `-O0` 探针的 55ms 误导去「优化」它。

### 11.7 未做的项

- 逐条缓存（aggregated/children，4,638 条）**没有**改成 bytes 通道，只去掉了 decode 的两次多余拷贝；
- 未命中路径的 4,638 次逐条 KV 读仍是待优化项（可考虑 `multiGet` 批量）；
- RSS 未作为验收指标：GC 水线导致同配置两次静置测量差 316MB / 245MB，不可靠。
