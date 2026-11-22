package chui.diagnostic

// Release builds carry no perf session: no sample store, no protocol string, no overlay state.
// Callers compile against the same signatures and get a disabled, allocation-free surface.
//
// The snapshot is still returned, but it is empty and names no target or revision: a release
// binary that printed a perf protocol string would advertise a capability it does not have.

@When[!debug]
public func enablePerfSession(maxSamples!: Int64 = 0, maxBytes!: Int64 = 0,
    target!: String = "", revision!: String = ""): Unit {
    if (maxSamples > 0 || maxBytes > 0 || !target.isEmpty() || !revision.isEmpty()) { () }
}

@When[!debug]
public func disablePerfSession(): Unit {}

@When[!debug]
public func perfSessionEnabled(): Bool { false }

@When[!debug]
public func recordPerfSample(record: PerfSample): Unit {
    let _ = record
}

@When[!debug]
public func perfSessionSnapshot(buildMode!: PerfBuildMode = PerfBuildMode.Release): PerfSnapshot {
    PerfSnapshot(buildMode, "", "", 0, 0, 0, 0, Array<PerfMetricSummary>())
}
