package chui.core

import sdl.{DrawIrCommand, FrameInfo, MouseButton, Rect, Renderer, UiEvent, registeredFontFaces}

/**
 * Device-free widget runtime for embedded hosts.
 *
 * It builds the same `Widget` tree as the desktop loop, lays it out for an
 * explicit viewport and records the frame as Draw IR. The host decides how to
 * present that list (CoreGraphics/Metal, a test, or a receipt) and feeds touch
 * and key events back through [pointerDown]/[pointerMove]/[pointerUp].
 */
public class MobileWidgetRuntime {
    private let renderer = Renderer.recordingHeadless()
    private let stateStore = StateStore()
    private let ctx: UiContext
    private var body: ?(() -> Unit) = None
    private var retainedSceneStaticPaint: ?((UiContext) -> Unit) = None
    private var retainedSceneDynamicPaint: ?((UiContext) -> Unit) = None
    private var retainedSceneKey: ?MobileSceneCacheKey = None
    private var retainedScenePersistent = false
    private var retainedSceneSurfaceGeneration: UInt64 = UInt64.Max
    private var retainedSceneCommands: Array<DrawIrCommand> = []
    private var retainedSceneCommandsOverride: ?Array<DrawIrCommand> = None
    private var retainedSceneReceiptValue = MobileSceneCacheReceipt(
        MobileSceneCacheStatus.Built, "", "", 0, 0, 0)
    private var root: ?Widget = None
    private var viewportWidth: Float32 = 0.0
    private var viewportHeight: Float32 = 0.0
    private var elapsedMs: UInt64 = 0
    private var inputCount: Int64 = 0
    private var frameCount: Int64 = 0
    // Set when the last host-supplied frame stamp was unusable (regressed, zero or absurd
    // interval). The frame still renders — a bad clock must not freeze the UI — but it is
    // reported rather than smoothed over with a made-up 16 ms.
    private var clockRejectedValue = false
    private var lastHostMs: Int64 = -1
    private var lastStamp = HostFrameStamp(FrameClockSource.Synthesized, 0, 0, None)
    private var pendingClose = false
    // Frame-phase measurement. The clock is injectable because the desktop profiler's source is
    // an SDL call and a mobile host has no SDL; a hard dependency would make this path untestable
    // off-device and unusable on the host it exists for.
    private let clock: FrameClock
    private let phases = FramePhaseAccumulator()
    private var frameCountMeasured: Int64 = 0
    // Frame identity and staleness. The id counts for the lifetime of the runtime and is not
    // reset when the surface changes: a reset would make "frame 5" occur once per surface and
    // make every receipt that cites it ambiguous.
    private var nextFrameId: UInt64 = 1
    private var lastIdentity = FrameIdentity(0, 0)
    private let frameGate = HostFrameGate()
    private var refreshRateHz: ?UInt32 = None
    private var lastEnvelope: ?HostFrameEnvelope = None

    public init(theme!: Theme = Theme.light(), clock!: ?FrameClock = None) {
        this.ctx = UiContext(renderer, theme)
        this.clock = match (clock) {
            case Some(value) => value
            case None => SystemFrameClock()
        }
    }

    /**
     * The framework's share of the frames rendered since the last [resetFramePhases].
     *
     * Host-owned phases are reported as `unverified`, never as zero: the framework cannot see the
     * drawable, the upload or the command buffer, and a plausible zero there would be a claim it
     * has no standing to make.
     */
    public func perfReceipt(): FrameworkFrameReceipt {
        frameReceipt(phases)
    }

    /** Clears the phase window, so a host can measure one scenario at a time. */
    public func resetFramePhases(): Unit {
        phases.reset()
        frameCountMeasured = 0
    }

    /** Frames measured into the current phase window; diagnostics. */
    public func measuredFrameCount(): Int64 { frameCountMeasured }

    /**
     * Identity of the last rendered frame: which frame, on which surface.
     *
     * Available even when no frame has rendered yet, in which case `frameId` is 0 — a host reading
     * `frameId == 0` after a render attempt learns the frame was refused, not that it was never
     * attempted.
     */
    public func lastFrameIdentity(): FrameIdentity { lastIdentity }

    /**
     * Declares the host's current surface.
     *
     * Bumping this refuses frames stamped with an older generation: drawing them would place a
     * correct-looking frame on the wrong surface.
     */
    public func setSurfaceGeneration(generation: UInt64): Unit {
        frameGate.setSurfaceGeneration(generation)
        retainedSceneSurfaceGeneration = UInt64.Max
    }

