# 引入 SolidJS 2 替换现有 React 前端评估

- 日期：2026-12-18
- 范围：`apps/web`（Next.js 16 + React 19 静态导出的 Web 前端）
- 不在范围：`apps/extension`（Plasmo + React 19）、`apps/mobile`（React Native 0.88）、`apps/desktop`（仓颉原生客户端）
- 性质：技术选型评估，不含代码改动

## 结论摘要

**结论：技术上可行，但现阶段不建议整站替换。** 建议先做低成本优化与可度量的 PoC；3–6 个月后复评。

| 维度 | 评估 |
| :-- | :-- |
| 迁移性质 | 不是 codemod，而是 **约 3.9 万行 TSX 的重写**（组件只运行一次、signal/store、effect 自动依赖追踪） |
| 应用内 Next.js 特性依赖 | 很浅：`output: 'export'` 静态导出、无 `'use server'`、无 RSC 取数、next-intl 实际未启用；仅 1 处 `next/headers` metadata |
| 主要第三方阻塞 | Radix UI（11 个包 / 40 个 ui 包装组件）、recharts、react-day-picker、sonner、qrcode.react 均为 React 专有，需逐个替换 |
| 预期收益 | 首屏 JS 约可减掉 React+Next 客户端运行时，粗略 **100–130KB gzip（约 25–35%）**，需 PoC 实测；运行时交互收益无现状证据 |
| 真实性能瓶颈 | 已记录的后端接口秒级延迟（如 `GET /api/tankoubons` 6.13s、`GET /api/search` 1.43s、过滤搜索 4–8s）远大于前端框架开销 |
| 迁移成本（粗估） | 100–180 人日（1 人 5–9 个月；2 人 3–5 个月），且现有自动化测试仅 6 个文件、2 个组件测试，回归风险高 |
| Solid 2 生态成熟度 | 核心 2026-11-17 才发 2.0.0（当前 2.0.5，12-06）；Router 2.0.1（11-20）；Kobalte 2.1.1（12-14，发布 4 天）；Testing Library 1.0 仍为 RC |
| 建议 | **暂不全量替换**；若性能/战略上要推进，先做 2–3 周独立 PoC（选 1 条路由），设量化 go/no-go 门槛；短期优先做包体瘦身与后端性能 |

---

## 1. 现状基线（`apps/web`）

### 1.1 技术栈

- Next.js `16.2.4`（App Router，`output: 'export'`，`trailingSlash: true`，静态导出到 `out/`）
- React `19.2.5` / react-dom `19.2.5`，TypeScript `6.0.3`，Tailwind CSS `4.2.2`
- UI：Radix UI（11 个 `@radix-ui/*` 包）+ shadcn 风格包装（`src/components/ui` 40 个文件）
- 其他：axios、date-fns、lucide-react、recharts、react-day-picker、sonner、qrcode.react、d3-cloud、class-variance-authority、clsx、tailwind-merge
- 测试：Vitest `5.1.1` + `@testing-library/react`；ESLint 9 + `eslint-config-next`
- 28 个 dependencies + 17 个 devDependencies（`apps/web/package.json`）

### 1.2 代码规模与结构（`apps/web/src`）

| 指标 | 数值 |
| :-- | --: |
| 文件总数 | 263（`.tsx` 154 / `.ts` 107） |
| 代码行数 | 54,595（TSX 39,203 / TS 15,392） |
| `'use client'` 文件 | 120 |
| 路由页面 / 布局 | 19 个 `page.tsx` / 5 个 `layout.tsx` |
| `components/` 下 TSX | 116 个文件，26,437 行 |
| `components/ui/` | 40 个文件（大部分为 Radix 包装） |
| `features/` + `components/reader/` | 12,168 行（阅读器是最大功能域） |
| `lib/` | 8,270 行（服务层，框架无关性较高） |
| 测试文件 | 6 个，共 637 行；其中仅 2 个组件测试（`unified-menu.test.tsx`、`SourceSelectFilter.test.tsx`），其余 4 个为纯函数/工具测试 |

