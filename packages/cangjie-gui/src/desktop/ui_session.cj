package cui.desktop

import lbase.Rect
import std.env.getVariable
import std.fs.{File, Path}
import cui.base.{FrameInfo, Key, MouseButton, Renderer, UiEvent}
import cui.core.{SemanticsNode, SemanticsRecorder, StateStore, Theme, UiContext, Widget, buildRoot}
import cui.core.{currentStateGeneration, drawTooltip}
import cui.input.Keyboard

/**
 * Result of advancing a [UiSession] by one frame. The frame-building phases are shared with
 * [DesktopApp], so tests observe the same routing and request signals as production.
 */
public class FrameOutcome {
    public let redrawn: Bool
    /** Whether widget code requested another immediate frame (animation / FrameHandler). */
    public let continuousRequested: Bool
    /** Earliest timed-frame deadline registered by this frame, on the session clock. */
    public let timedDeadlineMs: ?UInt64
    /** Whether any State write happened between the start and end of this frame. */
    public let stateChanged: Bool
    public let closeRequested: Bool
    public let elapsedMs: UInt64
    public let deltaMs: UInt64
    public let eventCount: Int64
    /** Semantic nodes published during this frame (empty unless semantics recording is on). */
    public let semantics: Array<SemanticsNode>

    internal init(
        redrawn!: Bool,
        continuousRequested!: Bool,
        timedDeadlineMs!: ?UInt64,
        stateChanged!: Bool,
        closeRequested!: Bool,
        elapsedMs!: UInt64,
        deltaMs!: UInt64,
        eventCount!: Int64,
        semantics!: Array<SemanticsNode>
    ) {
        this.redrawn = redrawn
        this.continuousRequested = continuousRequested
        this.timedDeadlineMs = timedDeadlineMs
        this.stateChanged = stateChanged
        this.closeRequested = closeRequested
        this.elapsedMs = elapsedMs
        this.deltaMs = deltaMs
        this.eventCount = eventCount
        this.semantics = semantics
    }
}

/**
 * A frame-driven CUI session without an SDL window or renderer device. It owns the build →
 * layout → event routing → Frame event → draw pipeline shared with DesktopApp, plus a
 * deterministic frame clock for tests. Semantic recording is opt-in.
 */
public class UiSession {
    private let ctx: UiContext
    private let stateStore: StateStore
    private let view: () -> Unit
    private let stepMsValue: UInt64
    private let surfaceDrawErrors: Bool
    private var viewportW: Float32
    private var viewportH: Float32
    private var clockMs: UInt64 = 0
    private var frameNumber: UInt64 = 0
    private var lastWidget: ?Widget = None
    private var lastOutcome: ?FrameOutcome = None
    private var lastContinuous: Bool = false
    private var frameEventCount: Int64 = 0
    private var frameStateChanged: Bool = false
    private var frameDrawErrorsSurface: Bool = true
    /** Per-frame semantic recorder. Assign Some(recorder) to enable recording. */
    public var semantics: ?SemanticsRecorder = None

    internal var lastBuildNs: UInt64 = 0
    internal var lastLayoutNs: UInt64 = 0
    internal var lastEventNs: UInt64 = 0

    public init(
        width: Float32,
        height: Float32,
        view!: () -> Unit,
        theme!: Theme = Theme.light(),
        enableSemantics!: Bool = false,
        stepMs!: UInt64 = 16,
        surfaceDrawErrors!: Bool = true
    ) {
        let renderer = Renderer.headless()
        renderer.enableHeadlessDraw()
        let context = UiContext(renderer, theme)
        context.viewportWidth = max(1.0, width)
        context.viewportHeight = max(1.0, height)
        this.ctx = context
        this.stateStore = StateStore()
        this.view = view
        this.stepMsValue = max(UInt64(1), stepMs)
        this.surfaceDrawErrors = surfaceDrawErrors
        this.viewportW = max(1.0, width)
        this.viewportH = max(1.0, height)
        this.semantics = if (enableSemantics) {
            Some(SemanticsRecorder())
        } else {
            None
        }
    }

    /// Internal constructor used by DesktopApp to share its UiContext and StateStore.
    internal init(
        ctx: UiContext,
        stateStore: StateStore,
        view: () -> Unit,
        surfaceDrawErrors!: Bool
    ) {
        this.ctx = ctx
        this.stateStore = stateStore
        this.view = view
        this.stepMsValue = UInt64(16)
        this.surfaceDrawErrors = surfaceDrawErrors
        this.viewportW = max(1.0, ctx.viewportWidth)
        this.viewportH = max(1.0, ctx.viewportHeight)
    }

    /** Advances one frame with no external input. */
    public func step(): FrameOutcome {
        stepInternal([], stepMsValue, false)
    }

    /** Advances one frame, dispatching [events] in arrival order against the fresh tree. */
    public func step(events: Array<UiEvent>): FrameOutcome {
        stepInternal(events, stepMsValue, false)
    }

