package chui.core

import sdl.{Rect, clampF32}

internal let CUI_SCROLL_W: Float32 = 6.0
internal let CUI_SCROLL_MARGIN: Float32 = 2.0
internal let CUI_SCROLL_MIN_THUMB_H: Float32 = 18.0
internal let CUI_SCROLL_WHEEL_STEP: Float32 = 72.0

/** Whether wheel input moves immediately or follows a retained easing curve. */
public enum ScrollBehavior {
    | Immediate
    | Smooth
}

public func scrollBehaviorName(value: ScrollBehavior): String {
    match (value) {
        case ScrollBehavior.Immediate => "immediate"
        case ScrollBehavior.Smooth => "smooth"
    }
}

/**
 * Wheel-scrolling policy shared by scrollable containers, lists, tables and popup menus.
 * `web()` is the framework default and follows the active theme motion level; `immediate()`
 * preserves the pre-animation behavior. Construct a value directly to choose the wheel step,
 * exact/automatic duration and easing curve.
 */
public struct ScrollOptions {
    public let behavior: ScrollBehavior
    public let wheelStep: Float32
    public let animation: AnimationSpec
    public let bar: ScrollBarStyle
    /** Extra logical-pixel space between overflowing content and the scrollbar lane. */
    public let contentInset: Float32

    public init(
        behavior!: ScrollBehavior = ScrollBehavior.Smooth,
        wheelStep!: Float32 = CUI_SCROLL_WHEEL_STEP,
        bar!: ScrollBarStyle = ScrollBarStyle(),
        contentInset!: Float32 = 0.0,
        animation!: AnimationSpec = AnimationSpec.automatic(
            duration: Motion.normal,
            easing: Easing.CubicBezier(0.22, 1.0, 0.36, 1.0)
        )
    ) {
        if (!(wheelStep > 0.0 && wheelStep <= Float32.Max)) {
            throw IllegalArgumentException("scroll wheel step must be positive")
        }
        this.behavior = behavior
        this.bar = bar
        if (!(contentInset >= 0.0 && contentInset <= Float32.Max)) {
            throw IllegalArgumentException("scroll content inset must be finite and non-negative")
        }
        this.contentInset = contentInset
        this.wheelStep = wheelStep
        this.animation = animation
    }

    /** Browser-like wheel motion that follows Basic / Standard / Full theme timing. */
    public static func web(
        wheelStep!: Float32 = CUI_SCROLL_WHEEL_STEP,
        bar!: ScrollBarStyle = ScrollBarStyle(),
        contentInset!: Float32 = 0.0,
        duration!: UInt64 = Motion.normal,
        easing!: Easing = Easing.CubicBezier(0.22, 1.0, 0.36, 1.0)
    ): ScrollOptions {
        ScrollOptions(behavior: ScrollBehavior.Smooth, wheelStep: wheelStep, bar: bar, contentInset: contentInset,
            animation: AnimationSpec.automatic(duration: duration, easing: easing))
    }

    /** Immediate wheel motion with no retained animation. */
    public static func immediate(wheelStep!: Float32 = CUI_SCROLL_WHEEL_STEP,
        bar!: ScrollBarStyle = ScrollBarStyle(),
        contentInset!: Float32 = 0.0): ScrollOptions {
        ScrollOptions(behavior: ScrollBehavior.Immediate, wheelStep: wheelStep, bar: bar, contentInset: contentInset,
            animation: AnimationSpec(duration: UInt64(1), easing: Easing.Linear))
    }
}

/*
 * Retained wheel motion. Repeated wheel events accumulate against the previous target, while a
 * direct offset write (scrollbar, keyboard reveal or application-owned State) cancels the motion.
 * Widgets retain one through localState and drive it from layout/draw with the frame delta.
 */
protected class ScrollMotion {
    private var from: Float32
    private var targetOffset: Float32
    private var lastApplied: Float32
    private var elapsedMs: UInt64 = UInt64(0)
    private var moving = false

    public init(value: Float32) {
        let initial = max(0.0, value)
        this.from = initial
        this.targetOffset = initial
        this.lastApplied = initial
    }

