package chui.core

import sdl.{Color, FrameInfo, Rect, Size, UiEvent}

/*
 * Scheduling and re-entrancy acceptance for the mobile frame boundary.
 *
 * Two failures this pins:
 *   - a mobile host could only ask whether a frame was wanted by clearing the demand mask, so
 *     a skipped tick silently lost the request; and
 *   - overlays, Ink ripples and pointer coordinates were never reached by the mobile frame body,
 *     so a dialog or ripple drawn on a phone was invisible and untouchable.
 */

private class ScheduleFrameHandler <: Widget {
    private let requestOnFrame: Bool
    var frames: Int64 = 0

    init(requestOnFrame: Bool) { this.requestOnFrame = requestOnFrame }

    public func measure(_: UiContext, available: Size): Size { available }
    public func layout(_: UiContext, _: Rect): Unit {}
    public func draw(_: UiContext): Unit {}
    public func handle(ctx: UiContext, event: UiEvent): Bool {
        match (event) {
            case UiEvent.Frame(_) =>
                frames += 1
                if (requestOnFrame) { ctx.requestFrame(FrameDemand.FrameHandler) }
                true
            case _ => false
        }
    }
}

private class OverlayHostProbe <: Widget {
    let onEvent: () -> Unit
    var receivedEvents: Int64 = 0

    init(onEvent: () -> Unit) { this.onEvent = onEvent }

    public func measure(_: UiContext, available: Size): Size { available }
    public func layout(_: UiContext, _: Rect): Unit {}
    public func draw(ctx: UiContext): Unit {
        ctx.renderer.fill(Rect(0.0, 0.0, 40.0, 20.0), Color.rgb(10, 20, 30))
        ctx.setOverlay(Overlay(
            handleEvent: {_, event =>
                match (event) {
                    case UiEvent.MouseDown(_, _, _) => onEvent(); true
                    case _ => false
                }
            },
            render: {c => c.renderer.fill(Rect(100.0, 100.0, 50.0, 50.0), Color.rgb(250, 250, 250))},
            owner: "probe-overlay"))
    }
    public func handle(_: UiContext, event: UiEvent): Bool {
        match (event) {
            case UiEvent.MouseDown(_, _, _) => receivedEvents += 1; true
            case _ => false
        }
    }
}

private class DrawInkProbe <: Widget {
    private var started = false
    init() {}
    public func measure(_: UiContext, available: Size): Size { available }
    public func layout(_: UiContext, _: Rect): Unit {}
    public func draw(ctx: UiContext): Unit {
        if (!started) {
            started = true
            ctx.startInkRipple("probe-ink", Rect(10.0, 10.0, 60.0, 30.0), 40.0, 25.0)
        }
    }
    public func handle(_: UiContext, _: UiEvent): Bool { false }
}

@Test
func pendingFrameQueryIsNonConsuming(): Unit {
    let ctx = testContext()
    @Expect(!ctx.frameRequestPending())
    @Expect(ctx.nextFrameDelayMs(UInt64(0)).isNone())
    ctx.requestFrame(FrameDemand.Animation)
    // Reading twice must not clear the request: a host may poll before it renders.
    @Expect(ctx.frameRequestPending())
    @Expect(ctx.frameRequestPending())
    @Expect(ctx.frameNeededAt(UInt64(0)))
    @Expect(ctx.nextFrameDelayMs(UInt64(0)).getOrThrow(), UInt64(0))
    // The demand mask is still intact for the receipt path.
    let mask = ctx.frameDemandMask()
    @Expect((mask & FrameDemand.Animation.value()) != 0)
}

@Test
func scheduledFrameIsNeededOnlyWhenDue(): Unit {
    let ctx = testContext()
    ctx.frame = FrameInfo(UInt64(100), UInt64(16))
    ctx.requestFrameAfter(UInt64(50))
    @Expect(!ctx.frameRequestPending())
    @Expect(!ctx.frameNeededAt(UInt64(120)))
    @Expect(ctx.nextFrameDelayMs(UInt64(120)).getOrThrow(), UInt64(30))
    @Expect((ctx.frameDemandMask() & FrameDemand.ScheduledFrame.value()) != 0)
    @Expect(ctx.frameNeededAt(UInt64(150)))
    @Expect(ctx.nextFrameDelayMs(UInt64(150)).getOrThrow(), UInt64(0))
}

@Test
func mobileNeedsFrameDemandsFirstFrameThenOnlyRequestedFrames(): Unit {
    let runtime = MobileWidgetRuntime()
    let handler = ScheduleFrameHandler(false)
    runtime.setBody({=> emit(handler)})
    @Expect(runtime.needsFrameAt(UInt64(0)))
    let _ = runtime.renderReport(200.0, 200.0)
    // The frame ran and asked nothing: the next display tick can be skipped.
    @Expect(!runtime.needsFrameAt(UInt64(16)))
    @Expect(!runtime.frameRequestPending())
}

