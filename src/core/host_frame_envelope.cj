package chui.core

/*
 * Host frame envelope: what identifies a frame, and what the host saw when it presented it.
 *
 * Three facts were missing and are separated here rather than folded into the clock stamp:
 *
 *   - identity:   which frame, on which surface. Without an id, two frames from two surfaces are
 *                 indistinguishable in a receipt, so a host cannot correlate its own
 *                 presentation outcome with the frame the framework rendered.
 *   - envelope:   the host facts that already existed but were scattered across `UiContext`
 *                 (viewport, display scale, input transform revision) plus two that did not exist
 *                 at all (drawable size, refresh rate).
 *   - receipt:    what the host actually observed when presenting. The framework cannot see the
 *                 drawable, the upload or the command buffer, so this type exists for the host to
 *                 fill and for the framework to report as unknown when nobody filled it.
 *
 * The clock stamp from the previous packet is embedded, not recomputed: health and interval are
 * derived once, and two structures computing them separately is exactly the divergence that
 * packet fixed.
 */

/** Which frame, on which surface. */
public struct FrameIdentity <: Equatable<FrameIdentity> {
    /**
     * Monotonic frame counter for the lifetime of the runtime.
     *
     * Deliberately not reset when the surface changes: a reset makes "frame 5" occur once per
     * surface, and every historical receipt that cites frame 5 becomes ambiguous.
     */
    public let frameId: UInt64
    /** Bumped by the host when the native surface is replaced. */
    public let surfaceGeneration: UInt64

    public init(frameId: UInt64, surfaceGeneration: UInt64) {
        this.frameId = frameId
        this.surfaceGeneration = surfaceGeneration
    }

    public operator func ==(other: FrameIdentity): Bool {
        this.frameId == other.frameId && this.surfaceGeneration == other.surfaceGeneration
    }

    public operator func !=(other: FrameIdentity): Bool { !(this == other) }

    public func describe(): String {
        "frame_id=" + frameId.toString() + " surface_generation=" + surfaceGeneration.toString()
    }
}

/** A size in logical points, distinct from pixels so the two cannot be confused. */
public struct FrameExtent <: Equatable<FrameExtent> {
    public let width: Float32
    public let height: Float32

    public init(width: Float32, height: Float32) {
        this.width = width
        this.height = height
    }

    public operator func ==(other: FrameExtent): Bool {
        this.width == other.width && this.height == other.height
    }

    public operator func !=(other: FrameExtent): Bool { !(this == other) }
}

/**
 * Why a frame was refused before it could render.
 *
 * A gate that silently drops frames is indistinguishable from a stalled host, so a rejection is
 * a named value the caller must handle rather than a quiet `false`.
 */
public enum FrameRejection <: Equatable<FrameRejection> {
    /** The frame belongs to a surface the host has already replaced. */
    | StaleSurface

    public func code(): Int64 {
        match (this) {
            case StaleSurface => 0
        }
    }

    public operator func ==(other: FrameRejection): Bool { this.code() == other.code() }

    public operator func !=(other: FrameRejection): Bool { !(this == other) }
}

public func frameRejectionName(rejection: FrameRejection): String {
    match (rejection) {
        case FrameRejection.StaleSurface => "stale_surface"
    }
}

/**
 * Everything the framework knows about the host's frame at the moment it rendered.
 *
 * `refreshRate` is optional and stays `None` when the host has not said. Zero is not "unknown":
 * it is an impossible refresh rate, and writing it into a receipt claims a frozen screen.
 */
public struct HostFrameEnvelope {
    public let identity: FrameIdentity
    public let stamp: HostFrameStamp
    public let viewport: FrameExtent
    public let drawable: FrameExtent
    public let displayScale: Float32
    public let refreshRate: ?UInt32
    public let inputTransformRevision: UInt64

    public init(
        identity: FrameIdentity,
        stamp: HostFrameStamp,
        viewport: FrameExtent,
        drawable: FrameExtent,
        displayScale: Float32,
        refreshRate: ?UInt32,
        inputTransformRevision: UInt64
    ) {
        this.identity = identity
        this.stamp = stamp
        this.viewport = viewport
        this.drawable = drawable
        this.displayScale = displayScale
        this.refreshRate = refreshRate
        this.inputTransformRevision = inputTransformRevision
    }

    /** Latest point in display refresh that the host keeps to, where it is known. */
    public func refreshRateLabel(): String {
        match (refreshRate) {
            case Some(value) => value.toString() + "hz"
            case None => "unverified"
        }
    }
}

/**
 * Gate that refuses frames belonging to a replaced surface.
 *
 * Mirrors the existing navigation pattern (`ApplicationBackController` voids in-flight state when
 * the lifecycle epoch or surface generation moves) instead of inventing a second staleness
 * semantic in the same codebase.
 */
public class HostFrameGate {
    private var currentGeneration: UInt64 = 0

    public init(surfaceGeneration!: UInt64 = 0) {
        this.currentGeneration = surfaceGeneration
    }

    /** Bumped by the host on attach/detach or when the native surface is replaced. */
    public func setSurfaceGeneration(generation: UInt64): Unit {
        currentGeneration = generation
    }

    public func surfaceGeneration(): UInt64 { currentGeneration }

    /**
     * `None` when the frame may render; the reason otherwise.
     *
     * A frame stamped with an older generation is refused rather than rendered against the wrong
     * surface: drawing it would produce a correct-looking frame on the wrong target.
     */
    public func admit(candidate: UInt64): ?FrameRejection {
        if (candidate != currentGeneration) {
            Some(FrameRejection.StaleSurface)
        } else {
            None
        }
    }
}

