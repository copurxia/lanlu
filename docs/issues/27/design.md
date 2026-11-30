# Issue #27 方案设计

## 最小变更方案

### 1. 不重构生产代码，直接加载真实 `background.js`

`apps/extension/background.js` 是 Plasmo 的 MV3 service worker 入口（无 import/export，
顶层注册 `chrome.*` 监听器）。为 0 测试而把 1160 行拆模块，会同时改变构建、打包与
事件注册时机，风险高于收益。方案：

```text
test/background-harness.ts
  readFileSync(background.js)
  new Function("chrome", "fetch", "setTimeout", "clearTimeout", "console", source + epilogue)
  ├─ chrome/fetch/timers 由测试注入（Node 不触真实浏览器/网络）
  └─ epilogue 把既有内部函数挂到 globalThis.__lanluBackgroundApi 后立即删除
```

- epilogue **只读**引用既有函数名（`statusFromEntry`、`handleSseEvent`、
  `readSseStream`…），不新增生产导出、不改 background.js 一行。
- 函数名漂移会让 `new Function` 执行时抛 `ReferenceError`，所有套件立即红，不会静默。
- `setTimeout` 钳制到 ≤5ms：SSE completed 流程内部有 `200ms/700ms` 读详情重试，
  测试无需等待真实退避，但仍保留异步顺序。
- 顶层 `syncSseSubscriptions()` 的 fire-and-forget 由 `waitFor()` 轮询最终状态吸收。

### 2. 浏览器 API fake（`test/fakes/chrome.ts`）

| API | 覆盖行为 |
| --- | --- |
| `chrome.storage.local/sync` | callback 形式 `get/set/remove`；`get` 支持 string/array/object/null；set/remove 后异步触发 `storage.onChanged(changes, area)`；可注入一次 `runtime.lastError` |
| `chrome.storage.onChanged` | `FakeEvent.emit` 支持异步监听器（背景监听器内部 fire-and-forget） |
| `chrome.runtime` | `onInstalled/onStartup/onMessage`、`sendMessage`（模拟 sendResponse）、可变 `lastError` |
| `chrome.tabs` | `query/get/create/remove` + `onActivated/onUpdated`；维护标签页顺序/active；remove 不存在的 id 时设置 `"No tab with id"` lastError |
| `chrome.alarms` | `create` 记录参数、`onAlarm` 分发 |
| `chrome.action` | `setBadgeText/setBadgeBackgroundColor` 记录调用 |

fake 不实现权限、窗口、序列化配额等与 issue 无关的语义；测试只断言 background
可观察的调用与 storage 内容。

### 3. fetch / SSE fake（`test/fakes/fetch.ts`）

- `createFakeFetch(handler)` 记录所有 `{url, init}`，未匹配 URL 直接抛错，防止测试
  意外走真实网络。
- `jsonResponse(body, status)` 构造 JSON 响应（含错误状态）。
- `sseResponse(events)` 把 `{event,data}` 拼成 SSE 文本并包成 `Response`；background
  只用 `resp.ok/resp.body.getReader()`，与真实 fetch 一致。
- `readSseStream` 的分帧边界另用多 chunk `ReadableStream` 单测（CRLF、注释、
  多行 data、EOF 尾事件）。

### 4. 测试矩阵

| 文件 | 覆盖 |
| --- | --- |
| `test/background.test.ts` | 监听器注册、alarm、poll_now 消息、badge 决策表、onInstalled/onStartup、tabs.onActivated/onUpdated、storage.onChanged、SSE 连接/done/重试、auto-close |
| `test/background-logic.test.ts` | 状态映射、进度钳制、日志摘要、结果解析器、URL candidate、队列选择、SSE 分帧 |
| `test/message-protocol.test.ts` | popup→background fixture、queue 持久化 fixture、服务端 SSE v2 payload fixture × 5 类事件、popup/background 两侧字面量锁 |
| `test/lib-chrome.test.ts` | `chrome-api`、`storage`（sync→local 迁移）、`chrome-zustand-storage`、`tabs`、`url`；zustand 队列写入与 background 读取的跨模块 roundtrip |

测试数量目标 ≥40 例；核心验收由 `background.test.ts` + `message-protocol.test.ts` 满足。

### 5. 消息协议 fixture

`test/fixtures/message-protocol.json`：

