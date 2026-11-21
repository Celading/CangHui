package chui.core

/*
 * Edge navigation feedback.
 *
 * A user dragging from an edge needs to see, before releasing, whether the gesture will
 * commit: how far it has come, which way it will go, and whether it is currently armed. The
 * framework knows all of that; the appearance belongs to the product. CorePlayer proved the
 * useful minimum — a full-surface scrim, an edge line, a pill with a direction arrow, and an
 * accent change at the commit threshold — and proved it four times over, once per attempt at
 * guessing what to draw. This contract is that minimum, expressed as data.
 *
 * What stays here is policy the framework already owns: the commit threshold, reduced motion,
 * RTL leading-edge resolution, and the rule that an open overlay wins over any edge gesture.
 * What stays out is style: no colour, no corner radius, no font, no rectangle math.
 */

/** Which reversible direction the gesture would take. */
public enum NavigationEdgeKind <: Equatable<NavigationEdgeKind> {
    | Back
    | Forward

    public func code(): Int64 {
        match (this) {
            case Back => 0
            case Forward => 1
        }
    }

    public operator func ==(other: NavigationEdgeKind): Bool { this.code() == other.code() }

    public operator func !=(other: NavigationEdgeKind): Bool { !(this == other) }
}

/** Where the destination sits, so a product can distinguish a page slide from a sheet. */
public enum NavigationEdgeTarget <: Equatable<NavigationEdgeTarget> {
    | Page
    | Modal
    | Sheet

    public func code(): Int64 {
        match (this) {
            case Page => 0
            case Modal => 1
            case Sheet => 2
        }
    }

    public operator func ==(other: NavigationEdgeTarget): Bool { this.code() == other.code() }

    public operator func !=(other: NavigationEdgeTarget): Bool { !(this == other) }
}

/**
 * Whether the gesture is still under the finger, armed past the threshold, or settling.
 *
 * `Armed` is separate from `Tracking` on purpose: "the user has crossed the point where the
 * gesture will commit" is the single most useful thing to show, and deriving it as
 * `progress >= threshold` in every product would spread the threshold around by hand.
 */
public enum NavigationEdgePhase <: Equatable<NavigationEdgePhase> {
    | Idle
    | Tracking
    | Armed
    | Committed
    | Cancelled

    public func code(): Int64 {
        match (this) {
            case Idle => 0
            case Tracking => 1
            case Armed => 2
            case Committed => 3
            case Cancelled => 4
        }
    }

    public operator func ==(other: NavigationEdgePhase): Bool { this.code() == other.code() }

    public operator func !=(other: NavigationEdgePhase): Bool { !(this == other) }
}

/** Layout direction, so the leading edge is a resolved fact rather than a physical guess. */
public enum NavigationEdgeSide <: Equatable<NavigationEdgeSide> {
    | Leading
    | Trailing

    public func code(): Int64 {
        match (this) {
            case Leading => 0
            case Trailing => 1
        }
    }

    public operator func ==(other: NavigationEdgeSide): Bool { this.code() == other.code() }

    public operator func !=(other: NavigationEdgeSide): Bool { !(this == other) }
}

/**
 * One immutable feedback snapshot.
 *
 * Products render this; they never compute the threshold, mirror an edge or decide whether
 * reduced motion applies. A product that ignores it entirely still navigates correctly — the
 * feedback is an output of the transition, not an input to it.
 */
public struct NavigationEdgeFeedback {
    public let kind: NavigationEdgeKind
    /** Which layout edge the gesture came from, after RTL resolution. */
    public let side: NavigationEdgeSide
    /** `0.0` at the edge, `1.0` at the far side. Never decreases while a gesture is armed. */
    public let progress: Float32
    public let phase: NavigationEdgePhase
    public let target: NavigationEdgeTarget
    /** True once `progress` reached the commit threshold. */
    public let armed: Bool
    /**
     * True when the transition should not animate: the product draws the settled state and
     * skips intermediate frames. Under reduced motion `progress` is `1.0` the moment the
     * gesture arms rather than interpolating.
     */
    public let reducedMotion: Bool
    /** Bumped whenever the surface is replaced; stale feedback belongs to the old surface. */
    public let generation: UInt64