/** Status of the host's command submission for one frame. */
public enum PresentCommandStatus <: Equatable<PresentCommandStatus> {
    /** The host has not reported. Never treated as success. */
    | Unknown
    | Submitted
    | Completed
    | Failed

    public func code(): Int64 {
        match (this) {
            case Unknown => 0
            case Submitted => 1
            case Completed => 2
            case Failed => 3
        }
    }

    public operator func ==(other: PresentCommandStatus): Bool { this.code() == other.code() }

    public operator func !=(other: PresentCommandStatus): Bool { !(this == other) }
}

public func presentCommandStatusName(status: PresentCommandStatus): String {
    match (status) {
        case PresentCommandStatus.Unknown => "unknown"
        case PresentCommandStatus.Submitted => "submitted"
        case PresentCommandStatus.Completed => "completed"
        case PresentCommandStatus.Failed => "failed"
    }
}

/** Why the host could not complete presentation. A closed set, not free text. */
public enum PresentFailure <: Equatable<PresentFailure> {
    | DrawableUnavailable
    | CommandBufferRejected
    | SurfaceDetached
    | HostCancelled

    public func code(): Int64 {
        match (this) {
            case DrawableUnavailable => 0
            case CommandBufferRejected => 1
            case SurfaceDetached => 2
            case HostCancelled => 3
        }
    }

    public operator func ==(other: PresentFailure): Bool { this.code() == other.code() }

    public operator func !=(other: PresentFailure): Bool { !(this == other) }
}

public func presentFailureName(failure: PresentFailure): String {
    match (failure) {
        case PresentFailure.DrawableUnavailable => "drawable_unavailable"
        case PresentFailure.CommandBufferRejected => "command_buffer_rejected"
        case PresentFailure.SurfaceDetached => "surface_detached"
        case PresentFailure.HostCancelled => "host_cancelled"
    }
}

/**
 * What the host observed when presenting one frame.
 *
 * `presented` is derived, never inferred from a successful render: a frame the framework handed
 * over and the host never showed is not presented, and the two must be distinguishable in a
 * receipt.
 */
public struct HostPresentationReceipt {
    public let identity: FrameIdentity
    /**
     * Whether the host submitted the frame, or `None` when it never reported.
     *
     * `?Bool` and not `Bool`: "the host told us it did not submit" and "the host said nothing"
     * are different facts, and collapsing them to `false` makes a receipt unable to distinguish a
     * reported failure from an absent report. A consumer reading `false` would investigate a host
     * that never spoke.
     */
    public let submitted: ?Bool
    public let drawableAcquired: ?Bool
    public let commandStatus: PresentCommandStatus
    public let completed: ?Bool
    public let completionTimestamp: ?UInt64
    public let failure: ?PresentFailure

    public init(
        identity: FrameIdentity,
        submitted!: ?Bool,
        drawableAcquired!: ?Bool,
        commandStatus!: PresentCommandStatus,
        completed!: ?Bool,
        completionTimestamp!: ?UInt64,
        failure!: ?PresentFailure
    ) {
        this.identity = identity
        this.submitted = submitted
        this.drawableAcquired = drawableAcquired
        this.commandStatus = commandStatus
        this.completed = completed
        this.completionTimestamp = completionTimestamp
        this.failure = failure
    }

    /**
     * A receipt for a frame nobody reported on.
     *
     * Every observed fact is `None` and the command status is `Unknown`, including `completed`.
     * Substituting `true` or `false` here would let a host with no telemetry claim it presented or
     * claim it failed, and both are claims this type exists to prevent.
     */
    public static func unverified(identity: FrameIdentity): HostPresentationReceipt {
        HostPresentationReceipt(
            identity,
            submitted: None,
            drawableAcquired: None,
            commandStatus: PresentCommandStatus.Unknown,
            completed: None,
            completionTimestamp: None,
            failure: None)
    }

    /**
     * True only when the host positively reported a completed frame.
     *
     * The direct fact is `completed`: an unknown completion is not a presentation, and neither is
     * a reported `false`. `submitted` is deliberately not required — a host with partial telemetry
     * can report completion without reporting submission, and completion is the stronger claim, so
     * demanding the weaker one as well would reject evidence that is sufficient on its own.
     */
    public func presented(): Bool {
        match (completed) {
            case Some(value) => value && commandStatus == PresentCommandStatus.Completed
            case None => false
        }
    }

    /** `yes` / `no` / `unknown`, so an absent observation cannot read as a reported `no`. */
    private static func observed(value: ?Bool): String {
        match (value) {
            case Some(flag) => if (flag) { "yes" } else { "no" }
            case None => "unknown"
        }
    }

    public func describe(): String {
        let fault = match (failure) {
            case Some(value) => presentFailureName(value)
            case None => "none"
        }
        let completion = match (completionTimestamp) {
            case Some(value) => value.toString()
            case None => "unverified"
        }
        identity.describe() +
        " submitted=" + HostPresentationReceipt.observed(submitted) +
        " drawable=" + HostPresentationReceipt.observed(drawableAcquired) +
        " command_status=" + presentCommandStatusName(commandStatus) +
        " completed=" + HostPresentationReceipt.observed(completed) +
        " presentation=" + (if (presented()) { "yes" } else { "no" }) +
        " completed_at=" + completion +
        " failure=" + fault
    }
}
