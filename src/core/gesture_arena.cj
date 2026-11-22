package chui.core

import std.collection.ArrayList
import std.math.{abs, atan2, sqrt}

/** Scale outranks rotation when both fire: a pinch is the more deliberate gesture. */
public let SCALE_PRIORITY: Int64 = 0
public let ROTATION_PRIORITY: Int64 = 1

/** About 6 degrees. Below that, tremor in a two-finger hold reads as a rotation. */
public let ROTATION_THRESHOLD_RADIANS: Float32 = 0.1

private let PI_F: Float32 = 3.1415927
private let TWO_PI: Float32 = 6.2831855

/*
 * Gesture arbitration.
 *
 * Two fingers cannot be told apart on the widget event path: `UiEvent.MouseDown` carries a button
 * and two coordinates and nothing else, while the portable `PointerEvent` carries a `pointerId`,
 * pressure, contact size, tilt and surface generation. `GestureSurfaceRuntime` therefore keeps a
 * single press slot, so a second finger overwrites the first and pinch cannot be expressed at all.
 *
 * And even with several pointers, two recognizers wanting the same gesture have no arbiter: today
 * whoever is called first wins, which means the behaviour changes whenever call order changes.
 *
 * What is here:
 *   - a recognizer contract that may only DECLARE intent, never decide the outcome;
 *   - an arena that decides once, in declaration order, and tells every loser exactly once;
 *   - a pointer tracker keyed by id, so multi-pointer is representable at all;
 *   - scale and rotation recognizers built on the tracker.
 *
 * What is deliberately not here: wiring `InteractionSurface` onto the arena. That touches every
 * existing control's gesture path and is its own packet.
 */

/** One pointer, in logical points. */
public struct TrackedPointer <: Equatable<TrackedPointer> {
    public let pointerId: UInt64
    public let x: Float32
    public let y: Float32

    public init(pointerId: UInt64, x: Float32, y: Float32) {
        this.pointerId = pointerId
        this.x = x
        this.y = y
    }

    public operator func ==(other: TrackedPointer): Bool {
        this.pointerId == other.pointerId && this.x == other.x && this.y == other.y
    }

    public operator func !=(other: TrackedPointer): Bool { !(this == other) }
}

/**
 * The set of pointers currently down, keyed by id.
 *
 * Keyed by id, not positional: the old single-slot model could not distinguish "the same finger
 * moved" from "a second finger landed", and that distinction is the whole basis of multi-touch.
 * An unknown id arriving as a move is rejected rather than adopted, or a stale event from a
 * previous gesture would resurrect a pointer nobody is holding.
 */
public class PointerTracker {
    private let pointers = ArrayList<TrackedPointer>()

    public init() {}

    /** Registers a down. A repeated id updates the position instead of adding a second pointer. */
    public func down(pointerId: UInt64, x: Float32, y: Float32): Unit {
        match (indexOf(pointerId)) {
            case Some(index) => pointers[index] = TrackedPointer(pointerId, x, y)
            case None => pointers.add(TrackedPointer(pointerId, x, y))
        }
    }

    /** Moves a known pointer. An unknown id is ignored; it is not a new pointer. */
    public func move(pointerId: UInt64, x: Float32, y: Float32): Unit {
        match (indexOf(pointerId)) {
            case Some(index) => pointers[index] = TrackedPointer(pointerId, x, y)
            case None => ()
        }
    }

    /** Lifts a pointer. Lifting an unknown id is a no-op rather than an error. */
    public func up(pointerId: UInt64): Unit {
        match (indexOf(pointerId)) {
            case Some(index) => pointers.remove(at: index)
            case None => ()
        }
    }

    public func clear(): Unit { pointers.clear() }

    public func count(): Int64 { pointers.size }

    public func isDown(pointerId: UInt64): Bool { indexOf(pointerId).isSome() }

    /** Mean position of every down pointer, or `None` when none are down. */
    public func centroid(): ?(Float32, Float32) {
        if (pointers.isEmpty()) { return None }
        var sx: Float32 = 0.0
        var sy: Float32 = 0.0
        for (pointer in pointers) {
            sx += pointer.x
            sy += pointer.y
        }
        let n = Float32(Int64(pointers.size))
        Some((sx / n, sy / n))
    }

    /**
     * Distance between the two oldest pointers, or `None` when fewer than two are down.
     *
     * Two fingers are what a pinch is; three would need a fit, and inventing one here would give
     * a number with no defined meaning.
     */
    public func spread(): ?Float32 {
        match (firstTwo()) {
            case Some((a, b)) => Some(distance(a, b))
            case None => None
        }
    }

