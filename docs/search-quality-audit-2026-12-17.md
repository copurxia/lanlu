# 搜索与接口质量审计报告（2026-12-17）

本轮在既有 22 项接口缺陷修复（commit `57e15aba`）基础上，对 `/api/search` 及周边读写接口做了全量组合回归、缓存失效验证、数据库/驱动层归因与性能压测。目标是用可复现证据回答三件事：

1. 搜索接口的全部自定义组合逻辑是否都被测试覆盖；
2. 缓存是否可能引入业务回退（读到旧数据/串用户/不失效）；
3. 耗时、峰值内存、CPU 负载与 CPU 占用率是否已经优化到当前架构下的合理上限，残余瓶颈在哪里。

## 1. 测试环境与数据规模

- 代码基线：`8dc98db3`（`origin/nightly`），工作区含本轮改动。
- 机器：Ubuntu 24.04.5，Linux 6.18，14 核。
- 数据库：本机安装并启动 PostgreSQL 16，开启 `shared_preload_libraries = 'pg_stat_statements'`，角色 `lanlu/lanlu`。
- 压测工具：安装 `wrk 4.1.0`（apt）。
- 功能夹具库 `lanlu_apitest`（服务端口 8091）：13 个归档 A01–A13、4 个分类、标签与翻译、合集 T1–T3、admin 与普通用户。
- 压测库 `lanlu_bench`（服务端口 8092）：13,435 个归档 / 2,319 个合集 / 44,943 个标签（来自 `.rocksdb-audit/apibench/seed.sql`）。
- 服务端二进制：`apps/server/target/release/bin/main`（`-O2` 构建），`-O2` 下实测。

## 2. 本轮代码改动

| 文件 | 改动 |
| --- | --- |
| `apps/server/src/contexts/search/interfaces/http/search_controller.cj` | 显式无效分类匹配空集（不再回退全量启用分类）；page 用 Int64 解析并夹紧避免 OFFSET 乘法溢出 500；`aggregate_by=category` 始终返回 groups 结构；搜索缓存键纳入搜索版本/用户状态版本/收藏版本/翻译版本 + 参数转义；`RANDOM()` 与 `aggregate_by` 不缓存；缓存写入触发节流过期的键清理；keyset 排序白名单移除可空列 `release_at`。 |
| `apps/server/src/contexts/archive/infrastructure/persistence/archive_dao.cj` | 无效分类 sentinel `1 = 0`；相关度表达式补充 summary 与翻译标签权重，并统一使用 `SearchFilter.toLikePattern` + `ESCAPE '\'`；count 与 keyset 查询拆分；groupby 合集路径补充 `tb.tankoubon_id = ?`；翻译标签反查 LIKE 转义。 |
| `apps/server/src/contexts/tag/infrastructure/persistence/tag_dao.cj` | 翻译反查独立占位符、转义 LIKE 通配符；翻译变更 bump 搜索版本；写翻译搜索缓存后触发过期清理。 |
| `apps/server/src/contexts/category/.../category_dao.cj`、`metadata_dao.cj`、`tankoubon_dao.cj` | 补齐写路径的 `bumpSearchResultVersion`。 |
| `apps/server/src/infrastructure/kv/persistent_cache_service.cj` | 新增按 TTL 扫描清理过期键，支持节流调用。 |
| `apps/server/src/contexts/search/interfaces/http/search_cache_policy_test.cj` | 新增缓存键边界与版本字段单测。 |
| `packages/postgresql-driver/src/ffi.cj`、`stmt_cache.cj`、`connection.cj` | 新增 `PQdescribePrepared`，按预处理语句缓存列类型可二进制解码性，只读 SELECT 只执行一次，消除驱动层重复执行（详见 §5）。 |
| `tools/api-smoke/search_matrix.py` | 新增只读搜索组合矩阵回归脚本（可对任意有数据的测试库动态发现样本）。 |

## 3. 搜索组合测试结论

脚本：`tools/api-smoke/search_matrix.py`（只读、动态发现样本）。

覆盖维度：

