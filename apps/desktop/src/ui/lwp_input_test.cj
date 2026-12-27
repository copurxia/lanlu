package lanlu_client_next.ui

// LWP 输入映射测试：协议事件 -> UiEvent 的唯一映射点（lwpEventToUi）。
// 壳侧发的字节在 packages/lplatform-ohos/selftest 已验证，这里验证引擎侧的翻译。

import lwindow.*
import lwindow
import cui.{Key, UiEvent, MouseButton}
import cui.input.Keyboard

func uiEventName(ev: UiEvent): String {
    match (ev) {
        case UiEvent.MouseDown(_, _, _) => "down"
        case UiEvent.MouseMove(_, _) => "move"
        case UiEvent.MouseUp(_, _, _) => "up"
        case UiEvent.MouseWheel(_, _, _, _) => "wheel"
        case UiEvent.TextInput(_) => "text"
        case UiEvent.KeyDown(_, _) => "keydown"
        case UiEvent.KeyUp(_) => "keyup"
        case _ => "other"
    }
}

@Test
func pointerDownMapsToMouseDown(): Unit {
    let ev = LWindowEvent(LWindowEventType.PointerDown, 12.0f32, 34.0f32, 0)
    let ui = lwpEventToUi(ev)
    @Expect(uiEventName(ui), "down")
}

@Test
func pointerMoveAndUpMap(): Unit {
    @Expect(uiEventName(lwpEventToUi(LWindowEvent(LWindowEventType.PointerMove, 1.0f32, 2.0f32, 0))), "move")
    @Expect(uiEventName(lwpEventToUi(LWindowEvent(LWindowEventType.PointerUp, 1.0f32, 2.0f32, 0))), "up")
}

@Test
func axisMapsToWheel(): Unit {
    let ev = LWindowEvent(LWindowEventType.PointerAxis, 0.0f32, -3.0f32, 0)
    @Expect(uiEventName(lwpEventToUi(ev)), "wheel")
}

@Test
func wheelCarriesLastPointerForHitTesting(): Unit {
    // 协议 pointer_axis 只有 dx/dy；引擎命中测试必须用最后指针位置，
    // 之前恒传 (0,0) 导致除左上角覆盖容器的所有滚动区都收不到滚轮。
    lwpNotePointer(120.0f32, 240.0f32)
    match (lwpEventToUi(LWindowEvent(LWindowEventType.PointerAxis, 0.0f32, -3.0f32, 0))) {
        case UiEvent.MouseWheel(dx, dy, x, y) =>
            @Expect(dx, 0.0f32)
            @Expect(dy, -3.0f32)
            @Expect(x, 120.0f32)
            @Expect(y, 240.0f32)
        case _ => @Fail("expected MouseWheel")
    }
    // 未收到过指针位置时回退 (0,0)，不传负数给命中测试。
    lwpNotePointer(-1.0f32, -1.0f32)
    match (lwpEventToUi(LWindowEvent(LWindowEventType.PointerAxis, 0.0f32, -1.0f32, 0))) {
        case UiEvent.MouseWheel(_, _, x, y) =>
            @Expect(x, 0.0f32)
            @Expect(y, 0.0f32)
        case _ => @Fail("expected MouseWheel")
    }
}

@Test
func pageKeysMapFromEvdev(): Unit {
    match (lwpEventToUi(LWindowEvent(LWindowEventType.Key, 0.0f32, 0.0f32, 104, pressed: true))) {
        case UiEvent.KeyDown(Key.PageUp, _) => @Expect(true)
        case UiEvent.KeyDown(_, _) => @Fail("expected Key.PageUp")
        case _ => @Fail("expected KeyDown")
    }
    match (lwpEventToUi(LWindowEvent(LWindowEventType.Key, 0.0f32, 0.0f32, 109, pressed: true))) {
        case UiEvent.KeyDown(Key.PageDown, _) => @Expect(true)
        case UiEvent.KeyDown(_, _) => @Fail("expected Key.PageDown")
        case _ => @Fail("expected KeyDown")
    }
}

@Test
func lwpKeyModifiersFeedKeyboardModifiers(): Unit {
    Keyboard.clearModifiersOverride()
    try {
        let _ = lwpEventToUi(LWindowEvent(LWindowEventType.Key, 0.0f32, 0.0f32, 15, pressed: true, modifiers: 1))
        @Expect(Keyboard.modifiers().shift, true)
        let _ = lwpEventToUi(LWindowEvent(LWindowEventType.Key, 0.0f32, 0.0f32, 15, pressed: true, modifiers: 0))
        @Expect(Keyboard.modifiers().shift, false)
    } finally {
        Keyboard.clearPlatformModifiers()
    }
}

@Test
func textInputCarriesText(): Unit {
    let ev = LWindowEvent(LWindowEventType.TextInput, 0.0f32, 0.0f32, 0, text: "你好")
    match (lwpEventToUi(ev)) {
        case UiEvent.TextInput(t) => @Expect(t, "你好")
        case _ => @Expect("TextInput", "other")
    }
}

@Test
func keyMapsByName(): Unit {
    // evdev 28 = Enter；按下 -> KeyDown
    let down = LWindowEvent(LWindowEventType.Key, 0.0f32, 0.0f32, 28, pressed: true)
    match (lwpEventToUi(down)) {
        // Key 未实现 Equatable，@Expect 不能直接比枚举：用模式匹配落到布尔断言。
        case UiEvent.KeyDown(Key.Enter, _) => @Expect(true)
        case UiEvent.KeyDown(_, _) => @Fail("expected Key.Enter")
        case _ => @Fail("expected KeyDown")
    }
    let up = LWindowEvent(LWindowEventType.Key, 0.0f32, 0.0f32, 28, pressed: false)
    @Expect(uiEventName(lwpEventToUi(up)), "keyup")
}

@Test
func letterKeyMapsFromEvdev(): Unit {
    // evdev 16..25 = Q..P；映射契约是**大写 ASCII**（Key.Letter(65+idx)，与 SDL 路径一致）。
    let ev = LWindowEvent(LWindowEventType.Key, 0.0f32, 0.0f32, 17, pressed: true)  // 'w' 键
    match (lwpEventToUi(ev)) {
        case UiEvent.KeyDown(Key.Letter(code), _) => @Expect(code, UInt8(87))  // 'W'
        case UiEvent.KeyDown(_, _) => @Fail("expected Key.Letter('W')")
        case _ => @Fail("expected KeyDown")
    }
}

@Test
func unknownKindMapsToUnknown(): Unit {
    let ev = LWindowEvent(LWindowEventType.Unknown, 0.0f32, 0.0f32, 0)
    @Expect(uiEventName(lwpEventToUi(ev)), "other")
}
