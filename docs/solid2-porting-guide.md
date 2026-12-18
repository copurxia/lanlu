# Solid 2 迁移移植指南（供迁移子任务使用）

本项目将 `apps/web` 从 React 19 + Next.js 静态导出迁移到 **SolidJS 2**（Vite 8 + `@solidjs/vite-plugin` 3 + `@solidjs/router` 2）。
全局替换已完成：`className=` → `class=`、`htmlFor=` → `for=`、`lucide-react` → `@lucide/solid`、`sonner` → `solid-sonner`、`'use client'` 已移除。
**迁移已收尾并移除了临时兼容层**：路由直接使用 `@solidjs/router` 的 `useLocation`/`useNavigate`，链接用原生 `<a href>`，图片用原生 `<img>`，动态导入用 `@solidjs/web` 的 `clientOnly`，props 拆分用 `solid-js` 的 `omit`。
**你负责把指定的 React 文件逐行语义等价地改写成 Solid 2 组件/hook，保持文件路径与导出 API 不变。**

## 1. 已就绪的基础设施（直接使用，不要重写）

- 构建/tsconfig：`apps/web/vite.config.ts`、`tsconfig.json`（`jsxImportSource: "@solidjs/web"`）
- 类型：JSX 类型从 `@solidjs/web` 导入 `JSX`；事件使用原生 DOM 事件类型（如 `MouseEvent`、`Event & { currentTarget: HTMLInputElement }`）。迁移已完成，`src/types/react-compat.d.ts` 已删除。
- 路由与资源（Solid 2 原生 API，无兼容层）：
  - `useNavigate()` 返回 `navigate(to, { replace?, scroll?, state? })`（也支持 `navigate(-1)`）
  - `useLocation()` 返回响应式 location，直接读 `location.pathname` / `location.search`
  - 查询参数：`const location = useLocation(); const searchParams = () => new URLSearchParams(location.search);`
  - 链接：直接写原生 `<a href="...">`（Router 2 自动拦截点击）
  - 图片：直接写原生 `<img>`；需要铺满时加 `absolute inset-0 h-full w-full`，首屏优先加载用 `loading="eager"`
  - 动态导入：`@solidjs/web` 的 `clientOnly(() => import('...'), { export: 'X', lazy: true })`，加载占位通过 JSX `fallback` prop 传入
- 上下文（已改写为 Solid，对象属性为响应式 getter）：
  - `useAuth()`：`{ token, user, isAuthenticated, userStatus, login, logout, refreshMe, ensureMe }`
  - `useLanguage()`：`{ language, setLanguage, t, messages }`
  - `useServerInfo()`：`{ serverInfo, serverName, loading, error, refresh }`
  - `useTheme()`：`{ theme, setTheme }`
  - `useConfirmContext()`：`{ confirm }`；`useConfirm()`（hooks/use-confirm.tsx）、`useToast()`（hooks/use-toast.ts）已迁移
  - **重要**：不要解构这些上下文对象里的非函数字段（如 `const { user } = useAuth()` 会丢失响应性）。改为 `const auth = useAuth();` 后在 JSX/派生里写 `auth.user`；函数字段（`login`、`t`、`setLanguage` 等）可解构。
- hooks：`@/hooks/common-hooks` 已迁移：
  - `useLocalStorage` 返回 `[Accessor<T>, setter]`（读取需 `x()`）
  - `useDebounce(valueAccessor, delay)` 返回 Accessor
  - `useToggle` 返回 `[Accessor<boolean>, toggle]`
  - `useWindowSize()` 返回 getter 对象（`size.width` 响应式；**不要解构**）
  - `useGridColumnCount()` / `useBreakpoint()` 返回 **Accessor**（调用 `gridColumnCount()`）
  - `useMounted()` 返回 `true`；`useDebounceCallback(fn, delay)` 返回防抖函数
