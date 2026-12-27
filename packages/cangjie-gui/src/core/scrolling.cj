package cui.core

import lbase.{Rect, clampF32}

internal let CUI_SCROLL_W: Float32 = 6.0
internal let CUI_SCROLL_MARGIN: Float32 = 2.0
internal let CUI_SCROLL_MIN_THUMB_H: Float32 = 28.0
internal let CUI_SCROLL_WHEEL_STEP: Float32 = 72.0
private let CUI_SCROLL_EASE_MS: Int64 = 140
// 滚动条外观：主流 overlay 胶囊（中性色、无轨道、浅色主题偏黑/深色主题偏白）。
private let CUI_SCROLL_THUMB_ALPHA_IDLE: Float32 = 92.0
private let CUI_SCROLL_THUMB_ALPHA_ACTIVE: Float32 = 176.0
// 惯性滑行参数（逻辑像素 / 毫秒）：松手速度过低不甩出，过高封顶以防飞来飞去。
private let CUI_FLING_MIN_VELOCITY: Float32 = 0.08
private let CUI_FLING_STOP_VELOCITY: Float32 = 0.02
private let CUI_FLING_MAX_VELOCITY: Float32 = 6.0
private let CUI_FLING_DECAY_PER_MS: Float32 = 0.004
private let CUI_FLING_FRAME_CAP_MS: Float32 = 40.0

/**
 * Viewport width a scrollable container reserves for the bar once content overflows,
 * so the bar rides in its own lane instead of covering the content's right edge.
 * Module-visible: popup lists (Dropdown/ComboBox) reserve the same lane.
 */
protected func scrollBarGutter(): Float32 {
    CUI_SCROLL_W + CUI_SCROLL_MARGIN * 2.0
}

protected func scrollOffsetAfterWheel(
    current: Float32,
    wheelY: Float32,
    contentH: Float32,
    viewportH: Float32
): Float32 {
    clampF32(current - wheelY * CUI_SCROLL_WHEEL_STEP, 0.0, maxScrollOffset(contentH, viewportH))
}

/**
 * Retained wheel-scroll motion shared by every scroll surface.
 *
 * Wheel deltas accumulate into a bounded target while the visible offset follows it with an
 * ease-out curve. Direct writes to the offset (thumb dragging, keyboard reveal, restoration) are
 * detected and adopted immediately, so only wheel scrolling is softened.
 */
public class SmoothScroll {
    private let tween: Tween
    private var targetOffset: Float32
    private var lastApplied: Float32
    // 直接拖拽（跟手）状态：起拖时的偏移与指针位置，拖动期间 offset = 起点 + 指针位移。
    private var dragActive = false
    private var dragOriginOffset: Float32 = 0.0
    private var dragOriginPointer: Float32 = 0.0
    private var dragLastMs: UInt64 = 0
    private var dragVelocity: Float32 = 0.0
    // 惯性滑行：松手后按指数衰减推进，直到速度耗尽或碰到边界。
    private var flinging = false
    private var flingVelocity: Float32 = 0.0

    public init(value: Float32) {
        let initial = max(0.0, value)
        tween = Tween(CUI_SCROLL_EASE_MS, Easing.easeOutCubic)
        tween.reset(initial)
        targetOffset = initial
        lastApplied = initial
    }

    /** The visible offset produced by the easing curve. */
    public prop value: Float32 {
        get() {
            tween.value
        }
    }

    /** Whether wheel easing, direct dragging or a momentum fling is currently in flight. */
    public func isMoving(): Bool {
        dragActive || flinging || targetOffset != tween.value || !tween.settled()
    }

    /**
     * Stops any in-flight wheel easing or fling at the currently visible offset.
     * Returns whether something was actually moving.
     */
    public func stopMotion(offset: State<Float32>, contentExtent: Float32, viewportExtent: Float32): Bool {
        let moving = isMoving()
        if (!moving) {
            return false
        }
        let base = if (dragActive) {
            offset.value
        } else {
            tween.value
        }
        let stopAt = clampScrollOffset(base, contentExtent, viewportExtent)
        dragActive = false
        dragVelocity = 0.0
        flinging = false
        flingVelocity = 0.0
        tween.reset(stopAt)
        targetOffset = stopAt
        lastApplied = stopAt
        if (offset.value != stopAt) {
            offset.value = stopAt
        }
        true
    }

