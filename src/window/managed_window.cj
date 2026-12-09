package chui.window

import sdl.{Surface, WindowFlags, WindowId, WindowPosition}
import chui.desktop.{DesktopApplication, ManagedWindowControls}

/**
 * One framework-managed native window, addressed by its stable id.
 *
 * A managed session keeps its native window private, so this class is the window-control surface a
 * multi-window application actually holds. It adds argument contracts on top of the seam in
 * `chui.desktop`: a caller that passes a nonsensical value gets an exception instead of a request
 * the native layer quietly clamped.
 *
 * Obtain one through [of]. A window that is not live yields `None` rather than a handle that would
 * silently do nothing.
 */
public class ManagedWindow {
    private let controls: ManagedWindowControls

    public init(controls: ManagedWindowControls) {
        this.controls = controls
    }

    /**
     * Returns the window control surface for one managed window of an application.
     *
     * `None` means the application does not own a live window with that id: an unknown id, a closed
     * window, or a session the host registered itself. None of those may be answered with a control
     * object, because a caller cannot tell a refused request from an applied one.
     */
    public static func of(app: DesktopApplication, id: WindowId): ?ManagedWindow {
        match (app.managedWindow(id)) {
            case Some(controls) => Some(ManagedWindow(controls))
            case None => None
        }
    }

    public func windowId(): WindowId { controls.windowId() }

    /** Both sides must be positive; a zero or negative minimum is a caller error. */
    public func setMinimumSize(width: Int32, height: Int32): Unit {
        requirePositiveSize(width, height, "minimum")
        controls.setMinimumSize(width, height)
    }

    /** Both sides must be positive; a zero or negative maximum is a caller error. */
    public func setMaximumSize(width: Int32, height: Int32): Unit {
        requirePositiveSize(width, height, "maximum")
        controls.setMaximumSize(width, height)
    }

    public func minimize(): Unit { controls.minimize() }

    public func maximize(): Unit { controls.maximize() }

    /** Leaves a minimized, maximized or fullscreen window and returns it to a normal state. */
    public func restore(): Unit { controls.restore() }

    public func setFullscreen(fullscreen: Bool): Unit { controls.setFullscreen(fullscreen) }

    public func setBordered(bordered: Bool): Unit { controls.setBordered(bordered) }

    public func setResizable(resizable: Bool): Unit { controls.setResizable(resizable) }

    public func setAlwaysOnTop(onTop: Bool): Unit { controls.setAlwaysOnTop(onTop) }

    /**
     * Opacity in 0.0...1.0.
     *
     * The native window clamps out-of-range values, which would report success for a request that
     * did not land as asked. Refuse it here so the caller learns the value was wrong.
     */
    public func setOpacity(opacity: Float32): Unit {
        if (!(opacity >= 0.0 && opacity <= 1.0)) {
            throw IllegalArgumentException("managed window opacity must be within 0.0...1.0")
        }
        controls.setOpacity(opacity)
    }

    public func show(): Unit { controls.show() }

    public func hide(): Unit { controls.hide() }

    public func raise(): Unit { controls.raise() }

    public func setIcon(icon: Surface): Unit { controls.setIcon(icon) }

    public func position(): WindowPosition { controls.position() }

    /**
     * Moves this window to desktop coordinates.
     *
     * A frameless window loses the system title bar, so a client-drawn one has to move the window
     * itself; this is the call a drag performs.
     */
    public func moveTo(x: Int32, y: Int32): Unit { controls.moveTo(x, y) }

    /** Asks this window to close. The application still owns the close and its own cleanup. */
    public func requestClose(): Unit { controls.requestClose() }

    public func flags(): WindowFlags { controls.flags() }

    public func isMaximized(): Bool { controls.flags().maximized }

    private static func requirePositiveSize(width: Int32, height: Int32, kind: String): Unit {
        if (width <= 0 || height <= 0) {
            throw IllegalArgumentException(
                "managed window " + kind + " size must be positive on both sides")
        }
    }
}
