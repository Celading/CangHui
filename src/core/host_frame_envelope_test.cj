package chui.core

import std.collection.ArrayList
import sdl.{FrameInfo, Rect, Size, UiEvent}

/*
 * E1–E4 acceptance: a frame has an identity, and the host's presentation outcome is a separate,
 * explicitly-unknownable fact.
 *
 * The gaps these cover were proven red at HEAD (see the packet receipt and `baseline-red.log`):
 * the frame stamp was time-only, so two frames from two surfaces were indistinguishable; and the
 * only presentation signal was the literal string `unverified` with no structure behind it.
 */

private class Still <: Widget {
    init() {}

    public func measure(_: UiContext, available: Size): Size { available }

    public func layout(_: UiContext, _: Rect): Unit {}

    public func draw(_: UiContext): Unit {}

    public func handle(_: UiContext, _: UiEvent): Bool { false }
}

@Test
func everyFrameCarriesAnIdentity(): Unit {
    let runtime = MobileWidgetRuntime()
    runtime.setBody({=> emit(Still())})
    @Expect(runtime.lastFrameIdentity().frameId, UInt64(0))
    let _ = runtime.renderReport(200.0, 200.0)
    @Expect(runtime.lastFrameIdentity().frameId, UInt64(1))
    let _ = runtime.renderReport(200.0, 200.0)
    @Expect(runtime.lastFrameIdentity().frameId, UInt64(2))
}

@Test
func bothEntriesStampAnIdentity(): Unit {
    // A compatibility frame must be identifiable too, or a receipt cannot correlate the frames
    // that fell back to the synthetic cadence with those that did not.
    let runtime = MobileWidgetRuntime()
    runtime.setBody({=> emit(Still())})
    let _ = runtime.renderReportWithFrame(200.0, 200.0, FrameInfo(1000, 16))
    @Expect(runtime.lastFrameIdentity().frameId, UInt64(1))
    let _ = runtime.renderReport(200.0, 200.0)
    @Expect(runtime.lastFrameIdentity().frameId, UInt64(2))
}

@Test
func frameIdDoesNotResetWhenTheSurfaceChanges(): Unit {
    // The failure this exists for: resetting the counter makes "frame 5" occur once per surface,
    // and every historical receipt citing frame 5 becomes ambiguous.
    let runtime = MobileWidgetRuntime()
    runtime.setBody({=> emit(Still())})
    let _ = runtime.renderReport(200.0, 200.0)
    let _ = runtime.renderReport(200.0, 200.0)
    runtime.setSurfaceGeneration(7)
    let _ = runtime.renderReport(200.0, 200.0)
    @Expect(runtime.lastFrameIdentity().frameId, UInt64(3))
    @Expect(runtime.lastFrameIdentity().surfaceGeneration, UInt64(7))
}

@Test
func unknownRefreshRateIsNeverZero(): Unit {
    // 0 Hz is not "unknown", it is an impossible rate that reads as a frozen screen.
    let runtime = MobileWidgetRuntime()
    runtime.setBody({=> emit(Still())})
    let _ = runtime.renderReport(200.0, 200.0)
    let envelope = runtime.lastFrameEnvelope().getOrThrow()
    @Expect(envelope.refreshRate.isNone())
    @Expect(envelope.refreshRateLabel(), "unverified")
    runtime.setRefreshRate(120)
    let _ = runtime.renderReport(200.0, 200.0)
    @Expect(runtime.lastFrameEnvelope().getOrThrow().refreshRateLabel(), "120hz")
    runtime.clearRefreshRate()
    let _ = runtime.renderReport(200.0, 200.0)
    @Expect(runtime.lastFrameEnvelope().getOrThrow().refreshRate.isNone())
}

@Test
func envelopeEmbedsTheClockStampInsteadOfRecomputing(): Unit {
    // Two structures deriving the interval separately is exactly the divergence the clock packet
    // fixed. The envelope must carry the stamp verbatim.
    let runtime = MobileWidgetRuntime()
    runtime.setBody({=> emit(Still())})
    let _ = runtime.renderReportWithFrame(200.0, 200.0, FrameInfo(1000, 16))
    let _ = runtime.renderReportWithFrame(200.0, 200.0, FrameInfo(31000, 16))
    let stamp = runtime.lastFrameStamp()
    let envelope = runtime.lastFrameEnvelope().getOrThrow()
    @Expect(envelope.stamp.intervalMs, stamp.intervalMs)
    @Expect(envelope.stamp.defect.getOrThrow(), FrameClockDefect.AbsurdInterval)
}

