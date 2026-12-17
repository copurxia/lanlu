# 大文件解析/解码与上传反馈审计报告（2026-12-18）

本轮从用户可感知的“大文件打开、翻页、拖动进度条、上传与等待反馈”四条链路出发，先建立隔离夹具环境复现瓶颈，再分别对归档索引/解码/FFI、PDF/EPUB handler、上传协议与任务可见性、ignite 请求体处理做深入修改，最后用同一组夹具做前后基准对比。基线为 commit `4c9cb1eb`（`origin/nightly`），本轮改动位于当前工作区。

## 1. 结论摘要

- **分页/解码瓶颈已定位并修复**：ZIP 中央目录解析、ZIP64 偏移解析、逐条目本地头读取、每请求全量索引构建、deflate 4KB 小缓冲、FFI 逐字节拷贝、PDF 每页重复 spawn Ghostscript、EPUB 每请求重解析整本并解压全部 XHTML，是主要热点。修复后 MANY 页按路径 4.2ms→1.0ms、8K 条目页按索引 33.3ms→5.5ms、ZIP64 stored Range 16.5ms→1.6ms、PDF 缓存页 57-60ms→1.6-2.6ms、EPUB 页 7.1ms→1.0ms；8K 页并发吞吐从约 66 rps 提升到 3744 rps（8 线程）。
- **上传反馈相比高级 S3 系统存在结构性缺陷**：init/chunk 响应只回 taskId 或空对象，客户端拿不到分片状态、ETag、进度和下一步索引；`file_checksum` 被接受但不校验；分片无序/重复/越界与归属权限缺失（任一登录用户可写/取消他人上传）；最后由管理员专属 taskpool 提供进度，普通用户查询 403，导致 Web/Mobile 上传等待链路实际卡死；最终校验失败仍返回 200；chunked 请求可绕过 12MB body limit。本轮已逐项修复并新增集成测试。
- **ignite 采用可复现 vendoring 方案**：将 `ignite`（上游 `stdx` 分支 commit `887723da`）与传递依赖 `brotli_middleware`（commit `1c4d0eee`）放入 `third_party/`，通过 path 依赖接入，移除 `.git`，在 `third_party/ignite/PATCHES.md` 记录补丁。补丁修复了 `bodyBytes`/流式落盘逐字节开销，并为无 `Content-Length` 的 chunked/HTTP2 请求补齐硬上限（超限立即 413）。
- **验证**：服务端 `cjpm test` 56/56 PASS（新增 1 个集成测试）、驱动测试 89/89 PASS、Web typecheck 通过 + vitest 27/27 PASS、移动端 `tsc --noEmit` 通过、上传端到端脚本 24/24 PASS、静态守卫与 OpenAPI 契约对比（140/140）全部通过。

## 2. 隔离夹具环境与基线复现

- 数据库：`lanlu_large`；实例：`/tmp/lanlu-large`，监听 `127.0.0.1:8095`，`WASM_RUNTIME=off`，日志写入独立文件。
- 夹具：
  - `cbz_many.cbz`（约 90MB，1500 条目 + 32MB stored mp4 + 24MB deflated mp4）
  - `cbz_8k.cbz`（8000 个小图条目）
  - `cbz_zip64.cbz`（ZIP64 结构，20 页 + 2MB stored mp4）
  - `large.pdf`（12 页）与 `large.epub`（40 xhtml + 8 图）
  - `upl_small.cbz`（66513 字节，用于上传端到端）与 20MB 随机文件（上传吞吐）
- 基线实测热点：
  - 1500 条目按路径取页 4.2ms；`?page=500` 7.8ms；8 线程约 296 rps。
  - 8000 条目 `/files` 冷 184.8ms/暖 56.0ms；按路径 15.5ms；`?page=4000` 33.3ms；单线程 61 rps，4/8 线程饱和在约 66 rps（每请求全量 JSON 序列化与索引/解码开销）。
  - Range：stored 4.5-5.1ms；deflated 21MB 位置 11.4ms；ZIP64 stored 1MB 16.5ms（退化到 FFI 逐字节循环）。
  - PDF 每页请求 57-60ms（每次 spawn Ghostscript 且固定临时文件互相竞争）。
  - EPUB 每页 7.1-7.3ms（每次重解析全本并解压所有 XHTML）。

