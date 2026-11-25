package chui.core

/*
 * Counterexamples for the per-frame record.
 *
 * The ticket's first two required negatives are the ones that give this type its reason to exist:
 *
 * 1. A host phase filled with zero when the host did not measure it must read as unverified, not as
 *    a fast frame.
 * 2. A frame identity that does not match must fail closed rather than correlate by position.
 *
 * Both are about the same hazard: a plausible number in a field nobody measured. The tests below
 * assert the record refuses to produce one, and that a reader cannot accidentally recover one by
 * summing.
 */

private func completeTimings(): FrameTimings {
    FrameTimings(
        build: FrameDuration.measured(nanos: 100),
        layout: FrameDuration.measured(nanos: 200),
        event: FrameDuration.measured(nanos: 50),
        begin: FrameDuration.measured(nanos: 30),
        tree: FrameDuration.measured(nanos: 2500),
        resolve: FrameDuration.measured(nanos: 400),
        present: FrameDuration.measured(nanos: 500),
        commandSubmission: FrameDuration.unmeasured(),
        gpuCompletion: FrameDuration.unmeasured())
}

private func aRecord(timings: FrameTimings, frameId: UInt64,
                     rejection!: ?FrameRejection = None): FrameRecord {
    FrameRecord(
        identity: FrameIdentity(frameId, 1),
        timings: timings,
        hostTimestampMs: Some(1000),
        targetTimestampMs: Some(1016),
        refreshRate: Some(60),
        deadline: FrameDeadlineResult.Met,
        demandMask: FrameDemand.Animation.value(),
        backend: "metal",
        displayScale: 2.0,
        supersample: 1.0,
        rejection: rejection,
        clockSource: FrameClockSource.Host,
        clockDefect: None)
}

@Test
func anUnmeasuredHostPhaseReadsAsUnverifiedNotZero(): Unit {
    // N0: the record must never print a measured-looking zero for a phase nobody measured.
    let record = aRecord(completeTimings(), 1)
    let line = record.describe()
    @Expect(line.contains("command_submit=unverified"))
    @Expect(line.contains("gpu_complete=unverified"))
    @Expect(!line.contains("command_submit=verified:0"))
    @Expect(!line.contains("gpu_complete=verified:0"))
}

@Test
func aMeasuredZeroIsDistinguishableFromNoMeasurement(): Unit {
    // The pair that makes the whole type worth having: both print differently, both read differently.
    let measuredZero = FrameDuration.measured(nanos: 0)
    let absent = FrameDuration.unmeasured()
    @Expect(measuredZero.isMeasured())
    @Expect(!absent.isMeasured())
    @Expect(measuredZero.describe() != absent.describe())
    // And the absent one refuses to hand back a number at all.
    @Expect(measuredZero.value().isSome())
    @Expect(absent.value().isNone())
}

@Test
func summingMeasuredPhasesSkipsAbsentOnesInsteadOfCountingZero(): Unit {
    // N1 (accounting half): an incomplete frame must not produce a total that looks like a fast one.
    let partial = FrameTimings(
        build: FrameDuration.measured(nanos: 100),
        layout: FrameDuration.unmeasured(),
        event: FrameDuration.unmeasured(),
        begin: FrameDuration.measured(nanos: 30),
        tree: FrameDuration.measured(nanos: 2500),
        resolve: FrameDuration.measured(nanos: 400),
        present: FrameDuration.measured(nanos: 500),
        commandSubmission: FrameDuration.unmeasured(),
        gpuCompletion: FrameDuration.unmeasured())
    @Expect(partial.measuredFrameworkNanos(), Int64(3530))
    @Expect(partial.measuredFrameworkPhaseCount(), Int64(5))
    @Expect(!partial.frameworkIsComplete())
    // The complete one sums higher and says it is complete; the same reader gets both facts.
    let full = completeTimings()
    @Expect(full.frameworkIsComplete())
    @Expect(full.measuredFrameworkNanos(), Int64(3780))
}

@Test
func aRefusedAndARejectedFieldBothRefuseToYieldANumber(): Unit {
    // Three states that all mean "no value", kept distinct so a receipt can name which happened.
    @Expect(FrameDuration.refused().value().isNone())
    @Expect(FrameDuration.rejected().value().isNone())
    @Expect(!FrameDuration.refused().isMeasured())
    @Expect(!FrameDuration.rejected().isMeasured())
    @Expect(FrameDuration.refused().describe(), "refused")
    @Expect(FrameDuration.rejected().describe(), "rejected")
    @Expect(FrameDuration.refused().describe() != FrameDuration.rejected().describe())
}

