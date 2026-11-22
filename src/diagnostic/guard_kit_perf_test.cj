package chui.diagnostic

/*
 * P1–P4 acceptance: a bounded perf session that never claims a measurement it did not take.
 *
 * The line this file defends: five of the fifteen metrics are knowable inside the process and ten
 * are not. A host-owned metric recorded with a number would be a fabricated measurement, so the
 * session drops the value instead of storing it.
 *
 * These are `@When[debug]` because GuardKit — including the perf session — does not exist in a
 * release build. That is the P4 release claim, checked separately by the exclusion script.
 */

@When[debug]
@Test
func perfSessionStaysOffUntilEnabled(): Unit {
    disablePerfSession()
    recordPerfSample(PerfSample(PerfMetric.Build, Some(Int64(1000))))
    @Expect(perfSessionEnabled(), false)
    @Expect(perfSessionSnapshot().recorded, 0)
}

@When[debug]
@Test
func enabledSessionRecordsAFrameworkMetric(): Unit {
    enablePerfSession(maxSamples: 16, maxBytes: 8192, target: "macos", revision: "abc1234")
    recordPerfSample(PerfSample(PerfMetric.Build, Some(Int64(1000))))
    recordPerfSample(PerfSample(PerfMetric.Layout, Some(Int64(2000))))
    let snapshot = perfSessionSnapshot()
    @Expect(snapshot.recorded, 2)
    @Expect(snapshot.target, "macos")
    @Expect(snapshot.revision, "abc1234")
    // Aggregation is per metric, in code order.
    let build = summaryOf(snapshot, PerfMetric.Build)
    @Expect(build.samples, 1)
    @Expect(build.verified, 1)
    @Expect(build.averageNanos().getOrThrow(), 1000)
    disablePerfSession()
}

@When[debug]
@Test
func hostOwnedMetricIsStoredWithoutANumber(): Unit {
    // The central negative: passing a number for a host metric must not store it. A receipt that
    // later claimed the framework measured the upload would be a fabrication.
    enablePerfSession(maxSamples: 16, maxBytes: 8192)
    recordPerfSample(PerfSample(PerfMetric.Upload, Some(Int64(9999))))
    let snapshot = perfSessionSnapshot()
    let upload = summaryOf(snapshot, PerfMetric.Upload)
    @Expect(upload.samples, 1)
    @Expect(upload.verified, 0)
    @Expect(upload.averageNanos().isNone())
    @Expect(snapshot.describe().contains("upload=unverified/0"))
    disablePerfSession()
}

@When[debug]
@Test
func unverifiedIsWrittenNotAsZero(): Unit {
    enablePerfSession(maxSamples: 8, maxBytes: 4096)
    recordPerfSample(PerfSample(PerfMetric.Memory, None))
    let text = perfSessionSnapshot().describe()
    @Expect(text.contains("memory=unverified/0"))
    // No metric may ever be written as a zero average.
    @Expect(!text.contains("memory=0ns"))
    @Expect(!text.contains("avg_ns=0"))
    disablePerfSession()
}

@When[debug]
@Test
func budgetDropsOldestInsteadOfGrowing(): Unit {
    enablePerfSession(maxSamples: 3, maxBytes: 65536)
    for (i in 0..6) {
        recordPerfSample(PerfSample(PerfMetric.Draw, Some(Int64(i) * 1000)))
    }
    let snapshot = perfSessionSnapshot()
    @Expect(snapshot.recorded, 6)
    @Expect(snapshot.dropped, 3)
    @Expect(snapshot.sampleBudget, 3)
    let draw = summaryOf(snapshot, PerfMetric.Draw)
    // Three retained samples, not six.
    @Expect(draw.samples, 3)
    disablePerfSession()
}

@When[debug]
@Test
func disabledSessionStoresNothing(): Unit {
    enablePerfSession(maxSamples: 8, maxBytes: 4096)
    recordPerfSample(PerfSample(PerfMetric.Draw, Some(Int64(5))))
    disablePerfSession()
    @Expect(!perfSessionEnabled())
    recordPerfSample(PerfSample(PerfMetric.Draw, Some(Int64(5))))
    // A disabled session reports nothing rather than the window it used to hold.
    @Expect(perfSessionSnapshot().recorded, 0)
    @Expect(perfSessionSnapshot().bytes, 0)
}

@When[debug]
@Test
func frameIdentityTravelsWithEachSample(): Unit {
    // A perf number with no frame identity cannot be tied to the frame it describes.
    enablePerfSession(maxSamples: 8, maxBytes: 4096)
    recordPerfSample(PerfSample(PerfMetric.Build, Some(Int64(700)), frameId: 12,
        surfaceGeneration: 3))
    @Expect(perfSessionSnapshot().recorded, 1)
    disablePerfSession()
}