## 3. 归档解析/解码修改

### 3.1 索引构建与 ZIP 读取

- `apps/server/src/infrastructure/archiveindex/archive_package_index.cj`：新增进程内索引缓存（128 条、互斥保护、mtime+size 指纹），`cacheVersion` 升级到 2；`buildIndex` 支持 EPUB 且保留 `archiveType`。
- `apps/server/src/infrastructure/archiveindex/zip_package_index_builder.cj`：
  - 解析 ZIP64 EOCD Locator/EOCD 与中央目录 extra 0x0001，支持 ZIP64 大偏移；
  - 索引阶段不再逐个读取本地文件头，`dataOffset` 改为惰性解析；
  - `readExactly` 改为 64KB 块 + raw data memcpy；`sliceBytes` 去掉多余复制；
  - 自动识别的条目类型补充 html，支持 EPUB 非媒体条目索引。
- `apps/server/src/infrastructure/archivehandler/zip_indexed_entry_reader.cj`：deflate 解压缓冲 4KB→64KB；读取本地头改为惰性 `resolveDataOffset`（读取 30 字节并校验 `0x04034b50`）；尾块/文件读取使用 memcpy。
- `apps/server/src/infrastructure/archivehandler/archive_handler.cj`、`folder_handler.cj`：`MemoryEntryReader` 改用 memcpy；目录归档提取改为 128KB 流式复制。
- `apps/server/src/contexts/archive/interfaces/http/archive_controller.cj`：页响应尾块 memcpy；`drainSkip` 8KB→256KB，减少 Range 跳读系统调用次数。
- `packages/archive_ffi/src/main.cj`：删除 1MB 固定缓冲与逐字节复制循环；`archive_read_data` 直接写入调用方数组，新增 `readCurrentEntry` 按声明大小预分配并分块（最大 4MB）读取，`extractEntry`/`extractEntryFromParts` 复用该路径。

### 3.2 PDF / EPUB handler

- `apps/server/src/infrastructure/archivehandler/pdf_handler.cj`（重写）：
  - 页数缓存（128 条、mtime+size 指纹）；
  - 页面 JPEG 磁盘缓存 `./data/cache/archive/pdf/<sha1(path)>/<mtime>_<size>/page_N.jpg`，64 把按 key 锁 + 双重检查 + `.tmp.jpg` 原子 rename，消除固定临时文件竞争并实现同页并发单飞；
  - `getEntryReader` 返回可 seek 的 `FileEntryReader`，支持 Range 流式读取原 PDF；
  - `extractEntryToFile` 流式复制，`extractEntryToStream` 优先读缓存。
- `apps/server/src/infrastructure/archivehandler/epub_handler.cj`（重写）：
  - 目录元数据缓存（128 条指纹、32 把构建锁），通过 `Epub.openMetadata` 只解析 OPF/容器，不预读 XHTML；
  - 条目读取复用 `ArchivePackageIndexStore` + `ZipIndexedEntryReaderFactory` 流式解压，失败回退 FFI 提取；
  - `extractEntryToFile` 流式复制；封面读取走缓存/流式路径。
- `packages/epub/src/epub.cj`：新增 `openMetadata`（`loadContent: false`）、`parseAllFiles` 不预读 XHTML、`resolveEntryPath`/`getCoverEntryPath`/`getFirstImageEntryPath`，保持 `open`/`fromBytes` 默认行为不变。
- `apps/server/src/infrastructure/archivehandler/indexed_archive_handler.cj`：EPUB 的 `getEntryReader`/`listEntriesWithTitle` 直接委派 handler，保证 href/HTML-only/title 语义。

## 4. 上传反馈与任务可见性缺陷（对比高级 S3）

基线缺陷清单：