    public func surfaceGeneration(): UInt64 { frameGate.surfaceGeneration() }

    /** Declares the host's refresh rate. Unknown stays unknown; it is never recorded as zero. */
    public func setRefreshRate(hz: UInt32): Unit {
        refreshRateHz = Some(hz)
    }

    /** Clears the declared refresh rate, returning the receipt to `unverified`. */
    public func clearRefreshRate(): Unit { refreshRateHz = None }

    /** The envelope of the last admitted frame, or `None` when no frame was admitted. */
    public func lastFrameEnvelope(): ?HostFrameEnvelope { lastEnvelope }

    /**
     * The host's presentation outcome for the last frame.
     *
     * Always `unverified`: the framework cannot see the drawable, the upload or the command buffer.
     * A host that has telemetry builds its own receipt and reports it; one that does not must not
     * inherit a fabricated success here.
     */
    public func lastPresentationReceipt(): HostPresentationReceipt {
        HostPresentationReceipt.unverified(lastIdentity)
    }

    /**
     * Why the tree wants another frame, as a bit mask.
     *
     * Read-and-clear, because the caller owns the frame boundary: a mask that persisted across
     * frames would say "something once asked", which is indistinguishable from no answer. The
     * mobile host needs this for the same reason the desktop loop does — to answer "what kept the
     * screen awake" from a receipt instead of bisecting the product.
     */
    public func takeFrameDemandMask(): Int64 { ctx.takeFrameDemandMask() }

    /**
     * Names of the reasons in [takeFrameDemandMask], stable spelling.
     *
     * Delegates through a differently named entry on purpose. Writing `frameDemandNames(mask)`
     * here resolved to this same member and re-entered itself, so every caller of this method
     * overflowed the stack; a test of the free function could not see it, because the free
     * function was never the broken part.
     */
    public func frameDemandNames(mask: Int64): Array<String> {
        frameDemandNamesForCaller(mask)
    }

    /**
     * One unconditional loop tick.
     *
     * A mobile host calls this every loop pass, whether or not it renders. A watchdog must stay
     * alive while the screen is idle — that is exactly when a stall happens — but this must not
     * dispatch `UiEvent.Frame` or count a frame: conflating the two either blinds the watchdog or
     * double-advances every frame counter.
     */
    public func heartbeat(nowMs: UInt64): Unit { ctx.heartbeat(nowMs) }

    /** Loop ticks seen; not a frame count. */
    public func heartbeatTicks(): Int64 { ctx.heartbeatTicks() }

    /** Installs the application view builder; safe to call once per app. */
    public func setBody(value: () -> Unit): Unit {
        this.body = value
        clearRetainedScene()
        renderer.clearDrawIr()
    }

    public func hasBody(): Bool { body.isSome() }

    /**
     * Installs a reusable static scene plus a per-frame dynamic sheet.
     *
     * `key` describes every non-surface input that changes the static pixels. Active lyric
     * selection and progress remain in `dynamic`; those product decisions never move into the
     * framework. A surface-generation change is added here by the runtime.
     */
    public func setRetainedScene(
        key: MobileSceneCacheKey,
        body: () -> Unit,
        staticPaint: (UiContext) -> Unit,
        dynamicPaint: (UiContext) -> Unit,
        persistent!: Bool = false
    ): Unit {
        let mounted = retainedSceneKey.isSome()
        this.body = Some(body)
        this.retainedSceneStaticPaint = Some(staticPaint)
        this.retainedSceneDynamicPaint = Some(dynamicPaint)
        this.retainedScenePersistent = persistent
        if (!mounted) {
            this.retainedSceneSurfaceGeneration = UInt64.Max
            this.retainedSceneCommands = []
            this.retainedSceneCommandsOverride = None
            this.retainedSceneReceiptValue = MobileSceneCacheReceipt(
                MobileSceneCacheStatus.Built, "", "", frameGate.surfaceGeneration(), 0, 0,
                keyValue: None<MobileSceneCacheKey>)
        }
        this.retainedSceneKey = Some(key)
    }

    /** The latest static command-layer cache decision. It never implies GPU target reuse. */
    public func retainedSceneReceipt(): MobileSceneCacheReceipt { retainedSceneReceiptValue }

