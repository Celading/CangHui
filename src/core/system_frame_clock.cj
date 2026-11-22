package chui.core

import sdl.system.PerformanceClock

/*
 * The real frame clock.
 *
 * `PerformanceClock.ticksNanoseconds()` is an SDL call, so this type is the single place in
 * `chui.core` that reaches SDL for timing. Keeping the dependency in one small class, rather than
 * calling it from the runtime directly, is what lets a host without SDL (a mobile host, a headless
 * test) substitute `ManualFrameClock` and still exercise the same measurement code path.
 */
public class SystemFrameClock <: FrameClock {
    public init() {}

    public func nowNanos(): Int64 {
        let value = PerformanceClock.ticksNanoseconds()
        Int64(if (value > UInt64(Int64.Max)) { UInt64(Int64.Max) } else { value })
    }
}