1. 反馈信息极度贫乏：`POST /api/assets/upload/init` 只返回 `{"taskId":"N"}`；`PUT /chunk` 响应也没有分片状态、接收字节数、下一分片索引或 ETag，客户端只能盲传并另行轮询。
2. 校验和形同虚设：init 接受任意伪造 `file_checksum`；分片无校验和/ETag；整文件校验失败仍返回 HTTP 200 与“final validation failed”消息，调用方无法用状态码区分成功与失败。
3. 归属与类型权限缺失：分片上传与取消接口不校验任务所有者，任意已登录用户可向他人任务写入分片，也可 DELETE 取消他人的上传任务（IDOR）；取消也不限制任务类型/状态，可能误删已完成任务目录。
4. 普通用户任务不可见：`/api/admin/taskpool` 整组使用管理员中间件，普通上传者查询自己的任务详情/SSE 流均 403；Web `UploadDrawer` 对普通用户开放，但 `TaskPoolService` 固定访问 `/api/admin/taskpool`；移动端 `UploadScreen.waitForTaskRunning` 轮询详情同样 403，普通用户上传反馈链路卡死。
5. 排队/乱序语义不清晰：任务 pending 时直接 409“任务正在排队，请等待调度”，没有 `Retry-After` 和状态数据；重复分片返回 `{}`；短分片/超长分片没有严格长度与 `Content-Length` 校验。
6. 引擎层 body limit 缺口：显式 `Content-Length > 12MB` 由 stdx 引擎拒绝，但 chunked 请求可绕过限制被完整读入内存（`bodyBytes()` 路径）。
7. 与 S3 能力差距（仍待后续）：S3 Multipart 支持任意顺序/并行分片、ListParts、预签名直传对象存储、分片号与 ETag、CompleteMultipartUpload 汇总校验和、多算法校验（CRC32C/CRC32/SHA1/SHA256）以及 abort 生命周期管理；我们要点对点补齐客户端反馈与安全边界，但服务端仍为串行 offset 代理上传，未引入预签名直传或并行乱序分片。

## 5. 本轮上传/任务修改

- `apps/server/src/routes/api/taskpool.cj`：组级鉴权由 `requireAdminMiddleware()` 改为 `requiredAuthMiddleware()`；除 `GET /:taskId`、`GET /:taskId/stream` 外的管理路由（列表、metrics、cancel、retry、rpc/select、progress 等）逐一用 `adminOnly` 包裹。
- `apps/server/src/contexts/task/interfaces/http/taskpool_controller.cj`：新增 `canAccessTask`：管理员可访问全部任务；普通用户仅可访问参数 `upload_user_id` 等于自身 userId 的任务（覆盖 asset_upload、asset_upload_process 及 consume 任务）；详情/SSE 未授权返回 403 JSON。
- `apps/server/src/contexts/task/application/upload_handoff_service.cj`：新增 `UploadHandoffResult { handled, processTaskId, phase }`，将“进入下游处理/等待调度/已完成”明确返回给上传控制器。
- `apps/server/src/contexts/task/domain/task_runner_context.cj` 与 `apps/server/src/infrastructure/kv/task_group_kv_store.cj`：`commitUploadChunk` 增加 `chunkValue` 参数，原子写入分片键（保存分片 SHA-256 ETag），替代固定 `"1"`。
- `apps/server/src/routes/api/assets.cj`：chunk 与 cancel 路由改用 `withUser` 传入当前 userId。
- `apps/server/src/contexts/asset/interfaces/http/asset_upload_controller.cj`（核心改动）：
  - **init**：校验 `file_checksum` 仅接受裸 64 位十六进制或 `sha256:`/`sha256=` 前缀；校验 `total_chunks == ceil(filesize/chunk_size)`；持久化 checksum 与算法；响应扩展为完整 state：`taskId,status,fileSize,chunkSize,totalChunks,uploadedChunks,receivedBytes,nextChunkIndex,progress,complete,checksumAlgorithm,checksum,chunkChecksumHeader:"X-Chunk-Sha256"`。
  - **chunk**：校验 query 参数（32 位整数/格式）与任务类型必须为 `asset_upload`；校验任务归属（owner 或 admin，否则 403）；任务 pending 返回 409 + `Retry-After: 1` + data 中的状态，非 running 返回 409 + 状态数据；按 `chunkIndex` 计算期望偏移与期望字节数，写前精确匹配 `Content-Length`；以 128KB 缓冲最多读取期望字节数（超量即 400 且不落超量数据），边读边计算增量 SHA-256；支持请求头 `X-Chunk-Sha256` 校验（非法/不匹配 400 且不提交 KV）；提交后响应返回完整 state、`ETag`、`chunkSha256`、`duplicate:false`；重复分片幂等返回同一 state 与 `duplicate:true`；响应头同时设置 `X-Chunk-Sha256` 与 `ETag`。
  - **最后一片**：总大小不符 400 + 任务 Failed“文件大小校验失败” + 清理上传目录与 KV；整文件 SHA-256 不符 400 + 任务 Failed“文件校验失败: SHA-256 不匹配” + 清理目录与 KV（消息含 expected/actual）；通过后 handoff 返回 `complete:true,progress:100,status:"processing"`、`processTaskId`、`checksumStatus:"verified"`。
  - **cancel**：校验登录/任务存在/归属/类型；仅未终态任务执行 Failed“上传已取消”、写日志、清理目录与 KV，返回 `{taskId,canceled:true,status:"failed"}`；已终态任务返回 200 `{taskId,canceled:false,status}` 且不删目录。