- UI 原语（`src/components/ui/`）已改写为 Solid 兼容 API：`button`（含 `buttonVariants`）、`card`、`badge`、`input`、`label`、`textarea`、`skeleton`、`spinner`、`switch`、`checkbox`、`tabs`、`dialog`、`alert-dialog`、`confirm-dialog`、`avatar`、`collapsible`、`progress`、`slider`、`raw-image`、`select`、`sheet`、`dropdown-menu`、`popover`、`FeedbackHost`。用法与旧 shadcn/Radix 包装一致（`Button asChild` 仅简单 wrapper，遇到应尽量改调用点）。
  其余 UI（`base-media-card*`、`masonry-thumbnail-grid`、`media-card-actions*`、`tag-input`、`date-range-picker`、`calendar`、`search-input`、`pagination`、`html-renderer`、`unified-menu`）由各自子任务移植。
- 入口/路由：`src/main.tsx`、`src/app/router.tsx`、`src/app/AppProviders.tsx`、各 layout 已改写；页面模块保持原路径与原默认导出。

## 2. Solid 2 核心语义（与 React 的关键差异）

1. **组件只运行一次**（没有 re-render）。props 是响应式 getter：**不要解构 props 参数**，使用 `props.xxx`、`props.children`。
2. **不要使用 React hooks**。移除所有 `import ... from 'react' / 'react-dom'`、`'use client'`、`forwardRef`、`memo`。从 `solid-js` / `@solidjs/web` 导入。
3. **状态**：`const [x, setX] = createSignal(init)`；读取用 `x()`，写入 `setX(v)` 或 `setX(prev => next)`（setter 支持 updater 函数）；注意 Solid 2 的 `createSignal<T>(init)` 对泛型 `T` 要求 `init` 为 `Exclude<T, Function>`，泛型值若报 TS2769 可写 `createSignal<T>(() => init)`（惰性初始化重载）或 `as any`；
   简单对象/数组用 `createSignal` + 不可变更新即可；复杂嵌套状态可用 `createStore`（`setState(s => { s.a.b = 1 })` / 返回新对象），但**不必强求**。
4. **派生值**：`useMemo(fn, deps)` → `createMemo(() => ...)`（自动追踪依赖）；`useCallback(fn, deps)` → 普通函数；`useMemo(() => ({...}), [])/useCallback` 语义简化，避免不必要的 memo。
5. **副作用**：
   - 挂载一次 + 清理（原 `useEffect(fn, [])`）：`onSettled(() => { ...; return () => cleanup; })`（可返回清理函数；不能依赖 signal 变化重跑）。
   - 依赖变化重跑：推荐 `createEffect(() => [dep1(), dep2()], ([d1, d2], prev) => { /* side effect */; return cleanup; })`
     或单阶段 `createTrackedEffect(() => { const v = dep(); /* side effect */; return cleanup; })`。
     **注意**：createEffect 的 compute 阶段才追踪依赖；effect 阶段不追踪。异步回调里的读取不追踪；避免在 effect 内无条件写自己依赖的 signal 造成循环。
   - 数据加载典型写法：
     ```ts
     createTrackedEffect(() => {
       const id = props.id;
       let cancelled = false;
       setLoading(true);
       load(id).then((data) => { if (!cancelled) setData(() => data); })
         .catch((err) => { if (!cancelled) setError(String(err)); })
         .finally(() => { if (!cancelled) setLoading(false); });
       return () => { cancelled = true; };
     });
     ```
   - 事件监听/定时器清理可放在 `onSettled` 返回的 cleanup 或对应 effect cleanup 中；`onCleanup` 仅在库式场景使用。
6. **Ref**：
   - DOM ref：`let el: HTMLDivElement | undefined;` 然后 `<div ref={(node) => { el = node; }} />`（或 `ref={el}`，推荐回调赋值避免类型问题）。
   - 可变容器 `useRef(init)`：直接改成普通变量 `let x = init`，或 `const ref = { current: init }`（若跨函数读写）；不需要触发更新。需要在 JSX/派生中响应式读取时改用 signal。
   - 从父组件传 ref：Solid 自定义组件把 `ref` 视为普通 prop，可用 `props.ref`；不需要 `forwardRef`。