    private func clearRetainedScene(): Unit {
        retainedSceneStaticPaint = None
        retainedSceneDynamicPaint = None
        retainedSceneKey = None
        retainedScenePersistent = false
        retainedSceneSurfaceGeneration = UInt64.Max
        retainedSceneCommands = []
        retainedSceneCommandsOverride = None
        retainedSceneReceiptValue = MobileSceneCacheReceipt(
            MobileSceneCacheStatus.Built, "", "", frameGate.surfaceGeneration(), 0, 0,
            keyValue: None<MobileSceneCacheKey>)
    }

    public func lastFrameCount(): Int64 { frameCount }

    public func totalInputCount(): Int64 { inputCount }

    /** True when the tree asked to close and no host has consumed it yet. */
    public func closeRequested(): Bool { pendingClose || ctx.shouldClose }

    /**
     * Takes the close request, if any. Reading it consumes it, so a host polls once per frame
     * rather than re-triggering a shutdown on every subsequent poll.
     */
    public func consumeCloseRequest(): Bool {
        let requested = pendingClose || ctx.shouldClose
        pendingClose = false
        ctx.shouldClose = false
        requested
    }

    /**
     * Whether the last host frame stamp was rejected.
     *
     * A derived view of [lastFrameStamp]: kept because existing callers only need the yes/no, while
     * a receipt needs to know *which* fault. Both read the same value, so they cannot drift.
     */
    public func lastClockRejected(): Bool { clockRejectedValue }

    /**
     * The clock behind the last frame: where it came from and what was wrong with it.
     *
     * The compatibility entry reports `Synthesized`, because its 16 ms cadence is invented. A host
     * reading a receipt can then tell a measured cadence from a made-up one instead of having to
     * know which entry point the host happened to call.
     */
    public func lastFrameStamp(): HostFrameStamp { lastStamp }

    public func dispatchEvent(event: UiEvent): Bool {
        inputCount += 1
        match (root) {
            case Some(widget) => widget.handle(ctx, event)
            case None => false
        }
    }

    public func pointerDown(x: Float32, y: Float32): Bool {
        dispatchEvent(UiEvent.MouseDown(MouseButton.Left, x, y))
    }

    public func pointerMove(x: Float32, y: Float32): Bool {
        dispatchEvent(UiEvent.MouseMove(x, y))
    }

    public func pointerUp(x: Float32, y: Float32): Bool {
        dispatchEvent(UiEvent.MouseUp(MouseButton.Left, x, y))
    }

    public func textInput(value: String): Bool {
        dispatchEvent(UiEvent.TextInput(value))
    }

    /**
     * Builds, lays out and records one frame. Returns the native-scene report or
     * an error report when no body was installed.
     *
     * This is the compatibility entry: it assumes a 16 ms cadence because it has no host to ask.
     * A host that knows its own refresh rate should call [renderReportWithFrame] instead, or the
     * animation clock and the screen disagree.
     */
    public func renderReport(width: Float32, height: Float32): String {
        if (width <= 0.0 || height <= 0.0) {
            return invalidViewportReport()
        }
        let builder = match (body) {
            case Some(value) => value
            case None => return noBodyReport()
        }
        viewportWidth = width
        viewportHeight = height
        frameCount += 1
        clockRejectedValue = false
        let synthesizedDelta = if (frameCount > 1) { UInt64(16) } else { UInt64(0) }
        ctx.frame = FrameInfo(elapsedMs, synthesizedDelta)
        lastStamp = HostFrameStamp(FrameClockSource.Synthesized, elapsedMs, synthesizedDelta, None)
        elapsedMs += UInt64(16)
        recordEnvelope(width, height)
        renderFrame(builder, width, height)
    }

    /**
     * Records one frame using the host's own clock.
     *
     * The host owns real time: a display link knows exactly when the frame is due, and a 60 Hz
     * device and a 120 Hz device must not be animated at the same rate. Passing a stamp here
     * means the runtime stops advancing its internal compatibility clock entirely — two clocks
     * driving one tree is how animation speed silently decouples from the screen.
     *
     * The interval handed to the tree is derived from the stamp, not taken from
     * `FrameInfo.deltaMs`. A display link reports a timestamp, so a host that leaves `deltaMs` at
     * zero was previously animating at zero while this runtime called its clock healthy: health and
     * animation were reading different fields. One derivation, so they cannot disagree.
     *
     * An unusable stamp (regressed, frozen, or absurdly far ahead) is recorded in
     * [lastFrameStamp] rather than replaced with a plausible constant. The frame still renders: a
     * broken clock must not freeze the UI, only be visible in the receipt.
     *
     * This entry admits against the runtime's current surface generation. A host that submits a
     * frame stamped with the generation it captured when the frame was scheduled should call
     * [renderReportWithGeneration] instead, or a frame scheduled before a surface change is
     * drawn against the surface that replaced it.
     */
    public func renderReportWithFrame(width: Float32, height: Float32, frame: FrameInfo): String {
        renderAdmitted(width, height, frame, frameGate.surfaceGeneration())
    }