    /** Starts a direct drag at `pointerPos`; wheel easing and any fling are cancelled immediately. */
    public func beginDrag(offset: State<Float32>, pointerPos: Float32, atMs: UInt64): Unit {
        let base = offset.value
        flinging = false
        flingVelocity = 0.0
        dragActive = true
        dragOriginOffset = base
        dragOriginPointer = pointerPos
        dragLastMs = atMs
        dragVelocity = 0.0
        tween.reset(base)
        targetOffset = base
        lastApplied = base
    }

    /**
     * Tracks a live pointer drag: the offset follows the pointer 1:1 (clamped to the content),
     * and recent sample velocity is smoothed for the fling that follows release.
     */
    public func updateDrag(offset: State<Float32>, pointerPos: Float32, contentExtent: Float32,
        viewportExtent: Float32, atMs: UInt64): Unit {
        if (!dragActive) {
            return
        }
        let desired = dragOriginOffset + (dragOriginPointer - pointerPos)
        let next = clampScrollOffset(desired, contentExtent, viewportExtent)
        let previous = offset.value
        if (next != previous) {
            offset.value = next
        }
        tween.reset(next)
        targetOffset = next
        lastApplied = next
        if (atMs > dragLastMs) {
            let dt = Float32(Int64(atMs - dragLastMs))
            let instant = clampF32((next - previous) / dt, -CUI_FLING_MAX_VELOCITY, CUI_FLING_MAX_VELOCITY)
            dragVelocity = dragVelocity * 0.55 + instant * 0.45
            dragLastMs = atMs
        }
    }

    /**
     * Ends a direct drag: a fast release flings with decaying momentum, otherwise the offset
     * simply stays where the pointer left it. A pause before release cancels the fling.
     */
    public func endDrag(ctx: UiContext, offset: State<Float32>, contentExtent: Float32,
        viewportExtent: Float32, atMs: UInt64): Unit {
        if (!dragActive) {
            return
        }
        dragActive = false
        let base = clampScrollOffset(offset.value, contentExtent, viewportExtent)
        if (base != offset.value) {
            offset.value = base
        }
        tween.reset(base)
        targetOffset = base
        lastApplied = base
        if (atMs > dragLastMs) {
            let idle = Float32(Int64(atMs - dragLastMs))
            dragVelocity = dragVelocity * max(0.0, 1.0 - idle / 90.0)
        }
        if (fabsScroll(dragVelocity) >= CUI_FLING_MIN_VELOCITY) {
            flinging = true
            flingVelocity = clampF32(dragVelocity, -CUI_FLING_MAX_VELOCITY, CUI_FLING_MAX_VELOCITY)
            dragVelocity = 0.0
            ctx.requestFrame()
        } else {
            dragVelocity = 0.0
            flinging = false
            flingVelocity = 0.0
        }
    }

    /**
     * Adds a wheel delta to the current target. Returns false only when this surface is already
     * settled at the requested edge, allowing an enclosing scroll surface to take the event.
     */
    public func wheel(
        ctx: UiContext,
        offset: State<Float32>,
        wheelDelta: Float32,
        contentExtent: Float32,
        viewportExtent: Float32
    ): Bool {
        scrollBy(ctx, offset, -wheelDelta * CUI_SCROLL_WHEEL_STEP, contentExtent, viewportExtent)
    }

    /** Adds a logical-pixel delta to the target, for custom scroll surfaces and input devices. */
    public func scrollBy(
        ctx: UiContext,
        offset: State<Float32>,
        delta: Float32,
        contentExtent: Float32,
        viewportExtent: Float32
    ): Bool {
        // 滚轮/直接滚动量接管时，立即取消正在进行的惯性或拖拽状态。
        if (dragActive || flinging) {
            dragActive = false
            dragVelocity = 0.0
            flinging = false
            flingVelocity = 0.0
        }
        adoptExternalOffset(offset.value)
        let nextTarget = clampScrollOffset(targetOffset + delta, contentExtent, viewportExtent)
        if (nextTarget != targetOffset) {
            targetOffset = nextTarget
            // The event is handled after layout. Arm the leg one frame earlier so the next layout
            // already shows movement instead of spending an extra frame at progress zero.
            let elapsed = ctx.frame.elapsedMs
            let delta = ctx.frame.deltaMs
            tween.start(atMs: if (elapsed > delta) {
                elapsed - delta
            } else {
                UInt64(0)
            })
            ctx.requestFrame()
            return true
        }
        targetOffset != tween.value || !tween.settled()
    }

