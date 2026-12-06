package chui_public_api_consumer

import chui.{BoundedMailbox, ExternalFramePlane, ExternalFrameSnapshot, InputCoordinateSpace,
    InputTransform, PointerDeviceKind, PointerEvent, PointerInputBridge,
    PointerNormalizationDisposition, PointerNormalizationReceipt, PointerPhase,
    Rect, Renderer, SymbolPainter, TextAreaVisualLine, UiEvent, WindowMetrics,
    FrameClockDefect, FrameClockSource, FrameDeadlineResult, FrameDuration, FrameIdentity,
    FrameRecord, FrameRejection, FrameTimings,
    FontAxis, FontAxisStatus, FontFeatureSet, FontFeature, FontVariation, FontVariationSet,
    fontAxisStatus,
    PlatformFamily, PlatformAvailability, PlatformLifecycleState, PlatformOrientation,
    GuardKitPlatformDiagnostics, collectPlatformDiagnostics, platformFamilyName,
    MobilePlatformDiagnosticsFacts, MobilePlatformDiagnosticsAdapter,
    CommandRecording, DrawIrCommand, recordFrameCommands, textFieldToken,
    COMMAND_RECORDING_PROTOCOL_VERSION,
    normalizePointerEvent, pointerEventToLegacyUiEvent}

func require(condition: Bool, message: String): Unit {
    if (!condition) { throw IllegalStateException(message) }
}

func verifyFrameRecordFacade(): Unit {
    let timings = FrameTimings(
        build: FrameDuration.measured(nanos: 100),
        layout: FrameDuration.measured(nanos: 200),
        event: FrameDuration.measured(nanos: 50),
        begin: FrameDuration.measured(nanos: 30),
        tree: FrameDuration.measured(nanos: 2500),
        resolve: FrameDuration.measured(nanos: 400),
        present: FrameDuration.measured(nanos: 500),
        commandSubmission: FrameDuration.unmeasured(),
        gpuCompletion: FrameDuration.unmeasured())
    let record = FrameRecord(
        identity: FrameIdentity(7, 2),
        timings: timings,
        hostTimestampMs: Some(1000),
        targetTimestampMs: Some(1016),
        refreshRate: Some(60),
        deadline: FrameDeadlineResult.Met,
        demandMask: 0,
        backend: "fixture",
        displayScale: 2.0,
        supersample: 1.0,
        rejection: Option<FrameRejection>.None,
        clockSource: FrameClockSource.Host,
        clockDefect: Option<FrameClockDefect>.None)
    let line = record.describe()
    require(line.contains("protocol=canghui.frame.record.v1"), "frame record protocol export")
    require(line.contains("frame_id=7") && line.contains("surface_generation=2"),
        "frame record identity export")
    require(line.contains("command_submit=unverified") && line.contains("gpu_complete=unverified"),
        "frame record missing host phases stay unverified")
}

private class FrameProvider <: ExternalFramePlane {
    private var playing = false
    private var position: Int64 = 0
    private var closed = false

    public func render(_: Renderer, _: Rect): Bool { !closed }
    public func snapshot(): ?ExternalFrameSnapshot {
        if (closed) { return None }
        Some(ExternalFrameSnapshot(UInt64(1), UInt32(640), UInt32(360), position,
            Int64(1000), Int32(0), playing, true))
    }
    public func play(): Bool { playing = true; !closed }
    public func pause(): Bool { playing = false; !closed }
    public func seek(value: Int64): Bool { position = value; !closed }
    public func close(): Unit { closed = true }
}

