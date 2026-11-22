package chui.diagnostic

import std.collection.ArrayList

/** Per-sample stored cost; fixed so the byte budget is predictable rather than estimated. */
private let SAMPLE_BYTES: Int64 = 64


/*
 * Bounded performance session, debug-only.
 *
 * The centre of this file is not the sampling: it is the line between what the framework can
 * measure and what only the host can. Fifteen metrics were asked for; five of them are knowable
 * inside this process, five belong to the host's drawable/upload/command buffer, one needs a
 * refresh rate the host may not have reported, one needs host memory, and three are derivable from
 * frame identity and frame demand.
 *
 * A sample that the framework cannot take is recorded as unverified with NO NUMBER. Writing `0` and
 * setting a flag beside it looks equivalent and is not: `0` is a measurement, and every consumer
 * that forgets to check the flag reports a very fast frame.
 */

/** The metrics 005 S5 asked for, as a closed vocabulary. */
public enum PerfMetric <: Equatable<PerfMetric> {
    /** Framework: rebuild the widget tree. */
    | Build
    /** Framework: measure and place. */
    | Layout
    /** Framework: deliver input and events. */
    | Input
    /** Framework: record draw commands. */
    | Draw
    /** Framework: encode the command list. */
    | Encode
    /** Host: parse the encoded list. */
    | HostParse
    /** Host: rasterize. */
    | Raster
    /** Host: upload textures. */
    | Upload
    /** Host: wait for presentation. */
    | PresentWait
    /** Host: presentation completed. */
    | PresentComplete
    /** Framework, only with a known refresh rate: the frame exceeded its budget. */
    | FrameBudgetMiss
    /** Framework: an interval far larger than the display cadence. */
    | Hitch
    /** Framework: a gap in frame identity that no refusal explains. */
    | DroppedFrame
    /** Host: process memory. */
    | Memory
    /** Framework: why the frame was requested. */
    | FrameDemandReason

    /** Stable code for receipts. Appended metrics take the next code; existing codes never move. */
    public func code(): Int64 {
        match (this) {
            case Build => 0
            case Layout => 1
            case Input => 2
            case Draw => 3
            case Encode => 4
            case HostParse => 5
            case Raster => 6
            case Upload => 7
            case PresentWait => 8
            case PresentComplete => 9
            case FrameBudgetMiss => 10
            case Hitch => 11
            case DroppedFrame => 12
            case Memory => 13
            case FrameDemandReason => 14
        }
    }

    public operator func ==(other: PerfMetric): Bool { this.code() == other.code() }

    public operator func !=(other: PerfMetric): Bool { !(this == other) }
}

/** Stable spelling for receipts. */
public func perfMetricName(metric: PerfMetric): String {
    match (metric) {
        case PerfMetric.Build => "build"
        case PerfMetric.Layout => "layout"
        case PerfMetric.Input => "input"
        case PerfMetric.Draw => "draw"
        case PerfMetric.Encode => "encode"
        case PerfMetric.HostParse => "host_parse"
        case PerfMetric.Raster => "raster"
        case PerfMetric.Upload => "upload"
        case PerfMetric.PresentWait => "present_wait"
        case PerfMetric.PresentComplete => "present_complete"
        case PerfMetric.FrameBudgetMiss => "frame_budget_miss"
        case PerfMetric.Hitch => "hitch"
        case PerfMetric.DroppedFrame => "dropped_frame"
        case PerfMetric.Memory => "memory"
        case PerfMetric.FrameDemandReason => "frame_demand_reason"
    }
}

/** Every metric, in code order. Diagnostics iterate this to render a fixed field set. */
public let PERF_METRIC_ALL: Array<PerfMetric> = [
    PerfMetric.Build,
    PerfMetric.Layout,
    PerfMetric.Input,
    PerfMetric.Draw,
    PerfMetric.Encode,
    PerfMetric.HostParse,
    PerfMetric.Raster,
    PerfMetric.Upload,
    PerfMetric.PresentWait,
    PerfMetric.PresentComplete,
    PerfMetric.FrameBudgetMiss,
    PerfMetric.Hitch,
    PerfMetric.DroppedFrame,
    PerfMetric.Memory,
    PerfMetric.FrameDemandReason,
]

/**
 * True when the framework can produce a real number for this metric.
 *
 * Host-owned metrics stay false: the framework cannot see the drawable, the upload or the command
 * buffer, so any number it produced for them would be invented.
 */