    /** Advances the curve, writes the visible offset, and requests frames until it settles. */
    public func animate(
        ctx: UiContext,
        offset: State<Float32>,
        contentExtent: Float32,
        viewportExtent: Float32
    ): Float32 {
        if (dragActive) {
            let clamped = clampScrollOffset(offset.value, contentExtent, viewportExtent)
            if (clamped != offset.value) {
                offset.value = clamped
            }
            targetOffset = clamped
            tween.reset(clamped)
            lastApplied = clamped
            return clamped
        }
        if (flinging) {
            let rawDt = ctx.frame.deltaMs
            let dt = if (rawDt > UInt64(40)) {
                CUI_FLING_FRAME_CAP_MS
            } else {
                Float32(Int64(rawDt))
            }
            if (dt <= 0.0) {
                ctx.requestFrame()
                return offset.value
            }
            let current = offset.value
            let velocity = flingVelocity
            let decay = max(0.5, 1.0 - CUI_FLING_DECAY_PER_MS * dt)
            let nextVelocity = velocity * decay
            let travelled = (velocity + nextVelocity) * 0.5 * dt
            let desired = current + travelled
            let next = clampScrollOffset(desired, contentExtent, viewportExtent)
            let hitEdge = next != desired
            if (next != current) {
                offset.value = next
            }
            tween.reset(next)
            targetOffset = next
            lastApplied = next
            flingVelocity = nextVelocity
            if (hitEdge || fabsScroll(nextVelocity) < CUI_FLING_STOP_VELOCITY) {
                flinging = false
                flingVelocity = 0.0
            } else {
                ctx.requestFrame()
            }
            return next
        }
        adoptExternalOffset(offset.value)
        targetOffset = clampScrollOffset(targetOffset, contentExtent, viewportExtent)
        let next = clampScrollOffset(tween.animate(ctx, target: targetOffset), contentExtent, viewportExtent)
        if (next != offset.value) {
            offset.value = next
        }
        lastApplied = next
        next
    }

    /** Cancels wheel easing / drag / fling and adopts an exact offset. */
    public func reset(value: Float32): Unit {
        let exact = max(0.0, value)
        dragActive = false
        dragVelocity = 0.0
        flinging = false
        flingVelocity = 0.0
        tween.reset(exact)
        targetOffset = exact
        lastApplied = exact
    }

    private func adoptExternalOffset(value: Float32): Unit {
        if (value != lastApplied) {
            reset(value)
        }
    }
}

private func fabsScroll(value: Float32): Float32 {
    if (value < 0.0) {
        -value
    } else {
        value
    }
}

internal func maxScrollOffset(contentH: Float32, viewportH: Float32): Float32 {
    max(0.0, contentH - viewportH)
}

protected func clampScrollOffset(current: Float32, contentH: Float32, viewportH: Float32): Float32 {
    clampF32(current, 0.0, maxScrollOffset(contentH, viewportH))
}

protected func scrollLineIndex(offset: Float32): Int64 {
    Int64(max(0.0, offset) / CUI_SMALL_H)
}

protected func scrollLineRemainder(offset: Float32): Float32 {
    max(0.0, offset) - Float32(scrollLineIndex(offset)) * CUI_SMALL_H
}

/** The scrollbar track rectangle: a fixed-width lane inset from the frame's right edge. */
internal func scrollBarTrackRect(frame: Rect): Rect {
    Rect(frame.right() - CUI_SCROLL_W - CUI_SCROLL_MARGIN, frame.y + CUI_SCROLL_MARGIN, CUI_SCROLL_W,
        max(0.0, frame.h - CUI_SCROLL_MARGIN * 2.0))
}

