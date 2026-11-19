package chui.core

import sdl.{Rect, Size, UiEvent, clampF32}

/*
 * Reversible navigation transition and the touch edge recognizer (S3).
 *
 * One coordinator owns the progress the renderer reads, whichever source started the
 * navigation: a touch edge swipe supplies real progress, keyboard, mouse, gamepad,
 * accessibility and programmatic Back run a timeline from 0 to 1, and a cancel reverses
 * along the same path. Route changes still happen only on commit.
 */

/** Where the transition is. */
public enum TransitionPhase <: Equatable<TransitionPhase> {
    | Idle
    | Tracking
    | Settling
    | Finished
    | Cancelled

    public func code(): Int64 {
        match (this) {
            case Idle => 0
            case Tracking => 1
            case Settling => 2
            case Finished => 3
            case Cancelled => 4
        }
    }

    public operator func ==(other: TransitionPhase): Bool { this.code() == other.code() }

    public operator func !=(other: TransitionPhase): Bool { !(this == other) }
}

/**
 * Progress owner for one navigation transition.
 *
 * A touch transaction drives `seek`; a non-predictive source calls `beginTimed` and the
 * caller advances it with frame deltas. Either way the renderer reads `progressValue`,
 * and only `finish` commits the route change.
 */
public class NavigationTransitionCoordinator {
    private let durationMs: Int64
    private let reducedMotion: Bool
    private var progress: Float32 = 0.0
    private var phase: TransitionPhase = TransitionPhase.Idle
    private var transaction: ?BackTransaction = None
    private var timed = false

    public init(durationMs!: Int64 = 300, reducedMotion!: Bool = false) {
        this.durationMs = if (durationMs <= 0) { 1 } else { durationMs }
        this.reducedMotion = reducedMotion
    }

    public func phaseValue(): TransitionPhase { phase }

    public func progressValue(): Float32 { progress }

    public func isActive(): Bool {
        phase == TransitionPhase.Tracking || phase == TransitionPhase.Settling
    }

    /** Starts a touch/preview transition bound to a controller transaction. */
    public func begin(transaction: BackTransaction): Bool {
        if (isActive()) { return false }
        this.transaction = transaction
        this.timed = false
        this.progress = if (reducedMotion) { 1.0 } else { 0.0 }
        this.phase = TransitionPhase.Tracking
        true
    }

    /** Starts a timeline transition for a source without real progress. */
    public func beginTimed(): Bool {
        if (isActive()) { return false }
        this.transaction = None
        this.timed = true
        this.progress = if (reducedMotion) { 1.0 } else { 0.0 }
        this.phase = if (reducedMotion) { TransitionPhase.Settling } else { TransitionPhase.Tracking }
        true
    }

    /** External progress (touch). Clamped; ignored outside Tracking. */
    public func seek(value: Float32): Unit {
        if (phase != TransitionPhase.Tracking || timed) { return }
        progress = if (value < 0.0) { 0.0 } else if (value > 1.0) { 1.0 } else { value }
    }

    /** Advances a timeline transition by one frame. Returns the new progress. */
    public func advance(deltaMs: Int64): Float32 {
        if (!isActive() || !timed) { return progress }
        let step = Float32(if (deltaMs < 0) { 0 } else { deltaMs }) / Float32(durationMs)
        progress = if (progress + step >= 1.0) { 1.0 } else { progress + step }
        if (progress >= 1.0) {
            phase = TransitionPhase.Settling
        }
        progress
    }

    /** Settles at the current progress: commits the transaction, or finishes the timeline. */
    public func finish(): BackDisposition {
        if (!isActive()) { return BackDisposition.Rejected }
        phase = TransitionPhase.Finished
        progress = 1.0
        match (transaction) {
            case Some(value) =>
                transaction = None
                return value.commit()
            case None =>
                timed = false
                return BackDisposition.Consumed
        }
    }

    /** Reverses to 0; the transaction is cancelled, never committed. */
    public func reverse(): Unit {
        if (!isActive()) { return }
        phase = TransitionPhase.Cancelled
        progress = 0.0
        timed = false
        match (transaction) {
            case Some(value) =>
                transaction = None
                value.cancel()
            case None => ()
        }
    }

    /** Resets without touching a transaction; used after a rejected preview. */
    public func reset(): Unit {
        progress = 0.0
        phase = TransitionPhase.Idle
        timed = false
        transaction = None
    }
}

private func edgeAbs(value: Float32): Float32 { if (value < 0.0) { -value } else { value } }

/** One recognizer update. `consumed` means the gesture owns the pointer. */
public struct EdgeBackUpdate {
    public let consumed: Bool
    public let progress: Float32
    public let finished: Bool
    public let committed: Bool

    public init(consumed: Bool, progress: Float32, finished: Bool, committed: Bool) {
        this.consumed = consumed
        this.progress = progress
        this.finished = finished
        this.committed = committed
    }
}

private enum EdgeBackState {
    | Idle
    | Candidate
    | Tracking
    | Rejected
}

/**
 * Touch edge Back.
 *
 * The gesture starts only inside a bounded leading-edge band, locks its axis on the first
 * decisive movement, and takes the pointer only when the intent is horizontal. A vertical
 * start, or a cancel from the host (rotation, focus loss, surface replacement, pointer
 * cancellation), releases the gesture without a route change.
 */
public class EdgeBackRecognizer {
    private let edgeWidth: Float32
    private let slop: Float32
    private let commitThreshold: Float32
    private let velocityThreshold: Float32
    private let leadingEdge: Bool
    private var state = EdgeBackState.Idle
    private var startX: Float32 = 0.0
    private var startY: Float32 = 0.0
    private var width: Float32 = 1.0
    private var progress: Float32 = 0.0

