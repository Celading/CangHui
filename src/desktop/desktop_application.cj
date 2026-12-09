package chui.desktop

import sdl.WindowShapeReceipt

import std.collection.ArrayList
import chui.diagnostic.{GuardKitKind, guardKitEnabled, recordGuardKitEvent}
import chui.system.ApplicationShell
import sdl.{FrameInfo, GamepadButton, GamepadConnectionState, GamepadDevice, Key, MouseButton, Rect,
    SdlEventEnvelope, SdlRuntime, SdlWindow, Surface, UiEvent, WindowFlags, WindowId, WindowMetrics,
    WindowPosition, WindowSpec, WindowScaleSettings, gamepadButtonName, pointerEventToLegacyUiEvent}

import chui.core.{SemanticActionHandler, SemanticActionReceipt, SemanticActionRequest,
    SemanticInteractionPolicy, SemanticRuntime, SemanticRuntimeLimits, SemanticTreeDiff,
    SemanticTreeSnapshot, StateStore, Theme, UiContext, Widget, buildRoot, drawTooltip,
    withActiveSemanticRuntime, UiOwnerQueue, UiTaskPolicy, UiTaskScope, currentStateStore,
    rememberUiTaskScope}

/**
 * The window controls one framework-managed native window exposes to a host.
 *
 * A managed session keeps its `SdlWindow` private, so these are the only window controls a
 * multi-window application can reach. Every one of them already exists on the native window;
 * this interface makes them reachable by `WindowId` instead of adding platform capability.
 * An unmanaged or closed window yields `None` rather than a control surface that would
 * silently do nothing.
 */
public interface ManagedWindowControls {
    func windowId(): WindowId
    func setMinimumSize(width: Int32, height: Int32): Unit
    func setMaximumSize(width: Int32, height: Int32): Unit
    func minimize(): Unit
    func maximize(): Unit
    func restore(): Unit
    func setFullscreen(fullscreen: Bool): Unit
    func setBordered(bordered: Bool): Unit
    func setResizable(resizable: Bool): Unit
    func setAlwaysOnTop(onTop: Bool): Unit
    func setOpacity(opacity: Float32): Unit
    func show(): Unit
    func hide(): Unit
    func raise(): Unit
    func setIcon(icon: Surface): Unit
    func position(): WindowPosition
    func moveTo(x: Int32, y: Int32): Unit
    func requestClose(): Unit
    func flags(): WindowFlags
}

/** One independently-owned desktop scene attached to a stable native window identity. */
public interface DesktopWindowSession {
    func windowId(): WindowId
    func dispatch(event: UiEvent): Bool
    func requestClose(): Unit
}

/** Optional event-time metadata port; legacy sessions keep their UiEvent-only contract. */
public interface DesktopWindowInputSession {
    func dispatchInput(event: UiEvent, modifierMask: ?UInt16): Bool
}

public struct WindowDispatchReceipt {
    public let ok: Bool
    public let code: String
    public let target: ?WindowId
    public let consumed: Bool
    public let applicationCloseRequested: Bool
    public let detail: String

    public init(
        ok: Bool,
        code: String,
        target: ?WindowId,
        consumed!: Bool = false,
        applicationCloseRequested!: Bool = false,
        detail!: String = ""
    ) {
        this.ok = ok
        this.code = code
        this.target = target
        this.consumed = consumed
        this.applicationCloseRequested = applicationCloseRequested
        this.detail = detail
    }
}

/**
 * Wait for the managed multi-window loop when nothing was drawn.
 *
 * Matches the single-window idle poll: one display interval keeps an idle pass nearly free while
 * still servicing input and posted owner work within a frame.
 */
private let IDLE_MANAGED_LOOP_MS = UInt32(16)

/** Result of one non-blocking build/layout/draw/present pass for a managed window. */
public struct DesktopWindowStepReceipt {
    public let windowId: WindowId
    public let rendered: Bool
    public let closeRequested: Bool
    public let nativeChildSurfaceCount: Int64
    public let sharedFrameSurfaceCount: Int64
    public let detail: String

    public init(
        windowId: WindowId,
        rendered: Bool,
        closeRequested: Bool,
        nativeChildSurfaceCount!: Int64 = 0,
        sharedFrameSurfaceCount!: Int64 = 0,
        detail!: String = ""
    ) {
        this.windowId = windowId
        this.rendered = rendered
        this.closeRequested = closeRequested
        this.nativeChildSurfaceCount = nativeChildSurfaceCount
        this.sharedFrameSurfaceCount = sharedFrameSurfaceCount
        this.detail = detail
    }
}

/** Window-local state proves that focus, overlays, pointer capture and 3D registration do not leak. */
public struct DesktopWindowStateReceipt {
    public let windowId: WindowId
    public let logicalWidth: Int32
    public let logicalHeight: Int32
    public let focusId: String
    public let overlayCount: Int64
    public let pointerCaptureId: String
    public let nativeChildSurfaceCount: Int64
    public let sharedFrameSurfaceCount: Int64
    public let closeRequested: Bool
    public let displayScale: Float32
    public let transformRevision: UInt64

    public init(
        windowId: WindowId,
        logicalWidth: Int32,
        logicalHeight: Int32,
        focusId: String,
        overlayCount: Int64,
        pointerCaptureId: String,
        nativeChildSurfaceCount: Int64,
        sharedFrameSurfaceCount: Int64,
        closeRequested: Bool,
        displayScale!: Float32 = 1.0,
        transformRevision!: UInt64 = UInt64(1)
    ) {
        this.windowId = windowId
        this.logicalWidth = logicalWidth
        this.logicalHeight = logicalHeight
        this.focusId = focusId
        this.overlayCount = overlayCount
        this.pointerCaptureId = pointerCaptureId
        this.nativeChildSurfaceCount = nativeChildSurfaceCount
        this.sharedFrameSurfaceCount = sharedFrameSurfaceCount
        this.closeRequested = closeRequested
        this.displayScale = displayScale
        this.transformRevision = transformRevision
    }
}

private class RoutedGamepadState {
    let gamepadId: UInt32
    var device: GamepadDevice
    var owner: ?WindowId
    var connected: Bool = false
    let pressed = ArrayList<GamepadButton>()
    let suppressedUntilUp = ArrayList<GamepadButton>()

    init(device: GamepadDevice, owner: ?WindowId) {
        this.gamepadId = device.id
        this.device = device
        this.owner = owner
    }
}

/**
 * Pure registry and routing contract. Native events keep their window ID; process-global gamepad
 * events are assigned to the focused window and remain there until disconnect or focus transfer.
 */
protected class WindowRegistry {
    private let sessions = ArrayList<DesktopWindowSession>()
    private let gamepads = ArrayList<RoutedGamepadState>()
    private var active: ?WindowId = None

    public func register(session: DesktopWindowSession): Bool {
        let id = session.windowId()
        if (findSession(id).isSome()) { return false }
        sessions.add(session)
        if (active.isNone()) { active = Some(id) }
        true
    }

    public func unregister(id: WindowId): Bool {
        let index = match (findSessionIndex(id)) {
            case Some(value) => value
            case None => return false
        }
        let replacement = match (active) {
            case Some(current) => if (current == id) {
                remainingWindowExcluding(id)
            } else {
                Some(current)
            }
            case None => None<WindowId>
        }
        transferWindowGamepads(id, replacement)
        sessions.remove(at: index)
        active = replacement
        true
    }

    public func sessionCount(): Int64 { sessions.size }

