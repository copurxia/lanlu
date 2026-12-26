package cui.desktop

import lbase.{Rect, Size}
import std.collection.ArrayList
import cui.base.{Key, MouseButton, UiEvent}
import cui.controls.{Checkbox, Drawer, DrawerEdge, Dropdown, Modal}
import cui.core.{Button, CursorShape, SemanticsNode, State, UiContext, Widget, ZStack, VStack, emit}
import cui.input.Keyboard
import cui.text.TextField

private func needsAnotherFrame(out: FrameOutcome): Bool {
    if (out.continuousRequested || out.stateChanged) {
        return true
    }
    match (out.timedDeadlineMs) {
        case Some(deadline) => deadline <= out.elapsedMs
        case None => false
    }
}

private func settle(session: UiSession, maxSteps!: Int64 = 240): Unit {
    var out = session.step()
    var steps: Int64 = 1
    while (steps < maxSteps && needsAnotherFrame(out)) {
        out = session.step()
        steps += 1
    }
    if (needsAnotherFrame(out)) {
        throw Exception("session did not settle within " + maxSteps.toString() + " frames")
    }
}

private func clickSession(session: UiSession, x: Float32, y: Float32): Unit {
    let _ = session.step(
        [
            UiEvent.MouseMove(x, y),
            UiEvent.MouseDown(MouseButton.Left, x, y),
            UiEvent.MouseUp(MouseButton.Left, x, y)
        ]
    )
    settle(session)
}

private func nodeOf(nodes: Array<SemanticsNode>, key: String): SemanticsNode {
    for (node in nodes) {
        if (node.testId == key || node.id == key) {
            return node
        }
    }
    throw Exception("semantic node not found: " + key)
}

private func visibleNodeOf(nodes: Array<SemanticsNode>, key: String): ?SemanticsNode {
    for (node in nodes) {
        if (node.visible && !node.occluded && (node.testId == key || node.id == key)) {
            return Some(node)
        }
    }
    None
}

private func findRoleAndLabel(nodes: Array<SemanticsNode>, roleName: String, label: String): ?SemanticsNode {
    for (node in nodes) {
        if (node.visible && node.role.name() == roleName && node.label == label) {
            return Some(node)
        }
    }
    None
}

private func expandedOf(node: SemanticsNode): Bool {
    match (node.expanded) {
        case Some(value) => value
        case None => false
    }
}

private func checkedOf(node: SemanticsNode): Bool {
    match (node.checked) {
        case Some(value) => value
        case None => false
    }
}

private class ClickProbe <: Widget {
    private let clicks: ArrayList<Int64>
    private var frame = Rect.zero()

    init(clicks: ArrayList<Int64>) {
        this.clicks = clicks
        emit(this)
    }

    public func measure(_: UiContext, available: Size): Size {
        Size(available.w, available.h)
    }

    public func layout(_: UiContext, rect: Rect): Unit {
        frame = rect
    }

    public func draw(_: UiContext): Unit {}

    public func handle(ctx: UiContext, event: UiEvent): Bool {
        match (event) {
            case UiEvent.MouseDown(MouseButton.Left, x, y) =>
                if (frame.contains(x, y)) {
                    clicks.add(ctx.clickCount)
                }
            case _ => ()
        }
        false
    }
}

private class HoverRecord {
    var hovered: Bool = false
}

private class HoverProbe <: Widget {
    private let id: String
    private let record: HoverRecord
    private var frame = Rect.zero()

    init(id: String, record: HoverRecord) {
        this.id = id
        this.record = record
        emit(this)
    }

    public func measure(_: UiContext, available: Size): Size {
        Size(available.w, available.h)
    }

    public func layout(_: UiContext, rect: Rect): Unit {
        frame = rect
    }

    public func draw(ctx: UiContext): Unit {
        record.hovered = ctx.isHovered(id)
    }

    public func handle(ctx: UiContext, event: UiEvent): Bool {
        match (event) {
            case UiEvent.MouseMove(x, y) =>
                if (frame.contains(x, y)) {
                    ctx.claimHover(id, CursorShape.Interactive)
                }
            case _ => ()
        }
        false
    }
}

private class LayoutRecord {
    var layoutWidth: Float32 = 0.0
}

private class LayoutProbe <: Widget {
    private let record: LayoutRecord
    private var frame = Rect.zero()

    init(record: LayoutRecord) {
        this.record = record
        emit(this)
    }

    public func measure(_: UiContext, available: Size): Size {
        Size(available.w, 60.0)
    }

    public func layout(_: UiContext, rect: Rect): Unit {
        frame = rect
        record.layoutWidth = rect.w
    }

    public func draw(_: UiContext): Unit {}

    public func handle(_: UiContext, _: UiEvent): Bool {
        false
    }
}

