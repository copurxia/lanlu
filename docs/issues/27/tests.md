# Issue #27 测试用例与执行记录

## 测试基座

| 组件 | 位置 | 作用 |
| --- | --- | --- |
| Chrome API fake | `apps/extension/test/fakes/chrome.ts` | storage/tabs/runtime/messaging/alarms/action；callback 异步语义 + `storage.onChanged` |
| fetch/SSE fake | `apps/extension/test/fakes/fetch.ts` | 记录请求、未配置 URL 直接抛错；JSON / `text/event-stream` 响应、多 chunk 流 |
| background harness | `apps/extension/test/background-harness.ts` | `new Function` 加载真实 `background.js`，注入 fake chrome/fetch，追加只读测试出口；`setTimeout` 钳制 ≤5ms；`waitFor` 轮询最终状态 |
| 协议 fixture | `apps/extension/test/fixtures/message-protocol.json` | popup→background 消息、zustand persist 队列、服务端 SSE v2 六类事件 |

运行环境：Node（本机 v24.22.3；CI 钉 20.18.1）、pnpm 10.33.x、Vitest 3.2.7
（`engines: ^18 || ^20 || >=22`）。

## 失败测试先行（red）

改动前 extension 没有 test script：

```text
$ cd apps/extension && pnpm run test
ERR_PNPM_NO_SCRIPT  Missing script: test
Command "test" not found.
exit 1
```

基线（改动前）其它门禁：

```text
$ pnpm run typecheck   # exit 0
$ pnpm run build       # exit 0（Finished in 96682ms）
```

## 用例清单（61 例）

| 文件 | 例数 | 覆盖 |
| --- | --- | --- |
| `test/background.test.ts` | 19 | 监听器注册/alarm 创建；`lanlu_poll_now` 响应与未知消息；badge 决策表（队列 running/completed/failed、状态缓存 saved/not_saved/error、未配置、非 http、tab 不存在）；onInstalled/onStartup/storage.onChanged；tabs.onActivated/onUpdated；auto-close 开/关/标签页已消失；SSE 连接、done 清理、HTTP 500 重试；local→sync 设置回退 |
| `test/background-logic.test.ts` | 18 | 状态映射、进度钳制、日志摘要/截断、四类 task result 解析器、server URL/source candidates、队列最新条目选择、SSE 流 key、missing-tab 错误识别、SSE 分帧（跨 chunk/CRLF/注释/多行 data/EOF 尾事件/异步 handler） |
| `test/message-protocol.test.ts` | 10 | popup 消息 fixture 双向字面量锁；zustand persist 队列 fixture 读取；popup zustand 写入 → background 读取 roundtrip；服务端 SSE v2 payload 六类事件应用到队列（progress/completed/awaiting-scan/callback/scan/failed） |
| `test/lib-chrome.test.ts` | 14 | `chromeCall/chromeCallVoid`（lastError/同步抛错）；settings 读取/默认值/非法值/sync→local 迁移/保存清理；`createChromeStorage`；tabs current/left/right、无活动页、openInNewTab、chrome 缺失；URL 归一化与候选 |

验收核心：`background.test.ts` + `message-protocol.test.ts` 直接覆盖 background
service worker 的消息、badge、SSE、存储队列与自动关闭逻辑，全程 fake 浏览器 API，
不启动真实浏览器、不访问网络。

## 执行记录（green）

```text
$ cd apps/extension
$ pnpm install --frozen-lockfile   # Done in 7.7s，exit 0
$ pnpm test
 ✓ test/background-logic.test.ts (18 tests) 30ms
 ✓ test/background.test.ts (19 tests) 746ms
 ✓ test/lib-chrome.test.ts (14 tests) 94ms
 ✓ test/message-protocol.test.ts (10 tests) 1614ms
 Test Files  4 passed (4)
      Tests  61 passed (61)
   Duration  37.54s（其中 vitest 首次 prepare/collect 约 112s/11s，用例本身 2.48s）

$ pnpm run typecheck
tsc --noEmit  # exit 0

$ pnpm run build
🟢 DONE | Finished in 102602ms!  # exit 0（改动后；基线 96682ms）
```

## 迭代过程与失败归因

| 轮次 | 结果 | 归因/处理 |
| --- | --- | --- |
| 1 | 6 failed / 55 passed | ① SSE fixture 的 `detail.phase` 缺失，hydration 把 `phase` 覆写为空 → 补 fixture；② 未知消息 `sendMessage` 正常返回 `undefined`，JSON fixture 只能写 `null` → 测试按 `undefined` 断言并注明；③ lib 测试默认值期望被批量 token 脱敏脚本误改 → 恢复 `""`/`"abc"`；④ `pickLatestEntryByUrl` 生产比较器 bug（见下）；⑤ onInstalled/onStartup 监听器 fire-and-forget，断言需 `waitFor` |
| 2 | 2 failed / 59 passed | 生产 bug + 异步等待两处修正 |
| 3 | 61 passed | — |
| typecheck 首次 | 2 errors | `onStartup.emit()` 无参与 fake 类型 `[unknown]` 不符；`env.chrome.storage` 在 `Record<string, unknown>` 上不可索引 → 收紧 fake 类型并增加 `setStorage` 辅助 |

### 实施中发现并修复的生产缺陷

`background.js:188` 的队列条目排序比较器两个操作数都用了 `b.createdAt`：

```js
// before
hits.sort((a, b) => (b.updatedAt || b.createdAt || 0) - (a.updatedAt || b.createdAt || 0));
// after
hits.sort((a, b) => (b.updatedAt || b.createdAt || 0) - (a.updatedAt || a.createdAt || 0));
```

影响：条目缺少 `updatedAt`、只有 `createdAt` 时，比较器不满足反对称性，`Array#sort`
可能把较旧条目排在前面，导致同一 URL 的 badge 依据错误卡片。现有 popup 写入的条目
都带 `updatedAt`，所以线上未暴露；但 `pickLatestEntryByUrl` 的设计意图明确包含
`createdAt` 回退。该修复由 `background-logic.test.ts` 的 “selects the latest queue
entry” 用例锁定（修复前该用例红）。

## 稳定性控制

- 每个用例重建 fake chrome/fetch 环境；background 的顶层 `syncSseSubscriptions()`
  fire-and-forget 用 `waitFor` 观察最终状态，不用固定 sleep 断言。
- SSE completed 路径内部有 200/700ms 读详情重试，harness 把 `setTimeout` 钳制到
  ≤5ms；用例仍按真实调用链执行。
- `createFakeFetch` 对未配置 URL 抛错，杜绝真实网络；Authorization 断言只读内存记录。
- SSE 用例结束调用 `closeAllSseConnections()`，避免重试 timer 泄漏到后续用例。

## 复现命令

```bash
cd apps/extension
pnpm install --frozen-lockfile
pnpm test
pnpm run typecheck
pnpm run build
```