    public func activeWindow(): ?WindowId { active }

    public func setActiveWindow(id: WindowId): Bool {
        if (findSession(id).isNone()) { return false }
        match (active) {
            case Some(previous) => if (previous == id) { return true }
            case None => ()
        }
        transferAllGamepads(Some(id))
        active = Some(id)
        true
    }

    public func dispatch(envelope: SdlEventEnvelope): WindowDispatchReceipt {
        match (envelope.windowId) {
            case Some(id) => if (isProcessGlobalGamepadEvent(envelope.event)) {
                return WindowDispatchReceipt(false, "process-global-event-has-window-id", Some(id))
            }
            case None => ()
        }
        match (envelope.event) {
            case UiEvent.Quit =>
                requestAllClose()
                return WindowDispatchReceipt(true, "application-close-requested", None,
                    applicationCloseRequested: true)
            case _ => ()
        }
        match (envelope.windowId) {
            case Some(id) => return dispatchWindowEvent(id, envelope.event, envelope.modifierMask)
            case None => return dispatchGlobalEvent(envelope.event)
        }
    }

    public func requestAllClose(): Unit {
        for (session in sessions.toArray()) { session.requestClose() }
    }

    private func dispatchWindowEvent(id: WindowId, event: UiEvent, modifierMask: ?UInt16): WindowDispatchReceipt {
        let session = match (findSession(id)) {
            case Some(value) => value
            case None => return WindowDispatchReceipt(false, "window-not-registered", Some(id))
        }
        match (event) {
            case UiEvent.WindowFocusChanged(true) =>
                let consumed = dispatchSessionInput(session, event, modifierMask)
                let _ = setActiveWindow(id)
                return WindowDispatchReceipt(true, "window-event-dispatched", Some(id), consumed: consumed)
            case UiEvent.WindowFocusChanged(false) =>
                let consumed = dispatchSessionInput(session, event, modifierMask)
                match (active) {
                    case Some(current) => if (current == id) {
                        transferWindowGamepads(id, None)
                        active = None
                    }
                    case None => ()
                }
                return WindowDispatchReceipt(true, "window-event-dispatched", Some(id), consumed: consumed)
            case UiEvent.WindowCloseRequested =>
                session.requestClose()
                return WindowDispatchReceipt(true, "window-close-requested", Some(id))
            case UiEvent.WindowDestroyed =>
                let consumed = dispatchSessionInput(session, event, modifierMask)
                let _ = unregister(id)
                return WindowDispatchReceipt(true, "window-destroyed", Some(id), consumed: consumed)
            case _ => ()
        }
        let consumed = dispatchSessionInput(session, event, modifierMask)
        WindowDispatchReceipt(true, "window-event-dispatched", Some(id), consumed: consumed)
    }

    private func dispatchSessionInput(session: DesktopWindowSession, event: UiEvent, mask: ?UInt16): Bool {
        match (session as DesktopWindowInputSession) {
            case Some(input) => input.dispatchInput(event, mask)
            case None => session.dispatch(event)
        }
    }

    private func dispatchGlobalEvent(event: UiEvent): WindowDispatchReceipt {
        match (event) {
            case UiEvent.GamepadConnectionChanged(device, GamepadConnectionState.Disconnected) =>
                disconnectGamepad(device, event)
            case UiEvent.GamepadConnectionChanged(device, GamepadConnectionState.Connected) =>
                connectGamepad(device, event)
            case UiEvent.GamepadConnectionChanged(device, _) =>
                dispatchConnectedGamepad(device.id, event, "gamepad-connection")
            case UiEvent.GamepadAxisMotion(deviceId, _, _) =>
                dispatchConnectedGamepad(deviceId, event, "gamepad-event")
            case UiEvent.GamepadButtonDown(deviceId, button) =>
                gamepadButtonDown(deviceId, button, event)
            case UiEvent.GamepadButtonUp(deviceId, button) =>
                gamepadButtonUp(deviceId, button, event)
            case _ => dispatchToOptional(active, event, "active-window-event")
        }
    }

    private func isProcessGlobalGamepadEvent(event: UiEvent): Bool {
        match (event) {
            case UiEvent.GamepadConnectionChanged(_, _) => true
            case UiEvent.GamepadAxisMotion(_, _, _) => true
            case UiEvent.GamepadButtonDown(_, _) => true
            case UiEvent.GamepadButtonUp(_, _) => true
            case _ => false
        }
    }

    private func connectGamepad(device: GamepadDevice, event: UiEvent): WindowDispatchReceipt {
        let value = match (findGamepad(device.id)) {
            case Some(existing) => existing
            case None =>
                let created = RoutedGamepadState(device, active)
                gamepads.add(created)
                created
        }
        value.device = device
        value.connected = true
        if (value.owner.isNone()) { value.owner = active }
        dispatchToOptional(value.owner, event, "gamepad-connected")
    }

    private func disconnectGamepad(device: GamepadDevice, event: UiEvent): WindowDispatchReceipt {
        let value = match (findGamepad(device.id)) {
            case Some(existing) => existing
            case None => return WindowDispatchReceipt(false, "gamepad-not-connected", None)
        }
        value.device = device
        releasePressedButtons(value)
        let target = value.owner
        value.owner = None
        value.connected = false
        let receipt = dispatchToOptional(target, event, "gamepad-disconnected")
        removeGamepad(device.id)
        receipt
    }

    private func dispatchConnectedGamepad(
        deviceId: UInt32,
        event: UiEvent,
        code: String
    ): WindowDispatchReceipt {
        let value = match (findGamepad(deviceId)) {
            case Some(existing) where existing.connected => existing
            case _ => return WindowDispatchReceipt(false, "gamepad-not-connected", None)
        }
        dispatchToOptional(value.owner, event, code)
    }

    private func gamepadButtonDown(
        deviceId: UInt32,
        button: GamepadButton,
        event: UiEvent
    ): WindowDispatchReceipt {
        let value = match (findGamepad(deviceId)) {
            case Some(existing) where existing.connected => existing
            case _ => return WindowDispatchReceipt(false, "gamepad-not-connected", None)
        }
        removeButton(value.suppressedUntilUp, button)
        if (!containsButton(value.pressed, button)) { value.pressed.add(button) }
        dispatchToOptional(value.owner, event, "gamepad-event")
    }

    private func gamepadButtonUp(
        deviceId: UInt32,
        button: GamepadButton,
        event: UiEvent
    ): WindowDispatchReceipt {
        let value = match (findGamepad(deviceId)) {
            case Some(existing) where existing.connected => existing
            case _ => return WindowDispatchReceipt(false, "gamepad-not-connected", None)
        }
        if (removeButton(value.suppressedUntilUp, button)) {
            return WindowDispatchReceipt(true, "gamepad-release-suppressed", value.owner)
        }
        if (!containsButton(value.pressed, button)) {
            return WindowDispatchReceipt(false, "gamepad-button-not-pressed", value.owner)
        }
        let receipt = dispatchToOptional(value.owner, event, "gamepad-event")
        let _ = removeButton(value.pressed, button)
        receipt
    }

    private func dispatchToOptional(target: ?WindowId, event: UiEvent, code: String): WindowDispatchReceipt {
        match (target) {
            case Some(id) =>
                match (findSession(id)) {
                    case Some(session) => WindowDispatchReceipt(true, code, Some(id),
                        consumed: session.dispatch(event))
                    case None => WindowDispatchReceipt(false, "window-not-registered", Some(id))
                }
            case None => WindowDispatchReceipt(false, "no-active-window", None)
        }
    }