7. **Context（Solid 2 重要变化）**：`createContext<T>()` 无默认值形式直接返回 `T`（无 Provider 时抛错），可选上下文用 `createContext<T | null>(null)`；**Provider 就是 Context 本身**：`<Ctx value={...}>...</Ctx>`（**没有** `<Ctx.Provider>`）。value 不要用解构快照，使用 getter 对象或 signal。
   Solid 2 **没有 `splitProps`**：若要拆 props，使用 `omit(props, 'a', 'b')` 得到响应式 rest（`@solidjs/web` 也导出 `mergeProps`）。组件内部不要把 props 解构成局部变量（`const { a } = props` 会丢失响应性）。
8. **JSX 差异**：
   - 已全局替换 `class` / `for`。保留 class 字符串。
   - 文本输入事件：原生 `<input>`/`<textarea>` 的 `onChange` 请改为 `onInput`（我们的 `Input`/`Textarea` 包装已兼容 `onChange` 映射到 onInput，但原生标签必须手动改）。`<select>`/`checkbox` 保留 `onChange` 即可。
   - 不要再使用 React 的 `key` prop；列表渲染优先：
     ```tsx
     <For each={items()}>{(item, index) => <Row item={item} />}</For>
     ```
     列表优先使用 `<For>`（ESLint `solid/prefer-for` 为 error 级别，`.map(...)` 会被拦截）；移除组件上的 `key={...}`。
   - 条件渲染：`{cond() && <X />}`、`{cond() ? <A /> : <B />}` 可直接用；需要访问非空值时用 `<Show when={x()}>{(v) => ...}</Show>`（非 keyed 时 `v` 是 accessor；需要重新创建用 `keyed`）。
   - 事件对象是原生事件，`e.currentTarget` / `e.target` 正常；类型可写 `(e: Event & { currentTarget: HTMLInputElement })` 或 `any`（宽松允许）。
   - 所有组件 props/JSX 属性统一用 `class`（不是 `className`），已不再保留 `className` 兼容。
   - `aria-*` 布尔属性在 Solid 2 类型中要求字符串：`aria-checked={ok ? 'true' : 'false'}`、`aria-selected`、`aria-expanded` 等同理。
   - 原生元素不要用 `key` prop（类型报错）；用 `<For each={list}>{(item, index) => ...}</For>`，index 在 Solid 2 是 Accessor（要调用 `index()`）！若需要普通数字索引可用 `<For>` 的索引访问器或直接 `.map`（静态/整块重算时）。
   - `style={{ ... }}` 的 CSS 属性使用 kebab-case 或 camelCase 视 Solid 类型而定；Solid 2 类型倾向 kebab-case（如 `background-image`、`min-height`、`padding-left`、`animation-delay`），遇到报错就改成 kebab-case 字符串 key。
   - 表单 `value` / `checked` 用 signal 读取（`value={name()}`；`onInput={(e) => setName(e.currentTarget.value)}`）。
   - `dangerouslySetInnerHTML` 在 Solid 中用 `innerHTML={...}`；若原代码使用需改为 `innerHTML`。
   - `<Suspense>` 全部移除（本应用纯客户端、数据用 signal 管理，没有 suspend 数据源）；`React.lazy` 已由 `clientOnly` / 直接静态 import 替代；`startTransition(fn)` → 直接 `fn()`。
   - `createPortal(content, document.body)` → `<Portal>{content}</Portal>`（`import { Portal } from '@solidjs/web'`）。
   - `React.cloneElement` / `React.isValidElement` / `React.Children`：避免使用，按调用点改写为显式 props/包装。
