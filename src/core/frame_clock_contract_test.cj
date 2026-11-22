package chui.core

import sdl.{FrameInfo, Rect, Size, UiEvent}

/*
 * C1–C4 acceptance: a frame knows which clock drove it, and says when that clock is broken.
 *
 * These are the leftovers of `HN-ISSUE-20261122-004`, which fixed the mobile frame dispatch but
 * recorded the clock contract itself as a follow-up: `004`'s own acceptance asked for a structured
 * marker for "regressed / zero interval / absurd interval", and only two of the three were written,
 * all three squashed into one Bool.
 *
 * The worse one is not the missing marker. The runtime judges clock health from `elapsedMs` but
 * hands the tree a `FrameInfo` whose `deltaMs` it never inspects, and the tree drives every
 * animation from `deltaMs`. A host that maintains only `elapsedMs` — which is what a display link
 * gives you, a timestamp rather than an interval — is therefore reported as healthy while nothing
 * on screen moves.
 *
 * Note what is deliberately *not* asserted: an absurd interval is marked, never replaced. A toast
 * that expires after a genuine 31-second stall is correct — 31 seconds really passed. Clamping the
 * value would make the receipt honest and the screen wrong.
 */

private class Still <: Widget {
    init() {}

    public func measure(_: UiContext, available: Size): Size { available }

    public func layout(_: UiContext, _: Rect): Unit {}

    public func draw(_: UiContext): Unit {}

    public func handle(_: UiContext, _: UiEvent): Bool { false }
}

/** Records the interval that actually reached the tree. */
private class IntervalWitness <: Widget {
    var lastDelta: UInt64 = 0
    var lastElapsed: UInt64 = 0

    init() {}

    public func measure(_: UiContext, available: Size): Size { available }

    public func layout(_: UiContext, _: Rect): Unit {}

    public func draw(_: UiContext): Unit {}

    public func handle(ctx: UiContext, event: UiEvent): Bool {
        match (event) {
            case UiEvent.Frame(_) =>
                lastDelta = ctx.frame.deltaMs
                lastElapsed = ctx.frame.elapsedMs
                true
            case _ => false
        }
    }
}

@Test
func synthesizedCadenceIsMarkedAsSuch(): Unit {
    // The compatibility entry invents 16 ms. That is allowed; pretending it is the host's clock is
    // not, because a reader of the receipt then cannot tell a measured cadence from a made-up one.
    let runtime = MobileWidgetRuntime()
    runtime.setBody({=> emit(Still())})
    let _ = runtime.renderReport(200.0, 200.0)
    let stamp = runtime.lastFrameStamp()
    @Expect(stamp.source == FrameClockSource.Synthesized)
    @Expect(stamp.defect.isNone())
}

@Test
func hostCadenceIsMarkedAsHostSupplied(): Unit {
    let runtime = MobileWidgetRuntime()
    runtime.setBody({=> emit(Still())})
    let _ = runtime.renderReportWithFrame(200.0, 200.0, FrameInfo(1000, 16))
    let stamp = runtime.lastFrameStamp()
    @Expect(stamp.source == FrameClockSource.Host)
    @Expect(stamp.defect.isNone())
}

@Test
func regressedClockIsReportedAsRegressed(): Unit {
    let runtime = MobileWidgetRuntime()
    runtime.setBody({=> emit(Still())})
    let _ = runtime.renderReportWithFrame(200.0, 200.0, FrameInfo(1000, 16))
    let _ = runtime.renderReportWithFrame(200.0, 200.0, FrameInfo(900, 16))
    let stamp = runtime.lastFrameStamp()
    @Expect(stamp.defect.isSome())
    @Expect(stamp.defect.getOrThrow() == FrameClockDefect.Regressed)
    // The derived view stays consistent with the structured marker.
    @Expect(runtime.lastClockRejected())
}

@Test
func frozenClockIsReportedAsFrozen(): Unit {
    let runtime = MobileWidgetRuntime()
    runtime.setBody({=> emit(Still())})
    let _ = runtime.renderReportWithFrame(200.0, 200.0, FrameInfo(1000, 16))
    let _ = runtime.renderReportWithFrame(200.0, 200.0, FrameInfo(1000, 16))
    @Expect(runtime.lastFrameStamp().defect.getOrThrow() == FrameClockDefect.Frozen)
}

@Test
func absurdIntervalIsReportedNotSilentlyAccepted(): Unit {
    // The third degenerate case `004` asked for and did not get: a suspended process resumes with
    // a stamp far in the future. It is reported; it is not rewritten.
    let runtime = MobileWidgetRuntime()
    runtime.setBody({=> emit(Still())})
    let _ = runtime.renderReportWithFrame(200.0, 200.0, FrameInfo(1000, 16))
    let _ = runtime.renderReportWithFrame(200.0, 200.0, FrameInfo(31000, 16))
    let stamp = runtime.lastFrameStamp()
    @Expect(stamp.defect.isSome())
    @Expect(stamp.defect.getOrThrow() == FrameClockDefect.AbsurdInterval)
    @Expect(runtime.lastClockRejected())
    // Marked, not clamped: the interval the tree sees is the real one.
    @Expect(stamp.intervalMs, UInt64(30000))
}

@Test
func firstFrameIsNeverADefect(): Unit {
    // There is no previous stamp, so there is nothing to regress from. A first frame flagged as
    // broken would make every host start with a red receipt.
    let runtime = MobileWidgetRuntime()
    runtime.setBody({=> emit(Still())})
    let _ = runtime.renderReportWithFrame(200.0, 200.0, FrameInfo(0, 0))
    @Expect(runtime.lastFrameStamp().defect.isNone())
}

