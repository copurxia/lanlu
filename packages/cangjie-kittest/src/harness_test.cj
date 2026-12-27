package cui_kittest

import cui.*

@Test
func buttonClickFiresCallbackAndDisabledDoesNot(): Unit {
    let clicks = State<Int64>(0)
    let h = HarnessBuilder().size(360.0, 220.0).build {
        Button("Save", {=> clicks.value += 1}).key("save").testId("save")
        Button("Disabled", {=> clicks.value += 100}).key("disabled").testId("disabled").enabled(false)
    }

    @Expect(h.getByTestId("save").label, "Save")
    @Expect(h.getByTestId("disabled").isEnabled, false)

    h.getByTestId("disabled").click()
    h.run()
    @Expect(clicks.value, Int64(0))

    h.getByTestId("save").click()
    h.run()
    @Expect(clicks.value, Int64(1))
}

@Test
func checkboxToggleUpdatesStateAndSemantics(): Unit {
    let checked = State<Bool>(false)
    let h = HarnessBuilder().size(360.0, 220.0).build {
        Checkbox("Accept terms", checked).key("terms")
    }

    @Expect(!h.getByTestId("terms").isChecked)
    h.getByTestId("terms").click()
    h.run()
    @Expect(checked.value)
    @Expect(h.getByTestId("terms").isChecked)
    @Expect(h.getByLabel("Accept terms").role.name(), "Checkbox")
}

@Test
func textFieldTypeTextUpdatesValueAndSemantics(): Unit {
    let text = State<String>("")
    let h = HarnessBuilder().size(420.0, 220.0).build {
        TextField(text, key: "email", label: Some("Email"))
    }

    let field = h.getByTestId("email")
    @Expect(field.label, "Email")
    @Expect(field.value, "")

    field.click()
    h.run()
    @Expect(h.uiSession().focusId, "email")

    h.typeText("hello")
    h.run()
    @Expect(text.value, "hello")
    @Expect(h.getByTestId("email").value, "hello")
}

@Test
func tabAndShiftTabMoveFocus(): Unit {
    let h = HarnessBuilder().size(420.0, 220.0).build {
        Button("First", {=> ()}).key("first")
        Button("Second", {=> ()}).key("second")
    }

    h.pressKey(Key.Tab)
    h.run()
    @Expect(h.uiSession().focusId, "first")
    @Expect(h.getByTestId("first").isFocused)

    h.pressKey(Key.Tab)
    h.run()
    @Expect(h.uiSession().focusId, "second")
    @Expect(h.getByTestId("second").isFocused)

    h.pressKey(Key.Tab, shift: true)
    h.run()
    @Expect(h.uiSession().focusId, "first")
}

@Test
func modalOccludesBackgroundAndEscapeDismisses(): Unit {
    let open = State<Bool>(true)
    let clicked = State<Bool>(false)
    let h = HarnessBuilder().size(520.0, 360.0).build {
        Button("Background", {=> clicked.value = true}).key("bg")
        Modal(open) {
            Button("Confirm", {=> clicked.value = true}).key("confirm")
        }
    }

    @Expect(h.queryByTestId("bg").isNone())
    let dialog = h.getByRole(SemanticsRole.Dialog)
    @Expect(dialog.isModal)
    @Expect(dialog.isInModal == false)
    let confirm = h.getByTestId("confirm")
    @Expect(confirm.isInModal)

    confirm.click()
    h.run()
    @Expect(clicked.value)

    h.pressKey(Key.Escape)
    h.run()
    @Expect(!open.value)
    @Expect(h.queryByRole(SemanticsRole.Dialog).isNone())
    @Expect(h.getByTestId("bg").isVisible)
}

@Test
func queryFailureDiagnosticsListCandidates(): Unit {
    let h = HarnessBuilder().size(320.0, 180.0).build {
        Button("Alpha", {=> ()}).key("alpha")
    }
    var caught = false
    var message = ""
    try {
        h.getByTestId("missing")
    } catch (e: Exception) {
        caught = true
        message = e.toString()
    }
    @Expect(caught)
    @Expect(message.contains("Alpha"))
    @Expect(message.contains("role=Button"))
}

@Test
func accessibilityCheckRejectsUnlabeledButton(): Unit {
    let h = HarnessBuilder().size(280.0, 160.0).build {
        Button("", {=> ()}).key("icon-only")
    }
    var failed = false
    try {
        h.checkAccessibleNames()
    } catch (e: Exception) {
        failed = e.toString().contains("icon-only") || e.toString().contains("no accessible label")
    }
    @Expect(failed)
}