public func perfMetricIsFrameworkOwned(metric: PerfMetric): Bool {
    match (metric) {
        case PerfMetric.HostParse => false
        case PerfMetric.Raster => false
        case PerfMetric.Upload => false
        case PerfMetric.PresentWait => false
        case PerfMetric.PresentComplete => false
        case PerfMetric.Memory => false
        case _ => true
    }
}

/**
 * One sample.
 *
 * `nanos` is `None` exactly when the framework could not take the measurement. There is no
 * "value plus flag" form on purpose: a caller that ignores the flag on a zero would read a very
 * fast frame, and a caller that ignores it on `None` cannot compile past the option.
 */
public struct PerfSample {
    public let metric: PerfMetric
    public let nanos: ?Int64
    public let frameId: UInt64
    public let surfaceGeneration: UInt64

    public init(
        metric: PerfMetric,
        nanos: ?Int64,
        frameId!: UInt64 = 0,
        surfaceGeneration!: UInt64 = 0
    ) {
        this.metric = metric
        this.nanos = nanos
        this.frameId = frameId
        this.surfaceGeneration = surfaceGeneration
    }

    public func verified(): Bool { nanos.isSome() }
}

/** Aggregated view of one metric across a session window. */
public struct PerfMetricSummary {
    public let metric: PerfMetric
    public let samples: Int64
    public let verified: Int64
    public let totalNanos: Int64
    public let maxNanos: Int64

    public init(metric: PerfMetric, samples: Int64, verified: Int64, totalNanos: Int64, maxNanos: Int64) {
        this.metric = metric
        this.samples = samples
        this.verified = verified
        this.totalNanos = totalNanos
        this.maxNanos = maxNanos
    }

    /** Per-sample average over the verified samples only, or `None` when none were verified. */
    public func averageNanos(): ?Int64 {
        if (verified == 0) { return None }
        Some(totalNanos / verified)
    }
}

/** Build mode a snapshot was taken in. A perf number without it cannot be compared. */
public enum PerfBuildMode {
    | Debug
    | Release

    public func name(): String {
        match (this) {
            case Debug => "debug"
            case Release => "release"
        }
    }
}

/** One structured snapshot. Fixed field order; a receipt that prints differently cannot be compared. */
public struct PerfSnapshot {
    public let buildMode: PerfBuildMode
    public let target: String
    public let revision: String
    public let recorded: Int64
    public let dropped: Int64
    public let bytes: Int64
    public let sampleBudget: Int64
    public let summaries: Array<PerfMetricSummary>

    public init(
        buildMode: PerfBuildMode,
        target: String,
        revision: String,
        recorded: Int64,
        dropped: Int64,
        bytes: Int64,
        sampleBudget: Int64,
        summaries: Array<PerfMetricSummary>
    ) {
        this.buildMode = buildMode
        this.target = target
        this.revision = revision
        this.recorded = recorded
        this.dropped = dropped
        this.bytes = bytes
        this.sampleBudget = sampleBudget
        this.summaries = summaries
    }

    /**
     * Stable machine-readable line.
     *
     * A metric with no verified samples is written as `unverified`, never as `avg_ns=0`:
     * `unverified` is an admission, `0` is a claim.
     */
    @When[debug]
    public func describe(): String {
        var out = "protocol=canghui.perf.session.v1 mode=" + buildMode.name() +
            " target=" + target + " revision=" + revision +
            " recorded=" + recorded.toString() + " dropped=" + dropped.toString() +
            " bytes=" + bytes.toString() + " budget=" + sampleBudget.toString()
        for (summary in summaries) {
            out += " " + perfMetricName(summary.metric) + "="
            match (summary.averageNanos()) {
                case Some(value) => out += value.toString() + "ns/" + summary.samples.toString()
                case None => out += "unverified/0"
            }
        }
        out
    }

    /**
     * Release builds carry no perf protocol string.
     *
     * The method exists so callers compile unchanged; it returns an empty string rather than a
     * receipt, because a release binary that printed `canghui.perf.session.v1` would advertise a
     * session it does not ship.
     */
    @When[!debug]
    public func describe(): String { "" }
}

/**
 * Bounded perf session.
 *
 * Debug-only, like the rest of GuardKit: enabled explicitly, evicts oldest first beyond the sample
 * or byte budget, and carries no transport of its own. Release builds get the same signatures
 * returning a disabled result and store nothing.
 */