    private func findSession(id: WindowId): ?DesktopWindowSession {
        for (session in sessions) {
            if (session.windowId() == id) { return Some(session) }
        }
        None
    }

    private func findSessionIndex(id: WindowId): ?Int64 {
        var index: Int64 = 0
        while (index < sessions.size) {
            if (sessions[index].windowId() == id) { return Some(index) }
            index += 1
        }
        None
    }

    private func remainingWindowExcluding(id: WindowId): ?WindowId {
        var index = sessions.size - 1
        while (index >= 0) {
            let candidate = sessions[index].windowId()
            if (candidate != id) { return Some(candidate) }
            index -= 1
        }
        None
    }

    private func findGamepad(gamepadId: UInt32): ?RoutedGamepadState {
        for (value in gamepads) {
            if (value.gamepadId == gamepadId) { return Some(value) }
        }
        None
    }

    private func transferAllGamepads(target: ?WindowId): Unit {
        for (value in gamepads) {
            if (value.connected && !sameWindow(value.owner, target)) {
                transferGamepad(value, target)
            }
        }
    }

    private func transferWindowGamepads(id: WindowId, target: ?WindowId): Unit {
        for (value in gamepads) {
            match (value.owner) {
                case Some(owner) => if (owner == id && !sameWindow(value.owner, target)) {
                    transferGamepad(value, target)
                }
                case None => ()
            }
        }
    }

    private func transferGamepad(value: RoutedGamepadState, target: ?WindowId): Unit {
        let previous = value.owner
        releasePressedButtons(value)
        value.owner = None
        let _ = dispatchToOptional(previous,
            UiEvent.GamepadConnectionChanged(value.device, GamepadConnectionState.Disconnected),
            "gamepad-focus-disconnected")
        value.owner = target
        match (target) {
            case Some(_) =>
                let _ = dispatchToOptional(target,
                    UiEvent.GamepadConnectionChanged(value.device, GamepadConnectionState.Connected),
                    "gamepad-focus-connected")
            case None => ()
        }
    }

    private func releasePressedButtons(value: RoutedGamepadState): Unit {
        let previous = value.owner
        for (button in value.pressed.toArray()) {
            if (!containsButton(value.suppressedUntilUp, button)) {
                value.suppressedUntilUp.add(button)
            }
            let _ = dispatchToOptional(previous,
                UiEvent.GamepadButtonUp(value.gamepadId, button), "gamepad-focus-button-up")
        }
        value.pressed.clear()
    }

    private func removeGamepad(gamepadId: UInt32): Unit {
        var index: Int64 = gamepads.size - 1
        while (index >= 0) {
            if (gamepads[index].gamepadId == gamepadId) { gamepads.remove(at: index) }
            index -= 1
        }
    }

    private func sameWindow(first: ?WindowId, second: ?WindowId): Bool {
        match ((first, second)) {
            case (Some(left), Some(right)) => left == right
            case (None, None) => true
            case _ => false
        }
    }

    private func containsButton(values: ArrayList<GamepadButton>, button: GamepadButton): Bool {
        let code = gamepadButtonName(button)
        for (value in values) {
            if (gamepadButtonName(value) == code) { return true }
        }
        false
    }

    private func removeButton(values: ArrayList<GamepadButton>, button: GamepadButton): Bool {
        let code = gamepadButtonName(button)
        var index: Int64 = values.size - 1
        while (index >= 0) {
            if (gamepadButtonName(values[index]) == code) {
                values.remove(at: index)
                return true
            }
            index -= 1
        }
        false
    }
}

/**
 * Owns the terminal shared-frame outcome around the renderer transaction. A renderer failure must
 * release provider frames as executor-failed before outer window cleanup can observe them.
 */
protected func executeManagedSharedFrameTerminal(
    ctx: UiContext,
    renderAndPresent: () -> Unit
): String {
    try {
        renderAndPresent()
    } catch (error: Exception) {
        let _ = ctx.finishSharedFrameSurfaces("executor-failed")
        throw error
    }
    let outcome = if (ctx.sharedFrameCompositionSucceeded()) {
        "presented"
    } else if (ctx.nativeChildFrameSurfaceCount() > 0) {
        // Scene3DView registers its established native-child path as soon as a shared-frame
        // upload/sample fails. Preserve that truthful terminal outcome instead of reporting an
        // executor failure after the fallback surface has already taken ownership.
        "fallback"
    } else {
        "executor-failed"
    }
    if (!ctx.finishSharedFrameSurfaces(outcome)) {
        throw IllegalStateException("managed window shared-frame release failed")
    }
    outcome
}

/**
 * A real window-local scene. Every instance owns its SDL window, renderer-backed context, state
 * store and current declarative tree. Keeping one UiContext per window is what isolates focus,
 * overlays, pressed/drag capture and Scene3D surface registration.
 */
private class ManagedDesktopWindowSession <: DesktopWindowSession & DesktopWindowInputSession & ManagedWindowControls & Resource {
    private let window: SdlWindow
    /**
     * The backend captured while this window was alive.
     *
     * SDL reports the current video driver from process-global state that is cleared when video
     * shuts down, so a lookup after the window closes returns an empty string. Callers that need
     * to explain why a window operation failed would then see "no backend" instead of "a backend
     * that cannot do this". Capture it once, while the answer is real.
     */
    private let capturedVideoDriver: String
    private let ctx: UiContext
    private let inputAnchor = TextInputAnchorState()
    private let stateStore = StateStore()
    private let uiOwnerQueue = UiOwnerQueue()
    private let semanticActionRouter: DesktopSemanticActionRouter
    private let semanticRuntime: SemanticRuntime
    private var semanticAccessibility: ?DesktopSemanticAccessibility = None
    private let body: () -> Unit
    private var currentWidget: ?Widget = None
    private var captureRequest: ?DesktopCaptureRequest = None
    private var captureFrames: UInt64 = 0
    private var captureDone: Bool = false
    private var previousTick: UInt64
    private var wantsClose: Bool = false
    private var closed: Bool = false
    // Set after the first completed pass so an opt-in idle policy can never skip a window that has
    // not drawn yet, which would leave it blank forever.
    private var hasStepped: Bool = false

    init(
        spec: WindowSpec,
        theme: Theme,
        fontScale: Float32,
        body: () -> Unit,
        semanticWindowId: String,
        semanticPolicy: SemanticInteractionPolicy,
        semanticLimits: SemanticRuntimeLimits,
        onSemanticAction: SemanticActionHandler,
        accessibility: ?DesktopAccessibilityFactory
    ) {
        if (fontScale <= 0.0) {
            throw IllegalArgumentException("managed desktop window fontScale must be greater than zero")
        }
        // SemanticRuntime owns the identifier contract. Run the same constructor validation
        // before acquiring an SDL window so malformed public input cannot strand native state.
        if (!semanticWindowId.isEmpty()) {
            let _ = SemanticRuntime(
                semanticWindowId,
                policy: semanticPolicy,
                limits: semanticLimits,
                handler: onSemanticAction)
        }
        this.window = SdlWindow(spec, textInput: false)
        this.capturedVideoDriver = this.window.videoDriver()
        this.ctx = UiContext(window.renderer, theme)
        this.ctx.displayScale = window.scale
        this.ctx.fontScale = fontScale
        let resolvedSemanticWindowId = if (semanticWindowId.isEmpty()) {
            "window-${window.id.toString()}"
        } else {
            semanticWindowId
        }
        let actionRouter = DesktopSemanticActionRouter(this.ctx, fallback: onSemanticAction)
        this.semanticActionRouter = actionRouter
        this.semanticRuntime = SemanticRuntime(
            resolvedSemanticWindowId,
            policy: semanticPolicy,
            limits: semanticLimits,
            handler: {request => actionRouter.dispatch(request)})
        this.body = body
        this.previousTick = window.ticks()
        try {
            if (let Some(factory) <- accessibility) {
                semanticAccessibility = Some(DesktopSemanticAccessibility(resolvedSemanticWindowId,
                    factory(resolvedSemanticWindowId, spec.title), uiOwnerQueue,
                    {request => semanticRuntime.dispatch(request)}))
            }
        } catch (error: Exception) { window.close(); throw error }
    }