@Test
func uiSessionRoutesTabAndShiftTabFocus(): Unit {
    let session = UiSession(
        400.0,
        300.0,
        view: {
            => VStack {
                Button("First", {=> ()}).key("first").testId("first")
                Button("Second", {=> ()}).key("second").testId("second")
                Button("Third", {=> ()}).key("third").testId("third")
            }
        },
        enableSemantics: true
    )
    settle(session)
    @Expect(nodeOf(session.lastSemantics(), "first").focused, false)

    let _ = session.step([UiEvent.KeyDown(Key.Tab, false), UiEvent.KeyUp(Key.Tab)])
    settle(session)
    @Expect(session.focusId, "first")
    @Expect(nodeOf(session.lastSemantics(), "first").focused, true)

    let _ = session.step([UiEvent.KeyDown(Key.Tab, false), UiEvent.KeyUp(Key.Tab)])
    settle(session)
    @Expect(session.focusId, "second")
    @Expect(nodeOf(session.lastSemantics(), "second").focused, true)

    Keyboard.overrideModifiers(shift: true, ctrl: false, alt: false, gui: false)
    try {
        let _ = session.step([UiEvent.KeyDown(Key.Tab, false), UiEvent.KeyUp(Key.Tab)])
    } finally {
        Keyboard.clearModifiersOverride()
    }
    settle(session)
    @Expect(session.focusId, "first")
    @Expect(nodeOf(session.lastSemantics(), "first").focused, true)
}

@Test
func uiSessionModalBlocksBackgroundAndEscapeCloses(): Unit {
    let open = State<Bool>(true)
    let backgroundClicks = State<Int64>(0)
    let session = UiSession(
        420.0,
        320.0,
        view: {
            => VStack {
                Button("Background", {=> backgroundClicks.value += 1}).key("bg").testId("bg")
                Modal(open) {
                    Button("Confirm", {=> ()}).key("confirm").testId("confirm")
                }
            }
        },
        enableSemantics: true
    )
    settle(session)
    let nodes = session.lastSemantics()
    var dialogVisible = false
    for (node in nodes) {
        if (node.modal && node.visible) {
            dialogVisible = true
        }
    }
    @Expect(dialogVisible, true)
    @Expect(nodeOf(nodes, "bg").occluded, true)
    @Expect(nodeOf(nodes, "confirm").inModal, true)

    let bg = nodeOf(nodes, "bg")
    let b = bg.bounds
    clickSession(session, b.x + b.w / 2.0, b.y + b.h / 2.0)
    @Expect(open.value, false)
    @Expect(backgroundClicks.value, Int64(0))
    @Expect(visibleNodeOf(session.lastSemantics(), "confirm").isNone(), true)

    open.value = true
    settle(session)
    @Expect(visibleNodeOf(session.lastSemantics(), "confirm").isSome(), true)
    let _ = session.step([UiEvent.KeyDown(Key.Escape, false), UiEvent.KeyUp(Key.Escape)])
    settle(session)
    @Expect(open.value, false)
    @Expect(visibleNodeOf(session.lastSemantics(), "confirm").isNone(), true)
}

@Test
func uiSessionDropdownOverlayPrioritizesClicks(): Unit {
    let selected = State<Int64>(0)
    let backgroundClicks = State<Int64>(0)
    let session = UiSession(
        420.0,
        320.0,
        view: {
            => VStack {
                Button("Background", {=> backgroundClicks.value += 1}).key("bg").testId("bg")
                Dropdown(["One", "Two", "Three"], selected, key: "choice")
            }
        },
        enableSemantics: true
    )
    settle(session)
    let combo = nodeOf(session.lastSemantics(), "choice")
    @Expect(expandedOf(combo), false)
    let b = combo.bounds
    clickSession(session, b.x + b.w / 2.0, b.y + b.h / 2.0)
    @Expect(expandedOf(nodeOf(session.lastSemantics(), "choice")), true)

    match (findRoleAndLabel(session.lastSemantics(), "MenuItem", "Two")) {
        case Some(option) =>
            let r = option.bounds
            clickSession(session, r.x + r.w / 2.0, r.y + r.h / 2.0)
        case None => throw Exception("dropdown option not published")
    }
    @Expect(selected.value, Int64(1))
    @Expect(findRoleAndLabel(session.lastSemantics(), "MenuItem", "Two").isNone(), true)
    @Expect(nodeOf(session.lastSemantics(), "choice").label, "Two")
    @Expect(backgroundClicks.value, Int64(0))

    // 重新打开后在背景按钮上点一下：浮层先吃下事件并关闭，背景按钮不会被误触。
    let again = nodeOf(session.lastSemantics(), "choice").bounds
    clickSession(session, again.x + again.w / 2.0, again.y + again.h / 2.0)
    @Expect(expandedOf(nodeOf(session.lastSemantics(), "choice")), true)
    let bg = nodeOf(session.lastSemantics(), "bg")
    let bb = bg.bounds
    clickSession(session, bb.x + bb.w / 2.0, bb.y + bb.h / 2.0)
    @Expect(expandedOf(nodeOf(session.lastSemantics(), "choice")), false)
    @Expect(backgroundClicks.value, Int64(0))
}

