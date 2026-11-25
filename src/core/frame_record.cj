package chui.core

/*
 * One frame, told as a record rather than a summary.
 *
 * Everything the framework already reports about timing is an *aggregate*: `FramePhaseAccumulator`
 * sums a window, `FrameworkFrameReceipt` divides by the frame count. Aggregates can say "tree time
 * rose from 2.50 ms to 3.98 ms" but they cannot say *which frame* moved, and they cannot say whether
 * the host measured the present phase at all — a rise in one phase and a fall in another across the
 * same total is equally consistent with a real pipeline change, with two implementations swapping
 * work, or with a timer boundary sliding between two stopwatches.
 *
 * This record exists to make that distinction checkable. Each field carries its own observation
 * state, so "the host did not measure this" is a written fact rather than a zero that reads like a
 * measurement. The distinction is the whole point: a zero is a claim, `unverified` is an admission.
 */

/** How a single field in a frame record came to have (or lack) a value. */
public enum FrameFieldState <: Equatable<FrameFieldState> {
    /** Measured by whoever was in a position to measure it. */
    | Verified
    /** The observer could have measured it and did not: absence, not zero. */
    | Unverified
    /** The value arrived and was rejected — wrong frame identity, impossible interval, regressed clock. */
    | Refused
    /** The frame itself was refused before this field could exist. */
    | Rejected

    public func code(): Int64 {
        match (this) {
            case Verified => 0
            case Unverified => 1
            case Refused => 2
            case Rejected => 3
        }
    }

    public operator func ==(other: FrameFieldState): Bool { this.code() == other.code() }

    public operator func !=(other: FrameFieldState): Bool { !(this == other) }

    /** Stable spelling for receipts. Never abbreviates `Unverified` into something that reads as zero. */
    public func label(): String {
        match (this) {
            case Verified => "verified"
            case Unverified => "unverified"
            case Refused => "refused"
            case Rejected => "rejected"
        }
    }
}

/**
 * A duration that may or may not have been measured.
 *
 * The pairing is deliberate: a bare `Int64` nanos field forces every constructor to invent a zero
 * for "unknown", and a zero is indistinguishable from a measured zero afterwards. Keeping the state
 * next to the value means the only way to produce an unmeasured duration is to say so.
 */
public struct FrameDuration {
    public let state: FrameFieldState
    private let nanos: Int64

    private init(observation: FrameFieldState, nanos: Int64) {
        this.state = observation
        this.nanos = nanos
    }

    /** A measured duration. Negative input is clamped to zero: a negative duration is not a fact. */
    public static func measured(nanos!: Int64): FrameDuration {
        FrameDuration(FrameFieldState.Verified, max(0, nanos))
    }

    /** Nobody measured this. Distinct from `measured(nanos: 0)`. */
    public static func unmeasured(): FrameDuration {
        FrameDuration(FrameFieldState.Unverified, 0)
    }

    /** A value arrived and was refused; the reason lives on the record, not in this field. */
    public static func refused(): FrameDuration {
        FrameDuration(FrameFieldState.Refused, 0)
    }

    /** The frame was rejected before this phase ran. */
    public static func rejected(): FrameDuration {
        FrameDuration(FrameFieldState.Rejected, 0)
    }

    /** True only for a value someone actually measured. */
    public func isMeasured(): Bool { state == FrameFieldState.Verified }

    /** The nanos, or `None` when nothing was measured. Refuses to hand back a zero for absence. */
    public func value(): ?Int64 {
        match (state) {
            case Verified => Some(nanos)
            case Unverified => None
            case Refused => None
            case Rejected => None
        }
    }

    /** Receipt spelling: `verified:<n>` / `unverified` / `refused` / `rejected`. */
    public func describe(): String {
        match (state) {
            case Verified => "verified:" + nanos.toString()
            case Unverified => "unverified"
            case Refused => "refused"
            case Rejected => "rejected"
        }
    }
}

/** Which side of the boundary produced a frame record's data. */
public enum FrameRecordOrigin <: Equatable<FrameRecordOrigin> {
    /** Phases the framework timed itself. */
    | Framework
    /** Phases only the host can see: command submission, GPU completion, present wait. */
    | Host

    public func code(): Int64 {
        match (this) {
            case Framework => 0
            case Host => 1
        }
    }