    public func windowId(): WindowId { window.id }

    func semanticWindowId(): String { semanticRuntime.windowId }

    func armCapture(request: DesktopCaptureRequest): Unit {
        captureRequest = Some(request)
        captureFrames = 0
    }

    func captureCompleted(): Bool { captureDone }

    public func requestClose(): Unit { wantsClose = true }

    func closeRequested(): Bool { wantsClose || ctx.shouldClose || closed }

    public func isClosed(): Bool { closed }

    func ownsBuild(store: StateStore): Bool {
        !closed && refEq((store as Object).getOrThrow(), (stateStore as Object).getOrThrow())
    }

    func rememberTaskScope(key: String, policy: UiTaskPolicy): UiTaskScope {
        rememberUiTaskScope(key, uiOwnerQueue, policy: policy)
    }

    /** Builds and presents exactly one frame, then returns immediately. */
    func step(): DesktopWindowStepReceipt {
        if (closed || wantsClose || ctx.shouldClose) {
            return DesktopWindowStepReceipt(window.id, false, true, detail: "close-requested")
        }
        if (let Some(native) <- semanticAccessibility) {
            native.updateGeometry(window)
            native.service(window.windowFlags().inputFocus)
        }
        let _ = uiOwnerQueue.drain()
        // An apply callback may close this window or the entire application. Never touch
        // its released renderer or rebuild its disposed StateStore after that callback.
        if (closed || wantsClose || ctx.shouldClose) {
            return DesktopWindowStepReceipt(window.id, false, true, detail: "closed-during-owner-work")
        }
        let currentTick = window.ticks()
        let delta = if (currentTick >= previousTick) { currentTick - previousTick } else { UInt64(0) }
        previousTick = currentTick
        ctx.frame = FrameInfo(currentTick, delta)
        ctx.viewportWidth = Float32(window.width)
        ctx.viewportHeight = Float32(window.height)

        let widget = buildRoot(body, stateStore)
        currentWidget = Some(widget)
        ctx.adoptFocusRing(stateStore.focusRing())
        semanticActionRouter.bind(widget)
        // Scene3DView registers only against this window's frame-local context during layout.
        ctx.beginFrameSurfaceRegistration()
        let layoutRevision = window.currentMetrics().transformRevision
        widget.layout(ctx, Rect(0.0, 0.0, Float32(window.width), Float32(window.height)))
        let _ = widget.handle(ctx, UiEvent.Frame(ctx.frame))
        if (layoutRevision != window.currentMetrics().transformRevision) {
            applyWindowMetrics(window.currentMetrics())
            ctx.beginFrameSurfaceRegistration()
            widget.layout(ctx, Rect(0.0, 0.0, Float32(window.width), Float32(window.height)))
        }

        ctx.beginSharedFrameCompositionAttempt()
        let sharedOutcome = executeManagedSharedFrameTerminal(ctx, { =>
            ctx.syncThemeResources()
            ctx.renderer.beginScene(Float32(window.width), Float32(window.height), ctx.theme.bg)
            ctx.clearTooltip()
            ctx.clearActiveOverlay()
            ctx.clearTextInputAnchor()
            ctx.clearEditingBackClaim()
            semanticRuntime.beginFrame()
            try {
                withActiveSemanticRuntime(semanticRuntime, { =>
                    widget.draw(ctx)
                    ctx.drawInkRipples()
                    if (!ctx.hasOverlay()) {
                        drawTooltip(ctx, Float32(window.width), Float32(window.height))
                    }
                    ctx.drawActiveOverlay()
                })
                let _ = semanticRuntime.commitFrame()
                if (let Some(native) <- semanticAccessibility) {
                    native.updateGeometry(window)
                    native.publish(semanticRuntime.snapshot())
                }
            } catch (error: Exception) {
                semanticRuntime.cancelFrame()
                throw error
            }
            applyTextInputAnchor()
            ctx.renderer.endScene()
            var captured = false
            if (let Some(request) <- captureRequest) {
                captureFrames += 1
                if (captureFrames >= request.settleFrames && !captureDone) {
                    writeDesktopCapture(ctx.renderer, request.path)
                    recordDesktopCaptureSelection(semanticRuntime.windowId)
                    captured = true
                }
            }
            ctx.renderer.present()
            if (captured) { captureDone = true }
        })
        if (ctx.shouldClose) { wantsClose = true }
        hasStepped = true
        DesktopWindowStepReceipt(
            window.id,
            true,
            closeRequested(),
            nativeChildSurfaceCount: ctx.nativeChildFrameSurfaceCount(),
            sharedFrameSurfaceCount: ctx.sharedFrameSurfaceCount(),
            detail: if (sharedOutcome == "presented") {
                "presented"
            } else {
                "presented-with-shared-frame-failure"
            })
    }

    /** Routes one already-window-scoped event against this window's current tree. */
    public func dispatch(rawEvent: UiEvent): Bool {
        dispatchInput(rawEvent, None)
    }

    public func dispatchInput(rawEvent: UiEvent, modifierMask: ?UInt16): Bool {
        ctx.withEventModifiers(modifierMask, {=> dispatchScopedInput(rawEvent) })
    }

    private func dispatchScopedInput(rawEvent: UiEvent): Bool {
        if (closed) { return false }
        let event = window.normalizeWindowEvent(rawEvent)
        match (event) {
            case UiEvent.WindowDestroyed => wantsClose = true
            case _ => ()
        }
        dispatchLogicalInput(event)
    }

    // Script coordinates already use this window's UI space; do not normalize twice
    // or replace the modifier scope established by the shared script runner.
    private func dispatchLogicalInput(event: UiEvent): Bool {
        if (closed) { return false }
        let widget = match (currentWidget) {
            case Some(value) => value
            case None => return false
        }
        preparePointer(event)
        let consumed = routeEvent(widget, event)
        completePointer(event)
        if (ctx.shouldClose) { wantsClose = true }
        consumed
    }

    @When[debug]
    func executeDebugUi(runner: DebugUiScriptRunner): Unit {
        let widget = currentWidget.getOrThrow()
        runner.observe(widget, ctx, window.width, window.height, windowId: semanticRuntime.windowId)
        runner.executeNext(ctx, {event => let _ = dispatchLogicalInput(event)})
    }

    func focusNativeWindow(): Unit { window.raiseWindow() }

    func setScaling(settings: WindowScaleSettings): Unit {
        applyWindowMetrics(window.setScaling(settings))
    }

    func setCornerRadius(radius: Float32): WindowShapeReceipt {
        let result = window.setCornerRadius(radius)
        ctx.requestFrame()
        result
    }

