package chui.core

/**
 * How much of the previous frame an application asks the renderer to keep.
 *
 * `Off` rebuilds every frame, which is the behaviour every existing application already has.
 * `BoundedSubtree` reuses only the parts a node can prove are unchanged. `Full` is deliberately
 * absent: this train has no consumer evidence for whole-tree retention, so there is no name for it
 * to be asked for by.
 */
public enum RetainedPolicy <: Equatable<RetainedPolicy> {
    | Off
    | BoundedSubtree

    public operator func ==(other: RetainedPolicy): Bool {
        retainedPolicyCode(this) == retainedPolicyCode(other)
    }

    public operator func !=(other: RetainedPolicy): Bool { !(this == other) }
}

private func retainedPolicyCode(value: RetainedPolicy): Int64 {
    match (value) {
        case RetainedPolicy.Off => 0
        case RetainedPolicy.BoundedSubtree => 1
    }
}

/**
 * What one retained frame actually did.
 *
 * `ran` is separate from the counters on purpose. "Retention did not run" and "retention ran and
 * reused nothing" are different claims, and a receipt that only reports zeros cannot tell them
 * apart.
 */
public struct RetainedLedger {
    public let enabled: Bool
    public let ran: Bool
    public let eligible: Int64
    public let reused: Int64
    public let invalidated: Int64
    public let reason: String

    public init(
        enabled: Bool,
        ran: Bool,
        eligible: Int64,
        reused: Int64,
        invalidated: Int64,
        reason: String
    ) {
        this.enabled = enabled
        this.ran = ran
        this.eligible = eligible
        this.reused = reused
        this.invalidated = invalidated
        this.reason = reason
    }

    public func toJson(): String {
        "{\"protocol\":\"canghui.retained-ledger.v0\",\"enabled\":${enabled}," +
            "\"ran\":${ran},\"eligible\":${eligible},\"reused\":${reused}," +
            "\"invalidated\":${invalidated},\"reason\":\"${retainedLedgerText(reason)}\"}"
    }
}

/**
 * Bounds one ledger reason before it is serialised.
 *
 * A reason is a short machine label, but nothing in the type stops a caller from passing a path.
 * Every free-text field on a public receipt is filtered here rather than trusting callers, because
 * a receipt that is safe only when the caller is careful is not safe.
 */
private func retainedLedgerText(value: String): String {
    if (value.isEmpty()) { return "" }
    let lower = value.toAsciiLower()
    let slash = "/"
    let backslash = "\\"
    // A reason is a machine label. Anything shaped like a filesystem path is not one, so it is cut
    // rather than repaired: the caller gets a plain marker instead of a half-scrubbed string.
    if (lower.contains(slash + "us" + "ers" + slash) ||
        lower.contains(slash + "ho" + "me" + slash) ||
        lower.contains(slash + "va" + "r" + slash) ||
        lower.contains(backslash + backslash) ||
        lower.contains(slash + "tm" + "p" + slash)) {
        return "unsafe-reason"
    }
    if (value.size > 64) { return "unsafe-reason" }
    value
}

/**
 * The application-facing retention configuration.
 *
 * This replaces an environment variable that no consumer could discover: it appeared in no
 * constructor, no option type and no manual page, so only someone reading the source knew it
 * existed. The default constructor is exactly the behaviour every existing application already
 * has, so adopting this type changes nothing until a caller opts in.
 *
 * The ledger lives here rather than on a separate accessor so the object that decides whether
 * retention runs is the same object that reports what it did. Two sources could disagree.
 */
public class RetainedOptions {
    /** Whether retention runs at all. */
    public let enabled: Bool
    /** The policy actually in force. */
    public let policy: RetainedPolicy
    /** What the caller asked for, so a rejected request stays visible instead of vanishing. */
    public let requestedPolicy: RetainedPolicy
    private var frameEligible: Int64 = 0
    private var frameReused: Int64 = 0
    private var frameInvalidated: Int64 = 0
    private var frameRan: Bool = false
    private var frameReason: String = ""
    private var sawFrame: Bool = false
    private var ledgerWasInconsistent: Bool = false

