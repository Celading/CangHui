package chui.core

/*
 * Monotonic nanosecond clock for frame-phase measurement.
 *
 * The desktop profiler reads `sdl.system.PerformanceClock`, which is an SDL call. A mobile host
 * has no SDL, so wiring the accumulator with a hard-coded dependency would make the mobile path
 * untestable off-device and unusable on the very host it exists for. The clock is therefore an
 * interface with two implementations: a real one, and a manual one for tests and for hosts that
 * already own a monotonic source.
 *
 * Only differences are meaningful. The origin is arbitrary and must not be compared across
 * processes or sessions.
 */

/** Monotonic nanosecond source. Must never go backwards. */
public interface FrameClock {
    /** Nanoseconds from an arbitrary, host-owned origin. */
    func nowNanos(): Int64
}

/**
 * A clock the caller advances by hand.
 *
 * This is what makes phase measurement testable: a frame can be made to take exactly 1 ms in
 * `layout` without sleeping, so an assertion about a phase boundary is a fact rather than a
 * tolerance.
 */
public class ManualFrameClock <: FrameClock {
    private var value: Int64

    public init(startNanos!: Int64 = 0) {
        this.value = startNanos
    }

    public func nowNanos(): Int64 { value }

    /** Advances the clock. Non-positive input is ignored: a clock that can go backwards is a bug. */
    public func advance(nanos: Int64): Unit {
        if (nanos > 0) { value += nanos }
    }
}
