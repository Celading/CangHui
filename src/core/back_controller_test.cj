package chui.core

/*
 * S1 acceptance: semantic Back intent, priority arbitration, preview transactions,
 * stale-event rejection and the overlay Back hook.
 *
 * Every case is deterministic — no clock, no device, no host.
 */

@Test
func backOrderPrefersOverlayThenEditingThenPage(): Unit {
    let controller = ApplicationBackController()
    let trace = State<String>("")
    let names = ["root", "parent", "page", "editing", "overlay"]
    let priorities = [
        BACK_PRIORITY_ROOT,
        BACK_PRIORITY_PARENT_NAVIGATOR,
        BACK_PRIORITY_PAGE,
        BACK_PRIORITY_EDITING,
        BACK_PRIORITY_OVERLAY,
    ]
    // Register lowest priority first: the result must come from priority, not insertion.
    for (index in 0..names.size) {
        let name = names[index]
        controller.register(CallbackBackHandler(
            canHandle: {_ => true},
            handle: {intent => trace.value = name + ":" + intent.phase.code().toString(); BackDisposition.Consumed}
        ), priority: priorities[index], name: name)
    }
    @Expect(controller.dispatchBack(InteractionOrigin.Touch, lifecycleEpoch: 0, surfaceGeneration: 0),
        BackDisposition.Consumed)
    @Expect(trace.value, "overlay:0")
    @Expect(controller.handlerOrder(), ["overlay", "editing", "page", "parent", "root"])
}

@Test
func backFallsThroughWhenATierDeclines(): Unit {
    let controller = ApplicationBackController()
    let trace = State<String>("")
    let overlayToken = controller.register(CallbackBackHandler(
        canHandle: {_ => false},
        handle: {_ => trace.value = "overlay"; BackDisposition.Consumed}
    ), priority: BACK_PRIORITY_OVERLAY, name: "overlay")
    controller.register(CallbackBackHandler(
        canHandle: {_ => true},
        handle: {_ => trace.value = "page"; BackDisposition.Consumed}
    ), priority: BACK_PRIORITY_PAGE, name: "page")

    @Expect(controller.dispatchBack(InteractionOrigin.Touch, lifecycleEpoch: 0, surfaceGeneration: 0),
        BackDisposition.Consumed)
    @Expect(trace.value, "page")

    controller.unregister(overlayToken)
    @Expect(controller.handlerCount(), Int64(1))
    // Unregistering an unknown token is harmless.
    controller.unregister(overlayToken)
    @Expect(controller.handlerCount(), Int64(1))
}

@Test
func backRootClosesOnlyWhenPolicyAllows(): Unit {
    let closed = ApplicationBackController(policy: BackInputPolicy(allowRootClose: true))
    @Expect(closed.dispatchBack(InteractionOrigin.Touch, lifecycleEpoch: 0, surfaceGeneration: 0),
        BackDisposition.RequestClose)

    let kept = ApplicationBackController()
    @Expect(kept.dispatchBack(InteractionOrigin.Touch, lifecycleEpoch: 0, surfaceGeneration: 0),
        BackDisposition.Unhandled)
}

@Test
func backDisabledOriginNeverReachesAHandler(): Unit {
    let trace = State<String>("")
    let controller = ApplicationBackController()
    controller.register(CallbackBackHandler(
        canHandle: {_ => true},
        handle: {_ => trace.value = "consumed"; BackDisposition.Consumed}
    ), priority: BACK_PRIORITY_PAGE)

    // Mobile default: keyboard Back is not bound.
    @Expect(controller.dispatchBack(InteractionOrigin.Keyboard, lifecycleEpoch: 0, surfaceGeneration: 0),
        BackDisposition.Unhandled)
    @Expect(trace.value, "")

    controller.policy = BackInputPolicy.desktop()
    @Expect(controller.dispatchBack(InteractionOrigin.Keyboard, lifecycleEpoch: 0, surfaceGeneration: 0),
        BackDisposition.Consumed)
    @Expect(trace.value, "consumed")
}

@Test
func backStaleEpochAndGenerationAreRejected(): Unit {
    let handler = CallbackBackHandler(
        canHandle: {_ => true},
        handle: {_ => BackDisposition.Consumed}
    )
    let controller = ApplicationBackController()
    controller.register(handler, priority: BACK_PRIORITY_PAGE)

    @Expect(controller.dispatch(InteractionIntent(
        InteractionKind.NavigateBack, InteractionOrigin.System, InteractionPhase.Begin,
        lifecycleEpoch: 7, surfaceGeneration: 0)), BackDisposition.Rejected)
    @Expect(controller.dispatch(InteractionIntent(
        InteractionKind.NavigateBack, InteractionOrigin.System, InteractionPhase.Begin,
        lifecycleEpoch: 0, surfaceGeneration: 9)), BackDisposition.Rejected)

    // A transaction opened before the epoch bump cannot commit afterwards.
    let transaction = controller.beginBackPreview(
        InteractionOrigin.Touch, lifecycleEpoch: 0, surfaceGeneration: 0)
    @Expect(transaction.isSome())
    controller.setLifecycleEpoch(1)
    @Expect(transaction.getOrThrow().commit(), BackDisposition.Rejected)
}

