package chui.window

import sdl.{FontStyle, MouseButton, Pen, Rect, Renderer, UiEvent}
import sdl.input.Mouse
import chui.desktop.{ClientWindowChromeStyle, WindowChromeControl, WindowChromePlacement}

/**
 * Client-drawn title bar for one framework-managed native window.
 *
 * `chui.desktop.ClientWindowChrome` reaches window controls through a single-window `DesktopApp`,
 * so a multi-window application had no title bar it could drive. This class keeps the same geometry,
 * pointer-ownership and cancel semantics and reaches the same controls through a [ManagedWindow].
 *
 * Geometry and colors stay in [ClientWindowChromeStyle], so an application that already styles the
 * single-window chrome needs no second set of numbers.
 */
public class ClientWindowChrome {
    public let style: ClientWindowChromeStyle
    private let window: ManagedWindow
    private let controlPress = ChromePressState()
    private var dragging = false
    private var dragMouseX: Float32 = 0.0
    private var dragMouseY: Float32 = 0.0
    private var dragWindowX: Int32 = 0
    private var dragWindowY: Int32 = 0

    public init(window: ManagedWindow, style!: ClientWindowChromeStyle = ClientWindowChromeStyle()) {
        this.window = window
        this.style = style
    }

    public func contentFrame(frame: Rect): Rect {
        style.contentFrame(frame)
    }

    public func draw(renderer: Renderer, frame: Rect, title: String, pointerX: Float32, pointerY: Float32): Unit {
        let bar = style.titleBar(frame)
        if (bar.h <= 0.0) { return }
        renderer.fill(bar, style.background)
        renderer.strokeLine(bar.x, bar.bottom() - 0.5, bar.right(), bar.bottom() - 0.5,
            Pen(width: 1.0, color: style.border))
        let titleInset = style.padding + (style.controlSize + style.gap) * 3.0 + 8.0
        let titleX = match (style.placement) {
            case WindowChromePlacement.Leading => bar.x + titleInset
            case _ => bar.x + 13.0
        }
        renderer.fill(Rect(titleX - 8.0, bar.y + 9.0, 3.0, max(8.0, bar.h - 18.0)), style.accent)
        renderer.text(title, titleX, bar.y + (bar.h - 13.0) / 2.0 - 1.0, style.foreground,
            pointSize: 11.0, style: FontStyle(bold: true))
        drawControl(renderer, frame, WindowChromeControl.Minimize, pointerX, pointerY)
        drawControl(renderer, frame, WindowChromeControl.MaximizeRestore, pointerX, pointerY)
        drawControl(renderer, frame, WindowChromeControl.Close, pointerX, pointerY)
    }

    /**
     * Handles one pointer event against the title bar and reports whether it owned it.
     *
     * A press that starts on a control captures the pointer; moving off that control cancels the
     * gesture for good, so releasing back over it does not fire the window action. A press that starts
     * on empty title bar starts a client-owned drag.
     */
    public func handle(event: UiEvent, frame: Rect): Bool {
        match (event) {
            case UiEvent.MouseDown(MouseButton.Left, x, y) =>
                match (style.controlAt(frame, x, y)) {
                    case Some(control) =>
                        controlPress.begin(control)
                        Mouse.capture(true)
                        true
                    case None =>
                        if (!style.isDragRegion(frame, x, y)) { return false }
                        let mouse = Mouse.globalState()
                        let position = window.position()
                        dragMouseX = mouse.x
                        dragMouseY = mouse.y
                        dragWindowX = position.x
                        dragWindowY = position.y
                        dragging = true
                        Mouse.capture(true)
                        true
                }
            case UiEvent.MouseMove(x, y) =>
                if (dragging) {
                    let mouse = Mouse.globalState()
                    // A managed window has no single-window move helper; ask the window itself.
                    window.moveTo(
                        Int32(Float32(dragWindowX) + mouse.x - dragMouseX),
                        Int32(Float32(dragWindowY) + mouse.y - dragMouseY))
                    true
                } else if (controlPress.isActive()) {
                    controlPress.move(style.controlAt(frame, x, y))
                    true
                } else {
                    style.titleBar(frame).contains(x, y)
                }
            case UiEvent.PointerCancelled | UiEvent.WindowFocusChanged(false) =>
                let owned = dragging || controlPress.isActive()
                dragging = false
                let _ = controlPress.release(None)
                if (owned) { Mouse.capture(false) }
                owned
            case UiEvent.MouseUp(MouseButton.Left, x, y) =>
                let released = style.controlAt(frame, x, y)
                let hadControlPress = controlPress.isActive()
                let action = controlPress.release(released)
                if (hadControlPress) {
                    Mouse.capture(false)
                }
                if (dragging) {
                    dragging = false
                    Mouse.capture(false)
                    return true
                }
                match (action) {
                    case Some(control) => activate(control)
                    case None => ()
                }
                hadControlPress || style.titleBar(frame).contains(x, y)
            case _ => false
        }
    }