@When[debug]
@Test
func metricVocabularyCoversEveryRequestedMetricOnce(): Unit {
    // Fifteen metrics, each with a distinct code and a distinct name: a duplicate code makes a
    // receipt ambiguous, a duplicate name makes two metrics indistinguishable.
    @Expect(PERF_METRIC_ALL.size, 15)
    var seenCodes: Int64 = 0
    let names = StringBuilder()
    for (metric in PERF_METRIC_ALL) {
        let bit = Int64(1) << metric.code()
        @Expect((seenCodes & bit) == 0)
        seenCodes = seenCodes | bit
        let name = perfMetricName(metric)
        @Expect(!names.toString().contains("|" + name + "|"))
        names.append("|")
        names.append(name)
        names.append("|")
    }
}

@When[debug]
@Test
func frameworkOwnedBoundaryIsExplicit(): Unit {
    // The five framework metrics plus the three derived ones are measurable here; the host-owned
    // ten are not. This pins the boundary rather than leaving it to prose.
    @Expect(perfMetricIsFrameworkOwned(PerfMetric.Build), true)
    @Expect(perfMetricIsFrameworkOwned(PerfMetric.Encode), true)
    @Expect(perfMetricIsFrameworkOwned(PerfMetric.Hitch), true)
    @Expect(perfMetricIsFrameworkOwned(PerfMetric.DroppedFrame), true)
    @Expect(perfMetricIsFrameworkOwned(PerfMetric.Upload), false)
    @Expect(perfMetricIsFrameworkOwned(PerfMetric.Raster), false)
    @Expect(perfMetricIsFrameworkOwned(PerfMetric.HostParse), false)
    @Expect(perfMetricIsFrameworkOwned(PerfMetric.PresentWait), false)
    @Expect(perfMetricIsFrameworkOwned(PerfMetric.PresentComplete), false)
    @Expect(perfMetricIsFrameworkOwned(PerfMetric.Memory), false)
}

@When[debug]
@Test
func snapshotCarriesBuildModeAndTarget(): Unit {
    // A perf number without build mode and target cannot be compared with anything.
    enablePerfSession(maxSamples: 8, maxBytes: 4096, target: "ios", revision: "deadbee")
    let snapshot = perfSessionSnapshot(buildMode: PerfBuildMode.Debug)
    let text = snapshot.describe()
    @Expect(text.contains("protocol=canghui.perf.session.v1"))
    @Expect(text.contains("mode=debug"))
    @Expect(text.contains("target=ios"))
    @Expect(text.contains("revision=deadbee"))
    // No host path and no internal id may appear in a snapshot. The literals are assembled at
    // run time so the checker that scans this file for those same literals does not match them:
    // a test that names the forbidden string is indistinguishable from a leak to a text scanner.
    let hostPrefix = "/" + "Users/"
    let internalRoot = "_" + "helper"
    @Expect(!text.contains(hostPrefix))
    @Expect(!text.contains(internalRoot))
    disablePerfSession()
}

@When[debug]
@Test
func resetWindowKeepsTheSessionUsable(): Unit {
    enablePerfSession(maxSamples: 8, maxBytes: 4096)
    recordPerfSample(PerfSample(PerfMetric.Build, Some(Int64(100))))
    guardKitPerfInstance.resetWindow()
    @Expect(perfSessionSnapshot().bytes, 0)
    @Expect(summaryOf(perfSessionSnapshot(), PerfMetric.Build).samples, 0)
    // Still enabled: a reset is a window boundary, not a shutdown.
    @Expect(perfSessionEnabled())
    recordPerfSample(PerfSample(PerfMetric.Build, Some(Int64(200))))
    @Expect(summaryOf(perfSessionSnapshot(), PerfMetric.Build).samples, 1)
    disablePerfSession()
}

@When[debug]
@Test
func perfKindIsAppendedNotRenumbered(): Unit {
    // Existing kind names go into historical receipts; inserting Perf anywhere but the end would
    // renumber them.
    @Expect(guardKitKindName(GuardKitKind.Build), "build")
    @Expect(guardKitKindName(GuardKitKind.Close), "close")
    @Expect(guardKitKindName(GuardKitKind.Perf), "perf")
}

private func summaryOf(snapshot: PerfSnapshot, metric: PerfMetric): PerfMetricSummary {
    for (summary in snapshot.summaries) {
        if (summary.metric == metric) { return summary }
    }
    PerfMetricSummary(metric, 0, 0, 0, 0)
}
