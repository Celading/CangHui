package chui.core

import sdl.{FrameInfo, Rect, Size, UiEvent}

/*
 * P1/P2/P3 acceptance: the mobile runtime measures its own share of the frame, and says so honestly.
 *
 * The consumer's number — "present is 87% of the frame" — is only checkable if the framework's
 * share is reported separately on the same frames. These tests pin the split: what the framework
 * measured is a number, what only the host can see is `unverified`.
 *
 * Phase boundaries are asserted with `ManualFrameClock`, not with tolerances: a frame can be made
 * to take exactly 1 ms in `layout` without sleeping, so an assertion about a boundary is a fact.
 */

/** Advances the clock by a fixed amount each time it is read, making phases exact. */
private class SteppingClock <: FrameClock {
    private let stepNanos: Int64
    private var value: Int64 = 0

    init(stepNanos: Int64) {
        this.stepNanos = stepNanos
    }

    public func nowNanos(): Int64 {
        let current = value
        value += stepNanos
        current
    }
}

private class Bodyless <: Widget {
    init() {}

    public func measure(_: UiContext, available: Size): Size { available }

    public func layout(_: UiContext, _: Rect): Unit {}

    public func draw(_: UiContext): Unit {}

    public func handle(_: UiContext, _: UiEvent): Bool { false }
}

@Test
func mobileRuntimeMeasuresItsOwnPhases(): Unit {
    // Each clock read advances 1 ms, so every "after" sample is exactly 1 ms past its boundary.
    let runtime = MobileWidgetRuntime(clock: SteppingClock(1_000_000))
    runtime.setBody({=> emit(Bodyless())})
    let _ = runtime.renderReportWithFrame(300.0, 300.0, FrameInfo(0, 16))

    let receipt = runtime.perfReceipt()
    @Expect(receipt.frames, 1)
    // Five measured phases: build, layout, event, begin, tree. Each spans one clock read.
    @Expect(receipt.buildNanos, 1_000_000)
    @Expect(receipt.layoutNanos, 1_000_000)
    @Expect(receipt.eventNanos, 1_000_000)
    @Expect(receipt.beginNanos, 1_000_000)
    @Expect(receipt.treeNanos, 1_000_000)
}

@Test
func resolveIsNeverRecordedOnAMobileHost(): Unit {
    // A mobile host presents through Metal/UIKit with no supersampled resolve stage. Reporting a
    // nonzero resolve here would be inventing a stage that does not run.
    let runtime = MobileWidgetRuntime(clock: SteppingClock(9_000_000))
    runtime.setBody({=> emit(Bodyless())})
    for (i in 0..5) {
        let _ = runtime.renderReport(200.0, 200.0)
    }
    @Expect(runtime.perfReceipt().frames, 5)
    @Expect(runtime.perfReceipt().resolveNanos, Int64(0))
    @Expect(runtime.measuredFrameCount(), 5)
}

@Test
func totalIsTheSumOfMeasuredPhasesAndGrowsWithFrames(): Unit {
    let runtime = MobileWidgetRuntime(clock: SteppingClock(500_000))
    runtime.setBody({=> emit(Bodyless())})
    let _ = runtime.renderReport(200.0, 200.0)
    let one = runtime.perfReceipt()
    let sumOne = one.buildNanos + one.layoutNanos + one.eventNanos + one.beginNanos +
        one.treeNanos + one.resolveNanos
    @Expect(one.totalNanos, sumOne)

    let _ = runtime.renderReport(200.0, 200.0)
    let two = runtime.perfReceipt()
    @Expect(two.frames, 2)
    // Accumulation, not replacement: the window keeps growing until the host resets it.
    @Expect(two.totalNanos > one.totalNanos)
    @Expect(two.buildNanos > one.buildNanos)
}

