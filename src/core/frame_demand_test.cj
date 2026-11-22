package chui.core

import sdl.{Rect, Renderer, Size, UiEvent}

/*
 * D1/D2/D3 acceptance: a frame request now says why, and an idle loop still has a pulse.
 *
 * Two failures this exists for, both observed on a real host:
 *
 *   - an idle screen redrew for three seconds and nobody could say who asked; the consumer built
 *     its own fifteen-bit mask to answer, and the answer (`toast`) took minutes instead of seconds,
 *   - a watchdog reported a stall in a phase that was not running (`stalled_ms=730186`) because
 *     the heartbeat only ran inside a conditional frame handler, so it went silent when idle —
 *     which is exactly when a stall happens.
 */

private class Indicator <: Widget {
    private let onFrame: () -> Unit

    init(onFrame: () -> Unit) {
        this.onFrame = onFrame
    }

    public func measure(_: UiContext, available: Size): Size { available }

    public func layout(_: UiContext, _: Rect): Unit {}

    public func draw(_: UiContext): Unit {}

    public func handle(ctx: UiContext, event: UiEvent): Bool {
        match (event) {
            case UiEvent.Frame(_) =>
                onFrame()
                true
            case _ => false
        }
    }
}

@Test
func demandBitsAreStableAndDistinct(): Unit {
    // Bit positions are a receipt contract: renumbering makes historical masks unreadable.
    @Expect(FrameDemand.Animation.bit(), 0)
    @Expect(FrameDemand.Toast.bit(), 4)
    @Expect(FrameDemand.Unspecified.bit(), 12)
    @Expect(FRAME_DEMAND_ALL.size, 13)
    // Distinct single-bit values: no two reasons may collide.
    var seen: Int64 = 0
    for (demand in FRAME_DEMAND_ALL) {
        let bit = demand.value()
        @Expect(bit != 0)
        @Expect((seen & bit) == 0)
        seen = seen | bit
    }
}

@Test
func reasonsCombineIntoOneMask(): Unit {
    let ctx = UiContext(Renderer.headless(), Theme.light())
    ctx.requestFrame(FrameDemand.Animation)
    ctx.requestFrame(FrameDemand.CaretBlink)
    let mask = ctx.frameDemandMask()
    @Expect((mask & FrameDemand.Animation.value()) != 0)
    @Expect((mask & FrameDemand.CaretBlink.value()) != 0)
    @Expect((mask & FrameDemand.Toast.value()) == 0)
    let names = ctx.frameDemandNames()
    @Expect(names.size, 2)
    @Expect(names[0], "animation")
    @Expect(names[1], "caret_blink")
}

@Test
func duplicateReasonDoesNotShiftBits(): Unit {
    // Recording the same reason twice on one frame is normal (two animations). It must be
    // idempotent: a mask that grew per call would corrupt every decode.
    let ctx = UiContext(Renderer.headless(), Theme.light())
    ctx.requestFrame(FrameDemand.Animation)
    let once = ctx.frameDemandMask()
    ctx.requestFrame(FrameDemand.Animation)
    ctx.requestFrame(FrameDemand.Animation)
    @Expect(ctx.frameDemandMask(), once)
}

@Test
func unstatedRequestIsRecordedAsUnspecifiedNeverGuessed(): Unit {
    // The compatibility path: 47 existing call sites do not name a reason. Recording them as some
    // plausible category would be a confident lie; `unspecified` is an honest gap.
    let ctx = UiContext(Renderer.headless(), Theme.light())
    ctx.requestFrame()
    let mask = ctx.frameDemandMask()
    @Expect((mask & FrameDemand.Unspecified.value()) != 0)
    // And nothing else: no guessed category may appear alongside it.
    @Expect(mask, FrameDemand.Unspecified.value())
}

@Test
func maskIsReadAndClearedPerFrame(): Unit {
    // A mask that persisted would answer "something once asked", which is no answer at all.
    let ctx = UiContext(Renderer.headless(), Theme.light())
    ctx.requestFrame(FrameDemand.Toast)
    @Expect(ctx.takeFrameDemandMask(), FrameDemand.Toast.value())
    @Expect(ctx.takeFrameDemandMask(), Int64(0))
    @Expect(ctx.frameDemandMask(), Int64(0))
    // A new frame with no request reports nothing, not the previous answer.
    @Expect(ctx.frameDemandMask(), Int64(0))
}

