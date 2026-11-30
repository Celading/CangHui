package chui.desktop

/**
 * Decides whether a multi-window pass renders.
 *
 * The established loop renders every pass. That is what makes plain mutable fields work: a body
 * that reads a `var` is rebuilt every pass, so the write is discovered without any invalidation
 * signal. Skipping a pass is therefore an explicit trade — cheap idle cost in exchange for
 * requiring every driver of a rebuild to announce itself.
 *
 * `skipCleanWindows` is off by default so adopting this type changes nothing. When it is on, a pass
 * still renders if input arrived, owner work is queued, a frame was requested, or the window has
 * never drawn. Only a pass where all of those are false is skipped.
 */
public class ManagedIdlePolicy {
    /** Whether this policy may skip a pass at all. */
    public let skipEnabled: Bool

    public init(skipCleanWindows!: Bool = false) {
        this.skipEnabled = skipCleanWindows
    }

    /**
     * True when this pass must render.
     *
     * `everRendered` defaults to true so a caller that has its own first-frame tracking is not
     * forced to pass it; the managed loop passes its real value so a fresh window can never be
     * skipped before it has drawn.
     */
    public func shouldRender(
        eventsWaiting!: Bool,
        ownersWaiting!: Bool,
        frameRequested!: Bool,
        everRendered!: Bool = true
    ): Bool {
        if (!skipEnabled) { return true }
        if (!everRendered) { return true }
        eventsWaiting || ownersWaiting || frameRequested
    }
}
