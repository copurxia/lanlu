package cui_kittest

import cui.*

/** Minimal fake UI loop that mimics DesktopApp's remote drain/publish cycle for loopback tests. */
class RemoteTestUi {
    let server: RemoteTestServer
    var running = true
    var paused = false
    var frames: UInt64 = 0
    var focus: String = ""
    var width: Float32 = 800.0
    var height: Float32 = 600.0
    var clickedCount: Int64 = 0
    var lastClickX: Float32 = -1.0
    var lastClickY: Float32 = -1.0
    var wheelDx: Float32 = 0.0
    var wheelDy: Float32 = 0.0
    var wheelX: Float32 = -1.0
    var wheelY: Float32 = -1.0
    var lastText: String = ""
    var lastKeyDown: Bool = false
    var lastKeyCtrl: Bool = false
    var quitSeen: Bool = false

    init(server: RemoteTestServer) {
        this.server = server
    }

    func nodes(): Array<SemanticsNode> {
        let label = if (clickedCount > 0) {
            "clicked " + clickedCount.toString()
        } else {
            "card"
        }
        let button = SemanticsNode(SemanticsRole.Button, Rect(10.0, 20.0, 100.0, 40.0), id: "card-1",
            testId: "card-1", label: label, actions: [SemanticsAction.Click])
        let field = SemanticsNode(SemanticsRole.TextField, Rect(10.0, 100.0, 200.0, 30.0), id: "input-1",
            testId: "input-1", label: "input", value: lastText, focused: focus == "input-1",
            actions: [SemanticsAction.Click, SemanticsAction.TypeText])
        [button, field]
    }

    func stateText(): String {
        "page=Library\nnote=你好\ncount=" + clickedCount.toString()
    }

    func publishInitial(): Unit {
        server.publishState(stateText())
        server.publishFrame(nodes(), width, height, focus, frames, Int64(0), false)
    }

    func applyEvents(events: Array<UiEvent>): Unit {
        for (ev in events) {
            match (ev) {
                case UiEvent.MouseDown(MouseButton.Left, x, y) =>
                    clickedCount += 1
                    lastClickX = x
                    lastClickY = y
                case UiEvent.MouseWheel(dx, dy, x, y) =>
                    wheelDx += dx
                    wheelDy += dy
                    wheelX = x
                    wheelY = y
                case UiEvent.TextInput(text) => lastText = text
                case UiEvent.KeyDown(Key.Enter, _) =>
                    lastKeyDown = true
                    lastKeyCtrl = Keyboard.modifiers().ctrl
                case _ => ()
            }
        }
    }

    func runLoop(): Unit {
        while (running) {
            if (paused) {
                sleep(Duration.millisecond * 2)
                continue
            }
            let batch = server.drainActions()
            if (!batch.hadWork) {
                server.publishState(stateText())
                sleep(Duration.millisecond * 2)
                continue
            }
            if (batch.hasResize) {
                width = Float32(batch.resizeWidth)
                height = Float32(batch.resizeHeight)
            }
            match (batch.focus) {
                case Some(id) => focus = id
                case None => ()
            }
            if (batch.quit) {
                quitSeen = true
                running = false
            }
            match (batch.mods) {
                case Some(m) =>
                    Keyboard.overrideModifiers(shift: m.shift, ctrl: m.ctrl, alt: m.alt, gui: m.gui)
                    try {
                        applyEvents(batch.events)
                    } finally {
                        Keyboard.clearModifiersOverride()
                    }
                case None => applyEvents(batch.events)
            }
            frames += 1
            server.publishState(stateText())
            server.publishFrame(nodes(), width, height, focus, frames, batch.gen, false)
            server.publishIdle(batch.gen, width, height, focus, frames)
        }
    }
}