    private func activate(control: WindowChromeControl): Unit {
        match (control) {
            case WindowChromeControl.Minimize => window.minimize()
            case WindowChromeControl.MaximizeRestore =>
                if (window.isMaximized()) { window.restore() } else { window.maximize() }
            case WindowChromeControl.Close => window.requestClose()
        }
    }

    private func drawControl(
        renderer: Renderer,
        frame: Rect,
        control: WindowChromeControl,
        pointerX: Float32,
        pointerY: Float32
    ): Unit {
        let rect = style.controlRect(frame, control)
        if (rect.w <= 0.0) { return }
        let hovered = rect.contains(pointerX, pointerY)
        let held = controlPress.isHeld(control)
        if (held) {
            renderer.fillRoundedRect(rect, 3.0, style.pressed)
        } else if (hovered) {
            renderer.fillRoundedRect(rect, 3.0, match (control) {
                case WindowChromeControl.Close => style.closeHover
                case _ => style.hover
            })
        }
        let color = style.foreground
        let cx = rect.centerX()
        let cy = rect.centerY()
        match (control) {
            case WindowChromeControl.Minimize =>
                renderer.strokeLine(cx - 5.0, cy + 3.0, cx + 5.0, cy + 3.0,
                    Pen(width: 1.5, color: color))
            case WindowChromeControl.MaximizeRestore =>
                if (window.isMaximized()) {
                    renderer.strokeRoundedRect(Rect(cx - 4.0, cy - 3.0, 8.0, 7.0), 1.0,
                        Pen(width: 1.2, color: color))
                    renderer.strokeRoundedRect(Rect(cx - 2.0, cy - 5.0, 8.0, 7.0), 1.0,
                        Pen(width: 1.2, color: color))
                } else {
                    renderer.strokeRoundedRect(Rect(cx - 5.0, cy - 5.0, 10.0, 10.0), 1.0,
                        Pen(width: 1.3, color: color))
                }
            case WindowChromeControl.Close =>
                renderer.strokeLine(cx - 4.5, cy - 4.5, cx + 4.5, cy + 4.5,
                    Pen(width: 1.5, color: color))
                renderer.strokeLine(cx + 4.5, cy - 4.5, cx - 4.5, cy + 4.5,
                    Pen(width: 1.5, color: color))
        }
    }
}

/** Press ownership for one title-bar control; a gesture cancelled by leaving cannot re-arm. */
class ChromePressState {
    private var pressedControl: ?WindowChromeControl = None
    private var cancelled: Bool = false

    func begin(control: WindowChromeControl): Unit {
        pressedControl = Some(control)
        cancelled = false
    }

    func move(control: ?WindowChromeControl): Unit {
        if (pressedControl.isSome() && !sameControl(pressedControl, control)) {
            cancelled = true
        }
    }

    func release(control: ?WindowChromeControl): ?WindowChromeControl {
        let accepted = pressedControl.isSome() && !cancelled && sameControl(pressedControl, control)
        var action: ?WindowChromeControl = None
        if (accepted) {
            action = pressedControl
        }
        pressedControl = None
        cancelled = false
        action
    }

    func isActive(): Bool {
        pressedControl.isSome()
    }

    func isHeld(control: WindowChromeControl): Bool {
        !cancelled && sameControl(pressedControl, Some(control))
    }

    private func sameControl(left: ?WindowChromeControl, right: ?WindowChromeControl): Bool {
        match (left) {
            case Some(a) => match (right) {
                case Some(b) => sameConcreteControl(a, b)
                case None => false
            }
            case None => right.isNone()
        }
    }

    private func sameConcreteControl(left: WindowChromeControl, right: WindowChromeControl): Bool {
        match (left) {
            case WindowChromeControl.Minimize => match (right) {
                case WindowChromeControl.Minimize => true
                case _ => false
            }
            case WindowChromeControl.MaximizeRestore => match (right) {
                case WindowChromeControl.MaximizeRestore => true
                case _ => false
            }
            case WindowChromeControl.Close => match (right) {
                case WindowChromeControl.Close => true
                case _ => false
            }
        }
    }
}