最大文件（迁移高风险点）：

| 行数 | 文件 |
| --: | :-- |
| 2,896 | `src/components/reader/containers/ReaderPageContainer.tsx` |
| 2,210 | `src/app/(header)/tankoubon/page.tsx` |
| 1,237 | `src/app/(header)/settings/auth/page.tsx` |
| 1,081 | `src/app/(header)/HomePageClient.tsx` |
| 1,066 | `src/lib/services/archive-service.ts` |

### 1.3 React API 使用面（grep 命中行数，近似调用点）

| API | 命中行数 | Solid 2 对应关系 |
| :-- | --: | :-- |
| `useState` | 692 | `createSignal` / `createStore`，需逐处改写读写方式 |
| `useEffect` | 352 | `createEffect` / `onMount` / `onCleanup`（自动依赖追踪，取消依赖数组） |
| `useCallback` | 301 | 基本消失（组件只运行一次） |
| `useRef` | 187 | 变量 / 指令式 `ref` |
| `useMemo` | 170 | `createMemo`（或直接删除） |
| `forwardRef` | 52 | 不再需要（Solid 支持直接转发 ref） |
| `memo(` | 28 | 不再需要 |
| `Suspense` | 24 | 多为 Next 静态导出下 `useSearchParams` 的包裹约束，Solid 下可去掉；异步加载用 `<Loading>` / `<Errored>` |
| `createContext` / `useContext` | 9 / 13 | 保留概念，Provider 写法不同 |
| `createPortal` | 4 | `@solidjs/web` 的 `Portal` |
| `startTransition` | 4 | Solid 2 已移除该概念，由 `isPending` / 最新值语义替代 |
| `useSyncExternalStore` | 2 | 改写为 signal 订阅 |
| `useId` | 2 | `createUniqueId` |

合计约 **2,000+ 处 hooks 调用点**。Solid 与 React 的 JSX 外表相似但语义不同（组件体只执行一次、props 不可解构、闭包不随重渲染更新），**AI 或人工都容易把 React 习惯写成"能跑但错误"的 Solid 代码**，需要逐页回归验证。

### 1.4 Next.js 能力依赖其实很浅

- `next.config.js`：`output: 'export'`、`images.unoptimized: true`，无 middleware、无 rewrites、无 server 运行时。
- 源码中 **没有** `'use server'` 文件、没有 server actions、没有 RSC 取数；无 `'use client'` 的服务端文件仅 7 个，且都是 `layout.tsx` / `page.tsx` / metadata 外壳。
- Next API 使用量：`next/navigation` 22 处、`next/link` 17 处、`next/image` 11 处、`next/dynamic` 6 处、`next/headers` 1 处。
- `next-intl`：全仓库仅 `src/i18n.ts` 一个配置引用，`useTranslations` 命中 0 次；实际国际化由自定义 `LanguageContext` 承担 —— 属于可清理的闲置依赖。
- 静态导出 HTML 只是壳：`out/index.html` 可见文本约 86 字符（导航壳），`out/reader/index.html` 仅 `Loading...`；路由内容全在客户端拉取。因此 **SEO / RSC 首屏并非当前资产**，迁到 SPA 静态壳不会丢失实际内容。

### 1.5 构建、部署与静态服务

- 三个 CI（`.github/workflows/build.yml:433`、`.gitea/workflows/build.yaml`、`.cnb.yml`）执行 `pnpm run build`，并 `cp -r apps/web/out app/frontend/out`；`scripts/generate-brotli.mjs` 固定扫描 `out/` 生成 `.br`。构建产物路径是外部契约。
- 后端静态服务 `apps/server/src/contexts/system/interfaces/http/frontend_controller.cj`：
  - `servePath` 按文件/目录解析，目录补 `index.html`，找不到返回 404；
  - **没有 SPA fallback 到根 `index.html`**，因此需要每条路由存在 `<route>/index.html` 的目录结构（当前 Next 静态导出满足）；
  - 还存在仅服务 Next 的 `.txt` RSC payload 路由映射逻辑（迁移后成为死代码）。
