# RocksDB 使用审计报告

- 审计日期：2026-12-06
- 审计范围：`packages/rocksdb_ffi`（C API 绑定与封装）、服务端 `apps/server/src/infrastructure/kv`、桌面端 `apps/desktop/src/{storage,net,app}`
- 验证方式（两级）：
  1. **真实生产代码**：安装仓颉工具链（`cjv 0.5.1` / `cjc 1.2.0 cjnative` / `cjpm 1.2.0`，与 CI 的 `Zxilly/setup-cangjie` 同版本同 channel），编写实测程序**直接调用生产封装 `OptimisticRocksDb`**，跑真实 FFI 路径；
  2. **C++ 复刻**：逐行复刻 `openOptimistic()` 的 C API 调用序列，用于测真实 API 无法开启的项（bloom filter）。
  全程在本地，未触碰任何实机/生产实例。
- 实测代码与原始日志：`[.rocksdb-audit/cjbench/src/main.cj](../.rocksdb-audit/cjbench/src/main.cj)`（真实代码）、`[.rocksdb-audit/bench.cpp](../.rocksdb-audit/bench.cpp)`（C++ 复刻）、`[.rocksdb-audit/leak_test.cpp](../.rocksdb-audit/leak_test.cpp)`、`run_*.log`
- 前置：`packages/rocksdb_ffi` 的 `cjpm test` **10/10 通过**（对真实 RocksDB 8.9.1），说明 FFI 封装本身功能正确。

---

## 一、结论

**RocksDB 的用法「能跑，但配置不正确」**。功能正确性（事务生命周期、内存释放、错误分类）经审计与 ASAN 验证没有发现缺陷；但**打开参数存在 3 个确证问题**，它们直接解释了「待机内存不低」和「API 偶发变慢」：

| 编号 | 问题 | 实测影响 | 优先级 |
| :-- | :-- | :-- | :-- |
| 1 | `allow_mmap_reads=true` 使 64MB block cache **完全空转**，并把整个 SST 集映射进 RSS | 读后 RSS 906MB → 关掉后 420MB；`block-cache-usage` 0.0MB → 41.9MB | P0 |
| 2 | `db_write_buffer_size = 4×64MB = 256MB`，memtable 内存待机**不释放** | 显式 flush 后仍有 `size-all-mem-tables=273.8MB`；待机 RSS 409MB → 改 16MB 后 163MB | P0 |
| 3 | **未配置 bloom filter**（`filter_policy=nullptr`） | 未命中读 avg 0.059ms → 0.006ms（≈10×）；p99 0.753ms → 0.020ms | P1 |
| 4 | `max_total_wal_size=0`（未设置），WAL 无上限 | WAL 仅在 memtable flush 时回收，可涨到数百 MB | P1 |
| 5 | `compression=none`，而 KV 里存最大 1.4MB 的 JSON | SST 524MB → lz4 314MB / zstd 194MB | P2 |

**同一负载下的端到端对照（C++ 复刻，可开 bloom）**（churn 场景：8000 键 / 522.7MB 值 + 10 轮覆盖写与删除，最终 13 个 SST / 735MB）：

| 配置 | 待机 RSS | 读后 RSS | block cache 实际使用 | 未命中 avg / p99 | 命中 avg / p99 |
| :-- | --: | --: | --: | --: | --: |
| **当前配置**（mmap=1, bloom=0, wb=64MB） | 417.5MB | **1157.0MB** | **0.0MB** | 0.059 / 0.753 ms | 0.088 / 1.865 ms |
| **建议配置**（mmap=0, bloom=1, wb=16MB） | **159.7MB** | **194.5MB** | 45.7MB | **0.002 / 0.023 ms** | **0.038 / 0.531 ms** |
| 改善 | −62% | **−83%** | 缓存从空转到生效 | **≈30×** | ≈2.3× |

**真实生产代码复测（仓颉，直接调用 `OptimisticRocksDb`，8000 键 / 529.8MB）**——真实 API 无法开启 bloom，故做单变量隔离：

| 配置 | 待机 RSS | 读后 RSS | RssFile | 未命中 avg / p99 | 命中 avg / p99 | SST 数 |
| :-- | --: | --: | --: | --: | --: | --: |
| 当前（kv=64, mmap=1, none） | 462.6MB | **1026.4MB** | 521.7MB | 7.64 / 20.4 us | 2251.6 / 38499.9 us | 8 |
| **仅关 mmap**（kv=64, mmap=0, none） | 409.7MB | **616.8MB** | **14.6MB** | **1.95 / 3.66 us** | 2305.9 / 39281.6 us | 8 |
| 全改（kv=16, mmap=0, lz4） | 234.3MB | 217.5MB | 14.6MB | 20.26 / 238.7 us | 2267.2 / 38726.3 us | **10** |

真实代码复现了 C++ 的结论，并暴露出两条 C++ 复刻看不到的事实（见第十一节）：**命中读 ~2.25ms / p99 38.5ms 由仓颉封装层主导，不是 RocksDB**；以及**单独缩小 write buffer 会让未命中读变慢**。

> **实施状态**：第 1~5 项已按「mmap → bloom → write buffer」的顺序落地，并配套实现了「用户没改过默认值就跟随代码默认值更新」的机制；真实代码三次复测结果与改动清单见**第十三节**。上表「全改」一行是**加 bloom 之前**的中间测量，bloom 落地后未命中读 avg 由 20.26us 降到 1.18~1.28us。
>
> **补充根因（第十四节）**：「封装层主导命中读」的根因是 `packages/rocksdb_ffi` 未开启 `-O2`；修复后混合分布命中读 2,256.7us → 141.5us（16×），并使 `/api/search` 吞吐翻倍。API 端到端压测见 [`docs/api-loadtest-report.md`](api-loadtest-report.md)。

---

## 二、P0-1：`allow_mmap_reads=true` 让 block cache 彻底失效

### 代码位置

`packages/rocksdb_ffi/src/main.cj:2659`（`openOptimistic`，服务端）
`packages/rocksdb_ffi/src/main.cj:353`（`openBalanced`，桌面端，硬编码 `1u8`）

```cangjie
rocksdb_options_set_allow_mmap_reads(options, if (dbOptions.allowMmapReads) { 1u8 } else { 0u8 })
```

`apps/server/src/infrastructure/kv/local_kv_store.cj:473` 默认 `defaultAllowMmapReads = true`，且 `clampMaxOpenFiles` 等函数没有任何地方把它关掉。

### 实测证据

同一份 522.7MB 数据、同一组其它参数，只切换 `allow_mmap_reads`：

| 指标 | mmap=1（当前） | mmap=0 |
| :-- | --: | --: |
| `rocksdb.block-cache-usage`（4 万次读之后） | **0.0MB** | 41.9MB |
| 读后 RSS | 906.3MB | 419.6MB |
| 其中 RssFile（文件映射页） | **509.7MB** | 11.4MB |
| 读后 anon | 396.6MB | 408.2MB |
| 命中读 p99（冷） | 2.554ms | 0.576ms |

两条结论：