- `apps/web/src/lib/services/chunked-upload-service.ts`：可重试错误集合排除 401/403/413/415；浏览器支持 WebCrypto 时计算分片 SHA-256 并发送 `X-Chunk-Sha256`，不支持时静默降级（服务端仍计算并返回 ETag）。
- 新增 `apps/server/src/integration/upload_feedback_integration_test.cj`：独立 schema 集成测试，覆盖非法/错误 checksum、总片数校验、富响应、owner/admin/other 权限、跨用户分片与取消 403、短分片/乱序/分片校验和错误、重复分片、错误整文件校验和清理、正确校验和 handoff 与下游任务可见、取消与终态幂等。

## 6. ignite / brotli_middleware vendoring 与补丁

- 目录：`third_party/ignite`（1.6MB，上游 `https://gitcode.com/copur/ignite-cangjie.git` 分支 `stdx` commit `887723da036ab3676f5789e167f077ae47bb4e8e`，版本 0.6.41）与 `third_party/brotli_middleware`（commit `1c4d0eebbefe66f2fb360f935ecbcee86df95654`）；均已删除 `.git`，无嵌套仓库。
- 依赖：`apps/server/cjpm.toml` 中两者改为 path 依赖；`third_party/brotli_middleware/cjpm.toml` 的 ignite 改为 `path = "../ignite"`；`apps/server/cjpm.lock` 移除对应两条 git requires。未修改受保护的 `tools/deps-rules.toml`。
- 补丁（详见 `third_party/ignite/PATCHES.md`）：
  1. `src/ctx.cj`：`bodyBytes()` 4KB 逐字节追加改为 64KB 块批量追加；新增 `setRequestBodyBytes` 与可重放流，`requestBody()` 优先返回缓存流；`streamRequestBodyToFile()` 去掉每次读取的分配与逐字节拷贝，直接写读到的切片。
  2. `src/middleware/body_limit.cj`：有合法 `Content-Length` 且不超限时保持流式；缺失/非法长度不再当作 0，而是实际读取累计，超限立即 413，接受后缓存 body。
  3. `src/app.cj`：由于 `bodyLimitMiddleware` 并未被 lanlu 装配，且 stdx 引擎只对显式 `Content-Length` 生效，在 `handleRequest` 入口统一执行 `Config.bodyLimit`：已声明超限立即 413；无可用长度的 POST/PUT/PATCH/DELETE 或带 `Transfer-Encoding` 请求读取并缓存至上限，越界立即 413 并设置 `connection: close`；合法长度请求保持原流式路径不缓冲。
  4. `src/server_engine.cj`：`readFileStringForEngine()` 改 64KB 块读取并 `try/finally` 关闭文件。

## 7. 基准对比（最终二进制，隔离实例 8095）

同一组夹具、warmup 后统计均值；冷数据需重启实例/清空磁盘缓存。