- 若改用 Vite 纯 SPA 单 `index.html`，要么后端增加 history fallback（小改动，但要保留路径穿越防护），要么用 Solid 2 start mode 的 prerender-crawler 构建期预渲染生成逐路由 HTML。若把 Vite `outDir` 设为 `out`，可保持 CI 复制和 brotli 脚本兼容。

### 1.6 首屏包体基线（`.next/diagnostics/route-bundle-stats.json` + `out/` 估算）

| 路由 | 首屏原始 JS | gzip -9 估算 | chunk 数 |
| :-- | --: | --: | --: |
| `/tankoubon` | 1,290KB | 383KB | 30 |
| `/archive` | 1,261KB | 377KB | 30 |
| `/` | 1,258KB | 374KB | 30 |
| `/library` | 1,230KB | 367KB | 29 |
| `/settings/plugins` | 1,197KB | 356KB | 29 |
| 最小路由（如 `/settings/tags`） | 1,144KB | 338KB | 27 |

- 全量产物：`out/` 5.3MB；83 个 JS chunk 共 3.09MB 原始 / gzip 估算 911KB。
- 路由统计共 20 条（含 404）。首屏约 27–30 个 chunk 全部共享加载。
- 可辨识的框架代码：含 `react-dom` 标记的 3 个 chunk 合计原始 277KB / gzip 估算 86KB（其中 200KB 的单 chunk 基本是 react-dom；其余可能混有应用代码）；含 `__next` 标记的多块合计 gzip 估算约 70KB+（可能与本应用代码混在一起，不可简单相加）。
- 已知最大的单个懒加载块：`1142f9zikltc_.js` 382KB 原始（recharts + d3，仅统计页图表使用），不在大多数路由首屏内。

> 结论：换 Solid 2 最确定的收益是去掉 React/Next 客户端运行时（粗估 100–130KB gzip，占首屏 374KB 的 25–35%，上限估计）；剩余大头是 Radix 等 UI 依赖（首屏约 10 个 radix chunk，各 3–15KB gzip）、应用代码与 axios。收益存在，但不是数量级改善，需要 PoC 实测。

### 1.7 仓库活动与团队上下文

- 最近 90 天触及 `apps/web` 的提交仅 10 个；`git log` 中前端文件作者均为 `ai`（项目自带 "Vibe Coding Warning"）。
- `apps/extension` 与 `apps/mobile` 仍是 React 技术栈；只换 `apps/web` 无法去掉仓库对 React 的依赖与心智负担。

---

## 2. SolidJS 2 现状（2026-12-18）

Solid 2 已不是预览：**2.0.0 于 2026-11-17 发布稳定版**，当前最新 `2.0.5`（2026-12-06）。它是较大的架构更新：

- 核心拆包：`@solidjs/signals`（响应式核心）、`@solidjs/web`（Web 运行时）、`solid-js`（含 store）；
- 新编译器：默认使用 Rust + Oxc 实现的 `@solidjs/vite-plugin`（官方博客称相对 Babel 插件有 23x–355x 编译提速）；
- 异步进入响应式图：移除 `createResource` / `batch` / `startTransition` / `useTransition` / `produce` / `createMutable` / `on` / `createComputed`，改为 async memo + `isPending` / `latest` + `<Loading>` / `<Errored>` / `<Reveal>` 边界 + draft-first stores + 乐观 action；
- **SolidStart 被退役**：2.0 起由插件 `solid({ start: true })` 的 **start mode** 承接（默认 SPA 静态壳输出 `dist/client`；`ssr: true` 为流式 SSR；构建期预渲染通过 `prerender-crawler` 插件）。`@solidjs/start` v2 稳定版（2026-08-04）面向 Solid 1 维护；
- 路由：`@solidjs/router` 2.0（`2.0.1`，2026-11-20）与 Solid 2 配套，类型化路由。