    public init(
        kind: NavigationEdgeKind,
        side: NavigationEdgeSide,
        progress: Float32,
        phase!: NavigationEdgePhase,
        target!: NavigationEdgeTarget = NavigationEdgeTarget.Page,
        armed!: Bool = false,
        reducedMotion!: Bool = false,
        generation!: UInt64 = UInt64(0)
    ) {
        this.kind = kind
        this.side = side
        this.progress = if (progress < 0.0) { Float32(0.0) } else if (progress > 1.0) { Float32(1.0) } else { progress }
        this.phase = phase
        this.target = target
        this.armed = armed
        this.reducedMotion = reducedMotion
        this.generation = generation
    }

    /** True while the product should paint anything at all. */
    public func isVisible(): Bool {
        match (phase) {
            case Idle | Cancelled => false
            case Tracking | Armed | Committed => true
        }
    }

    /**
     * The progress a product paints, in layout terms.
     *
     * `progress` is already layout-relative — measured from the leading edge inward — so it
     * needs no mirroring here. This exists so a product has one call site for the
     * reduced-motion decision instead of re-deriving it.
     */
    public func displayProgress(): Float32 {
        if (reducedMotion) { return if (armed) { Float32(1.0) } else { Float32(0.0) } }
        progress
    }

    /**
     * Stable diagnostic form, one `key=value` per field, in a fixed order.
     *
     * Receipts in this project compare text, and a struct that prints itself differently
     * between builds makes every historical log unreadable.
     */
    public func describe(): String {
        "kind=" + kindName() + " side=" + sideName() + " progress=" +
        round3(progress) + " phase=" + phaseName() + " target=" + targetName() +
        " armed=" + armed.toString() + " reduced_motion=" + reducedMotion.toString() +
        " generation=" + generation.toString()
    }

    private func kindName(): String {
        match (kind) {
            case NavigationEdgeKind.Back => "back"
            case NavigationEdgeKind.Forward => "forward"
        }
    }

    private func sideName(): String {
        match (side) {
            case NavigationEdgeSide.Leading => "leading"
            case NavigationEdgeSide.Trailing => "trailing"
        }
    }

    private func phaseName(): String {
        match (phase) {
            case NavigationEdgePhase.Idle => "idle"
            case NavigationEdgePhase.Tracking => "tracking"
            case NavigationEdgePhase.Armed => "armed"
            case NavigationEdgePhase.Committed => "committed"
            case NavigationEdgePhase.Cancelled => "cancelled"
        }
    }

    private func targetName(): String {
        match (target) {
            case NavigationEdgeTarget.Page => "page"
            case NavigationEdgeTarget.Modal => "modal"
            case NavigationEdgeTarget.Sheet => "sheet"
        }
    }
}

/** Fixed three-decimal formatting, so a receipt's text is comparable across builds. */
private func round3(value: Float32): String {
    let thousandths = Int64(value * 1000.0 + 0.5)
    let whole = thousandths / 1000
    let fraction = thousandths - whole * 1000
    let padding = if (fraction < 10) { "00" } else if (fraction < 100) { "0" } else { "" }
    whole.toString() + "." + padding + fraction.toString()
}

/** Which presentation a route kind maps to, for the feedback target field. */
public func navigationEdgeTarget(presentation: RoutePresentation): NavigationEdgeTarget {
    match (presentation) {
        case RoutePresentation.Modal => NavigationEdgeTarget.Modal
        case RoutePresentation.Sheet => NavigationEdgeTarget.Sheet
        case _ => NavigationEdgeTarget.Page
    }
}

/**
 * Turns a raw gesture position into a feedback snapshot.
 *
 * The coordinator of a transition owns one of these so every product reports the same
 * threshold, the same RTL resolution and the same reduced-motion behaviour. It keeps no state
 * of its own beyond the last generation it was told about, so a host can rebuild it freely.
 */
public class NavigationEdgeFeedbackSource {
    private let commitThreshold: Float32
    private let reducedMotion: Bool
    private let rightToLeft: Bool
    private var generation: UInt64