/** Thumb length, proportional to how much of the content is visible, with a floor. */
internal func scrollThumbHeight(track: Rect, contentH: Float32, viewportH: Float32): Float32 {
    if (contentH <= 0.0) {
        return track.h
    }
    max(CUI_SCROLL_MIN_THUMB_H, track.h * viewportH / contentH)
}

/** Thumb top for a given scroll offset. */
internal func scrollThumbTop(
    track: Rect,
    thumbH: Float32,
    offset: Float32,
    contentH: Float32,
    viewportH: Float32
): Float32 {
    let maxOffset = maxScrollOffset(contentH, viewportH)
    if (maxOffset <= 0.0) {
        return track.y
    }
    track.y + max(0.0, track.h - thumbH) * clampF32(offset / maxOffset, 0.0, 1.0)
}

/** The thumb rectangle, or `None` when the content fits and no bar is shown. */
internal func scrollThumbRect(frame: Rect, offset: Float32, contentH: Float32, viewportH: Float32): ?Rect {
    if (contentH <= viewportH || frame.h <= 0.0) {
        return None
    }
    let track = scrollBarTrackRect(frame)
    let thumbH = scrollThumbHeight(track, contentH, viewportH)
    Some(Rect(track.x, scrollThumbTop(track, thumbH, offset, contentH, viewportH), track.w, thumbH))
}

/** Inverse of `scrollThumbTop`: maps a dragged thumb top back to a scroll offset. */
internal func scrollOffsetForThumbTop(
    thumbTop: Float32,
    track: Rect,
    thumbH: Float32,
    contentH: Float32,
    viewportH: Float32
): Float32 {
    let scrollableTrack = max(0.0, track.h - thumbH)
    if (scrollableTrack <= 0.0) {
        return 0.0
    }
    clampF32((thumbTop - track.y) / scrollableTrack, 0.0, 1.0) * maxScrollOffset(contentH, viewportH)
}

/*
 * Shared thumb-drag controller for any vertical scroll surface. A widget owns one keyed by
 * a stable drag id and forwards its bar presses and moves here, so ScrollView, ListView and
 * TextArea get identical draggable-thumb and track-paging behavior from one implementation.
 */
public class ScrollBar {
    private let dragId: String
    private var grabDy: Float32 = 0.0

    public init(dragId: String) {
        this.dragId = dragId
    }

    /** Whether the thumb is being dragged right now (drives the active highlight). */
    public func dragging(ctx: UiContext): Bool {
        ctx.isDragging(dragId)
    }

    /*
     * Consumes a primary press on the bar: grabs the thumb (recording the grab point so the
     * drag tracks the pointer without jumping) or pages the view when the track is clicked
     * beside the thumb. Returns whether the press belonged to the bar.
     */
    public func press(
        ctx: UiContext,
        frame: Rect,
        offset: State<Float32>,
        contentH: Float32,
        viewportH: Float32,
        x: Float32,
        y: Float32
    ): Bool {
        match (scrollThumbRect(frame, offset.value, contentH, viewportH)) {
            case Some(thumb) =>
                // 视觉滑块只有 4~6vp，抓取热区沿厚度方向放宽 3vp，避免难以点中。
                let hit = Rect(thumb.x - 3.0, thumb.y - 3.0, thumb.w + 6.0, thumb.h + 6.0)
                if (hit.contains(x, y)) {
                    ctx.beginDrag(dragId)
                    grabDy = y - thumb.y
                    return true
                }
                if (scrollBarTrackRect(frame).contains(x, y)) {
                    let direction: Float32 = if (y < thumb.y) {
                        -1.0
                    } else {
                        1.0
                    }
                    offset.value = clampScrollOffset(offset.value + direction * viewportH * Float32(0.9), contentH,
                        viewportH)
                    return true
                }
                false
            case None => false
        }
    }

    /** Continues an in-progress thumb drag, mapping the pointer to a scroll offset. */
    public func drag(
        ctx: UiContext,
        frame: Rect,
        offset: State<Float32>,
        contentH: Float32,
        viewportH: Float32,
        y: Float32
    ): Bool {
        if (ctx.isDragging(dragId) && ctx.leftMouseDown) {
            let track = scrollBarTrackRect(frame)
            let thumbH = scrollThumbHeight(track, contentH, viewportH)
            offset.value = scrollOffsetForThumbTop(y - grabDy, track, thumbH, contentH, viewportH)
            return true
        }
        false
    }
}

