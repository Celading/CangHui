package chui.core

/*
 * I4 acceptance: edge feedback is data the framework owns, not style the product guesses.
 *
 * The consumer built this four times — scrim, edge line, pill, arrow — each time deriving the
 * commit threshold and the arm state by hand. These tests pin the policy that was being
 * re-derived: the threshold, RTL leading-edge resolution, reduced motion, and the rule that an
 * open overlay or a missing destination means no feedback at all.
 */

@Test
func feedbackTracksProgressAndArmsAtTheThreshold(): Unit {
    let source = NavigationEdgeFeedbackSource(commitThreshold: 0.35)
    let below = source.feedback(NavigationEdgeKind.Back, NavigationEdgeSide.Leading, 0.2)
    @Expect(below.phase, NavigationEdgePhase.Tracking)
    @Expect(!below.armed)
    @Expect(below.isVisible())

    let atThreshold = source.feedback(NavigationEdgeKind.Back, NavigationEdgeSide.Leading, 0.35)
    @Expect(atThreshold.phase, NavigationEdgePhase.Armed)
    @Expect(atThreshold.armed)

    let past = source.feedback(NavigationEdgeKind.Back, NavigationEdgeSide.Leading, 0.9)
    @Expect(past.phase, NavigationEdgePhase.Armed)
    @Expect(past.armed)
}

@Test
func cancelledFeedbackLeavesNothingPainted(): Unit {
    let source = NavigationEdgeFeedbackSource()
    let cancelled = source.cancelled(NavigationEdgeKind.Back, NavigationEdgeSide.Leading)
    @Expect(cancelled.phase, NavigationEdgePhase.Cancelled)
    @Expect(!cancelled.isVisible())
    @Expect(cancelled.progress, Float32(0.0))
    @Expect(!cancelled.armed)
}

@Test
func committedFeedbackIsFullyAdvanced(): Unit {
    let source = NavigationEdgeFeedbackSource()
    let committed = source.committed(NavigationEdgeKind.Forward, NavigationEdgeSide.Trailing)
    @Expect(committed.phase, NavigationEdgePhase.Committed)
    @Expect(committed.isVisible())
    @Expect(committed.progress, Float32(1.0))
    @Expect(committed.armed)
}

@Test
func reducedMotionDoesNotAnimateIntermediates(): Unit {
    let source = NavigationEdgeFeedbackSource(commitThreshold: 0.35, reducedMotion: true)
    let tracking = source.feedback(NavigationEdgeKind.Back, NavigationEdgeSide.Leading, 0.2)
    // Not armed yet: reduced motion paints nothing rather than a slow partial scrim.
    @Expect(tracking.displayProgress(), Float32(0.0))
    let armed = source.feedback(NavigationEdgeKind.Back, NavigationEdgeSide.Leading, 0.6)
    @Expect(armed.displayProgress(), Float32(1.0))

    // The full-motion source keeps the real position.
    let full = NavigationEdgeFeedbackSource(commitThreshold: 0.35, reducedMotion: false)
    @Expect(full.feedback(NavigationEdgeKind.Back, NavigationEdgeSide.Leading, 0.2)
        .displayProgress(), Float32(0.2))
}

@Test
func rtlResolvesTheLeadingEdgeToTheRight(): Unit {
    let ltr = NavigationEdgeFeedbackSource(rightToLeft: false)
    @Expect(ltr.leadingEdgeIsRight() == false)
    @Expect(ltr.physicallyOnLeft(NavigationEdgeSide.Leading))
    @Expect(!ltr.physicallyOnLeft(NavigationEdgeSide.Trailing))

    // The bug this prevents: an RTL surface responding to the physical left edge because the
    // band was computed from a constant instead of the resolved side.
    let rtl = NavigationEdgeFeedbackSource(rightToLeft: true)
    @Expect(rtl.leadingEdgeIsRight())
    @Expect(!rtl.physicallyOnLeft(NavigationEdgeSide.Leading))
    @Expect(rtl.physicallyOnLeft(NavigationEdgeSide.Trailing))
}

@Test
func forwardFeedbackCarriesForwardKind(): Unit {
    let source = NavigationEdgeFeedbackSource()
    let feedback = source.feedback(NavigationEdgeKind.Forward, NavigationEdgeSide.Trailing, 0.5)
    @Expect(feedback.kind, NavigationEdgeKind.Forward)
    @Expect(feedback.side, NavigationEdgeSide.Trailing)
    // Back and Forward are never conflated: the consumer's original gap.
    @Expect(feedback.kind != NavigationEdgeKind.Back)
}

@Test
func noFeedbackWithoutADestination(): Unit {
    // Forward without a forward entry must not paint an affordance the gesture cannot deliver.
    @Expect(!NavigationEdgeFeedbackSource.allowsGesture(false, false))
    @Expect(NavigationEdgeFeedbackSource.allowsGesture(false, true))
}

@Test
func openOverlayBlocksEdgeFeedback(): Unit {
    // An overlay owns Back before the edge does, so a drag over a dialog paints nothing.
    @Expect(!NavigationEdgeFeedbackSource.allowsGesture(true, true))
}

@Test
func progressIsClampedAtBothEnds(): Unit {
    let source = NavigationEdgeFeedbackSource()
    @Expect(source.feedback(NavigationEdgeKind.Back, NavigationEdgeSide.Leading, -3.0)
        .progress, Float32(0.0))
    @Expect(source.feedback(NavigationEdgeKind.Back, NavigationEdgeSide.Leading, 4.0)
        .progress, Float32(1.0))
}

@Test
func generationTravelsWithTheFeedback(): Unit {
    let source = NavigationEdgeFeedbackSource(generation: UInt64(5))
    @Expect(source.feedback(NavigationEdgeKind.Back, NavigationEdgeSide.Leading, 0.4)
        .generation, UInt64(5))
    source.setGeneration(UInt64(6))
    @Expect(source.committed(NavigationEdgeKind.Back, NavigationEdgeSide.Leading)
        .generation, UInt64(6))
}

@Test
func presentationMapsToTheFeedbackTarget(): Unit {
    @Expect(navigationEdgeTarget(RoutePresentation.Modal), NavigationEdgeTarget.Modal)
    @Expect(navigationEdgeTarget(RoutePresentation.Sheet), NavigationEdgeTarget.Sheet)
    @Expect(navigationEdgeTarget(RoutePresentation.Stack), NavigationEdgeTarget.Page)
    @Expect(navigationEdgeTarget(RoutePresentation.Root), NavigationEdgeTarget.Page)
}

@Test
func describeIsStableAndComplete(): Unit {
    let source = NavigationEdgeFeedbackSource(rightToLeft: true, generation: UInt64(3))
    let text = source.committed(NavigationEdgeKind.Forward, NavigationEdgeSide.Leading,
        target: NavigationEdgeTarget.Sheet).describe()
    @Expect(text, "kind=forward side=leading progress=1.000 phase=committed " +
        "target=sheet armed=true reduced_motion=false generation=3")
}