    /**
     * Records one frame stamped with the surface generation the host captured when scheduling it.
     *
     * A frame is scheduled against one surface and presented against whatever surface exists when
     * it comes due; those differ exactly when the host replaced the surface in between. Rendering
     * such a frame would draw a correct-looking tree onto the wrong target, so the frame is
     * refused before any product code runs — not only in a gate the render path never consulted.
     *
     * A rejected frame does not build, does not count, and does not advance the frame id: nothing
     * happened, so a receipt must not be able to read it as a frame that did.
     */
    public func renderReportWithGeneration(
        width: Float32, height: Float32, generation: UInt64): String {
        renderAdmitted(width, height, ctx.frame, generation)
    }

    /** Admits a candidate generation and renders only when it is current. */
    private func renderAdmitted(
        width: Float32, height: Float32, frame: FrameInfo, generation: UInt64): String {
        match (frameGate.admit(generation)) {
            case Some(rejection) => rejectedFrameReport(rejection)
            case None => renderFrameWithClock(width, height, frame)
        }
    }

    private func renderFrameWithClock(width: Float32, height: Float32, frame: FrameInfo): String {
        if (width <= 0.0 || height <= 0.0) {
            return invalidViewportReport()
        }
        let builder = match (body) {
            case Some(value) => value
            case None => return noBodyReport()
        }
        viewportWidth = width
        viewportHeight = height
        frameCount += 1

        let hostMs = Int64(frame.elapsedMs)
        clockRejectedValue = false
        var defect: ?FrameClockDefect = None
        // No previous stamp means no reference point, so nothing can be degenerate yet. The first
        // frame's interval is the host's own value: there is nothing to derive it from.
        var intervalMs = frame.deltaMs
        if (lastHostMs >= 0) {
            if (hostMs < lastHostMs) {
                // Time went backwards: the delta has no meaning. The stamp is still adopted as the
                // new reference rather than ignored forever, or every later frame reports the same
                // fault.
                defect = FrameClockDefect.Regressed
                intervalMs = 0
            } else if (hostMs == lastHostMs) {
                // A frozen clock produces zero-length intervals, which look like an infinitely
                // fast gesture to anything measuring velocity.
                defect = FrameClockDefect.Frozen
                intervalMs = 0
            } else {
                intervalMs = UInt64(hostMs - lastHostMs)
                if (frameIntervalIsAbsurd(intervalMs)) {
                    // Reported, not clamped. If 31 seconds elapsed then 31 seconds elapsed;
                    // rewriting the number would make the receipt honest and the screen wrong.
                    defect = FrameClockDefect.AbsurdInterval
                }
            }
        }
        lastHostMs = hostMs
        clockRejectedValue = defect.isSome()
        lastStamp = HostFrameStamp(FrameClockSource.Host, frame.elapsedMs, intervalMs, defect)
        // The tree sees the derived interval, so the number the receipt reports and the number the
        // animations consumed are the same number.
        ctx.frame = FrameInfo(frame.elapsedMs, intervalMs)
        recordEnvelope(width, height)
        renderFrame(builder, width, height)
    }

    /**
     * Stamps the frame with an identity and captures the host facts for the envelope.
     *
     * Called on both entries so a compatibility frame carries an identity too: a receipt that
     * identifies only host-driven frames cannot be correlated with the frames that came from the
     * fallback path during the same session.
     */
    private func recordEnvelope(width: Float32, height: Float32): Unit {
        let identity = FrameIdentity(nextFrameId, frameGate.surfaceGeneration())
        nextFrameId += 1
        lastIdentity = identity
        let scale = ctx.displayScale
        lastEnvelope = Some(HostFrameEnvelope(
            identity,
            lastStamp,
            FrameExtent(width, height),
            FrameExtent(width * scale, height * scale),
            scale,
            refreshRateHz,
            ctx.inputTransformRevision))
    }