    /** Moves the deterministic clock forward by [dtMs] and advances one frame. */
    public func advance(dtMs: UInt64): FrameOutcome {
        stepInternal([], dtMs, true)
    }

    /** Resizes the logical viewport and schedules a repaint. */
    public func resize(width: Float32, height: Float32): Unit {
        viewportW = max(1.0, width)
        viewportH = max(1.0, height)
        ctx.requestFrame()
    }

    public func requestFrame(): Unit {
        ctx.requestFrame()
    }

    public func requestClose(): Unit {
        ctx.requestClose()
    }

    public func clearRememberedState(): Unit {
        stateStore.clear()
    }

    /** Moves keyboard focus to [id] and requests a frame so the new focus is laid out. */
    public func focus(id: String): Unit {
        ctx.focus(id)
        ctx.requestFrame()
    }

    public func setTheme(theme: Theme): Unit {
        ctx.theme = theme
        ctx.requestFrame()
    }

    public func enableSemantics(enabled: Bool): Unit {
        if (enabled) {
            if (semantics.isNone()) {
                semantics = Some(SemanticsRecorder())
            }
        } else {
            semantics = None
        }
    }

    /** The widget tree from the most recent frame. */
    public func widgetSnapshot(): ?Widget {
        lastWidget
    }

    public prop width: Float32 {
        get() {
            viewportW
        }
    }

    public prop height: Float32 {
        get() {
            viewportH
        }
    }

    public prop focusId: String {
        get() {
            ctx.focusId
        }
    }

    public prop closeRequested: Bool {
        get() {
            ctx.shouldClose
        }
    }

    /** Whether the most recent frame requested another immediate frame. */
    public func pumpFrameRequest(): Bool {
        lastContinuous
    }

    public func lastSemantics(): Array<SemanticsNode> {
        match (lastOutcome) {
            case Some(outcome) => outcome.semantics
            case None => []
        }
    }

    private func stepInternal(events: Array<UiEvent>, deltaMs: UInt64, explicitClock: Bool): FrameOutcome {
        if (explicitClock) {
            clockMs += deltaMs
        } else if (frameNumber > 0) {
            clockMs += max(UInt64(1), deltaMs)
        }
        ctx.frame = FrameInfo(clockMs, deltaMs)
        ctx.viewportWidth = viewportW
        ctx.viewportHeight = viewportH
        prepareFrame(events)
        drawPreparedFrame()
        frameNumber += 1
        completeFrame()
    }

    /**
     * Builds the tree, lays it out, dispatches events and the Frame event. Shared with
     * DesktopApp; callers must follow with a draw pass and [completeFrame].
     */
    internal func prepareFrame(events: Array<UiEvent>): Unit {
        ctx.semantics = semantics
        match (semantics) {
            case Some(recorder) => recorder.beginFrame()
            case None => ()
        }
        frameEventCount = events.size
        let genBefore = currentStateGeneration()
        let focusBefore = ctx.focusId

        let tBuild = FrameProfiler.now()
        let widget = buildRoot(view, stateStore)
        lastWidget = Some(widget)
        let tLayout = FrameProfiler.now()

        ctx.adoptFocusRing(stateStore.focusRing())
        widget.layout(ctx, Rect(0.0, 0.0, ctx.viewportWidth, ctx.viewportHeight))
        let tEvents = FrameProfiler.now()

        for (event in events) {
            preparePointer(ctx, event)
            routeShellEvent(ctx, widget, event, {w, h => resizeFromEvent(w, h)}, {=> ()})
            completePointer(ctx, event)
        }
        let _ = widget.handle(ctx, UiEvent.Frame(ctx.frame))
        let tEnd = FrameProfiler.now()

        lastBuildNs = tLayout - tBuild
        lastLayoutNs = tEvents - tLayout
        lastEventNs = tEnd - tEvents
        frameStateChanged = currentStateGeneration() != genBefore || ctx.focusId != focusBefore
    }

    internal func drawPreparedFrame(): Unit {
        match (lastWidget) {
            case Some(widget) => drawTreePass(ctx, widget, surfaceDrawErrors)
            case None => ()
        }
    }

    internal func completeFrame(): FrameOutcome {
        let continuous = ctx.takeFrameRequest()
        let deadline = ctx.takeTimedFrameRequest()
        var nodes: Array<SemanticsNode> = []
        match (semantics) {
            case Some(recorder) =>
                recorder.endFrame()
                nodes = recorder.nodes()
            case None => ()
        }
        lastContinuous = continuous
        let outcome = FrameOutcome(
            redrawn: true,
            continuousRequested: continuous,
            timedDeadlineMs: deadline,
            stateChanged: frameStateChanged,
            closeRequested: ctx.shouldClose,
            elapsedMs: ctx.frame.elapsedMs,
            deltaMs: ctx.frame.deltaMs,
            eventCount: frameEventCount,
            semantics: nodes
        )
        lastOutcome = Some(outcome)
        outcome
    }