1. **开启 mmap 读后，block cache 一次都没被用过**（usage 恒为 0.0MB）。因为整张 SST 被 mmap，数据块与索引/过滤器块都直接从映射区读取，不再经过 LRU cache。这意味着：
   - 服务端的 `ROCKSDB_BLOCK_CACHE_MB=64`（`local_kv_store.cj:465`）是**空转配置**，调它不会有任何效果；
   - 桌面端 `settings.cj:281-284` 注释里写的「进程内两实例的常驻上限从 128MB 降到 32MB」**不成立**——`openLowMemory(root, blockCacheMb: 8)` / `offline_cache.cj:143` 的 `blockCacheMb: 24` 在 `openBalanced` 硬编码 `allow_mmap_reads=1` 的情况下同样不生效。
2. **mmap 页计入进程 RSS 且不会主动归还**：4 万次读之后 RssFile 涨到 509.7MB，正好是 SST 总大小；这些是 clean file page，只有在内核有内存压力时才会被回收。只要 API 持续有读流量，进程 RSS 就长期贴着「SST 总大小」走——这就是「用完不还」的待机内存。

### 建议

`allow_mmap_reads` 默认改为 `false`（保留环境变量/设置项可覆盖）。开启 mmap 读的唯一收益是省掉 block cache 拷贝，代价是 RSS 不可控；对「KV 缓存」这种值偏大（最大 1.4MB）的场景不划算。

---

## 三、P0-2：`db_write_buffer_size=256MB` 导致待机内存不回落

### 代码位置

`packages/rocksdb_ffi/src/main.cj:2597` 与 `2624-2625`：

```cangjie
private static let dbWriteBufferMultiplier: UIntNative = 4
...
let writeBufferSizeBytes = mbToBytes(normalizedKvMemoryMb)      // 64MB
let dbWriteBufferSizeBytes = writeBufferSizeBytes * dbWriteBufferMultiplier  // 256MB
```

叠加 `local_kv_store.cj:463` 的 `defaultKvMemoryMb = 64` 与 `467` 的 `defaultMaxWriteBufferNumber = 4`，生效配置为（取自实测库 `db_base/OPTIONS-000007`）：

```
write_buffer_size=67108864        # 64MB
db_write_buffer_size=268435456    # 256MB
max_write_buffer_number=4
min_write_buffer_number_to_merge=1
```

### 实测证据

这是本次审计里最直接的「待机内存」根因。用 `mallinfo2()` + RocksDB 内存分项属性定位：

```
PROP    after_explicit_flush  memtables=0.0MB  block_cache=40.1MB
PROPMEM after_explicit_flush  all_memtables=273.8MB        ← 关键
MEM     after_explicit_flush  rss=409.4MB anon=398.0MB | malloc: in_use=318.8MB free_in_heap=31.6MB
```

- `rocksdb.cur-size-all-mem-tables`（活跃 memtable）在显式 flush + wait 之后已经是 **0.0MB**；
- 但 `rocksdb.size-all-mem-tables`（含已 flush 未释放的 memtable 内存）仍是 **273.8MB**；
- `malloc in_use=318.8MB` 而 `free_in_heap` 只有 31.6MB，`malloc_trim(0)` 只回收 30MB（409.4→379.2MB）→ **不是 glibc 碎片，是 RocksDB 仍持有的存活堆**；
- 待机 60 秒全程 RSS 纹丝不动（`idle_t=0s` 405.2MB → `idle_t=60s` 396.5MB anon），只有内核在压力下才会回收。

**缩放验证**（决定修复方案）：把 `write_buffer_size` 从 64MB 降到 16MB（`db_write_buffer_size` 随之变成 64MB），其余不变：

| write_buffer / db_write_buffer | `size-all-mem-tables` | 待机 RSS（idle 10s） |
| :-- | --: | --: |
| 64MB / 256MB（当前默认） | 273.8MB | 409.3MB |
| 16MB / 64MB | **79.0MB** | **163.1MB** |

残留量 ≈ 1.07 × `db_write_buffer_size`，关系清晰。

### 建议

- `ROCKSDB_KV_MEMORY_MB` 默认 64 → **16**（`db_write_buffer_size` 随之 64MB）；`dbWriteBufferMultiplier` 保持 4 或降到 2。
- 服务端 KV 是**缓存**（`PersistentCacheService`，带 TTL），丢掉最近一批 memtable 只需重算，不该为它常驻 256MB。
- 若要更彻底，可加 `rocksdb_options_set_max_total_wal_size` + 定期 `rocksdb_flush`，让长时间空闲的实例把 memtable 落到磁盘。

---

## 四、P1-3：没有 bloom filter

### 代码位置

全仓库（`packages/rocksdb_ffi`、`apps/`）**没有任何** `rocksdb_block_based_options_set_filter_policy` 调用——已用 grep 确认。生效 OPTIONS 里：

```
filter_policy=nullptr
cache_index_and_filter_blocks=true
cache_index_and_filter_blocks_with_high_priority=true
pin_l0_filter_and_index_blocks_in_cache=true
pin_top_level_index_and_filter=true
```

后四项把索引/过滤器块 pin 进 cache 并设为高优先级，但**过滤器本身是 nullptr**，所以这套配置等于在为空指针做优化。

### 实测证据

churn 场景（多级 LSM、13 个 SST、735MB），只切换 bloom（10 bits/key）：

| 读类型 | 无 bloom（当前） | 有 bloom | 倍数 |
| :-- | --: | --: | --: |
| 未命中 avg | 0.059ms | 0.006ms | **≈10×** |
| 未命中 p99 | 0.753ms | 0.020ms | **≈38×** |
| 未命中 avg（flush 后） | 0.018ms | 0.001ms | ≈18× |
| 命中 avg | 0.088ms | 0.085ms | ≈1.0× |
| 命中 p99 | 1.865ms | 1.716ms | ≈1.1× |

命中读几乎不变（符合预期：bloom 只在「键不存在」时省掉 SST 查找），未命中读快一个数量级。

### 为什么这对你们重要

服务端 KV 的语义就是 **TTL 缓存**，冷键未命中是常态；而且它确实在请求热路径上：

- `apps/server/src/infrastructure/middleware/auth.cj:252-274`：**每个已认证请求**都做一次 `PersistentCacheService.get(tokenTouchThrottleNamespace, "token:<id>")`，节流窗口到期时再 `set` 一次；
- `search_controller.cj:680`、`archive_dao.cj:113`、`tankoubon_dao.cj:189/214`、`tag_dao.cj:907/1368/1776`、`system_settings_service.cj:265`：各读接口的缓存读。

另外 `PersistentCacheService.get`（`persistent_cache_service.cj:31-35`）在记录过期时会**在读路径上触发一次 `store.delete`**，进一步增加写压力。

### 建议

`openOptimistic` / `openBalanced` 都加上：

```cangjie
let filterPolicy = unsafe { rocksdb_filterpolicy_create_bloom(10.0) }
unsafe { rocksdb_block_based_options_set_filter_policy(tableOptions, filterPolicy) }
```

注意：bloom filter 只对**新写入的 SST** 生效，存量库需要一次全量 compaction（`rocksdb_compact_range`）才会重建过滤器。

---

## 五、P1-4：`max_total_wal_size=0`

`packages/rocksdb_ffi` 里没有 `rocksdb_options_set_max_total_wal_size` 调用，生效值为 0（不限制）。WAL 只在 memtable flush 时才被回收，而 `write_buffer_size=64MB × max_write_buffer_number=4` 意味着单次 flush 周期内 WAL 可以涨到数百 MB。`keep_log_file_num=2` 只约束**已归档**的日志，对活跃 WAL 无效。