### 2.1 关键包版本与状态（npm registry 查询）

| 包 | 最新版本 | 时间/状态 | 支持 Solid 2 |
| :-- | :-- | :-- | :-- |
| `solid-js` | 2.0.5 | 2026-12-06（2.0.0 于 11-17） | — |
| `@solidjs/web` | 2.0.5 | 2026-12-06 | — |
| `@solidjs/router` | 2.0.1 | 2026-11-20，peer `solid-js ^2.0.0` | 是 |
| `@solidjs/vite-plugin` | 3.0.1 | 2026-11-17，peer `vite ^8 || ^9` | 是（项目已有 vite 8.3.8 devDep） |
| `@kobalte/core` | 2.1.1 | 2026-12-14，peer `solid-js ^2.0.0` | 是（刚发布 4 天） |
| `solid-sonner` | 1.0.0 | peer `solid-js ^2.0.0` | 是 |
| `lucide-solid` | 1.94.0 | 2026-12-17 更新 | 可用（图标库） |
| `@solidjs/testing-library` | latest 0.8.10（Solid 1）；next 1.0.0-rc.2 | Solid 2 线仍是 RC | RC |
| `eslint-plugin-solid` | 0.20.1 | peer eslint 9/10 | 需按 Solid 模板规则重新配置 |
| `@tanstack/solid-query` | 5.108.8（peer solid ^1.6）；6.0.0-rc.6 | Solid 2 线在 RC | 本项目未使用 |
| `@solidjs/start` | 2.2.5 | 面向 Solid 1 维护 | SolidStart 已不再是 2.0 路径 |

CI 使用 Node `24.14.1`，满足新工具链（`@solidjs/vite-plugin` / start mode）要求；项目已有 Vite 8，工具链门槛低。

### 2.2 依赖替换映射

| 当前依赖 | Solid 2 方案 | 状态 / 工作量 |
| :-- | :-- | :-- |
| `react` / `react-dom` / `next` | `solid-js` / `@solidjs/web` / `@solidjs/router` / `@solidjs/vite-plugin`（start mode） | 替换路径明确；约 2,000+ hooks 调用点需重写 |
| `@radix-ui/react-*`（11 包，40 个 ui 包装） | `@kobalte/core` 2.1.1（无样式、可访问性原语） | **API 不同，40 个包装组件需重写**；键盘/焦点/障碍 aria 行为需回归验证；发布极新 |
| `lucide-react` | `lucide-solid` | 机械替换（约 83 处引用） |
| `sonner` | `solid-sonner` 1.0.0 | 已有 Solid 2 版本，用法近似 |
| `recharts` | 无直接 drop-in；可用 d3/SVG 自绘或社区 Solid 图表库 | 仅 1 处引用；顺带可解决 382KB 懒加载大块 |
| `react-day-picker`（2 处） | 基于 date-fns + 自定义日历 / Ark UI Solid / Kobalte 组合 | 需手写或引入组件；中低工作量 |
| `qrcode.react`（1 处） | `qrcode` 生成 dataURL/canvas | 很小 |
| `d3-cloud`、`axios`、`date-fns`、`clsx`、`cva`、`tailwind-merge` | 保留 | 框架无关 |
| `next-intl` | 删除（当前仅 1 个配置文件，未实际使用） | 清理项 |
| `next/link`、`next/image`、`next/dynamic`、`next/navigation`、`next/headers` | Router `A` / 原生 `img`（本就 unoptimized）/ 动态导入 + `<Loading>` / `useNavigate`、`useParams` 等 / Solid Meta 或 head registry | 语法层替换，涉及 17+11+6+22+1 处；App Router 分组布局需重排为 Router 布局路由 |
| `@testing-library/react`（2 个组件测试） | `@solidjs/testing-library` 1.0 RC | 需升级测试写法并补测试网 |
| `eslint-config-next` | `eslint-plugin-solid` + typescript-eslint | 规则需重建；失去 Next 专用检查 |