    public init(edgeWidth!: Float32 = 20.0, slop!: Float32 = 10.0,
        commitThreshold!: Float32 = 0.35, velocityThreshold!: Float32 = 500.0,
        leadingEdge!: Bool = true) {
        this.edgeWidth = edgeWidth
        this.slop = slop
        this.commitThreshold = commitThreshold
        this.velocityThreshold = velocityThreshold
        this.leadingEdge = leadingEdge
    }

    public func isTracking(): Bool {
        match (state) {
            case EdgeBackState.Tracking => true
            case _ => false
        }
    }

    public func progressValue(): Float32 { progress }

    /** True while the gesture is still a candidate (it has not taken the pointer yet). */
    public func isCandidate(): Bool {
        match (state) {
            case EdgeBackState.Candidate => true
            case _ => false
        }
    }

    /** Begins a gesture when the press starts inside the edge band. */
    public func pointerDown(x: Float32, y: Float32, width: Float32): Bool {
        state = EdgeBackState.Idle
        progress = 0.0
        if (width <= 0.0) { return false }
        let inside = if (leadingEdge) { x <= edgeWidth } else { x >= width - edgeWidth }
        if (!inside) { return false }
        this.width = width
        startX = x
        startY = y
        state = EdgeBackState.Candidate
        true
    }

    /** Axis lock, then progress. Non-horizontal movement rejects the gesture. */
    public func pointerMove(x: Float32, y: Float32): EdgeBackUpdate {
        match (state) {
            case EdgeBackState.Idle | EdgeBackState.Rejected =>
                return EdgeBackUpdate(false, progress, false, false)
            case EdgeBackState.Candidate =>
                let dx = if (leadingEdge) { x - startX } else { startX - x }
                let dy = y - startY
                if (edgeAbs(dy) > slop && edgeAbs(dy) > edgeAbs(dx)) {
                    state = EdgeBackState.Rejected
                    return EdgeBackUpdate(false, 0.0, false, false)
                }
                if (dx > slop && dx > edgeAbs(dy)) {
                    state = EdgeBackState.Tracking
                } else {
                    return EdgeBackUpdate(false, 0.0, false, false)
                }
            case EdgeBackState.Tracking => ()
        }
        let dx = if (leadingEdge) { x - startX } else { startX - x }
        progress = if (dx <= 0.0) { 0.0 } else if (dx >= width) { 1.0 } else { dx / width }
        EdgeBackUpdate(true, progress, false, false)
    }

    /** Settles: commit when past the distance or velocity threshold, cancel otherwise. */
    public func pointerUp(x: Float32, y: Float32, elapsedMs: Int64): EdgeBackUpdate {
        match (state) {
            case EdgeBackState.Tracking =>
                let dx = if (leadingEdge) { x - startX } else { startX - x }
                progress = if (dx <= 0.0) { 0.0 } else if (dx >= width) { 1.0 } else { dx / width }
                let elapsed = if (elapsedMs <= 0) { 1 } else { elapsedMs }
                let velocity = dx / (Float32(elapsed) / 1000.0)
                let committed = progress >= commitThreshold || velocity >= velocityThreshold
                state = EdgeBackState.Idle
                return EdgeBackUpdate(true, progress, true, committed)
            case _ =>
                state = EdgeBackState.Idle
                return EdgeBackUpdate(false, progress, true, false)
        }
    }

    /** Host-initiated cancel: rotation, focus loss, surface replacement or pointer cancel. */
    public func cancel(): Unit {
        state = EdgeBackState.Idle
        progress = 0.0
    }
}

/**
 * Two-page slide used by a gesture-driven navigation.
 *
 * `progress` 0 shows only `first`; 1 shows only `second`. The outgoing page drifts left
 * by a third of the distance for parallax, matching the usual back-swipe feel.
 */
public class NavigationSlideLayout <: Widget {
    private let first: Widget
    private let second: Widget
    private let progressSource: () -> Float32
    private var frame = Rect.zero()

    public init(progress!: () -> Float32, key!: ?String = None,
        first!: () -> Unit, second!: () -> Unit) {
        this.progressSource = progress
        let id = resolveControlKey(key, "NavigationSlide")
        this.first = buildKeyedChild("${id}:first", first)
        this.second = buildKeyedChild("${id}:second", second)
        emit(this)
    }

    public func measure(ctx: UiContext, available: Size): Size {
        let firstSize = first.measure(ctx, available)
        let secondSize = second.measure(ctx, available)
        Size(max(firstSize.w, secondSize.w), max(firstSize.h, secondSize.h))
    }

    public func layout(ctx: UiContext, rect: Rect): Unit {
        frame = rect
        let value = clampF32(progressSource(), 0.0, 1.0)
        let outgoing = -rect.w * (1.0 - value) / 3.0
        let incoming = rect.w * (1.0 - value)
        first.layout(ctx, Rect(rect.x + outgoing, rect.y, rect.w, rect.h))
        second.layout(ctx, Rect(rect.x + incoming, rect.y, rect.w, rect.h))
    }

    public func draw(ctx: UiContext): Unit {
        ctx.renderer.pushClip(frame)
        first.draw(ctx)
        second.draw(ctx)
        ctx.renderer.popClip()
    }

    public func handle(ctx: UiContext, event: UiEvent): Bool {
        if (progressSource() >= 0.5) { second.handle(ctx, event) } else { first.handle(ctx, event) }
    }

    public func isFlexible(): Bool { true }
}