- 鉴权（无 token 返回 401）；
- 35 项非法/边界参数：page/pageSize 溢出与夹紧、非法 sort/order、bool fuzz、非法日期、无效分类、source/不存在合集、aggregate 空分类、`%`/`_`/`\`/未闭合引号/超长 filter/未知 lang/非法 cursor；
- 排序矩阵：`title/date_added/created_at/updated_at/release_at/pagecount/size/id/lastread/lastreadtime/tank_order/relevance/RANDOM()/unknown` × asc/desc × plain/filter；
- 布尔开关全组合（newonly / untaggedonly / favoriteonly / groupby_tanks），admin 与普通用户两侧校验子集约束与行内容；
- 分类单/多/无效/去重/混合，以及 `aggregate_by=category` 分组聚合（单组/多组/求和/pageSize 限制/叠加 filter、groupby、sort）；
- 日期范围与排序字段映射；
- keyset 游标遍历与 OFFSET 逐页等价（id/date_added/created_at/updated_at × asc/desc × plain/filter，共 17 组）；深翻页 page=100000；非 keyset 排序 cursor 回退；
- 合集过滤 / tank_order asc/desc / groupby / 组合筛选；
- 语言翻译：lang 响应、未知语言回退原文、翻译词反查、缓存 lang 隔离；
- 过滤器语义：精确标签 `$`、排除 `-tag$`、引号短语、摘要专属词、多词 OR 计数、`%`/`_` 字面量；
- 缓存稳定性、RANDOM 不缓存、aggregate 稳定、缓存键字段边界注入不碰撞；
- 核心维度笛卡尔组合 768 组：filter × category × flag × groupby × sortby × order × lang。

最终运行结果（最终二进制）：

```
checks=1380 matrix_combos=768 skipped=0 failed=0 ALL PASS
```

## 4. 缓存正确性验证

验证脚本：`/tmp/lanlu-apitest/api-tests/verify_cache.py`。手段是利用服务端日志中的「搜索过滤器解析结果」计数判断请求是否真的重新查库，逐项做写操作后再读、再恢复。

结果：**28/28 PASS**。覆盖：

- 基础缓存命中（重复请求 0 次 DB 解析/miss）；
- `RANDOM()` 与 `aggregate_by=category` 明确不缓存；
- 归档收藏 add/remove、progress/isnew、归档 metadata title/tags 更新与恢复；
- 标签翻译更新与恢复即时生效、旧译文 filter 立即失效；
- 分类 `enabled` 开关切换即时反映；
- 合集成员增删（T3）、合集 metadata title/tags 更新与恢复、合集 favorite add/remove；
- 多用户缓存键隔离（admin vs 普通用户）。

缓存键结构：

```
v{searchVersion}:usv{userStatusVersion}:fuv{favoriteVersion}:tv{translationVersion}:
u{userId}:f[filter]:c[category]:p{page}:{pageSize}:s[sortby]:o[order]:
n{newOnly}:t{untaggedOnly}:g{groupByTanks}:fv{favoriteOnly}:
df[dateFrom]:dt[dateTo]:tk[tankoubonId]:l[lang]:cur[cursor]
```

其中每个字符串参数经 `%`/`[`/`]` 转义，避免参数值伪造字段边界导致键碰撞。用户阅读进度、收藏、翻译更新分别有独立版本号进入键，不依赖每个写路径逐一 bump 全局搜索版本；内容类写路径（归档/分类/元数据/标签/合集）仍补齐 `bumpSearchResultVersion`。

过期键清理：批量写入 30 个唯一 filter 搜索后等待 68 秒（超过 30s TTL 与 60s 清理节流），触发一次写入，RocksDB `search_result_cache` 条目由 115 回收到 1，服务日志无 `Invalid unicode scalar value` 异常。

业务一致性旁证：改动前后对 60 个搜索/元数据/列表响应做逐字节比对（`/tmp/lanlu-apitest/golden_before.json`），**mismatches=0**。

已知边界：缓存版本号保存在本机 RocksDB 持久化 KV 中，失效是单实例内生效。若未来部署多实例共用一个 PG 库且不共享 KV，需要把版本号改为跨实例可见（例如数据库版本表/广播），否则 30 秒 TTL 内其他实例可能读到旧条目。当前单实例部署及本轮全部测试下未观察到业务回退。

## 5. 驱动层重复执行缺陷与修复

通过 `pg_stat_statements` 观测到：`binaryResult=auto` 下，驱动对只读 SELECT 先按二进制 `PQexecPrepared` 执行一次，再检查结果列 OID；若列类型不在二进制白名单（timestamp/numeric 等），关闭结果后用文本协议重发同一条 SQL。因此同一 SQL 实际执行两遍（搜索主数据 SQL 出现 `calls=2, rows=40`）。

修复：

- `ffi.cj` 新增 `PQdescribePrepared` 绑定；
- `stmt_cache.cj` 增加 `resultDecodable: HashMap<String, Bool>`，在 `invalidate`/`clear` 同步清理；
- `connection.cj` 在 `execCached` 中对 `binaryResult && resultFormat == 1` 用 `PQdescribePrepared` + `PQftype` 白名单预先判定格式，只执行一次；`runBinaryAware` 对非二进制结果不再重发；写语句仍绝不走二进制路径（保留 `sqlIsWriteStatement` 不变量）。

验证：

- 60 个响应 golden 逐字节比对 mismatches=0；
- 单次分组+过滤搜索的数据 SQL 执行次数降为 1；
- 驱动测试 `packages/postgresql-driver`：**89/89 PASS**（补齐本地 `bench_rows` 夹具后，原 `cte_smoke_real_db` 也通过）。

## 6. 性能实测

以下为 `lanlu_bench`（13,435 归档 / 2,319 合集）最终二进制结果；"驱动前"指修复重复执行前的同机同数据量对照。

### 6.1 单连接冷/热单次请求（ms）

| 路径 | 驱动前 冷/热 | 最终 冷/热 |
| --- | ---: | ---: |
| `/api/info` | 5.46 / 1.63 | 6.12 / 1.69 |
| `/api/auth/me` | 4.90 / 1.12 | 11.27 / 1.23 |
| `/api/categories` | 9.37 / 10.13 | 5.16 / 5.01 |
| `/api/tankoubons` | 255.33 / 44.70 | 287.56 / 37.21 |
| `/api/tankoubons?limit=20` | 2.62 / 2.52 | 6.34 / 2.61 |
| `/api/search?pageSize=20&page=1` | 4.39 / 0.90 | 5.02 / 1.00 |
| `/api/search?filter=作品` | 42.47 / 0.96 | 45.64 / 0.98 |
| `/api/search?groupby_tanks=true` | 55.20 / 0.67 | 35.35 / 0.58 |
| `/api/search?filter=作品&groupby_tanks=true` | 428.68 / 0.93 | 278.61 / 1.02 |
| `/api/search?sortby=created_at&order=desc&page=500` | 19.97 / 1.12 | 13.38 / 0.94 |
| `/api/search?aggregate_by=category&category_ids=1,2` | 5.76 / 2.41 | 5.81 / 6.94 |
| `/api/search?sortby=RANDOM()` | 15.88 / 12.90 | 12.68 / 12.28 |
| `/api/tags/cloud` | 1.97 / 0.50 | 2.01 / 0.50 |
| `/api/tankoubons/TANK00001/metadata` | 6.27 / 8.13 | 10.62 / 7.65 |
| `/api/archives/ARC000001/metadata` | 1.71 / 1.13 | 3.10 / 2.03 |

冷/热单次受建连、首次请求抖动影响较大，主要看同机对比与压测稳态数据。

### 6.2 单连接 100 次热请求（avg / p50 / p99 ms，rps）

| 路径 | 驱动前 avg/p50/p99/rps | 最终 avg/p50/p99/rps |
| --- | ---: | ---: |
| `/api/categories` | 6.88 / 6.34 / 9.55 / 145 | 3.87 / 3.27 / 5.53 / 259 |
| `/api/search?pageSize=20&page=1` | 0.57 / 0.64 / 0.75 / 1738 | 0.58 / 0.65 / 0.95 / 1735 |
| `/api/search?filter=作品` | 0.40 / 0.37 / 0.73 / 2519 | 0.35 / 0.35 / 0.40 / 2820 |
| `/api/search?groupby_tanks=true` | 0.38 / 0.34 / 0.87 / 2616 | 0.64 / 0.66 / 0.76 / 1571 |
| `/api/search?filter=作品&groupby_tanks=true` | 0.51 / 0.59 / 0.71 / 1942 | 0.54 / 0.66 / 0.95 / 1857 |
| `/api/search?sortby=created_at&order=desc&page=500` | 0.44 / 0.35 / 0.66 / 2248 | 0.66 / 0.67 / 0.85 / 1505 |
| `/api/search?aggregate_by=category&category_ids=1,2` | 2.68 / 2.22 / 4.46 / 373 | 2.99 / 3.26 / 5.11 / 335 |
| `/api/search?sortby=RANDOM()` | 15.22 / 14.45 / 20.97 / 66 | 11.69 / 12.72 / 14.58 / 86 |
| `/api/tags/cloud` | 0.38 / 0.30 / 0.63 / 2608 | 0.29 / 0.27 / 0.72 / 3427 |
| `/api/tankoubons` | 28.72 / 26.44 / 42.66 / 35 | 26.68 / 24.98 / 36.57 / 38 |
| `/api/tankoubons?limit=20` | 2.02 / 2.22 / 3.34 / 494 | 1.94 / 2.23 / 2.60 / 516 |

缓存命中路径中位延迟稳定在 0.27–0.67 ms；`/api/categories`、`RANDOM()` 等驱动重复执行受益明显的接口耗时显著下降。

### 6.3 wrk 并发（t1c1 与 t4c16）

| 路径 | 并发 | 驱动前 rps / p50 / p99 | 最终 rps / p50 / p99 | 最终 cpu ms/req |
| --- | --- | ---: | ---: | ---: |
| `/api/search?pageSize=20&page=1` | t1c1 | 2749 / 0.29 / 0.68 | 2733 / 0.28 / 1.26 | 0.40 |
| 同上 | t4c16 | 10429 / 1.09 / 31.40 | 10737 / 1.04 / 31.81 | 0.75 |
| `/api/search?filter=作品` | t4c16 | 10221 / 1.12 / 31.51 | 10518 / 1.05 / 32.25 | 0.75 |
| `/api/search?groupby_tanks=true` | t4c16 | 8746 / 1.31 / 38.46 | 10571 / 1.05 / 33.00 | 0.77 |
| `/api/search?filter=作品&groupby_tanks=true` | t4c16 | 9359 / 1.22 / 35.73 | 9954 / 1.11 / 33.30 | 0.78 |
| `/api/search?sortby=created_at&order=desc&page=500` | t4c16 | 9119 / 1.25 / 35.03 | 10114 / 1.11 / 32.23 | 0.77 |
| `/api/search?sortby=RANDOM()` | t4c16 | 538 / 29.26 / 44.91 | 975 / 15.99 / 26.12 | 2.06 |
| `/api/search?aggregate_by=category&category_ids=1,2` | t4c16 | 1017 / 12.82 / 46.71 | 1435 / 8.52 / 36.98 | 5.48 |
| `/api/tags/cloud` | t4c16 | 11604 / 1.06 / 35.26 | 12748 / 0.93 / 35.57 | 0.64 |
| `/api/categories` | t4c16 | 1191 / 13.47 / 19.11 | 2145 / 7.22 / 14.70 | 0.88 |
| `/api/info` | t4c16 | 9557 / 1.56 / 3.31 | 9637 / 1.53 / 3.69 | 0.38 |
| `/api/auth/me` | t4c16 | 8005 / 1.81 / 30.08 | 9799 / 1.29 / 37.35 | 0.79 |
| `/api/tankoubons`（1.16MB 大响应） | t1c1 | 37.3 / 25.43 / 35.72 | 35.0 / 24.58 / 48.63 | 25.33 |
| 同上 | t4c16 | 62.8 / 239.68 / 383.08 | 64.7 / 228.37 / 392.55 | 75.73 |
| `/api/tankoubons?limit=20` | t4c16 | 1993 / 6.21 / 32.49 | 2112 / 5.61 / 32.58 | 3.61 |

所有被测路径均无非 2xx 响应（`/api/search` 缓存命中 0 错误）。

### 6.4 CPU 与内存

- 单连接 t1c1 下，缓存命中搜索每次请求服务端 CPU 约 0.39–0.42 ms，进程占用约 106–110%（单核上限附近：单连接请求串行 + 每请求多次 syscall）。
- t4c16 并发下，进程 CPU 约 780–830%，占用约 8 个核；搜索缓存命中吞吐 9.5–10.7k rps，p50 约 1.05 ms，p99 约 32–33 ms。16 并发时服务端 CPU 已接近该配置下的饱和点。
- 全程压测进程峰值内存 `VmHWM = 456,676 kB`（约 446 MB），结束时 `VmRSS = 195,240 kB`（约 191 MB）；16 并发峰值 RSS 约 370–460 MB。结束时 loadavg 约 12.18（压测期间 wrk 多线程与服务端并行）。
- 未发现内存持续增长/泄漏迹象；压测结束后 RSS 回落。

## 7. 是否已优化到最好：结论与残余瓶颈

结论：在**当前架构（仓颉服务端 + 单机 RocksDB 持久化缓存 + PostgreSQL 16）与当前数据规模（1.34 万归档）**下，主要接口已达到合理上限：

- 搜索热路径（含 filter、分组、深分页）单连接 p50 0.28–0.67 ms，t4c16 约 9.5–10.7k rps，CPU 每请求约 0.4–0.8 ms；
- 驱动重复执行已消除，钻取型接口（categories、RANDOM、aggregate、tags）明显改善；
- 缓存失效矩阵 28/28、搜索矩阵 1380 项、golden 60 响应全部通过，未发现业务回退；
- 内存峰值约 446 MB、稳态约 191 MB，未见泄漏。

但**不是"任何场景都无瓶颈"**，仍有 5 个已知残余点，均为进一步优化会触及语义或架构取舍，本轮未强行改动：

1. **带 filter 的 `groupby_tanks` 冷查询仍约 279 ms**（count 约 130 ms + data 约 100 ms，约 47 条 SQL）。原型表明预计算 `tank_scored` 只对高选择性词有收益且会改写语义，风险高，已放弃；缓存命中后降至约 1 ms、t4c16 约 9.95k rps。
2. **`RANDOM()` 不能缓存**，每次需 seq scan + top-N sort，热请求约 12 ms，t4c16 约 975 rps；这是"换一批"语义的直接代价。
3. **`/api/tankoubons` 全量大响应（约 1.16 MB）** 热请求约 25–37 ms、75.7 ms CPU/req，t4c16 仅约 65 rps；瓶颈在响应序列化与传输体积，建议客户端分页调用 `limit`（`limit=20` 时 t4c16 约 2.1k rps，但本次观测每次全量构建仍有约 2–4 ms CPU，后续可做更彻底的分页游标/字段裁剪）。
4. **16 并发下服务端约 8 核饱和**（9.5–10.7k rps），继续提升需要多进程/多实例横向扩展或减少每请求 syscall/序列化开销；本轮未做进程模型改造。
5. **单机缓存实例边界**：缓存版本号保存在本机 RocksDB，单实例部署正确；多实例共享数据库部署需引入跨实例版本广播，否则 TTL 内可能读到其他实例写入前的旧缓存。

## 8. 验证门禁

- 服务端单测+集成：`cjpm test --parallel 1` **55/55 PASS**（SKIPPED 0 / ERROR 0 / FAILED 0）。
- 驱动测试：`packages/postgresql-driver` `cjpm test --parallel 1` **89/89 PASS**（含新增 `bench_rows` 本地夹具后 `cte_smoke_real_db` 通过）。
- 搜索矩阵：1380 checks / 768 笛卡尔组合，0 failed / 0 skipped。
- 缓存矩阵：28/28 PASS；过期键清理 115→1；golden 60 响应 mismatches=0。
- `python3 -m tools.xtask fmt --check`：`apps/server` 与 `packages/postgresql-driver` 无格式漂移；仓库退出码 1 仅来自 `apps/desktop` 存量漂移（`target/lint/cjlint.diff` / 基线表已记录）。
- `python3 -m tools.xtask lint`：失败项均为存量基线（cjfmt/cjlint 的 `apps/desktop` 漂移、`apps/web` eslint 3 errors/18 warnings），本轮改动文件不在其检查范围。
- 说明：`bench_rows` 是为驱动测试准备的本机夹具表（13,335 行，id/title/b1），不属于业务数据；测试库为 `lanlu_apitest`。

## 9. 复现命令

```bash
# 搜索矩阵（需 8091 服务与 /tmp/lanlu-apitest/tokens.env）
cd /workspace/lanlu/lanlu && python3 tools/api-smoke/search_matrix.py