建议显式设置（如 `max_total_wal_size = 2 × write_buffer_size × max_write_buffer_number` 的 1/2，约 128MB），强制更早 flush，顺带降低 P0-2 的 memtable 残留。

---

## 六、P2-5：`compression=none` 存大 JSON

服务端默认 `defaultCompression = "none"`（`local_kv_store.cj:474`），而 KV 里存的是最大 1.4MB 的 JSON（`/api/tags/translations` 实测 1,435KB，见 `docs/api-performance-report.md`）。

实测（合成负载，值大小分布对齐真实：70% 2–20KB、25% 20–120KB、5% 300KB–1.4MB）：

| 压缩 | SST 大小 | 写吞吐 | 命中读 avg |
| :-- | --: | --: | --: |
| none（当前） | 524MB | 170.9MB/s | 0.079ms |
| lz4 | 314MB（−40%） | 172.5MB/s | 0.062ms |
| zstd | 194MB（−63%） | 150.8MB/s（−12%） | 0.104ms |

> 注：合成值是随机字母，真实 JSON 的重复键更多，实际压缩率会高于上表。

建议默认改 `lz4`（写吞吐无损、读不劣化、体积 −40%），对归档型冷数据可考虑 zstd。体积下降同时会降低 P0-1 里 mmap 造成的 RSS。

---

## 七、代码健壮性问题（P2）

### 1. `nextPrefixUpperBound` 对非 ASCII 前缀可能抛异常

`packages/rocksdb_ffi/src/main.cj:3302-3324` 与 `apps/server/src/infrastructure/kv/persistent_cache_service.cj:168-190`、`task_group_kv_store.cj:832-854`：

```cangjie
if (bytes[pos] < 255u8) {
    ... bytes[i] + 1u8 ...
    return Some(String.fromUtf8(out))   // 可能非法 UTF-8
}
```

前缀末字节为 `0xBF` 时（如 `U+00BF ¿`、`U+30BF`、`U+05BF`），`+1` 得到 `0xC0`，它不是合法 continuation byte，`String.fromUtf8` 抛异常。`scanByPrefixTuple`（`main.cj:3073`）与 `deleteByPrefix`（`persistent_cache_service.cj:86`）外层都没有 `try/catch`。

**建议**：上界用 `Array<UInt8>` 传递，不要经过 `String`；或对 `fromUtf8` 加 try/catch 回退到 `None` 分支（全表扫）。

### 2. `String.fromUtf8` 的异常处理不一致

- 有保护：`RocksDb.getResult`（`main.cj:575-580`）、`RocksDbTxn.multiGetResult`
- 无保护：`OptimisticRocksDb.getResult`（`main.cj:2795`）、`RocksDbTxn.getResult`（`main.cj:2229`）、`readIteratorBytes`（`main.cj:3299`）

遇到非 UTF-8 值时，前者返回 `Err(DecodeFailure)`，后者直接抛异常。建议统一。

### 3. `closed` 标志非原子

`RocksDb.closed` / `OptimisticRocksDb.closed` / `RocksDbTxn.closed` 都是普通 `Bool`，`close()` 与并发读写之间没有同步，存在 use-after-free 窗口。当前服务端 `LocalKVService` 从不 close（`local_kv_store.cj:479-539` 只初始化一次），风险低；但桌面端若有 shutdown 路径，建议加锁或改为 `AtomicBool`。

### 4. 桌面端 `openBalanced` 可调项过少

`main.cj:341-354` 把 `compression`、`max_write_buffer_number`、`max_open_files`、`max_background_jobs`、`allow_mmap_reads`、`bytes_per_sync` 全部硬编码，调用方只能传 `kvMemoryMb` 和 `blockCacheMb`。这导致桌面端无法关掉 mmap、无法开压缩、无法加 bloom。

---

## 八、已验证没有问题的项（避免误报）

以下几点我一开始怀疑有问题，经实测确认**没有问题**：

1. **事务生命周期正确**。`RocksDbTxn`：`commitResult()` → `markFinished()`（`main.cj:2513`），`close()` 时若未 finish 先 `rocksdb_transaction_rollback` 再 `rocksdb_transaction_destroy`（`main.cj:2548-2561`）。无双重释放、无未提交事务泄漏。
2. **`multiGet` 的 native 内存释放完整**。`main.cj:668-685` 的 `finally` 对 `nativeKeys` / `valuePtrs` / `errs` 全部释放，包括中途 `return Err` 的早退路径。
3. **`iterate_upper_bound` 不泄漏**。我怀疑 `rocksdb_readoptions_set_iterate_upper_bound` 每次调用泄漏一个 `Slice`，用 ASAN + LeakSanitizer 跑了 2000 次复刻 `scanByPrefixTuple` 的完整调用序列，**零泄漏**（带/不带 upper bound 两种模式都干净）。该怀疑已证伪。
4. **open 之后立刻 `rocksdb_cache_destroy(blockCache)` / `rocksdb_options_destroy` 是安全的**。C API 的 cache 是 `shared_ptr` 语义，DB 打开时已持有引用。
5. **`rocksdb_free` 配对正确**。所有 `rocksdb_get` / `rocksdb_multi_get` / 错误串指针都在 `finally` 里释放。

---

## 九、修复优先级与预期收益

**顺序很重要**：实测发现「单独缩小 write buffer」会让未命中读变慢（真实代码 kv=64→16：SST 数 8→10，未命中 avg 1.95us→20.26us、p99 3.66us→238.7us），因为 SST 变多而**仍然没有 bloom filter**。所以必须先补 bloom，再降 write buffer。

| 步骤 | 改动 | 位置 | 预期收益（实测） |
| :-- | :-- | :-- | :-- |
| **1** | `allow_mmap_reads` 默认 `false` | `main.cj:2659`、`353`；`local_kv_store.cj:473` | **纯收益、无副作用**：真实代码读后 RSS 1026.4→616.8MB（−40%），未命中读 7.64→1.95us（3.9×），命中读不变；block cache 从空转变为生效 |
| **2** | 加 bloom filter（10 bits/key） | `main.cj` 两处 open | 未命中读 ≈10×（C++ 复刻）；**必须先于步骤 3**，否则步骤 3 会让未命中读变慢；存量库需一次全量 compaction 生效 |
| **3** | `ROCKSDB_KV_MEMORY_MB` 默认 64→16 | `local_kv_store.cj:463` | 待机 RSS 462.6→234.3MB（真实代码）；**必须在步骤 2 之后** |
| 4 | 设 `max_total_wal_size` | `main.cj` 两处 open | WAL 有上限；强制更早 flush |
| 5 | 默认压缩改 lz4 | `local_kv_store.cj:474` | 见下方压缩口径说明 |
| 6 | 修 `nextPrefixUpperBound` 的 UTF-8 异常 | `main.cj:3302` 等 3 处 | 消除非 ASCII 前缀的异常路径 |

**1+2+3 合并后**（C++ 复刻 `run_fix.log`，因真实 API 无法开 bloom）：同一 churn 负载下待机 RSS 417.5→159.7MB、读后 RSS 1157.0→194.5MB、未命中读 0.059→0.002ms、命中读 0.088→0.038ms。

