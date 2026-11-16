package chui.diagnostic

// Release builds carry no GuardKit: no event store, no protocol string, no
// redaction tables. Callers compile against the same signatures and get a
// disabled, allocation-free surface.

@When[!debug]
public func guardKitEnabled(): Bool { false }

@When[!debug]
public func enableGuardKit(maxEvents!: Int64 = 0, maxBytes!: Int64 = 0): Unit {
    if (maxEvents > 0 || maxBytes > 0) { () }
}

@When[!debug]
public func disableGuardKit(): Unit {}

@When[!debug]
public func clearGuardKit(): Unit {}

@When[!debug]
public func guardKitCounters(): GuardKitCounters { GuardKitCounters(0, 0, 0, 0) }

@When[!debug]
public func guardKitSnapshotJson(): String { "" }

@When[!debug]
public func recordGuardKitEvent(kind: GuardKitKind, name: String, code!: Int64 = 0,
    detail!: String = "", correlation!: String = ""): Unit {
    if (code != 0 || !name.isEmpty() || !detail.isEmpty() || !correlation.isEmpty()) { () }
}
