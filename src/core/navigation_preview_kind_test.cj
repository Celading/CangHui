package chui.core

/*
 * I2 acceptance: a preview transaction carries its navigation kind.
 *
 * The consumer's workaround is the requirement: Forward used to be impossible to express as a
 * transaction, so the product settled it itself and lost the stale-surface rejection that Back
 * gets for free. These tests hold the generic entry to the same rules Back already meets.
 */

private class RecordingNavigationHandler <: BackHandler {
    let kind: InteractionKind
    var commits: Int64 = 0
    var cancels: Int64 = 0

    init(kind: InteractionKind) {
        this.kind = kind
    }

    public func canHandle(intent: InteractionIntent): Bool { intent.kind == kind }

    public func handle(intent: InteractionIntent): BackDisposition {
        match (intent.phase) {
            case InteractionPhase.Commit => commits += 1
            case InteractionPhase.Cancel => cancels += 1
            case _ => ()
        }
        BackDisposition.Consumed
    }
}

@Test
func forwardPreviewSelectsTheForwardHandler(): Unit {
    let controller = ApplicationBackController()
    let back = RecordingNavigationHandler(InteractionKind.NavigateBack)
    let forward = RecordingNavigationHandler(InteractionKind.NavigateForward)
    controller.register(back, priority: BACK_PRIORITY_CHILD_NAVIGATOR, name: "back")
    controller.register(forward, priority: BACK_PRIORITY_CHILD_NAVIGATOR, name: "forward")

    let transaction = controller.beginNavigationPreview(InteractionKind.NavigateForward,
        InteractionOrigin.Touch, progress: 0.4, lifecycleEpoch: 0, surfaceGeneration: 0)
    @Expect(transaction.isSome())
    @Expect(transaction.getOrThrow().commit(), BackDisposition.Consumed)
    @Expect(forward.commits, Int64(1))
    @Expect(back.commits, Int64(0))
}

@Test
func forwardIsNeverSilentlyEncodedAsBack(): Unit {
    // The bug this rules out: reusing beginBackPreview for Forward, which then reaches a Back
    // handler and pops a page instead of advancing one.
    let controller = ApplicationBackController()
    let back = RecordingNavigationHandler(InteractionKind.NavigateBack)
    controller.register(back, priority: BACK_PRIORITY_PAGE, name: "back")

    let transaction = controller.beginNavigationPreview(InteractionKind.NavigateForward,
        InteractionOrigin.Touch, lifecycleEpoch: 0, surfaceGeneration: 0)
    // No forward handler is registered, so nothing claims it and no transaction exists.
    @Expect(transaction.isNone())
    @Expect(back.commits, Int64(0))
}

@Test
func staleForwardCommitIsRejected(): Unit {
    let controller = ApplicationBackController(lifecycleEpoch: 2, surfaceGeneration: UInt64(7))
    let forward = RecordingNavigationHandler(InteractionKind.NavigateForward)
    controller.register(forward, priority: BACK_PRIORITY_CHILD_NAVIGATOR, name: "forward")

    // A newer surface arrives while the preview is open; the transaction is abandoned.
    let transaction = controller.beginNavigationPreview(InteractionKind.NavigateForward,
        InteractionOrigin.Touch, progress: 0.5, lifecycleEpoch: 2, surfaceGeneration: UInt64(7))
    @Expect(transaction.isSome())
    controller.setSurfaceGeneration(UInt64(8))
    @Expect(transaction.getOrThrow().commit(), BackDisposition.Rejected)
    @Expect(forward.commits, Int64(0))
}

@Test
func cancelledForwardPreviewLeavesTheRouteAlone(): Unit {
    let controller = ApplicationBackController()
    let forward = RecordingNavigationHandler(InteractionKind.NavigateForward)
    controller.register(forward, priority: BACK_PRIORITY_CHILD_NAVIGATOR, name: "forward")

    let transaction = controller.beginNavigationPreview(InteractionKind.NavigateForward,
        InteractionOrigin.Touch, progress: 0.9, lifecycleEpoch: 0, surfaceGeneration: 0)
    @Expect(transaction.isSome())
    transaction.getOrThrow().cancel()
    @Expect(forward.cancels, Int64(1))
    @Expect(forward.commits, Int64(0))
}

@Test
func nonReversibleKindsGetNoPreview(): Unit {
    // Dismiss, Activate, Submit and MoveFocus do not own progress; a transaction for one would
    // be a category error, so the entry refuses rather than creating a meaningless preview.
    let controller = ApplicationBackController()
    for (kind in [InteractionKind.Activate, InteractionKind.Dismiss, InteractionKind.Submit,
        InteractionKind.MoveFocus]) {
        @Expect(!isReversibleNavigation(kind))
        @Expect(controller.beginNavigationPreview(kind, InteractionOrigin.Touch,
            lifecycleEpoch: 0, surfaceGeneration: 0).isNone())
    }
    @Expect(isReversibleNavigation(InteractionKind.NavigateBack))
    @Expect(isReversibleNavigation(InteractionKind.NavigateForward))
}

@Test
func beginBackPreviewStaysBackCompatible(): Unit {
    // Old callers must keep working and keep meaning Back.
    let controller = ApplicationBackController()
    let back = RecordingNavigationHandler(InteractionKind.NavigateBack)
    let forward = RecordingNavigationHandler(InteractionKind.NavigateForward)
    controller.register(back, priority: BACK_PRIORITY_PAGE, name: "back")
    controller.register(forward, priority: BACK_PRIORITY_CHILD_NAVIGATOR, name: "forward")

    let transaction = controller.beginBackPreview(InteractionOrigin.Touch,
        progress: 0.3, lifecycleEpoch: 0, surfaceGeneration: 0)
    @Expect(transaction.isSome())
    @Expect(transaction.getOrThrow().commit(), BackDisposition.Consumed)
    @Expect(back.commits, Int64(1))
    @Expect(forward.commits, Int64(0))
}

@Test
func forwardDispatchUsesTheSameStaleRulesAsBack(): Unit {
    let controller = ApplicationBackController(lifecycleEpoch: 1, surfaceGeneration: UInt64(3))
    let forward = RecordingNavigationHandler(InteractionKind.NavigateForward)
    controller.register(forward, priority: BACK_PRIORITY_CHILD_NAVIGATOR, name: "forward")

    @Expect(controller.dispatchNavigation(InteractionKind.NavigateForward, InteractionOrigin.Touch,
        lifecycleEpoch: 0, surfaceGeneration: UInt64(3)), BackDisposition.Rejected)
    @Expect(controller.dispatchNavigation(InteractionKind.NavigateForward, InteractionOrigin.Touch,
        lifecycleEpoch: 1, surfaceGeneration: UInt64(3)), BackDisposition.Consumed)
}
