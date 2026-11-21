package chui.core

import sdl.UiEvent

/*
 * I1 acceptance: the edge recognizer measures time instead of trusting it.
 *
 * The failure these tests exist for: a host whose clock does not advance, or whose timestamps
 * regress, used to produce a velocity of `dx / 1ms` — a commit on every release. A wrong clock
 * must cancel the gesture, never complete one.
 */

private func edgeAt(clock: ?NavigationClock): EdgeBackRecognizer {
    EdgeBackRecognizer(clock: clock)
}

@Test
func fixedClockSlowDragDoesNotCommit(): Unit {
    // 300pt of travel over 900ms is 333pt/s, well under the 500pt/s velocity gate, and the
    // distance is under the 35% commit point of a 1200pt surface.
    let clock = FixedNavigationClock(nowMs: 1000)
    let recogniser = edgeAt(clock)
    @Expect(recogniser.pointerDown(5.0, 200.0, 1200.0))
    let move = recogniser.pointerMove(305.0, 200.0)
    @Expect(move.consumed)
    clock.advance(900)
    let up = recogniser.pointerUpWithClock(305.0, 200.0)
    @Expect(up.finished)
    @Expect(!up.committed)
    @Expect(!up.clockRejected)
}

@Test
func fixedClockFastDragCommits(): Unit {
    let clock = FixedNavigationClock(nowMs: 0)
    let recogniser = edgeAt(clock)
    @Expect(recogniser.pointerDown(5.0, 200.0, 1200.0))
    @Expect(recogniser.pointerMove(105.0, 200.0).consumed)
    clock.advance(80) // 100pt in 80ms = 1250pt/s
    let up = recogniser.pointerUpWithClock(105.0, 200.0)
    @Expect(up.committed)
    @Expect(!up.clockRejected)
}

@Test
func constantTimestampCannotForceCommit(): Unit {
    // A clock that never advances is the iOS MonoTime failure: without a duration there is no
    // velocity, and reading it as "instantaneous" would commit every short drag.
    let clock = FixedNavigationClock(nowMs: 4242)
    let recogniser = edgeAt(clock)
    @Expect(recogniser.pointerDown(5.0, 200.0, 1200.0))
    @Expect(recogniser.pointerMove(45.0, 200.0).consumed)
    let up = recogniser.pointerUpWithClock(45.0, 200.0)
    @Expect(up.finished)
    @Expect(up.clockRejected)
    @Expect(!up.committed)
}

@Test
func regressedTimestampCannotCommit(): Unit {
    // A timestamp that goes backwards must not shrink the interval into a fake flick.
    let clock = RegressingNavigationClock()
    let recogniser = edgeAt(clock)
    @Expect(recogniser.pointerDown(5.0, 200.0, 1200.0))
    @Expect(recogniser.pointerMove(45.0, 200.0).consumed)
    let up = recogniser.pointerUpWithClock(45.0, 200.0)
    @Expect(!up.committed)
    @Expect(up.clockRejected)
}

@Test
func explicitZeroOrNegativeElapsedCannotCommit(): Unit {
    let recogniser = EdgeBackRecognizer()
    @Expect(recogniser.pointerDown(5.0, 200.0, 1200.0))
    @Expect(recogniser.pointerMove(45.0, 200.0).consumed)
    let zero = recogniser.pointerUp(45.0, 200.0, 0)
    @Expect(zero.clockRejected)
    @Expect(!zero.committed)

    @Expect(recogniser.pointerDown(5.0, 200.0, 1200.0))
    @Expect(recogniser.pointerMove(45.0, 200.0).consumed)
    let negative = recogniser.pointerUp(45.0, 200.0, -16)
    @Expect(negative.clockRejected)
    @Expect(!negative.committed)
}

@Test
func implausibleVelocityIsAClockFaultNotAFlick(): Unit {
    // 600pt in 1ms is 600000pt/s; no gesture reaches it, so it reads as a broken sample.
    let recogniser = EdgeBackRecognizer()
    @Expect(recogniser.pointerDown(5.0, 200.0, 1200.0))
    @Expect(recogniser.pointerMove(605.0, 200.0).consumed)
    let up = recogniser.pointerUp(605.0, 200.0, 1)
    @Expect(up.clockRejected)
    @Expect(!up.committed)
}

@Test
func explicitElapsedKeepsWorkingForHostsThatMeasureIt(): Unit {
    // The old overload must stay usable: CorePlayer measures its own interval.
    let recogniser = EdgeBackRecognizer()
    @Expect(recogniser.pointerDown(5.0, 200.0, 1200.0))
    @Expect(recogniser.pointerMove(105.0, 200.0).consumed)
    let up = recogniser.pointerUp(105.0, 200.0, 80)
    @Expect(up.committed)
    @Expect(!up.clockRejected)
}

@Test
func timeOriginIsOpaqueAndElapsedStartsAtPress(): Unit {
    // The origin is arbitrary: a clock that starts far from zero behaves identically.
    let clock = FixedNavigationClock(nowMs: 9_000_000)
    let recogniser = edgeAt(clock)
    @Expect(recogniser.pointerDown(5.0, 200.0, 1200.0))
    @Expect(recogniser.pointerMove(305.0, 200.0).consumed)
    clock.advance(900)
    @Expect(!recogniser.pointerUpWithClock(305.0, 200.0).committed)
}

/* A clock that moves backwards after the press, to prove the recognizer rejects it. */
private class RegressingNavigationClock <: NavigationClock {
    private var calls = 0

    init() {}

    public func nowMs(): Int64 {
        calls += 1
        if (calls == 1) { 5000 } else { 4000 }
    }
}
