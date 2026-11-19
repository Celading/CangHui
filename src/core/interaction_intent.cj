package chui.core

/*
 * Semantic interaction layer.
 *
 * `UiEvent` and `PointerEvent` stay device facts. Everything above them — overlays,
 * editors, pages, navigators — reads `InteractionIntent` instead, so a touch edge
 * swipe, Escape, a mouse side button, a gamepad B press, an accessibility action and
 * a programmatic call all arrive as the same intent with the same phases.
 *
 * The intent carries the two staleness guards the host owns: the lifecycle epoch and
 * the surface generation. A late callback from a replaced surface is rejected by the
 * back controller instead of mutating a newly built page.
 */

/** What the user is trying to do, independent of which device produced it. */
public enum InteractionKind <: Equatable<InteractionKind> {
    | Activate
    | NavigateBack
    | NavigateForward
    | Dismiss
    | Submit
    | Cancel
    | MoveFocus

    /** Stable ordinal; equality compares this, not the declaration syntax. */
    public func code(): Int64 {
        match (this) {
            case Activate => 0
            case NavigateBack => 1
            case NavigateForward => 2
            case Dismiss => 3
            case Submit => 4
            case Cancel => 5
            case MoveFocus => 6
        }
    }

    public operator func ==(other: InteractionKind): Bool {
        this.code() == other.code()
    }

    public operator func !=(other: InteractionKind): Bool { !(this == other) }
}

/** Which device or subsystem produced the intent. Auditing and policy only. */
public enum InteractionOrigin <: Equatable<InteractionOrigin> {
    | Touch
    | Pen
    | Mouse
    | Keyboard
    | Gamepad
    | System
    | Accessibility
    | Programmatic

    /** Stable ordinal; equality compares this, not the declaration syntax. */
    public func code(): Int64 {
        match (this) {
            case Touch => 0
            case Pen => 1
            case Mouse => 2
            case Keyboard => 3
            case Gamepad => 4
            case System => 5
            case Accessibility => 6
            case Programmatic => 7
        }
    }

    public operator func ==(other: InteractionOrigin): Bool {
        this.code() == other.code()
    }

    public operator func !=(other: InteractionOrigin): Bool { !(this == other) }
}

/** Transaction phase. `Update` is preview-only and must not mutate durable state. */
public enum InteractionPhase <: Equatable<InteractionPhase> {
    | Begin
    | Update
    | Commit
    | Cancel

    /** Stable ordinal; equality compares this, not the declaration syntax. */
    public func code(): Int64 {
        match (this) {
            case Begin => 0
            case Update => 1
            case Commit => 2
            case Cancel => 3
        }
    }

    public operator func ==(other: InteractionPhase): Bool {
        this.code() == other.code()
    }

    public operator func !=(other: InteractionPhase): Bool { !(this == other) }
}

public struct InteractionIntent {
    public let kind: InteractionKind
    public let origin: InteractionOrigin
    public let phase: InteractionPhase
    /** Preview progress in `0.0..1.0`; `0.0` for non-predictive sources. */
    public let progress: Float32
    /** Pointer that owns the intent; `0` for keyboard, system and programmatic sources. */
    public let pointerId: UInt64
    public let surfaceGeneration: UInt64
    public let lifecycleEpoch: Int64

    public init(
        kind: InteractionKind,
        origin: InteractionOrigin,
        phase: InteractionPhase,
        progress!: Float32 = 0.0,
        pointerId!: UInt64 = 0,
        surfaceGeneration!: UInt64 = 0,
        lifecycleEpoch!: Int64 = 0
    ) {
        this.kind = kind
        this.origin = origin
        this.phase = phase
        this.progress = progress
        this.pointerId = pointerId
        this.surfaceGeneration = surfaceGeneration
        this.lifecycleEpoch = lifecycleEpoch
    }

    /** Same intent, another phase — used when a transaction settles. */
    public func withPhase(phase: InteractionPhase, progress!: Float32 = 0.0): InteractionIntent {
        InteractionIntent(
            this.kind,
            this.origin,
            phase,
            progress: progress,
            pointerId: this.pointerId,
            surfaceGeneration: this.surfaceGeneration,
            lifecycleEpoch: this.lifecycleEpoch
        )
    }
}

/**
 * Which sources may produce a Back intent, and whether the root may close the app.
 *
 * Mobile hosts start with the touch edge enabled and everything else off. Desktop
 * hosts opt into keyboard and mouse. Accessibility is enabled everywhere: every
 * gesture-only route must keep a non-gesture path.
 */
public struct BackInputPolicy {
    public let touchEdge: Bool
    public let keyboard: Bool
    public let mouseButtons: Bool
    public let gamepad: Bool
    public let accessibility: Bool
    public let allowRootClose: Bool
    /** `false` plays the route change without a predictive transition. */
    public let predictive: Bool

    public init(
        touchEdge!: Bool = true,
        keyboard!: Bool = false,
        mouseButtons!: Bool = false,
        gamepad!: Bool = false,
        accessibility!: Bool = true,
        allowRootClose!: Bool = false,
        predictive!: Bool = true
    ) {
        this.touchEdge = touchEdge
        this.keyboard = keyboard
        this.mouseButtons = mouseButtons
        this.gamepad = gamepad
        this.accessibility = accessibility
        this.allowRootClose = allowRootClose
        this.predictive = predictive
    }

    /** Touch edge plus accessibility; the mobile default. */
    public static func mobile(): BackInputPolicy {
        BackInputPolicy()
    }

    /** Desktop default: keyboard and mouse back are on, the touch edge is irrelevant. */
    public static func desktop(): BackInputPolicy {
        BackInputPolicy(touchEdge: false, keyboard: true, mouseButtons: true)
    }

    public func allows(origin: InteractionOrigin): Bool {
        match (origin) {
            case Touch | Pen => touchEdge
            case Keyboard => keyboard
            case Mouse => mouseButtons
            case Gamepad => gamepad
            case Accessibility => accessibility
            case System => true
            case Programmatic => true
        }
    }
}

/** The allowed interaction origins, in the order the framework documents them. */
public let BACK_INPUT_ORIGINS: Array<InteractionOrigin> = [
    InteractionOrigin.Touch,
    InteractionOrigin.Pen,
    InteractionOrigin.Mouse,
    InteractionOrigin.Keyboard,
    InteractionOrigin.Gamepad,
    InteractionOrigin.System,
    InteractionOrigin.Accessibility,
    InteractionOrigin.Programmatic,
]