    func setSize(width: Int32, height: Int32): Unit {
        window.setSize(width, height)
        applyWindowMetrics(window.currentMetrics())
    }

    func setNativePosition(x: Int32, y: Int32): Unit {
        window.setPosition(x, y)
    }

    func nativePosition(): WindowPosition { window.position() }

    // ManagedWindowControls. The native window already owns every one of these; a managed session
    // keeps them reachable so a multi-window application is not reduced to fewer controls than a
    // single-window one. Argument contracts are validated in chui.window, not silently clamped here.
    public func setMinimumSize(width: Int32, height: Int32): Unit {
        window.setMinimumSize(width, height)
    }

    public func setMaximumSize(width: Int32, height: Int32): Unit {
        window.setMaximumSize(width, height)
    }

    public func minimize(): Unit { window.minimize() }

    public func maximize(): Unit { window.maximize() }

    public func restore(): Unit { window.restore() }

    public func setFullscreen(fullscreen: Bool): Unit { window.setFullscreen(fullscreen) }

    public func setBordered(bordered: Bool): Unit { window.setBordered(bordered) }

    public func setResizable(resizable: Bool): Unit { window.setResizable(resizable) }

    public func setAlwaysOnTop(onTop: Bool): Unit { window.setAlwaysOnTop(onTop) }

    public func setOpacity(opacity: Float32): Unit { window.setOpacity(opacity) }

    public func show(): Unit { window.show() }

    public func hide(): Unit { window.hide() }

    public func raise(): Unit { window.raiseWindow() }

    public func setIcon(icon: Surface): Unit { window.setIcon(icon) }

    public func position(): WindowPosition { window.position() }

    public func moveTo(x: Int32, y: Int32): Unit { window.setPosition(x, y) }

    // requestClose() is already declared by DesktopWindowSession and satisfies the seam.

    public func flags(): WindowFlags { window.windowFlags() }

    func syncNativeState(): Unit {
        window.sync()
        applyWindowMetrics(window.refreshDisplayScale())
    }

    func delay(ms: UInt32): Unit { window.delay(ms) }

    func currentTicks(): UInt64 { window.ticks() }

    /** True when owner work is queued for this window's UI thread. */
    func hasPendingOwnerWork(): Bool { uiOwnerQueue.hasPending() }

    /** True once this window has completed its first pass. */
    func hasEverStepped(): Bool { hasStepped }

    func markStepped(): Unit { hasStepped = true }

    /**
     * Waits out the remainder of one display interval.
     *
     * Only an idle pass needs this: a pass that presented already blocked on the display, so adding
     * a sleep there would halve an uncapped loop. Without any wait an idle `run()` polls at 1000 Hz
     * and holds a core for nothing.
     */
    func delayIdle(loopStart: UInt64): Unit {
        let elapsed = tickDelta(loopStart, window.ticks())
        let budget = UInt64(IDLE_MANAGED_LOOP_MS)
        if (elapsed < budget) {
            window.delay(UInt32(budget - elapsed))
        }
    }

    /** The backend this session's window actually initialized. */
    func videoDriver(): String {
        let live = window.videoDriver()
        if (!live.isEmpty()) { live } else { capturedVideoDriver }
    }

    func stateReceipt(): DesktopWindowStateReceipt {
        let capture = if (!ctx.dragId.isEmpty()) { ctx.dragId } else { ctx.pressedId }
        DesktopWindowStateReceipt(
            window.id,
            window.width,
            window.height,
            ctx.focusId,
            ctx.overlayCount(),
            capture,
            ctx.nativeChildFrameSurfaceCount(),
            ctx.sharedFrameSurfaceCount(),
            closeRequested(),
            displayScale: ctx.displayScale,
            transformRevision: ctx.inputTransformRevision)
    }

    func semanticSnapshot(): SemanticTreeSnapshot { semanticRuntime.snapshot() }

    func semanticDiff(previous: SemanticTreeSnapshot): SemanticTreeDiff {
        semanticRuntime.diff(previous)
    }

    func dispatchSemanticAction(request: SemanticActionRequest): SemanticActionReceipt {
        semanticRuntime.dispatch(request)
    }

    public func close(): Unit {
        if (closed) { return }
        closed = true
        wantsClose = true
        try {
            if (let Some(native) <- semanticAccessibility) { native.close() }
        } finally {
            let _ = uiOwnerQueue.close(reason: "managed desktop window closed")
            let _ = ctx.finishSharedFrameSurfaces("abandoned")
            semanticActionRouter.clear()
            stateStore.clear()
            window.close()
            currentWidget = None
        }
    }

    private func routeEvent(widget: Widget, event: UiEvent): Bool {
        match (event) {
            case UiEvent.Quit => ctx.requestClose(); true
            case UiEvent.WindowCloseRequested => ctx.requestClose(); true
            case UiEvent.WindowDestroyed => ctx.requestClose(); true
            case UiEvent.WindowResized(width, height) =>
                window.updateLogicalSize(width, height)
                inputAnchor.invalidate()
                widget.handle(ctx, event)
            case UiEvent.WindowPixelSizeChanged(width, height) =>
                window.updatePixelSize(width, height)
                inputAnchor.invalidate()
                widget.handle(ctx, event)
            case UiEvent.WindowDisplayScaleChanged =>
                applyWindowMetrics(window.refreshDisplayScale())
                widget.handle(ctx, UiEvent.WindowMetricsChanged(window.currentMetrics()))
            case UiEvent.WindowMetricsChanged(metrics) =>
                applyWindowMetrics(metrics)
                // Managed events are dispatched before the next build; following input
                // must not hit the previous-size tree with newly normalized coordinates.
                ctx.beginFrameSurfaceRegistration()
                widget.layout(ctx, Rect(0.0, 0.0, Float32(window.width), Float32(window.height)))
                widget.handle(ctx, event)
            case UiEvent.Pointer(pointer) =>
                ctx.lastPointerEvent = Some(pointer)
                let legacy = pointerEventToLegacyUiEvent(pointer)
                preparePointer(legacy)
                let consumed = routeEvent(widget, legacy)
                completePointer(legacy)
                consumed
            case UiEvent.DeviceRotationChanged(rotation) =>
                ctx.updateDeviceRotation(rotation)
                widget.handle(ctx, event)
            case UiEvent.WindowFocusChanged(false) =>
                inputAnchor.invalidate()
                ctx.setKeyboardWindowActive(false)
                let _ = ctx.cancelPointerInteraction(widget)
                // Modal content belongs to the overlay, not the placeholder in the tree.
                if (ctx.dispatchOverlay(event)) { true } else { widget.handle(ctx, event) }
            case UiEvent.PointerCancelled => ctx.cancelPointerInteraction(widget)
            case UiEvent.WindowFocusChanged(true) =>
                ctx.setKeyboardWindowActive(true)
                inputAnchor.invalidate()
                if (ctx.dispatchOverlay(event)) { true } else { widget.handle(ctx, event) }
            case UiEvent.MouseMove(_, _) =>
                ctx.beginHoverTest()
                let consumed = if (ctx.dispatchOverlay(event)) { true } else { widget.handle(ctx, event) }
                ctx.settleHover()
                consumed
            case UiEvent.MouseDown(MouseButton.Left, x, y) =>
                ctx.recordPress(x, y)
                if (ctx.dispatchOverlay(event)) {
                    true
                } else {
                    ctx.beginPointerPress()
                    let consumed = widget.handle(ctx, event)
                    ctx.settleFocusAfterPress()
                    consumed
                }
            case UiEvent.KeyDown(_, _) | UiEvent.KeyUp(_) => ctx.dispatchKeyboardEvent(widget, event)
            case _ => if (ctx.dispatchOverlay(event)) { true } else { widget.handle(ctx, event) }
        }
    }

