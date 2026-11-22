package chui.desktop

import chui.core.{FramePhase, FramePhaseAccumulator}
import sdl.system.PerformanceClock

/*
 * Per-phase frame timing for the desktop loop, enabled with the `--profile` command-line flag so it
 * costs nothing in a normal run (no flag, no profiler instance, no clock reads). It splits the frame
 * into its real phases — tree rebuild, layout, event dispatch, scene setup, tree draw, supersample
 * resolve, and present — and prints the averages every `interval` frames, so a slow frame can be
 * attributed to a specific phase instead of guessed at.
 *
 * The arithmetic lives in `chui.core.FramePhaseAccumulator` so the mobile runtime can measure the
 * same phases without importing SDL. What stays here is the desktop's own rendering of them: this
 * Chinese `--profile` line is a stable output contract, and moving the accumulator must not change
 * a single byte of it.
 */
class FrameProfiler {
    private let interval: Int64
    private let phases = FramePhaseAccumulator()

    init(interval: Int64) {
        this.interval = max(1, interval)
    }

    static func now(): UInt64 {
        PerformanceClock.ticksNanoseconds()
    }

    // Adds one frame's phase durations (nanoseconds) and prints a rolling average every `interval`.
    func record(
        build: UInt64,
        layout: UInt64,
        event: UInt64,
        begin: UInt64,
        tree: UInt64,
        resolve: UInt64,
        present: UInt64
    ): Unit {
        phases.recordFrame(
            Int64(min(build, UInt64(Int64.Max))),
            Int64(min(layout, UInt64(Int64.Max))),
            Int64(min(event, UInt64(Int64.Max))),
            Int64(min(begin, UInt64(Int64.Max))),
            Int64(min(tree, UInt64(Int64.Max))),
            Int64(min(resolve, UInt64(Int64.Max))),
            Int64(min(present, UInt64(Int64.Max))))
        if (phases.frames() >= interval) {
            report()
            phases.reset()
        }
    }

    private func report(): Unit {
        println(line())
    }

    /**
     * The exact text `--profile` prints.
     *
     * Public to the package so a regression test can compare it without capturing stdout: this
     * line is a stable output contract, and moving the accumulator into `core` must not change a
     * single byte of it.
     */
    func line(): String {
        let frames = phases.frames()
        let n = UInt64(frames)
        let total = phases.totalNanos()
        "[profile] 每帧均值（${frames} 帧）：总 ${ms(total, n)} ＝ 构建 ${msFor(FramePhase.Build, n)} ｜ 布局 ${msFor(FramePhase.Layout, n)} ｜ 事件 ${msFor(FramePhase.Event, n)} ｜ 起帧 ${msFor(FramePhase.Begin, n)} ｜ 绘树 ${msFor(FramePhase.Tree, n)} ｜ 降采样 ${msFor(FramePhase.Resolve, n)} ｜ 呈现 ${msFor(FramePhase.Present, n)}"
    }

    private func msFor(phase: FramePhase, n: UInt64): String {
        ms(phases.nanos(phase), n)
    }

    // Formats an accumulated nanosecond sum as a per-frame millisecond average with two decimals.
    private func ms(sum: UInt64, n: UInt64): String {
        if (n == 0) {
            return "0.00ms"
        }
        let hundredths = (sum / n) / UInt64(10000) // ns -> 0.01ms units
        let whole = hundredths / UInt64(100)
        let frac = hundredths % UInt64(100)
        let fracText = if (frac < UInt64(10)) {
            "0${frac}"
        } else {
            "${frac}"
        }
        "${whole}.${fracText}ms"
    }
}