---

## 3. 迁移工作量与风险

### 3.1 为什么不是机械迁移

1. **执行模型变化**：React 组件每次状态变化重跑，Solid 组件体只执行一次。依赖 `useCallback` / `useMemo` / `memo` 的 499 处缓存与闭包写法需要重新判断；`useEffect` 352 处的依赖数组语义消失（自动追踪），容易引入无限循环或漏追踪。
2. **复杂状态**：692 处 `useState` 中，阅读器、上传、任务轮询、媒体网格等存在大量相互依赖状态与 ref；Solid 2 的 draft-first store 与 React setState 批处理/不可变更新模型不同，Big-Bang 改写容易出竞态。
3. **巨型组件**：`ReaderPageContainer.tsx` 2,896 行、`tankoubon/page.tsx` 2,210 行，原样翻译只会把复杂度带进新框架，建议先拆再迁。
4. **UI 原语重写**：40 个 ui 包装组件覆盖对话框、下拉、选择、Toast、Tabs、Popover 等，是全站交互基础；Kobalte 2.1.1 仅发布 4 天，需重点做键盘与无障碍回归。
5. **测试安全网薄弱**：6 个测试文件、2 个组件测试、无 E2E；19 条路由、阅读器手势、分块上传、鉴权 step-up 等几乎只能人工验收。

### 3.2 粗估工作量（工程估算，非承诺）

| 阶段 | 内容 | 人日（估） |
| :-- | :-- | --: |
| 0. PoC | 独立 Vite+Solid 2 应用挑 1 条路由（建议 `/settings/stats` 或 `/library`），接通构建输出/部署与指标采集 | 10–15 |
| 1. 基础设施 | start mode / Router 2 路由与布局、主题/语言/Auth/ServerInfo Context、Kobalte UI 套件（40 组件）、Vitest + Testing Library、ESLint、CI 输出路径、后端 SPA fallback 或预渲染产物 | 25–40 |
| 2. 服务与 hooks 适配 | `lib/` 基本可复用；React hooks 封装（含 `common-hooks`、`use-app-back`、虚拟化等）重写 | 10–15 |
| 3. 页面迁移 | 19 条路由；settings/login/library/source 等低风险页 + home/archive/tankoubon 核心页 + 阅读器（12,168 行） | 50–90 |
| 4. 验证与回归 | 视觉对比截图（建议 Playwright 快照）、交互走查、性能对比、缺陷修复尾巴 | 20–40 |
| **合计** | | **约 100–180 人日** |

按 1 人全时 5–9 个月；2 人并行 3–5 个月，另加 2–3 个月稳定期。期间基本冻结 `apps/web` 新功能，否则双线维护会持续冲突。

### 3.3 主要风险

| 风险 | 说明 | 缓解 |
| :-- | :-- | :-- |
| 生态太新 | Solid 2 稳定仅 1 个月；Kobalte 2.x 刚发；Testing Library 1.0 RC；部分周边库仍在 Solid 1 | 只用于 PoC，等 3–6 个月生态稳定再决策 |
| 第三方替换缺口 | Radix/recharts/react-day-picker 无官方 Solid 2 对应 | UI 套件与日期/图表组件预算单列；图表可用原生 SVG/d3 |
| 行为回归 | 无 E2E / 少组件测试，阅读器与上传链路复杂 | 迁移前补 Playwright 冒烟与关键路径测试；按页灰度 |
| AI 代码生成串味 | 仓库提交均为 AI 生成；Solid 2 与 React 及 Solid 1 写法差异大（如 `createResource` 已删除） | 在 AGENTS/CLAUDE 指引中固定 Solid 2 手册与迁移规则，评审时检查 |
| 构建/部署契约变化 | 后端无 SPA fallback、CI 依赖 `out/` 与 brotli 脚本 | Vite `outDir: 'out'` 保持产物路径；后端增加安全 fallback（保留路径穿越防护）或用 prerender-crawler 生成逐路由 HTML |
| 收益不达预期 | 首屏最多减约 1/3 gzip；交互收益需实测；真正慢在后端接口 | PoC 前先定义指标与门槛；先做 Next 内优化 |