@Test
func semanticsSnapshotFormatIsDeterministic(): Unit {
    let h = HarnessBuilder().size(320.0, 180.0).build {
        Button("Save", {=> ()}).key("save").testId("save")
    }
    let text = formatSemanticsSnapshot(h.queryAll())
    @Expect(text.contains("role=Button"))
    @Expect(text.contains("label=\"Save\""))
    @Expect(text.contains("testId=\"save\""))
    @Expect(text.contains("id=\"save\""))
    @Expect(text.contains("bounds=("))
}

@Test
func disabledButtonStillPublishesDisabledNode(): Unit {
    let h = HarnessBuilder().size(320.0, 180.0).build {
        Button("Blocked", {=> ()}).key("blocked").enabled(false)
    }
    let node = h.getByTestId("blocked")
    @Expect(node.isEnabled, false)
    @Expect(node.label, "Blocked")
}

@Test
func focusActionMovesKeyboardFocusAndSemantics(): Unit {
    let h = HarnessBuilder().size(360.0, 220.0).build {
        VStack {
            Button("First", {=> ()}).key("first").testId("first")
            Button("Second", {=> ()}).key("second").testId("second")
        }
    }
    h.run()
    @Expect(h.getByTestId("second").isFocused, false)
    h.getByTestId("second").focus()
    h.run()
    @Expect(h.uiSession().focusId, "second")
    @Expect(h.getByTestId("second").isFocused, true)
    @Expect(h.getByTestId("first").isFocused, false)
}

@Test
func dropdownOverlayOptionsQueryableAndOutsideClickDismisses(): Unit {
    let selected = State<Int64>(0)
    let backgroundClicks = State<Int64>(0)
    let h = HarnessBuilder().size(360.0, 260.0).build {
        VStack {
            Button("Background", {=> backgroundClicks.value += 1}).key("bg").testId("bg")
            Dropdown(["One", "Two", "Three"], selected, key: "choice")
        }
    }
    h.run()
    @Expect(h.getByKey("choice").isExpanded, false)
    h.getByKey("choice").click()
    h.run()
    @Expect(h.getByKey("choice").isExpanded, true)
    let option = h.getByRoleAndLabel(SemanticsRole.MenuItem, "Two")
    @Expect(option.isSelected, false)
    option.click()
    h.run()
    @Expect(selected.value, Int64(1))
    @Expect(h.queryByRole(SemanticsRole.MenuItem).isNone(), true)
    @Expect(h.getByKey("choice").label, "Two")
    @Expect(backgroundClicks.value, Int64(0))

    // Open again; a click over the background button is eaten by the popup overlay (dismiss
    // only), so the background button must not activate.
    h.getByKey("choice").click()
    h.run()
    @Expect(h.getByKey("choice").isExpanded, true)
    let bg = h.getByTestId("bg")
    let b = bg.bounds
    h.clickAt(b.x + b.w / 2.0, b.y + b.h / 2.0)
    h.run()
    @Expect(h.getByKey("choice").isExpanded, false)
    @Expect(backgroundClicks.value, Int64(0))
}

// A release-only sensor, like app-level custom click layers: it triggers on MouseUp without
// requiring a prior MouseDown press state, so it exposes overlay click-through directly.
class ReleaseProbe <: Widget {
    private let clicks: State<Int64>
    private let sizeValue: Size
    private var frame = Rect.zero()

    init(clicks: State<Int64>, width: Float32, height: Float32) {
        this.clicks = clicks
        this.sizeValue = Size(width, height)
        emit(this)
    }

    public func measure(_: UiContext, available: Size): Size {
        Size(min(sizeValue.w, available.w), min(sizeValue.h, available.h))
    }

    public func layout(_: UiContext, rect: Rect): Unit {
        frame = rect
    }

    public func draw(_: UiContext): Unit {}

    public func handle(_: UiContext, event: UiEvent): Bool {
        match (event) {
            case UiEvent.MouseUp(MouseButton.Left, x, y) =>
                if (frame.contains(x, y)) {
                    clicks.value += 1
                    return true
                }
            case _ => ()
        }
        false
    }
}