    /**
     * The shared frame body: build, layout, dispatch Frame, draw, report.
     *
     * `UiEvent.Frame` is dispatched between layout and draw, matching the desktop loop's order
     * (`desktop_application.cj`, `desktop_app.cj`, `probe.cj`). Without it a `FrameHandler` in
     * the tree — a `BenchDriver`, an animation tick, a watchdog heartbeat — never runs on a
     * mobile host, because the host has no event loop of its own to dispatch one.
     *
     * Exactly one dispatch per frame: two would double-advance anything counting frames.
     */
    private func renderFrame(builder: () -> Unit, width: Float32, height: Float32): String {
        ctx.viewportWidth = width
        ctx.viewportHeight = height
        ctx.displayScale = 1.0
        ctx.fontScale = 1.0
        renderer.clearDrawIr()
        // Phase measurement is unconditional and costs a clock read per boundary. A mobile host
        // that cannot measure its own frame has nothing to report but a guess, and the consumer
        // proved that guessing produces an authoritative-looking number nobody can check.
        var mark = clock.nowNanos()
        let sceneKey = retainedSceneKey
        let retainedMode = sceneKey.isSome()
        var staticCommandCount: Int64 = 0
        var reusedStatic = false
        let widget = if (retainedMode) {
            let key = sceneKey.getOrThrow()
            let previous = retainedSceneReceiptValue
            let previousKey = previous.keyValue
            let reason = if (retainedSceneSurfaceGeneration != frameGate.surfaceGeneration()) {
                "surface"
            } else if (previousKey.isNone()) {
                "initial"
            } else {
                previousKey.getOrThrow().invalidationReason(key)
            }
            reusedStatic = reason.isEmpty() && !retainedSceneCommands.isEmpty() &&
                retainedScenePersistent
            retainedSceneReceiptValue = MobileSceneCacheReceipt(
                if (reusedStatic) { MobileSceneCacheStatus.Reused }
                else if (previousKey.isNone()) { MobileSceneCacheStatus.Built }
                else { MobileSceneCacheStatus.Invalidated },
                reason, key.cacheKey(), frameGate.surfaceGeneration(), 0, 0, keyValue: Some(key))
            retainedSceneSurfaceGeneration = frameGate.surfaceGeneration()
            buildRoot(builder, stateStore)
        } else {
            buildRoot(builder, stateStore)
        }
        root = Some(widget)
        let afterBuild = clock.nowNanos()
        phases.add(FramePhase.Build, afterBuild - mark)
        mark = afterBuild
        widget.layout(ctx, Rect(0.0, 0.0, width, height))
        let afterLayout = clock.nowNanos()
        phases.add(FramePhase.Layout, afterLayout - mark)
        mark = afterLayout
        // The tree may ask to close from inside the Frame handler (a self-terminating benchmark
        // does exactly that); the request is captured here and offered to the host, which owns
        // the display link and therefore owns stopping it.
        let _ = widget.handle(ctx, UiEvent.Frame(ctx.frame))
        let afterEvent = clock.nowNanos()
        phases.add(FramePhase.Event, afterEvent - mark)
        mark = afterEvent
        if (ctx.shouldClose) {
            pendingClose = true
            ctx.shouldClose = false
        }
        renderer.beginScene(width, height, ctx.theme.bg)
        let afterBegin = clock.nowNanos()
        phases.add(FramePhase.Begin, afterBegin - mark)
        mark = afterBegin
        if (retainedMode) {
            if (!reusedStatic) {
                let staticStart = Int64(renderer.drawIr().size)
                retainedSceneStaticPaint.getOrThrow()(ctx)
                let staticEnd = Int64(renderer.drawIr().size)
                staticCommandCount = staticEnd - staticStart
                retainedSceneCommands = mobileSceneCommandRange(
                    renderer.drawIr(), staticStart, staticEnd)
                retainedSceneCommandsOverride = None
            }
            let beforeDynamic = Int64(renderer.drawIr().size)
            retainedSceneDynamicPaint.getOrThrow()(ctx)
            let captured = renderer.drawIr()
            let dynamicCount = Int64(captured.size) - beforeDynamic
            if (reusedStatic) {
                let merged = mergeMobileSceneCommands(captured, retainedSceneCommands)
                retainedSceneCommandsOverride = Some(merged)
                retainedSceneReceiptValue = MobileSceneCacheReceipt(
                    MobileSceneCacheStatus.Reused,
                    retainedSceneReceiptValue.invalidationReason,
                    retainedSceneReceiptValue.key,
                    retainedSceneReceiptValue.surfaceGeneration,
                    Int64(retainedSceneCommands.size), max(Int64(0), dynamicCount),
                    keyValue: retainedSceneReceiptValue.keyValue)
            } else {
                retainedSceneReceiptValue = MobileSceneCacheReceipt(
                    retainedSceneReceiptValue.status,
                    retainedSceneReceiptValue.invalidationReason,
                    retainedSceneReceiptValue.key,
                    retainedSceneReceiptValue.surfaceGeneration,
                    staticCommandCount, max(Int64(0), dynamicCount),
                    keyValue: retainedSceneReceiptValue.keyValue)
            }
        } else {
            widget.draw(ctx)
        }
        renderer.endScene()
        let afterTree = clock.nowNanos()
        phases.add(FramePhase.Tree, afterTree - mark)
        // `Resolve` is deliberately not recorded: a mobile host presents through Metal or UIKit
        // with no supersampled resolve stage, so a nonzero value here would be invented.
        phases.completeFrame()
        frameCountMeasured += 1
        drawIrReport(width, height, retainedMode: retainedMode)
    }