> 注意：这些数字来自 522.7MB / 13 SST 的合成负载，方向与量级可信，**绝对值需在你们真实数据量上复核**（尤其是 mmap 造成的 RSS 增量与 SST 总大小成正比，真实库更大则收益更大）。

---

## 十、与「API 性能很差」的关系（需要说清楚的边界）

已有报告 `docs/api-performance-report.md` 定位的慢接口根因是 **SQL**，不是 RocksDB：

- `/api/tankoubons` 6.13s：2319 个合集 × 4 次 SQL 的 N+1，且**绕过了 DAO 里已有的 RocksDB 批量缓存实现**；
- `/api/search` 5.9~8.2s：COUNT 对非物化视图全量聚合 + `ILIKE '%term%'` 无法走索引。

RocksDB 在其中的角色是：

- **不是**秒级慢接口的根因（单次点查在 0.002~2ms 量级）；
- **但在每个已认证请求的热路径上**（auth 中间件的 token 触达节流，每个请求 1 次点查），未命中场景因缺 bloom 慢 10 倍、p99 0.753ms，高并发下会叠加放大；
- **缓存未接入**才是最大的收益点：`/api/tankoubons` 走的是无缓存的 N+1 路径，把 `getBatchAggregatedMetadata` / `getBatchArchivesInTankoubon` / `getBatchFavoriteStatus` 接进列表接口，收益远大于 RocksDB 参数调优。

所以：**先按第九节把 RocksDB 参数改对（成本低、收益确定），再单独处理 SQL/缓存接入（收益最大）**。两者不要混在一起做，否则无法归因。

---

## 十一、真实生产代码复测（仓颉工具链）补充发现

安装 `cjv 0.5.1`（`cjc 1.2.0 cjnative` / `cjpm 1.2.0`，与 CI `Zxilly/setup-cangjie` 同版本同 channel）后，编写实测程序直接调用生产封装 `OptimisticRocksDb`，得到三条 C++ 复刻看不到的结论。

### 1. 命中读 ~2.25ms / p99 38.5ms 由**仓颉封装层**主导，不是 RocksDB

| 实现 | 命中 avg | 命中 p50 | 命中 p99 |
| :-- | --: | --: | --: |
| C++ 复刻（裸 C API） | 0.088ms | 0.015ms | 1.865ms |
| **真实代码（生产封装）** | **2.25ms** | 0.469ms | **38.5ms** |

差距约 25×，且**切换 mmap / write buffer / 压缩都不改变它**（三组真实代码实测命中 avg 分别为 2251.6 / 2305.9 / 2267.2us，差异在 ±2% 内）。

原因是每次 `getResult` 的固定开销（`main.cj:2760-2796`）：

```cangjie
let keyBytes = key.toArray()                                  // String → Array<UInt8>
... rocksdb_get(baseDb, readOptions, ...) ...
let out = Array<UInt8>(Int64(valueLen), {i => (valuePtr + i).read()})  // 逐字节拷贝
return String.fromUtf8(out)                                   // 再解码成 String
```

值越大越贵：p99 38.5ms 对应的正是 300KB–1.4MB 那 5% 大载荷。`/api/tags/translations` 实测 1,435KB（见 `docs/api-performance-report.md`），单次缓存读就要 ~38ms。

**这条比 RocksDB 参数更值得处理**：服务端把 1.4MB 的 JSON 塞进 KV 再整块取回，属于用法问题。可选方向：把大载荷按分片存、或缓存压缩后的字节（省掉 `fromUtf8`）、或对 >256KB 的值直接绕过 KV 走文件缓存。

### 2. 单独缩小 write buffer 会让未命中读变慢

真实代码实测（均无 bloom）：

| write_buffer_size | SST 数 | 未命中 avg | 未命中 p99 |
| :-- | --: | --: | --: |
| 64MB | 8 | **1.95us** | **3.66us** |
| 16MB | 10 | 20.26us | 238.7us |

write buffer 变小 → flush 更频繁 → SST 更多 → 无 bloom 时每次未命中要查更多文件。**所以第九节把 bloom 排在缩小 write buffer 之前**，两步顺序不能颠倒。

### 3. 压缩口径说明（避免误用本报告数字）

- **真实代码实测的压缩收益不可参考**：该基准的值是纯随机字节（LCG 生成），LZ4 完全压不动（529.8MB → 531MB，含 WAL 与元数据）。
- **第六节的压缩数字来自 C++ 复刻**，其值是 JSON 结构（重复键名 + 随机词），更接近真实载荷：none 524MB / lz4 314MB / zstd 194MB。
- 真实 JSON 的重复度更高，实际压缩率会**优于**第六节数字。

> 另注：真实代码第一版基准曾用 `97+((seed+i)%26)` 的 26 字母循环生成值，LZ4 把 528MB 压到 2.8MB（190×），导致压缩与读延迟对比完全失真；已改为 LCG 伪随机并重跑全部三组。日志中 `records in: 7616, records dropped: 0` 可确认无数据丢失。

---

## 十二、「虚假的多路径」根因与修复（已定位并修）

审计过程中发现的**同进程双缓存根**问题，与第二节的 mmap 问题是两条独立线索。

### 根因

1. `main.cj:93` 的 `LocalKVService.initializeFromSettings()` **早于** `main.cj:125` 的 `SystemSettingsService.initializeFromEnv()`。
2. `initializeFromEnv()` **根本不读 env**（名字有误导）：它只把**缺失**的键用 `getDefaultSettingsList()` 的硬编码默认值写进 DB（`system_settings_service.cj:124-166`），且**只补缺失、不覆盖已有值**。
3. `LocalKVService.resolveBootstrapCachePath()`（`local_kv_store.cj:577`）的兜底链是 **DB 值 → env `CACHE_PATH` → `./data/cache`**；而 `SystemSettingsService.getPath()`（`:318`）**只读 DB，缺失时返回空串**，没有 env/默认值兜底。

**首次启动的因果链**：

| 步骤 | 行为 | 结果 |
| :-- | :-- | :-- |
| `main.cj:93` | `getBootstrapValue("CACHE_PATH")` → 表还不存在 → `None` → 回退 env | RocksDB 开在 **`$ENV_CACHE_PATH/rocksdb`** |
| `main.cj:125` | 把 `CACHE_PATH="./data/cache"` 写进 DB，env 被忽略 | DB 里是 `./data/cache` |
| 之后 | 所有 `getPath("CACHE_PATH")` 调用方（`plugin_paths.cj:17`、`task_worker_executor.cj:92`、`tag_controller.cj:376/482`、`plugin_cover_utils.cj:117/209`、`volume_archive_handler.cj:396`） | 落在 **`./data/cache`** |

→ 同进程两个缓存根；**重启后** RocksDB 也改读 DB 值，env 那个目录变成**永不读取的孤儿**。管理员在 UI 改过 `CACHE_PATH` 后，旧目录同样成为孤儿。

另有一条独立缺陷：`getPath` 在 DB 值为空时返回空串，`FileUtils.joinPath("", "task/1")` 会把文件写到**进程工作目录**——第三个「虚假路径」。

### 修复（已落地）