@Test
func dropdownSelectionDoesNotClickThroughToUnderlyingControl(): Unit {
    let selected = State<Int64>(0)
    let underlyingClicks = State<Int64>(0)
    let h = HarnessBuilder().size(360.0, 240.0).build {
        ZStack {
            ReleaseProbe(underlyingClicks, 360.0, 240.0)
            Dropdown(["Alpha", "Beta", "Gamma"], selected, key: "choice").width(200.0)
        }.alignment(Alignment.TopLeading)
    }
    h.run()
    h.getByKey("choice").click()
    h.run()
    @Expect(h.getByKey("choice").isExpanded, true)
    // The opening click's release lands on the field itself; only the option release matters.
    underlyingClicks.value = 0
    let option = h.getByRoleAndLabel(SemanticsRole.MenuItem, "Alpha")
    option.click()
    h.run()
    @Expect(selected.value, Int64(0))
    @Expect(h.getByKey("choice").isExpanded, false)
    @Expect(underlyingClicks.value, Int64(0))
}

@Test
func lazyColumnScrollRevealsLaterRows(): Unit {
    let h = HarnessBuilder().size(300.0, 220.0).build {
        LazyColumn(60, 50.0, id: "lazy") {
            i => Button("Row ${i}", {=> ()}).key("row-${i}").testId("row-${i}")
        }
    }
    h.run()
    @Expect(h.queryByTestId("row-0").isSome(), true)
    @Expect(h.queryByTestId("row-30").isNone(), true)
    h.scrollBy(0.0, -20.0, x: 150.0, y: 110.0)
    h.run(maxSteps: 240)
    @Expect(h.queryByTestId("row-0").isNone(), true)
    @Expect(h.queryByTestId("row-30").isSome(), true)
}

@Test
func rightClickOpensContextMenuAndDragTracksPointer(): Unit {
    let chosen = State<Int64>(0)
    let dragDelta = State<Float32>(0.0)
    let h = HarnessBuilder().size(360.0, 260.0).build {
        VStack {
            ContextMenu(items: [MenuItem("Inspect", {=> chosen.value = 1})], key: "menu") {
                Button("Target", {=> ()}).key("target").testId("target")
            }
            DragProbe(dragDelta, key: "drag").testId("drag")
        }
    }
    h.run()
    let target = h.getByTestId("target").bounds
    h.rightClickAt(target.x + target.w / 2.0, target.y + target.h / 2.0)
    h.run()
    h.getByRoleAndLabel(SemanticsRole.MenuItem, "Inspect").click()
    h.run()
    @Expect(chosen.value, Int64(1))

    let drag = h.getByTestId("drag").bounds
    h.dragAt(drag.x + 10.0, drag.y + 10.0, drag.x + 70.0, drag.y + 20.0)
    h.run()
    @Expect(dragDelta.value > 0.0)
}

class DragProbe <: Widget {
    private let delta: State<Float32>
    private var frame = Rect.zero()
    private var dragging = false
    private var startX: Float32 = 0.0

    init(delta: State<Float32>, key!: ?String = None) {
        this.delta = delta
        emit(this)
    }

    public func measure(_: UiContext, available: Size): Size {
        Size(min(200.0, available.w), min(60.0, available.h))
    }

    public func layout(_: UiContext, rect: Rect): Unit {
        frame = rect
    }

    public func draw(_: UiContext): Unit {}

    public func handle(_: UiContext, event: UiEvent): Bool {
        match (event) {
            case UiEvent.MouseDown(MouseButton.Left, x, y) =>
                if (frame.contains(x, y)) {
                    dragging = true
                    startX = x
                    return true
                }
            case UiEvent.MouseMove(x, _) =>
                if (dragging) {
                    delta.value = x - startX
                    return true
                }
            case UiEvent.MouseUp(MouseButton.Left, _, _) =>
                if (dragging) {
                    dragging = false
                    return true
                }
            case _ => ()
        }
        false
    }
}

@Test
func tooltipAppearsAfterHoverDelay(): Unit {
    let h = HarnessBuilder().size(360.0, 220.0).build {
        Tooltip(text: "Helpful hint") {
            Button("Hover", {=> ()}).key("hover").testId("hover")
        }
    }
    h.run()
    let b = h.getByTestId("hover").bounds
    h.hoverAt(b.x + b.w / 2.0, b.y + b.h / 2.0)
    h.step()
    @Expect(h.queryByLabel("Helpful hint").isNone(), true)
    h.advance(600)
    @Expect(h.queryByLabel("Helpful hint").isSome(), true)
}
