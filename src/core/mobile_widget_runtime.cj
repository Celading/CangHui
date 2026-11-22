package chui.core

import sdl.{Color, FrameInfo, MouseButton, Rect, Renderer, UiEvent}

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
    private var pendingClose = false

    public init(theme!: Theme = Theme.light()) {
        this.ctx = UiContext(renderer, theme)
    }

    /** Installs the application view builder; safe to call once per app. */
    public func setBody(value: () -> Unit): Unit {
        this.body = value
        renderer.clearDrawIr()
    }

    public func hasBody(): Bool { body.isSome() }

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
     * A regressed or zero-length interval cannot produce a velocity, a delta or an animation
     * step, so the runtime records the rejection instead of substituting a plausible number.
     */
    public func lastClockRejected(): Bool { clockRejectedValue }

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
        ctx.frame = FrameInfo(elapsedMs, if (frameCount > 1) { UInt64(16) } else { UInt64(0) })
        elapsedMs += UInt64(16)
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
     * An unusable stamp (regressed, or a non-positive interval after the first frame) is
     * recorded in [lastClockRejected] rather than replaced with a plausible constant. The frame
     * still renders: a broken clock must not freeze the UI, only be visible in the receipt.
     */
    public func renderReportWithFrame(width: Float32, height: Float32, frame: FrameInfo): String {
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
        if (lastHostMs >= 0) {
            if (hostMs < lastHostMs) {
                // Time went backwards: the delta has no meaning, so the frame is flagged and the
                // stamp is kept as the new reference rather than ignored forever.
                clockRejectedValue = true
            } else if (hostMs == lastHostMs) {
                // A frozen clock produces zero-length intervals, which look like an infinitely
                // fast gesture to anything measuring velocity.
                clockRejectedValue = true
            }
        }
        lastHostMs = hostMs
        ctx.frame = frame
        renderFrame(builder, width, height)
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
        let widget = buildRoot(builder, stateStore)
        root = Some(widget)
        widget.layout(ctx, Rect(0.0, 0.0, width, height))
        // The tree may ask to close from inside the Frame handler (a self-terminating benchmark
        // does exactly that); the request is captured here and offered to the host, which owns
        // the display link and therefore owns stopping it.
        let _ = widget.handle(ctx, UiEvent.Frame(ctx.frame))
        if (ctx.shouldClose) {
            pendingClose = true
            ctx.shouldClose = false
        }
        renderer.beginScene(width, height, ctx.theme.bg)
        widget.draw(ctx)
        renderer.endScene()
        drawIrReport(width, height)
    }

    private func invalidViewportReport(): String {
        "{\"protocol\":\"canghui.native-scene.v0\",\"ok\":false,\"error\":\"invalid-viewport\"}"
    }

    private func noBodyReport(): String {
        "{\"protocol\":\"canghui.native-scene.v0\",\"ok\":false,\"error\":\"no-body\"}"
    }

    private func drawIrReport(width: Float32, height: Float32): String {
        let commands = renderer.drawIr()
        let out = StringBuilder()
        out.append("{\"protocol\":\"canghui.native-scene.v0\",")
        out.append("\"name\":\"canghui.mobile-widgets\",\"ok\":true,\"frames\":[{\"width\":")
        out.append(width.toString())
        out.append(",\"height\":")
        out.append(height.toString())
        out.append(",\"inputCount\":")
        out.append(inputCount.toString())
        out.append(",\"selectedAction\":\"\",\"drawIr\":[")
        var index: Int64 = 0
        while (index < commands.size) {
            if (index > 0) { out.append(",") }
            out.append(commands[index].toJson())
            index += 1
        }
        out.append("],\"actions\":[]}]}")
        out.toString()
    }
}