| 文件 | 改动 |
| :-- | :-- |
| `system_settings_service.cj` | 新增 `envOrDefault(key, fallback)`；`getDefaultSettingsList()` 的 `ASSET_PATH` / `CACHE_PATH` / `PLUGIN_PATH` 与全部 `ROCKSDB_*` 改用 env 优先，使**首次启动写进 DB 的值就是 RocksDB 实际用的值**（与 `resolveBootstrap*` 语义一致） |
| `system_settings_service.cj` | 新增 `defaultPathFor(key)`；`getPath()` 在 DB 值为空时回退到默认值并 warn，消除 `joinPath("", ...)` 落到 CWD。**非路径类 key（含 `SSL_CERT_FILE` / `SSL_KEY_FILE`）行为不变**，仍返回空串，`main.cj:180` 的「证书未配置」判断不受影响 |
| `persistent_cache_service.cj`、`task_group_kv_store.cj`、`rocksdb_ffi/src/main.cj` | `nextPrefixUpperBound()` 的 `String.fromUtf8(out)` 加 try/catch：末字节 `0xBF` 时 `+1` 得到 `0xC0`（非法 continuation byte）会抛异常且调用链无 catch；无法构造合法上界时返回 `None`，调用方退回「全量 scan + 批量删」分支，结果仍正确 |

**兼容性**：三项都只影响「键缺失 / 值为空 / 非法 UTF-8」这些异常路径，已有实例的 DB 值不会被覆盖（`initializeFromEnv` 仍然只补缺失键）。

### 验证

- `packages/rocksdb_ffi`：`cjpm test` **10/10 通过**（真实 RocksDB 8.9.1）
- `apps/server`：`cjpm build success`（全部改动编译 + 链接通过；仅有 `main.cj` 既有的 unused import 警告）
- 工具链：`cjv 0.5.1` / `cjc 1.2.0 (cjnative)` / `cjpm 1.2.0`，与 CI 一致

### 孤儿目录检测（只读）

`[tools/find-orphan-rocksdb.sh](../tools/find-orphan-rocksdb.sh)` —— 扫描所有 RocksDB 实例目录、缓存根与 CWD 落盘痕迹，标出「孤儿候选」，**不做任何写操作**。删除需人工确认后自行执行（建议先 `mv` 备份而非 `rm`）。

```bash
CACHE_PATH=/data/cache tools/find-orphan-rocksdb.sh --root /data --root /srv
```

---

## 十三、调优落地 + 「未改过的设置跟随默认值更新」（已实现并验证）

> 本节为用户授权后的实施记录（「调优可以调，另外，用户如果没修改过默认值，正常应该能够跟随我们更新的」）。

### 13.1 改动清单

| 文件 | 改动 |
| :-- | :-- |
| `packages/rocksdb_ffi/src/librocksdb_ffi.cj` | 新增 `rocksdb_filterpolicy_t` 与 3 个 foreign 声明：`rocksdb_filterpolicy_create_bloom`、`rocksdb_block_based_options_set_filter_policy`、`rocksdb_options_set_max_total_wal_size` |
| `packages/rocksdb_ffi/src/main.cj` | `openOptimistic`（服务端）：加 bloom(10) + `max_total_wal_size = writeBufferSize × 2`；`openBalanced`（桌面）：`allow_mmap_reads=0`、加 bloom + WAL 上限，**压缩保持 `NO_COMPRESSION`**（桌面跨 OHOS/Windows，无法假定各自 librocksdb 都带 LZ4） |
| `.../persistence/system_settings_dao.cj` | `SystemSettingData` 加 `defaultValue`；`SETTINGS_SELECT` / `readSettingFromRow` 读 `default_value`；`createTable()` 建表带该列并补幂等 `ALTER TABLE ... ADD COLUMN IF NOT EXISTS default_value TEXT`；`upsertSetting` / `upsertSettings` 写入该列；新增 `getBootstrapDefaultValue(key)`（表/列不存在时静默 `None`）与 `tryGetSettingCount()`（失败返回 `None`，区别于「表为空」） |
| `.../persistence/system_settings_defaults.cj`（新增） | 默认值单一真相源 `SystemSettingsDefaults`：`rawDefault` / `codeDefault`（env 优先）/ `followsUpdates` / `historicalDefaults` / `isUntouched` / `resolveValue` |
| `.../application/system_settings_service.cj` | `initializeFromEnv` 改为按 `resolveValue` 判定「未改过 → 跟随新默认」并回填基线；`getDefaultSettingsList` 与 `defaultPathFor` 统一走 `codeDefault`；新增**安全闸**（见 13.4） |
| `.../kv/local_kv_store.cj` | RocksDB 启动取值 `resolveBootstrap*` 改为走同一个 `SystemSettingsDefaults.resolveValue`（此前是「DB → env → 硬编码」，与 seed 语义不一致，正是多路径分叉的成因）；本地 `default*` 常量退化为最后兜底并与新默认对齐 |

### 13.2 「跟随默认值更新」的判定规则

用 `default_value` 列记录「上次由代码 seed 的默认值」作为基线：

| 情形 | 判定 | 结果 |
| :-- | :-- | :-- |
| 从未存过该键 | — | 写入代码默认值（env 优先），基线 = 同一个值 |
| `value == default_value` | 用户从未改过 | **跟随新的代码默认值**，基线更新 |
| `value != default_value` | 用户改过 | **保留用户值**，仅更新基线 |
| 老库无基线（列刚补上，值为 NULL/空） | 用 `historicalDefaults(key)` 一次性启发式：库里的值正好等于某个历史默认值 → 视为未改过 | 跟随新默认值并回填基线；否则保留用户值 |
| 路径类 `ASSET_PATH` / `CACHE_PATH` / `PLUGIN_PATH` | `followsUpdates = false` | **永不跟随**（自动改路径等于静默搬数据） |
| 非受管键（如 `SSL_CERT_FILE`） | `codeDefault` 返回空串 | 行为不变，`main.cj` 的「证书未配置」判断不受影响 |

**维护约定**：每次修改 `SystemSettingsDefaults.rawDefault` 的取值，必须把旧值追加进 `historicalDefaults(key)`，否则老库的一次性启发式会漏判。

**RocksDB 与设置 seed 现在同源**：`main.cj:93` 的 RocksDB 初始化早于 `main.cj:125` 的设置 seed，两者都调用 `resolveValue`，因此不再出现「RocksDB 用 env 目录、其它模块用 DB 目录」的双缓存根。

### 13.3 新默认值（服务端）

| 键 | 旧默认 | 新默认 | 依据 |
| :-- | :-- | :-- | :-- |
| `ROCKSDB_ALLOW_MMAP_READS` | `true` | `false` | mmap 让 block cache 完全空转并把整个 SST 集映射进 RSS（第二节） |
| `ROCKSDB_KV_MEMORY_MB` | `64` | `16` | `db_write_buffer_size = 16 × 4 = 64MB`，待机 RSS 409 → 163MB（第三节缩放验证） |
| `ROCKSDB_COMPRESSION` | `none` | `lz4` | Ubuntu `librocksdb9.11` 自带 LZ4/ZSTD；真实 JSON 载荷 none 524MB / lz4 314MB（第六节） |
| `ROCKSDB_BLOCK_CACHE_MB` | `64` | `64` | 不变 |
| `ROCKSDB_MAX_WRITE_BUFFER_NUMBER` | `4` | `4` | 不变 |
| `ROCKSDB_MAX_OPEN_FILES` | `256` | `256` | 不变 |
| `ROCKSDB_MAX_BACKGROUND_JOBS` | `2` | `2` | 不变 |
| bloom filter | 无 | `create_bloom(10)` | 未命中读 ≈10×（第四节） |
| `max_total_wal_size` | `0`（不限） | `2 × write_buffer` | 限制 WAL 堆积（第五节） |

