package chui.window

import sdl.{MouseButton, Rect, Surface, UiEvent, WindowId, WindowSpec}
import chui.desktop.{ClientWindowChromeStyle, DesktopApplication, WindowChromeControl,
    WindowChromePlacement}
import chui.core.{Label, VStack}

private func openProbeWindow(app: DesktopApplication, title: String,
    frameless!: Bool = false): WindowId {
    app.openWindow(WindowSpec(title, 320, 240, vsync: false, highDpi: false,
        supersample: 1, frameless: frameless), { => VStack { Label(title) } })
}

@Test
func managedWindowReachesEveryClientWindowControl(): Unit {
    let app = DesktopApplication()
    let id = openProbeWindow(app, "Controls")
    let window = ManagedWindow.of(app, id).getOrThrow()

    window.setMinimumSize(240, 180)
    window.setMaximumSize(1280, 960)
    window.minimize()
    window.maximize()
    window.restore()
    window.setFullscreen(true)
    window.setFullscreen(false)
    window.setBordered(true)
    window.setResizable(true)
    window.setAlwaysOnTop(true)
    window.setAlwaysOnTop(false)
    window.setOpacity(1.0)
    window.show()
    window.hide()
    window.show()
    window.raise()
    window.moveTo(40, 60)
    @Expect(window.windowId() == id)
    @Expect(app.windowFlags(id).isSome())
    app.close()
}

@Test
func managedWindowRefusesAnUnknownWindowId(): Unit {
    let app = DesktopApplication()
    @Expect(ManagedWindow.of(app, WindowId(9999)).isNone())
    @Expect(app.windowFlags(WindowId(9999)).isNone())
    app.close()
}

@Test
func managedWindowRefusesAClosedWindow(): Unit {
    let app = DesktopApplication()
    let id = openProbeWindow(app, "Closing")
    @Expect(ManagedWindow.of(app, id).isSome())
    @Expect(app.closeWindow(id))
    @Expect(ManagedWindow.of(app, id).isNone())
    app.close()
}

@Test
func managedWindowRejectsNonsensicalArgumentsInsteadOfClampingThem(): Unit {
    let app = DesktopApplication()
    let id = openProbeWindow(app, "Contracts")
    let window = ManagedWindow.of(app, id).getOrThrow()

    // The native window clamps these. A caller must learn the value was wrong, not read success
    // for a request that did not land as asked.
    var refusedMinimum = false
    try {
        window.setMinimumSize(0, 180)
    } catch (error: IllegalArgumentException) {
        refusedMinimum = true
    }
    @Expect(refusedMinimum)

    var refusedMaximum = false
    try {
        window.setMaximumSize(1280, -1)
    } catch (error: IllegalArgumentException) {
        refusedMaximum = true
    }
    @Expect(refusedMaximum)

    var refusedOpacity = false
    try {
        window.setOpacity(Float32(1.5))
    } catch (error: IllegalArgumentException) {
        refusedOpacity = true
    }
    @Expect(refusedOpacity)

    var refusedNegativeOpacity = false
    try {
        window.setOpacity(Float32(-0.1))
    } catch (error: IllegalArgumentException) {
        refusedNegativeOpacity = true
    }
    @Expect(refusedNegativeOpacity)

    // Nothing below asserts that an in-range value reaches the native window. This layer owns the
    // range contract, not platform capability: Windows refuses SDL_SetWindowOpacity(0.0) even
    // though the value is legal, and that refusal must stay visible instead of being hidden here.
    app.close()
}

@Test
func clientWindowChromeDrivesAManagedWindow(): Unit {
    let app = DesktopApplication()
    let id = openProbeWindow(app, "Chrome", frameless: true)
    let window = ManagedWindow.of(app, id).getOrThrow()
    let chrome = ClientWindowChrome(window)

    let frame = Rect(0.0, 0.0, 420.0, 300.0)
    match (chrome.style.placement) {
        case WindowChromePlacement.Trailing => @Expect(true)
        case _ => @Expect(false)
    }
    @Expect(chrome.contentFrame(frame).h < frame.h)
    @Expect(chrome.contentFrame(frame).y > frame.y)

    // A hidden placement keeps the whole frame for content and leaves no invisible hit area.
    let hidden = ClientWindowChrome(window,
        style: ClientWindowChromeStyle(placement: WindowChromePlacement.Hidden))
    @Expect(hidden.contentFrame(frame).h == frame.h)
    app.close()
}

@Test
func clientWindowChromeCancelsAControlGestureThatLeavesIt(): Unit {
    let app = DesktopApplication()
    let id = openProbeWindow(app, "Cancel", frameless: true)
    let window = ManagedWindow.of(app, id).getOrThrow()

    // A title-bar press captures the pointer, and SDL refuses SDL_CaptureMouse while no window has
    // input focus. Raising a window and draining the pump does not grant OS focus to a fixture that
    // never received a real click, so on such a platform this gesture cannot be driven at all.
    //
    // Skip with a reason instead of reporting a pass: a green result must never quietly mean the
    // cancel semantics were not exercised. The same shape already guards windowed-resize
    // assertions in sdl/src/window_backend_capability.cj.
    window.show()
    let _ = app.focusWindow(id)
    let _ = app.pump()
    if (!window.flags().inputFocus) {
        println("[chui.window] skipped: window has no input focus, so SDL_CaptureMouse cannot run; " +
            "title-bar cancel semantics were not exercised on this host")
        app.close()
        return
    }

    let chrome = ClientWindowChrome(window)
    let frame = Rect(0.0, 0.0, 420.0, 300.0)

    let close = chrome.style.controlRect(frame, WindowChromeControl.Close)
    let centerX = close.centerX()
    let centerY = close.centerY()

    // Press Close, leave the control, come back and release there. The gesture was cancelled
    // when it left, so releasing over the control again must not close the window.
    @Expect(chrome.handle(UiEvent.MouseDown(MouseButton.Left, centerX, centerY), frame))
    @Expect(chrome.handle(UiEvent.MouseMove(2.0, 280.0), frame))
    @Expect(chrome.handle(UiEvent.MouseMove(centerX, centerY), frame))
    @Expect(chrome.handle(UiEvent.MouseUp(MouseButton.Left, centerX, centerY), frame))
    @Expect(!ManagedWindow.of(app, id).isNone())

    // A press and release that never leaves the control still activates it.
    @Expect(chrome.handle(UiEvent.MouseDown(MouseButton.Left, centerX, centerY), frame))
    @Expect(chrome.handle(UiEvent.MouseUp(MouseButton.Left, centerX, centerY), frame))
    app.close()
}

@Test
func managedWindowAcceptsAnIcon(): Unit {
    let app = DesktopApplication()
    let id = openProbeWindow(app, "Icon")
    let window = ManagedWindow.of(app, id).getOrThrow()
    window.setIcon(Surface.create(16, 16))
    @Expect(window.windowId() == id)
    app.close()
}