| 场景 | 基线 | 本轮 | 变化 |
| --- | --- | --- | --- |
| MANY `/files`（860KB JSON，暖） | 6.5ms | 7.4ms（重启后首请求 22.6ms 含进程/连接冷启动） | 持平，瓶颈为 JSON 序列化 |
| MANY 页按路径 | 4.2ms | 1.0ms（p95 1.3ms） | 约 4 倍 |
| MANY 页 `?page=500` / `?page=1000` | 7.8 / 7.5ms | 2.7 / 1.9ms | 约 3-4 倍 |
| MANY stored Range 1MB | 4.5-5.1ms | 1.3-1.7ms | 约 3 倍 |
| MANY deflated Range 20-21MB | 11.4ms | 7.3-7.5ms | 约 1.5 倍 |
| ZIP64 stored Range 1MB | 16.5ms | 1.6-2.0ms | 约 8-10 倍 |
| ZIP64 页按路径 | 1.5ms | 0.9-1.6ms | 约 1.2 倍 |
| PDF 页（缓存命中） | 每请求 57-60ms | 1.6-2.6ms | 约 25-30 倍 |
| PDF 页（未缓存首渲） | 57-60ms | 51-61ms（重启后首张 108.5ms） | 单页冷渲染仍为 Ghostscript 启动成本 |
| EPUB 页按路径 / `?page=20` | 7.1-7.3ms | 0.9-1.4 / 1.6-1.9ms | 约 5-7 倍 |
| 8K `/files` 冷 / 暖（4.2MB JSON） | 184.8 / 56.0ms | 189.7 / 53.1ms | 持平，瓶颈为 4.2MB JSON 序列化 |
| 8K 页按路径 | 15.5ms | 1.0ms | 约 15 倍 |
| 8K 页 `?page=4000` | 33.3ms | 5.5ms | 约 6 倍 |

并发吞吐（同一实例，2s 压测）：

| 场景 | 1 线程 | 4 线程 | 8 线程 |
| --- | --- | --- | --- |
| MANY 页按路径 rps | 943 | 2616 | 3366（基线 8 线程约 296） |
| MANY 页按索引 rps | 437 | 1109 | 1719 |
| 8K 页按路径 rps | 1222（基线 61） | 3026 | 3744（基线 4/8 线程约 66） |
| 8K 页按索引 rps | 210 | 459 | 624 |
| PDF 缓存页 rps | - | 1538（12 页轮转） | 1903（12 页）/ 2173（同页） |

上传基准（20MB 文件，4MB 分片，5 片，顺序上传，每片带 `X-Chunk-Sha256`）：

- init 响应 4.8ms；分片耗时 17.0 / 11.5 / 10.2 / 17.3 / 32.7ms，总分片 88.7ms，本机吞吐约 225MB/s（含每片 SHA-256 与整文件增量 SHA-256）；
- 最后一片返回 `complete:true, progress:100, checksumStatus:"verified", processTaskId` 与 handoff 下游任务；
- 对比基线：相同接口只返回 taskId/空对象，无 ETag/状态，无校验和校验，最后一片校验失败仍 200。

chunked 请求体限制验证：

- chunked 传输 JSON init（311 字节）→ 200；
- chunked 传输 32KB 分片 → 200 且响应 `chunkSha256` 与客户端一致；
- chunked 传输 13.8MB → 413 `Request Entity Too Large`（37ms 内中止，不再读完进入业务层）；
- 显式 `Content-Length` 13MB → curl 立即 413（stdx 引擎层，约 0.35ms）。

## 8. 验证结果

| 检查 | 结果 |
| --- | --- |
| `apps/server` `cjpm test --parallel 1 --timeout-each 120s --no-color` | 56/56 PASS（基线 55 + 新增上传反馈集成测试） |
| `packages/postgresql-driver` `cjpm test` | 89/89 PASS |
| 上传端到端 `upload_verify.py`（隔离实例） | 24/24 PASS |
| `apps/web` `pnpm typecheck` | PASS |
| `apps/web` `pnpm test`（vitest） | 6 个测试文件 / 27 个测试 PASS |
| `apps/mobile` `npx tsc --noEmit` | PASS |
| `apps/mobile` Jest | 环境既有问题：`@react-native/jest-preset` 的 ESM setup 未被转换，13 个套件启动即失败、0 测试运行；本轮未改移动端代码 |
| 静态守卫（deps/platform-isolation/package-layout/no-file-bridge/layering/new-tests/state-writes/docs-consistency） | 全部 rc=0，未新增违规 |
| `git diff --check` | 通过 |
| `tools/api-smoke/contract_check.py` | live 140 / OpenAPI 140，无差异 |

