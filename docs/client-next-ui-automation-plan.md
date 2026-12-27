# client-next UI 自动化测试支持与测试包计划（egui_kittest 风格）

- 日期：2026-12-26
- 范围：`apps/desktop`（client-next）、`packages/cangjie-gui`（cui）、新增测试包 `packages/cangjie-kittest`
- 参考：egui 的 [egui_kittest](https://docs.rs/egui_kittest/latest/egui_kittest/)（基于 kittest / AccessKit 的 UI 测试库）
- 状态：**P1–P3 已实施（2026-12-26）**：CUI 语义树/UiSession、`packages/cangjie-kittest`（17 自测，含远程 loopback）、client-next `AppHarness` 与 97 条页面级 UI 自动化用例、4 个语义快照与 CI/依赖规则接线均已落地；扩展场景与交互缺陷修复见 `docs/testing-roadmap.md` §10.1.10。
- 远程测试扩展（2026-12-27）：`DesktopApp.enableRemoteTestServer`（`LANLU_KITTEST_PORT` + `hdc fport`）与 `cui_kittest.RemoteHarness`/`RemoteNode` 已落地，可在桌面/OHOS 真机驱动运行中的应用并查询语义与 `remoteStateProvider` 状态；协议与用法见 `packages/cangjie-kittest/README.md`「远程测试」与 `docs/ohos-manual-test.md` §2.1。

---

## 0. 结论摘要

client-next 现在缺的不是测试数量（桌面已有 36 个测试文件 / 283 个 `@Test`），而是**UI 层没有可被测试驱动的公共接口**：

1. CUI 的 Widget 树只有 `measure/layout/draw/handle`，没有语义节点树（role/label/value/bounds）、没有子节点遍历或节点查询能力；
2. 真正决定交互语义的“壳侧路由”（Tab 焦点遍历、浮层优先、按下/抬起、点击计数、hover 结算）全部是 `DesktopApp` 的私有方法，测试无法从外部构造同一套帧循环；
3. 交互控件只有“焦点身份”（`controlId`/`.key(...)`），没有可访问名、角色、状态和稳定 test id；应用层 18.3k 行 UI 代码里 `.key(` 只用了 14 处；
4. 现有 `--seed-* + --snapshot` 只是“播种后拍一张 BMP”，CI 中该步骤还是 advisory（P5 后 renderer 需要 lgpu 后端，无壳 Xvfb 拿不到 surface），无法断言交互结果、也拦不住回归。

建议做两件事（对应 egui_kittest 的拆分方式）：

- **在 `cui` 内加最小公开接缝**：
  - 语义节点树（SemanticsTree / SemanticsRecorder）：控件在 layout/draw 时登记 role、label、value、state、bounds、testId；录制器默认关闭，生产零开销；
  - 可复用的帧驱动 `UiSession`：把 `DesktopApp` 的 build → layout → 事件路由 → Frame 事件 → draw 抽成可单步、可注入事件的公开类，`DesktopApp.run` 内部改为调用它（测试与生产走同一条路由，不维护第二份逻辑）。
- **新增独立测试包 `packages/cangjie-kittest`（包名 `cui_kittest`）**：实现 egui_kittest 风格的 `Harness` / 查询（getByLabel、getByRole、getByTestId…）/ 动作（click、typeText、pressKey、scroll）/ 稳定等待（run、runUntil、maxSteps）/ 语义快照 / 可访问名检查。
- **client-next 接入**：导出 `rootView`，把 `snapshot_harness.cj` 的 804 行播种逻辑与 `model_flow_test.cj` 的 FakeServer 收敛为测试 fixture，给 5 个页面的关键交互补 testId + 可访问名，落地首批 15 条左右页面级自动化用例。

第一版**不做像素截图比对**：现有离屏渲染（lgpu offscreen surface）尚未打通，像素基线在 CI 无显示环境不可行；先用“行为断言 + 语义树快照 + 可访问名校验”，像素快照作为 lgpu 离屏专项完成后的增量项。

粗估：P0–P3 合计 **20–27 人日**（不含 lgpu 离屏改造）。

---

## 1. 现状调查（证据）

### 1.1 client-next 的 UI 规模与可测性现状

| 项 | 现状 | 证据 |
|---|---|---|
| UI 源码 | 29 个 `ui/*.cj`，约 18,321 行；页面 7 个：Login / Library / Shelf / Detail / Tank / Reader / Settings | `apps/desktop/src/main.cj:60`（`rootView`）、`apps/desktop/src/ui/` |
| 自定义 Widget | 61 个 `class X <: Widget` 子类（卡片、导航项、阅读器舞台、图标钮、传感器等，多为自绘） | `apps/desktop/src/ui/*.cj` |
| 控件使用量 | `Button(` 173 处、`IconButton(` 49 处、`ClickArea(` 26 处、`TextField(` 25 处 | 同上（grep 统计） |
| 稳定标识 | `.key(` 仅 14 处；绝大多数控件靠构建顺序自动生成身份 | `apps/desktop/src/ui/`；例如 `login_view.cj:145,345,348,350` |
| 文案 | 统一走 `model.t("...") `（中英双语），测试选择器不能依赖界面文本 | `apps/desktop/README.md:87-91`、`apps/desktop/src/i18n/localizer.cj` |
| 现有测试 | 桌面 36 个测试文件 / 283 `@Test`；其中 `ui/` 仅 5 文件 29 例，全部是 helper/logic（`widgets_test` 4、`titlebar_test` 8、`reader_stage_test` 8、`search_autocomplete_test` 2、`lwp_input_test` 7）；**没有真实控件交互、状态断言、渲染断言** | 仓库统计；`docs/testing-roadmap.md:116` 也标注 “widget 状态｜无” |
| 模型/网络测试基础 | `model_flow_test.cj` 已有 `AppFakeServer`（临时端口 TCP）与真实 `AppModel` 登录/上传/SSE 流程（10 例），证明 model+worker 端到端可测；但 fake server 是文件内 private，等待靠 `MonoTime` 轮询 | `apps/desktop/src/app/model_flow_test.cj:53,523` |
| 快照装置 | `snapshot_harness.cj` 804 行“临时快照播种装置”编进生产二进制（`--seed-browse/search/detail/tank/settings/reader/shelf`），只输出 BMP；注释写明“用后删除，不随产品交付” | `apps/desktop/src/snapshot_harness.cj:15-27`；`apps/desktop/README.md:107-118` |
| CI 快照 | Linux `client-next` 的 `--snapshot` 步骤 `continue-on-error: true`：P5 后 renderer 只认 lgpu 后端，无壳 Xvfb 拿不到 surface，属于历史缺口；Windows 只构建不跑测试（D-07 明确不承诺 GUI 自动化） | `.github/workflows/client-next.yml:485-503`；`docs/testing-roadmap.md:137` |
| CI 触发 | GitHub workflow 的 push/PR paths **未列出 `packages/cangjie-gui/**`**（cui 改动不会触发 client-next）；新增测试包也必须补入 paths；Gitea 侧由 `xtask plan` 按 cjpm path 依赖闭包计算 | `.github/workflows/client-next.yml:5-28,30-53`；`tools/xtask/tests/test_plan.py` |
| 依赖白名单 | `tools/check-deps.py` 按 `tools/deps-rules.toml` 检查每个包；新增包需登记规则，`lanlu_client_next` 的 allowed_deps 也要显式加新包 | `tools/check-deps.py`、`tools/deps-rules.toml:62` |

### 1.2 CUI 框架层的现状与缺口（关键）

**（1）Widget 协议没有可查询的语义/结构**

`Widget` 接口只有 `measure / layout / draw / handle` 与 `focusableId / focusableIds`（`packages/cangjie-gui/src/core/widget.cj:10,44,54`）。没有：

- children 遍历协议（容器类各自持有 private 子节点；`Widget` 无 `bounds()`/`role()`/`label()`）；
- 节点级元数据（label、value、checked、selected、expanded、enabled、testId）；
- 语义树或任何类似 AccessKit 的导出。

**（2）已有可复用基础：焦点身份与 UiContext 协议**

- `Button` 构造时用 `focusableControlIdentity("Button")` 生成 `controlId`，支持 `.key(value)` 显式命名，`handle` 中处理 MouseDown/Up、Enter/Space（`core/basic_widgets.cj:636-752`）；`TextField` 支持 `key` 参数（`text/text_field.cj:48-61`）；`FocusTarget` 支持 `key`（`core/focus_target.cj:15-33`），应用层的 `ClickArea` 已包装 `FocusTarget`（`apps/desktop/src/ui/widgets.cj:172-183`），因此这些区域**已有焦点 id 与 Enter/Space 激活**。
- 但 `ClickSensor`（应用自定义点击传感器，`widgets.cj:135`）和大量自绘控件直接处理原始事件，没有焦点身份、没有标签；`IconButton` 有 `label` 参数（部分场景已传可读名称），`Button` 仅有 `title`，`TextField` 根本没有 label/placeholder 语义字段。
- `UiContext`（`core/theme_state.cj:236`）已经集中管理：`focusId`、`hoverId`、`pressedId`、`clickCount`、`frame`（`FrameInfo`）、浮层栈（`Overlay`）、`requestFrameAfter` 定时帧、`drawAlpha` 等；壳侧需要调用的 `adoptFocusRing`、`recordPress`、`beginPointerPress`、`settleFocusAfterPress` 都是 `protected`（同模块子包可见，外部包不可见）（`core/theme_state.cj:386,465,486,490`）。

**（3）壳侧帧循环与事件路由锁在 DesktopApp 私有实现里**

`DesktopApp.run`（`desktop/desktop_app.cj:219`）是一个不可中断的 `while (!ctx.shouldClose)` 循环，逐帧完成：

- `buildRoot(body, stateStore)`（:299）→ `ctx.adoptFocusRing(...)`（:302）→ `widget.layout`（:303）→
- `dispatchCollectedEvents`（:305）与 `dispatchEvent(widget, UiEvent.Frame(frame))`（:306）→
- `draw(widget)`（:310，内部执行 `widget.draw`、tooltip、overlay 绘制、`maybeSnapshot`、present）。

事件路由 `routeEvent`（:480-528）包含：Quit、WindowResized、MouseMove 的 `beginHoverTest/settleHover`、MouseDown 的 `recordPress` + 浮层优先 + `beginPointerPress/settleFocusAfterPress`、`KeyDown(Key.Tab)` 的 `focusNext/focusPrevious`（Shift 反向）、其他事件先 `ctx.dispatchOverlay` 再落到树。`preparePointer`/`completePointer` 也私有（:727 起）。`buildRoot` 与上述 `protected` 方法外部包无法调用；`DesktopApp` 只暴露 `run(body)` 与只读 `lastWidget`（:82）。

结论：**不做框架接缝的话，测试只能二选一**——要么调用模型方法（绕过了布局、命中测试、浮层顺序、焦点遍历，测不到真实 UI 行为），要么起真实窗口/Xvfb + xdotool（慢、脆、平台相关、无节点查询）。

**（4）无头/确定性能力：比预期好**

- `Renderer.headless()`（`base/renderer.cj:229`）：无 SDL 设备，绘制为 no-op，适合离屏 widget 测试；文本度量在无字体后端时按 `text.size * pointSize * 0.55`、行高 `pointSize * 1.3` 估算（:983,994）——**完全确定**，但与真实字体宽度有差异（不适合像素级断言，逻辑/命中测试自洽）。
- `SdlWindow` 已统一为 headless 容器（`base/window.cj:106-117`，`renderer = Renderer.headless()`）；渲染实际通过 `Canvas` 后端注入：`Renderer.useBackend`（`renderer.cj:155`）、`DesktopApp.useCanvasBackend`（`desktop_app.cj:113`）、`main.cj:533` 安装 lgpu 后端。
- 动画/滚动/tooltip/文本光标/多击判定全部读 `ctx.frame.elapsedMs/deltaMs`（例如 `core/animation.cj:67`、`scrolling.cj:84`、`tooltip.cj:44`、`text_input_cursor.cj:34`、`core/state.cj:465-470`），**帧时钟可注入**。`MonoTime.now()` 主要出现在性能打点（`model.cj` 多处）、内部唤醒和少数状态（`settings.cj:504`）；`reader_model.cj:204`、`playback_model.cj:108` 的 `clock` 已是可注入函数。
- 已有 CUI 单测惯例：`testContext()` 直接用 `Renderer.headless()` 构造 `UiContext`，手工 `buildRoot` + `layout` + `view.handle(...)` 驱动（如 `core/widget_test.cj:6,45-64`）。这说明无窗口驱动可行，只是现在全靠测试自己拼装、没有公开工具类，也没有语义查询。
- 浮层/虚拟化注意点：浮层是**在 draw 阶段**重新登记（`drawActiveOverlay`、`clearActiveOverlay`，见 `docs/architecture.md` “交互式浮层” 一节），`LazyColumn/LazyList` 只构建视口附近节点；语义收集必须覆盖这两个机制（否则点不开下拉、查不到滚动区内容）。

**（5）向量/像素快照的阻塞点**

- `--snapshot` 只在 `frames >= 48` 时写 BMP（`desktop_app.cj:23,622-631`），依赖真实渲染后端抓帧；CI 注释明确说无壳 Xvfb 下 `beginScene` 会抛 “需要渲染后端” 并保持 advisory（`.github/workflows/client-next.yml:485-503`）。
- 因此**不能把像素比较放进第一版门禁**；需要单独跟进 lgpu 离屏 surface 支持。

### 1.3 egui_kittest 可借鉴的东西

参考其文档（docs.rs/egui_kittest）：

- `Harness::new_ui(app)` 包装闭包视图 → `get_by_label("Check me!")` 查询节点 → 读取节点状态（`toggled()`）→ `click()` → `harness.run()` 跑到稳定 → 再断言；
- `HarnessBuilder` 配置窗口大小、无障碍检查；`kittest.toml` 配置 snapshot 目录/像素阈值/最大步数；
- 稳定后自动检查每个输入控件都有 accessible name（否则 panic）；
- 支持语义查询（label/role/属性）与可选图像快照（阈值 + 最大失败像素数 + `UPDATE_SNAPSHOTS`）；文档自己建议**优先普通断言，图像快照仅作补充**；
- 基于 AccessKit 节点树（role、label、value、state、action）。

对 ours 的映射：**语义节点树是核心**；其次要有“动作后重新跑到稳定再断言”的驱动；可访问名检查可作为框架侧质量门禁；像素快照后置。

---

## 2. 目标与非目标

### 2.1 目标

1. 无窗口（无需显示服务器、无需真实 SDL 窗口）运行 CUI 视图，逐帧推进、注入真实用户事件（指针、键盘、文本、滚轮），并断言界面语义状态与模型状态。
2. 提供与 egui_kittest 同类的查询/动作/等待/快照/诊断 API，作为**独立、可复用**的测试包（不止 client-next，CUI 示例与其他 app 也能用）。
3. 测试与生产共用同一套壳侧事件路由（`UiSession`），保证测到的就是用户路径（Tab 焦点、浮层接管、按下抬起、命中测试、hover）。
4. 为 client-next 补齐可访问名/稳定 test id 约定与页面级 UI 流程测试，接入 Linux CI，替换脆弱的手工 seed/BMP 检查。
5. 不改变生产行为与性能：语义录制默认关闭；`DesktopApp` 只是委托给共享帧驱动，需有回归测试兜底。

### 2.2 非目标（第一版）

- 不做像素级截图对比（受 lgpu 离屏 surface 阻塞，另行立项）。
- 不做 OS 级自动化（xdotool/Playwright 式外部进程、屏幕坐标点按）。
- 不承诺 Windows GUI 自动化（沿用 `docs/testing-roadmap.md` D-07：Windows 仅编译 + 纯逻辑子集）；OHOS 仍走真机/壳侧既有链路。
- 不替代现有 model/net/storage 单测；不移植 AccessKit 或实现系统读屏器桥接（但角色/状态词表向 AccessKit/ARIA 对齐，便于未来接入）。
- 第一版不实现录屏（egui_kittest 的 recording 特性）。

---

## 3. 方案比较与选型

| 方案 | 做法 | 优点 | 缺点 | 结论 |
|---|---|---|---|---|
| A. 外部黑盒（Xvfb + xdotool + 截图） | 现有 `--snapshot` 扩展 | 不改框架 | 无节点语义、坐标脆、慢、平台绑定、无法断言内部状态；CI 像素后端未通 | 拒绝作为主方案 |
| B. 纯应用层测试包装（只从 AppModel 调方法，或复刻少量派发） | 写测试 helper 直接调 `model.*`/控件回调 | 最快看到用例 | 绕过布局/命中/浮层/焦点；重构成私有路由的第二份实现；无法发现 UI 交互回归 | 拒绝 |
| **C. 框架语义树 + 公开帧驱动 + 独立 kittest 包（推荐）** | `cui` 提供 SemanticsRecorder + `UiSession`；新包 `cangjie-kittest` 提供 Harness/查询/动作 | 真实路径、语义化查询、快、可 CI、可复用；与 egui_kittest 范式一致 | 需要改框架内部但控制面小；需维护 testId 规范 | **采用** |
| D. 移植 AccessKit 作为语义树 | 引入 Rust FFI/OS a11y | 语义标准 | 工程量大，CUI 是自绘且无 OS a11y 接入需求；收益延后 | 未来可选，不作为前置 |

**包放置选型**：推荐“**框架内公开接缝 + 仓库独立测试包**”：

- `packages/cangjie-gui/src/...` 内新增 `SemanticsTree`/`SemanticsRecorder`（`cui.core` 或 `cui.desktop` 公共类型，经 `cui` 伞包导出）与公开的 `UiSession`（`cui.desktop`）；不新增单独子包也能让 `cui.desktop` 访问 `protected` 的 `buildRoot`/`adoptFocusRing` 等（现有 `cui.desktop` 已在这样做）。
- 新包 `packages/cangjie-kittest`（`cui_kittest`），仅依赖 `cui`（+ std），对外提供 Harness/Query/Action；与 `packages/cangjie-gui/bench/harness` 的先例一致（测试/benchmark 支持工具放独立包）。优点：不把测试 API 混进框架发布面；可版本化；示例与外部 app 可复用。代价：需在 `deps-rules.toml` 登记、CI paths 增加该包。
- 备选：`packages/cangjie-gui/src/testkit` 子包（可访问更多 protected 内部，导入更短），但会把测试设施混入框架源码目录且仍需公共 API 暴露；不推荐作为首选。

---

## 4. 详细设计

### 4.1 CUI 语义节点树（Semantics）

#### 4.1.1 数据模型（草案）

```cangjie
// 建议放 cui.core（经 cui 伞包重导出）
public enum SemanticsRole {
    | Button | Checkbox | Switch | RadioButton | TextField | TextArea
    | Label | Link | Image | List | ListItem | Tab | TabPanel
    | Dialog | ComboBox | Dropdown | Slider | Stepper | ScrollBar
    | Table | TableRow | TreeView | TreeNode | Progress | Menu | MenuItem
    | Canvas | Other(String)
}

public class SemanticsNode {
    public let id: String              // 优先 controlId / 显式 testId；非焦点控件可用树路径生成
    public var testId: String          // 显式稳定标识（可空）
    public var role: SemanticsRole
    public var label: String           // 可访问名：Button.title / IconButton.label / 显式 label
    public var value: String           // TextField 文本、Slider 数值等（masked 时不暴露明文）
    public var bounds: Rect            // layout 后的逻辑像素矩形（hittable 区域）
    public var enabled: Bool
    public var visible: Bool
    public var focused: Bool
    public var checked: ?Bool          // Checkbox/Switch/Radio 的 toggled
    public var selected: Bool
    public var expanded: ?Bool
    public var occluded: Bool          // 被 Modal 等遮挡（默认查询过滤）
    public var modal: Bool
    public var parent: ?String
    public var actions: Array<SemanticsAction> // Click/Focus/TypeText...
}
```

`SemanticsRecorder` 挂在 `UiContext` 上（默认 `None`，禁用时每个控件只有一次可选判断，无分配）：

```cangjie
public class UiContext {
    // ...
    public var semantics: ?SemanticsRecorder = None
}
```

- 每帧 `beginSemanticsFrame()` → 控件在 `layout`/`draw` 中发布节点（用已有 `frame` 矩形，天然包含布局结果）→ `endSemanticsFrame()` 冻结本帧视图；`Harness` 在帧结束后读取稳定副本。
- 节点的 `label`/`value` 取本帧构建时的真实值（如 `model.t(...)` 的当前语言）。
- 遮挡：`Modal/Drawer` 打开时，底层树节点标 `occluded=true`（或查询默认只返回浮层栈顶之下的可达节点）；`ContextMenu/Dropdown` 弹层节点按实际 bounds 参与。
- 虚拟列表：只登记本帧实际构建/布局的子项；`scrollIntoView` 通过滚动事件驱动，后续帧重建后出现。
- **默认映射（标准控件）**：

| 控件 | role | label 来源 | 状态/动作 |
|---|---|---|---|
| `Button` | Button | `title`（或显式 testId/label） | Click / 焦点 |
| `IconButton` | Button | 已有 `label`（无则测试/无障碍检查报错） | Click |
| `FocusTarget`（`ClickArea`） | Button（可选 `role` 覆盖） | 新增可选 `label`/`testId` 参数 | Click / 焦点 |
| `TextField` / `TextArea` | TextField / TextArea | 新增 `label` 或由外围 `Label` 绑定；有值则暴露 value | TypeText / 焦点 |
| `Checkbox`/`Switch`/`RadioButton` | 对应 role | 构造参数文本 | checked/toggled + Click |
| `Dropdown`/`ComboBox`/`Picker` | ComboBox/Dropdown | 当前值/标签 | expanded/value + Click |
| `Slider`/`Stepper` | Slider/Stepper | label 参数 | value + 键盘/点击 |
| `TabView`/`Tab`、`Modal`、`Drawer`、`ContextMenu`、`Toast` | 各自 role + `modal`/`occluded` | 标题/文本 | 展开态/选中态 |
| `Label` | Label（只读文本） | `text` | 无动作，可断言文本存在 |
| 自绘 Widget（`NavItem`、`GhostIconButton`、`ReaderStage`、`ReaderDock` 等） | 显式声明 | 显式 `label`/`testId` 或包装 `Semantics(...)` | 取决于实现 |

#### 4.1.2 修饰器与显式标注

在 `Widget` 上增加可链式语义修饰器（或新增包装 Widget）：

```cangjie
Button(model.t("login.submit"), { => submit() })
    .testId("login.submit")
    .semantics(role: SemanticsRole.Button, label: Some("Sign in"))
```

- `.testId(String)`：稳定查询键（优先于所有自动 id）；生产无开销（只是字段）。
- `.semantics(...)`：覆盖自动推导的 role/label/value/description；适合自绘控件（例如 `ReaderStage` 声明为 Canvas + 当前页码；`NavItem` 声明 role/selected）。
- `FocusTarget`/`ClickArea` 增加可选 `label`/`testId` 参数；`TextField`/`TextArea` 增加 `label`（可访问名）参数（即使只用于未来无障碍也有价值）。
- 现有 `.key(...)` 继续表示“跨树形稳定的交互身份”，testId 表示“测试选择器”；两者可相同但职责分离，避免为了测试改变焦点身份语义。

#### 4.1.3 可访问名检查（egui_kittest 的 accessibility check 对应物）

`Harness.checkAccessibility()`（`run()` 末尾自动调用，可关闭）：所有交互类 role（Button/TextField/Checkbox/Switch/Slider/ComboBox…）必须满足：

- `label` 非空（或 `testId` 非空且界面本身有可见文本，但推荐 label 必须可读）；
- 禁止只有图标、无 label 的按钮进入测试通过状态；
- 失败信息列出 role/testId/bounds，指明补 `.label(...)` 或 `IconButton(label:...)` 的位置。

这条规则同时是“测试可查性”与“产品无障碍基础”。

### 4.2 CUI 公开帧驱动（UiSession）

把 `DesktopApp` 中与 SDL 窗口无关的帧管线和壳侧路由抽成 `cui.desktop.UiSession`（公开）：

```cangjie
public class UiSession {
    public init(
        viewport: (Float32, Float32),
        theme!: Theme = Theme.light(),
        view: () -> Unit,
        // 可选：自定义 Canvas 后端；默认 Renderer.headless()
        // 可选：是否执行 widget.draw（默认 true：需要 draw 注册 overlay/语义）
    )

    public func step(events: Array<UiEvent>): FrameOutcome      // build → layout → dispatch events → Frame → draw
    public func step(): FrameOutcome                            // 无外部输入推进一帧
    public func advance(dtMs: UInt64): FrameOutcome             // 推进时钟并 step
    public func resize(width: Float32, height: Float32): Unit
    public func pumpFrameRequest(): Bool                         // requestFrame 是否挂起
    public var semantics: ?SemanticsRecorder                    // 仅测试模式开启
    public var focusId: String
    public func widgetSnapshot(): ?Widget                       // 调试/需要时
}
```

职责边界：

- **从 `DesktopApp` 抽出共享代码**：`buildRoot + StateStore`、`adoptFocusRing`、`widget.layout`、`dispatchCollectedEvents`（`preparePointer/routeEvent/completePointer` 原样迁移）、`UiEvent.Frame`、`draw` 的 tree/tooltip/overlay 顺序。`DesktopApp.run` 保留事件收集、空闲等待、帧率/profiler、present、`maybeSnapshot`，但**每帧内部委托给 session**，确保路由只有一份实现。
- **确定性帧时钟**：session 自己维护 `elapsedMs` 与 `deltaMs`（默认步长 16ms），`UiContext.frame = FrameInfo(elapsed, dt)`；`requestFrameAfter` 的 deadline 用同一时钟。`Harness.advance(ms)` 按步长推进。
- **事件队列语义与生产一致**：同一帧内多个事件按到达顺序分发；`MouseMove` 合并规则（`coalesceMoves`）可配置或默认同生产（测试单事件注入不受影响）。
- **draw 异常**：生产中 `draw` 异常被捕获并写 `$HOME/draw_error.txt`（`desktop_app.cj:550-557`）；`UiSession` 测试模式应把异常直接抛给测试框架（可配置 `surfaceDrawErrors: true`），否则 UI 绘制回归会被吞掉。
- **无 SDL 窗口依赖**：`UiSession` 只用 `Renderer.headless()` 或注入的 `Canvas`，不调用 `SdlWindow`/`DesktopApp`；`packages/cangjie-kittest` 的单测因此不需要显示设备（CI Linux 仍可用真实 SDL 库链接）。
- **行为保持验证**：抽取前后用 CUI 现有 467 个 `@Test` + 新增针对 `routeEvent` 的回归测试（Tab/Shift+Tab、Modal 拦截、下拉优先、点击计数、hover 单赢家、WindowResized）固定行为。

### 4.3 新包 `packages/cangjie-kittest`（`cui_kittest`）

#### 4.3.1 目录与依赖

```text
packages/cangjie-kittest/
├── cjpm.toml                 # name = "cui_kittest"; deps: cui = { path = "../cangjie-gui" }
├── README.md                 # 用法、选择器约定、快照更新流程
└── src/
    ├── harness.cj            # Harness / HarnessBuilder / 帧循环与 settle
    ├── semantics_query.cj    # Node 视图与 Queryable 查询（getBy*/queryBy*/getAllBy*）
    ├── actions.cj            # click / hover / focus / typeText / pressKey / scroll...
    ├── assertions.cj         # 期望断言、可访问名检查、失败诊断
    ├── snapshot_semantics.cj # 语义树文本快照与 golden diff
    ├── config.cj             # 默认参数/环境变量（KITTEST_UPDATE_SNAPSHOTS...）
    └── *_test.cj             # 自测（dogfood，使用简单 CUI 视图）
```

- 只依赖 `cui`（其伞包已导出 `UiContext`、`Widget`、`StateStore`、`Theme`、`UiSession`、`SemanticsNode` 等）与标准库；**不新增任何原生/第三方依赖**。
- 新包在 `tools/deps-rules.toml` 登记 `[package.cui_kittest] path="packages/cangjie-kittest" allowed_deps=["cui"]`；`[package.lanlu_client_next] allowed_deps` 加 `"cui_kittest"`。
- 测试代码里 `import cui_kittest.*`（或者同时提供 `cui.kittest` 薄别名，若团队更偏好一个 import；但包名保持独立）。

#### 4.3.2 API 草案（Cangjie 伪代码）

```cangjie
import cui.*
import cui_kittest.*

// 1) 组件/小视图
let checked = State<Bool>(false)
let submitted = State<Bool>(false)
let h = HarnessBuilder()
    .size(480, 320)
    .stepMs(16)
    .build {
        VStack {
            Checkbox("Receive updates", checked)        // 具体构造签名以现有 cui API 为准
            Button("Submit") { => submitted.value = true }
        }
    }

h.run()                                                // 跑到稳定（默认 maxSteps=120）
let cb = h.getByLabel("Receive updates")               // 失败时列出候选节点
h.expectTrue(cb.isChecked() == Some(false))
cb.click()                                             // 入队 MouseMove/Down/Up（节点中心）
h.run()                                                // 重建/分发/绘制到稳定，再读语义
h.expectTrue(h.getByLabel("Receive updates").isChecked() == Some(true))

// 2) 键盘与文本
let input = h.getByTestId("login.username")
input.click()                                          // 或 input.focus()
input.typeText("reader")                               // 入队 UiEvent.TextInput
h.getByTestId("login.password").typeText("secret")
h.pressKey(Key.Enter)
h.run()

// 3) 页面级（在 apps/desktop 的 AppHarness 之上）
let app = AppHarness.offline(fixture: Fixtures.library(page: 1, count: 18))
app.open(Page.Library)
app.harness.run()
app.harness.getByTestId("library.card.ARC_01").click()
app.harness.runUntil({ => app.model.page.value == Page.Detail("ARC_01") }, maxSteps: 120)
app.harness.snapshotSemantics("detail_default")
```

核心 API 清单：

| 类别 | API（草案） | 行为 |
|---|---|---|
| 构建 | `HarnessBuilder.size(w,h).theme(t).fontScale(f).stepMs(16).maxSteps(120).snapshotDir(path).build(view)` | 创建 session；默认 `Renderer.headless()`、语义录制开启 |
| 步进 | `step()`, `advance(ms)`, `resize(w,h)` | 单帧推进/时钟前进/视口变化 |
| 稳定 | `run(maxSteps!)`, `runUntil(predicate, maxSteps!)` | 连续 step 直到无 requestFrame、无状态变更、无到期 timed deadline；超限失败并报告最后帧状态/节点树 |
| 查询 | `getByLabel` / `getByTestId` / `getByRole` / `getByRoleAndLabel` / `getByKey` / `queryBy*` / `getAllBy*` / `find` / `all` | 基于语义节点；重复命中报错并列出候选；默认过滤 `occluded`；可查 `.nodes()` |
| 节点 | `role`, `label`, `value`, `testId`, `bounds`, `isEnabled`, `isFocused`, `isChecked`, `isSelected`, `isExpanded` | 读取当前稳定帧快照 |
| 动作 | `click()`, `clickAt(x,y)`, `doubleClick`, `hover`, `focus`, `typeText(s)`, `pressKey(Key[, modifiers])`, `scrollBy(dx,dy)`, `scrollIntoView()` | **只生成真实 UiEvent 经 UiSession 路由**；不直接调用 onClick；动作后需 `run()`（与 kittest 一致） |
| 无障碍 | `checkAccessibleNames()`（`run` 默认调用，可关） | 交互 role 必须有非空 label |
| 快照 | `snapshotSemantics(name)`（golden 文本，`KITTEST_UPDATE_SNAPSHOTS=1` 更新；默认目录 `tests/snapshots/semantics/`） | 稳定可读的节点树（按绘制/遍历顺序） |
| 图像（后置） | `snapshotImage(name)` | 需渲染后端离屏抓帧；见 §6 风险 |

诊断质量要求：查询失败时输出当前帧所有候选节点（role/label/testId/bounds/occluded）与相似 label 建议；`run()` 超时失败输出最后一帧的 frame request 来源/定时 deadline/状态写计数（可复用 `currentStateGeneration`、`requestFrameAfter` 信息）。

#### 4.3.3 语义快照格式（草案）

```text
# snapshot: library_loaded (1440x900, locale=en, frame=12)
HStack bounds=(0,0,1440,900)
  VStack bounds=(0,48,1440,852)
    TextField id=library.search label="Search" value="" bounds=(180,60,420,38) focused=false
    Button id=library.sort label="Created" bounds=(620,60,120,38) enabled=true
    ScrollView bounds=(0,110,1440,790)
      Button testId=library.card.ARC_01 label="Volume 1" bounds=(24,120,180,260)
      ...
```

定位：只对**稳定静态页面**（固定 fixture、固定 locale、固定视口）做 golden；动态页面（列表虚拟化、异步加载、时间变化）用显式断言，避免脆弱（与 kittest 的建议一致）。

### 4.4 client-next 接入设计

#### 4.4.1 应用入口与 AppHarness

- 把 `main.cj` 的 `rootView(model)`（`apps/desktop/src/main.cj:60`）迁到 `src/ui/root_view.cj` 并改为 `public func appRoot(model: AppModel)`（main 调用它），让测试包/测试文件可复用同一根路由。
- 新增测试支撑模块（建议 `apps/desktop/src/testing/`，包名如 `lanlu_client_next.testing`；是否编进生产产物需在 P0 用 cjpm 链接实验确认未被引用即不链入；若不可行则退化为放在同包 `ui/app_harness.cj`）：
  - `AppHarness`：
    - 默认**离线**：`AppSettings()` 内存配置（不读写 RocksDB 路径），`persistSettings` 记录到内存；`offlineCache` 不注入或使用临时目录；`api=None`；
    - 语言固定（`en` 或 `zh`，默认 `en` 便于断言/快照稳定）；
    - `seed(fixture)`：把 `snapshot_harness.cj` 的播种函数收敛成 fixture 模块（Library/Shelf/Detail/Tank/Reader/Settings 各一份数据）；
    - `withServer(handler)`：接 Fake HTTP server（抽出 `model_flow_test.cj:53` 的 `AppFakeServer` 为共享测试支持类型），用于登录/网络流程；
    - `pump()`：泵 `model` 后台 worker 结果（`model.pump / onTick` 对应入口）并 step，直到谓词满足或超时（真实 worker 线程需要短轮询；优先用 `runUntil` 而不是固定 `sleep`）；
    - 暴露 `harness`、`model`、`open(page)`。
- 修改 `apps/desktop/cjpm.toml` 增加 `cui_kittest = { path = "../../packages/cangjie-kittest" }` 依赖（CUI 测试包依赖属于链接期测试用途，参考 cui 对 `sdl_stub_ffi` 的处理；P0 验证是否影响发布二进制大小）。

#### 4.4.2 fixture 与旧快照装置收敛

- `snapshot_harness.cj`（804 行）里的 seed 数据/构造器迁移到测试 fixture（纯数据 + 构造 model 状态的函数），页面级测试与 `--snapshot` 共用同一份。
- `--seed-*` 生产入口缩减为最小 `--snapshot --fixture <name>` 或在内部分支引用 fixture 模块；待测试体系稳定后删除临时注释与冗余入口，README 同步。
- `model_flow_test.cj` 的 `AppFakeServer` 移到共享测试支持，避免第二次复制。

#### 4.4.3 选择器与 testId 规范（覆盖 5 个优先页面）

约定：`<page>.<element>[.<id>]`，如 `login.username`、`library.search`、`library.card.ARC_01`、`reader.next`；role 由控件语义自动给出；查询优先 `getByTestId`（不随语言变），组件级测试可用 `getByLabel`。

首批补标注的交互面（按用户价值排序）：

1. **Login**：服务器卡片选择/新增/删除确认、用户名/密码输入、登录按钮、错误提示、TOTP 分支（`login_view.cj`；当前 2 个 `.key`，`ClickArea` 无 label）。
2. **Library**：搜索框、排序/过滤开关、分类切换、分页、档案卡片点击、多选模式、高级筛选弹窗应用/取消。
3. **Detail**：收藏/已读按钮、元数据编辑打开、页面预览、合集成员列表、对话框确认。
4. **Reader**：翻页（点击/键盘）、进度回传、工具栏显隐、设置/侧栏抽屉、单双页/RTL、视频/音频页占位（`ReaderStage` 自绘，需补语义/坐标动作）。
5. **Settings**：左侧导航项、主题切换、缓存清理按钮与确认、管理板块关键项、上传抽屉打开/关闭/文件选择状态。

每个交互控件需：`testId` + 可访问 `label`（IconButton 已有 `label` 的直接传；`ClickArea` 增加 `label`/`testId` 参数；自绘控件用 `.semantics(...)` 覆盖）。建议同时补一个静态检查脚本（扫描 `apps/desktop/src/ui` 中 `ClickArea(`/`Button(` 缺少 testId/label 的数量并 ratchet），防止后续新 UI 回退。

### 4.5 CI 与工程接线

1. **deps 守卫**：`tools/deps-rules.toml` 新增 `[package.cui_kittest]`；`lanlu_client_next` 的 `allowed_deps` 加 `cui_kittest`（`tools/check-deps.py` 会检查 import 根名与 cjpm deps）。
2. **GitHub 触发路径**：在 `.github/workflows/client-next.yml` 的 push/PR paths 里补 `packages/cangjie-gui/**`（当前缺口，cui 改动不会触发该 workflow）与 `packages/cangjie-kittest/**`。Gitea 侧确认 `xtask plan` 解析到 `apps/desktop → cui_kittest → cui` 的闭包（可加一个 plan 单元测试/夹具验证）。
3. **测试执行**：新用例放入 `apps/desktop/src/**/*_test.cj` 后，现有 Linux `cjpm test --parallel 1 --timeout-each 60s --report-format xml` 自动执行；不新增服务、不依赖显示设备（`UiSession` 用 headless renderer；若测试二进制仍链接 SDL 原生符号，CI 已有 libSDL3-dev）。默认 PR 门禁沿用现有测试 job；观察 1 周无 flaky 后再判断是否设为独立 required（遵循 `docs/testing-roadmap.md` Phase 4 口径：E2E 默认不阻塞，稳定后升级）。
4. **本地/文档**：更新 `apps/desktop/README.md` 的测试与快照章节、`packages/cangjie-kittest/README.md`、`docs/testing-roadmap.md` §4.2 桌面 UI 行与 §10.1 进度；若本地无 SDL 桩库，复用 `tools/verify-cui-interactions.sh` 的桩库方式（只跑 kittest/cui 单测时可脱离系统 SDL）。
5. **flaky 治理**：新测试如出现偶发失败，按 AGENTS.md §9.4 走 owner + 到期日 quarantine，不用重试/加长 sleep 掩盖。

---

## 5. 分阶段实施路线

> 人日为粗估；P1 与 P2 可并行，P3 依赖 P1/P2 的核心 API 稳定。

| 阶段 | 交付物 | 关键文件 | 验收标准 | 粗估 |
|---|---|---|---|---:|
| **P0 可行性 spike** | 最小原型：手工用 `Renderer.headless` + `buildRoot` + `layout` 构造两个按钮/一个文本框，通过注入 MouseDown/Up、TextInput 触发回调；验证 headless 下 draw 不崩、不调用 SDL；验证 cjpm 测试文件/共享 helper 的放置与链接产物 | 临时分支或 throwaway 文件；不改生产接口 | 原型单测通过；确认无 SDL runtime 依赖；明确 cjpm 测试/依赖注入方式；记录 `UiSession` 抽取的精确接口边界 | 2–3 |
| **P1 CUI 接缝 + 语义树** | 新增 `SemanticsNode/Role/Recorder` 与 `.testId/.semantics` 修饰器；标准控件接入默认语义（Button/IconButton/FocusTarget/TextField/Checkbox/Switch/Radio/Dropdown/ComboBox/Slider/Modal/Drawer/Label/ListView/Tab…）；抽出 `UiSession`（build/layout/routeEvent/Frame/draw），`DesktopApp.run` 委托给它；绘制异常测试模式外抛 | `packages/cangjie-gui/src/core/{semantics.cj,theme_state.cj,widget.cj,basic_widgets.cj,...}`、`core/focus_target.cj`、`controls/*`、`text/*`、`desktop/desktop_app.cj`、新增 `desktop/ui_session.cj` | 现有 467 个 CUI 测试零回归；新增路由回归测试（Tab/Shift+Tab、Modal 拦截、下拉优先、点击计数、hover、resize）与语义发布测试；`DesktopApp` 行为不变 | 6–8 |
| **P2 `cui_kittest` 包** | Harness/Builder/Queries/Actions/RunUntil/Semantic snapshot/Accessibility check/诊断；`packages/cangjie-kittest/README.md`；自测 20–30 例；deps-rules 与 workflow paths 接线 | `packages/cangjie-kittest/**`、`tools/deps-rules.toml`、`.github/workflows/client-next.yml` | 包独立 `cjpm test` 通过（无显示设备）；用 `Harness` 覆盖 Button/Checkbox/TextField/Tab 焦点/下拉浮层/Modal 遮挡/滚动列表；查询失败信息可定位；deps 守卫通过 | 6–8 |
| **P3 client-next 接入 + 首批用例** | 导出 `appRoot`；`AppHarness` + fixture（迁移 snapshot seed）+ 共享 FakeServer；5 个页面关键交互补 testId/label；首批 12–18 条 UI 自动化用例（见 §5.1）；更新 README/roadmap；CI 绿 | `apps/desktop/src/ui/root_view.cj`、`apps/desktop/src/testing/*`、`src/ui/*.cj`、`src/*_test.cj`、`app/model_flow_test.cj`、`snapshot_harness.cj`、`cjpm.toml` | 登录/书库/详情/阅读器/设置的流程用例在 Linux CI 稳定通过；无网络默认；语义快照 4 个静态页；旧模型测试仍全绿 | 6–8 |
| **P4 加固与增量（可选）** | 可访问名检查纳入门禁；更多页面/手势用例；静态 testId ratchet；像素快照（前提：lgpu offscreen surface 可用）；Windows/OHOS 说明 | — | 新 UI 交互控件无 label/testId 即失败；像素快照只在离屏能力落地后启用 | 4–6 |

**合计 P0–P3：20–27 人日**（P4 另计）。

### 5.1 首批用例清单（验收样例）

**组件/框架级（P2，cui 或 kittest 包内）**

1. Button 点击中心触发回调；禁用按钮点击无效；
2. Checkbox/Switch 点击切换 checked/toggled，语义节点同步；
3. TextField 点击聚焦、键入文本、Enter 提交、清空；
4. Tab / Shift+Tab 焦点环遍历顺序与 `:focus-visible` 语义（点击聚焦不显示键盘环）；
5. Dropdown 打开后选项在浮层中可查可点，点击外部消失，背景控件不误触；
6. Modal 打开时背景节点 occluded，点击背景被拦截，Esc 关闭；
7. ScrollView/LazyColumn 滚轮滚动后新节点出现，`scrollIntoView` 定位；
8. Tooltip 在帧时钟推进后出现（确定性 time）；
9. 查询失败诊断包含候选节点。

**client-next 页面级（P3，AppHarness）**

10. 登录成功 → 进入 Library（FakeServer，成功响应）；
11. 登录失败（401）→ 错误提示可见、仍停留 Login；
12. 登录 TOTP 分支（202）→ 切入 TOTP 表单；
13. Library 搜索输入 → 查询状态/结果更新（fixture）；
14. Library 卡片点击 → Detail 页面；
15. Detail 收藏切换 → 模型与按钮状态一致；
16. Reader 打开 → 下一页/上一页/键盘翻页 → 页码与进度回传变化；
17. Reader 抽屉/设置打开与关闭；
18. Settings 主题切换 → 模型/主题状态生效；
19. Settings 缓存清理确认流程；
20. 高级筛选 Apply/Cancel 的草稿隔离；
21. 上传抽屉打开/取消；
22. 每个静态页面语义快照（Login 空态、Library 哑数据、Detail、Settings）+ 可访问名检查。

### 5.2 里程碑节奏（建议）

- 第 1 周：P0 完成，P1 开始（先做 `UiSession` 抽取与路由回归测试，再加语义）。
- 第 2–3 周：P1 收尾 + P2 并行；交付可用 `Harness` API 与样例文档。
- 第 4–5 周：P3 client-next 接入、首批用例与 CI；观察一周稳定性。
- 之后按需 P4。

---

## 6. 风险与对策

| 风险 | 影响 | 对策 |
|---|---|---|
| 抽取 `UiSession` 导致生产交互回归 | 高 | `DesktopApp.run` 委托同一 session，不保留第二份路由；P1 强制补壳侧路由回归测试；对焦点/浮层/点击计数逐条固定；提交前 `just ci` |
| 61 个自绘 Widget 语义覆盖不全 | 中 | 先靠 `.testId/.semantics` 显式标注优先页面；`checkAccessibleNames` + 静态 ratchet 提醒；坐标动作兜底 |
| headless 文本度量与真实字体不同 | 中 | 行为/命中测试用 headless 自洽坐标；不做像素断言；像素快照后续用真实后端离屏，或引入可注入真实字体度量 |
| 异步 worker/真实线程导致 flaky | 中 | 默认离线 fixture 无网络；必须走网络的登录等用 FakeServer + `runUntil(predicate, timeout)`；禁止固定 sleep 断言；遵守 flaky 治理（单次失败不隔离、quarantine 带 owner/到期日） |
| 浮层/虚拟列表节点缺失或遮挡判断错 | 中 | 语义在真实 layout/draw 路径发布（覆盖 draw 阶段注册的 overlay）；Modal 标 occluded；虚拟列表配合 `scrollIntoView` 测试 |
| 像素快照依赖 lgpu 离屏 | 中 | 第一版不做；语义快照 + 行为断言先行；离屏作为独立 issue（现有 CI advisory 已记录） |
| CI 编译时间/依赖守卫 | 低中 | kittest 仅依赖 cui、无新原生依赖；新包 path 加入 workflow 与 deps-rules；测试集中在现有 Linux job；Windows D-07 不变 |
| 生产二进制体积/开销 | 低 | 语义录制默认关闭仅一次分支判断；验证未被引用的测试 helper 不链入产物（P0/P3 验证）；关注 `check-deps` 与 release 尺寸 |
| 测试选择器耦合文案/数据 | 中 | 页面级用 testId + 固定 locale + 固定 fixture；label 仅用于组件级或无障碍断言 |
| 范围膨胀为“重做无障碍/全平台 E2E” | 中 | 明确非目标；AccessKit/系统 a11y、Windows GUI、OHOS 设备自动化均另立 issue |

---

## 7. 验收清单（完成定义）

- [x] `cui_kittest` 可独立构建/测试；API 覆盖 §4.3 表（第一版滚动以 `scrollBy`/`scrollAt` 驱动，未提供 `scrollIntoView`）；查询失败/超时诊断可定位。
- [x] CUI 标准控件 + `FocusTarget`/`ClickArea` 具备语义节点；`.testId/.semantics` 可用；录制关闭时生产路径无额外分配。
- [x] `UiSession` 公开且 `DesktopApp` 已委托；现有 CUI 全量失败名册相对 HEAD 无新增（47=47，均为既有 headless 无渲染后端/环境基线），新增 8 条路由/语义回归测试与 1 条浮层按压释放回归通过。
- [x] client-next 导出 `appRoot`；`AppHarness` 离线可用；FakeServer 共享；snapshot seed 收敛为测试 fixture（生产不再保留大段临时快照装置，或只留最小入口）。
- [x] 首批 ≥15 条页面/组件 UI 自动化用例在 Linux CI 通过且稳定（97 条，含五轮扩展操作路径）；5 个优先页面关键交互有 testId + 可访问名。
- [x] 语义快照 4 个以上稳定页面入库，`KITTEST_UPDATE_SNAPSHOTS=1` 可更新；文档说明更新流程。
- [x] `check-deps` 通过（仓库无独立 `check-layering` 脚本，平台隔离由 `check-platform-isolation.py` 守卫）；workflow paths 补 `cangjie-gui` 与新包；xtask 真实仓库闭包测试补两路径并通过。
- [x] README / `docs/testing-roadmap.md` / 新包 README 更新；提交前按 AGENTS.md 执行 fmt/lint/test。

---

## 8. 需要拍板的决策（默认建议已给出）

1. **新包名/位置**：默认 `packages/cangjie-kittest`、包名 `cui_kittest`；备选 `packages/cui-kittest` 或并入 `packages/cangjie-gui` 子包。建议保持独立包（与 bench/harness 先例一致）。
2. **是否作为 PR required**：建议新用例先随现有 Linux 测试 job 运行、观察一周，再评估是否独立 required（遵循测试路线图 Phase 4 口径）。
3. **首选页面范围**：默认按 §4.4.3 的 Login → Library → Detail → Reader → Settings；若近期有重点功能页面可调整顺序。
4. **像素快照**：默认延后到 lgpu offscreen surface 专项完成后，不阻塞本计划；若要求立即做，需要先立项离屏渲染（额外工作量，不在 20–27 人日内）。

---

## 附录 A：证据索引（本次调查）

| 结论 | 证据 |
|---|---|
| `Widget` 无可查询语义/子节点 | `packages/cangjie-gui/src/core/widget.cj:10-59` |
| `Button` 身份/按键/点击实现 | `packages/cangjie-gui/src/core/basic_widgets.cj:636-752` |
| `TextField` 仅 key 无 label | `packages/cangjie-gui/src/text/text_field.cj:48-91` |
| `FocusTarget` 已支持 key/Enter-Space | `packages/cangjie-gui/src/core/focus_target.cj:15-86` |
| 应用 `ClickArea`/`ClickSensor` | `apps/desktop/src/ui/widgets.cj:135-183` |
| `UiContext` 状态与 protected 壳协议 | `packages/cangjie-gui/src/core/theme_state.cj:236-499` |
| 帧循环、路由、snapshot 全在 DesktopApp 私有 | `packages/cangjie-gui/src/desktop/desktop_app.cj:219-337,461-528,622-635` |
| `Renderer.headless` + 估算文本度量 | `packages/cangjie-gui/src/base/renderer.cj:155,229-231,954-996` |
| headless 窗口/renderer | `packages/cangjie-gui/src/base/window.cj:106-117` |
| 框架层已有 headless 单测写法 | `packages/cangjie-gui/src/core/widget_test.cj:6,45-64` |
| client-next UI 规模/页面路由/后端安装 | `apps/desktop/src/main.cj:60-70,402,533`；`apps/desktop/src/ui/` |
| 模型注入点 | `apps/desktop/src/app/model.cj:279-300,520`；`model_flow_test.cj:523` |
| 临时快照播种装置 | `apps/desktop/src/snapshot_harness.cj:15-27`（804 行） |
| FakeServer 现状 | `apps/desktop/src/app/model_flow_test.cj:53-118` |
| 快照 CI advisory + 原因 | `.github/workflows/client-next.yml:485-503` |
| GitHub paths 缺 cui、需加新包 | `.github/workflows/client-next.yml:5-28,30-53` |
| 依赖白名单 | `tools/deps-rules.toml:62-67`、`tools/check-deps.py` |
| 测试矩阵与 Windows D-07 | `docs/testing-roadmap.md:30,116,137,712` |
| 浮层/帧调度/控件身份设计说明 | `packages/cangjie-gui/docs/architecture.md`（帧调度、控件交互身份、键盘焦点、浮层） |
| egui_kittest 参考 | `https://docs.rs/egui_kittest/latest/egui_kittest/` |

## 附录 B：参考链接

- egui_kittest 文档：https://docs.rs/egui_kittest/latest/egui_kittest/
- kittest（AccessKit 测试库）：https://github.com/rerun-io/kittest
- AccessKit：https://github.com/AccessKit/accesskit