@When[debug]
public class GuardKitPerfSession {
    private var enabled = false
    private var samples = ArrayList<PerfSample>()
    private var sampleBudget: Int64 = 4096
    private var byteBudget: Int64 = 262144
    private var bytes: Int64 = 0
    private var recorded: Int64 = 0
    private var dropped: Int64 = 0
    private var target = ""
    private var revision = ""

    public init() {}

    /** Turns collection on. Nothing is retained before this call. */
    public func enable(
        maxSamples!: Int64 = 4096,
        maxBytes!: Int64 = 262144,
        target!: String = "",
        revision!: String = ""
    ): Unit {
        if (maxSamples < 1 || maxSamples > 65536) {
            throw IllegalArgumentException("perf maxSamples must stay within 1..65536")
        }
        if (maxBytes < 1024 || maxBytes > 16777216) {
            throw IllegalArgumentException("perf maxBytes must stay within 1024..16777216")
        }
        samples.clear()
        sampleBudget = maxSamples
        byteBudget = maxBytes
        bytes = 0
        recorded = 0
        dropped = 0
        this.target = target
        this.revision = revision
        enabled = true
    }

    public func disable(): Unit {
        enabled = false
        samples.clear()
        bytes = 0
        // Counters go with the store: a disabled session that still reported `recorded=1` would
        // describe a window it no longer holds.
        recorded = 0
        dropped = 0
    }

    public func enabledState(): Bool { enabled }

    public func recordedCount(): Int64 { recorded }

    public func droppedCount(): Int64 { dropped }

    public func byteCount(): Int64 { bytes }

    /**
     * Records one sample.
     *
     * A host-owned metric never gets a number: if a caller passes one anyway, the value is dropped
     * rather than stored, so a receipt cannot later claim the framework measured the host.
     */
    public func sample(record: PerfSample): Unit {
        if (!enabled) { return }
        let stored = if (perfMetricIsFrameworkOwned(record.metric)) { record } else {
            PerfSample(record.metric, None, frameId: record.frameId,
                surfaceGeneration: record.surfaceGeneration)
        }
        let cost = SAMPLE_BYTES
        while (!samples.isEmpty() && (samples.size >= sampleBudget || bytes + cost > byteBudget)) {
            let evicted = samples.remove(at: 0)
            bytes -= SAMPLE_BYTES
            let _ = evicted
            dropped += 1
        }
        if (cost > byteBudget) {
            dropped += 1
            return
        }
        samples.add(stored)
        bytes += cost
        recorded += 1
    }

    /** Aggregates the current window. Metrics with no verified sample keep `verified = 0`. */
    public func snapshot(buildMode!: PerfBuildMode = PerfBuildMode.Debug): PerfSnapshot {
        let summaries = ArrayList<PerfMetricSummary>()
        for (metric in PERF_METRIC_ALL) {
            var n: Int64 = 0
            var verified: Int64 = 0
            var total: Int64 = 0
            var peak: Int64 = 0
            for (record in samples) {
                if (record.metric == metric) {
                    n += 1
                    match (record.nanos) {
                        case Some(value) =>
                            verified += 1
                            total += value
                            if (value > peak) { peak = value }
                        case None => ()
                    }
                }
            }
            summaries.add(PerfMetricSummary(metric, n, verified, total, peak))
        }
        PerfSnapshot(buildMode, target, revision, recorded, dropped, bytes, sampleBudget,
            summaries.toArray())
    }

    /** Clears samples but keeps the session enabled and the counters meaningful. */
    public func resetWindow(): Unit {
        samples.clear()
        bytes = 0
    }
}

@When[debug]
internal let guardKitPerfInstance = GuardKitPerfSession()

@When[debug]
public func enablePerfSession(maxSamples!: Int64 = 4096, maxBytes!: Int64 = 262144,
    target!: String = "", revision!: String = ""): Unit {
    guardKitPerfInstance.enable(maxSamples: maxSamples, maxBytes: maxBytes,
        target: target, revision: revision)
}

@When[debug]
public func disablePerfSession(): Unit { guardKitPerfInstance.disable() }

@When[debug]
public func perfSessionEnabled(): Bool { guardKitPerfInstance.enabledState() }

@When[debug]
public func recordPerfSample(record: PerfSample): Unit { guardKitPerfInstance.sample(record) }

@When[debug]
public func perfSessionSnapshot(buildMode!: PerfBuildMode = PerfBuildMode.Debug): PerfSnapshot {
    guardKitPerfInstance.snapshot(buildMode: buildMode)
}