---

## 4. 收益侧评估

### 4.1 可预期收益

- **运行时体积**：去掉 React/ReactDOM 与 Next 客户端运行时（粗估 100–130KB gzip，首屏 374KB 的 25–35%）。Solid 2 核心运行时较小，但应用侧主要体积来自 Radix 替代品、axios、图标与业务代码，首屏仍在约 240–280KB gzip 量级。
- **交互性能**：细粒度更新在媒体瀑布流、阅读器翻页/预加载、任务列表高频轮询等场景可能减少无效渲染与长任务；但仓库内没有当前 React 渲染瓶颈的 profile/INP 数据，收益目前只是合理预期，不能作为决策依据。
- **开发体验**：去掉 `useMemo`/`useCallback`/`memo` 与依赖数组；async 进入响应式图（`<Loading>`/`<Errored>`、`isPending`、乐观 action）对数据加载与乐观更新更简洁；新编译器构建更快。
- **顺带清理**：可删除闲置 `next-intl` 配置；recharts 懒加载 382KB 大块可借图表重写瘦身。

### 4.2 不应忽视的非收益

- 后端性能才是当前主要瓶颈：`docs/performance-fix-plan.md` 记录 `GET /api/tankoubons` 6.13s、`GET /api/search` 1.43s、过滤搜索 4–8s；换前端框架不会改变这些数字。
- 当前静态导出 HTML 几乎无内容（首页壳约 86 字符），换 SPA 静态壳不会损失 SEO 资产。
- 扩展与移动端继续使用 React，团队仍需维护 React 技能与两套范式。

---

## 5. 建议方案

### 5.1 决策建议：现在不替换，但保留技术选项

**不推荐在本季度做整站 React → SolidJS 2 替换。** 理由按权重排序：

1. 收益上限有限（约 25–35% 首屏 gzip）且运行时收益未经验证，而真实瓶颈在后端接口；
2. 成本与风险高：3.9 万行 TSX 重写、约 2,000+ hooks 调用点、40 个 UI 原语重写、2,896 行阅读器容器、自动化回归网近乎空白；
3. Solid 2 生态刚满月，UI/测试周边仍在快速迭代；
4. 只替换 Web 端无法消除 React 维护成本，反而在仓库里增加第二套 UI 范式，AI 辅助开发串味风险明显；
5. 当前前端改动频率低（90 天 10 个提交），投入 3–5 个月冻结功能换取的收益不成比例。

### 5.2 如果目标是"更快"，先做 2 周低成本验证（推荐立即做）

在决定是否引入 Solid 之前，先量化并优化真正影响体验的部分：

1. **测量**：在低端设备/节流网络下采集首页、归档、阅读器的首屏 JS 执行、长任务与 INP，确认 React 运行时占了多少真实时间；记录基线。
2. **Next 内优化**（预期 ROI 更高）：
   - 移除闲置 `next-intl` 配置与依赖；
   - 分析 30 个首屏共享 chunk，收紧 `next/dynamic` 边界（当前已在 `HomePageClient`/`archive`/`settings` 做了部分动态导入，可继续排查 Radix 包装与 lucide 图标）；
   - 图表/词云等重依赖保持路由级懒加载，避免进入共享 chunk；
   - 配合后端性能计划（缓存、SQL 次数上限、并发治理），先解决秒级 API。