@Test
func hostPhasesStayUnverifiedAndAreNeverZero(): Unit {
    // The whole point of the receipt: the framework cannot see the drawable, the upload or the
    // command buffer. `unverified` is an admission; `0` would be a false measurement.
    let runtime = MobileWidgetRuntime(clock: ManualFrameClock())
    runtime.setBody({=> emit(Bodyless())})
    let _ = runtime.renderReport(200.0, 200.0)
    let text = runtime.perfReceipt().describe()
    @Expect(text.contains("protocol=canghui.perf.framework.v1"))
    @Expect(text.contains("host_parse=unverified"))
    @Expect(text.contains("host_raster=unverified"))
    @Expect(text.contains("host_upload=unverified"))
    @Expect(text.contains("host_present_wait=unverified"))
    @Expect(text.contains("host_present_complete=unverified"))
    @Expect(text.contains("presented=unverified"))
    // No host field may be spelled as a zero measurement.
    @Expect(!text.contains("presented=0"))
    @Expect(!text.contains("host_upload=0"))
}

@Test
func renderReportSuccessNeverImpliesPresented(): Unit {
    // The single most important negative: a successful report is not a presented frame.
    let runtime = MobileWidgetRuntime(clock: ManualFrameClock())
    runtime.setBody({=> emit(Bodyless())})
    let report = runtime.renderReport(200.0, 200.0)
    @Expect(report.contains("\"ok\":true"))
    // A successful report is not a presented frame.
    @Expect(runtime.perfReceipt().describe().contains("presented=unverified"))
}

@Test
func emptyWindowNeverDividesByZero(): Unit {
    let runtime = MobileWidgetRuntime(clock: ManualFrameClock())
    runtime.setBody({=> emit(Bodyless())})
    // No frame rendered yet: a receipt of nothing is not a baseline.
    let receipt = runtime.perfReceipt()
    @Expect(!receipt.hasFrames())
    @Expect(receipt.frames, 0)
    @Expect(receipt.totalNanos, Int64(0))
    @Expect(receipt.describe().contains("frames=0"))
}

@Test
func resetClearsTheWindowWithoutTouchingRendering(): Unit {
    let runtime = MobileWidgetRuntime(clock: SteppingClock(1_000_000))
    runtime.setBody({=> emit(Bodyless())})
    let _ = runtime.renderReport(200.0, 200.0)
    @Expect(runtime.perfReceipt().frames, 1)
    runtime.resetFramePhases()
    @Expect(runtime.perfReceipt().frames, 0)
    @Expect(runtime.perfReceipt().totalNanos, Int64(0))
    // Rendering still works after a reset: the counter is not the frame pipeline.
    let report = runtime.renderReport(200.0, 200.0)
    @Expect(report.contains("\"ok\":true"))
    @Expect(runtime.perfReceipt().frames, 1)
}

@Test
func measuredWorkIsAttributedToThePhaseThatDidIt(): Unit {
    // A frame handler that burns clock time must land in `event`, not in `build` or `tree`.
    // Without this, a slow callback would be blamed on the renderer.
    let clock = ManualFrameClock()
    let runtime = MobileWidgetRuntime(clock: clock)
    let burner = SlowFrameHandler(clock, 7_000_000)
    runtime.setBody({=> emit(burner)})
    let _ = runtime.renderReport(200.0, 200.0)
    let receipt = runtime.perfReceipt()
    @Expect(receipt.eventNanos >= 7_000_000)
    // Fabricating a slow callback must not inflate the phases that did no work.
    @Expect(receipt.resolveNanos, Int64(0))
}

private class SlowFrameHandler <: Widget {
    private let clock: ManualFrameClock
    private let burnNanos: Int64

    init(clock: ManualFrameClock, burnNanos: Int64) {
        this.clock = clock
        this.burnNanos = burnNanos
    }

    public func measure(_: UiContext, available: Size): Size { available }

    public func layout(_: UiContext, _: Rect): Unit {}

    public func draw(_: UiContext): Unit {}

    public func handle(_: UiContext, event: UiEvent): Bool {
        match (event) {
            case UiEvent.Frame(_) =>
                clock.advance(burnNanos)
                true
            case _ => false
        }
    }
}