protected func drawVerticalScrollBar(
    ctx: UiContext,
    frame: Rect,
    offset: Float32,
    contentH: Float32,
    viewportH: Float32,
    active!: Bool = false,
    reveal!: Float32 = 1.0
): Unit {
    let visibility = max(0.0, min(1.0, reveal))
    if (visibility <= 0.0 || contentH <= viewportH || frame.h <= 0.0) {
        return
    }
    let track = scrollBarTrackRect(frame)
    let thumbH = scrollThumbHeight(track, contentH, viewportH)
    let thumbTop = scrollThumbTop(track, thumbH, offset, contentH, viewportH)
    // 主流 overlay 外观：不画轨道，只有一条中性半透明圆角胶囊滑块。
    // 颜色取 theme.text（深色主题偏白、浅色主题偏黑），悬停/拖动略加粗（5→6vp）。
    let thickness = min(track.w, 4.0 + visibility * (if (active) {
        2.0
    } else {
        1.0
    }))
    let pill = Rect(track.x + (track.w - thickness) * 0.5, thumbTop, thickness, thumbH)
    let alpha = (if (active) {
        CUI_SCROLL_THUMB_ALPHA_ACTIVE
    } else {
        CUI_SCROLL_THUMB_ALPHA_IDLE
    }) * visibility
    ctx.renderer.fillRoundedRect(pill, thickness * 0.5, ctx.theme.text.withAlpha(Int64(alpha)))
}

/*
 * Horizontal counterparts of the scroll-bar geometry above, for surfaces that scroll along x (LazyRow).
 * The offset math (clampScrollOffset, maxScrollOffset, scrollOffsetAfterWheel) is axis-neutral and shared;
 * only the bar's rectangle and thumb differ, so these mirror the vertical helpers along the other axis.
 */

/** The horizontal scrollbar track: a fixed-height lane inset from the frame's bottom edge. */
internal func scrollBarTrackRectH(frame: Rect): Rect {
    Rect(frame.x + CUI_SCROLL_MARGIN, frame.bottom() - CUI_SCROLL_W - CUI_SCROLL_MARGIN,
        max(0.0, frame.w - CUI_SCROLL_MARGIN * 2.0), CUI_SCROLL_W)
}

/** Thumb length along x, proportional to how much of the content is visible, with a floor. */
internal func scrollThumbWidth(track: Rect, contentW: Float32, viewportW: Float32): Float32 {
    if (contentW <= 0.0) {
        return track.w
    }
    max(CUI_SCROLL_MIN_THUMB_H, track.w * viewportW / contentW)
}

/** Thumb left edge for a given scroll offset. */
internal func scrollThumbLeft(
    track: Rect,
    thumbW: Float32,
    offset: Float32,
    contentW: Float32,
    viewportW: Float32
): Float32 {
    let maxOffset = maxScrollOffset(contentW, viewportW)
    if (maxOffset <= 0.0) {
        return track.x
    }
    track.x + max(0.0, track.w - thumbW) * clampF32(offset / maxOffset, 0.0, 1.0)
}

/** The horizontal thumb rectangle, or `None` when the content fits and no bar is shown. */
internal func scrollThumbRectH(frame: Rect, offset: Float32, contentW: Float32, viewportW: Float32): ?Rect {
    if (contentW <= viewportW || frame.w <= 0.0) {
        return None
    }
    let track = scrollBarTrackRectH(frame)
    let thumbW = scrollThumbWidth(track, contentW, viewportW)
    Some(Rect(scrollThumbLeft(track, thumbW, offset, contentW, viewportW), track.y, thumbW, track.h))
}

/** Inverse of `scrollThumbLeft`: maps a dragged thumb left back to a scroll offset. */
internal func scrollOffsetForThumbLeft(
    thumbLeft: Float32,
    track: Rect,
    thumbW: Float32,
    contentW: Float32,
    viewportW: Float32
): Float32 {
    let scrollableTrack = max(0.0, track.w - thumbW)
    if (scrollableTrack <= 0.0) {
        return 0.0
    }
    clampF32((thumbLeft - track.x) / scrollableTrack, 0.0, 1.0) * maxScrollOffset(contentW, viewportW)
}

