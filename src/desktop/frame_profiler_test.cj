package chui.desktop

/*
 * The `--profile` line is a stable output contract.
 *
 * Moving the phase arithmetic into `chui.core` was supposed to be a pure extraction. These tests
 * pin the exact bytes: the field order, the Chinese labels, the separators and the rounding. If a
 * later refactor changes any of them, every historical profile log becomes incomparable — which is
 * the one thing a regression baseline cannot survive.
 */

@Test
func profileLineKeepsItsExactShape(): Unit {
    let profiler = FrameProfiler(1)
    // One frame, 1ms in each phase: the averages are trivially the inputs.
    profiler.record(
        1_000_000, 1_000_000, 1_000_000, 1_000_000, 1_000_000, 1_000_000, 1_000_000)
    // Recording reached the interval, so the window reset; capture the line from a fresh window
    // instead by asking for it before the reset trigger.
    let viewed = FrameProfiler(2)
    viewed.record(1_000_000, 1_000_000, 1_000_000, 1_000_000, 1_000_000, 1_000_000, 1_000_000)
    @Expect(viewed.line(),
        "[profile] 每帧均值（1 帧）：总 7.00ms ＝ 构建 1.00ms ｜ 布局 1.00ms ｜ 事件 1.00ms ｜ " +
        "起帧 1.00ms ｜ 绘树 1.00ms ｜ 降采样 1.00ms ｜ 呈现 1.00ms")
}

@Test
func profileLineAveragesAcrossTheWindow(): Unit {
    let profiler = FrameProfiler(10)
    // Two frames where present dominates: 16ms/frame total, 14ms of it present.
    profiler.record(1_000_000, 500_000, 0, 0, 500_000, 0, 14_000_000)
    profiler.record(1_000_000, 500_000, 0, 0, 500_000, 0, 14_000_000)
    @Expect(profiler.line(),
        "[profile] 每帧均值（2 帧）：总 16.00ms ＝ 构建 1.00ms ｜ 布局 0.50ms ｜ 事件 0.00ms ｜ " +
        "起帧 0.00ms ｜ 绘树 0.50ms ｜ 降采样 0.00ms ｜ 呈现 14.00ms")
}

@Test
func profileLineRoundsToTwoDecimalsLikeBefore(): Unit {
    let profiler = FrameProfiler(10)
    // 123456 ns/frame is 0.12ms at the old two-decimal truncation, not 0.123 or 0.13.
    profiler.record(123_456, 0, 0, 0, 0, 0, 0)
    @Expect(profiler.line().contains("构建 0.12ms"))
    // A phase under 0.01ms still prints the leading zero, never an empty fraction.
    let tiny = FrameProfiler(10)
    tiny.record(5_000, 0, 0, 0, 0, 0, 0)
    @Expect(tiny.line().contains("构建 0.00ms"))
}

@Test
func profileWindowResetsAfterTheInterval(): Unit {
    // The cadence is the caller's: `interval` frames reported, then a fresh window. A refactor
    // that forgot to reset would report ever-growing averages instead of per-window ones.
    let profiler = FrameProfiler(2)
    profiler.record(1_000_000, 0, 0, 0, 0, 0, 0)
    profiler.record(1_000_000, 0, 0, 0, 0, 0, 0)
    // The window closed and reset; a third frame starts a new one.
    profiler.record(3_000_000, 0, 0, 0, 0, 0, 0)
    @Expect(profiler.line().contains("（1 帧）"))
    @Expect(profiler.line().contains("构建 3.00ms"))
}

@Test
func profilerAcceptsLargeDurationsWithoutGoingBackwards(): Unit {
    // A pathological frame must still report its magnitude, not wrap into a fast-looking number.
    let profiler = FrameProfiler(10)
    profiler.record(UInt64(9_000_000_000), 0, 0, 0, 0, 0, 0)
    @Expect(profiler.line().contains("[profile] 每帧均值（1 帧）"))
    @Expect(profiler.line().contains("构建 9000.00ms"))
}