@Test
func mobileFrameRequestSurvivesSkippedTicksUntilConsumedByRender(): Unit {
    let runtime = MobileWidgetRuntime()
    let handler = ScheduleFrameHandler(true)
    runtime.setBody({=> emit(handler)})
    let _ = runtime.renderReport(200.0, 200.0)
    // The Frame handler asked for another frame; polling must not consume it.
    @Expect(runtime.needsFrameAt(UInt64(16)))
    @Expect(runtime.needsFrameAt(UInt64(16)))
    @Expect(runtime.frameRequestPending())
    let mask = runtime.takeFrameDemandMask()
    @Expect((mask & FrameDemand.FrameHandler.value()) != 0)
    // A host may read the demand mask and still find the request pending.
    @Expect(runtime.frameRequestPending())
    let _ = runtime.renderReport(200.0, 200.0)
    // The rendered frame consumed the old request; this frame asked again.
    @Expect(runtime.frameRequestPending())
}

@Test
func mobileRenderDrawsAndRoutesOverlayBeforeTree(): Unit {
    let runtime = MobileWidgetRuntime()
    let opened = State<Int64>(0)
    let probe = OverlayHostProbe({=> opened.value += 1})
    runtime.setBody({=> emit(probe)})
    let report = runtime.renderReport(300.0, 300.0)
    // The overlay rectangle registered during draw must be in the recorded scene.
    @Expect(report.contains("\"x\":100"))
    @Expect(probe.receivedEvents, 0)
    // A pointer press goes to the overlay and never to the tree underneath.
    @Expect(runtime.pointerDown(120.0, 120.0))
    @Expect(opened.value, 1)
    @Expect(probe.receivedEvents, 0)
}

@Test
func mobileRenderPaintsInkRippleAboveTree(): Unit {
    let runtime = MobileWidgetRuntime()
    runtime.setBody({=> emit(DrawInkProbe())})
    let report = runtime.renderReport(300.0, 300.0)
    @Expect(report.contains("paint.ripple"))
}

@Test
func schedulingDiagnosticsAreOptInBoundedAndHonest(): Unit {
    let runtime = MobileWidgetRuntime()
    runtime.setBody({=> emit(ScheduleFrameHandler(false))})
    let _ = runtime.renderReport(200.0, 200.0)
    @Expect(!runtime.schedulingDiagnosticsEnabled())
    @Expect(runtime.schedulingDiagnosticsCount(), Int64(0))
    runtime.enableSchedulingDiagnostics(maxEntries: 2)
    @Expect(runtime.schedulingDiagnosticsEnabled())
    for (i in 0..4) {
        runtime.recordFrameSchedule(FrameScheduleOutcome.Rendered, UInt64(i), frameId: UInt64(i),
            demandMask: FrameDemand.Animation.value())
    }
    @Expect(runtime.schedulingDiagnosticsCount(), Int64(2))
    @Expect(runtime.schedulingDiagnosticsDropped(), Int64(2))
    let entries = runtime.schedulingDiagnosticsSnapshot()
    @Expect(entries[0].elapsedMs, UInt64(2))
    // No presented source means no presented number: unverified, not zero.
    @Expect(entries[0].presentedCount.isNone())
    @Expect(entries[0].presentedSource == PresentedCountSource.Unverified)
    let line = entries[0].describe()
    @Expect(line.contains("protocol=canghui.frame.schedule.v1"))
    @Expect(line.contains("outcome=rendered"))
    @Expect(line.contains("presented=unverified"))
    @Expect(line.contains("presented_source=unverified"))
    @Expect(line.contains("demand=animation"))
    // A count with a stated source is carried through.
    runtime.clearSchedulingDiagnostics()
    runtime.recordFrameSchedule(FrameScheduleOutcome.Rendered, UInt64(9), frameId: UInt64(1),
        presentedCount: Some(Int64(17)), presentedSource: PresentedCountSource.HostPresented)
    let withCount = runtime.schedulingDiagnosticsSnapshot()[0]
    @Expect(withCount.presentedCount.getOrThrow(), Int64(17))
    @Expect(withCount.describe().contains("presented=17"))
    @Expect(withCount.describe().contains("presented_source=host_presented"))
    runtime.disableSchedulingDiagnostics()
    @Expect(!runtime.schedulingDiagnosticsEnabled())
    @Expect(runtime.schedulingDiagnosticsCount(), Int64(0))
}

@Test
func coreRequestSitesStateTheirRealReason(): Unit {
    let runtime = MobileWidgetRuntime()
    let handler = ScheduleFrameHandler(true)
    runtime.setBody({=> emit(handler)})
    let _ = runtime.renderReport(200.0, 200.0)
    let mask = runtime.takeFrameDemandMask()
    // A FrameHandler that keeps alive must report frame_handler, not unspecified.
    @Expect((mask & FrameDemand.FrameHandler.value()) != 0)
    @Expect((mask & FrameDemand.Unspecified.value()) == 0)
    // Input feedback via ink ripple states its reason too.
    let runtime2 = MobileWidgetRuntime()
    let ripple = DrawInkProbe()
    runtime2.setBody({=> emit(ripple)})
    let _ = runtime2.renderReport(200.0, 200.0)
    let mask2 = runtime2.takeFrameDemandMask()
    @Expect((mask2 & FrameDemand.InputFeedback.value()) != 0)
    @Expect((mask2 & FrameDemand.Unspecified.value()) == 0)
}