    private func applyWindowMetrics(metrics: WindowMetrics): Unit {
        inputAnchor.invalidate()
        if (ctx.inputTransformRevision != metrics.transformRevision) {
            if (let Some(widget) <- currentWidget) { let _ = ctx.cancelPointerInteraction(widget) }
            ctx.leftMouseDown = false
            ctx.clearDrag()
            ctx.clearPress()
        }
        ctx.displayScale = metrics.displayScale
        ctx.inputTransformRevision = metrics.transformRevision
        ctx.viewportWidth = Float32(metrics.logicalWidth)
        ctx.viewportHeight = Float32(metrics.logicalHeight)
        ctx.requestFrame()
    }

    private func preparePointer(event: UiEvent): Unit {
        match (event) {
            case UiEvent.MouseMove(x, y) => rememberMouse(x, y)
            case UiEvent.MouseDown(MouseButton.Left, x, y) =>
                rememberMouse(x, y)
                ctx.leftMouseDown = true
            case UiEvent.MouseUp(MouseButton.Left, x, y) => rememberMouse(x, y)
            case UiEvent.DropFile(_, x, y) => rememberMouse(x, y)
            case UiEvent.DropText(_, x, y) => rememberMouse(x, y)
            case UiEvent.DropPosition(x, y) => rememberMouse(x, y)
            case _ => ()
        }
    }

    private func completePointer(event: UiEvent): Unit {
        match (event) {
            case UiEvent.MouseUp(MouseButton.Left, _, _) =>
                ctx.leftMouseDown = false
                ctx.clearDrag()
                ctx.clearPress()
            case _ => ()
        }
    }

    private func rememberMouse(x: Float32, y: Float32): Unit {
        ctx.mouseX = x
        ctx.mouseY = y
    }

    private func applyTextInputAnchor(): Unit {
        window.setTextInputEnabled(ctx.hasTextInputRequest())
        inputAnchor.update(ctx.textInputAnchorRect(), {anchor => window.setTextInputArea(anchor)})
    }
}

/**
 * One process-level desktop event pump plus a registry of independently-owned window scenes.
 * `openWindow` paints once before returning; later `step` calls are non-blocking and `run` simply
 * repeats pump + step until the final registered window closes.
 */
public class DesktopApplication <: Resource {
    private let runtime: SdlRuntime
    private let windows: WindowRegistry
    private let managedWindows = ArrayList<ManagedDesktopWindowSession>()
    private var closed: Bool = false
    private let applicationShell: ?ApplicationShell
    private let accessibility: ?DesktopAccessibilityFactory
    private let captureRequest: ?DesktopCaptureRequest
    private var captureTarget: ?WindowId = None
    private let debugUiScript = DebugUiScriptRunner()
    @When[debug]
    private var debugUiTarget: ?WindowId = None

    public init(applicationShell!: ?ApplicationShell = None, capture!: ?DesktopCaptureRequest = None,
        accessibility!: ?DesktopAccessibilityFactory = None) {
        this.applicationShell = applicationShell
        this.accessibility = accessibility
        this.captureRequest = match (capture) {
            case Some(request) => Some(request)
            case None => DesktopCaptureRequest.fromEnvironment()
        }
        applyDesktopImeDefault()
        runtime = SdlRuntime()
        windows = WindowRegistry()
    }

    public func registerWindowSession(session: DesktopWindowSession): Bool {
        if (closed) { return false }
        windows.register(session)
    }

    public func unregisterWindowSession(id: WindowId): Bool {
        match (findManagedWindowIndex(id)) {
            case Some(_) => closeWindow(id)
            case None =>
                let removed = windows.unregister(id)
                if (removed) { closeRuntimeAfterLastWindow() }
                removed
        }
    }

    /** Creates, registers and presents a native window without entering a nested event loop. */
    public func openWindow(
        spec: WindowSpec,
        body: () -> Unit,
        theme!: Theme = Theme.light(),
        fontScale!: Float32 = 1.0,
        semanticWindowId!: String = "",
        semanticPolicy!: SemanticInteractionPolicy = SemanticInteractionPolicy(),
        semanticLimits!: SemanticRuntimeLimits = SemanticRuntimeLimits(),
        onSemanticAction!: SemanticActionHandler = {_ => false}
    ): WindowId {
        if (closed) { throw IllegalStateException("cannot open a window on a closed DesktopApplication") }
        let session = ManagedDesktopWindowSession(
            spec,
            theme,
            fontScale,
            body,
            semanticWindowId,
            semanticPolicy,
            semanticLimits,
            onSemanticAction,
            accessibility)
        let id = session.windowId()
        if (!windows.register(session)) {
            session.close()
            throw IllegalStateException("native window identity ${id.toString()} is already registered")
        }
        managedWindows.add(session)
        let _ = windows.setActiveWindow(id)
        try {
            let _ = session.step()
            finishRequestedManagedWindows()
            closeRuntimeAfterLastWindow()
            id
        } catch (error: Exception) {
            discardManagedWindow(id)
            throw error
        }
    }

    /** Raises a managed native window and selects it as the target for process-global gamepad events. */
    public func focusWindow(id: WindowId): Bool {
        if (closed) { return false }
        match (findManagedWindow(id)) {
            case Some(session) =>
                session.focusNativeWindow()
                windows.setActiveWindow(id)
            case None => false
        }
    }

    /** Closes one managed window immediately on the application owner thread. */
    public func closeWindow(id: WindowId): Bool {
        match (findManagedWindowIndex(id)) {
            case Some(index) =>
                managedWindows[index].requestClose()
                closeManagedWindowAt(index)
                closeRuntimeAfterLastWindow()
                true
            case None => false
        }
    }

    public func activeWindow(): ?WindowId { windows.activeWindow() }

    /** Remembers view-owned work in the managed window whose declarative body is building. */
    public func rememberTaskScope(key: String, policy!: UiTaskPolicy = UiTaskPolicy.LatestOnly): UiTaskScope {
        let store = currentStateStore()
        for (session in managedWindows) {
            if (session.ownsBuild(store)) { return session.rememberTaskScope(key, policy) }
        }
        throw IllegalStateException("Task scope must be remembered in this application's managed window build")
    }

    /** Changes content zoom in exactly one managed window on the UI owner. */
    public func setWindowScaling(id: WindowId, settings: WindowScaleSettings): Bool {
        match (findManagedWindow(id)) {
            case Some(session) => session.setScaling(settings); true
            case None => false
        }
    }

    /** None means no managed window; Failed in a receipt means native shape was not applied. */
    public func setWindowCornerRadius(id: WindowId, radius: Float32): ?WindowShapeReceipt {
        match (findManagedWindow(id)) {
            case Some(session) => Some(session.setCornerRadius(radius))
            case None => None
        }
    }

    /** Requests a native resize in logical units. Measured geometry may converge asynchronously. */
    public func setWindowSize(id: WindowId, width: Int32, height: Int32): Bool {
        match (findManagedWindow(id)) {
            case Some(session) => session.setSize(width, height); true
            case None => false
        }
    }