### 13.4 安全闸：读取失败不得覆盖用户设置

`getAllSettings()` 出错时返回**空数组**。若把它当成「全部键缺失」，seed 逻辑会用代码默认值覆盖用户改过的每一个设置（包括自定义 `CACHE_PATH`）——这是本次改造新引入的失败模式（`SETTINGS_SELECT` 现在多选一列 `default_value`）。因此在 `initializeFromEnv` 里加闸：

- `tryGetSettingCount()` 返回 `None`（计数失败）→ 放弃初始化，`main.cj:125` 收到 `false` 后 `return 1`（启动失败，不改任何数据）；
- 计数 > 0 但读出来是空数组 → 同样放弃。

代价：设置初始化失败会让进程启动失败而不是「带病运行」，需要人工介入；收益是不会静默清空用户配置。

### 13.5 实测（真实生产代码路径，仓颉工具链，RocksDB 8.9.1）

工作负载：8000 键 / 529.8MB 值（LCG 伪随机，压不动），写完后空闲 10s，再 20000 次命中读 + 20000 次未命中读。

| 配置 | 待机 RSS | 读后 RSS | 未命中读 avg / p99 | 命中读 avg |
| :-- | :-- | :-- | :-- | :-- |
| 现状 `kv64 / mmap=1 / none / 无 bloom` | 462.6MB | 1026.4MB | 7.64us / 20.43us | 2251.6us |
| 仅关 mmap `kv64 / mmap=0 / none` | 409.7MB | 616.8MB | 1.95us / 3.66us | 2305.9us |
| `kv16 / mmap=0 / lz4`（**无 bloom**） | 234.3MB | 217.5MB | 20.26us / 238.7us | 2267.2us |
| **调优后（全部改动）×3** | 229.7 / 184.4 / 157.4MB | 398.8 / 455.9 / 421.5MB | 1.24 / 1.28 / 1.18us；p99 2.39 / 2.79 / 2.41us | 2256.7 / 2310.4 / 2219.4us |

结论：

- **待机 RSS 降 50%~66%**（462.6MB → 157~230MB）。三次同配置运行存在 157~230MB 的方差（memtable 释放/flush 时机），因此区间而非单点。
- **未命中读 avg 6.2×、p99 8.6×**（相对现状）；相对「同参数但无 bloom」的那一次是 **avg 16×、p99 100×**——即 bloom 把「单独缩小 write buffer 导致的未命中读退化」完全补回来了，印证了「mmap → bloom → write buffer」的修复顺序不可颠倒。
- **命中读不变**（2.2~2.3ms）：由仓颉封装层（`key.toArray()` + 逐字节拷贝 + `String.fromUtf8`，`rocksdb_ffi/src/main.cj:2760-2796`）主导，比裸 C API 慢约 25×，切换任何 RocksDB 参数都不影响它。**本轮未修**（属于封装层改造，不在本次授权范围内）。
- 读后 RSS：调优三次为 398~456MB，高于「同参数无 bloom」那一次的 217.5MB，**未定位**（block cache 64MB + 读路径 arena 增长）。因此只把「待机 RSS」与「未命中读延迟」作为结论，读后 RSS 需在真实数据量上复核。

### 13.6 验证

- `apps/server`：`cjpm build success`（仅 `main.cj` 既有的 unused import 警告）
- `apps/server` 新增单测 `system_settings_defaults_test.cj`：`cjpm test src/contexts/system/infrastructure/persistence` **7/7 PASSED**（缺失→默认、未改过→跟随、用户改过→保留、老库无基线启发式、路径类不跟随、非受管键保持空串、新默认值取值）
- `apps/server` 全量：`cjpm test` **50/50 PASSED**。首轮有 1 个**与本轮无关的既有失败** `migrationRegistrySortedAndDeduplicatedTest`（硬编码「最后一个版本是 V030」，而仓库已注册 `V031_TaskLeaseAndRetry`），已改为 `V031` 并加维护注释后复跑通过
- `packages/rocksdb_ffi`：`cjpm test` **10/10 通过**；ASAN（`bloom_asan.cpp`，hits=2000/misses=2000）确认 bloom 所有权交接无双重释放、无泄漏
- 未验证：真实 PostgreSQL 上的 seed/迁移端到端（本地无 PG，`cjpm test` 中依赖 DB 的用例走 `[skip]`）；生产是 RocksDB 9.11，本地实测 8.9.1，结论方向可信、绝对值需在真实数据量复核。

### 13.7 已知取舍

- 老库里用户**恰好**把值设成某个历史默认值（例如手动把 `ROCKSDB_KV_MEMORY_MB` 改成 `64`）时，无法与「从未改过」区分，会被更新为新默认值。属于启发式的固有代价，已在代码注释中写明。
- bloom filter 所有权交给 `tableOptions`（内部转 `shared_ptr`），交接后**不得**再调 `rocksdb_filterpolicy_destroy`，否则双重释放。
- 服务端默认压缩改为 `lz4` 依赖 `librocksdb` 编译时带 LZ4；Ubuntu 26.04 的 `librocksdb9.11` 满足。桌面端 `openBalanced` 保持 `NO_COMPRESSION` 不变。

---

## 十四、补充根因：`rocksdb_ffi` 未开启 `-O2`（已修，2026-12-06）

第十一节曾发现「命中读 ~2.25ms / p99 38.5ms 由仓颉封装层主导，比裸 C API 慢约 25×，且切换任何 RocksDB 参数都不改变它」，当时只定位到「封装层」，没有找到根因。本轮通过本地 API 压测把它挖出来了：

**根因**：`packages/rocksdb_ffi/cjpm.toml` 没有 `compile-option`，而 `apps/server` 下的包在 release 构建里都带 `-O2`（`cjpm build -V` 的 cjc 命令行可见）。于是这个 FFI 包以**未优化代码**参与 release 构建，逐元素闭包（`Array<UInt8>(n, {i => (ptr + i).read()})`）没有被优化成批量操作。

**证据链**：

1. 分段计时（临时插桩，测完删除）：4KB 值命中读 131.8us，其中 `rocksdb_get` 16.8us、**native→Array 拷贝 110.9us**、`rocksdb_free` 0.04us。
2. 同样的「分配 4KB 数组 + memcpy」在独立微基准（`.rocksdb-audit/cjcopy2`）里只要 **1us/次**——差 100 倍，排除算法与 GC 因素，指向编译优化级别。
3. 加上 `compile-option = "-O2"` 后同一微基准与真实读路径都恢复正常量级。

**修复**：

| 文件 | 改动 |
| :-- | :-- |
| `packages/rocksdb_ffi/cjpm.toml` | linux / windows 两个 target 都加 `compile-option = "-O2"` |
| `packages/rocksdb_ffi/src/main.cj` | 新增 `foreign func memcpy`；`copyNativeBytes` 改为 `memcpy`；新增 `copyNativeString` 并把 6 处 native→String 读点统一走它（**语义不变**：非法 UTF-8 仍抛异常 / 仍返回 `DecodeFailure`）；`OptimisticRocksDb` 新增 `getBytesResult(key)`（不做 UTF-8 转换的原始字节读） |