    public func active(): Bool {
        moving
    }

    /** Admission against the pending target lets exhausted smooth scrolling chain outward. */
    public func canWheel(current: Float32, delta: Float32, content: Float32, viewport: Float32): Bool {
        if (!(delta >= -Float32.Max && delta <= Float32.Max) || delta == 0.0) { return false }
        syncExternal(current)
        let base = if (moving) { targetOffset } else { current }
        let limit = maxScrollOffset(content, viewport)
        (delta > 0.0 && base > 0.0) || (delta < 0.0 && base < limit)
    }

    public func cancel(value: Float32): Unit {
        let next = max(0.0, value)
        from = next
        targetOffset = next
        lastApplied = next
        elapsedMs = UInt64(0)
        moving = false
    }

    public func wheel(
        current: Float32,
        wheelDelta: Float32,
        contentExtent: Float32,
        viewportExtent: Float32,
        options: ScrollOptions
    ): Float32 {
        syncExternal(current)
        let maxOffset = maxScrollOffset(contentExtent, viewportExtent)
        let baseTarget = if (moving) { targetOffset } else { current }
        let nextTarget = clampF32(baseTarget - wheelDelta * options.wheelStep, 0.0, maxOffset)
        match (options.behavior) {
            case ScrollBehavior.Immediate =>
                cancel(nextTarget)
                nextTarget
            case ScrollBehavior.Smooth =>
                from = clampF32(current, 0.0, maxOffset)
                targetOffset = nextTarget
                lastApplied = from
                elapsedMs = UInt64(0)
                moving = targetOffset != from
                from
        }
    }

    public func advance(
        current: Float32,
        contentExtent: Float32,
        viewportExtent: Float32,
        motionLevel: MotionLevel,
        reduceMotion: Bool,
        deltaMs: UInt64,
        options: ScrollOptions
    ): Float32 {
        syncExternal(current)
        let maxOffset = maxScrollOffset(contentExtent, viewportExtent)
        let boundedCurrent = clampF32(current, 0.0, maxOffset)
        if (boundedCurrent != current) {
            cancel(boundedCurrent)
            return boundedCurrent
        }
        match (options.behavior) {
            case ScrollBehavior.Immediate =>
                cancel(boundedCurrent)
                boundedCurrent
            case ScrollBehavior.Smooth =>
                targetOffset = clampF32(targetOffset, 0.0, maxOffset)
                if (!moving || targetOffset == boundedCurrent) {
                    cancel(boundedCurrent)
                    return boundedCurrent
                }
                let duration = options.animation.resolvedDuration(motionLevel, reduceMotion)
                elapsedMs = min(duration, elapsedMs + deltaMs)
                let progress = Float32(Int64(elapsedMs)) / Float32(Int64(duration))
                let next = clampF32(from + (targetOffset - from) * options.animation.easing.ease(progress),
                    0.0, maxOffset)
                lastApplied = next
                if (elapsedMs >= duration) {
                    cancel(targetOffset)
                    targetOffset
                } else {
                    next
                }
        }
    }

    private func syncExternal(value: Float32): Unit {
        if (value != lastApplied) {
            cancel(value)
        }
    }
}

protected func advanceScrollMotion(
    ctx: UiContext,
    motion: ScrollMotion,
    offset: State<Float32>,
    contentExtent: Float32,
    viewportExtent: Float32,
    options: ScrollOptions
): Unit {
    let next = motion.advance(offset.value, contentExtent, viewportExtent, ctx.theme.motionLevel,
        ctx.theme.reduceMotion, ctx.frame.deltaMs, options)
    if (next != offset.value) {
        offset.value = next
    }
    if (motion.active()) {
        ctx.requestFrame(FrameDemand.ScrollMotion)
    }
}

protected func applyWheelScroll(
    ctx: UiContext,
    motion: ScrollMotion,
    offset: State<Float32>,
    wheelDelta: Float32,
    contentExtent: Float32,
    viewportExtent: Float32,
    options: ScrollOptions
): Unit {
    let next = motion.wheel(offset.value, wheelDelta, contentExtent, viewportExtent, options)
    if (next != offset.value) {
        offset.value = next
    }
    if (motion.active()) {
        ctx.requestFrame(FrameDemand.ScrollMotion)
    }
}

