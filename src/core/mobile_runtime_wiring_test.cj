package chui.core

// Runtime wiring counterexamples: the three defects this packet closes, each pinned at the
// production entry point rather than at an isolated primitive.
//
// The rule these tests follow: a green unit test on a primitive that no production path calls
// proves the primitive, not the product. Every assertion below goes through
// `MobileWidgetRuntime` — the entry an embedded host actually holds.

@Test
func runtimeFrameDemandDecoderDoesNotRecurse(): Unit {
    // Before the fix this call re-entered itself: `MobileWidgetRuntime.frameDemandNames(mask)`
    // resolved to its own member and overflowed the stack. Calling it through the runtime is the
    // whole point — a test on the free function passed either way.
    let runtime = MobileWidgetRuntime()
    let names = runtime.frameDemandNames(FrameDemand.Toast.value())
    @Expect(names.size, 1)
    @Expect(names[0], "toast")
    @Expect(runtime.frameDemandNames(0).isEmpty())
}

@Test
func runtimeFrameDemandNamesAgreeWithTheSharedDecoder(): Unit {
    // Both entries must answer identically, or the runtime has its own vocabulary again.
    let runtime = MobileWidgetRuntime()
    let mask = FrameDemand.Toast.value() | FrameDemand.ScrollMotion.value()
    let fromRuntime = runtime.frameDemandNames(mask)
    let shared = frameDemandNames(mask)
    @Expect(fromRuntime.size, shared.size)
    @Expect(fromRuntime.size, 2)
    var index = 0
    while (index < fromRuntime.size) {
        @Expect(fromRuntime[index], shared[index])
        index += 1
    }
}

@Test
func staleFrameIsRejectedByTheRuntimeRenderPath(): Unit {
    // The gate existed and was unit-tested, but nothing in the render path consulted it. A stale
    // frame therefore still built, laid out and drew against the replaced surface.
    let runtime = MobileWidgetRuntime()
    let builds = State<Int64>(0)
    runtime.setBody({=>
        builds.value += 1
        Label("body")
    })
    let first = runtime.renderReport(300.0, 300.0)
    @Expect(first.contains("\"ok\":true"))
    @Expect(builds.value, 1)

    // The host replaces its surface and then submits a frame scheduled before the change.
    runtime.setSurfaceGeneration(1)
    let stale = runtime.renderReportWithGeneration(300.0, 300.0, 0)
    @Expect(stale.contains("\"error\":\"stale-surface\""))
    // Nothing was built: a rejected frame must not run product code.
    @Expect(builds.value, 1)
    // ...and it must not count as a frame either.
    @Expect(runtime.lastFrameCount(), 1)
}

@Test
func aCurrentGenerationFrameStillRendersAfterARejection(): Unit {
    // Rejection must not wedge the runtime: this separates "rejects stale" from "rejects
    // everything", which is the failure mode a naive guard introduces.
    let runtime = MobileWidgetRuntime()
    runtime.setBody({=> Label("body")})
    let _ = runtime.renderReport(300.0, 300.0)
    runtime.setSurfaceGeneration(1)
    let stale = runtime.renderReportWithGeneration(300.0, 300.0, 0)
    @Expect(stale.contains("\"error\":\"stale-surface\""))
    let current = runtime.renderReportWithGeneration(300.0, 300.0, 1)
    @Expect(current.contains("\"ok\":true"))
    @Expect(runtime.lastFrameCount(), 2)
}

@Test
func frameIdentityStaysMonotonicAcrossASurfaceChange(): Unit {
    // Frame ids exist so a receipt can be correlated with a presented frame. Restarting them at a
    // surface change would make two different frames share an id, which is worse than no id.
    let runtime = MobileWidgetRuntime()
    runtime.setBody({=> Label("body")})
    let _ = runtime.renderReportWithGeneration(300.0, 300.0, 0)
    let before = runtime.lastFrameEnvelope().getOrThrow().identity.frameId
    runtime.setSurfaceGeneration(1)
    let _ = runtime.renderReportWithGeneration(300.0, 300.0, 0)
    let _ = runtime.renderReportWithGeneration(300.0, 300.0, 1)
    let after = runtime.lastFrameEnvelope().getOrThrow().identity.frameId
    @Expect(after > before)
    @Expect(runtime.lastFrameEnvelope().getOrThrow().identity.surfaceGeneration, 1)
}