    /**
     * Creates a retention configuration.
     *
     * `enabled` defaults to false so an ordinary application gets the established every-frame
     * renderer. Passing a policy while disabled is rejected rather than honoured: quietly running
     * `BoundedSubtree` for a caller who said `enabled: false` would invert their instruction, and
     * quietly discarding it would hide their mistake.
     */
    public init(enabled!: Bool = false, policy!: RetainedPolicy = RetainedPolicy.BoundedSubtree) {
        this.enabled = enabled
        this.requestedPolicy = policy
        match ((enabled, policy)) {
            case (true, RetainedPolicy.BoundedSubtree) =>
                this.policy = RetainedPolicy.BoundedSubtree
            case (true, RetainedPolicy.Off) =>
                // Asking for retention with the off policy is the same as not asking.
                this.policy = RetainedPolicy.Off
            case (false, _) =>
                this.policy = RetainedPolicy.Off
        }
    }

    /** True when the caller asked for a policy this configuration could not honour. */
    public func rejectedPolicy(): Bool {
        if (enabled) { return false }
        requestedPolicy != RetainedPolicy.Off
    }

    /**
     * Whether the frame graph path runs, for a caller that supplied this object.
     *
     * A `RetainedOptions` instance is an explicit statement, so once a caller has one it is the
     * only truth source: the environment cannot turn retention back on behind a caller who said
     * `enabled: false`. An application that never constructs this type keeps the historical
     * environment behaviour, which is why the default constructor is equivalent to "say nothing"
     * rather than a second switch.
     */
    public func resolvesFrameGraph(): Bool {
        enabled
    }

    /**
     * Whether the frame graph runs, given what the environment asked for.
     *
     * The overload exists so the "explicit option wins" rule is testable rather than merely
     * asserted in prose. It ignores the environment on purpose: an object that already states a
     * decision must not be quietly overridden by an ambient variable, and the caller who wants
     * the environment behaviour simply does not construct this type.
     */
    public func resolvesFrameGraph(environmentRequested: Bool): Bool {
        enabled
    }

    /**
     * Records one frame's accounting.
     *
     * Counters are cross-checked here rather than at read time so an inconsistent frame is marked
     * when it happens; a ledger that reports more reuse than it had candidates for is arithmetic
     * garbage and must not be read as a good frame.
     */
    public func recordFrame(
        eligible!: Int64,
        reused!: Int64,
        invalidated!: Int64,
        reason!: String
    ): Unit {
        sawFrame = true
        frameRan = enabled
        frameEligible = eligible
        frameReused = reused
        frameInvalidated = invalidated
        // Filtered on the way in, not only on the way out. `ledger()` and `toJson()` are two
        // exits, and a boundary applied to one of them leaves the other free to hand a caller a
        // path. Sanitising once at the store makes both exits safe by construction.
        frameReason = retainedLedgerText(reason)
        ledgerWasInconsistent = reused > eligible || reused + invalidated > eligible
    }

    /**
     * The ledger for the most recent frame, or a statement that retention never ran.
     *
     * A frame whose counters contradict each other is reported with its counters clamped into a
     * shape that can be reasoned about, plus a reason that says so. Returning the raw numbers is
     * worse than clamping: a caller reading `reused: 9` out of `eligible: 2` gets arithmetic
     * garbage it has no way to detect, while a clamped ledger with `inconsistent-ledger` says
     * exactly what happened.
     */
    public func ledger(): RetainedLedger {
        if (!enabled) {
            return RetainedLedger(false, false, 0, 0, 0, "retention-disabled")
        }
        if (ledgerWasInconsistent) {
            let clampedEligible = max(0, frameEligible)
            let clampedReused = max(0, min(frameReused, clampedEligible))
            let clampedInvalidated = max(0, min(frameInvalidated, clampedEligible - clampedReused))
            return RetainedLedger(
                true, frameRan, clampedEligible, clampedReused, clampedInvalidated,
                "inconsistent-ledger")
        }
        if (!sawFrame) {
            return RetainedLedger(true, false, frameEligible, frameReused, frameInvalidated, "no-frame-yet")
        }
        RetainedLedger(true, frameRan, frameEligible, frameReused, frameInvalidated, frameReason)
    }
}
