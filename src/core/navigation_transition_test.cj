package chui.core

/*
 * S3 acceptance: reversible transition progress and the touch edge recognizer.
 */

private func navLocation(id: String): RouteLocation { RouteLocation(id) }

@Test
func edgeRecognizerTracksHorizontallyAndCommitsPastTheThreshold(): Unit {
    let recognizer = EdgeBackRecognizer()
    @Expect(recognizer.pointerDown(5.0, 300.0, 400.0))
    @Expect(recognizer.isCandidate())

    // Inside the slop: still a candidate, pointer not taken.
    let slop = recognizer.pointerMove(11.0, 301.0)
    @Expect(!slop.consumed)

    // Past the slop and horizontal: tracking.
    let tracking = recognizer.pointerMove(120.0, 302.0)
    @Expect(tracking.consumed)
    @Expect(recognizer.isTracking())
    @Expect(tracking.progress > 0.2 && tracking.progress < 0.4)

    let settled = recognizer.pointerUp(220.0, 302.0, 300)
    @Expect(settled.consumed)
    @Expect(settled.finished)
    @Expect(settled.committed)
    @Expect(!recognizer.isTracking())
}

@Test
func edgeRecognizerRejectsAVerticalStart(): Unit {
    let recognizer = EdgeBackRecognizer()
    @Expect(recognizer.pointerDown(5.0, 300.0, 400.0))
    let update = recognizer.pointerMove(8.0, 380.0)
    @Expect(!update.consumed)
    @Expect(!recognizer.isTracking())
    let settled = recognizer.pointerUp(8.0, 380.0, 200)
    @Expect(!settled.committed)
}

@Test
func edgeRecognizerIgnoresPressesOutsideTheBand(): Unit {
    let recognizer = EdgeBackRecognizer()
    @Expect(!recognizer.pointerDown(120.0, 300.0, 400.0))
    @Expect(!recognizer.isCandidate())
    @Expect(!recognizer.pointerMove(200.0, 300.0).consumed)
}

@Test
func edgeRecognizerCancelDropsTheGesture(): Unit {
    let recognizer = EdgeBackRecognizer()
    @Expect(recognizer.pointerDown(5.0, 300.0, 400.0))
    @Expect(recognizer.pointerMove(150.0, 300.0).consumed)
    recognizer.cancel()
    @Expect(!recognizer.isTracking())
    @Expect(recognizer.progressValue(), Float32(0.0))
    @Expect(!recognizer.pointerUp(150.0, 300.0, 100).committed)
}

@Test
func edgeRecognizerMirrorsForRightToLeft(): Unit {
    let recognizer = EdgeBackRecognizer(leadingEdge: false)
    @Expect(!recognizer.pointerDown(5.0, 300.0, 400.0))
    @Expect(recognizer.pointerDown(395.0, 300.0, 400.0))
    let tracking = recognizer.pointerMove(300.0, 301.0)
    @Expect(tracking.consumed)
    @Expect(tracking.progress > 0.2 && tracking.progress < 0.3)
}

@Test
func coordinatorTimedPathReachesCommit(): Unit {
    let coordinator = NavigationTransitionCoordinator(durationMs: 200)
    @Expect(coordinator.beginTimed())
    @Expect(coordinator.progressValue(), Float32(0.0))
    @Expect(coordinator.advance(100), Float32(0.5))
    @Expect(coordinator.finish(), BackDisposition.Consumed)
    @Expect(coordinator.phaseValue(), TransitionPhase.Finished)
}

@Test
func coordinatorTouchPathCommitsTheTransactionOnce(): Unit {
    let navigator = ApplicationNavigator(navLocation("home"))
    let controller = ApplicationBackController()
    controller.register(navigator.backHandler(), priority: BACK_PRIORITY_CHILD_NAVIGATOR)
    @Expect(navigator.push(navLocation("detail")), NavigationResult.Applied)

    let coordinator = NavigationTransitionCoordinator()
    let transaction = controller.beginBackPreview(
        InteractionOrigin.Touch, lifecycleEpoch: 0, surfaceGeneration: 0).getOrThrow()
    @Expect(coordinator.begin(transaction))
    coordinator.seek(0.6)
    @Expect(coordinator.progressValue(), Float32(0.6))
    @Expect(navigator.currentEntry().location.id, "detail")

    @Expect(coordinator.finish(), BackDisposition.Consumed)
    @Expect(navigator.currentEntry().location.id, "home")
    // The coordinator is settled; a second finish is rejected.
    @Expect(coordinator.finish(), BackDisposition.Rejected)
}

@Test
func coordinatorReverseCancelsWithoutRouteChange(): Unit {
    let navigator = ApplicationNavigator(navLocation("home"))
    let controller = ApplicationBackController()
    controller.register(navigator.backHandler(), priority: BACK_PRIORITY_CHILD_NAVIGATOR)
    @Expect(navigator.push(navLocation("detail")), NavigationResult.Applied)

    let coordinator = NavigationTransitionCoordinator()
    let transaction = controller.beginBackPreview(
        InteractionOrigin.Touch, lifecycleEpoch: 0, surfaceGeneration: 0).getOrThrow()
    @Expect(coordinator.begin(transaction))
    coordinator.seek(0.9)
    coordinator.reverse()
    @Expect(coordinator.phaseValue(), TransitionPhase.Cancelled)
    @Expect(coordinator.progressValue(), Float32(0.0))
    @Expect(navigator.currentEntry().location.id, "detail")
    @Expect(transaction.isSettled())
}

@Test
func coordinatorReducedMotionSkipsTheTimeline(): Unit {
    let coordinator = NavigationTransitionCoordinator(durationMs: 300, reducedMotion: true)
    @Expect(coordinator.beginTimed())
    @Expect(coordinator.progressValue(), Float32(1.0))
    @Expect(coordinator.finish(), BackDisposition.Consumed)
}

@Test
func navigationTouchAndKeyboardReachTheSameRouteState(): Unit {
    let touchNavigator = ApplicationNavigator(navLocation("home"))
    let touchController = ApplicationBackController()
    touchController.register(touchNavigator.backHandler(), priority: BACK_PRIORITY_CHILD_NAVIGATOR)
    @Expect(touchNavigator.push(navLocation("detail")), NavigationResult.Applied)
    let coordinator = NavigationTransitionCoordinator()
    let transaction = touchController.beginBackPreview(
        InteractionOrigin.Touch, lifecycleEpoch: 0, surfaceGeneration: 0).getOrThrow()
    @Expect(coordinator.begin(transaction))
    coordinator.seek(1.0)
    @Expect(coordinator.finish(), BackDisposition.Consumed)

    let keyNavigator = ApplicationNavigator(navLocation("home"))
    let keyController = ApplicationBackController(policy: BackInputPolicy(keyboard: true))
    keyController.register(keyNavigator.backHandler(), priority: BACK_PRIORITY_CHILD_NAVIGATOR)
    @Expect(keyNavigator.push(navLocation("detail")), NavigationResult.Applied)
    @Expect(keyController.dispatchBack(InteractionOrigin.Keyboard,
        lifecycleEpoch: 0, surfaceGeneration: 0), BackDisposition.Consumed)

    // Same route outcome and the same lifecycle ordering, whichever source started it.
    @Expect(touchNavigator.currentEntry().location.id, keyNavigator.currentEntry().location.id)
    @Expect(touchNavigator.lifecycleLines(), keyNavigator.lifecycleLines())
}