3. **设门槛**：只有当"前端框架运行时"被证明是主要瓶颈（例如交互/首屏延迟占比高、且优化后仍不达标），且 Solid PoC 达到预设收益（建议 ≥25% 首屏 gzip 下降 + 关键交互不劣于现状 + 迁移进度可接受），才启动替换。

### 5.3 若决定推进：分阶段落地

1. **PoC（2–3 周，独立分支/目录，不动现有应用）**
   - Vite 8 + `@solidjs/vite-plugin` 3.x start mode + `@solidjs/router` 2.x + `@kobalte/core` 2.x；
   - 选 `/settings/stats`（含图表与词云，可验证 recharts/d3-cloud 替换）或 `/library`（列表/滤波器），接通后端 API 与静态产物；
   - 用相同数据测首屏 gzip、长任务/交互延迟、构建时间，并记录 3–5 个典型组件的迁移工时；
   - 验证静态部署方案（`outDir: 'out'` + 后端 SPA fallback 或 prerender-crawler）和 brotli 脚本。
2. **基础设施阶段（3–4 周）**
   - 路由/布局映射（`(header)` 分组 → 共享布局路由）、Context（Auth/Language/Theme/ServerInfo）、Kobalte UI 套件 40 组件、Vitest + `@solidjs/testing-library`、ESLint（`eslint-plugin-solid`）、CI 与产物路径；
   - 先补 Playwright 视觉/冒烟基线，覆盖 19 条路由与阅读器/上传关键链路。
3. **低风险页面**（4–5 周）：login、settings/*、library、source。
4. **核心页面与阅读器**（6–10 周）：home、archive、tankoubon、reader；阅读器与 tankoubon 建议先拆分巨型组件；采用构建开关/独立静态目录做可回滚切换，后端 API 契约不变。
5. **收尾**：移除 Next/React 依赖与 `next-intl`，清理后端 Next 专用 `.txt` 映射，更新文档与 AGENTS 指引；观察稳定期后删除旧前端产物路径。

### 5.4 复评时机

建议 **2027 年 Q2（3–6 个月后）** 复评，观察：

- Solid 2.x 小版本与 Router/Kobalte 稳定性；
- `@solidjs/testing-library` 1.0 稳定版、Storybook/周边生态是否跟上；
- 仓库前端需求是否明显增长（若 Web 进入功能密集期，更应避免一次性重写）；
- 当前 Next 优化后的真实性能瓶颈是否转移。

---

## 6. 数据来源

- 仓库现状：`apps/web/package.json`、`apps/web/next.config.js`、`apps/web/src`（统计截至 2026-12-18）、`apps/web/.next/diagnostics/route-bundle-stats.json`、`apps/web/out/`
- 后端静态服务：`apps/server/src/contexts/system/interfaces/http/frontend_controller.cj`
- CI/构建：`.github/workflows/build.yml`、`.gitea/workflows/build.yaml`、`.cnb.yml`、`apps/web/scripts/generate-brotli.mjs`
- 性能背景：`docs/performance-fix-plan.md`
- Solid 2 官方发布与文档：
  - https://www.solidjs.com/
  - https://solidjs.com/blog/solid-2-0-rc-the-big-reveal
  - https://docs.solidjs.com/guides/choose-a-rendering-mode/
  - https://github.com/solidjs/solid-start/discussions/2281（SolidStart v2 稳定版，2026-08-04）
- 版本与 peer 依赖：npm registry（`registry.npmjs.org/<pkg>`，查询于 2026-12-18）：solid-js 2.0.5、@solidjs/router 2.0.1、@solidjs/vite-plugin 3.0.1、@kobalte/core 2.1.1、solid-sonner 1.0.0、@solidjs/testing-library next 1.0.0-rc.2、eslint-plugin-solid 0.20.1 等