@Test
func compatibilityRenderReportKeepsItsBehaviour(): Unit {
    // The old entry must keep rendering, counting and stamping with the host clock absent.
    let runtime = MobileWidgetRuntime()
    runtime.setBody({=> Label("body")})
    let report = runtime.renderReport(320.0, 480.0)
    @Expect(report.contains("\"ok\":true"))
    @Expect(runtime.lastFrameCount(), 1)
    @Expect(runtime.lastFrameStamp().source == FrameClockSource.Synthesized)
    let envelope = runtime.lastFrameEnvelope().getOrThrow()
    @Expect(envelope.viewport.width, 320.0)
    @Expect(envelope.viewport.height, 480.0)
}

@Test
func unknownPresentationFactsAreNotSerialisedAsObservedFalse(): Unit {
    // `unverified()` used plain `Bool`, so "the host told us false" and "the host said nothing"
    // serialised identically. A consumer cannot act on a fact it cannot distinguish from silence.
    let runtime = MobileWidgetRuntime()
    runtime.setBody({=> Label("body")})
    let _ = runtime.renderReport(300.0, 300.0)
    let receipt = runtime.lastPresentationReceipt()
    @Expect(!receipt.presented())
    @Expect(receipt.submitted.isNone())
    @Expect(receipt.drawableAcquired.isNone())
    @Expect(receipt.completed.isNone())
    let line = receipt.describe()
    @Expect(line.contains("submitted=unknown"))
    @Expect(line.contains("drawable=unknown"))
    @Expect(line.contains("completed=unknown"))
    // A positive host report still has to read as an observation, not as an unknown.
    let observed = HostPresentationReceipt(
        runtime.lastFrameEnvelope().getOrThrow().identity,
        submitted: Some(true),
        drawableAcquired: Some(false),
        commandStatus: PresentCommandStatus.Completed,
        completed: Some(true),
        completionTimestamp: Some(UInt64(7)),
        failure: None)
    @Expect(observed.submitted.isSome())
    @Expect(observed.completed.isSome())
    @Expect(observed.presented())
    @Expect(observed.describe().contains("completed=yes"))
    @Expect(observed.describe().contains("drawable=no"))
}

@Test
func onlyAPositiveCompletionProducesPresented(): Unit {
    // The invariant behind the tri-state: an unknown fact must never satisfy `presented()`.
    let runtime = MobileWidgetRuntime()
    runtime.setBody({=> Label("body")})
    let _ = runtime.renderReport(300.0, 300.0)
    let identity = runtime.lastFrameEnvelope().getOrThrow().identity
    // An unknown completion is not a presentation, however much else the host reported.
    let unknownCompleted = HostPresentationReceipt(
        identity, submitted: Some(true), drawableAcquired: Some(true),
        commandStatus: PresentCommandStatus.Completed, completed: None,
        completionTimestamp: Some(UInt64(5)), failure: None)
    @Expect(!unknownCompleted.presented())
    // A reported `false` is an observation, and it is a negative one.
    let reportedFalse = HostPresentationReceipt(
        identity, submitted: Some(true), drawableAcquired: Some(true),
        commandStatus: PresentCommandStatus.Completed, completed: Some(false),
        completionTimestamp: None, failure: None)
    @Expect(!reportedFalse.presented())
    // A completion reported alongside a failed command buffer is a contradiction, not a success.
    let contradicted = HostPresentationReceipt(
        identity, submitted: Some(true), drawableAcquired: Some(true),
        commandStatus: PresentCommandStatus.Failed, completed: Some(true),
        completionTimestamp: None, failure: Some(PresentFailure.CommandBufferRejected))
    @Expect(!contradicted.presented())
    // Completion alone is sufficient. `submitted` is the weaker fact; demanding it too would
    // reject a partial-telemetry host whose evidence is already conclusive.
    let completedOnly = HostPresentationReceipt(
        identity, submitted: None, drawableAcquired: None,
        commandStatus: PresentCommandStatus.Completed, completed: Some(true),
        completionTimestamp: Some(UInt64(9)), failure: None)
    @Expect(completedOnly.presented())
}