    /**
     * Angle of the line between the two oldest pointers, in radians, or `None` with fewer than two.
     *
     * Y grows downward in this coordinate space, so the angle increases clockwise; it is reported
     * as-is rather than converted, because the consumer compares angles against each other, not
     * against a compass.
     */
    public func angle(): ?Float32 {
        match (firstTwo()) {
            case Some((a, b)) => Some(atan2(b.y - a.y, b.x - a.x))
            case None => None
        }
    }

    private func firstTwo(): ?(TrackedPointer, TrackedPointer) {
        if (pointers.size < 2) { return None }
        Some((pointers[0], pointers[1]))
    }

    private func indexOf(pointerId: UInt64): ?Int64 {
        for (i in 0..pointers.size) {
            if (pointers[i].pointerId == pointerId) { return Some(i) }
        }
        None
    }

    private func distance(a: TrackedPointer, b: TrackedPointer): Float32 {
        let dx = b.x - a.x
        let dy = b.y - a.y
        sqrt(dx * dx + dy * dy)
    }
}

/**
 * What a recognizer is allowed to say to the arena.
 *
 * A recognizer can declare that it wants the gesture, and it can be told it lost. It cannot decide
 * either outcome: if a recognizer could declare itself the winner, "who wins" would live in every
 * recognizer instead of one place.
 */
public interface GestureRecognizer {
    /** Stable name for receipts and diagnostics. */
    func identity(): String
    /** Position in the arena's consideration order; lower runs first. */
    func priority(): Int64
    /** Called when this recognizer wants the gesture. It must not assume it won. */
    func onClaim(arena: GestureArena): Unit
    /** Called exactly once when the arena decides against this recognizer. */
    func onReject(): Unit
    /** Called when this recognizer wins and owns the gesture. */
    func onAccept(): Unit
}

/** What the arena decided for one gesture. */
public enum ArenaOutcome <: Equatable<ArenaOutcome> {
    /** Nobody claimed; the gesture belongs to no recognizer. */
    | Unclaimed
    /** One recognizer owns the gesture. */
    | Won

    public func code(): Int64 {
        match (this) {
            case Unclaimed => 0
            case Won => 1
        }
    }

    public operator func ==(other: ArenaOutcome): Bool { this.code() == other.code() }

    public operator func !=(other: ArenaOutcome): Bool { !(this == other) }
}

/**
 * Decides which of several recognizers owns one gesture.
 *
 * Rule: first claim wins, ties broken by `priority()` then registration order. Deliberately not a
 * scoring scheme — a score needs a weight table, a weight table is configuration that must be
 * maintained, and nothing in this framework needs more than one level of arbitration.
 *
 * The decision is made once. After `resolve()`, late claims are refused rather than silently
 * accepted, because an arena that can change its mind mid-gesture produces two owners for one
 * gesture and no way to tell afterwards which one ran.
 */
public class GestureArena {
    private let recognizers = ArrayList<GestureRecognizer>()
    private var claimed = ArrayList<GestureRecognizer>()
    private var winner: ?GestureRecognizer = None
    private var settled = false
    private var rejected = ArrayList<GestureRecognizer>()

    public init() {}

    /** Registers a candidate for the next gesture. */
    public func add(recognizer: GestureRecognizer): Unit {
        recognizers.add(recognizer)
    }

    /** Declares that `recognizer` wants the gesture. Ignored after the arena has settled. */
    public func claim(recognizer: GestureRecognizer): Unit {
        if (settled) { return }
        for (existing in claimed) {
            if (existing.identity() == recognizer.identity()) { return }
        }
        claimed.add(recognizer)
    }

    /** How many recognizers have declared intent; diagnostics and tests. */
    public func claimCount(): Int64 { claimed.size }

    public func isSettled(): Bool { settled }

    /** The winning recognizer, or `None` while unsettled or when nobody claimed. */
    public func winnerIdentity(): ?String {
        match (winner) {
            case Some(value) => Some(value.identity())
            case None => None
        }
    }

    /** How many times each loser was rejected; a loser must be told exactly once. */
    public func rejectionCount(identity: String): Int64 {
        var n: Int64 = 0
        for (value in rejected) {
            if (value.identity() == identity) { n += 1 }
        }
        n
    }

    /**
     * Decides the gesture.
     *
     * First claim wins; ties go to lower `priority()`, then to earlier registration. Every other
     * claimant is told once, and only claimants are told — a recognizer that never asked to own
     * the gesture is not rejected, it simply was not in the running.
     */
    public func resolve(): ArenaOutcome {
        if (settled) {
            match (winner) {
                case Some(_) => return ArenaOutcome.Won
                case None => return ArenaOutcome.Unclaimed
            }
        }
        settled = true
        if (claimed.isEmpty()) { return ArenaOutcome.Unclaimed }

        var best = claimed[0]
        var bestRank = priorityOf(best)
        for (candidate in claimed) {
            let rank = priorityOf(candidate)
            if (rank < bestRank) {
                best = candidate
                bestRank = rank
            }
        }
        winner = Some(best)
        best.onAccept()
        for (candidate in claimed) {
            if (candidate.identity() != best.identity()) {
                candidate.onReject()
                rejected.add(candidate)
            }
        }
        ArenaOutcome.Won
    }