9. **函数式更新**：`setX(prev => ...)` 可用；但读取 state 请用 `x()`。别把 signal accessor 当值传给期望 string/number 的子组件（需 `x()`）；别在 `createMemo`/`createTrackedEffect` 之外的 setup 一次性读取可变上下文后就期望更新（例如 `const user = auth.user` 快照错误；应保持 `auth.user` 引用或在 JSX/派生内读取）。
10. **外部 store/订阅**：`useSyncExternalStore` 改为 `createSignal` + `onSettled` 订阅/清理。
11. **DOM/浏览器 API**：`typeof window !== 'undefined'` 可保留（SPA 恒 true），无需水合判断；`window` 访问在组件顶层可用（Vite 客户端构建无 SSR）。但请注意组件在路由懒加载/测试环境可能仍受 jsdom 影响。
12. **TS 类型**：`React.FC<Props>`、`forwardRef<...>` 等移除，改普通函数组件；需要 JSX 类型可从 `@solidjs/web` 导入 `JSX`；不再保留 `React` 全局类型；组件 props 用 `Record<string, any>` 或具体 interface 均可（项目 strict 但允许 any）。
13. **不要改业务逻辑/文案/样式/接口调用**。只改框架写法；若遇 React 专有第三方 API（如 `react-day-picker`、`recharts`、`qrcode.react`、`react` 内联样式），按任务说明替换或报告阻塞。

## 3. 路由/跳转注意事项

- 路径：`const location = useLocation();` 后直接读响应式的 `location.pathname`。
- 查询参数：`const searchParams = () => new URLSearchParams(location.search);`，调用处写 `searchParams().get('k')` / `searchParams().toString()`（读取 `location.search` 自动追踪）。
- 跳转：`const navigate = useNavigate();` → `navigate('/path')`、`navigate('/path', { replace: true })`、`navigate('/path', { replace: true, scroll: false })`。
- 链接：原生 `<a href>`；Next 专有 props（`prefetch`、`passHref`、`legacyBehavior` 等）已移除。

## 4. 质量要求

- 目标：`pnpm -C apps/web exec tsc --noEmit` 中你负责的文件无错误（其它未迁移文件错误可忽略）。
- 不引入新依赖、不改 package.json/tsconfig/vite 配置。
- 完成后自查：`grep -nE "from 'react'|from \"react\"|react-dom|useState\(|useEffect\(|useMemo\(|useCallback\(|useRef\(|forwardRef|Suspense|'use client'|from 'next" <你的文件>` 应无残留；`className=` 应无残留。
- 保持导出名、props 接口、默认导出与文件路径完全不变（除非任务明确要求）。

## 5. 迁移完成状态（2026-12-18）

全站迁移已完成，React/Next.js 运行时依赖已全部移除：

- 工具链：Vite 8 + `@solidjs/vite-plugin` 3 + `@solidjs/router` 2 + `@solidjs/web` 2；`out/` 仍为逐路由静态 HTML 壳（`scripts/generate-static-routes.mjs` 生成 18 个路由 + `404/index.html` + `404.html`，`scripts/generate-brotli.mjs` 生成 `.br`），保持后端 `FrontendController.servePath` 与 CI 复制 `apps/web/out` 的契约。
- 依赖替换：`react`/`react-dom`/`next` → `solid-js`/`@solidjs/web`/`@solidjs/router`；`lucide-react` → `@lucide/solid`；`sonner` → `solid-sonner`；`qrcode.react` → `qrcode`（dataURL）；`recharts` → 原生 SVG 图表；`react-day-picker` → 自研 calendar；移除 Radix UI 封装为 Solid UI 原语。
- 类型兼容：`src/types/react-compat.d.ts` 已删除，代码中无 `React.*` 类型/运行时引用。
- 兼容层已全部移除：`@/lib/router-compat`、`@/lib/link`、`@/lib/image`、`@/lib/dynamic`、`@/lib/solid-compat` 已删除，调用点全部改为 Solid 2 / `@solidjs/router` / `@solidjs/web` 原生 API；`className` 兼容也已清除，统一使用 `class`。
- 验证命令：`apps/web` 下 `pnpm run typecheck`、`pnpm run lint`、`pnpm test`、`pnpm run build` 全部通过。