protected func drawHorizontalScrollBar(
    ctx: UiContext,
    frame: Rect,
    offset: Float32,
    contentW: Float32,
    viewportW: Float32,
    active!: Bool = false,
    reveal!: Float32 = 1.0
): Unit {
    // overlay 风格（macOS / Windows 11 / 移动端）：无轨道、圆角胶囊滑块，随 reveal 渐入渐出，
    // 显现/拖动时略微加粗；中性半透明色在任何主题下都不像强调色进度条。
    let visibility = max(0.0, min(1.0, reveal))
    if (visibility <= 0.0 || contentW <= viewportW || frame.w <= 0.0) {
        return
    }
    let track = scrollBarTrackRectH(frame)
    let thumbW = scrollThumbWidth(track, contentW, viewportW)
    let thumbLeft = scrollThumbLeft(track, thumbW, offset, contentW, viewportW)
    let thickness = min(track.h, 4.0 + visibility * (if (active) {
        2.0
    } else {
        1.0
    }))
    let pill = Rect(thumbLeft, track.y + (track.h - thickness) * 0.5, thumbW, thickness)
    let alpha = (if (active) {
        CUI_SCROLL_THUMB_ALPHA_ACTIVE
    } else {
        CUI_SCROLL_THUMB_ALPHA_IDLE
    }) * visibility
    ctx.renderer.fillRoundedRect(pill, thickness * 0.5, ctx.theme.text.withAlpha(Int64(alpha)))
}

/*
 * Horizontal thumb-drag controller, mirroring `ScrollBar` along x for surfaces that scroll horizontally.
 * A widget owns one keyed by a stable drag id and forwards its bar presses and moves here.
 */
public class HScrollBar {
    private let dragId: String
    private var grabDx: Float32 = 0.0

    public init(dragId: String) {
        this.dragId = dragId
    }

    /** Whether the thumb is being dragged right now (drives the active highlight). */
    public func dragging(ctx: UiContext): Bool {
        ctx.isDragging(dragId)
    }

    /*
     * Consumes a primary press on the bar: grabs the thumb (recording the grab point) or pages the view
     * when the track is clicked beside the thumb. Returns whether the press belonged to the bar.
     */
    public func press(
        ctx: UiContext,
        frame: Rect,
        offset: State<Float32>,
        contentW: Float32,
        viewportW: Float32,
        x: Float32,
        y: Float32
    ): Bool {
        match (scrollThumbRectH(frame, offset.value, contentW, viewportW)) {
            case Some(thumb) =>
                // 视觉滑块只有 4~6vp 高，抓取热区纵向放宽 4vp（主流触控目标 ≥ 14vp）。
                let hit = Rect(thumb.x - 2.0, thumb.y - 4.0, thumb.w + 4.0, thumb.h + 8.0)
                if (hit.contains(x, y)) {
                    ctx.beginDrag(dragId)
                    grabDx = x - thumb.x
                    return true
                }
                if (scrollBarTrackRectH(frame).contains(x, y)) {
                    let direction: Float32 = if (x < thumb.x) {
                        -1.0
                    } else {
                        1.0
                    }
                    offset.value = clampScrollOffset(offset.value + direction * viewportW * Float32(0.9), contentW,
                        viewportW)
                    return true
                }
                false
            case None => false
        }
    }

    /** Continues an in-progress thumb drag, mapping the pointer to a scroll offset. */
    public func drag(
        ctx: UiContext,
        frame: Rect,
        offset: State<Float32>,
        contentW: Float32,
        viewportW: Float32,
        x: Float32
    ): Bool {
        if (ctx.isDragging(dragId) && ctx.leftMouseDown) {
            let track = scrollBarTrackRectH(frame)
            let thumbW = scrollThumbWidth(track, contentW, viewportW)
            offset.value = scrollOffsetForThumbLeft(x - grabDx, track, thumbW, contentW, viewportW)
            return true
        }
        false
    }
}
