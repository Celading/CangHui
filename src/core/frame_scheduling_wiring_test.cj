package chui.core

import sdl.{Color, FrameInfo, Rect, Size, UiEvent}

@Test
func stateWriteMakesNextFrameNeededAfterIdleRender(): Unit {
    let runtime = MobileWidgetRuntime()
    let count = State<Int64>(0)
    runtime.setBody({=>
        VStack {
            Label("count ${count.value}")
        }
    })
    let _ = runtime.renderReport(200.0, 200.0)
    @Expect(!runtime.needsFrameAt(UInt64(16)))
    count.value += 1
    // A state write with no animation is still a reason to draw.
    @Expect(runtime.needsFrameAt(UInt64(16)))
    @Expect(runtime.pendingFrameReasons(UInt64(16)).contains("state_write"))
    let next = runtime.renderReport(200.0, 200.0)
    @Expect(next.contains("count 1"))
    @Expect(!runtime.needsFrameAt(UInt64(32)))
}

@Test
func inputEventAsksForOneFrameAndConsumesItOnRender(): Unit {
    let runtime = MobileWidgetRuntime()
    let count = State<Int64>(0)
    runtime.setBody({=>
        VStack {
            Button("加一", {=> count.value += 1}).key("increment")
        }.padding(10.vp)
    })
    let _ = runtime.renderReport(300.0, 300.0)
    @Expect(runtime.pointerDown(40.0, 30.0))
    @Expect(runtime.pointerUp(40.0, 30.0))
    @Expect(runtime.needsFrameAt(UInt64(16)))
    let _ = runtime.renderReport(300.0, 300.0)
    @Expect(count.value, 1)
    // The tap started an ink ripple (InputFeedback), so frames stay alive while it settles.
    @Expect(runtime.needsFrameAt(UInt64(32)))
    var settled = false
    var ticks = 0
    while (ticks < 40) {
        let _ = runtime.renderReport(300.0, 300.0)
        ticks += 1
        if (!runtime.needsFrameAt(UInt64(32))) { settled = true; break }
    }
    @Expect(settled)
}

@Test
func surfaceGenerationChangeIsADirtySignal(): Unit {
    let runtime = MobileWidgetRuntime()
    runtime.setBody({=> Label("body")})
    let _ = runtime.renderReport(200.0, 200.0)
    @Expect(!runtime.needsFrameAt(UInt64(16)))
    runtime.setSurfaceGeneration(1)
    @Expect(runtime.needsFrameAt(UInt64(16)))
    @Expect(runtime.pendingFrameReasons(UInt64(16)).contains("surface_change"))
    let _ = runtime.renderReport(200.0, 200.0)
    @Expect(!runtime.needsFrameAt(UInt64(32)))
}

@Test
func setBodyInvalidatesTheNextFrame(): Unit {
    let runtime = MobileWidgetRuntime()
    runtime.setBody({=> Label("one")})
    let _ = runtime.renderReport(200.0, 200.0)
    @Expect(!runtime.needsFrameAt(UInt64(16)))
    runtime.setBody({=> Label("two")})
    @Expect(runtime.needsFrameAt(UInt64(16)))
    let report = runtime.renderReport(200.0, 200.0)
    @Expect(report.contains("two"))
    @Expect(!runtime.needsFrameAt(UInt64(32)))
}

@Test
func pendingReasonsReportScheduledDeadlineWithoutConsuming(): Unit {
    let runtime = MobileWidgetRuntime()
    runtime.setBody({=> Label("body")})
    let _ = runtime.renderReport(200.0, 200.0)
    // requestFrameAfter is only reachable from inside the tree; simulate via a probe widget.
    let scheduler = DeadlineProbe()
    let runtime2 = MobileWidgetRuntime()
    runtime2.setBody({=> emit(scheduler)})
    let _ = runtime2.renderReport(200.0, 200.0)
    @Expect(!runtime2.needsFrameAt(UInt64(16)))
    @Expect(runtime2.nextFrameDelayMs(UInt64(16)).isSome())
    @Expect(runtime2.nextFrameDelayMs(UInt64(16)).getOrThrow() > UInt64(0))
    // Asking twice does not clear the deadline.
    @Expect(runtime2.nextFrameDelayMs(UInt64(16)).isSome())
}

private class DeadlineProbe <: Widget {
    private var scheduled = false
    private var started = false
    init() {}
    public func measure(_: UiContext, available: Size): Size { available }
    public func layout(_: UiContext, _: Rect): Unit {}
    public func draw(ctx: UiContext): Unit {
        if (!scheduled) {
            scheduled = true
            ctx.requestFrameAfter(UInt64(100))
        }
    }
    public func handle(_: UiContext, _: UiEvent): Bool { false }
}
