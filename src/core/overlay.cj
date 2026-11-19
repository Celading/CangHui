package chui.core

import sdl.UiEvent

/*
 * An interactive overlay — a dropdown, menu popup, or dialog — that floats above the whole
 * tree. The shell gives the open overlays events *before* the tree, so their clicks and keys
 * are not stolen by controls underneath, and paints them *last*, on top. A control registers
 * one during its draw (via `UiContext.setOverlay`) for as long as it is open; the shell clears
 * the stack at the start of each frame, so a control that stops registering (closes) removes
 * its overlay. Contrast the tooltip, which is a simpler draw-only overlay.
 *
 * Overlays stack: registration order is z-order, events walk the stack top-down and drawing
 * bottom-up, so a popup opened inside a dialog floats above it and sees events first. `owner`
 * identifies who registered the overlay across frames (controls are rebuilt every frame);
 * a closing control removes exactly its own registration with `UiContext.removeOverlay`.
 */
public class Overlay {
    private let onEvent: (UiContext, UiEvent) -> Bool
    private let onRender: (UiContext) -> Unit
    private let onBack: ?((UiContext) -> Bool)
    private var capturedTypography = TypographyEnvironment()
    let owner: String

    public init(handleEvent!: (UiContext, UiEvent) -> Bool, render!: (UiContext) -> Unit,
        owner!: String = "", handleBack!: ?((UiContext) -> Bool) = None) {
        this.onEvent = handleEvent
        this.onRender = render
        this.owner = owner
        this.onBack = handleBack
    }

    func dispatch(ctx: UiContext, event: UiEvent): Bool {
        ctx.withTypographyEnvironment(capturedTypography) {=> onEvent(ctx, event) }
    }

    func render(ctx: UiContext): Unit {
        ctx.withTypographyEnvironment(capturedTypography) {=> onRender(ctx) }
    }

    /** Whether this overlay claims the Back intent (modal dialogs and popups usually do). */
    public func handlesBack(): Bool {
        match (onBack) {
            case Some(_) => true
            case None => false
        }
    }

    /** Returns true when the overlay consumed Back and closed (or otherwise handled) itself. */
    func dispatchBack(ctx: UiContext): Bool {
        match (onBack) {
            case Some(handler) => ctx.withTypographyEnvironment(capturedTypography) {=> handler(ctx) }
            case None => false
        }
    }

    func captureTypography(environment: TypographyEnvironment): Unit {
        capturedTypography = environment
    }
}

/**
 * Back handler for the overlay stack.
 *
 * The controller stays UI-free: this adapter asks the owner for the current context at
 * dispatch time, so an overlay opened this frame wins over a page handler by priority
 * and by z-order inside `UiContext.dispatchOverlayBack`.
 */
public class OverlayBackHandler <: BackHandler {
    private let currentContext: () -> ?UiContext

    public init(context!: () -> ?UiContext) {
        this.currentContext = context
    }

    public func canHandle(intent: InteractionIntent): Bool {
        if (intent.kind != InteractionKind.NavigateBack) { return false }
        match (currentContext()) {
            case Some(ctx) => ctx.hasOverlay()
            case None => false
        }
    }

    public func handle(intent: InteractionIntent): BackDisposition {
        if (intent.phase != InteractionPhase.Begin) {
            // The overlay closes on Begin; later phases are already settled.
            return BackDisposition.Consumed
        }
        match (currentContext()) {
            case Some(ctx) => if (ctx.dispatchOverlayBack()) { BackDisposition.Consumed } else {
                BackDisposition.Unhandled
            }
            case None => BackDisposition.Unhandled
        }
    }
}