@Test
func aNegativeDurationIsClampedRatherThanTrusted(): Unit {
    // A negative duration is not a fact; the only honest reading is zero elapsed.
    @Expect(FrameDuration.measured(nanos: -500).value().getOrThrow(), Int64(0))
}

@Test
func anEmptyDemandMaskReadsAsNoneRatherThanAnEmptyBracket(): Unit {
    // A receipt field needs a stable spelling; a printed collection is not one.
    let record = aRecord(completeTimings(), 7)
    @Expect(!record.describe().contains("demand=[]"))
    let silent = FrameRecord(
        identity: FrameIdentity(1, 0),
        timings: completeTimings(),
        hostTimestampMs: None,
        targetTimestampMs: None,
        refreshRate: None,
        deadline: FrameDeadlineResult.Unverified,
        demandMask: 0,
        backend: "sdl",
        displayScale: 1.0,
        supersample: 1.0,
        rejection: None,
        clockSource: FrameClockSource.Synthesized,
        clockDefect: None)
    @Expect(silent.describe().contains("demand=none"))
}

@Test
func absentHostTimestampsPrintAsUnverified(): Unit {
    // Same rule for the timestamp fields: absence is spelled, not zeroed.
    let record = FrameRecord(
        identity: FrameIdentity(2, 0),
        timings: completeTimings(),
        hostTimestampMs: None,
        targetTimestampMs: None,
        refreshRate: None,
        deadline: FrameDeadlineResult.Unverified,
        demandMask: 0,
        backend: "sdl",
        displayScale: 1.0,
        supersample: 1.0,
        rejection: None,
        clockSource: FrameClockSource.Synthesized,
        clockDefect: None)
    let line = record.describe()
    @Expect(line.contains("host_ts=unverified"))
    @Expect(line.contains("target_ts=unverified"))
    @Expect(line.contains("refresh=unverified"))
    // No target means no deadline comparison was possible, and the record says so rather than
    // defaulting to "met".
    @Expect(line.contains("deadline=unverified"))
}

@Test
func aRejectedFrameCarriesItsReasonAndItsPhasesAreRejected(): Unit {
    // A refused frame's phases did not run. Reporting them as `unverified` would suggest they could
    // have been measured; `rejected` says the frame never got there.
    let rejectedTimings = FrameTimings(
        build: FrameDuration.rejected(),
        layout: FrameDuration.rejected(),
        event: FrameDuration.rejected(),
        begin: FrameDuration.rejected(),
        tree: FrameDuration.rejected(),
        resolve: FrameDuration.rejected(),
        present: FrameDuration.rejected(),
        commandSubmission: FrameDuration.rejected(),
        gpuCompletion: FrameDuration.rejected())
    let record = aRecord(rejectedTimings, 9, rejection: Some(FrameRejection.StaleSurface))
    @Expect(record.wasRejected())
    let line = record.describe()
    @Expect(line.contains("rejection=stale_surface"))
    @Expect(line.contains("tree=rejected"))
    @Expect(record.timings.measuredFrameworkPhaseCount(), Int64(0))
}

@Test
func theRecordLineIsStableAndNamesItsProtocol(): Unit {
    // A receipt reader needs a versioned prefix and a fixed field order.
    let line = aRecord(completeTimings(), 42).describe()
    @Expect(line.startsWith("protocol=canghui.frame.record.v1 "))
    @Expect(line.contains("frame_id=42"))
    @Expect(line.contains("surface_generation=1"))
    @Expect(line.contains("backend=metal"))
    @Expect(line.contains("clock=host"))
    @Expect(line.contains("clock_defect=none"))
    @Expect(line.contains("rejection=none"))
}

@Test
func identityIsTheFramePairNotJustTheCounter(): Unit {
    // N1 (correlation half): a surface change makes the same frame counter a different frame.
    // Anything that keys on frameId alone would silently correlate across a surface swap.
    let first = FrameIdentity(5, 1)
    let second = FrameIdentity(5, 2)
    @Expect(first != second)
    @Expect(first.describe() != second.describe())
}