@Test
func uiSessionPublishesControlSemanticsAndTestIds(): Unit {
    let text = State<String>("")
    let checked = State<Bool>(false)
    let session = UiSession(
        480.0,
        320.0,
        view: {
            => VStack {
                Button("Save", {=> ()}).key("save").testId("save")
                TextField(text, key: "name", label: Some("Name"))
                Checkbox("Agree", checked).key("agree")
            }
        },
        enableSemantics: true
    )
    settle(session)
    let nodes = session.lastSemantics()
    let save = nodeOf(nodes, "save")
    @Expect(save.role.name(), "Button")
    @Expect(save.label, "Save")
    @Expect(save.testId, "save")
    let name = nodeOf(nodes, "name")
    @Expect(name.role.name(), "TextField")
    @Expect(name.label, "Name")
    @Expect(name.value, "")
    let agree = nodeOf(nodes, "agree")
    @Expect(agree.role.name(), "Checkbox")
    @Expect(agree.label, "Agree")
    @Expect(checkedOf(agree), false)

    let b = agree.bounds
    clickSession(session, b.x + b.w / 2.0, b.y + b.h / 2.0)
    @Expect(checked.value, true)
    @Expect(checkedOf(nodeOf(session.lastSemantics(), "agree")), true)

    let quiet = UiSession(200.0, 120.0, view: {
        => Button("Quiet", {=> ()}).key("quiet")
    })
    settle(quiet)
    @Expect(quiet.lastSemantics().size, Int64(0))
}

@Test
func uiSessionDrawerClearsSemanticsAfterClose(): Unit {
    let open = State<Bool>(false)
    let session = UiSession(
        420.0,
        320.0,
        view: {
            => ZStack {
                Button("Open", {=> open.value = true}).key("open").testId("open")
                Drawer(open, edge: DrawerEdge.Right, width: 240.0) {
                    Button("Inside", {=> ()}).key("inside").testId("inside")
                }
            }
        },
        enableSemantics: true
    )
    settle(session)
    @Expect(visibleNodeOf(session.lastSemantics(), "inside").isNone(), true)
    open.value = true
    settle(session)
    @Expect(visibleNodeOf(session.lastSemantics(), "inside").isSome(), true)
    open.value = false
    settle(session)
    @Expect(visibleNodeOf(session.lastSemantics(), "inside").isNone(), true)
}

@Test
func uiSessionTracksMultiClickCount(): Unit {
    let clicks = ArrayList<Int64>()
    let session = UiSession(
        300.0,
        200.0,
        view: {
            => ClickProbe(clicks)
        },
        enableSemantics: false
    )
    settle(session)
    let _ = session.step(
        [
            UiEvent.MouseMove(100.0, 100.0),
            UiEvent.MouseDown(MouseButton.Left, 100.0, 100.0),
            UiEvent.MouseUp(MouseButton.Left, 100.0, 100.0)
        ]
    )
    let _ = session.step(
        [
            UiEvent.MouseDown(MouseButton.Left, 102.0, 101.0),
            UiEvent.MouseUp(MouseButton.Left, 102.0, 101.0)
        ]
    )
    @Expect(clicks.size, Int64(2))
    @Expect(clicks[0], Int64(1))
    @Expect(clicks[1], Int64(2))
}

@Test
func uiSessionHoverResolvesToSingleWinner(): Unit {
    let lowerRecord = HoverRecord()
    let upperRecord = HoverRecord()
    let session = UiSession(
        300.0,
        200.0,
        view: {
            => ZStack {
                HoverProbe("lower", lowerRecord)
                HoverProbe("upper", upperRecord)
            }
        },
        enableSemantics: false
    )
    settle(session)
    @Expect(lowerRecord.hovered, false)
    @Expect(upperRecord.hovered, false)
    let _ = session.step([UiEvent.MouseMove(150.0, 100.0)])
    // 后声明的子节点先派发事件并先 claim，hover 仲裁只留唯一赢家。
    @Expect(lowerRecord.hovered, false)
    @Expect(upperRecord.hovered, true)
}

@Test
func uiSessionResizeRelayoutsNextFrame(): Unit {
    let record = LayoutRecord()
    let session = UiSession(
        320.0,
        220.0,
        view: {
            => LayoutProbe(record)
        },
        enableSemantics: false
    )
    settle(session)
    @Expect(session.width, 320.0)
    @Expect(record.layoutWidth, 320.0)
    let _ = session.step([UiEvent.WindowResized(640, 480)])
    settle(session)
    @Expect(session.width, 640.0)
    @Expect(session.height, 480.0)
    @Expect(record.layoutWidth, 640.0)
}
