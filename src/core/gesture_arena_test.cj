package chui.core

/*
 * G1–G3 acceptance: recognizers declare intent, the arena decides once, and multiple pointers are
 * representable at all.
 *
 * The structural defect these cover was proven from source at HEAD rather than from a red test:
 * `UiEvent.MouseDown` carries `(MouseButton, Float32, Float32)` with no pointer id
 * (`sdl/src/events.cj:317`), while the portable `PointerEvent` does carry `pointerId`
 * (`sdl/src/input_coordinates.cj:106`). `GestureSurfaceRuntime` therefore keeps one press slot
 * (`interaction_surface.cj:46-49`), so a second finger overwrites the first and pinch cannot be
 * expressed. A compile-time probe only proves the names are absent, which is why the evidence
 * recorded for this packet is the source shape, not a fabricated red assertion.
 */

/** A recognizer that claims on demand, so arbitration can be tested without a pointer. */
private class FakeRecognizer <: GestureRecognizer {
    private let name: String
    private let rank: Int64
    var accepted = false
    var rejected = 0

    init(name: String, rank!: Int64 = 0) {
        this.name = name
        this.rank = rank
    }

    public func identity(): String { name }

    public func priority(): Int64 { rank }

    public func onClaim(arena: GestureArena): Unit { arena.claim(this) }

    public func onReject(): Unit { rejected += 1 }

    public func onAccept(): Unit { accepted = true }
}

@Test
func firstClaimWinsAndLoserIsToldExactlyOnce(): Unit {
    let arena = GestureArena()
    let first = FakeRecognizer("first")
    let second = FakeRecognizer("second")
    arena.add(first)
    arena.add(second)
    first.onClaim(arena)
    second.onClaim(arena)
    let outcome = arena.resolve()
    @Expect(outcome == ArenaOutcome.Won)
    @Expect(arena.winnerIdentity().getOrThrow(), "first")
    @Expect(first.accepted)
    @Expect(!second.accepted)
    @Expect(second.rejected, 1)
    // Exactly once: a second resolve must not re-reject.
    let _ = arena.resolve()
    @Expect(second.rejected, 1)
}

@Test
func twoRecognizersCannotBothWin(): Unit {
    let arena = GestureArena()
    let a = FakeRecognizer("a")
    let b = FakeRecognizer("b")
    arena.add(a)
    arena.add(b)
    a.onClaim(arena)
    b.onClaim(arena)
    let _ = arena.resolve()
    @Expect(!(a.accepted && b.accepted))
    @Expect(a.accepted || b.accepted)
}

@Test
func priorityBreaksAClaimTie(): Unit {
    // Both claim; the lower priority number wins regardless of claim order.
    let arena = GestureArena()
    let low = FakeRecognizer("scale", rank: SCALE_PRIORITY)
    let high = FakeRecognizer("rotation", rank: ROTATION_PRIORITY)
    arena.add(high)
    arena.add(low)
    high.onClaim(arena)
    low.onClaim(arena)
    let _ = arena.resolve()
    @Expect(arena.winnerIdentity().getOrThrow(), "scale")
}

@Test
func lateClaimAfterResolveIsRefused(): Unit {
    // An arena that changes its mind mid-gesture produces two owners for one gesture.
    let arena = GestureArena()
    let early = FakeRecognizer("early")
    let late = FakeRecognizer("late")
    arena.add(early)
    arena.add(late)
    early.onClaim(arena)
    let _ = arena.resolve()
    late.onClaim(arena)
    @Expect(arena.claimCount(), 1)
    let _ = arena.resolve()
    @Expect(arena.winnerIdentity().getOrThrow(), "early")
    @Expect(late.rejected, 0)
}

@Test
func silenceProducesNoWinner(): Unit {
    let arena = GestureArena()
    let quiet = FakeRecognizer("quiet")
    arena.add(quiet)
    @Expect(arena.resolve() == ArenaOutcome.Unclaimed)
    @Expect(arena.winnerIdentity().isNone())
    // A recognizer that never asked is not a loser.
    @Expect(quiet.rejected, 0)
}

@Test
func secondPointerDoesNotOverwriteTheFirst(): Unit {
    // The defect this exists for: one press slot meant the second finger replaced the first.
    let tracker = PointerTracker()
    tracker.down(1, 10.0, 10.0)
    tracker.down(2, 30.0, 30.0)
    @Expect(tracker.count(), 2)
    @Expect(tracker.isDown(1))
    @Expect(tracker.isDown(2))
    let (cx, cy) = tracker.centroid().getOrThrow()
    @Expect(cx, 20.0)
    @Expect(cy, 20.0)
}

@Test
func liftingAPointerRemovesItFromTheCount(): Unit {
    let tracker = PointerTracker()
    tracker.down(1, 0.0, 0.0)
    tracker.down(2, 10.0, 0.0)
    @Expect(tracker.count(), 2)
    tracker.up(1)
    @Expect(tracker.count(), 1)
    @Expect(!tracker.isDown(1))
    // Lifting again is a no-op, not an error and not a negative count.
    tracker.up(1)
    @Expect(tracker.count(), 1)
}

