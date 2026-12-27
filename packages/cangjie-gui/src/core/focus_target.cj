package cui.core

import lbase.{Rect, Size}
import cui.base.{Key, MouseButton, UiEvent}
import std.collection.ArrayList

public func registerFocusStop(id: String): Unit {
    registerFocusable(id)
}

public func reregisterFocusStop(previousId: String, id: String): Unit {
    reregisterFocusable(previousId, id)
}

public class FocusTarget <: Widget {
    private let id: String
    private let child: Widget
    private let onClick: () -> Unit
    private let accessibleLabel: String
    private let accessibleTestId: String
    private var frame = Rect.zero()

    public init(
        onClick!: () -> Unit,
        key!: ?String = None,
        label!: String = "",
        testId!: String = "",
        body!: () -> Unit
    ) {
        this.id = resolveControlKey(key, "FocusTarget")
        this.onClick = onClick
        this.accessibleLabel = label
        this.accessibleTestId = testId
        this.child = buildChild(body)
        registerFocusable(this.id)
        emit(this)
    }

    public func key(value: String): FocusTarget {
        requireControlId(value, "FocusTarget")
        reregisterFocusable(id, value)
        this
    }

    public func measure(ctx: UiContext, available: Size): Size {
        child.measure(ctx, available)
    }

    public func layout(ctx: UiContext, rect: Rect): Unit {
        frame = rect
        child.layout(ctx, rect)
        let nodeTestId: ?String = if (accessibleTestId.size > 0) {
            Some(accessibleTestId)
        } else {
            None
        }
        ctx.publishSemantics(
            SemanticsNode(
                SemanticsRole.Button,
                rect,
                id: id,
                testId: nodeTestId,
                label: accessibleLabel,
                focused: ctx.hasFocus(id),
                actions: [SemanticsAction.Click, SemanticsAction.Focus]
            )
        )
    }

    public func draw(ctx: UiContext): Unit {
        child.draw(ctx)
        if (ctx.showFocusRing(id)) {
            drawFocusRing(ctx, frame, ctx.theme.controlRadius)
        }
    }

    public func handle(ctx: UiContext, event: UiEvent): Bool {
        // 子树中的交互控件（嵌套 ClickArea、内部按钮等）优先消费指针与按键事件，
        // 只有子树无人处理时才由本节点按框内命中的整块区域触发。
        if (child.handle(ctx, event)) {
            return true
        }
        // 悬停认领放在子树之后：内层传感器（如卡片 HoverLift）先声明自己的 hoverId，
        // 外层整块焦点区再兜底，避免 wrapper 抢走悬停导致内层浮层操作条不出现。
        claimHoverIfInside(ctx, event, frame, id, CursorShape.Interactive)
        match (event) {
            case UiEvent.MouseDown(MouseButton.Left, x, y) =>
                if (frame.contains(x, y)) {
                    ctx.focus(id)
                    ctx.press(id)
                    return true
                }
            case UiEvent.MouseUp(MouseButton.Left, x, y) =>
                if (ctx.isPressed(id)) {
                    if (frame.contains(x, y)) {
                        onClick()
                    }
                    return true
                }
            case UiEvent.KeyDown(Key.Enter, _) => return activateIfFocused(ctx)
            case UiEvent.KeyDown(Key.Space, _) => return activateIfFocused(ctx)
            case _ => ()
        }
        false
    }

    private func activateIfFocused(ctx: UiContext): Bool {
        if (ctx.hasFocus(id)) {
            onClick()
            true
        } else {
            false
        }
    }

    public func focusableId(): ?String {
        Some(id)
    }

    public func focusableIds(): Array<String> {
        let ids = ArrayList<String>()
        ids.add(id)
        for (stop in child.focusableIds()) {
            ids.add(stop)
        }
        ids.toArray()
    }

    public func isFlexible(): Bool {
        child.isFlexible()
    }

    public func flexWeight(): Float32 {
        child.flexWeight()
    }

    public func acceptsStretch(axis: Axis): Bool {
        child.acceptsStretch(axis)
    }

    public func participatesInLayout(): Bool {
        child.participatesInLayout()
    }
}
