package chui.core

/*
 * Portable frame-phase accounting.
 *
 * The desktop loop already split a frame into its real phases and printed per-phase averages.
 * Every other host re-invented the same split, because the accounting lived in `chui.desktop`
 * next to SDL: the mobile runtime had nothing, so a slow mobile frame could only be guessed at.
 *
 * What stays here is the arithmetic and the phase vocabulary — no SDL, no window, no printing.
 * Formatting belongs to the host that knows its own output contract: the desktop keeps its
 * Chinese `--profile` line, a mobile host will emit its own receipt. Two formatters over one
 * accumulator, so a phase measured on one host means the same thing on the other.
 *
 * The phase set is the one the desktop loop actually measures today. New phases are added here
 * deliberately, because a phase name is a reporting contract: silently renaming one makes every
 * historical receipt unreadable.
 */

/** One measured slice of a frame. The order here is the order a frame runs in. */
public enum FramePhase <: Equatable<FramePhase> {
    /** Rebuilding the widget tree from the declarative body. */
    | Build
    /** Measuring and placing the tree. */
    | Layout
    /** Delivering pending input and events. */
    | Event
    /** Opening the frame (scene setup, clear, target binding). */
    | Begin
    /** Walking the tree and recording its draw commands. */
    | Tree
    /** Resolving supersampled content back to the window. */
    | Resolve
    /** Handing the frame to the window/compositor. */
    | Present

    public func code(): Int64 {
        match (this) {
            case Build => 0
            case Layout => 1
            case Event => 2
            case Begin => 3
            case Tree => 4
            case Resolve => 5
            case Present => 6
        }
    }

    public operator func ==(other: FramePhase): Bool { this.code() == other.code() }

    public operator func !=(other: FramePhase): Bool { !(this == other) }
}

/** Stable spelling for receipts and logs. */
public func framePhaseName(phase: FramePhase): String {
    match (phase) {
        case FramePhase.Build => "build"
        case FramePhase.Layout => "layout"
        case FramePhase.Event => "event"
        case FramePhase.Begin => "begin"
        case FramePhase.Tree => "tree"
        case FramePhase.Resolve => "resolve"
        case FramePhase.Present => "present"
    }
}

/** How many phases the accumulator knows; sized so it never grows at runtime. */
public let FRAME_PHASE_COUNT: Int64 = 7

/**
 * Accumulates per-phase nanoseconds across a window of frames.
 *
 * Deliberately allocation-free after construction and free of any clock: the caller reads its own
 * clock and hands durations in. That is what lets one accumulator serve a desktop loop, a headless
 * test and a mobile host that measures against a display link.
 *
 * A window closes when the caller asks for it, not after a fixed count — the caller owns the
 * reporting cadence because only it knows whether frames are being presented.
 */
public class FramePhaseAccumulator {
    private var totals = Array<UInt64>(FRAME_PHASE_COUNT, repeat: 0)
    private var frameCount: Int64 = 0

    public init() {}

    /** Frames accumulated since the last [reset]. */
    public func frames(): Int64 { frameCount }

    /** Adds one phase duration in nanoseconds. Negative input is clamped to zero. */
    public func add(phase: FramePhase, nanos: Int64): Unit {
        let index = phase.code()
        let value = if (nanos < 0) { UInt64(0) } else { UInt64(nanos) }
        // Saturating add: a wrapped total would report a fast frame as an absurdly slow one.
        let current = totals[index]
        totals[index] = if (current > UInt64.Max - value) { UInt64.Max } else { current + value }
    }

    /** Records a whole frame at once. A negative duration for any phase is clamped to zero. */
    public func recordFrame(
        build: Int64,
        layout: Int64,
        event: Int64,
        begin: Int64,
        tree: Int64,
        resolve: Int64,
        present: Int64
    ): Unit {
        add(FramePhase.Build, build)
        add(FramePhase.Layout, layout)
        add(FramePhase.Event, event)
        add(FramePhase.Begin, begin)
        add(FramePhase.Tree, tree)
        add(FramePhase.Resolve, resolve)
        add(FramePhase.Present, present)
        frameCount += 1
    }

    /**
     * Counts one frame whose phases were added individually.
     *
     * A host that measures each phase at its own boundary calls `add` per boundary and then this
     * once. Without it the totals accumulate while `frames` stays zero, and every average divides
     * by nothing — the phases look measured and the window looks empty.
     */
    public func completeFrame(): Unit {
        frameCount += 1
    }

    /** Total nanoseconds across every phase. Saturates rather than wrapping. */
    public func totalNanos(): UInt64 {
        var sum: UInt64 = 0
        for (i in 0..FRAME_PHASE_COUNT) {
            let value = totals[i]
            sum = if (sum > UInt64.Max - value) { UInt64.Max } else { sum + value }
        }
        sum
    }

    /** Accumulated nanoseconds for one phase. */
    public func nanos(phase: FramePhase): UInt64 {
        totals[phase.code()]
    }

    /** Per-frame average in nanoseconds, or `0` when no frame was recorded. */
    public func averageNanos(phase: FramePhase): Int64 {
        average(totals[phase.code()])
    }

    /** Per-frame average across all phases in nanoseconds. */
    public func averageTotalNanos(): Int64 {
        average(totalNanos())
    }

    /**
     * The phase with the largest share of the window, or `None` when nothing was recorded.
     *
     * Ties resolve to the earlier phase in frame order, so two runs of the same frame report the
     * same culprit instead of alternating on floating-point noise.
     */
    public func dominantPhase(): ?FramePhase {
        if (frameCount == 0) { return None }
        var bestIndex: Int64 = 0
        var bestValue: UInt64 = 0
        for (i in 0..FRAME_PHASE_COUNT) {
            if (totals[i] > bestValue) {
                bestValue = totals[i]
                bestIndex = i
            }
        }
        match (bestValue) {
            case 0 => None
            case _ => Some(phaseAt(bestIndex))
        }
    }

    /** Clears every total and the frame count. */
    public func reset(): Unit {
        for (i in 0..FRAME_PHASE_COUNT) {
            totals[i] = 0
        }
        frameCount = 0
    }

    /**
     * One stable machine-readable line for receipts.
     *
     * Fixed field order and integer nanoseconds: a receipt that prints differently between builds
     * cannot be compared, and a rounded millisecond hides the difference this exists to find.
     */
    public func describe(): String {
        let out = StringBuilder()
        out.append("frames=")
        out.append(frameCount.toString())
        out.append(" total_ns=")
        out.append(totalNanos().toString())
        for (i in 0..FRAME_PHASE_COUNT) {
            out.append(" ")
            out.append(framePhaseName(phaseAt(i)))
            out.append("_ns=")
            out.append(totals[i].toString())
        }
        out.toString()
    }

    private func phaseAt(index: Int64): FramePhase {
        match (index) {
            case 1 => FramePhase.Layout
            case 2 => FramePhase.Event
            case 3 => FramePhase.Begin
            case 4 => FramePhase.Tree
            case 5 => FramePhase.Resolve
            case 6 => FramePhase.Present
            case _ => FramePhase.Build
        }
    }

    private func average(sum: UInt64): Int64 {
        if (frameCount == 0) { return 0 }
        Int64(min(sum / UInt64(frameCount), UInt64(Int64.Max)))
    }
}
