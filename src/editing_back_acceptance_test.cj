package chui

import chui.core.{ApplicationBackController, BACK_PRIORITY_EDITING, BACK_PRIORITY_OVERLAY,
    BACK_PRIORITY_PAGE, BackDisposition, BackHandler, BackInputPolicy, EditingBackHandler,
    InteractionIntent, InteractionKind, InteractionOrigin, InteractionPhase, Overlay,
    OverlayBackHandler, State, Theme, UiContext}
import chui.text.{TextArea, TextField}
import sdl.{Rect, Renderer, TextCompositionEvent, TextCompositionPhase, UiEvent}

/*
 * C1 acceptance: Back reaches the focused editor before it reaches the page.
 *
 * The order these tests assert is the one the closeout packet froze: while a preedit is open the
 * editing slot claims Back and only the composition is discarded; once the preedit is settled the
 * same Back reaches the route handler; and a field that is unfocused, read-only or simply not
 * drawing never holds the slot at all.
 */

private func c1Context(): UiContext {
    UiContext(Renderer.headless(), Theme.light())
}

private func c1Preedit(text: String): UiEvent {
    UiEvent.TextComposition(TextCompositionEvent(TextCompositionPhase.Begin, text: text))
}

/* A page handler that records how often it began, standing in for the route owner. */
private class C1PageProbe <: BackHandler {
    var begins: Int64 = 0

    init() {}

    public func canHandle(intent: InteractionIntent): Bool {
        intent.kind == InteractionKind.NavigateBack
    }

    public func handle(intent: InteractionIntent): BackDisposition {
        match (intent.phase) {
            case InteractionPhase.Begin => begins += 1
            case _ => ()
        }
        BackDisposition.Consumed
    }
}

private func c1Controller(ctx: UiContext, page: ?BackHandler, policy!: BackInputPolicy =
    BackInputPolicy.mobile(), lifecycleEpoch!: Int64 = 0, surfaceGeneration!: UInt64 = UInt64(0)):
    ApplicationBackController {
    let controller = ApplicationBackController(policy: policy, lifecycleEpoch: lifecycleEpoch,
        surfaceGeneration: surfaceGeneration)
    controller.register(EditingBackHandler(context: {=> Some(ctx)}),
        priority: BACK_PRIORITY_EDITING, name: "editing")
    match (page) {
        case Some(handler) => controller.register(handler, priority: BACK_PRIORITY_PAGE, name: "page")
        case None => ()
    }
    controller
}

@Test
func focusedEditorWithPreeditOwnsBackBeforeThePage(): Unit {
    let ctx = c1Context()
    let value = State<String>("a原b")
    let field = TextField(value, key: "editor")
    field.layout(ctx, Rect(0.0, 0.0, 320.0, 38.0))
    ctx.focus("editor")
    @Expect(field.handle(ctx, c1Preedit("PIN")))

    let page = C1PageProbe()
    let controller = c1Controller(ctx, page)
    field.draw(ctx)
    @Expect(ctx.editingBackClaimOwner().isSome())
    @Expect(ctx.hasEditingPreedit())
    @Expect(controller.dispatchBack(InteractionOrigin.Touch,
        lifecycleEpoch: 0, surfaceGeneration: 0), BackDisposition.Consumed)
    // The page never saw it, and the document did not move.
    @Expect(page.begins, Int64(0))
    @Expect(!ctx.hasEditingPreedit())
    @Expect(value.value, "a原b")
    field.undo()
    @Expect(value.value, "a原b")
}

@Test
func secondBackReachesThePageOnceThePreeditIsSettled(): Unit {
    let ctx = c1Context()
    let value = State<String>("hello")
    let field = TextField(value, key: "editor2")
    field.layout(ctx, Rect(0.0, 0.0, 320.0, 38.0))
    ctx.focus("editor2")
    @Expect(field.handle(ctx, c1Preedit("wor")))

    let page = C1PageProbe()
    let controller = c1Controller(ctx, page)
    field.draw(ctx)
    @Expect(controller.dispatchBack(InteractionOrigin.Touch,
        lifecycleEpoch: 0, surfaceGeneration: 0), BackDisposition.Consumed)
    @Expect(page.begins, Int64(0))
    @Expect(value.value, "hello")

    // Same frame state, no preedit left: the editor declines and the page takes it.
    @Expect(controller.dispatchBack(InteractionOrigin.Touch,
        lifecycleEpoch: 0, surfaceGeneration: 0), BackDisposition.Consumed)
    @Expect(page.begins, Int64(1))
    @Expect(value.value, "hello")
}

@Test
func editorWithoutPreeditNeverClaimsBack(): Unit {
    let ctx = c1Context()
    let field = TextField(State<String>("plain"), key: "editor3")
    field.layout(ctx, Rect(0.0, 0.0, 320.0, 38.0))
    ctx.focus("editor3")
    field.draw(ctx)

    // The slot is claimed, but with nothing to discard it must not report a preedit, or the
    // first Back on a focused-but-idle field would be swallowed forever.
    @Expect(ctx.editingBackClaimOwner().isSome())
    @Expect(!ctx.hasEditingPreedit())
    @Expect(!ctx.cancelEditingComposition())

    let page = C1PageProbe()
    let controller = c1Controller(ctx, page)
    @Expect(controller.dispatchBack(InteractionOrigin.Touch,
        lifecycleEpoch: 0, surfaceGeneration: 0), BackDisposition.Consumed)
    @Expect(page.begins, Int64(1))
}

