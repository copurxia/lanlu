# Issue #27 需求分析（Phase 2B-extension：单测从 0 到 1）

来源：`docs/testing-roadmap.md` §4.3 extension 行 / Phase 2B 矩阵。issue：#27。

## 问题

extension 目前 **0 例测试**，CI（`.gitea/workflows/extension.yaml`、
`.github/workflows/extension.yml`）只做 `build` + `typecheck`。真正的业务逻辑集中在
`apps/extension/background.js`（约 1160 行 MV3 service worker）：

1. **MV3 事件编排**：`runtime.onInstalled/onStartup/onMessage`、`tabs.onActivated/
   onUpdated`、`storage.onChanged`、`alarms` 的注册与响应；service worker 被回收后
   依靠 `sse-sync` alarm 重新拉起同步。
2. **SSE 任务同步**：`fetch` 读取 `text/event-stream`，解析分帧（CRLF、多行 data、
   注释行、尾事件），按 `download/callback/scan` 三类任务把状态、进度、错误、
   `scanTaskId`、`archiveId` 写回队列。
3. **队列存储协议**：队列持久化在 `chrome.storage.local["lanlu_download_queue"]`，
   格式是 zustand persist 的 `{state:{entries:[]},version:1}`；popup 通过
   `storage.onChanged` 订阅同一份数据，background 通过串行 mutation chain 更新。
   消息协议只有 `popup → background` 的 `{type:"lanlu_poll_now"}`（background 返回
   `{ok:1}` 并立即刷新 badge/SSE 订阅）。
4. **badge 状态**：按队列条目/状态缓存把 `? ↓ ✓ !` 写到当前标签页的 action badge；
   设置未配置、非 http(s) 页面时清空。
5. **完成后自动关标签页**：`autoCloseTabOnComplete` 配置 + 任务 `completed` 时调用
   `chrome.tabs.remove`；`"No tab with id"` 视为成功，避免重复报错。

这些逻辑目前只能靠手工装扩展验证，改一行 `statusFromEntry` 或 SSE 解析就可能静默
回归。没有测试缝隙，也没有浏览器 API fake。

## 范围（issue 正文）

1. 浏览器 API fake（`chrome.storage/tabs/runtime/messaging`）。
2. background/service worker 关键逻辑单测（Vitest 或 Jest）。
3. 消息协议 fixture 锁行为。

## 验收标准

- [ ] ≥1 套件覆盖核心 background 逻辑（fake 浏览器 API，不触真实浏览器）。
- [ ] 接入 `.gitea` 与 `.github` 两侧 CI。

## 非目标

- 扩展 Playwright E2E（Phase 4）；不启动真实 Chromium/Firefox。
- 不重构 `background.js` 为模块；不改 SSE/badge/自动关闭的业务语义。
- 不为 popup React 组件写渲染测试（本轮只覆盖跨上下文协议与 background）。
- 不新增 CI 触发方式（extension workflow 仍是 `on: [push]`），不改变现有 job 拓扑。

## 边界与约束

- 测试必须跑在 Node 20（CI 钉死 20.18.1），不依赖浏览器或真实网络。
- 新增依赖只能是测试工具（Vitest），不得引入境外强依赖；Gitea runner 的 npm
  registry 已配置 npmmirror，GitHub 用默认 registry。
- `pnpm install --frozen-lockfile` 必须继续可用：新增依赖需同步更新
  `apps/extension/pnpm-lock.yaml`。
- `tsc --noEmit`（`pnpm run typecheck`）把 `**/*.ts` 都纳入，测试代码也必须过
  typecheck；`plasmo build` 不得因测试文件失败。
- 不提交 `build/`、`.plasmo/`、`node_modules/`、`*.tsbuildinfo`（均已被 ignore）。

## 关键假设

| 假设 | 依据 |
| --- | --- |
| 不重构 `background.js` 也能测内部逻辑：用 `new Function` 注入 fake `chrome/fetch` 并追加只读测试出口 | 该文件是无 import/export 的脚本，事件监听在顶层注册；测试出口只引用既有函数名 |
| fake API 的异步语义（callback + `storage.onChanged`）足以覆盖真实 Chrome 行为 | background 全部使用 callback 形式；测试只关心可观察结果 |
| SSE 分帧可用 Node 20 的 `ReadableStream`/`TextDecoder` 复现 | background 只用 `body.getReader()` 与 `TextDecoder` |
| `vitest@3.2.4` 兼容 Node 20.18.1 | registry `engines: ^18 || ^20 || >=22`；v4 要求 `^20.19`，会破坏 CI |
| 协议 fixture 用服务端真实字段命名（`log_tail`/`log_delta`、`task`、`stream`） | `apps/server/src/contexts/task/interfaces/http/taskpool_controller.cj` 的 `buildTaskStreamData` |
| CI 两侧只需要在既有 workflow 内加 test step | 验收写的是“接入 CI”，不是新增触发；新增 `pull_request` 会额外占用单 runner 队列 |

## 风险与处理

| 风险 | 处理 |
| --- | --- |
| 测试出口（epilogue）与 background.js 函数名漂移 | 引用不存在的函数会让加载直接抛错；`background-harness` 的测试会立即红 |
| fake chrome 与真实 Chrome 语义偏差导致假绿 | 只断言跨上下文可观察行为（storage 内容、badge 调用、tabs/tab remove、fetch 请求）；协议 fixture 来自服务端源码字段 |
| SSE completed 流程内部有 200/700ms 重试读详情，拖慢测试 | harness 把 `setTimeout` 钳制到 ≤5ms；测试只等最终状态，不断言真实时长 |
| service worker 的 fire-and-forget 异步在用例间泄漏 | 每个用例独立创建 fake 环境；结束时关闭 SSE 连接；断言用 `waitFor` 而非固定 sleep |
| 新增 devDependency 改变 lockfile 体积/解析 | 只加 vitest（及其传递依赖），`--frozen-lockfile` 在本地验证 |
| Gitea 单 runner 串行队列，extension job 变长 | 套件纯 Node、无网络、目标 <10s；不新增 job |
| 测试依赖 popup 源码字符串锁协议，重构 popup 文案可能误伤 | 只锁 `{ type: "lanlu_poll_now" }` 这一协议字面量，不锁外围代码 |

## 实施中发现并修复的缺陷

`background.js` 的 `pickLatestEntryByUrl` 排序比较器把第二个操作数也写成
`b.createdAt`（应为 `a.createdAt`）。当队列条目只有 `createdAt`、没有 `updatedAt`
时，比较器不满足反对称性，同一 URL 的“最新条目”选择可能错误，进而影响 badge 状态。
popup 正常写入的条目都带 `updatedAt`，因此线上未暴露，但该函数的设计意图明确包含
`createdAt` 回退。随本 issue 修复为 `a.createdAt`，并由
`test/background-logic.test.ts` 的 “selects the latest queue entry” 用例锁定。