说明：`tools/check-image-decode.sh` 存在 2 处既存越界提示，与本轮改动无关。

## 9. 剩余不足与建议

1. **JSON 大列表仍是 CPU/带宽瓶颈**：8K 条目的 `/files` 返回 4.2MB JSON，暖 53ms、冷 190ms；MANY `/files` 约 860KB、暖 7.4ms。建议后续为 `/files` 增加分页/字段裁剪或流式 JSON，并让前端按页加载索引。
2. **PDF 未缓存页仍需 spawn Ghostscript**：冷渲染每页约 51-61ms（重启后首张 108.5ms），高并发首次翻阅会占满 CPU；当前靠按 key 锁与磁盘缓存避免重复渲染，建议增加渲染队列/进程池、预渲染下一批页，以及磁盘缓存容量/过期清理（当前 `./data/cache/archive/pdf` 无上限）。
3. **归档索引缓存为单进程内存缓存**：多实例部署各自构建；PDF 磁盘缓存是共享目录但无淘汰策略。若要多实例，建议改用共享索引存储或按内容哈希落盘。
4. **deflated ZIP Range 仍从流开始解压**：21MB 位置 7.3ms 已是 ZIP deflate 格式固有限制；若媒体 Range 频繁，考虑入库时对视频等大文件采用 stored 存储或旁路转存/独立文件区间。
5. **上传仍是串行 offset 代理**：与 S3 Multipart 相比，不支持并行乱序分片、ListParts、预签名直传、分片号语义和多算法校验；当前可改进方向是允许基于 `chunkIndex` 的独立分片临时文件（或幂等合并）以支持并行上传、引入 CRC32C/CRC32 校验、增加 abandoned upload 定时清理任务与上传会话过期策略。
6. **校验和协议范围**：整文件仅支持 SHA-256；分片校验头 `X-Chunk-Sha256` 可选（浏览器无 WebCrypto 时降级，但服务端仍返回 ETag）。若要兼容 S3 客户端生态，可扩展多算法及完整对象校验头。
7. **响应格式不一致**：`/api/admin/taskpool/:taskId` 详情仍是裸 task JSON（无统一 `data` 包裹），为保持契约未改；ignite 超限 413 在显式长度路径为纯文本 `The content too large.`（stdx），chunked 路径为 `Request Entity Too Large`（ignite），均为 413 但文案不统一，前端需按状态码处理。
8. **移动端与 Web 反馈链路**：服务端任务可见性修复后，现有 web/mobile 的 `/api/admin/taskpool/{id}` 轮询与 SSE 路径可被普通上传者使用，无需改路由契约；但移动端上传仍依赖轮询/SSE 组合，且移动端 Jest 环境本身需要修复 preset 配置后才能补回归测试。

## 10. 改动文件清单

- 归档/FFI/EPUB：`apps/server/src/infrastructure/archiveindex/{archive_package_index.cj,zip_package_index_builder.cj}`、`apps/server/src/infrastructure/archivehandler/{archive_handler.cj,epub_handler.cj,folder_handler.cj,indexed_archive_handler.cj,pdf_handler.cj,zip_indexed_entry_reader.cj}`、`apps/server/src/contexts/archive/interfaces/http/archive_controller.cj`、`packages/archive_ffi/src/main.cj`、`packages/epub/src/epub.cj`。
- 上传/任务：`apps/server/src/contexts/asset/interfaces/http/asset_upload_controller.cj`、`apps/server/src/contexts/task/application/upload_handoff_service.cj`、`apps/server/src/contexts/task/domain/task_runner_context.cj`、`apps/server/src/contexts/task/interfaces/http/taskpool_controller.cj`、`apps/server/src/infrastructure/kv/task_group_kv_store.cj`、`apps/server/src/routes/api/{assets.cj,taskpool.cj}`、`apps/web/src/lib/services/chunked-upload-service.ts`、新增 `apps/server/src/integration/upload_feedback_integration_test.cj`。
- 依赖/引擎：`apps/server/cjpm.toml`、`apps/server/cjpm.lock`、新增 `third_party/ignite/**`（含 `PATCHES.md`）与 `third_party/brotli_middleware/**`。
- 文档：本报告 `docs/large-file-upload-feedback-audit-2026-12-18.md`。