    public init(commitThreshold!: Float32 = 0.35, reducedMotion!: Bool = false,
        rightToLeft!: Bool = false, generation!: UInt64 = UInt64(0)) {
        this.commitThreshold = commitThreshold
        this.reducedMotion = reducedMotion
        this.rightToLeft = rightToLeft
        this.generation = generation
    }

    /** Bumped when the surface is replaced; feedback from an older surface must be dropped. */
    public func setGeneration(value: UInt64): Unit { generation = value }

    public func generationValue(): UInt64 { generation }

    public func isReducedMotion(): Bool { reducedMotion }

    /**
     * Which physical edge the leading side resolves to.
     *
     * Left-to-right layouts lead on the left; right-to-left layouts lead on the right. The
     * caller's gesture band must use this rather than a physical constant, or an RTL surface
     * responds to the wrong edge — a bug that is invisible to every LTR test.
     */
    public func leadingSide(): NavigationEdgeSide {
        NavigationEdgeSide.Leading
    }

    /** True when the leading edge is physically on the right. */
    public func leadingEdgeIsRight(): Bool { rightToLeft }

    /** Physical edge for a layout side: `left` when the resolved side sits on the left. */
    public func physicallyOnLeft(side: NavigationEdgeSide): Bool {
        match (side) {
            case NavigationEdgeSide.Leading => !rightToLeft
            case NavigationEdgeSide.Trailing => rightToLeft
        }
    }

    /**
     * Builds the snapshot for a gesture at `progress`.
     *
     * `side` is the layout side the gesture came from. A leading gesture on an RTL surface
     * reports `Leading` with the same progress but the product mirrors placement, so the
     * policy stays in one place: this method never returns a physical side.
     */
    public func feedback(
        kind: NavigationEdgeKind,
        side: NavigationEdgeSide,
        progress: Float32,
        target!: NavigationEdgeTarget = NavigationEdgeTarget.Page
    ): NavigationEdgeFeedback {
        let clamped = if (progress < 0.0) { Float32(0.0) } else if (progress > 1.0) { Float32(1.0) } else { progress }
        let armed = clamped >= commitThreshold
        NavigationEdgeFeedback(kind, side, clamped,
            phase: if (armed) { NavigationEdgePhase.Armed } else { NavigationEdgePhase.Tracking },
            target: target, armed: armed, reducedMotion: reducedMotion, generation: generation)
    }

    /** The settled snapshot: the gesture met its threshold and the route is changing. */
    public func committed(
        kind: NavigationEdgeKind,
        side: NavigationEdgeSide,
        target!: NavigationEdgeTarget = NavigationEdgeTarget.Page
    ): NavigationEdgeFeedback {
        NavigationEdgeFeedback(kind, side, Float32(1.0), phase: NavigationEdgePhase.Committed,
            target: target, armed: true, reducedMotion: reducedMotion, generation: generation)
    }

    /**
     * The released-short snapshot: progress returns to zero so nothing is left painted.
     *
     * A cancelled gesture reports `Cancelled`, whose `isVisible()` is false; returning a
     * nonzero scrim here is the bug this exists to prevent.
     */
    public func cancelled(
        kind: NavigationEdgeKind,
        side: NavigationEdgeSide,
        target!: NavigationEdgeTarget = NavigationEdgeTarget.Page
    ): NavigationEdgeFeedback {
        NavigationEdgeFeedback(kind, side, Float32(0.0), phase: NavigationEdgePhase.Cancelled,
            target: target, armed: false, reducedMotion: reducedMotion, generation: generation)
    }

    /** Nothing to show. */
    public func idle(): NavigationEdgeFeedback {
        NavigationEdgeFeedback(NavigationEdgeKind.Back, leadingSide(), Float32(0.0),
            phase: NavigationEdgePhase.Idle, generation: generation)
    }

    /**
     * Whether an edge gesture may start at all.
     *
     * An open overlay owns Back before the edge does, so a drag over a dialog must not paint
     * navigation feedback it will not receive. Forward additionally needs a destination, which
     * the caller states explicitly rather than the framework guessing.
     */
    public static func allowsGesture(overlayOpen: Bool, hasDestination: Bool): Bool {
        if (overlayOpen) { return false }
        hasDestination
    }
}
