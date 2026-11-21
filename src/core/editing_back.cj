package chui.core

/*
 * Editing-state Back ownership.
 *
 * Back belongs to the focused editor before it belongs to a page: a user composing text with an
 * IME expects the first Back to dismiss the candidate/preedit, not to pop the screen out from
 * under the text they are still writing. `ApplicationBackController` already has the priority
 * slot for that (`BACK_PRIORITY_EDITING`); what was missing was an owner for it.
 *
 * The claim is re-declared every frame by whichever text control currently has focus, mirroring
 * the overlay stack's re-registration contract. That is what keeps the slot honest: a control
 * that loses focus, becomes read-only, stops drawing or is replaced simply stops calling
 * `UiContext.claimEditingBack`, and the next Back skips straight to the page handler — no
 * teardown hook, no stale owner, no counter.
 *
 * Cancelling is deliberately not "consumed, forever". `UiContext.cancelEditingComposition`
 * answers `false` when there is no preedit to cancel, so the second Back falls through to the
 * route owner by ordinary priority order. "First Back cancels, second Back navigates" is
 * therefore a consequence of the ordering rather than a rule the editor has to remember.
 */

/** One control's per-frame claim that it owns Back while it is the editing target. */
class EditingBackClaim {
    let owner: String
    private let hasActiveComposition: () -> Bool
    private let cancel: () -> Unit

    init(owner: String, hasActiveComposition: () -> Bool, cancel: () -> Unit) {
        this.owner = owner
        this.hasActiveComposition = hasActiveComposition
        this.cancel = cancel
    }

    /** True while there is a preedit to discard. */
    func hasPreedit(): Bool { hasActiveComposition() }

    /** Discards the preedit and any transient edit state; must not touch the document. */
    func cancelComposition(): Unit { cancel() }
}

/**
 * Back handler for the editing slot.
 *
 * Registered once at `BACK_PRIORITY_EDITING`. It claims an intent only when an editor declared
 * the slot this frame *and* has a preedit in progress; otherwise it declines so the next handler
 * in priority order gets the intent. That distinction matters: claiming every Back and returning
 * `Unhandled` would make the controller stop at this handler and never reach the page owner.
 */
public class EditingBackHandler <: BackHandler {
    private let currentContext: () -> ?UiContext

    public init(context!: () -> ?UiContext) {
        this.currentContext = context
    }

    public func canHandle(intent: InteractionIntent): Bool {
        if (intent.kind != InteractionKind.NavigateBack) { return false }
        match (currentContext()) {
            case Some(ctx) =>
                match (ctx.editingBackClaimOwner()) {
                    case Some(_) => ctx.hasEditingPreedit()
                    case None => false
                }
            case None => false
        }
    }

    public func handle(intent: InteractionIntent): BackDisposition {
        // A preview never moves the Caret or the document: the preedit survives until Commit,
        // so a cancelled edge drag leaves the user's composition exactly where it was.
        if (intent.phase != InteractionPhase.Begin) {
            return if (intent.phase == InteractionPhase.Cancel) { BackDisposition.Consumed } else {
                BackDisposition.Unhandled
            }
        }
        match (currentContext()) {
            case Some(ctx) => if (ctx.cancelEditingComposition()) { BackDisposition.Consumed } else {
                BackDisposition.Unhandled
            }
            case None => BackDisposition.Unhandled
        }
    }
}