    private func invalidViewportReport(): String {
        "{\"protocol\":\"canghui.native-scene.v0\",\"ok\":false,\"error\":\"invalid-viewport\"}"
    }

    /**
     * The report for a frame refused because its surface was replaced.
     *
     * `ok:false` with a named reason, in the same envelope a host already parses: a host that
     * treats every response as drawable would otherwise present an empty frame and call it a
     * dropped render rather than a refusal.
     */
    private func rejectedFrameReport(rejection: FrameRejection): String {
        "{\"protocol\":\"canghui.native-scene.v0\",\"ok\":false,\"error\":\"" +
        frameRejectionName(rejection).replace("_", "-") + "\"}"
    }

    private func noBodyReport(): String {
        "{\"protocol\":\"canghui.native-scene.v0\",\"ok\":false,\"error\":\"no-body\"}"
    }

    private func drawIrReport(width: Float32, height: Float32, retainedMode!: Bool = false): String {
        let commands = if (retainedMode && retainedSceneCommandsOverride.isSome()) {
            retainedSceneCommandsOverride.getOrThrow()
        } else {
            renderer.drawIr()
        }
        let out = StringBuilder()
        out.append("{\"protocol\":\"canghui.native-scene.v0\",")
        out.append("\"name\":\"canghui.mobile-widgets\",\"ok\":true,\"frames\":[{\"width\":")
        out.append(width.toString())
        out.append(",\"height\":")
        out.append(height.toString())
        out.append(",\"inputCount\":")
        out.append(inputCount.toString())
        out.append(",\"selectedAction\":\"\",\"fonts\":[")
        appendDeclaredFonts(out)
        out.append("],\"drawIr\":[")
        var index: Int64 = 0
        while (index < commands.size) {
            if (index > 0) { out.append(",") }
            out.append(commands[index].toJson())
            index += 1
        }
        out.append("],\"actions\":[]")
        if (retainedMode) {
            out.append(",\"retainedScene\":")
            let receiptScale = match (retainedSceneReceiptValue.keyValue) {
                case Some(key) => key.displayScale
                case None => 1.0f32
            }
            out.append(retainedSceneReceiptValue.toJson(displayScale: receiptScale))
        }
        out.append("}]}")
        out.toString()
    }

    /**
     * Declares the application-registered faces for this frame.
     *
     * The mobile host paints through UIKit/Metal and cannot see the Cangjie font
     * registry, so a registered family silently falls back to the system font unless
     * the report carries the family/path pairs the host has to register itself.
     */
    private func appendDeclaredFonts(out: StringBuilder): Unit {
        let faces = registeredFontFaces()
        var index: Int64 = 0
        while (index < faces.size) {
            if (index > 0) { out.append(",") }
            out.append("{\"family\":" + mobileReportQuote(faces[index].family) +
                ",\"path\":" + mobileReportQuote(faces[index].path) + "}")
            index += 1
        }
    }
}

private func mobileReportQuote(value: String): String {
    let out = StringBuilder()
    out.append("\"")
    for (r in value.toRuneArray()) {
        if (r == r'\"') { out.append("\\\"") }
        else if (r == r'\\') { out.append("\\\\") }
        else if (r == r'\n') { out.append("\\n") }
        else if (r == r'\r') { out.append("\\r") }
        else if (r == r'\t') { out.append("\\t") }
        else { out.append(r.toString()) }
    }
    out.append("\"")
    out.toString()
}
