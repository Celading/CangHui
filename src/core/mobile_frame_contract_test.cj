package chui.core

import sdl.{FrameInfo, Rect, Size, UiEvent}

/*
 * F1/F2/F3 acceptance: the mobile runtime now runs the same frame contract as the desktop loop.
 *
 * The gaps these cover were proven red on `e5d0dee` (see `mobile_frame_baseline_test.cj` and the
 * packet receipt). `renderReport` built, laid out and drew, but never dispatched `UiEvent.Frame`,
 * so a `FrameHandler` in the tree never ran on a mobile host — there is no event loop to dispatch
 * one — and `BenchAccumulator`'s `requestClose()` had no consumer at all.
 */

/** Counts the Frame events it receives and records the clock it was given. */
private class FrameWitness <: Widget {
    var frames: Int64 = 0
    var lastElapsed: UInt64 = 0
    var lastDelta: UInt64 = 0

    init() {}

    public func measure(_: UiContext, available: Size): Size { available }

    public func layout(_: UiContext, _: Rect): Unit {}

    public func draw(_: UiContext): Unit {}

    public func handle(ctx: UiContext, event: UiEvent): Bool {
        match (event) {
            case UiEvent.Frame(info) =>
                frames += 1
                lastElapsed = info.elapsedMs
                lastDelta = info.deltaMs
                true
            case _ => false
        }
    }
}

@Test
func mobileRenderReportDispatchesExactlyOneFrame(): Unit {
    let runtime = MobileWidgetRuntime()
    let witness = FrameWitness()
    runtime.setBody({=> emit(witness)})
    let _ = runtime.renderReport(300.0, 300.0)
    @Expect(witness.frames, 1)
    // Exactly one per render: a second dispatch would double-advance every animation.
    let _ = runtime.renderReport(300.0, 300.0)
    @Expect(witness.frames, 2)
}

@Test
func mobileHostFrameReachesTheTreeVerbatim(): Unit {
    // The host owns real time. A 30 fps cadence must arrive as 33 ms, not as the 16 ms guess.
    let runtime = MobileWidgetRuntime()
    let witness = FrameWitness()
    runtime.setBody({=> emit(witness)})
    let _ = runtime.renderReportWithFrame(300.0, 300.0, FrameInfo(1000, 33))
    @Expect(witness.lastElapsed, 1000)
    @Expect(witness.lastDelta, 33)
    let _ = runtime.renderReportWithFrame(300.0, 300.0, FrameInfo(1033, 33))
    @Expect(witness.lastElapsed, 1033)
    // The internal compatibility clock did not add anything on top of the host's stamp.
    @Expect(!runtime.lastClockRejected())
}

@Test
func mobileHostClockRegressionIsReportedNotAbsorbed(): Unit {
    let runtime = MobileWidgetRuntime()
    let witness = FrameWitness()
    runtime.setBody({=> emit(witness)})
    let _ = runtime.renderReportWithFrame(300.0, 300.0, FrameInfo(1000, 16))
    @Expect(!runtime.lastClockRejected())
    // Backwards: the delta cannot mean anything, so it is flagged.
    let _ = runtime.renderReportWithFrame(300.0, 300.0, FrameInfo(900, 16))
    @Expect(runtime.lastClockRejected())
    @Expect(witness.lastElapsed, 900)
    // Frozen: a zero-length interval reads as an infinitely fast gesture to velocity code.
    let _ = runtime.renderReportWithFrame(300.0, 300.0, FrameInfo(900, 0))
    @Expect(runtime.lastClockRejected())
}

@Test
func mobileCloseRequestIsObservableOnce(): Unit {
    let runtime = MobileWidgetRuntime()
    let closer = CloseOnce()
    runtime.setBody({=> emit(closer)})
    let _ = runtime.renderReport(300.0, 300.0)
    @Expect(runtime.closeRequested())
    // Reading consumes it: a host polls once per frame, then stops the display link.
    @Expect(runtime.consumeCloseRequest())
    @Expect(!runtime.closeRequested())
    @Expect(!runtime.consumeCloseRequest())
}

@Test
func mobileSelfTerminatingDriverStopsThroughTheCloseRequest(): Unit {
    // The end-to-end shape: a driver advances on Frame and asks to close when its budget is met.
    // Before this packet the loop below ran its full render budget and reported nothing.
    let runtime = MobileWidgetRuntime()
    let ticks = Counter()
    let driver = Driver({=> ticks.bump()}, 3)
    runtime.setBody({=> emit(driver)})
    var renders: Int64 = 0
    while (renders < 6) {
        let _ = runtime.renderReport(200.0, 200.0)
        renders += 1
        if (runtime.consumeCloseRequest()) { break }
    }
    @Expect(ticks.value, 3)
    @Expect(renders, 3)
}

/** Requests close once, from inside the Frame handler, like BenchAccumulator does. */
private class CloseOnce <: Widget {
    private var done = false

    init() {}

    public func measure(_: UiContext, available: Size): Size { available }

    public func layout(_: UiContext, _: Rect): Unit {}

    public func draw(_: UiContext): Unit {}

    public func handle(ctx: UiContext, event: UiEvent): Bool {
        match (event) {
            case UiEvent.Frame(_) =>
                if (!done) {
                    done = true
                    ctx.requestClose()
                }
                true
            case _ => false
        }
    }
}

/** Counts frames and asks to close after a budget, the smallest self-terminating benchmark. */
private class Driver <: Widget {
    private let onFrame: () -> Unit
    private let stopAfter: Int64
    private var seen: Int64 = 0

    init(onFrame: () -> Unit, stopAfter: Int64) {
        this.onFrame = onFrame
        this.stopAfter = stopAfter
    }

    public func measure(_: UiContext, available: Size): Size { available }

    public func layout(_: UiContext, _: Rect): Unit {}

    public func draw(_: UiContext): Unit {}

    public func handle(ctx: UiContext, event: UiEvent): Bool {
        match (event) {
            case UiEvent.Frame(_) =>
                seen += 1
                onFrame()
                if (seen >= stopAfter) { ctx.requestClose() }
                true
            case _ => false
        }
    }
}

/** Mutable counter a closure can bump without capturing a local variable. */
private class Counter {
    var value: Int64 = 0

    init() {}

    func bump(): Unit { value += 1 }
}