    /**
     * Moves one managed native window in desktop coordinates.
     *
     * A frameless window loses the system title bar, so the application has to move itself; without
     * this the whole multi-window surface had no way to reposition a window it owns. Returns false
     * for an unmanaged or already-closed window rather than pretending the move landed.
     */
    public func setWindowPosition(id: WindowId, x: Int32, y: Int32): Bool {
        match (findManagedWindow(id)) {
            case Some(session) => session.setNativePosition(x, y); true
            case None => false
        }
    }

    /**
     * Returns the window-control surface for one managed window, or None when it is not live.
     *
     * This is the seam a client-drawn title bar needs: the native window already supports minimum
     * size, icon, minimize, maximize, restore, fullscreen, border, resizability, always-on-top,
     * opacity and visibility, but a managed session keeps its `SdlWindow` private. Nothing here
     * exposes the window itself, and an unmanaged or closed window yields None rather than a
     * control object that would silently do nothing.
     */
    public func managedWindow(id: WindowId): ?ManagedWindowControls {
        match (findManagedWindow(id)) {
            case Some(session) => Some(session)
            case None => None
        }
    }

    /** Reads back the native flags of one managed window, or None when it is not live. */
    public func windowFlags(id: WindowId): ?WindowFlags {
        match (findManagedWindow(id)) {
            case Some(session) => Some(session.flags())
            case None => None
        }
    }

    /** Reads back the native position of one managed window, or None when it is not live. */
    public func windowPosition(id: WindowId): ?WindowPosition {
        match (findManagedWindow(id)) {
            case Some(session) => Some(session.nativePosition())
            case None => None
        }
    }

    /**
     * Explicit UI-owner barrier for one managed window, followed by measured-metrics refresh.
     * Returns false for an unmanaged/closed window; native timeout throws, not false success.
     * Do not call per animation frame: a window system may wait for its own animations.
     */
    public func syncWindow(id: WindowId): Bool {
        match (findManagedWindow(id)) {
            case Some(session) => session.syncNativeState(); true
            case None => false
        }
    }

    /** Read-only count of application-owned sessions; registry mutation stays lifecycle-gated. */
    public func sessionCount(): Int64 { windows.sessionCount() }

    /** Returns the isolated scene-state receipt for one framework-managed native window. */
    public func windowState(id: WindowId): ?DesktopWindowStateReceipt {
        match (findManagedWindow(id)) {
            case Some(session) => Some(session.stateReceipt())
            case None => None
        }
    }

    /**
     * Returns the video backend one managed window actually initialized.
     *
     * Backends differ in what a window can do: a fullscreen-only backend such as `kmsdrm` opens a
     * real window and still refuses a windowed size. Callers that depend on a window being the
     * size they asked for have to know this before asserting anything.
     */
    public func videoDriver(id: WindowId): ?String {
        match (findManagedWindow(id)) {
            case Some(session) => Some(session.videoDriver())
            case None => None
        }
    }

    /** Latest copy-isolated semantic snapshot for one framework-managed window. */
    public func semanticSnapshot(id: WindowId): ?SemanticTreeSnapshot {
        match (findManagedWindow(id)) {
            case Some(session) => Some(session.semanticSnapshot())
            case None => None
        }
    }

    public func semanticDiff(id: WindowId, previous: SemanticTreeSnapshot): ?SemanticTreeDiff {
        match (findManagedWindow(id)) {
            case Some(session) => Some(session.semanticDiff(previous))
            case None => None
        }
    }

    /** Dispatches a typed action only to the exact managed window and committed revision. */
    public func dispatchSemanticAction(
        id: WindowId,
        request: SemanticActionRequest
    ): ?SemanticActionReceipt {
        match (findManagedWindow(id)) {
            case Some(session) => Some(session.dispatchSemanticAction(request))
            case None => None
        }
    }

    public func route(envelope: SdlEventEnvelope): WindowDispatchReceipt {
        if (closed) {
            return WindowDispatchReceipt(false, "application-closed", envelope.windowId)
        }
        let receipt = windows.dispatch(envelope)
        finishRequestedManagedWindows()
        if (receipt.applicationCloseRequested) {
            finishApplicationRuntime()
        } else {
            closeRuntimeAfterLastWindow()
        }
        receipt
    }

    /** True when any managed window has queued owner work for this pass. */
    private func pendingOwnerWork(): Bool {
        for (session in managedWindows) {
            if (session.hasPendingOwnerWork()) { return true }
        }
        false
    }

    /**
     * True once at least one managed window has completed a pass.
     *
     * An idle policy must not skip before anything has drawn: a blank window that never renders
     * would then look idle forever and never recover.
     */
    private func hasRenderedSomething(): Bool {
        for (session in managedWindows) {
            if (session.hasEverStepped()) { return true }
        }
        false
    }

    public func pumpOne(): ?WindowDispatchReceipt {
        if (closed) { return None }
        match (runtime.pollEvent()) {
            case Some(envelope) => Some(route(envelope))
            case None => None
        }
    }

    public func pump(limit!: Int64 = 64): Array<WindowDispatchReceipt> {
        if (limit <= 0 || limit > 4096) {
            throw IllegalArgumentException("desktop event pump limit must be in 1..4096")
        }
        if (closed) { return [] }
        if (let Some(shell) <- applicationShell) {
            let result = shell.attach()
            if (!result.ok()) { throw IllegalStateException(result.message) }
        }
        let receipts = ArrayList<WindowDispatchReceipt>()
        while (receipts.size < limit) {
            match (pumpOne()) {
                case Some(receipt) => receipts.add(receipt)
                case None => break
            }
        }
        if (!closed) {
            if (let Some(shell) <- applicationShell) { let _ = shell.dispatchPendingActions() }
        }
        receipts.toArray()
    }

    /** Builds/layouts/draws/presents every managed window once and returns without waiting. */
    public func step(): Array<DesktopWindowStepReceipt> {
        if (closed) { return [] }
        // openWindow's preview paints must not capture/close an incompletely built application.
        try { prepareCapture() } catch (error: Exception) {
            try { close() } catch (_: Exception) { () }
            throw error
        }
        let receipts = ArrayList<DesktopWindowStepReceipt>()
        for (session in managedWindows.toArray()) {
            if (!session.closeRequested()) {
                try {
                    receipts.add(session.step())
                } catch (error: Exception) {
                    session.requestClose()
                    if (captureRequest.isSome() || debugUiScript.active()) {
                        try { close() } catch (_: Exception) { () }
                        throw error
                    }
                    finishRequestedManagedWindows()
                    throw error
                }
            }
        }
        stepDebugUi(debugUiScript)
        if (closed) { return receipts.toArray() }
        if (let Some(id) <- captureTarget) {
            match (findManagedWindow(id)) {
                case Some(session) where session.captureCompleted() => close(); return receipts.toArray()
                case Some(session) where !session.closeRequested() => ()
                case _ =>
                    try { close() } catch (_: Exception) { () }
                    throw IllegalStateException("capture target closed before producing a snapshot")
            }
        }
        finishRequestedManagedWindows()
        closeRuntimeAfterLastWindow()
        receipts.toArray()
    }