    private func resizeFromEvent(width: Int32, height: Int32): Unit {
        viewportW = max(1.0, Float32(width))
        viewportH = max(1.0, Float32(height))
        ctx.requestFrame()
    }
}

/**
 * Draws the widget tree, tooltip and active overlays. Production catches draw failures so one
 * bad widget cannot crash the process; test sessions surface them instead.
 */
internal func drawTreePass(ctx: UiContext, widget: Widget, surfaceDrawErrors: Bool): Unit {
    // Cleared before the tree so only a control hovered this frame shows a tooltip; the
    // tree registers into the slot during draw, and the overlay is painted last, on top.
    ctx.clearTooltip()
    // Cleared before the tree so a closed popup leaves no overlay; each open control
    // re-registers during draw, and the stack is painted last, above the tree — bottom-up,
    // so a popup opened inside a dialog paints above the dialog.
    ctx.clearActiveOverlay()
    // Cleared before the tree so only this frame's focused caret (re-reported during
    // draw, including inside dialog overlays) anchors the IME candidate window.
    ctx.clearTextInputAnchor()
    if (surfaceDrawErrors) {
        widget.draw(ctx)
    } else {
        // 容错：单个 widget 的绘制异常不应该让整个应用终止（真机曾因一次 lgpu 异常整进程 abort）。
        // 记录到 $HOME/draw_error.txt 便于定位，然后继续本帧其余绘制。
        try {
            widget.draw(ctx)
        } catch (e: Exception) {
            let home = getVariable("HOME") ?? "."
            try {
                File.writeTo(Path(home + "/draw_error.txt"), (e.toString() + "\n").toArray())
            } catch (_) {}
        }
    }
    // Tooltips yield to an open popup or dialog — standard desktop behaviour, and it
    // stops a background control's bubble from ghosting through the modal backdrop.
    if (!ctx.hasOverlay()) {
        drawTooltip(ctx, ctx.viewportWidth, ctx.viewportHeight)
    }
    // 层断点（lgpu 后端）：浮层（Modal/Drawer/菜单/Toast）在树绘制结束后才注册并绘制，...
    ctx.renderer.layerMark()
    ctx.drawActiveOverlay()
}

internal func preparePointer(ctx: UiContext, event: UiEvent): Unit {
    match (event) {
        case UiEvent.MouseMove(x, y) => rememberMouse(ctx, x, y)
        case UiEvent.MouseDown(MouseButton.Left, x, y) =>
            rememberMouse(ctx, x, y)
            ctx.leftMouseDown = true
        case UiEvent.MouseUp(MouseButton.Left, x, y) => rememberMouse(ctx, x, y)
        case UiEvent.DropFile(_, x, y) => rememberMouse(ctx, x, y)
        case UiEvent.DropText(_, x, y) => rememberMouse(ctx, x, y)
        case UiEvent.DropPosition(x, y) => rememberMouse(ctx, x, y)
        case _ => ()
    }
}

internal func completePointer(ctx: UiContext, event: UiEvent): Unit {
    match (event) {
        case UiEvent.MouseUp(MouseButton.Left, _, _) =>
            ctx.leftMouseDown = false
            ctx.clearDrag()
            ctx.clearPress()
        case _ => ()
    }
}

internal func rememberMouse(ctx: UiContext, x: Float32, y: Float32): Unit {
    ctx.mouseX = x
    ctx.mouseY = y
}

/**
 * Routes one event through the shell rules shared by DesktopApp and UiSession: window-level
 * events first, then overlays top-most first, then the tree — with pointer bookkeeping
 * bracketing both paths.
 */
internal func routeShellEvent(
    ctx: UiContext,
    widget: Widget,
    event: UiEvent,
    onResize: (Int32, Int32) -> Unit,
    onCursor: () -> Unit
): Unit {
    match (event) {
        case UiEvent.Quit => ctx.requestClose()
        case UiEvent.WindowResized(w, h) => onResize(w, h)
        case UiEvent.MouseMove(_, _) =>
            ctx.beginHoverTest()
            if (!ctx.dispatchOverlay(event)) {
                let _ = widget.handle(ctx, event)
            }
            ctx.settleHover()
            onCursor()
        case UiEvent.MouseDown(MouseButton.Left, x, y) =>
            ctx.recordPress(x, y)
            if (ctx.dispatchOverlay(event)) {
                return
            }
            ctx.beginPointerPress()
            let _ = widget.handle(ctx, event)
            ctx.settleFocusAfterPress()
        case UiEvent.KeyDown(Key.Tab, _) =>
            if (ctx.dispatchOverlay(event)) {
                return
            }
            if (Keyboard.modifiers().shift) {
                ctx.focusPrevious()
            } else {
                ctx.focusNext()
            }
        case _ =>
            if (!ctx.dispatchOverlay(event)) {
                let _ = widget.handle(ctx, event)
            }
    }
}