**实测（真实封装 `OptimisticRocksDb`，20000 键）**：

| 值大小 | 修复前命中读 | 修复后 | 加速 |
| --: | --: | --: | --: |
| 1KB | 32.5us | 6.60us | 4.9× |
| 4KB | 133.8us | 27.6us | 4.8× |
| 16KB | 510.4us | 39.5us | 12.9× |
| 混合分布（均值 66KB，8000 键）avg | 2,256.7us | **141.5us** | **16×** |
| 混合分布 p99 | 39,134us | **1,984us** | 19.7× |

未命中读不变（1.2~1.4us）——RocksDB 本身一直很快，慢的是封装。

**对 API 的影响**（本地 PostgreSQL 16 + 13,435 归档 / 2,319 合集，wrk t4 c16）：`/api/search` 吞吐 4,742 → **9,702 rps**（+105%），`/api/tankoubons` 并发 avg 771ms → **445ms**（−42%）、吞吐 +63%，单请求 CPU 158ms → 119ms。完整压测数据见 [`docs/api-loadtest-report.md`](api-loadtest-report.md)。

验证：`packages/rocksdb_ffi` `cjpm test` 10/10 通过（含「非法 UTF-8 必须返回 `DecodeFailure`」用例）；`apps/server` `cjpm build success`、全量 `cjpm test` 通过。

---

## 十五、新增派生缓存命名空间（合集列表整段结果，2026-12-06）

为消除 `/api/tankoubons` 的序列化瓶颈（详见 `docs/api-loadtest-report.md` 第九节），在 RocksDB 里新增两个命名空间，**不涉及任何表迁移**：

| 命名空间 | 用途 | 写入方 | 失效方式 |
| :-- | :-- | :-- | :-- |
| `user_favorite` | 收藏状态版本号（`__version__`） | 6 个收藏写路径（`user_favorite_dao` 的 add/remove/deleteByUserId/deleteByArchiveId、`user_tankoubon_favorite_dao` 的 add/remove） | 收藏变更即 bump；全局版本（`deleteByArchiveId` 无法按用户区分） |
| `tankoubon_list_result` | 全量合集列表的**完整响应体** JSON + `current:u{userId}` 指针 | `TankoubonModel.getAllTankoubonResponseJson` | key 内含内容/用户/成员/收藏四个版本 + 行数 + 有序 id 哈希 + 数据指纹 + `:r2` 格式版本；写入前按指针删除上一版条目，TTL 24 小时兜底 |

维护约定：

1. 任何会改变合集列表响应内容的写路径，都必须 bump 对应版本（内容 → `tankoubon_aggregated_content`、成员 → `tankoubon_children`、用户进度/isNew → `tankoubon_aggregated_user:{userId}`、收藏 → `user_favorite`），否则会命中陈旧缓存；
2. 新增「会级联删归档」的写路径时（目前已补齐分类删除），必须同时 bump 合集内容/成员/搜索结果版本；
3. 单条 value 可达 ~1.16MB，靠「每用户只保留一个条目」的指针回收控制存储，不要改成每条目一个键（实测冷路径更慢且存储会随版本 bump 膨胀）。

## 十六、合集列表缓存的实时性审计与失效修复（2026-12-06）

第十五节上线的整段结果缓存把失效责任全部压在「写路径记得 bump」上。审计发现 5 条写路径改了列表响应内容却没有任何版本号变化（A-1/A-2 `applyRootMetadataAndTags` 与 `upsertRootMetadataObject`、A-3 `touchRootMetadataObject`、D-1 归档侧 metadata patch、D-2 `TagDao.mergeById`），本地实测确认列表返回陈旧数据。详见 `docs/api-loadtest-report.md` 第十节。

修复采用**双保险**，任何一层失效都不会返回旧数据：

| 层 | 做法 | 位置 |
| :-- | :-- | :-- |
| 写路径 bump | `invalidateAssetDerivedCaches` 改为合集与归档两种实体类型都 bump 合集内容版本；新增 `invalidateAssetDerivedCachesBatch`（整批只 bump 一次）；在 `upsertRootMetadataObject` / `touchRootMetadataObject` / `replaceMetadataTags` / `applyRootMetadataAndTags` / `deleteEntity` / `deleteEntitiesBatch` 成功后失效，且统一在**事务提交之后** | `metadata_dao.cj` |
| 写路径 bump | `mergeById` 在 COMMIT 后补合集内容 + 搜索结果版本 | `tag_dao.cj` |
| 写路径 bump | `deleteByUserId` / `deleteByArchiveId` 补按用户的聚合用户版本 bump（后者先查受影响用户） | `user_archive_status_dao.cj` |
| 数据派生指纹 | 缓存 key 追加 `:d{hash}`，hash 来自 `TankoubonDao.getListCacheFingerprint()`：合集 `metadata_objects` 的 `COUNT/MAX(updated_at)/SUM(hashtext(title\|description\|release_at))` + 全局 `metadata_tags` 的 `COUNT/SUM(hashtext(tag))` | `tankoubon_dao.cj`、`tankoubon.cj` |

关键约定（后续改动必须遵守）：

1. **指纹不可用时绕过缓存，而不是退化成常量键**：`getListCacheFingerprint()` 返回空串（DB 异常）时，`getAllTankoubonResultJson` 完全跳过缓存读写，宁可退回慢路径也不返回陈旧数据；
2. **指纹只用两个廉价聚合**（实测 1.287ms + 1.928ms），不要换成 join 版（6.305ms）；`metadata_assets` 不入指纹（已由 `replaceMetadataAssets` / `setMetadataAssetId` 的 bump 覆盖）；
3. **失效调用放在事务提交之后**，否则并发请求可能在提交前重建出「仍是旧数据」的缓存条目；
4. **批量路径只 bump 一次**，避免逐 id bump 的 KV 写放大；
5. 归档侧 metadata 写入也 bump 合集内容版本（合集 tags 含成员归档标签），接受扫描期间的过度失效；
6. 新增任何改变合集列表响应的写路径时，仍应补 bump——指纹是兜底，不是许可。

验证：端到端探针在修复前二进制（`4d28ee7d`）上 A-1/D-1 **FAIL**（陈旧）、修复后全 PASS；新增集成测试断言四条写路径后指纹必须变化；`apps/server` 全量 `cjpm test` 51/51 通过；性能复测单线程 warm 32.8ms → 37.3ms，并发吞吐与 p50/p99 未退化。

## 十七、KV 字节通道与二进制 TTL 记录（2026-12-06）

第十五节的列表缓存把 1.16MB 级 value 存进 RocksDB，但 TTL 包装用的是 JSON：`{"ttl_seconds":…,"value":"<转义后的 JSON>"}`。转义让 record 膨胀 108%，读一次要 `fromUtf8` + JSON decode（实测分配 7.9MB / 16.1ms），写一次 encode（6.6MB / 7.0ms）。本轮加了字节通道与二进制 TTL 头把它们换掉，**不涉及任何表迁移**。

### 17.1 新增的读写路径

