package chui.desktop

/*
 * Whether the video backend actually in use can honour a windowed size or position change.
 *
 * The distinction this file exists for: a backend can open a real, composited window and still
 * refuse to treat it as a window. KMSDRM is exactly that case. It claims the console and drives
 * the display directly, so it only ever runs fullscreen; SDL_SetWindowSize on it returns success
 * and leaves the window at the display mode. Measured on an openEuler x86_64 host:
 *
 *     kmsdrm:    create 900x640 -> 1024x768, set 720x480 -> reports ok, still 1024x768
 *     offscreen: create 900x640 -> 900x640,   set 720x480 -> reports ok, now 720x480
 *
 * So asking the driver's name is not enough, and trusting the return value is worse. The check
 * below asks the running window to change size and then reads the size back.
 *
 * A test that needs a windowed resize has to consult this before asserting, because on such a
 * backend the assertion cannot pass no matter how correct the framework is. Skipping is recorded
 * with a reason rather than reported as a pass, so a green report never quietly means "this was
 * not exercised".
 */

/**
 * Result of probing whether the current backend can resize a window and report the new size.
 *
 * `Skipped` exists so a caller can distinguish "the framework refused a legal resize" from "this
 * backend cannot perform one at all". Collapsing those two into one boolean is how a real defect
 * gets hidden behind an environment quirk.
 */
public enum WindowedResizeSupport <: Equatable<WindowedResizeSupport> {
    /** The backend applied the requested size and reported it back. */
    | Supported
    /** The backend cannot do it. The payload names the backend and what was observed. */
    | Unsupported
    /** The probe itself could not run. The payload says why. */
    | Unknown

    public operator func ==(other: WindowedResizeSupport): Bool {
        match ((this, other)) {
            case (WindowedResizeSupport.Supported, WindowedResizeSupport.Supported) => true
            case (WindowedResizeSupport.Unsupported, WindowedResizeSupport.Unsupported) => true
            case (WindowedResizeSupport.Unknown, WindowedResizeSupport.Unknown) => true
            case _ => false
        }
    }

    public operator func !=(other: WindowedResizeSupport): Bool {
        !(this == other)
    }
}

/**
 * Whether a backend name is known to be fullscreen-only.
 *
 * Kept as a name list rather than a learned value so the reason string can be specific even when
 * the live probe is unavailable. It is deliberately narrow: a backend absent from this list is
 * probed, not assumed capable.
 */
internal func fullscreenOnlyVideoDriver(driver: String): Bool {
    driver == "kmsdrm"
}

/**
 * Classifies an observed resize outcome.
 *
 * Kept separate from the skip decision so a caller can log the raw classification without also
 * deciding policy. The probe is a request followed by a read-back; this turns that pair into one
 * of the three states.
 */
internal func classifyWindowedResize(
    requestedWidth: Int32,
    requestedHeight: Int32,
    appliedWidth: Int32,
    appliedHeight: Int32,
    driver: String
): WindowedResizeSupport {
    if (requestedWidth <= 0 || requestedHeight <= 0) {
        return WindowedResizeSupport.Unknown
    }
    if (appliedWidth == requestedWidth && appliedHeight == requestedHeight) {
        return WindowedResizeSupport.Supported
    }
    if (fullscreenOnlyVideoDriver(driver)) {
        return WindowedResizeSupport.Unsupported
    }
    WindowedResizeSupport.Unknown
}

/**
 * Decides whether a windowed-resize assertion can run here.
 *
 * Returns `None` when the assertion may run, or `Some(reason)` when it must be skipped. The reason
 * is written to be legible in a test log without further context, because the whole point is that
 * a later reader must be able to tell a skip from a pass.
 *
 * A size that did not take is only a skip when the backend is a known fullscreen-only one. On any
 * other backend the same observation is a real failure and this returns `None`, leaving the
 * assertion to fail loudly.
 */
internal func windowedResizeSkipReason(
    requestedWidth: Int32,
    requestedHeight: Int32,
    appliedWidth: Int32,
    appliedHeight: Int32,
    driver: String
): ?String {
    match (classifyWindowedResize(requestedWidth, requestedHeight, appliedWidth, appliedHeight,
        driver)) {
        case WindowedResizeSupport.Unsupported =>
            "skipped: video driver '${driver}' is fullscreen-only; requested " +
                "${requestedWidth}x${requestedHeight}, backend kept ${appliedWidth}x${appliedHeight}"
        case _ => None
    }
}

/**
 * Whether layout assertions that assume a requested window width can run on this backend.
 *
 * A declared window size is only meaningful when the backend honours it. On a fullscreen-only
 * backend the window takes the display's size instead, so measured pixel width divided by render
 * scale does not equal the requested width, and every assertion built on that equality fails for
 * a reason that has nothing to do with layout. This check names the condition once so individual
 * tests do not each invent their own guess.
 *
 * `askedWidth` is the width the test requested at window creation; `measuredWidth` is what the
 * window reports now. A backend that is not known to be fullscreen-only never produces a skip
 * here, because on such a backend a wrong width is a real defect worth failing on.
 */
internal func declaredWindowSizeSkipReason(
    askedWidth: Int32,
    askedHeight: Int32,
    measuredWidth: Int32,
    measuredHeight: Int32,
    driver: String
): ?String {
    if (askedWidth <= 0 || askedHeight <= 0) {
        return None
    }
    if (measuredWidth == askedWidth && measuredHeight == askedHeight) {
        return None
    }
    if (fullscreenOnlyVideoDriver(driver)) {
        return "skipped: video driver '${driver}' is fullscreen-only; asked for " +
            "${askedWidth}x${askedHeight}, window reports ${measuredWidth}x${measuredHeight}"
    }
    None
}