@Test
func backTransactionCommitsExactlyOnce(): Unit {
    let commits = State<Int64>(0)
    let cancels = State<Int64>(0)
    let controller = ApplicationBackController()
    controller.register(CallbackBackHandler(
        canHandle: {_ => true},
        handle: {intent =>
            if (intent.phase == InteractionPhase.Commit) { commits.value += 1 }
            if (intent.phase == InteractionPhase.Cancel) { cancels.value += 1 }
            BackDisposition.Consumed
        }
    ), priority: BACK_PRIORITY_PAGE)

    let transaction = controller.beginBackPreview(
        InteractionOrigin.Touch, lifecycleEpoch: 0, surfaceGeneration: 0)
    @Expect(transaction.isSome())
    let preview = transaction.getOrThrow()
    preview.update(0.4)
    @Expect(preview.progress(), Float32(0.4))
    preview.update(2.0)
    @Expect(preview.progress(), Float32(1.0))
    @Expect(preview.commit(), BackDisposition.Consumed)
    @Expect(preview.commit(), BackDisposition.Consumed)
    @Expect(commits.value, Int64(1))
    // Commit settles the transaction, so a late cancel does nothing.
    preview.cancel()
    @Expect(cancels.value, Int64(0))
}

@Test
func backCancelRestoresWithoutCommitting(): Unit {
    let commits = State<Int64>(0)
    let cancels = State<Int64>(0)
    let controller = ApplicationBackController()
    controller.register(CallbackBackHandler(
        canHandle: {_ => true},
        handle: {intent =>
            if (intent.phase == InteractionPhase.Commit) { commits.value += 1 }
            if (intent.phase == InteractionPhase.Cancel) { cancels.value += 1 }
            BackDisposition.Consumed
        }
    ), priority: BACK_PRIORITY_PAGE)

    let preview = controller.beginBackPreview(
        InteractionOrigin.Touch, lifecycleEpoch: 0, surfaceGeneration: 0).getOrThrow()
    preview.update(0.5)
    preview.cancel()
    @Expect(cancels.value, Int64(1))
    @Expect(commits.value, Int64(0))
    // Progress stays put after settle; only the visual layer reads it.
    preview.update(0.9)
    @Expect(preview.progress(), Float32(0.5))
    @Expect(preview.isSettled())
}

@Test
func backRawSettleWithoutTransactionIsRejected(): Unit {
    let controller = ApplicationBackController()
    controller.register(CallbackBackHandler(
        canHandle: {_ => true},
        handle: {_ => BackDisposition.Consumed}
    ), priority: BACK_PRIORITY_PAGE)

    // Device sources must go through beginPreview/commit; a bare Commit is not a route change.
    @Expect(controller.dispatch(InteractionIntent(
        InteractionKind.NavigateBack, InteractionOrigin.Touch, InteractionPhase.Commit,
        lifecycleEpoch: 0, surfaceGeneration: 0)), BackDisposition.Rejected)
    @Expect(controller.dispatch(InteractionIntent(
        InteractionKind.NavigateBack, InteractionOrigin.Touch, InteractionPhase.Update,
        lifecycleEpoch: 0, surfaceGeneration: 0)), BackDisposition.Rejected)
}

@Test
func backPreviewWithoutHandlerPlaysNoTransition(): Unit {
    let controller = ApplicationBackController()
    @Expect(controller.beginBackPreview(
        InteractionOrigin.Touch, lifecycleEpoch: 0, surfaceGeneration: 0).isNone())
}

@Test
func backOverlayStackDispatchesTopDown(): Unit {
    let ctx = testContext()
    let trace = State<String>("")
    let dialogClosed = State<Bool>(false)

    ctx.setOverlay(Overlay(
        handleEvent: {_, _ => false},
        render: {_ => trace.value = trace.value + "(popup:draw)"},
        owner: "popup"
    ))
    ctx.setOverlay(Overlay(
        handleEvent: {_, _ => false},
        render: {_ => trace.value = trace.value + "(dialog:draw)"},
        owner: "dialog",
        handleBack: {_ => dialogClosed.value = true; true}
    ))

    @Expect(ctx.hasBackOverlay())
    @Expect(ctx.dispatchOverlayBack())
    @Expect(dialogClosed.value)

    // The popup has no Back handler, so it must not swallow the intent.
    ctx.removeOverlay("dialog")
    @Expect(!ctx.hasBackOverlay())
    @Expect(!ctx.dispatchOverlayBack())
}

@Test
func backOverlayHandlerAnswersThroughTheController(): Unit {
    let ctx = testContext()
    let closed = State<Bool>(false)
    ctx.setOverlay(Overlay(
        handleEvent: {_, _ => false},
        render: {_ => },
        owner: "dialog",
        handleBack: {_ => closed.value = true; true}
    ))
    let controller = ApplicationBackController()
    controller.register(OverlayBackHandler(context: {=> Some(ctx)}),
        priority: BACK_PRIORITY_OVERLAY, name: "overlay")

    @Expect(controller.dispatchBack(InteractionOrigin.Touch, lifecycleEpoch: 0, surfaceGeneration: 0),
        BackDisposition.Consumed)
    @Expect(closed.value)

    // With no overlay open the same handler declines, so the page tier still gets Back.
    ctx.clearActiveOverlay()
    @Expect(controller.dispatchBack(InteractionOrigin.Touch, lifecycleEpoch: 0, surfaceGeneration: 0),
        BackDisposition.Unhandled)
}
