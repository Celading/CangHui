package chui.desktop

import std.unittest.*
import std.unittest.testmacro.*

/**
 * Counterexamples for the opt-in clean-window skip.
 *
 * The default has to stay "every pass renders", because the existing mediaqueries, animations and
 * any consumer that reads a mutable field from its body rely on it. These tests pin both halves:
 * the default is unchanged, and the skip only engages when a caller asked for it AND the frame is
 * provably clean.
 */
@Test
func theSkipIsOffUnlessTheApplicationAskedForIt(): Unit {
    let policy = ManagedIdlePolicy()
    @Expect(policy.skipEnabled, false)
    // With the feature off, a pass renders regardless of how clean it looks.
    @Expect(policy.shouldRender(eventsWaiting: false, ownersWaiting: false, frameRequested: false), true)
}

@Test
func anApplicationThatAskedForItStillRendersWhenInputArrived(): Unit {
    let policy = ManagedIdlePolicy(skipCleanWindows: true)
    @Expect(policy.skipEnabled, true)
    // Input is exactly the case the skip must not swallow.
    @Expect(policy.shouldRender(eventsWaiting: true, ownersWaiting: false, frameRequested: false), true)
}

@Test
func anApplicationThatAskedForItStillRendersWhenOwnerWorkIsQueued(): Unit {
    let policy = ManagedIdlePolicy(skipCleanWindows: true)
    @Expect(policy.shouldRender(eventsWaiting: false, ownersWaiting: true, frameRequested: false), true)
}

@Test
func anApplicationThatAskedForItStillRendersWhenAFrameWasRequested(): Unit {
    let policy = ManagedIdlePolicy(skipCleanWindows: true)
    @Expect(policy.shouldRender(eventsWaiting: false, ownersWaiting: false, frameRequested: true), true)
}

@Test
func onlyAProvablyCleanPassIsSkipped(): Unit {
    let policy = ManagedIdlePolicy(skipCleanWindows: true)
    @Expect(policy.shouldRender(eventsWaiting: false, ownersWaiting: false, frameRequested: false), false)
}

/**
 * The very first pass of a window must render even when nothing is queued. A skip decision made
 * before anything has ever been drawn would leave a window permanently blank, and the run loop
 * would then wait an idle interval forever on a window that never produced a frame.
 */
@Test
func theFirstPassOfAWindowIsNeverSkipped(): Unit {
    let policy = ManagedIdlePolicy(skipCleanWindows: true)
    @Expect(policy.shouldRender(eventsWaiting: false, ownersWaiting: false, frameRequested: false,
        everRendered: false), true)
    @Expect(policy.shouldRender(eventsWaiting: false, ownersWaiting: false, frameRequested: false,
        everRendered: true), false)
}
