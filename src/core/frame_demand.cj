package chui.core

import std.collection.ArrayList

/*
 * Why a frame was requested.
 *
 * `requestFrame()` says "draw again"; it never said who asked. A host watching an idle screen
 * redraw for three seconds could not tell whether an animation, a caret or a toast was keeping it
 * awake, so the answer had to be re-derived per host — the consumer built a fifteen-bit mask of its
 * own and found the answer immediately (`toast` during startup, then nothing).
 *
 * The reasons are a closed enum, so a mask is bounded and two runs of the same screen produce the
 * same bits. A caller that does not say why is recorded as `Unspecified` rather than guessed at:
 * an honest gap is more useful than a confident wrong attribution.
 */

/** One reason a frame is wanted. Values are bit positions, combine them into a mask. */
public enum FrameDemand <: Equatable<FrameDemand> {
    /** An animation or transition is advancing. */
    | Animation
    /** A `FrameHandler` in the tree receives frame callbacks. */
    | FrameHandler
    /** A text caret is blinking. */
    | CaretBlink
    /** Scroll motion or fling is still settling. */
    | ScrollMotion
    /** A toast is on screen and counting down. */
    | Toast
    /** A tooltip is tracking the pointer. */
    | Tooltip
    /** A device rotation or size transition is running. */
    | Rotation
    /** A theme or palette transition is running. */
    | ThemeTransition
    /** Press/ripple feedback is settling. */
    | InputFeedback
    /** The host itself asked for a frame. */
    | HostRequested
    /** A diagnostic probe asked for a frame. */
    | DiagnosticProbe
    /** A frame was scheduled with `requestFrameAfter`. */
    | ScheduledFrame
    /** The caller did not say. Never substituted with a guess. */
    | Unspecified

    /** Bit position in the demand mask. Stable; receipts compare these across builds. */
    public func bit(): Int64 {
        match (this) {
            case Animation => 0
            case FrameHandler => 1
            case CaretBlink => 2
            case ScrollMotion => 3
            case Toast => 4
            case Tooltip => 5
            case Rotation => 6
            case ThemeTransition => 7
            case InputFeedback => 8
            case HostRequested => 9
            case DiagnosticProbe => 10
            case ScheduledFrame => 11
            case Unspecified => 12
        }
    }

    /** This reason as a single-bit mask. */
    public func value(): Int64 { 1 << bit() }

    public operator func ==(other: FrameDemand): Bool { this.bit() == other.bit() }

    public operator func !=(other: FrameDemand): Bool { !(this == other) }
}

/** Every reason, in bit order. Diagnostics iterate this to decode a mask. */
public let FRAME_DEMAND_ALL: Array<FrameDemand> = [
    FrameDemand.Animation,
    FrameDemand.FrameHandler,
    FrameDemand.CaretBlink,
    FrameDemand.ScrollMotion,
    FrameDemand.Toast,
    FrameDemand.Tooltip,
    FrameDemand.Rotation,
    FrameDemand.ThemeTransition,
    FrameDemand.InputFeedback,
    FrameDemand.HostRequested,
    FrameDemand.DiagnosticProbe,
    FrameDemand.ScheduledFrame,
    FrameDemand.Unspecified,
]

/** Stable spelling for receipts. A renamed reason makes historical masks unreadable. */
public func frameDemandName(demand: FrameDemand): String {
    match (demand) {
        case FrameDemand.Animation => "animation"
        case FrameDemand.FrameHandler => "frame_handler"
        case FrameDemand.CaretBlink => "caret_blink"
        case FrameDemand.ScrollMotion => "scroll_motion"
        case FrameDemand.Toast => "toast"
        case FrameDemand.Tooltip => "tooltip"
        case FrameDemand.Rotation => "rotation"
        case FrameDemand.ThemeTransition => "theme_transition"
        case FrameDemand.InputFeedback => "input_feedback"
        case FrameDemand.HostRequested => "host_requested"
        case FrameDemand.DiagnosticProbe => "diagnostic_probe"
        case FrameDemand.ScheduledFrame => "scheduled_frame"
        case FrameDemand.Unspecified => "unspecified"
    }
}

/** Decodes a mask into reason names, bit order. Empty mask means nothing asked for a frame. */
public func frameDemandNames(mask: Int64): Array<String> {
    let names = ArrayList<String>()
    for (demand in FRAME_DEMAND_ALL) {
        if ((mask & demand.value()) != 0) {
            names.add(frameDemandName(demand))
        }
    }
    names.toArray()
}

/**
 * The same decoding, under a name a method can delegate to.
 *
 * A method that forwards to `frameDemandNames(mask)` resolves to itself, not to the free
 * function above: within a class body an unqualified call finds the member first, and the
 * member is the one making the call. That produced unbounded recursion for every caller of
 * `MobileWidgetRuntime.frameDemandNames`, while a test of this free function stayed green
 * because the free function was never the broken part. Delegating through a differently named
 * entry makes the target unambiguous at the call site.
 */
func frameDemandNamesForCaller(mask: Int64): Array<String> {
    frameDemandNames(mask)
}

/**
 * Accumulates the reasons given during one frame.
 *
 * Deliberately not a set of flags that persist: the question is "why is the *next* frame wanted",
 * so the mask is read and cleared per frame. A mask that accumulated across frames would answer
 * "something once asked", which is the same as no answer.
 */
class FrameDemandTracker {
    private var mask: Int64 = 0

    init() {}

    func record(demand: FrameDemand): Unit {
        // Idempotent on purpose: recording the same reason twice must not shift bits.
        mask = mask | demand.value()
    }

    func currentMask(): Int64 { mask }

    func currentNames(): Array<String> { frameDemandNames(mask) }

    /** Reads and clears. The caller owns the frame boundary, not this tracker. */
    func take(): Int64 {
        let value = mask
        mask = 0
        value
    }

    func clear(): Unit {
        mask = 0
    }
}
