package chui.core

import sdl.UiEvent

/*
 * Pointer ownership between an edge gesture and the product tree.
 *
 * Once a horizontal edge drag locks, two things must both be true: the navigation owns the
 * gesture, and the tree underneath must not also act on it. CorePlayer hit exactly the failure
 * this exists to prevent — an edge drag that scrolled the list and activated the control it
 * started on, because the same pointer kept being delivered to both.
 *
 * The handover is one event in each direction, and the rule is deliberately small enough to
 * state in one place instead of leaving each host to rediscover it:
 *
 *   1. the update where the recognizer reports `tookPointer` true is the last one the tree sees;
 *   2. the host sends exactly one `PointerCancelled` to the tree at that moment;
 *   3. the host forwards no further move/up/cancel for that pointer to the tree;
 *   4. on release or cancel the navigation settles, and the next pointer sequence starts clean.
 *
 * This is not a second pointer model. It is the existing `UiEvent.PointerCancelled` plus an
 * accounting rule that makes "exactly once" checkable.
 */

/** What the host should do with the pointer this update. */
public enum PointerOwnership <: Equatable<PointerOwnership> {
    /** The tree keeps the pointer: nothing has locked, so a tap or a scroll must still work. */
    | Tree
    /** The gesture just took it: deliver one `PointerCancelled` to the tree, then stop. */
    | HandOff
    /** The gesture owns it: forward nothing to the tree. */
    | Navigation
    /** The gesture finished: the next press may reach the tree again. */
    | Released

    public func code(): Int64 {
        match (this) {
            case Tree => 0
            case HandOff => 1
            case Navigation => 2
            case Released => 3
        }
    }

    public operator func ==(other: PointerOwnership): Bool { this.code() == other.code() }

    public operator func !=(other: PointerOwnership): Bool { !(this == other) }
}

/** One settled ownership decision, plus the event the host must deliver, if any. */
public struct PointerHandoff {
    public let ownership: PointerOwnership
    /**
     * The single event the host must deliver to the product tree on this update.
     *
     * `None` on every update except the hand-off and only there, which is what makes
     * "exactly once" a property of the struct rather than of the host's care.
     */
    public let event: ?UiEvent
    /** True when the tree must stop receiving this pointer from now until `Released`. */
    public let treeMuted: Bool

    public init(ownership: PointerOwnership, event!: ?UiEvent = None, treeMuted!: Bool = false) {
        this.ownership = ownership
        this.event = event
        this.treeMuted = treeMuted
    }
}

/**
 * Tracks one pointer's ownership across a gesture.
 *
 * Deliberately dumb: it does not recognise gestures, it only records who owns the pointer and
 * answers with the event the host owes the tree. `EdgeBackRecognizer` decides when to lock; this
 * decides what that means for delivery.
 */
public class EdgePointerArbiter {
    private var pointerId: UInt64 = 0
    private var active = false
    private var mutedId: UInt64 = 0
    private var muted = false
    private var cancelledOnce = false

    public init() {}

    /** True while the tree must not receive events for `pointerId`. */
    public func isTreeMuted(pointerId: UInt64): Bool {
        muted && mutedId == pointerId
    }

    /** True between a hand-off and the settle; diagnostics and receipts. */
    public func hasOwnership(): Bool { muted }

    /**
     * Records the press.
     *
     * A press always starts with the tree: until the gesture locks, a tap and a vertical
     * scroll both belong to the product.
     */
    public func pointerDown(pointerId: UInt64): PointerHandoff {
        this.pointerId = pointerId
        active = true
        mutedId = pointerId
        muted = false
        cancelledOnce = false
        PointerHandoff(PointerOwnership.Tree)
    }

    /**
     * Reports what the update means for delivery.
     *
     * `tookPointer` comes straight from `EdgeBackUpdate.tookPointer`. Passing it true more
     * than once for the same pointer is the duplicate-cancel bug, so the second report is
     * ignored rather than answering with a second event.
     */
    public func update(tookPointer: Bool, pointerId: UInt64): PointerHandoff {
        if (!active || pointerId != this.pointerId) { return PointerHandoff(PointerOwnership.Tree) }
        if (tookPointer && !muted) {
            muted = true
            mutedId = pointerId
            cancelledOnce = true
            return PointerHandoff(PointerOwnership.HandOff,
                event: Some(UiEvent.PointerCancelled), treeMuted: true)
        }
        if (muted) {
            return PointerHandoff(PointerOwnership.Navigation, treeMuted: true)
        }
        PointerHandoff(PointerOwnership.Tree)
    }

    /**
     * Reports the settle: commit, cancel or host-initiated abort.
     *
     * After this the tree owns pointers again, so the next press is delivered normally. A
     * settle with no prior hand-off is a plain release and needs no event.
     */
    public func settle(pointerId: UInt64): PointerHandoff {
        if (!active || pointerId != this.pointerId) { return PointerHandoff(PointerOwnership.Released) }
        let hadOwnership = muted
        active = false
        muted = false
        cancelledOnce = false
        // The tree already got its one cancellation at hand-off; a second one here would
        // reach a control that never saw the press as a press.
        PointerHandoff(PointerOwnership.Released, treeMuted: hadOwnership)
    }

    /** Host-side abort (rotation, focus loss, surface replacement): same settle shape. */
    public func abort(pointerId: UInt64): PointerHandoff {
        settle(pointerId)
    }

    /** True when the tree received its cancellation for the current gesture. */
    public func cancellationDelivered(): Bool { cancelledOnce }
}
