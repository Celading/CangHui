package chui.core

/*
 * Portable frame-phase accounting.
 *
 * The requirement this exists for: the desktop loop already measured seven phases and printed
 * per-phase averages, but the accounting lived in `chui.desktop` beside SDL, so no other host
 * could use it. Extracting it must leave the desktop output byte-identical — that line is a
 * stable `--profile` contract, and a silent drift there would invalidate every comparison made
 * against an older log.
 */

@Test
func framePhaseNamesAreStableAndOrdered(): Unit {
    // A phase name is a reporting contract; renaming one makes historical receipts unreadable.
    @Expect(framePhaseName(FramePhase.Build), "build")
    @Expect(framePhaseName(FramePhase.Layout), "layout")
    @Expect(framePhaseName(FramePhase.Event), "event")
    @Expect(framePhaseName(FramePhase.Begin), "begin")
    @Expect(framePhaseName(FramePhase.Tree), "tree")
    @Expect(framePhaseName(FramePhase.Resolve), "resolve")
    @Expect(framePhaseName(FramePhase.Present), "present")
    // Codes are the frame order, and the accumulator indexes on them.
    @Expect(FramePhase.Build.code(), 0)
    @Expect(FramePhase.Present.code(), 6)
    @Expect(FRAME_PHASE_COUNT, 7)
}

@Test
func accumulatorAveragesEachPhaseIndependently(): Unit {
    let phases = FramePhaseAccumulator()
    // Two frames: build 1ms/3ms, layout 2ms/6ms, everything else zero.
    phases.recordFrame(1_000_000, 2_000_000, 0, 0, 0, 0, 0)
    phases.recordFrame(3_000_000, 6_000_000, 0, 0, 0, 0, 0)
    @Expect(phases.frames(), 2)
    @Expect(phases.averageNanos(FramePhase.Build), 2_000_000)
    @Expect(phases.averageNanos(FramePhase.Layout), 4_000_000)
    @Expect(phases.averageNanos(FramePhase.Present), 0)
    @Expect(phases.totalNanos(), 12_000_000)
    @Expect(phases.averageTotalNanos(), 6_000_000)
}

@Test
func singlePhaseAddsAreEquivalentToRecordFrame(): Unit {
    // `add` is the path a host uses when it measures phases at different moments than it records
    // the frame; it must land in exactly the same totals.
    let viaRecord = FramePhaseAccumulator()
    viaRecord.recordFrame(1_000, 2_000, 3_000, 4_000, 5_000, 6_000, 7_000)

    let viaAdd = FramePhaseAccumulator()
    viaAdd.add(FramePhase.Build, 1_000)
    viaAdd.add(FramePhase.Layout, 2_000)
    viaAdd.add(FramePhase.Event, 3_000)
    viaAdd.add(FramePhase.Begin, 4_000)
    viaAdd.add(FramePhase.Tree, 5_000)
    viaAdd.add(FramePhase.Resolve, 6_000)
    viaAdd.add(FramePhase.Present, 7_000)

    for (phase in [FramePhase.Build, FramePhase.Layout, FramePhase.Event, FramePhase.Begin,
        FramePhase.Tree, FramePhase.Resolve, FramePhase.Present]) {
        @Expect(viaAdd.nanos(phase), viaRecord.nanos(phase))
    }
}

@Test
func negativeDurationsClampInsteadOfWrapping(): Unit {
    // A caller that mixes clock origins can produce a negative delta. Wrapping it would report an
    // absurdly slow phase, which is worse than reporting zero.
    let phases = FramePhaseAccumulator()
    phases.recordFrame(-5_000, 1_000, 0, 0, 0, 0, 0)
    @Expect(phases.nanos(FramePhase.Build), 0)
    @Expect(phases.nanos(FramePhase.Layout), 1_000)
    @Expect(phases.frames(), 1)
}

@Test
func accumulatingNearTheLimitSaturatesRatherThanWrapping(): Unit {
    let phases = FramePhaseAccumulator()
    phases.add(FramePhase.Present, Int64.Max)
    phases.add(FramePhase.Present, Int64.Max)
    // Saturation, not wrap: a wrapped total reads as a fast frame.
    @Expect(phases.nanos(FramePhase.Present) >= UInt64(Int64.Max))
    @Expect(phases.totalNanos() >= UInt64(Int64.Max))
}

@Test
func dominantPhaseNamesTheLargestShareAndBreaksTiesInFrameOrder(): Unit {
    let phases = FramePhaseAccumulator()
    @Expect(phases.dominantPhase().isNone())
    phases.recordFrame(1_000, 9_000, 0, 0, 0, 0, 0)
    @Expect(phases.dominantPhase().getOrThrow(), FramePhase.Layout)

    // Equal totals resolve to the earlier phase, so two runs of the same frame name one culprit.
    let tied = FramePhaseAccumulator()
    tied.recordFrame(4_000, 4_000, 0, 0, 0, 0, 0)
    @Expect(tied.dominantPhase().getOrThrow(), FramePhase.Build)

    // All zero is not "build dominates"; it is nothing measured.
    let empty = FramePhaseAccumulator()
    empty.recordFrame(0, 0, 0, 0, 0, 0, 0)
    @Expect(empty.dominantPhase().isNone())
}

@Test
func averagesAreZeroWithoutFramesAndNeverDivideByZero(): Unit {
    let phases = FramePhaseAccumulator()
    @Expect(phases.frames(), 0)
    @Expect(phases.averageNanos(FramePhase.Build), 0)
    @Expect(phases.averageTotalNanos(), 0)
    @Expect(phases.totalNanos(), 0)
}

@Test
func resetClearsTotalsAndFrameCount(): Unit {
    let phases = FramePhaseAccumulator()
    phases.recordFrame(1_000, 2_000, 0, 0, 0, 0, 0)
    phases.reset()
    @Expect(phases.frames(), 0)
    @Expect(phases.totalNanos(), 0)
    @Expect(phases.nanos(FramePhase.Build), 0)
    @Expect(phases.dominantPhase().isNone())
}

@Test
func describeIsStableAndMachineReadable(): Unit {
    let phases = FramePhaseAccumulator()
    phases.recordFrame(1_000, 2_000, 3_000, 4_000, 5_000, 6_000, 7_000)
    // Fixed order, integer nanoseconds: a rounded millisecond would hide the difference this
    // exists to find, and a shifting order makes receipts incomparable.
    @Expect(phases.describe(),
        "frames=1 total_ns=28000 build_ns=1000 layout_ns=2000 event_ns=3000 begin_ns=4000 " +
        "tree_ns=5000 resolve_ns=6000 present_ns=7000")
}