    public operator func ==(other: FrameRecordOrigin): Bool { this.code() == other.code() }

    public operator func !=(other: FrameRecordOrigin): Bool { !(this == other) }
}

/**
 * The seven framework phases plus the host-owned tail, for one frame.
 *
 * `resolve` is `unmeasured` on hosts with no supersampled resolve stage — that is a real absence of
 * a stage, not a missing measurement, and it is reported the same way either way: nobody measured a
 * duration for it on this frame.
 */
public struct FrameTimings {
    public let build: FrameDuration
    public let layout: FrameDuration
    public let event: FrameDuration
    public let begin: FrameDuration
    public let tree: FrameDuration
    public let resolve: FrameDuration
    public let present: FrameDuration
    /** Host: when the command buffer reached the GPU. */
    public let commandSubmission: FrameDuration
    /** Host: when the GPU finished. Never inferred from wall time. */
    public let gpuCompletion: FrameDuration

    public init(
        build!: FrameDuration,
        layout!: FrameDuration,
        event!: FrameDuration,
        begin!: FrameDuration,
        tree!: FrameDuration,
        resolve!: FrameDuration,
        present!: FrameDuration,
        commandSubmission!: FrameDuration,
        gpuCompletion!: FrameDuration
    ) {
        this.build = build
        this.layout = layout
        this.event = event
        this.begin = begin
        this.tree = tree
        this.resolve = resolve
        this.present = present
        this.commandSubmission = commandSubmission
        this.gpuCompletion = gpuCompletion
    }

    /** The framework phases only, in the order they run. Used for accounting, not for display. */
    public func frameworkPhases(): Array<FrameDuration> {
        [build, layout, event, begin, tree, resolve, present]
    }

    /**
     * Sum of the framework phases that were measured.
     *
     * Deliberately not a total frame time: unmeasured phases contribute nothing and the caller can
     * see how many were skipped via `measuredFrameworkPhaseCount()`. A sum that silently treated
     * absence as zero would understate the total and look like an improvement.
     */
    public func measuredFrameworkNanos(): Int64 {
        var total: Int64 = 0
        for (phase in frameworkPhases()) {
            match (phase.value()) {
                case Some(nanos) => total = total + nanos
                case None => ()
            }
        }
        total
    }

    /** How many of the seven framework phases carry a measurement. */
    public func measuredFrameworkPhaseCount(): Int64 {
        var count: Int64 = 0
        for (phase in frameworkPhases()) {
            if (phase.isMeasured()) {
                count = count + 1
            }
        }
        count
    }

    /** True when every framework phase was measured; a record claiming totals needs this. */
    public func frameworkIsComplete(): Bool { measuredFrameworkPhaseCount() == 7 }

    /** True when the host measured both its own tail phases. */
    public func hostTailIsComplete(): Bool {
        commandSubmission.isMeasured() && gpuCompletion.isMeasured()
    }
}

/**
 * What the deadline arithmetic concluded for this frame.
 *
 * Separate from the durations because a frame can be late with every phase measured, and on time
 * with half of them unknown — the two facts do not follow from each other.
 */
public enum FrameDeadlineResult <: Equatable<FrameDeadlineResult> {
    /** Finished inside the budget the host asked for. */
    | Met
    /** Finished outside the budget. */
    | Missed
    /** No target timestamp was supplied, so no comparison was possible. */
    | Unverified

    public func code(): Int64 {
        match (this) {
            case Met => 0
            case Missed => 1
            case Unverified => 2
        }
    }

    public operator func ==(other: FrameDeadlineResult): Bool { this.code() == other.code() }

    public operator func !=(other: FrameDeadlineResult): Bool { !(this == other) }

    public func label(): String {
        match (this) {
            case Met => "met"
            case Missed => "missed"
            case Unverified => "unverified"
        }
    }
}

/**
 * One frame's causal record.
 *
 * Field order in `describe()` is stable and every field is always present, so a receipt diff between
 * two builds shows a changed value rather than a shifted column.
 */
