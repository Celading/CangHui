package chui.core

/*
 * Which clock drove a frame, and whether that clock was usable.
 *
 * A frame carries two times: `FrameInfo.elapsedMs` (a stamp) and `FrameInfo.deltaMs` (an interval).
 * Until now the mobile runtime judged the clock from the stamp and handed the interval through
 * untouched, so a host that maintains only the stamp — which is what a display link gives you, a
 * timestamp rather than an interval — was reported as perfectly healthy while every animation on
 * screen stood still. Two axes, never compared.
 *
 * This file makes both facts explicit: where the time came from, and what was wrong with it when it
 * was wrong. It deliberately does not correct anything. A defect is a fact about the host worth
 * printing in a receipt, not a license to rewrite the number — if 31 seconds really elapsed, then
 * 31 seconds of animation really elapsed, and clamping that would make the receipt honest and the
 * screen wrong.
 */

/** Where a frame's time came from. */
public enum FrameClockSource <: Equatable<FrameClockSource> {
    /** The host supplied the stamp; it knows its own display cadence. */
    | Host
    /** The framework invented a 16 ms cadence because no host stamp was given. */
    | Synthesized

    public func code(): Int64 {
        match (this) {
            case Host => 0
            case Synthesized => 1
        }
    }

    public operator func ==(other: FrameClockSource): Bool { this.code() == other.code() }

    public operator func !=(other: FrameClockSource): Bool { !(this == other) }
}

/** What was wrong with a frame's clock. One value, so a receipt can name the fault. */
public enum FrameClockDefect <: Equatable<FrameClockDefect> {
    /** The stamp went backwards: the interval has no meaning. */
    | Regressed
    /** The stamp did not move: a zero-length interval reads as an infinitely fast gesture. */
    | Frozen
    /** The interval exceeds anything a display could produce: the process was not running. */
    | AbsurdInterval

    public func code(): Int64 {
        match (this) {
            case Regressed => 0
            case Frozen => 1
            case AbsurdInterval => 2
        }
    }

    public operator func ==(other: FrameClockDefect): Bool { this.code() == other.code() }

    public operator func !=(other: FrameClockDefect): Bool { !(this == other) }
}

/** Stable spelling for receipts. A renamed defect makes historical receipts unreadable. */
public func frameClockDefectName(defect: FrameClockDefect): String {
    match (defect) {
        case FrameClockDefect.Regressed => "regressed"
        case FrameClockDefect.Frozen => "frozen"
        case FrameClockDefect.AbsurdInterval => "absurd_interval"
    }
}

/** Stable spelling for receipts. */
public func frameClockSourceName(source: FrameClockSource): String {
    match (source) {
        case FrameClockSource.Host => "host"
        case FrameClockSource.Synthesized => "synthesized"
    }
}

/**
 * Intervals longer than this cannot be frame intervals.
 *
 * The slowest interactive cadence anyone ships is 10 Hz, i.e. 100 ms; a genuinely bad frame at
 * 500 ms is still a frame. Past a whole second the process must have been suspended, swapped out or
 * stopped in a debugger — that is not a frame that took long, it is a gap in which no frames
 * happened. Being a threshold, it is a judgement, so it lives here with its reasoning rather than
 * as a literal inside a branch.
 *
 * The value is only used to *classify*. Nothing is clamped to it.
 */
public let ABSURD_FRAME_INTERVAL_MS: UInt64 = 1000

/** True when an interval is too long to be a frame interval. */
public func frameIntervalIsAbsurd(intervalMs: UInt64): Bool {
    intervalMs > ABSURD_FRAME_INTERVAL_MS
}

/**
 * What the runtime knows about the clock behind the last frame.
 *
 * `intervalMs` is the interval that actually reached the tree, so a receipt cannot claim one
 * number while the animations ran on another.
 */
public struct HostFrameStamp {
    public let source: FrameClockSource
    public let elapsedMs: UInt64
    public let intervalMs: UInt64
    /** `None` when the clock was usable; the fault otherwise. */
    public let defect: ?FrameClockDefect

    public init(
        source: FrameClockSource,
        elapsedMs: UInt64,
        intervalMs: UInt64,
        defect: ?FrameClockDefect
    ) {
        this.source = source
        this.elapsedMs = elapsedMs
        this.intervalMs = intervalMs
        this.defect = defect
    }

    public func rejected(): Bool { defect.isSome() }

    /**
     * One stable machine-readable line.
     *
     * `defect=` is always present, `none` included: a receipt reader should never have to infer
     * health from an absent field.
     */
    public func describe(): String {
        let fault = match (defect) {
            case Some(value) => frameClockDefectName(value)
            case None => "none"
        }
        "clock=" + frameClockSourceName(source) +
        " elapsed_ms=" + elapsedMs.toString() +
        " interval_ms=" + intervalMs.toString() +
        " defect=" + fault
    }
}