@Test
func successfulRenderIsNotAPresentedFrame(): Unit {
    // The single most important negative: `renderReport` returning ok says nothing about whether
    // the host showed anything.
    let runtime = MobileWidgetRuntime()
    runtime.setBody({=> emit(Still())})
    let report = runtime.renderReport(200.0, 200.0)
    @Expect(report.contains("\"ok\":true"))
    let receipt = runtime.lastPresentationReceipt()
    @Expect(!receipt.presented())
    // Unknown, not false: "the host never reported" and "the host reported no" are different
    // facts, and a `Bool` collapsed them into the same one.
    @Expect(receipt.completed.isNone())
    @Expect(receipt.submitted.isNone())
    @Expect(receipt.drawableAcquired.isNone())
    @Expect(receipt.commandStatus == PresentCommandStatus.Unknown)
    @Expect(receipt.describe().contains("presentation=no"))
    @Expect(receipt.describe().contains("command_status=unknown"))
    @Expect(receipt.describe().contains("completed=unknown"))
}

@Test
func onlyAPositiveHostReportCountsAsPresented(): Unit {
    let identity = FrameIdentity(9, 2)
    let verified = HostPresentationReceipt(
        identity,
        submitted: Some(true),
        drawableAcquired: Some(true),
        commandStatus: PresentCommandStatus.Completed,
        completed: Some(true),
        completionTimestamp: Some(UInt64(1234)),
        failure: None)
    @Expect(verified.presented())
    @Expect(verified.describe().contains("presentation=yes"))
    // Completed but the command buffer failed: not presented.
    let contradiction = HostPresentationReceipt(
        identity,
        submitted: Some(true),
        drawableAcquired: Some(true),
        commandStatus: PresentCommandStatus.Failed,
        completed: Some(true),
        completionTimestamp: None,
        failure: Some(PresentFailure.CommandBufferRejected))
    @Expect(!contradiction.presented())
    @Expect(contradiction.describe().contains("failure=command_buffer_rejected"))
}

@Test
func unverifiedReceiptInventsNothing(): Unit {
    let receipt = HostPresentationReceipt.unverified(FrameIdentity(3, 1))
    @Expect(!receipt.presented())
    @Expect(receipt.completionTimestamp.isNone())
    @Expect(receipt.failure.isNone())
    // Not even `completed` may be guessed: substituting true lets a host without telemetry claim
    // it presented, and substituting false makes an absent report read as a reported failure.
    @Expect(receipt.completed.isNone())
    @Expect(receipt.submitted.isNone())
}

@Test
func staleSurfaceFramesAreRefused(): Unit {
    let gate = HostFrameGate(surfaceGeneration: 4)
    @Expect(gate.admit(4).isNone())
    gate.setSurfaceGeneration(5)
    let rejection = gate.admit(4)
    @Expect(rejection.isSome())
    @Expect(rejection.getOrThrow() == FrameRejection.StaleSurface)
    @Expect(frameRejectionName(rejection.getOrThrow()), "stale_surface")
    // The current generation is admitted.
    @Expect(gate.admit(5).isNone())
}

@Test
func envelopeReportsDrawableInPixelsNotPoints(): Unit {
    let runtime = MobileWidgetRuntime()
    runtime.setBody({=> emit(Still())})
    let _ = runtime.renderReport(400.0, 300.0)
    let envelope = runtime.lastFrameEnvelope().getOrThrow()
    @Expect(envelope.viewport == FrameExtent(400.0, 300.0))
    // displayScale defaults to 1.0 on the headless runtime, so drawable matches the viewport.
    @Expect(envelope.displayScale, 1.0)
    @Expect(envelope.drawable == FrameExtent(400.0, 300.0))
}

@Test
func identityDescribesItselfForReceipts(): Unit {
    let text = FrameIdentity(12, 3).describe()
    @Expect(text.contains("frame_id=12"))
    @Expect(text.contains("surface_generation=3"))
}

@Test
func frameIdsStayDistinctAcrossSurfaces(): Unit {
    // Three surfaces in a row: the ids must still be a single increasing sequence, so a receipt
    // can order frames that arrived in different surface lifetimes.
    let runtime = MobileWidgetRuntime()
    runtime.setBody({=> emit(Still())})
    var seen = ArrayList<UInt64>()
    for (gen in 0..3) {
        runtime.setSurfaceGeneration(UInt64(gen))
        let _ = runtime.renderReport(200.0, 200.0)
        seen.add(runtime.lastFrameIdentity().frameId)
    }
    @Expect(seen.size, 3)
    @Expect(seen[0], UInt64(1))
    @Expect(seen[1], UInt64(2))
    @Expect(seen[2], UInt64(3))
    @Expect(seen[0] != seen[1] && seen[1] != seen[2])
}