    /** Resets for the next gesture. Rejection history is cleared with it. */
    public func reset(): Unit {
        claimed.clear()
        rejected.clear()
        winner = None
        settled = false
    }

    private func priorityOf(recognizer: GestureRecognizer): Int64 {
        // Registration order breaks ties: a recognizer registered earlier keeps its position.
        var index: Int64 = 0
        for (existing in recognizers) {
            if (existing.identity() == recognizer.identity()) { return recognizer.priority() * 1024 + index }
            index += 1
        }
        recognizer.priority() * 1024 + 1024
    }
}

/**
 * Recognizes a pinch: two pointers whose separation changed by more than the threshold.
 *
 * Both the start distance and the start count are captured on the first two-pointer sample, so a
 * third finger landing mid-gesture does not silently rescale the baseline.
 */
public class ScaleGestureRecognizer <: GestureRecognizer {
    private let tracker: PointerTracker
    private let thresholdRatio: Float32
    private var startSpread: ?Float32 = None
    private var accepted = false
    private var rejectedCount: Int64 = 0

    public init(tracker: PointerTracker, thresholdRatio!: Float32 = 0.1) {
        this.tracker = tracker
        this.thresholdRatio = max(0.01, thresholdRatio)
    }

    public func identity(): String { "scale" }

    public func priority(): Int64 { SCALE_PRIORITY }

    /** Samples the tracker and claims when the separation moved past the threshold. */
    public func sample(arena: GestureArena): Unit {
        let current = match (tracker.spread()) {
            case Some(value) => value
            case None =>
                // Fewer than two pointers: a pinch cannot be in progress. Drop the baseline so
                // the next two-finger gesture starts fresh rather than inheriting an old ratio.
                startSpread = None
                return
        }
        if (current <= 0.0) { return }
        match (startSpread) {
            case Some(base) =>
                let ratio = if (base <= 0.0) { Float32(1.0) } else { abs(current - base) / base }
                if (ratio > thresholdRatio) {
                    onClaim(arena)
                }
            case None => startSpread = Some(current)
        }
    }

    public func onClaim(arena: GestureArena): Unit {
        arena.claim(this)
    }

    public func onAccept(): Unit { accepted = true }

    public func onReject(): Unit { rejectedCount += 1 }

    public func wasAccepted(): Bool { accepted }

    public func rejectionCount(): Int64 { rejectedCount }

    public func reset(): Unit {
        startSpread = None
        accepted = false
        rejectedCount = 0
    }
}

/**
 * Recognizes a two-finger rotation: the line between the pointers turned past the threshold.
 *
 * Uses the absolute angle change from the first sample. Wrapping is handled by comparing against
 * the shortest arc, so crossing the ±π boundary is not read as a full turn.
 */
public class RotationGestureRecognizer <: GestureRecognizer {
    private let tracker: PointerTracker
    private let thresholdRadians: Float32
    private var startAngle: ?Float32 = None
    private var accepted = false
    private var rejectedCount: Int64 = 0

    public init(tracker: PointerTracker, thresholdRadians!: Float32 = ROTATION_THRESHOLD_RADIANS) {
        this.tracker = tracker
        this.thresholdRadians = max(0.001, thresholdRadians)
    }

    public func identity(): String { "rotation" }

    public func priority(): Int64 { ROTATION_PRIORITY }

    public func sample(arena: GestureArena): Unit {
        let current = match (tracker.angle()) {
            case Some(value) => value
            case None =>
                startAngle = None
                return
        }
        match (startAngle) {
            case Some(base) =>
                if (shortestArc(base, current) > thresholdRadians) {
                    onClaim(arena)
                }
            case None => startAngle = Some(current)
        }
    }

    public func onClaim(arena: GestureArena): Unit {
        arena.claim(this)
    }

    public func onAccept(): Unit { accepted = true }

    public func onReject(): Unit { rejectedCount += 1 }

    public func wasAccepted(): Bool { accepted }

    public func rejectionCount(): Int64 { rejectedCount }

    public func reset(): Unit {
        startAngle = None
        accepted = false
        rejectedCount = 0
    }

    /** Smallest absolute difference between two angles, ignoring full turns. */
    private func shortestArc(a: Float32, b: Float32): Float32 {
        let twoPi: Float32 = TWO_PI
        var delta = b - a
        while (delta > PI_F) { delta -= twoPi }
        while (delta < -PI_F) { delta += twoPi }
        abs(delta)
    }
}