| 层 | 新增 | 说明 |
| :-- | :-- | :-- |
| `packages/rocksdb_ffi/src/main.cj` | `OptimisticRocksDb.putBytesResult(key, Array<UInt8>)` | 与 `putResult` 等价，省掉 `value.toArray()` 的整份拷贝；`getBytesResult` 早已存在 |
| `apps/server/.../kv/local_kv_store.cj` | `LocalKVStore.getBytes` / `putBytes`（`RocksDbLocalKVStore` 实现） | 字节通道点查/写入，不做 UTF-8 校验与转换 |
| `apps/server/.../kv/persistent_cache_service.cj` | `PersistentCacheService.getBytes` / `setBytes` | 二进制头优先；读到历史 JSON 记录时回退字符串解码 |
| `apps/server/.../kv/ttl_record.cj` | `KvTtlBytesRecord` / `KvTtlBytesCodec` | 布局：magic `"CJT1"`(4B) + createdAt(Int64 小端) + ttlSeconds(Int64 小端) + payload，头 20 字节 |

### 17.2 维护约定

1. **二进制记录与 JSON 记录靠 magic 区分，读路径必须保留 JSON 回退**：`KvTtlBytesCodec.isBinary()` 只认前 4 字节；非 magic 一律按 `KvTtlRecordCodec` 解码。存量 4,649 条逐条缓存仍是 JSON 记录，实测回退路径正常；
2. **改了缓存 value 的语义就必须换 key 版本**：本轮把列表缓存从「裸 result 数组」改成「完整响应体」，key 追加 `:r2`。因为 bytes 通道的 JSON 兼容回退会把旧条目当完整响应体直接返回，不换 key 就会返回错数据；
3. **不要用 `ctx.send(bytes)` 直出大响应**：ignite 的 `Ctx.send(Array<UInt8>)` 不设置 `_responseBody`，而 brotli/gzip 中间件只对 `ctx.responseBody`（String）生效（`/root/.cjpm/git/brotli_middleware/1c4d0eeb…/src/main.cj:66`）。走字节直出会让响应不再压缩，属业务行为变化；
4. **逐条缓存暂未改 bytes 通道**（4,638 条 aggregated/children），只去掉了 `decode` 里 `trimAscii()` + `rawData()` 两次多余拷贝；
5. **探针口径**：`apps/server` 与 `packages/rocksdb_ffi` 的 x86_64 目标都带 `-O2`，但 `.rocksdb-audit/allocprobe` 的独立探针是 `cjc` 默认 `-O0`。实测同一段 1.16MB 拷贝循环 `-O0` 23.1ms / `-O2` 0.53ms（约 43×），所以探针数字只用于比较拷贝次数的相对差异，生产结论以 `-O2` 端到端 A/B 为准。顺带确认 `KvTtlBytesCodec.encode` 的逐元素循环在 `-O2` 下与切片赋值耗时（0.53 vs 0.50ms）、分配（1136 vs 1136KB）均无差异，无需改写。

### 17.3 效果（`-O2` 生产二进制，串行、每轮清空缓存、交替顺序）

未压缩（wrk 默认不发 `Accept-Encoding`）：c=1 服务端 avg 40.03 → 28.36ms（**−29%**）、吞吐 24.4 → 34.1 rps（**+40%**）；c=4 81.85 → 68.93ms（**−16%**）、47.98 → 56.78 rps（**+18%**）；c=16 吞吐 54.2 → 63.5 rps（**+17%**）、延迟 148.7 → 222.6ms（饱和区，见下）。

带 brotli（真实客户端，响应 45,241B）：c=4 99.54 → 77.18ms（**−23%**）、39.4 → 50.5 rps（**+28%**）；c=16 156.24 → 136.34ms（**−13%**）、52.2 → 69.8 rps（**+34%**）。

未改动路径 `?limit=20`（c=16）两版持平（6.68–7.46ms vs 6.55–6.88ms），说明差异来自本轮改动而非进程级因素。

> 未压缩 c=16 的延迟上升是**饱和区假象**，不是退化：该档位 c=4 已达 56.8 rps、c=16 仅 63.5 rps（4 倍并发只换来 +12% 吞吐），in-handler 并发 = rps × handler 时长（新 14.1 vs 旧 8.1）——新版把省下的 CPU 换成更高吞吐，更多请求同时进入 handler，单请求延迟自然上升。反向顺序复测与压缩口径复测均一致，详见 `docs/api-loadtest-report.md` 第十一节。

验证：4 条路径响应体与 HEAD `8cb37acc` 对照二进制逐字节 IDENTICAL（1,160,068B / 10,047B / 9,766B / 251,650B）；压缩头一致（`content-encoding: br` / `content-length: 45241`）；失效探针全 PASS；`apps/server` 全量 `cjpm test` 53/53 通过。

## 附：复现方式

```bash
# 1) 真实生产代码路径（仓颉）
. .rocksdb-audit/cjenv.sh          # PATH / CANGJIE_STDX_PATH / CANGJIE_HOME / LD_LIBRARY_PATH
cd packages/rocksdb_ffi && cjpm test --no-color   # 前置：FFI 封装 10/10 通过
cd ../../.rocksdb-audit/cjbench && cjpm build

# 当前服务端默认配置
./target/release/bin/main --dir=./db_cur --kv=64 --bc=64 --mmap=1 --comp=none --keys=8000 --idle=10 --gets=20000
# 单变量：仅关 mmap
./target/release/bin/main --dir=./db_mid --kv=64 --bc=64 --mmap=0 --comp=none --keys=8000 --idle=10 --gets=20000
# 全部改动（bloom 已内置在 openOptimistic，无需额外开关）
./target/release/bin/main --dir=./db_fix --kv=16 --bc=64 --mmap=0 --comp=lz4 --keys=8000 --idle=10 --gets=20000

# 3) 默认值跟随逻辑单测（不依赖 DB）
cd ../../apps/server && cjpm test src/contexts/system/infrastructure/persistence --no-color

# 4) C++ 复刻（用于测真实 API 开不了的 bloom）
cd .rocksdb-audit && g++ -O2 -std=c++17 bench.cpp -o bench -lrocksdb -lpthread
./bench --dir=./db_base --mmap=1 --bloom=0 --keys=8000 --idle=60 --gets=20000
./bench --dir=./db_fix  --mmap=0 --bloom=1 --wb=16 --keys=8000 --churn=10 --idle=10 --gets=20000 --trim=1

# 5) 泄漏验证（ASAN + LSan）
g++ -O1 -g -fsanitize=address -std=c++17 leak_test.cpp -o leak_test -lrocksdb -lpthread
ASAN_OPTIONS=detect_leaks=1 ./leak_test --upper
g++ -O1 -g -fsanitize=address -std=c++17 bloom_asan.cpp -o bloom_asan -lrocksdb -lpthread
ASAN_OPTIONS=detect_leaks=1 ./bloom_asan        # bloom_asan ok: hits=2000 misses=2000
```

环境：`cjv 0.5.1` / `cjc 1.2.0 (cjnative)` / `cjpm 1.2.0`、`librocksdb-dev 8.9.1-2`、g++、Linux x86_64、14 核。
原始日志：`run_cj_current.log` / `run_cj_nommap.log` / `run_cj_fix.log` / `run_cj_tuned.log` / `run_cj_tuned2.log` / `run_cj_tuned3.log`（真实代码）、`run_base.log` / `run_nommap.log` / `run_m2.log` / `run_wb16.log` / `run_churn_nobloom.log` / `run_churn_bloom.log` / `run_fix.log`（C++ 复刻）。