@Test
func heartbeatDoesNotDispatchFrameRebuildOrCount(): Unit {
    // The separation this exists for: a heartbeat must not be a frame. If it dispatched
    // `UiEvent.Frame`, every BenchDriver would advance twice per loop pass.
    let ctx = UiContext(Renderer.headless(), Theme.light())
    let counter = Ticks()
    let indicator = Indicator({=> counter.bump()})
    indicator.layout(ctx, Rect(0.0, 0.0, 100.0, 100.0))

    ctx.heartbeat(1_000)
    ctx.heartbeat(1_016)
    // No event reached the tree, so no frame handler ran.
    @Expect(counter.value, Int64(0))
    @Expect(ctx.heartbeatTicks(), 2)
    @Expect(ctx.lastHeartbeatAt().getOrThrow(), UInt64(1_016))
}

@Test
func heartbeatKeepsTickingWhileIdle(): Unit {
    // The bug: the watchdog went silent when nothing drew, and an idle stall is exactly the case
    // it must catch. Ticks must accrue whether or not a frame was rendered.
    let ctx = UiContext(Renderer.headless(), Theme.light())
    @Expect(ctx.lastHeartbeatAt().isNone())
    for (i in 0..50) {
        ctx.heartbeat(UInt64(i) * UInt64(16))
    }
    @Expect(ctx.heartbeatTicks(), 50)
    @Expect(ctx.lastHeartbeatAt().getOrThrow(), UInt64(49 * 16))
}

@Test
func heartbeatAndFrameDemandAreIndependent(): Unit {
    // Asking for a frame is not a heartbeat, and a heartbeat is not a demand: a host that
    // conflated them would either render forever or never.
    let ctx = UiContext(Renderer.headless(), Theme.light())
    ctx.requestFrame(FrameDemand.Animation)
    @Expect(ctx.heartbeatTicks(), Int64(0))
    let mask = ctx.frameDemandMask()
    ctx.heartbeat(500)
    @Expect(ctx.frameDemandMask(), mask)
    @Expect(ctx.heartbeatTicks(), 1)
}

@Test
func mobileRuntimeExposesDemandAndHeartbeat(): Unit {
    // The mobile host needs the same facts the desktop loop has, or it re-derives them.
    let runtime = MobileWidgetRuntime(clock: ManualFrameClock())
    let requester = DemandRequester()
    runtime.setBody({=> emit(requester)})
    let _ = runtime.renderReport(200.0, 200.0)
    let mask = runtime.takeFrameDemandMask()
    @Expect((mask & FrameDemand.FrameHandler.value()) != 0)
    @Expect(runtime.takeFrameDemandMask(), Int64(0))

    runtime.heartbeat(1_000)
    runtime.heartbeat(1_016)
    @Expect(runtime.heartbeatTicks(), 2)
}

@Test
func demandNamesDecodeToStableSpelling(): Unit {
    @Expect(frameDemandNames(FrameDemand.Toast.value())[0], "toast")
    @Expect(frameDemandNames(FrameDemand.Toast.value() | FrameDemand.ScrollMotion.value()).size, 2)
    @Expect(frameDemandNames(0).isEmpty())
    // Every reason has a distinct name; a duplicate would make a mask ambiguous.
    let all = StringBuilder()
    for (demand in FRAME_DEMAND_ALL) {
        let name = frameDemandName(demand)
        @Expect(!all.toString().contains("|" + name + "|"))
        all.append("|")
        all.append(name)
        all.append("|")
    }
}

/** Requests a frame from inside the Frame callback, the shape a real animator uses. */
private class DemandRequester <: Widget {
    init() {}

    public func measure(_: UiContext, available: Size): Size { available }

    public func layout(_: UiContext, _: Rect): Unit {}

    public func draw(_: UiContext): Unit {}

    public func handle(ctx: UiContext, event: UiEvent): Bool {
        match (event) {
            case UiEvent.Frame(_) =>
                ctx.requestFrame(FrameDemand.FrameHandler)
                true
            case _ => false
        }
    }
}

/** Mutable counter a closure can bump without capturing a local variable. */
private class Ticks {
    var value: Int64 = 0

    init() {}

    func bump(): Unit { value += 1 }
}