@Test
func treeSeesTheSameIntervalTheRuntimeJudged(): Unit {
    // The central mismatch: the runtime judged health from `elapsedMs` while the tree animated from
    // `deltaMs`, so a host maintaining only `elapsedMs` was called healthy and froze on screen.
    let runtime = MobileWidgetRuntime()
    let witness = IntervalWitness()
    runtime.setBody({=> emit(witness)})
    // A display link reports timestamps, not intervals: deltaMs is left at zero.
    let _ = runtime.renderReportWithFrame(200.0, 200.0, FrameInfo(1000, 0))
    let _ = runtime.renderReportWithFrame(200.0, 200.0, FrameInfo(1016, 0))
    @Expect(witness.lastDelta, UInt64(16))
    // And the runtime agrees the clock was fine rather than calling every frame frozen.
    @Expect(runtime.lastFrameStamp().defect.isNone())
}

@Test
func badClockStillRendersTheFrame(): Unit {
    // Recording a defect must not freeze the UI: a broken clock is a receipt problem, not a
    // reason to stop drawing.
    let runtime = MobileWidgetRuntime()
    runtime.setBody({=> emit(Still())})
    let _ = runtime.renderReportWithFrame(200.0, 200.0, FrameInfo(1000, 16))
    let report = runtime.renderReportWithFrame(200.0, 200.0, FrameInfo(500, 16))
    @Expect(report.contains("\"ok\":true"))
    @Expect(runtime.lastFrameStamp().defect.isSome())
    // The stamp itself is passed through, not replaced with a plausible constant.
    @Expect(runtime.lastFrameStamp().elapsedMs, UInt64(500))
}

@Test
func absurdThresholdLeavesPlausibleSlowFramesAlone(): Unit {
    // The threshold has to separate "a bad frame" from "the process was not running". A 10 Hz host
    // is the slowest interactive cadence there is; half a second is still a frame. Only beyond a
    // whole second can the gap no longer be a frame interval.
    @Expect(frameIntervalIsAbsurd(UInt64(16)), false)
    @Expect(frameIntervalIsAbsurd(UInt64(100)), false)
    @Expect(frameIntervalIsAbsurd(UInt64(500)), false)
    @Expect(frameIntervalIsAbsurd(ABSURD_FRAME_INTERVAL_MS), false)
    @Expect(frameIntervalIsAbsurd(ABSURD_FRAME_INTERVAL_MS + 1), true)
    @Expect(frameIntervalIsAbsurd(UInt64(30000)), true)
}

@Test
func stampDescribesItselfForReceipts(): Unit {
    let runtime = MobileWidgetRuntime()
    runtime.setBody({=> emit(Still())})
    let _ = runtime.renderReportWithFrame(200.0, 200.0, FrameInfo(1000, 16))
    let _ = runtime.renderReportWithFrame(200.0, 200.0, FrameInfo(31000, 16))
    let text = runtime.lastFrameStamp().describe()
    @Expect(text.contains("clock=host"))
    @Expect(text.contains("defect=absurd_interval"))
    @Expect(text.contains("interval_ms=30000"))
    // A healthy frame says so instead of omitting the field, so a receipt reader need not guess.
    let clean = MobileWidgetRuntime()
    clean.setBody({=> emit(Still())})
    let _ = clean.renderReport(200.0, 200.0)
    @Expect(clean.lastFrameStamp().describe().contains("clock=synthesized"))
    @Expect(clean.lastFrameStamp().describe().contains("defect=none"))
}

@Test
func aRecoveredClockStopsReportingTheOldDefect(): Unit {
    // A defect describes one frame, not the host. If it stuck, every later frame would inherit a
    // fault that no longer exists and the receipt would never go green again.
    let runtime = MobileWidgetRuntime()
    runtime.setBody({=> emit(Still())})
    let _ = runtime.renderReportWithFrame(200.0, 200.0, FrameInfo(1000, 16))
    let _ = runtime.renderReportWithFrame(200.0, 200.0, FrameInfo(900, 16))
    @Expect(runtime.lastFrameStamp().defect.isSome())
    // The next frame is a normal 16 ms step from the adopted reference.
    let _ = runtime.renderReportWithFrame(200.0, 200.0, FrameInfo(916, 16))
    @Expect(runtime.lastFrameStamp().defect.isNone())
    @Expect(!runtime.lastClockRejected())
    @Expect(runtime.lastFrameStamp().intervalMs, UInt64(16))
}

@Test
func measuredAndDerivedViewsNeverDrift(): Unit {
    // `lastClockRejected()` exists only for callers that need a yes/no. It must be a view of the
    // structured marker, not a second calculation that can disagree with it.
    let runtime = MobileWidgetRuntime()
    runtime.setBody({=> emit(Still())})
    // First frame: no reference, so nothing is degenerate even though deltaMs is zero.
    let _ = runtime.renderReportWithFrame(200.0, 200.0, FrameInfo(0, 0))
    @Expect(runtime.lastClockRejected(), runtime.lastFrameStamp().rejected())
    let _ = runtime.renderReportWithFrame(200.0, 200.0, FrameInfo(16, 16))
    @Expect(runtime.lastClockRejected(), runtime.lastFrameStamp().rejected())
    let _ = runtime.renderReportWithFrame(200.0, 200.0, FrameInfo(16, 16))
    @Expect(runtime.lastClockRejected(), runtime.lastFrameStamp().rejected())
    @Expect(runtime.lastClockRejected())
    let _ = runtime.renderReportWithFrame(200.0, 200.0, FrameInfo(5, 16))
    @Expect(runtime.lastClockRejected(), runtime.lastFrameStamp().rejected())
    @Expect(runtime.lastClockRejected())
}