public struct FrameRecord {
    public let identity: FrameIdentity
    public let timings: FrameTimings
    /** Host stamp relative to process start, when the host supplied one. */
    public let hostTimestampMs: ?UInt64
    /** The instant this frame was due, when the host knows it. */
    public let targetTimestampMs: ?UInt64
    public let refreshRate: ?UInt32
    public let deadline: FrameDeadlineResult
    public let demandMask: Int64
    public let backend: String
    public let displayScale: Float32
    public let supersample: Float32
    /** Set when the frame was refused; `None` for a frame that ran. */
    public let rejection: ?FrameRejection
    /** The clock's own verdict, carried through rather than re-derived. */
    public let clockSource: FrameClockSource
    public let clockDefect: ?FrameClockDefect

    public init(
        identity!: FrameIdentity,
        timings!: FrameTimings,
        hostTimestampMs!: ?UInt64,
        targetTimestampMs!: ?UInt64,
        refreshRate!: ?UInt32,
        deadline!: FrameDeadlineResult,
        demandMask!: Int64,
        backend!: String,
        displayScale!: Float32,
        supersample!: Float32,
        rejection!: ?FrameRejection,
        clockSource!: FrameClockSource,
        clockDefect!: ?FrameClockDefect
    ) {
        this.identity = identity
        this.timings = timings
        this.hostTimestampMs = hostTimestampMs
        this.targetTimestampMs = targetTimestampMs
        this.refreshRate = refreshRate
        this.deadline = deadline
        this.demandMask = demandMask
        this.backend = backend
        this.displayScale = displayScale
        this.supersample = supersample
        this.rejection = rejection
        this.clockSource = clockSource
        this.clockDefect = clockDefect
    }

    /** True when this frame never ran; its phases are `rejected`, not `unverified`. */
    public func wasRejected(): Bool {
        match (rejection) {
            case Some(_) => true
            case None => false
        }
    }

    /**
     * Stable machine-readable line.
     *
     * Every duration is written through `FrameDuration.describe()`, so an unmeasured phase appears
     * as `unverified` and never as `0`. A reader that sums this line cannot accidentally count an
     * absence as a fast frame.
     */
    public func describe(): String {
        "protocol=canghui.frame.record.v1 " + identity.describe() +
        " host_ts=" + optionalUInt(hostTimestampMs) +
        " target_ts=" + optionalUInt(targetTimestampMs) +
        " refresh=" + optionalUInt32(refreshRate) +
        " build=" + timings.build.describe() +
        " layout=" + timings.layout.describe() +
        " event=" + timings.event.describe() +
        " begin=" + timings.begin.describe() +
        " tree=" + timings.tree.describe() +
        " resolve=" + timings.resolve.describe() +
        " present=" + timings.present.describe() +
        " command_submit=" + timings.commandSubmission.describe() +
        " gpu_complete=" + timings.gpuCompletion.describe() +
        " deadline=" + deadline.label() +
        " demand=" + demandLabel(demandMask) +
        " backend=" + backend +
        " dpi=" + displayScale.toString() +
        " supersample=" + supersample.toString() +
        " clock=" + frameClockSourceName(clockSource) +
        " clock_defect=" + optionalDefect(clockDefect) +
        " rejection=" + optionalRejection(rejection)
    }
}

/**
 * Comma-joined demand names, or `none` for an empty mask.
 *
 * Not `Array.toString()`: that prints a collection representation whose spelling is not a contract.
 * A receipt field needs a stable form, and an empty mask needs to read as "no reason given" rather
 * than as a printed empty bracket.
 */
func demandLabel(mask: Int64): String {
    let names = frameDemandNames(mask)
    if (names.isEmpty()) {
        return "none"
    }
    var joined = ""
    var first = true
    for (name in names) {
        if (first) {
            joined = name
            first = false
        } else {
            joined = joined + "," + name
        }
    }
    joined
}

private func optionalUInt(value: ?UInt64): String {
    match (value) {
        case Some(number) => number.toString()
        case None => "unverified"
    }
}

private func optionalUInt32(value: ?UInt32): String {
    match (value) {
        case Some(number) => number.toString()
        case None => "unverified"
    }
}

private func optionalDefect(value: ?FrameClockDefect): String {
    match (value) {
        case Some(defect) => frameClockDefectName(defect)
        case None => "none"
    }
}

private func optionalRejection(value: ?FrameRejection): String {
    match (value) {
        case Some(reason) => frameRejectionName(reason)
        case None => "none"
    }
}
