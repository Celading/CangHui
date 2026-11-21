package chui.core

import sdl.UiEvent

/*
 * I3 acceptance: a locked edge drag takes the pointer away from the tree exactly once.
 *
 * The failure these tests exist for: the same drag scrolled the list and activated the control
 * it started on, because the tree kept receiving move/up after the navigation locked.
 */

@Test
func pressBelongsToTheTreeBeforeLock(): Unit {
    let arbiter = EdgePointerArbiter()
    let down = arbiter.pointerDown(1)
    @Expect(down.ownership, PointerOwnership.Tree)
    @Expect(down.event.isNone())
    @Expect(!down.treeMuted)

    // A vertical movement never locks, so the tree keeps the pointer and can scroll.
    let move = arbiter.update(false, 1)
    @Expect(move.ownership, PointerOwnership.Tree)
    @Expect(!arbiter.isTreeMuted(1))
}

@Test
func lockHandsOffWithExactlyOneCancellation(): Unit {
    let arbiter = EdgePointerArbiter()
    let _ = arbiter.pointerDown(4)
    let handOff = arbiter.update(true, 4)
    @Expect(handOff.ownership, PointerOwnership.HandOff)
    @Expect(handOff.treeMuted)
    @Expect(arbiter.isTreeMuted(4))
    @Expect(arbiter.cancellationDelivered())

    // The duplicate case: asking again must not produce a second PointerCancelled, or a control
    // that never saw the press gets a bogus cancel.
    let again = arbiter.update(true, 4)
    @Expect(again.ownership, PointerOwnership.Navigation)
    @Expect(again.event.isNone())

    let third = arbiter.update(false, 4)
    @Expect(third.ownership, PointerOwnership.Navigation)
    @Expect(third.event.isNone())
}

@Test
func settleReturnsThePointerWithoutASecondCancel(): Unit {
    let arbiter = EdgePointerArbiter()
    let _ = arbiter.pointerDown(2)
    let handOff = arbiter.update(true, 2)
    @Expect(match (handOff.event) {
        case Some(UiEvent.PointerCancelled) => true
        case _ => false
    })

    let settled = arbiter.settle(2)
    @Expect(settled.ownership, PointerOwnership.Released)
    @Expect(settled.event.isNone())
    @Expect(!arbiter.isTreeMuted(2))
    @Expect(!arbiter.hasOwnership())
}

@Test
func aNewSequenceStartsCleanAfterSettle(): Unit {
    let arbiter = EdgePointerArbiter()
    let _ = arbiter.pointerDown(9)
    let _ = arbiter.update(true, 9)
    let _ = arbiter.settle(9)

    // The next press is a fresh gesture: tree first, and a lock cancels exactly once again.
    let next = arbiter.pointerDown(9)
    @Expect(next.ownership, PointerOwnership.Tree)
    let handOff = arbiter.update(true, 9)
    @Expect(handOff.ownership, PointerOwnership.HandOff)
    @Expect(handOff.event.isSome())
}

@Test
func duplicateSettleDoesNotDoubleSettle(): Unit {
    let arbiter = EdgePointerArbiter()
    let _ = arbiter.pointerDown(3)
    let _ = arbiter.update(true, 3)
    let first = arbiter.settle(3)
    let second = arbiter.settle(3)
    @Expect(first.ownership, PointerOwnership.Released)
    @Expect(second.ownership, PointerOwnership.Released)
    @Expect(second.event.isNone())
}

@Test
func hostAbortSettlesLikeARelease(): Unit {
    let arbiter = EdgePointerArbiter()
    let _ = arbiter.pointerDown(6)
    let _ = arbiter.update(true, 6)
    let aborted = arbiter.abort(6)
    @Expect(aborted.ownership, PointerOwnership.Released)
    @Expect(!arbiter.hasOwnership())
}

@Test
func aSecondPointerNeverStealsTheFirstGesturesMute(): Unit {
    let arbiter = EdgePointerArbiter()
    let _ = arbiter.pointerDown(1)
    let _ = arbiter.update(true, 1)
    // A different pointer is unaffected: the mute is per pointer, not global.
    @Expect(!arbiter.isTreeMuted(2))
    let other = arbiter.update(false, 2)
    @Expect(other.ownership, PointerOwnership.Tree)
    @Expect(arbiter.isTreeMuted(1))
}

@Test
func recognizerReportsTheHandOffUpdate(): Unit {
    // The arbiter is only useful if the recognizer says when the lock happened; this pins the
    // contract between the two so `tookPointer` cannot silently stop being reported.
    let recogniser = EdgeBackRecognizer()
    @Expect(recogniser.pointerDown(5.0, 100.0, 800.0))
    let before = recogniser.pointerMove(8.0, 100.0)
    @Expect(!before.tookPointer)
    let lock = recogniser.pointerMove(40.0, 100.0)
    @Expect(lock.tookPointer)
    @Expect(recogniser.ownsPointer())
    let after = recogniser.pointerMove(60.0, 100.0)
    @Expect(!after.tookPointer)
}