```json
{
  "popupToBackground": { "pollNow": { "request": {"type": "lanlu_poll_now"}, "response": {"ok": 1} } },
  "storage": { "queueKey": "...", "persistedQueue": { "state": {"entries": [...]}, "version": 1 } },
  "sse": [
    { "name": "download-progress", "kind": "download", "streamEvent": {...}, "detail": {...}, "expected": {...} },
    { "name": "download-completed", ... },
    { "name": "callback-completed", ... },
    { "name": "scan-completed", ... },
    { "name": "download-failed", ... }
  ]
}
```

fixture 字段严格使用服务端 `buildTaskStreamData` 的输出命名：`v/event_type/task/stream`
与 `stream.log_tail/log_delta/log_bytes/mode`；任务结果解析字段锁定生产代码使用的
`task_id`（下载→扫描）、`callback_task_id`（下载→回调）、`scan_task_id`（回调→扫描）、
`archive_id`（扫描→归档）。

### 6. CI 接入（两侧既有 workflow，不新增触发）

| 文件 | 变更 |
| --- | --- |
| `.gitea/workflows/extension.yaml` | install 后新增 `Test extension`: `cd apps/extension && pnpm test` |
| `.github/workflows/extension.yml` | 同上 |

保持 `on: [push]` 不变：PR 的 required 门禁仍由 `build.yaml` 的 `pull_request` 承担，
extension workflow 在分支/nightly push 时验证测试。单 runner 队列下不增加第二个 job。

### 7. 依赖

- `vitest@^3.2.4`（devDependency）。v4 的 `engines` 要求 Node `^20.19`，而 CI 钉
  20.18.1，会直接装不上/运行失败。
- `package.json` 增加 `test`/`test:watch` 脚本；`pnpm-lock.yaml` 同步。
- `vitest.config.ts`：`environment: "node"`，`~`/`@` alias 指向 `src`，只收
  `test/**/*.test.ts`，15s 超时。

## 涉及文件

- 新增：`apps/extension/test/**`、`apps/extension/vitest.config.ts`、`docs/issues/27/*`。
- 修改：`apps/extension/package.json`、`apps/extension/pnpm-lock.yaml`、
  `.gitea/workflows/extension.yaml`、`.github/workflows/extension.yml`、
  `docs/testing-roadmap.md`（回填 extension 行与执行证据）。
- 不修改：`apps/extension/background.js`、`src/**`、server/contracts、其他 workflow。

## 替代方案

| 方案 | 不采用原因 |
| --- | --- |
| 把 background.js 拆成 `src/background/*.ts` 并导出函数 | 改变打包入口与事件注册时机，需重新验证 Plasmo MV3 产物；issue 只要求测试 |
| 用 jsdom + 真实 `chrome` polyfill | 没有官方 MV3 runtime；polyfill 与真实行为差异大，且增加重依赖 |
| 用 Jest + jsdom | 与现有 ESM/TS 工程更远；Vitest 已能直接用 Node + TS + alias |
| Playwright 加载扩展 | issue 明确列为非目标（Phase 4） |
| 只测 `src/lib/*.ts` 纯函数 | 碰不到 SSE/badge/message/auto-close 这些核心 background 逻辑，无法满足验收 |
| 把 SSE 流程拆成独立可注入模块 | 需要改生产代码；本方案已能通过 fake fetch 驱动真实流程 |

## 回滚

- 改动全部是新增测试/配置 + CI 两个 step；`git revert` 单个 commit 即可恢复原
  “只 build + typecheck”的门禁。
- 删除 `vitest` devDependency 与 lockfile 变更不会影响运行时产物。
- 若 Vitest 在 runner 上出现环境问题，可先把两侧 CI 的 test step 改为 `continue-on-error`，
  再单独修；测试文件本身不影响 `plasmo build`。

## 兼容性与安全

- 测试只在 Node 中运行；fake fetch 对未配置 URL 抛错，保证不访问网络。
- fixture/测试中的 token 均为 `test-token` 之类的哑值，不含真实凭据。
- 断言 Authorization header 只出现在内存中的 fake fetch 记录，不写日志/文件。
- `tsc --noEmit` 覆盖 `test/**/*.ts`；`plasmo build` 的入口只有 popup/background，
  不会把测试代码打进扩展产物。
- 保持 pnpm 10 + `--frozen-lockfile` 可复现；锁文件由 `pnpm add -D` 生成，不手改。