    private func prepareCapture(): Unit {
        let request = match (captureRequest) { case Some(value) => value; case None => return }
        if (let Some(id) <- captureTarget) {
            match (findManagedWindow(id)) {
                case Some(session) where !session.closeRequested() => return
                case _ => throw IllegalStateException("capture target closed before producing a snapshot")
            }
        }
        var selected: ?ManagedDesktopWindowSession = None
        for (session in managedWindows) {
            if (!session.closeRequested() &&
                (request.windowId.isEmpty() || session.semanticWindowId() == request.windowId)) {
                if (request.windowId.isEmpty()) { selected = Some(session); break }
                if (selected.isSome()) {
                    throw IllegalArgumentException("capture window '${request.windowId}' is ambiguous")
                }
                selected = Some(session)
            }
        }
        match (selected) {
            case Some(session) =>
                captureTarget = Some(session.windowId())
                session.armCapture(request)
            case None => throw IllegalArgumentException("capture window '${request.windowId}' was not found among live managed windows")
        }
    }

    @When[debug]
    internal func stepDebugUi(runner: DebugUiScriptRunner): Unit {
        if (closed || !runner.active()) { return }
        try {
            var selected: ?ManagedDesktopWindowSession = None
            if (let Some(id) <- debugUiTarget) {
                selected = findManagedWindow(id)
                if (selected.isNone() || selected.getOrThrow().closeRequested()) {
                    throw IllegalStateException("debug UI target closed before script completion")
                }
            } else {
                for (session in managedWindows) {
                    if (!session.closeRequested() && (runner.windowId().isEmpty() ||
                        runner.windowId() == session.semanticWindowId())) {
                        if (selected.isSome()) {
                            throw IllegalArgumentException("debug UI window is ambiguous; specify a unique --window")
                        }
                        selected = Some(session)
                    }
                }
                if (selected.isNone()) { throw IllegalArgumentException("debug UI window was not found") }
                debugUiTarget = Some(selected.getOrThrow().windowId())
            }
            let session = selected.getOrThrow()
            session.executeDebugUi(runner)
            if (!runner.active()) { close() }
            else if (session.closeRequested()) {
                throw IllegalStateException("debug UI target closed before script completion")
            }
        } catch (error: Exception) {
            try { close() } catch (_: Exception) { () }
            throw error
        }
    }

    @When[!debug]
    private func stepDebugUi(_: DebugUiScriptRunner): Unit {}

    /**
     * Convenience blocking loop built entirely from the public non-blocking pump/step surface.
     *
     * `step()` keeps its documented contract: every open managed window is built, laid out, drawn
     * and presented on each pass. What changes is only the wait between passes — an idle pass now
     * waits out a display interval instead of polling every millisecond, so a resting application
     * no longer holds a core. Callers that need their own pacing should drive `pump`/`step`
     * themselves, which this method has always allowed.
     */
    public func run(): Unit { run(ManagedIdlePolicy()) }

    /**
     * Runs the managed loop under an explicit idle policy.
     *
     * The no-argument overload passes the default policy, which never skips: every pass renders,
     * exactly as before. A caller that supplies `ManagedIdlePolicy(skipCleanWindows: true)` trades
     * that guarantee for a cheap idle loop, and takes on the requirement that anything driving a
     * rebuild announces itself through input, owner work or a frame request.
     */
    public func run(idlePolicy: ManagedIdlePolicy): Unit {
        if (closed) { return }
        if (guardKitEnabled()) {
            recordGuardKitEvent(GuardKitKind.Lifecycle, "app-run", correlation: "desktop")
        }
        var failure: ?Exception = None
        try {
            while (!closed && windows.sessionCount() > 0) {
                let loopStart = if (managedWindows.isEmpty()) { UInt64(0) } else { managedWindows[0].currentTicks() }
                let events = pump()
                if (closed) { break }
                // With the default policy `shouldRender` is unconditionally true, so this branch
                // is the established loop. Only an opted-in policy can reach the skip, and only
                // when no input, owner work or first draw is outstanding. The managed loop has no
                // frame-request channel -- a multi-window session rebuilds on events and owner
                // work -- so `frameRequested` is false here because there is nothing to ask for,
                // not because the channel is ignored.
                let receipts = if (idlePolicy.shouldRender(
                    eventsWaiting: events.size > 0,
                    ownersWaiting: pendingOwnerWork(),
                    frameRequested: false,
                    everRendered: hasRenderedSomething()
                )) {
                    step()
                } else {
                    Array<DesktopWindowStepReceipt>()
                }
                if (!closed) {
                    // A window that actually presented already waited on the display; only a pass
                    // that drew nothing needs a sleep to keep the loop off a full core.
                    let drewSomething = receipts.size > 0 && receipts[0].rendered
                    if (!drewSomething && !managedWindows.isEmpty()) {
                        managedWindows[0].delayIdle(loopStart)
                    }
                }
            }
            closeRuntimeAfterLastWindow()
        } catch (error: Exception) {
            failure = Some(error)
        }
        match (failure) {
            case Some(error) =>
                try { close() } catch (_: Exception) { () }
                throw error
            case None => ()
        }
    }

    public func isClosed(): Bool { closed }

    public func close(): Unit {
        if (closed) { return }
        windows.requestAllClose()
        // The terminal owner closes every window even if one adapter fails to deregister.
        finishApplicationRuntime()
    }

    private func findManagedWindow(id: WindowId): ?ManagedDesktopWindowSession {
        for (session in managedWindows) {
            if (session.windowId() == id) { return Some(session) }
        }
        None
    }

    private func findManagedWindowIndex(id: WindowId): ?Int64 {
        var index: Int64 = 0
        while (index < managedWindows.size) {
            if (managedWindows[index].windowId() == id) { return Some(index) }
            index += 1
        }
        None
    }

    /** Open failed before ownership could be returned; clean only that partial window and stay usable. */
    private func discardManagedWindow(id: WindowId): Unit {
        match (findManagedWindowIndex(id)) {
            case Some(index) =>
                // Registry teardown emits any outstanding device cleanup while the session can
                // still consume it; native destruction follows ownership release.
                let _ = windows.unregister(id)
                try { managedWindows[index].close() } catch (_: Exception) { () }
                managedWindows.remove(at: index)
            case None => ()
        }
    }

    private func finishRequestedManagedWindows(): Unit {
        var failure: ?Exception = None
        var index = managedWindows.size - 1
        while (index >= 0) {
            if (managedWindows[index].closeRequested()) {
                try { closeManagedWindowAt(index) }
                catch (error: Exception) { failure = Some(preferredDesktopRunFailure(failure, error)) }
            }
            index -= 1
        }
        if (let Some(error) <- failure) { throw error }
    }

    private func closeManagedWindowAt(index: Int64): Unit {
        let session = managedWindows[index]
        let _ = windows.unregister(session.windowId())
        try { session.close() } finally { managedWindows.remove(at: index) }
    }

    private func closeRuntimeAfterLastWindow(): Unit {
        if (!closed && windows.sessionCount() == 0) {
            finishApplicationRuntime()
        }
    }

    private func finishApplicationRuntime(): Unit {
        if (closed) { return }
        // Detach may fail, but must not strand native windows/runtime.
        var shellFailure: ?Exception = None
        try {
            if (let Some(shell) <- applicationShell) { shell.detach() }
        } catch (error: Exception) { shellFailure = Some(error) }
        // A process-level quit also owns every managed native window, even when a host-owned
        // session remains registered only long enough to observe its close request.
        var index = managedWindows.size - 1
        while (index >= 0) {
            try { closeManagedWindowAt(index) }
            catch (error: Exception) { shellFailure = Some(preferredDesktopRunFailure(shellFailure, error)) }
            index -= 1
        }
        try { runtime.close() } finally { closed = true }
        if (let Some(error) <- shellFailure) { throw error }
    }

}
