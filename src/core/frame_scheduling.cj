package chui.core

import std.collection.ArrayList

/*
 * Frame-scheduling diagnostics.
 *
 * The scheduling question a host cannot answer from frame timings alone is not "how long did the
 * frame take" but "why did this tick not render". The answers are different failures with
 * different owners: the host never asked, a scheduled frame was not due yet, the surface was
 * stale, or the host chose to stay idle. A single bounded record per decision, behind an explicit
 * opt-in, makes that answer part of the receipt instead of a product-specific guess.
 *
 * The source of a presented-frame count is carried next to the number on purpose. The framework
 * cannot see the drawable or the command buffer, so a count without a stated origin is a number
 * nobody can check.
 */

/** What the host decided about one display tick. Closed set: receipt spelling is a contract. */
public enum FrameScheduleOutcome <: Equatable<FrameScheduleOutcome> {
    /** The frame was built, drawn and handed to the host. */
    | Rendered
    /** The host checked and nothing asked for a frame. */
    | SkippedNoRequest
    /** A frame is requested, but only after a later deadline. */
    | DeferredScheduled
    /** The host withheld the frame for its own reason (background, occluded, paused). */
    | SkippedHostInactive
    /** The frame arrived for a surface that had already been replaced. */
    | RefusedStaleSurface

    public func code(): Int64 {
        match (this) {
            case Rendered => 0
            case SkippedNoRequest => 1
            case DeferredScheduled => 2
            case SkippedHostInactive => 3
            case RefusedStaleSurface => 4
        }
    }

    public operator func ==(other: FrameScheduleOutcome): Bool { this.code() == other.code() }

    public operator func !=(other: FrameScheduleOutcome): Bool { !(this == other) }
}

/** Stable spelling for receipts. */
public func frameScheduleOutcomeName(outcome: FrameScheduleOutcome): String {
    match (outcome) {
        case Rendered => "rendered"
        case SkippedNoRequest => "skipped_no_request"
        case DeferredScheduled => "deferred_scheduled"
        case SkippedHostInactive => "skipped_host_inactive"
        case RefusedStaleSurface => "refused_stale_surface"
    }
}

/** Every outcome, in code order. Diagnostics iterate this for a fixed field set. */
public let FRAME_SCHEDULE_OUTCOME_ALL: Array<FrameScheduleOutcome> = [
    FrameScheduleOutcome.Rendered,
    FrameScheduleOutcome.SkippedNoRequest,
    FrameScheduleOutcome.DeferredScheduled,
    FrameScheduleOutcome.SkippedHostInactive,
    FrameScheduleOutcome.RefusedStaleSurface,
]

/** Where a presented-frame count came from. Never inferred from a successful render. */
public enum PresentedCountSource <: Equatable<PresentedCountSource> {
    /** The host observed the drawable reach the screen. */
    | HostPresented
    /** The host submitted a command buffer; presentation is not claimed. */
    | HostSubmitted
    /** The host acquired a drawable; nothing is claimed about the pixels. */
    | HostDrawable
    /** The count is framework render calls, not presentations. */
    | FrameworkRendered
    /** No count is available. The only honest state when nobody reported. */
    | Unverified

    public func code(): Int64 {
        match (this) {
            case HostPresented => 0
            case HostSubmitted => 1
            case HostDrawable => 2
            case FrameworkRendered => 3
            case Unverified => 4
        }
    }

    public operator func ==(other: PresentedCountSource): Bool { this.code() == other.code() }

    public operator func !=(other: PresentedCountSource): Bool { !(this == other) }
}

/** Stable spelling for receipts. */
public func presentedCountSourceName(source: PresentedCountSource): String {
    match (source) {
        case HostPresented => "host_presented"
        case HostSubmitted => "host_submitted"
        case HostDrawable => "host_drawable"
        case FrameworkRendered => "framework_rendered"
        case Unverified => "unverified"
    }
}

/** One scheduling decision. presentedCount stays None until a host reports a source. */
public struct FrameScheduleEntry {
    public let outcome: FrameScheduleOutcome
    public let elapsedMs: UInt64
    public let frameId: UInt64
    public let demandMask: Int64
    public let presentedCount: ?Int64
    public let presentedSource: PresentedCountSource

    public init(
        outcome: FrameScheduleOutcome,
        elapsedMs: UInt64,
        frameId!: UInt64 = 0,
        demandMask!: Int64 = 0,
        presentedCount!: ?Int64 = None,
        presentedSource!: PresentedCountSource = PresentedCountSource.Unverified
    ) {
        this.outcome = outcome
        this.elapsedMs = elapsedMs
        this.frameId = frameId
        this.demandMask = demandMask
        this.presentedCount = presentedCount
        this.presentedSource = presentedSource
    }

    /** Stable one-line form. unverified is written out rather than omitted. */
    public func describe(): String {
        let presented = match (presentedCount) {
            case Some(value) => value.toString()
            case None => "unverified"
        }
        let demand = demandLabel(demandMask)
        "protocol=canghui.frame.schedule.v1 outcome=" + frameScheduleOutcomeName(outcome) +
            " elapsed_ms=" + elapsedMs.toString() +
            " frame_id=" + frameId.toString() +
            " demand=" + demand +
            " presented=" + presented +
            " presented_source=" + presentedCountSourceName(presentedSource)
    }
}

/**
 * Bounded, opt-in scheduling log for one UiContext.
 *
 * Disabled by default: an ordinary application pays a single boolean check. When enabled, old
 * entries are dropped once the cap is reached and the drop count is reported, so a reader can
 * tell a complete log from a truncated one.
 */
class FrameSchedulingDiagnostics {
    private var enabled = false
    private var capacity: Int64 = 128
    private var entries = ArrayList<FrameScheduleEntry>()
    private var dropped: Int64 = 0

    init() {}

    func isEnabled(): Bool { enabled }

    func enable(maxEntries!: Int64 = 128): Unit {
        let bounded = max(Int64(1), min(Int64(4096), maxEntries))
        capacity = bounded
        entries.clear()
        dropped = 0
        enabled = true
    }

    func disable(): Unit {
        enabled = false
        entries.clear()
        dropped = 0
    }

    func clear(): Unit {
        entries.clear()
        dropped = 0
    }

    func count(): Int64 { Int64(entries.size) }

    func droppedCount(): Int64 { dropped }

    func record(
        outcome: FrameScheduleOutcome,
        elapsedMs: UInt64,
        frameId!: UInt64 = 0,
        demandMask!: Int64 = 0,
        presentedCount!: ?Int64 = None,
        presentedSource!: PresentedCountSource = PresentedCountSource.Unverified
    ): Unit {
        if (!enabled) { return }
        // A presented number without a source cannot be checked; an unverified source cannot
        // carry a number. Record the honest pair rather than a number with a default label.
        let count = if (presentedSource == PresentedCountSource.Unverified) { None<Int64> }
            else { presentedCount }
        while (Int64(entries.size) >= capacity) {
            entries.remove(at: 0)
            dropped += 1
        }
        entries.add(FrameScheduleEntry(outcome, elapsedMs, frameId: frameId, demandMask: demandMask,
            presentedCount: count, presentedSource: presentedSource))
    }

    func snapshot(): Array<FrameScheduleEntry> {
        entries.toArray()
    }
}