@Test
func unfocusedOrReadOnlyEditorDropsTheSlot(): Unit {
    let ctx = c1Context()
    let readOnly = TextField(State<String>("read"), key: "ro", editable: false)
    readOnly.layout(ctx, Rect(0.0, 0.0, 320.0, 38.0))
    readOnly.draw(ctx)
    @Expect(ctx.editingBackClaimOwner().isNone())

    let editable = TextField(State<String>("edit"), key: "rw")
    editable.layout(ctx, Rect(0.0, 0.0, 320.0, 38.0))
    editable.draw(ctx)
    // Nothing focused, so even an editable field does not hold the slot.
    @Expect(ctx.editingBackClaimOwner().isNone())

    ctx.focus("rw")
    editable.draw(ctx)
    @Expect(ctx.editingBackClaimOwner().isSome())
    // Moving focus away and re-drawing with the frame reset drops the previous owner.
    ctx.focus("elsewhere")
    ctx.clearEditingBackClaim()
    @Expect(ctx.editingBackClaimOwner().isNone())
    @Expect(!ctx.cancelEditingComposition())
}

@Test
func textAreaPreeditAlsoOwnsBack(): Unit {
    let ctx = c1Context()
    let value = State<String>("line one")
    let area = TextArea(value, key: "area")
    area.layout(ctx, Rect(0.0, 0.0, 320.0, 120.0))
    ctx.focus("area")
    @Expect(area.handle(ctx, c1Preedit("zhong")))
    area.draw(ctx)
    @Expect(ctx.editingBackClaimOwner().isSome())
    @Expect(ctx.hasEditingPreedit())
    @Expect(ctx.cancelEditingComposition())
    @Expect(!ctx.hasEditingPreedit())
    @Expect(value.value, "line one")
}

@Test
func cancelledPreviewLeavesTheCompositionAlone(): Unit {
    let ctx = c1Context()
    let value = State<String>("typed")
    let field = TextField(value, key: "editor4")
    field.layout(ctx, Rect(0.0, 0.0, 320.0, 38.0))
    ctx.focus("editor4")
    @Expect(field.handle(ctx, c1Preedit("ni")))
    field.draw(ctx)

    let controller = c1Controller(ctx, Option<BackHandler>.None)
    let transaction = controller.beginBackPreview(InteractionOrigin.Touch,
        progress: 0.6, lifecycleEpoch: 0, surfaceGeneration: 0)
    @Expect(transaction.isSome())
    transaction.getOrThrow().cancel()
    // A cancelled edge drag restores the preedit: commit is the only phase that discards it.
    @Expect(ctx.hasEditingPreedit())
    @Expect(value.value, "typed")
}

@Test
func staleSurfaceCannotCancelAComposition(): Unit {
    let ctx = c1Context()
    let field = TextField(State<String>("x"), key: "editor5")
    field.layout(ctx, Rect(0.0, 0.0, 320.0, 38.0))
    ctx.focus("editor5")
    @Expect(field.handle(ctx, c1Preedit("zh")))
    field.draw(ctx)

    let controller = c1Controller(ctx, Option<BackHandler>.None,
        lifecycleEpoch: 4, surfaceGeneration: UInt64(9))
    // A dispatch stamped with an older surface must be rejected, leaving the preedit intact.
    @Expect(controller.dispatchBack(InteractionOrigin.Touch,
        lifecycleEpoch: 3, surfaceGeneration: UInt64(8)), BackDisposition.Rejected)
    @Expect(ctx.hasEditingPreedit())

    // The current stamp is accepted and settles it.
    @Expect(controller.dispatchBack(InteractionOrigin.Touch,
        lifecycleEpoch: 4, surfaceGeneration: UInt64(9)), BackDisposition.Consumed)
    @Expect(!ctx.hasEditingPreedit())
}

@Test
func editingOutranksPageButYieldsToAnOpenOverlay(): Unit {
    let ctx = c1Context()
    let field = TextField(State<String>("v"), key: "editor6")
    field.layout(ctx, Rect(0.0, 0.0, 320.0, 38.0))
    ctx.focus("editor6")
    @Expect(field.handle(ctx, c1Preedit("p")))
    field.draw(ctx)

    // The overlay registers last but must still win: priority, not registration timing, decides.
    ctx.setOverlay(Overlay(handleEvent: {_, _ => false}, render: {_ => ()},
        handleBack: {_ => true}))
    let controller = c1Controller(ctx, C1PageProbe())
    controller.register(OverlayBackHandler(context: {=> Some(ctx)}),
        priority: BACK_PRIORITY_OVERLAY, name: "overlay")
    @Expect(controller.dispatchBack(InteractionOrigin.Touch,
        lifecycleEpoch: 0, surfaceGeneration: 0), BackDisposition.Consumed)
    // The overlay consumed it, so the preedit survives: a modal above the editor owns Back.
    @Expect(ctx.hasEditingPreedit())
    ctx.clearActiveOverlay()
}

@Test
func keyboardAndTouchProduceTheSameEditingOutcome(): Unit {
    let ctx = c1Context()
    let value = State<String>("same")
    let field = TextField(value, key: "editor7")
    field.layout(ctx, Rect(0.0, 0.0, 320.0, 38.0))
    ctx.focus("editor7")
    @Expect(field.handle(ctx, c1Preedit("k")))
    field.draw(ctx)

    // A desktop host opts into the keyboard origin; the editing verdict must not depend on it.
    let controller = c1Controller(ctx, Option<BackHandler>.None,
        policy: BackInputPolicy.desktop())
    @Expect(controller.dispatchBack(InteractionOrigin.Keyboard,
        lifecycleEpoch: 0, surfaceGeneration: 0), BackDisposition.Consumed)
    @Expect(!ctx.hasEditingPreedit())
    @Expect(value.value, "same")
}
