# Issue #27 自查与审查

## 结论

通过。变更范围限定在 extension 测试基座、测试、两侧 extension CI 与文档；生产代码
只有一处比较器 bug 修复（由新增测试暴露）。本地 `pnpm test` 61/61、
`pnpm run typecheck`、`pnpm run build` 均通过（构建结果附后）。

## 变更清单

| 文件 | 类型 | 说明 |
| --- | --- | --- |
| `apps/extension/test/fakes/chrome.ts` | 新增 | storage/tabs/runtime/messaging/alarms/action fake |
| `apps/extension/test/fakes/fetch.ts` | 新增 | fetch/SSE 响应与请求记录 |
| `apps/extension/test/background-harness.ts` | 新增 | 加载真实 `background.js`、测试出口、`waitFor` |
| `apps/extension/test/fixtures/message-protocol.json` | 新增 | popup 消息/队列持久化/SSE v2 六类 payload |
| `apps/extension/test/background.test.ts` | 新增 | 19 例事件/ badge/auto-close/SSE 连接 |
| `apps/extension/test/background-logic.test.ts` | 新增 | 18 例纯逻辑与 SSE 分帧 |
| `apps/extension/test/message-protocol.test.ts` | 新增 | 10 例协议 fixture 与跨模块 roundtrip |
| `apps/extension/test/lib-chrome.test.ts` | 新增 | 14 例 lib 层 chrome/URL/tabs/settings |
| `apps/extension/vitest.config.ts` | 新增 | Node 环境、`~`/`@` alias、只收 `test/**/*.test.ts` |
| `apps/extension/package.json` | 修改 | `test`/`test:watch` 脚本 + vitest devDependency |
| `apps/extension/pnpm-lock.yaml` | 修改 | vitest 及其传递依赖（+932 行） |
| `apps/extension/background.js` | 修改 | 1 行：`pickLatestEntryByUrl` 比较器 `b.createdAt` → `a.createdAt` |
| `.gitea/workflows/extension.yaml` | 修改 | install 后新增 `pnpm test` step |
| `.github/workflows/extension.yml` | 修改 | 同上 |
| `docs/issues/27/*` | 新增 | 需求/设计/测试/审查 |
| `docs/testing-roadmap.md` | 修改 | extension 现状/§4.3/Phase 2B 回填 |

## 正确性

- 测试加载的是 **真实 `background.js`**，不是复制品；epilogue 只读引用既有函数。
  任何函数改名为不存在标识符时，加载即抛 `ReferenceError`，不会静默假绿。
- 断言观察的是跨上下文行为：`chrome.storage` 最终内容、badge 调用与颜色、tabs
  remove/create、fetch URL/Authorization、alarm 创建。没有对内部实现细节做白盒断言
  以外的假设（epilogue 暴露的纯函数除外，其行为本身是 issue 要锁定的）。
- 协议 fixture 字段与服务端 `buildTaskStreamData` 对齐（`v`/`event_type`/`task`/
  `stream.log_tail`/`log_delta`/`log_bytes`/`mode`），结果字段使用生产解析器
  （`task_id`、`callback_task_id`、`scan_task_id`、`archive_id`）。
- 跨模块 roundtrip：popup zustand store 写 `lanlu_download_queue` → background
  `readQueueEntries` 读回，锁定两端共享 schema。

## 错误处理

- `createFakeFetch` 对未配置 URL 直接抛错；任何测试泄漏到真实网络都会失败。
- fake storage 支持注入一次性 `runtime.lastError`，覆盖 `chromeCall` 的 reject 分支。
- `waitFor` 有 3s 上限并带描述；异步 fire-and-forget 路径不会无限等待。
- SSE 用例结束调用 `closeAllSseConnections()`；重试 timer 不会跨用例泄漏。
- 审查中发现并修正的**测试基座缺陷**：fake `storage.get` 原先在调用 callback 前就
  清掉了 `lastError`，会让 `chromeCall` 错误分支假通过。已改为在 callback 期间保留、
  callback 后清理。

## 安全

- fixture/测试 token 均为 `test-token` 等哑值；已对新增文件做 `token|secret|password`
  字面量与 `ghp_`/`glpat-`/`Bearer <literal>` 扫描，无命中（断言中的 `Bearer ${...}`
  是运行时拼接）。
- 无真实浏览器、无网络请求、无凭据文件；不提交 `build/`、`.plasmo/`、
  `node_modules/`、`*.tsbuildinfo`（均在 ignore 中，`git status` 已确认）。
- `new Function` 执行的是仓库自身 `background.js` 文本，不引入外部脚本。

## 性能

- 用例本身约 2.6s；Vitest 进程启动/prepare 使墙钟约 40s（本机首次更慢）。
- completed 路径内部 200/700ms 读详情重试被 harness 钳制到 ≤5ms，套件无真实等待。
- extension CI job 原为 install + build + typecheck（run 2469 实测约 29s + 安装）；
  新增测试预计增加 <1min，未新增 job、未改变单 runner 串行拓扑。

## 兼容性

- `vitest@^3.2.7` 的 `engines` 为 `^18 || ^20 || >=22`，与 CI 钉死的 Node 20.18.1
  兼容（刻意避开要求 `^20.19` 的 v4）。
- `pnpm-lock.yaml` 由 pnpm 10.33.0 生成，无 registry URL 固化；Gitea（npmmirror）与
  GitHub（默认 registry）都可 `--frozen-lockfile`。
- `tsconfig` 的 `**/*.ts` 已覆盖测试与 `vitest.config.ts`；`tsc --noEmit` 通过。
- `plasmo build` 入口不变，测试代码不会打进扩展产物；构建通过。
- 未改 extension workflow 触发条件：PR 仍由 `build.yaml` 的 `pull_request` 承担，
  extension job 在分支/nightly push 时执行，避免单 runner 队列新增第二个 run。

## 剩余风险

| 风险 | 说明/后续 |
| --- | --- |
| fake Chrome 语义不完整 | 不模拟权限、配额、窗口、service worker 生命周期；`onStartup`/alarm 只是事件入口，worker 被杀后重启的真实时序仍需 Phase 4 E2E |
| epilogue 与函数名耦合 | 改名会红（预期），但修测试时需同步更新 harness 列表 |
| SSE 重试只验证一次 HTTP 500 | 未验证指数/固定退避时长（被钳制），也未覆盖长期断网 |
| popup 字面量锁 | `PopupApp.tsx` 改协议时需要同步 fixture/background/测试，属有意约束 |
| PR 门禁未包含 extension 测试 | extension workflow 仍是 push-only；若要让 PR required 检查覆盖它，需要把 extension 组接进 `build.yaml`（另开 issue，避免本 issue 改变 CI 拓扑） |
| 首次运行 vitest prepare 较慢 | runner 冷启动可能 1–2min；测试步骤放在 install 之后、build 之前，失败可尽早暴露 |

## 审查清单

- [x] diff 只含 issue 相关文件；无构建产物/数据/凭据。
- [x] 生产行为变更仅 1 行 bug 修复，并有回归用例。
- [x] 测试失败先于修复（`ERR_PNPM_NO_SCRIPT` → 61 例；比较器用例修复前红）。
- [x] typecheck/build/测试在 lane 内实际执行。
- [x] 两侧 CI 均加入测试步骤，YAML 缩进/命令与现有风格一致。
- [x] 文档记录假设、失败归因、复现命令与回滚方式。
