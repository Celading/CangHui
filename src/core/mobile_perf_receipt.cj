package chui.core

/*
 * Mobile frame receipt.
 *
 * Splits what the framework can know from what only the host can know, and refuses to blur the
 * line. The framework measures its own six phases; it cannot see CoreGraphics, the texture upload
 * or the Metal command buffer, so those fields stay `unverified` rather than being filled with a
 * plausible zero.
 *
 * Why this matters: a consumer host reported "present is 87% of the frame" from its own counter.
 * That number is only checkable if the framework's share is reported separately and on the same
 * frame identity. A receipt that folded host time into framework time would be authoritative-looking
 * and wrong — the exact failure the intake packet was written to prevent.
 */

/** What the framework knows about one window of frames. */
public struct FrameworkFrameReceipt {
    public let frames: Int64
    public let totalNanos: Int64
    public let buildNanos: Int64
    public let layoutNanos: Int64
    public let eventNanos: Int64
    public let beginNanos: Int64
    public let treeNanos: Int64
    /** Always `0` on a mobile host: there is no supersampled resolve stage to measure. */
    public let resolveNanos: Int64

    public init(
        frames: Int64,
        totalNanos: Int64,
        buildNanos: Int64,
        layoutNanos: Int64,
        eventNanos: Int64,
        beginNanos: Int64,
        treeNanos: Int64,
        resolveNanos: Int64
    ) {
        this.frames = frames
        this.totalNanos = totalNanos
        this.buildNanos = buildNanos
        this.layoutNanos = layoutNanos
        this.eventNanos = eventNanos
        this.beginNanos = beginNanos
        this.treeNanos = treeNanos
        this.resolveNanos = resolveNanos
    }

    /** True when at least one frame was measured; a receipt of nothing is not a baseline. */
    public func hasFrames(): Bool { frames > 0 }

    /**
     * Stable machine-readable form.
     *
     * Host-owned phases are written as `unverified`, never as `0`. A zero is a measurement; an
     * `unverified` is an admission, and only one of them can be lied about by accident.
     */
    public func describe(): String {
        "protocol=canghui.perf.framework.v1 frames=" + frames.toString() +
        " total_ns=" + totalNanos.toString() +
        " build_ns=" + buildNanos.toString() +
        " layout_ns=" + layoutNanos.toString() +
        " event_ns=" + eventNanos.toString() +
        " begin_ns=" + beginNanos.toString() +
        " tree_ns=" + treeNanos.toString() +
        " resolve_ns=" + resolveNanos.toString() +
        " host_parse=unverified host_raster=unverified host_upload=unverified" +
        " host_present_wait=unverified host_present_complete=unverified" +
        " presented=unverified"
    }
}

/**
 * Turns an accumulator into a receipt for one window.
 *
 * Kept as a function rather than a method on the accumulator so the accumulator stays a plain
 * counter: the desktop formatter and this receipt are two consumers of the same arithmetic, and
 * neither should be privileged inside it.
 */
public func frameReceipt(phases: FramePhaseAccumulator): FrameworkFrameReceipt {
    FrameworkFrameReceipt(
        phases.frames(),
        clampNanos(phases.totalNanos()),
        clampNanos(phases.nanos(FramePhase.Build)),
        clampNanos(phases.nanos(FramePhase.Layout)),
        clampNanos(phases.nanos(FramePhase.Event)),
        clampNanos(phases.nanos(FramePhase.Begin)),
        clampNanos(phases.nanos(FramePhase.Tree)),
        clampNanos(phases.nanos(FramePhase.Resolve)))
}

private func clampNanos(value: UInt64): Int64 {
    Int64(if (value > UInt64(Int64.Max)) { UInt64(Int64.Max) } else { value })
}