func verifyFacadeContracts(): Unit {
    let line = TextAreaVisualLine(logicalLine: 2, startByte: 3, endByte: 9, width: 24.0)
    require(line.logicalLine == 2 && line.startByte == 3 && line.endByte == 9,
        "explicit facade visual-line fields")
    let painter: SymbolPainter = {_, _, _ => ()}
    painter(Renderer.headless(), Rect.zero(), symbolPaintForFixture())
    let queue = BoundedMailbox<Int64>(capacity: 2)
    queue.push(1); queue.push(2); queue.push(3)
    let queued = queue.drain()
    require(queued.size == 2 && queued[0] == 2 && queued[1] == 3, "bounded mailbox order")

    let metrics = WindowMetrics(Int32(100), Int32(80), Int32(200), Int32(160), 2.0, UInt64(2))
    let transform: InputTransform = metrics.inputTransform()
    let event = PointerEvent(PointerPhase.Down, PointerDeviceKind.Touch, UInt64(7), 40.0, 60.0,
        coordinateSpace: InputCoordinateSpace.WindowPixel, capturedDisplayScale: 2.0,
        transformRevision: UInt64(2), pressure: 0.5)
    let receipt: PointerNormalizationReceipt = normalizePointerEvent(event, transform)
    match (receipt.disposition) {
        case PointerNormalizationDisposition.Accepted => ()
        case _ => throw IllegalStateException("normalization disposition")
    }
    match (receipt.event) {
        case Some(normalized) =>
            require(normalized.x == 20.0 && normalized.y == 30.0 && normalized.pressure == 0.5,
                "capture coordinates and metadata")
            match (pointerEventToLegacyUiEvent(normalized)) {
                case UiEvent.MouseDown(_, x, y) => require(x == 20.0 && y == 30.0, "legacy edge")
                case _ => throw IllegalStateException("legacy pointer event")
            }
        case None => throw IllegalStateException("accepted event missing")
    }
    let bridge = PointerInputBridge(capacity: 4)
    require(bridge.push(event, transform).accepted(), "rich pointer bridge")
    let rejected = bridge.push(event, InputTransform(2.0, UInt64(2), orientationRevision: UInt64(1)))
    require(!rejected.accepted() && bridge.size() == 1, "stale pointer must not enter queue")
    require(bridge.drain().size == 1, "bridge drain")

    let plane: ExternalFramePlane = FrameProvider()
    require(plane.play() && plane.seek(400) && plane.render(Renderer.headless(), Rect.zero()),
        "external provider calls")
    match (plane.snapshot()) {
        case Some(snapshot) => require(snapshot.playing && snapshot.currentTimeMs == 400 &&
            snapshot.width == UInt32(640), "external snapshot fields")
        case None => throw IllegalStateException("frame snapshot missing")
    }
    require(plane.pause(), "external pause")
    plane.close()
    require(plane.snapshot().isNone(), "external close")
}

/*
 * Variable-font axes reached through the public facade.
 *
 * The point of this fixture is not that axes work — this backend has no axis entry point — but that
 * a consumer can ask the question, get a definite answer, and cannot mistake that answer for
 * success. A facade that exported `FontVariation` without `fontAxisStatus` would let a product
 * read "requested" as "applied".
 */
func verifyFontVariationsFacade(): Unit {
    let items: Array<FontVariation> = [
        FontVariation(FontAxis.Weight, 620.0),
        FontVariation(FontAxis.OpticalSize, 17.0),
    ]
    let set = FontVariationSet(variations: items)
    require(set.count() == 2, "two distinct axes")
    require(set.requestedValue(FontAxis.Weight).getOrThrow() == 620.0, "axis value round-trips")
    require(set.requestedValue(FontAxis.Width).isNone(), "unrequested axis has no value")
    require(!set.allApplied(), "this backend applies no axis")
    require(set.status(FontAxis.Weight) == FontAxisStatus.Unsupported, "weight reported honestly")
    require(fontAxisStatus(FontAxis.Italic) == FontAxisStatus.Unsupported, "unrequested axis still answers")
    require(set.describe().startsWith("variations="), "stable spelling")

    // A malformed value is a caller error, distinguishable from a backend limit.
    let malformed = FontVariationSet(variations: [FontVariation(FontAxis.Weight, Float32.NaN)])
    require(malformed.status(FontAxis.Weight) == FontAxisStatus.Unavailable, "malformed is not unsupported")

    // Features and axes remain independent namespaces.
    let features = FontFeatureSet(features: [FontFeature.Kerning])
    require(features.describe().startsWith("features="), "feature spelling unchanged")
    require(!variationsOverlapFeatures(set, features), "axes and features do not merge")
}

private func variationsOverlapFeatures(variations: FontVariationSet, features: FontFeatureSet): Bool {
    variations.describe() == features.describe()
}

/*
 * Platform diagnostics through the public facade.
 *
 * A consumer must be able to get a redacted receipt and, just as important, to tell "no adapter
 * here" from "collected nothing". Both are checked here; the release-exclusion gate checks the
 * stronger claim, that a default release artifact carries no collection route at all.
 */