@Test
func unknownPointerMoveIsNotAdoptedAsAGhost(): Unit {
    // A stale event from a previous gesture must not resurrect a pointer nobody is holding.
    let tracker = PointerTracker()
    tracker.down(1, 5.0, 5.0)
    tracker.move(7, 100.0, 100.0)
    @Expect(tracker.count(), 1)
    @Expect(!tracker.isDown(7))
    let (ghostX, _) = tracker.centroid().getOrThrow()
    @Expect(ghostX, 5.0)
}

@Test
func repeatedDownForOneIdUpdatesInsteadOfAdding(): Unit {
    let tracker = PointerTracker()
    tracker.down(1, 0.0, 0.0)
    tracker.down(1, 50.0, 50.0)
    @Expect(tracker.count(), 1)
    let (movedX, _) = tracker.centroid().getOrThrow()
    @Expect(movedX, 50.0)
}

@Test
func spreadAndAngleNeedTwoPointers(): Unit {
    let tracker = PointerTracker()
    tracker.down(1, 0.0, 0.0)
    @Expect(tracker.spread().isNone())
    @Expect(tracker.angle().isNone())
    tracker.down(2, 30.0, 40.0)
    @Expect(tracker.spread().getOrThrow(), 50.0)
}

@Test
func scaleClaimsOnlyAfterTheThreshold(): Unit {
    let tracker = PointerTracker()
    let recognizer = ScaleGestureRecognizer(tracker, thresholdRatio: 0.1)
    let arena = GestureArena()
    arena.add(recognizer)
    tracker.down(1, 0.0, 0.0)
    tracker.down(2, 100.0, 0.0)
    // Baseline sample: no claim yet.
    recognizer.sample(arena)
    @Expect(arena.claimCount(), 0)
    // 10% wider: still inside the threshold.
    tracker.move(2, 110.0, 0.0)
    recognizer.sample(arena)
    @Expect(arena.claimCount(), 0)
    // 30% wider: claims.
    tracker.move(2, 130.0, 0.0)
    recognizer.sample(arena)
    @Expect(arena.claimCount(), 1)
}

@Test
func scaleNeverClaimsWithOnePointer(): Unit {
    let tracker = PointerTracker()
    let recognizer = ScaleGestureRecognizer(tracker)
    let arena = GestureArena()
    tracker.down(1, 0.0, 0.0)
    tracker.move(1, 500.0, 500.0)
    recognizer.sample(arena)
    @Expect(arena.claimCount(), 0)
}

@Test
func rotationClaimsOnlyAfterTheThreshold(): Unit {
    let tracker = PointerTracker()
    let recognizer = RotationGestureRecognizer(tracker)
    let arena = GestureArena()
    tracker.down(1, 0.0, 0.0)
    tracker.down(2, 100.0, 0.0)
    recognizer.sample(arena)
    @Expect(arena.claimCount(), 0)
    // Nudge: about 2 degrees, below the 6-degree threshold.
    tracker.move(2, 100.0, 3.0)
    recognizer.sample(arena)
    @Expect(arena.claimCount(), 0)
    // Turn well past it.
    tracker.move(2, 0.0, 100.0)
    recognizer.sample(arena)
    @Expect(arena.claimCount(), 1)
}

@Test
func pinchOutranksRotationWhenBothFire(): Unit {
    // Both recognizers sample the same two-pointer gesture and both claim; the arena must pick one.
    let tracker = PointerTracker()
    let arena = GestureArena()
    let scale = ScaleGestureRecognizer(tracker, thresholdRatio: 0.1)
    let rotation = RotationGestureRecognizer(tracker)
    arena.add(scale)
    arena.add(rotation)
    tracker.down(1, 0.0, 0.0)
    tracker.down(2, 100.0, 0.0)
    scale.sample(arena)
    rotation.sample(arena)
    // Move far enough to trip both: distance 200 and a 45-degree turn.
    tracker.move(2, 200.0, 200.0)
    scale.sample(arena)
    rotation.sample(arena)
    let _ = arena.resolve()
    @Expect(arena.winnerIdentity().getOrThrow(), "scale")
    @Expect(scale.wasAccepted())
    @Expect(!rotation.wasAccepted())
    @Expect(rotation.rejectionCount(), 1)
}

@Test
func arenaResetAllowsASecondGesture(): Unit {
    let tracker = PointerTracker()
    let arena = GestureArena()
    let scale = ScaleGestureRecognizer(tracker, thresholdRatio: 0.1)
    arena.add(scale)
    tracker.down(1, 0.0, 0.0)
    tracker.down(2, 100.0, 0.0)
    scale.sample(arena)
    tracker.move(2, 150.0, 0.0)
    scale.sample(arena)
    let _ = arena.resolve()
    @Expect(arena.isSettled())
    arena.reset()
    scale.reset()
    @Expect(!arena.isSettled())
    @Expect(arena.claimCount(), 0)
    @Expect(arena.winnerIdentity().isNone())
}