@Test
func remoteHarnessLoopbackCoversActionsSemanticsAndState(): Unit {
    let server = RemoteTestServer(0u16, { => () })
    let ui = RemoteTestUi(server)
    ui.publishInitial()
    let fut = spawn {
        ui.runLoop()
    }
    var harness: ?RemoteHarness = None
    try {
        let h = RemoteHarness.connect(port: server.port)
        harness = Some(h)
        // 初始语义树与查询
        h.refreshSemantics()
        @Expect(h.getByTestId("card-1").label, "card")
        @Expect(h.getByTestId("card-1").role.name(), "Button")
        @Expect(h.getByTestId("input-1").isFocused, false)
        @Expect(h.queryByTestId("missing").isNone(), true)
        // 点击：真实指针事件坐标 = 节点中心
        h.getByTestId("card-1").click()
        h.settle()
        @Expect(h.getByTestId("card-1").label, "clicked 1")
        @Expect(ui.clickedCount, Int64(1))
        @Expect(ui.lastClickX, 60.0f32)
        @Expect(ui.lastClickY, 40.0f32)
        // 双击（两次左键按下）与右键（不计入左键）
        h.doubleClickAt(30.0, 30.0)
        h.settle()
        @Expect(ui.clickedCount, Int64(3))
        h.rightClickAt(30.0, 30.0)
        h.settle()
        @Expect(ui.clickedCount, Int64(3))
        // 拖拽：左键按下一次
        h.dragAt(10.0, 10.0, 50.0, 60.0)
        h.settle()
        @Expect(ui.clickedCount, Int64(4))
        // 滚轮：显式坐标 + 默认视口中心
        h.scrollAt(120.0, 220.0, 0.0, -120.0)
        h.settle()
        @Expect(ui.wheelDy, -120.0f32)
        @Expect(ui.wheelX, 120.0f32)
        @Expect(ui.wheelY, 220.0f32)
        h.scrollBy(4.0, 8.0)
        h.settle()
        @Expect(ui.wheelDx, 4.0f32)
        @Expect(ui.wheelDy, -112.0f32)
        @Expect(ui.wheelX, 400.0f32)
        @Expect(ui.wheelY, 300.0f32)
        // 焦点、UTF-8 文本与带修饰键的按键
        h.getByTestId("input-1").focus()
        h.settle()
        @Expect(h.getByTestId("input-1").isFocused, true)
        @Expect(h.info().focusId, "input-1")
        h.typeText("你好")
        h.pressKey(Key.Enter, ctrl: true)
        h.settle()
        @Expect(ui.lastText, "你好")
        @Expect(ui.lastKeyDown, true)
        @Expect(ui.lastKeyCtrl, true)
        @Expect(h.getByTestId("input-1").value, "你好")
        // 状态快照
        @Expect(h.state("page") ?? "", "Library")
        @Expect(h.state("note") ?? "", "你好")
        @Expect(h.state("missing").isNone(), true)
        @Expect(h.stateAll(), "page=Library\nnote=你好\ncount=4")
        // 缩放：缓存视口更新，后续 scrollBy 默认中心跟随
        h.resize(1024.0, 768.0)
        h.settle()
        let info = h.info()
        @Expect(info.width, 1024.0f32)
        @Expect(info.height, 768.0f32)
        h.scrollBy(0.0, 10.0)
        h.settle()
        @Expect(ui.wheelX, 512.0f32)
        @Expect(ui.wheelY, 384.0f32)
        // SETTLE 超时：暂停假 UI 线程，动作无法被消费
        ui.paused = true
        h.pressKey(Key.Escape)
        var timedOut = false
        try {
            h.settle(timeoutMs: 80)
        } catch (_: Exception) {
            timedOut = true
        }
        @Expect(timedOut, true)
        ui.paused = false
        h.settle()
        // QUIT：应用侧收到退出请求
        h.quit()
        var waited = 0
        while (!ui.quitSeen && waited < 100) {
            sleep(Duration.millisecond * 5)
            waited += 1
        }
        @Expect(ui.quitSeen, true)
    } finally {
        match (harness) {
            case Some(h) => h.close()
            case None => ()
        }
        ui.running = false
        fut.get()
        server.close()
    }
}


/**
 * 真机/运行中应用的只读冒烟：设置 KITTEST_REMOTE=host:port 时执行，未设置时直接跳过。
 * 验证连接、稳定等待、视口信息、语义树与 state 快照均可用；不注入交互动作。
 */
@Test
func remoteHarnessDeviceSmokeWhenConfigured(): Unit {
    match (RemoteHarness.fromEnv(checkAccessibility: false)) {
        case None => return
        case Some(h) =>
            try {
                h.ping()
                h.settle(timeoutMs: 30000)
                let info = h.info()
                @Expect(info.width > 0.0, true)
                @Expect(info.height > 0.0, true)
                let nodes = h.queryAll()
                @Expect(nodes.size > 0, true)
                let stateText = h.stateAll()
                @Expect(stateText.size > 0, true)
                let _ = h.diagnostics()
            } finally {
                h.close()
            }
    }
}