func verifyPlatformDiagnosticsFacade(): Unit {
    let mobile = ExplicitMobileReceipt()
    let injected = collectPlatformDiagnostics(adapter: Some(mobile))
    // This consumer builds in release. The adapter types must remain source-compatible,
    // while the collection route must still refuse to emit host telemetry.
    require(injected.availability == PlatformAvailability.Unavailable,
        "release ignores an injected collection adapter")
    require(injected.family == PlatformFamily.Unknown,
        "release does not invent an injected mobile family")
    let absentAdapter: MobilePlatformDiagnosticsAdapter = NoMobileReceipt()
    let absentHost = collectPlatformDiagnostics(adapter: Some(absentAdapter))
    require(absentHost.availability == PlatformAvailability.Unavailable && !absentHost.isComplete(),
        "an absent host observation cannot become a zero-filled success")
    let facts = mobile.facts().getOrThrow()
    let typed = GuardKitPlatformDiagnostics.fromMobileFacts(facts)
    require(typed.family == PlatformFamily.IPadOS, "host facts declare the mobile family")
    require(typed.isComplete() && typed.describe().contains(" family=ipados "),
        "the public receipt shape preserves complete host facts")

    let receipt = collectPlatformDiagnostics(backend: "consumer-fixture")
    let line = receipt.describe()
    require(line.startsWith("protocol=canghui.platform.diagnostics.v1 "), "versioned protocol")
    require(line.contains(" family="), "family is always named")
    require(line.contains("availability=available") || line.contains("availability=unavailable"),
        "availability is a word")
    require(line.contains("missing="), "absence is enumerated")

    // An unavailable receipt is constructible and stays distinguishable from a collected one.
    let absent = GuardKitPlatformDiagnostics.unavailable(PlatformFamily.Windows)
    require(absent.availability == PlatformAvailability.Unavailable, "absent is unavailable")
    require(!absent.isComplete(), "absent is not complete")
    require(absent.family == PlatformFamily.Windows, "absent still names its platform")
    require(absent.missingFields().size > 0, "absent names what is missing")

    // Redaction bounds the one free-form field.
    var noisy = ""
    for (_ in 0..1024) { noisy = noisy + "x" }
    let bounded = GuardKitPlatformDiagnostics(
        family: PlatformFamily.Linux, version: "6.1", deviceClass: "desktop",
        architecture: "aarch64", abi: "cjnative", packageVersion: "26.0.0",
        releaseVersion: "26.0.0-preview", buildProfile: "debug", backend: "sdl",
        lifecycle: PlatformLifecycleState.Ready, viewportWidth: 800, viewportHeight: 600,
        displayScale: 1.0, orientation: PlatformOrientation.Landscape, lastError: Some(noisy))
    require(bounded.describe().size < 1024, "error text is bounded")

    require(platformFamilyName(PlatformFamily.IPadOS) == "ipados", "stable family spelling")
}

private struct ExplicitMobileReceipt <: MobilePlatformDiagnosticsAdapter {
    public func facts(): Option<MobilePlatformDiagnosticsFacts> {
        Some(MobilePlatformDiagnosticsFacts(
            family: PlatformFamily.IPadOS, version: "26.2",
            deviceClass: "tablet", architecture: "aarch64", abi: "cjnative",
            packageVersion: "26.0.0",
            releaseVersion: "26.0.0-preview.static.261204000000",
            backend: "metal", lifecycle: PlatformLifecycleState.Ready,
            viewportWidth: 1194, viewportHeight: 834, displayScale: 2.0,
            orientation: PlatformOrientation.Landscape,
            lastError: Option<String>.None))
    }
}

private struct NoMobileReceipt <: MobilePlatformDiagnosticsAdapter {
    public func facts(): Option<MobilePlatformDiagnosticsFacts> { None }
}

/*
 * Debug command recording through the public facade.
 *
 * A consumer must be able to build a recording and, more importantly, to be told why one cannot be
 * replayed. The refusal reasons are part of the API here because an application that silently
 * replays a stale frame is worse than one that cannot replay at all.
 */
func verifyCommandRecordingFacade(): Unit {
    let commands: Array<DrawIrCommand> = [
        DrawIrCommand("scene.begin", "", data: "\"width\":800,\"height\":600")
    ]
    let recording = recordFrameCommands(
        frameId: UInt64(7), surfaceGeneration: UInt64(1),
        viewportWidth: 800, viewportHeight: 600, displayScale: 2.0,
        backend: "consumer-fixture", commands: commands)
    // The consumer fixture builds in the release profile, where the recorder route is inert by
    // design: a default release artifact must not capture draw commands. What the facade still has
    // to provide is the replay contract, which is what the checks below exercise. A debug build
    // keeps the command itself.
    require(recording.protocolVersion == COMMAND_RECORDING_PROTOCOL_VERSION, "protocol version")
    require(recording.acceptsReplay(frameId: UInt64(7), surfaceGeneration: UInt64(1)).accepted(),
        "matching frame is replayable")
    require(!recording.acceptsReplay(frameId: UInt64(8), surfaceGeneration: UInt64(1)).accepted(),
        "a stale frame is refused")
    require(!recording.acceptsReplay(frameId: UInt64(7), surfaceGeneration: UInt64(2)).accepted(),
        "a surface change is refused")
    require(!recording.acceptsGeometry(viewportWidth: 1024, viewportHeight: 600, displayScale: 2.0).accepted(),
        "a different viewport is refused")
    require(!recording.acceptsGeometry(viewportWidth: 800, viewportHeight: 600, displayScale: 1.0).accepted(),
        "a different scale is refused")
    require(recording.describe().startsWith("protocol=canghui.command.recording.v1"), "versioned line")

    // Text reaches the recording as a token, never as the words.
    let token = textFieldToken("consumer secret")
    require(!token.contains("secret"), "text is not recorded verbatim")
    require(textFieldToken("consumer secret") == token, "token is stable")
}
