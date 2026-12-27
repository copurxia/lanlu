# cui_kittest

面向 CangjieGUI（`cui`）应用的无窗口 UI 自动化测试库，接口风格参考
[egui_kittest](https://docs.rs/egui_kittest/latest/egui_kittest/)：用**语义节点树**查询和断言界面，
用真实指针/键盘/文本事件驱动交互，并等待界面稳定后校验可访问名与语义快照。

包名 `cui_kittest`，位于 `packages/cangjie-kittest`，只依赖 `cui` 与仓颉标准库，不引入
原生库或第三方依赖（`cjpm.toml` 仅为链接 CUI 保留 `-lSDL3 -lSDL3_ttf`）。测试运行时不创建
SDL 窗口，不依赖显示设备。

## 快速开始

```cangjie
import cui.*
import cui_kittest.*

@Test
func example(): Unit {
    let checked = State<Bool>(false)
    let clicks = State<Int64>(0)
    let h = HarnessBuilder().size(360.0, 220.0).build {
        Checkbox("Accept terms", checked).key("terms")
        Button("Save", {=> clicks.value += 1}).key("save")
    }

    h.run()
    @Expect(h.getByKey("terms").isChecked, false)

    h.getByKey("terms").click()
    h.run()
    @Expect(checked.value, true)
    @Expect(h.getByKey("terms").isChecked, true)

    h.getByTestId("save").click()
    h.run()
    @Expect(clicks.value, Int64(1))
    h.checkAccessibleNames()
}
```

`build { ... }` 里的视图就是普通 CUI 声明式界面：`UiSession` 与生产 `DesktopApp` 共用同一套
build → layout → 事件路由（浮层优先、Tab 焦点、hover 结算、点击计数）→ Frame → draw 管线。
`getByTestId` 同时匹配语义节点的 `testId` 与 `id`，测试选择器可用 `.testId(...)` 显式标注，
也可复用控件已有的 `.key(...)`。

## API 概览

### 构建与帧驱动

```cangjie
let h = HarnessBuilder()
    .size(800.0, 600.0)           // 逻辑视口
    .theme(Theme.light())
    .stepMs(16)                   // 每次 step/advance 的确定性帧步长
    .maxSteps(120)                // run()/runUntil() 默认最大帧数
    .checkAccessibility(true)     // run() 结束时自动检查可访问名（默认 true）
    .snapshotDir("tests/snapshots/semantics")
    .surfaceDrawErrors(true)      // draw 异常直接抛给测试（默认 true）
    .build { /* CUI 视图 */ }
```

| 方法 | 说明 |
|---|---|
| `step()` / `step(events)` | 推进一帧；`step()` 会分发队列中的动作事件 |
| `advance(dtMs)` | 显式推进确定性时钟并步进一帧（例如等 Tooltip 延迟） |
| `resize(w, h)` | 改变视口尺寸并请求重绘 |
| `setTheme(theme)` | 切换测试会话主题 |
| `run(maxSteps!)` | 步进到稳定：无待处理动作、无持续帧请求、本帧无 State 写入、无已到期定时帧 |
| `runUntil(predicate, maxSteps!)` | 步进到谓词为真（适合 Toast 等持续请求帧的场景） |
| `uiSession()` | 访问底层 `UiSession`（如 `focusId`、`lastSemantics()`、`clearRememberedState()`） |

`run()` 超限会抛出异常，异常消息包含最后一帧的 `continuousRequested`、
`stateChanged`、定时 deadline、耗时以及完整语义节点树，便于定位未收敛原因。

### 查询与节点

| 查询 | 行为 |
|---|---|
| `getByTestId` / `queryByTestId` / `getAllByTestId` | 按 `testId` 或 `id` 查询 |
| `getByKey` / `queryByKey` | 按节点 `id`/`testId` 查询（`.key(...)` 生成的交互身份） |
| `getByLabel` / `queryByLabel` / `getAllByLabel` | 按可访问名精确匹配 |
| `getByRole` / `queryByRole` / `getAllByRole` | 按 `SemanticsRole` 查询 |
| `getByRoleAndLabel` / `queryByRoleAndLabel` | 角色 + 可访问名组合查询 |
| `find` / `all` / `queryAll` / `allNodes` | 自定义谓词/遍历；默认过滤 `occluded` 与不可见节点 |

`getBy*` 找到 0 个或多个节点都会失败并列出当前帧候选节点；`queryBy*` 返回 `?Node`。

`Node` 暴露：`role`、`label`、`value`、`testId`、`id`、`bounds`、`isEnabled`、`isVisible`、
`isFocused`、`isChecked` / `checkedValue`、`isSelected`、`isExpanded`、`isModal`、
`isOccluded`、`isInModal`、`actions`、`describe()`。

### 动作

动作只生成真实 `UiEvent`，经由与生产一致的壳侧路由分发；调用后需要 `run()`/`step()`
让界面稳定再断言。

| 动作 | 说明 |
|---|---|
| `node.click()` / `node.doubleClick()` / `node.hover()` | 在节点中心合成指针事件 |
| `node.focus()` | 将键盘焦点移到节点交互身份（`id`） |
| `h.clickAt(x, y)` / `doubleClickAt` / `rightClickAt` / `hoverAt` | 按坐标合成指针事件（右键按下/抬起可打开 ContextMenu） |
| `h.dragAt(x1, y1, x2, y2)` | 按下左键从起点拖动到终点后抬起 |
| `h.typeText(s)` | 注入文本输入（需先聚焦输入框） |
| `h.pressKey(key, shift!, ctrl!, alt!, gui!)` | 合成按键；`Tab`/`Shift+Tab` 走壳侧焦点遍历 |
| `h.scrollBy(dx, dy, x!, y!)` / `scrollAt(x, y, dx, dy)` | 合成滚轮事件 |

### 可访问名检查

`checkAccessibleNames()`（`run()` 默认自动调用，可用
`.checkAccessibility(false)` 关闭）要求所有启用且可交互的角色——`Button`、`Checkbox`、
`Switch`、`RadioButton`、`TextField`、`TextArea`、`ComboBox`、`Dropdown`、`Slider`、
`Stepper`、`Link`、`Tab`、`MenuItem`——具有非空 `label`。失败时列出每个违规节点的
role/testId/bounds。

### 语义快照

```cangjie
let text = h.snapshotSemantics("library_browse")
```

- 默认目录 `tests/snapshots/semantics/`（由 `snapshotDir(...)` 覆盖），文件名为 `<name>.txt`。
- 格式为每行一个可见语义节点：`role=... label="..." testId="..." id="..." value="..." bounds=(x,y,w,h) enabled=... visible=... focused=... checked=... selected=... expanded=... modal=... occluded=...`。
- 首次生成/有意更新：设置环境变量 `KITTEST_UPDATE_SNAPSHOTS=1` 后运行测试。
- 未设置时与入库文本逐字比较，差异会打印 expected/actual 并失败。
- 只建议对固定 fixture、固定语言、固定视口大小的稳定页面做快照；动态页面用行为断言。

## 自测与平台说明

```bash
cd packages/cangjie-kittest
cjpm test --no-color --timeout-each 60s
```

自测（`src/harness_test.cj`）覆盖 Button/Checkbox/TextField/Tab 焦点/Modal 遮挡与 Esc/
Dropdown 浮层选项查询与外部点击/懒加载列表滚动/Tooltip 定时出现/焦点动作/查询失败诊断/
可访问名检查/快照格式等；不创建窗口，CI Linux 直接运行。client-next 的页面级接入见
`apps/desktop/src/testing/` 与 `apps/desktop/README.md`。

第一版边界：

- 不做像素截图/视觉 diff（依赖 lgpu 离屏 surface，另行立项）；
- 不模拟 OS 级自动化，也不承诺 Windows GUI 自动化（沿用 `docs/testing-roadmap.md` D-07）；
- headless 文本度量按字符数估算，适合语义与命中路径断言，不适合真实字体宽度微调；
- 滚动使用 `scrollBy`/`scrollAt` 驱动，暂未提供自动寻找懒加载项的 `scrollIntoView`；
- 语义节点由控件在 layout/draw 阶段发布；未接入语义的自绘控件可用 `.testId(...)` /
  `.semantics(...)` 显式标注。

## 目录

```text
packages/cangjie-kittest/
├── cjpm.toml
├── README.md
└── src/
    ├── harness.cj          # HarnessBuilder / Harness / run / actions / accessibility / snapshots
    ├── semantics_query.cj  # Node 视图与状态访问
    ├── format.cj           # 语义快照文本格式、角色判定、目录工具
    └── harness_test.cj     # 自测用例
```