protected func cancelScrollMotion(motion: ScrollMotion, offset: State<Float32>): Unit {
    motion.cancel(offset.value)
}

/**
 * Viewport width a scrollable container reserves for the bar once content overflows,
 * so the bar rides in its own lane instead of covering the content's right edge.
 * Module-visible: popup lists (Dropdown/ComboBox) reserve the same lane.
 */
protected func scrollBarGutter(inset!: Float32 = 0.0, style!: ScrollBarStyle = ScrollBarStyle()): Float32 {
    if (style.hidden()) { return 0.0 }
    match (style.layout) { case ScrollBarLayout.Overlay => return 0.0 case _ => () }
    style.width + style.margin * 2.0 + inset
}

protected func scrollOffsetAfterWheel(
    current: Float32,
    wheelY: Float32,
    contentH: Float32,
    viewportH: Float32
): Float32 {
    clampF32(current - wheelY * CUI_SCROLL_WHEEL_STEP, 0.0, maxScrollOffset(contentH, viewportH))
}

protected func maxScrollOffset(contentH: Float32, viewportH: Float32): Float32 {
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
internal func scrollBarTrackRect(frame: Rect, style!: ScrollBarStyle = ScrollBarStyle()): Rect {
    let w = min(style.width, max(0.0, frame.w - style.margin * 2.0))
    Rect(frame.right() - w - min(style.margin, max(0.0, frame.w)),
        frame.y + min(style.margin, max(0.0, frame.h)), w, max(0.0, frame.h - style.margin * 2.0))
}

/** Thumb length, proportional to how much of the content is visible, with a floor. */
internal func scrollThumbHeight(track: Rect, contentH: Float32, viewportH: Float32,
    style!: ScrollBarStyle = ScrollBarStyle()): Float32 {
    if (contentH <= 0.0) {
        return track.h
    }
    min(track.h, max(style.minThumbLength, track.h * viewportH / contentH))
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
internal func scrollThumbRect(frame: Rect, offset: Float32, contentH: Float32, viewportH: Float32,
    style!: ScrollBarStyle = ScrollBarStyle()): ?Rect {
    if (style.hidden() || contentH <= viewportH || frame.h <= 0.0 || frame.w <= 0.0) {
        return None
    }
    let track = scrollBarTrackRect(frame, style: style)
    let thumbH = scrollThumbHeight(track, contentH, viewportH, style: style)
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
    private var style = ScrollBarStyle()
    private var hoverOwner = ""
    private let visual: ScrollBarVisual

    public init(dragId: String) {
        this.dragId = dragId
        visual = localState<ScrollBarVisual>(dragId + ":visual") { ScrollBarVisual() }.value
    }

    /** One policy drives draw, hit testing and drag geometry. */
    public func configure(value: ScrollBarStyle, hoverOwner!: String = ""): Unit {
        style = value
        this.hoverOwner = hoverOwner
    }

    private func acceptsInput(ctx: UiContext): Bool {
        if (style.interactive()) { return true }
        if (ctx.isDragging(dragId)) { ctx.clearDrag() }
        return false
    }

    public func draw(ctx: UiContext, frame: Rect, offset: Float32, content: Float32, viewport: Float32): Unit {
        let _ = acceptsInput(ctx)
        drawVerticalScrollBar(ctx, frame, offset, content, viewport, active: dragging(ctx), style: style,
            visual: Some(visual), hovered: Some(ctx.isHovered(dragId) ||
                (!hoverOwner.isEmpty() && ctx.isHovered(hoverOwner))))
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
        if (!acceptsInput(ctx)) { return false }
        match (scrollThumbRect(frame, offset.value, contentH, viewportH, style: style)) {
            case Some(thumb) =>
                if (thumb.contains(x, y)) {
                    // The grab point rides in the context beside the drag id: this controller is
                    // rebuilt with the tree every frame, so an instance field would reset to zero
                    // before the next frame's MouseMove and the thumb would snap to the pointer.
                    ctx.beginDrag(dragId, grab: y - thumb.y)
                    return true
                }
                if (scrollBarTrackRect(frame, style: style).contains(x, y)) {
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
        if (!acceptsInput(ctx)) { return false }
        if (contentH <= viewportH || frame.h <= 0.0 || frame.w <= 0.0) {
            if (ctx.isDragging(dragId)) { ctx.clearDrag() }
            return false
        }
        match (scrollThumbRect(frame, offset.value, contentH, viewportH, style: style)) {
            case Some(thumb) => if (thumb.contains(ctx.mouseX, y)) { ctx.claimHover(dragId, CursorShape.Default) }
            case None => ()
        }
        if (ctx.isDragging(dragId) && ctx.leftMouseDown) {
            let track = scrollBarTrackRect(frame, style: style)
            let thumbH = scrollThumbHeight(track, contentH, viewportH, style: style)
            offset.value = scrollOffsetForThumbTop(y - ctx.dragGrab(), track, thumbH, contentH, viewportH)
            return true
        }
        false
    }
}

protected func drawVerticalScrollBar(
    ctx: UiContext, frame: Rect, offset: Float32, contentH: Float32, viewportH: Float32,
    active!: Bool = false, style!: ScrollBarStyle = ScrollBarStyle(), visual!: ?ScrollBarVisual = None,
    hovered!: ?Bool = None
): Unit {
    if (style.hidden() || style.opacity <= 0.0 || contentH <= viewportH || frame.h <= 0.0) { return }
    let track = scrollBarTrackRect(frame, style: style)
    let thumbH = scrollThumbHeight(track, contentH, viewportH, style: style)
    let thumb = Rect(track.x, scrollThumbTop(track, thumbH, offset, contentH, viewportH), track.w, thumbH)
    drawScrollBarPaint(ctx, track, thumb, active, style, visual, hovered)
}

internal func drawScrollBarPaint(ctx: UiContext, track: Rect, thumb: Rect, active: Bool,
    style: ScrollBarStyle, visual: ?ScrollBarVisual, hovered: ?Bool): Unit {
    let base = match (style.trackColor) { case Some(c) => c case None => ctx.theme.panelEdge.withAlpha(255) }
    let state = match (visual) { case Some(value) => value case None => ScrollBarVisual() }
    let over = match (hovered) { case Some(value) => value case None => true }
    let color = state.color(ctx, style, over && thumb.contains(ctx.mouseX, ctx.mouseY), active)
    let trackColor = scrollBarAlpha(base, style.opacity * style.trackOpacity)
    if (style.trackRadius > 0.0) { ctx.renderer.fillRoundedRect(track, style.trackRadius, trackColor) }
    else { ctx.renderer.fill(track, trackColor) }
    if (style.radius > 0.0) { ctx.renderer.fillRoundedRect(thumb, style.radius, color) }
    else { ctx.renderer.fill(thumb, color) }
}

/*
 * Horizontal counterparts of the scroll-bar geometry above, for surfaces that scroll along x (LazyRow).
 * The offset math (clampScrollOffset, maxScrollOffset, scrollOffsetAfterWheel) is axis-neutral and shared;
 * only the bar's rectangle and thumb differ, so these mirror the vertical helpers along the other axis.
 */

/** The horizontal scrollbar track: a fixed-height lane inset from the frame's bottom edge. */
internal func scrollBarTrackRectH(frame: Rect, style!: ScrollBarStyle = ScrollBarStyle()): Rect {
    let h = min(style.width, max(0.0, frame.h - style.margin * 2.0))
    Rect(frame.x + min(style.margin, max(0.0, frame.w)),
        frame.bottom() - h - min(style.margin, max(0.0, frame.h)),
        max(0.0, frame.w - style.margin * 2.0), h)
}

/** Thumb length along x, proportional to how much of the content is visible, with a floor. */
internal func scrollThumbWidth(track: Rect, contentW: Float32, viewportW: Float32,
    style!: ScrollBarStyle = ScrollBarStyle()): Float32 {
    if (contentW <= 0.0) {
        return track.w
    }
    min(track.w, max(style.minThumbLength, track.w * viewportW / contentW))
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
internal func scrollThumbRectH(frame: Rect, offset: Float32, contentW: Float32, viewportW: Float32,
    style!: ScrollBarStyle = ScrollBarStyle()): ?Rect {
    if (style.hidden() || contentW <= viewportW || frame.w <= 0.0 || frame.h <= 0.0) {
        return None
    }
    let track = scrollBarTrackRectH(frame, style: style)
    let thumbW = scrollThumbWidth(track, contentW, viewportW, style: style)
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
    ctx: UiContext, frame: Rect, offset: Float32, contentW: Float32, viewportW: Float32,
    active!: Bool = false, style!: ScrollBarStyle = ScrollBarStyle(), visual!: ?ScrollBarVisual = None,
    hovered!: ?Bool = None
): Unit {
    if (style.hidden() || style.opacity <= 0.0 || contentW <= viewportW || frame.w <= 0.0) { return }
    let track = scrollBarTrackRectH(frame, style: style)
    let thumbW = scrollThumbWidth(track, contentW, viewportW, style: style)
    let thumb = Rect(scrollThumbLeft(track, thumbW, offset, contentW, viewportW), track.y, thumbW, track.h)
    drawScrollBarPaint(ctx, track, thumb, active, style, visual, hovered)
}

/*
 * Horizontal thumb-drag controller, mirroring `ScrollBar` along x for surfaces that scroll horizontally.
 * A widget owns one keyed by a stable drag id and forwards its bar presses and moves here.
 */
public class HScrollBar {
    private let dragId: String
    private var style = ScrollBarStyle()
    private var hoverOwner = ""
    private let visual: ScrollBarVisual

    public init(dragId: String) {
        this.dragId = dragId
        visual = localState<ScrollBarVisual>(dragId + ":visual") { ScrollBarVisual() }.value
    }

    /** One policy drives draw, hit testing and drag geometry. */
    public func configure(value: ScrollBarStyle, hoverOwner!: String = ""): Unit {
        style = value
        this.hoverOwner = hoverOwner
    }

    private func acceptsInput(ctx: UiContext): Bool {
        if (style.interactive()) { return true }
        if (ctx.isDragging(dragId)) { ctx.clearDrag() }
        return false
    }

    public func draw(ctx: UiContext, frame: Rect, offset: Float32, content: Float32, viewport: Float32): Unit {
        let _ = acceptsInput(ctx)
        drawHorizontalScrollBar(ctx, frame, offset, content, viewport, active: dragging(ctx), style: style,
            visual: Some(visual), hovered: Some(ctx.isHovered(dragId) ||
                (!hoverOwner.isEmpty() && ctx.isHovered(hoverOwner))))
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
        if (!acceptsInput(ctx)) { return false }
        match (scrollThumbRectH(frame, offset.value, contentW, viewportW, style: style)) {
            case Some(thumb) =>
                if (thumb.contains(x, y)) {
                    // Grab point lives in the context for the same rebuild-survival reason as ScrollBar.
                    ctx.beginDrag(dragId, grab: x - thumb.x)
                    return true
                }
                if (scrollBarTrackRectH(frame, style: style).contains(x, y)) {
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
        if (!acceptsInput(ctx)) { return false }
        if (contentW <= viewportW || frame.h <= 0.0 || frame.w <= 0.0) {
            if (ctx.isDragging(dragId)) { ctx.clearDrag() }
            return false
        }
        match (scrollThumbRectH(frame, offset.value, contentW, viewportW, style: style)) {
            case Some(thumb) => if (thumb.contains(x, ctx.mouseY)) { ctx.claimHover(dragId, CursorShape.Default) }
            case None => ()
        }
        if (ctx.isDragging(dragId) && ctx.leftMouseDown) {
            let track = scrollBarTrackRectH(frame, style: style)
            let thumbW = scrollThumbWidth(track, contentW, viewportW, style: style)
            offset.value = scrollOffsetForThumbLeft(x - ctx.dragGrab(), track, thumbW, contentW, viewportW)
            return true
        }
        false
    }
}