# 缓存失效矩阵
cd /tmp/lanlu-apitest && python3 api-tests/verify_cache.py

# 服务端测试（串行，避免并行迁移竞态）
cd /workspace/lanlu/lanlu/apps/server
export CANGJIE_STDX_PATH=/workspace/.cjv/stdx/sts-1.2.0/static/stdx
export PATH=/workspace/.cjv/bin:$PATH
export DB_STRING='postgres://lanlu:lanlu@127.0.0.1:5432/lanlu_apitest?sslmode=disable'
export PGPASSWORD=lanlu
cjpm test --parallel 1 --timeout-each 120s --no-color

# 驱动测试
cd /workspace/lanlu/lanlu/packages/postgresql-driver
cjpm test --parallel 1 --timeout-each 120s --no-color

# 压测（8092 实例，压测库 lanlu_bench）
cd /tmp/lanlu-bench && BENCH_MODE=all python3 bench.py
```

## 10. 原始记录位置

- 搜索矩阵输出：`/tmp/lanlu-apitest/search_matrix3.out`
- 缓存矩阵输出：`/tmp/lanlu-apitest/cache_verify3.out`
- 服务端测试日志：`/tmp/cjpm_test_final.log`
- 驱动测试日志：`/tmp/cjpm_driver_final.log`
- 压测结果：`/tmp/lanlu-bench/bench_results.json`（最终）、`/tmp/lanlu-bench/bench_results_pre_driver.json`（驱动修复前对照）
- golden 基准：`/tmp/lanlu-apitest/golden_before.json`
