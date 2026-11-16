package chui.diagnostic

@When[debug]
@Test
func guardKitStaysDisabledUntilEnabled(): Unit {
    disableGuardKit()
    @Expect(guardKitEnabled(), false)
    recordGuardKitEvent(GuardKitKind.Build, "framework")
    @Expect(guardKitCounters().recorded, 0)
    enableGuardKit(maxEvents: 8, maxBytes: 4096)
    @Expect(guardKitEnabled(), true)
    recordGuardKitEvent(GuardKitKind.Build, "framework", detail: "chui")
    @Expect(guardKitCounters().recorded, 1)
    @Expect(guardKitCounters().bytes > 0, true)
    disableGuardKit()
    @Expect(guardKitCounters().bytes, 0)
}

@When[debug]
@Test
func guardKitDropsOldestEventsBeyondCapacity(): Unit {
    enableGuardKit(maxEvents: 3, maxBytes: 65536)
    for (i in 0..5) {
        recordGuardKitEvent(GuardKitKind.Frame, "present", code: i)
    }
    let counters = guardKitCounters()
    @Expect(counters.recorded, 5)
    @Expect(counters.dropped >= 2, true)
    let snapshot = guardKitSnapshotJson()
    @Expect(snapshot.contains("\"seq\":5"), true)
    @Expect(snapshot.contains("\"seq\":3"), true)
    @Expect(snapshot.contains("\"seq\":1,"), false)
    disableGuardKit()
}

@When[debug]
@Test
func guardKitRejectsOversizedPayloadsAndBoundsDetail(): Unit {
    enableGuardKit(maxEvents: 8, maxBytes: 1024)
    var long = ""
    for (_ in 0..200) { long += "ab cd " }
    recordGuardKitEvent(GuardKitKind.Error, "decode", detail: long)
    let snapshot = guardKitSnapshotJson()
    @Expect(snapshot.contains("…"), true)
    @Expect(snapshot.size < 1024, true)
    // Byte pressure evicts the oldest events instead of growing the store.
    enableGuardKit(maxEvents: 100, maxBytes: 1024)
    for (i in 0..40) { recordGuardKitEvent(GuardKitKind.Frame, "present", code: i, detail: long) }
    let counters = guardKitCounters()
    @Expect(counters.dropped > 0, true)
    @Expect(counters.bytes <= 1024, true)
    disableGuardKit()
}

@When[debug]
@Test
func guardKitRedactsPrivatePathsAndCredentials(): Unit {
    @Expect(guardKitRedact("/Users/alice/Pictures/a.png", 120), "<path>")
    @Expect(guardKitRedact("/home/bob/x.log tail", 120), "<path> tail")
    @Expect(guardKitRedact("token=abcdef123456", 120), "<redacted>")
    @Expect(guardKitRedact("Authorization: Bearer abc", 120), "<redacted> Bearer abc")
    let opaque = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
    @Expect(guardKitRedact(opaque, 120), "<token>")
    @Expect(guardKitRedact("short 0123456789abcdef", 120), "short 0123456789abcdef")
}

@When[debug]
@Test
func guardKitLabelsStayIdentifierSafe(): Unit {
    @Expect(guardKitSafeLabel("window/main #1", 64), "windowmain1")
    @Expect(guardKitSafeLabel("a:b-c.d_e", 64), "a:b-c.d_e")
    @Expect(guardKitSafeLabel("abcdef", 3), "abc")
    @Expect(guardKitSafeLabel("///", 64), "")
}

@When[debug]
@Test
func guardKitSnapshotIsStructuredAndEscaped(): Unit {
    enableGuardKit(maxEvents: 8, maxBytes: 65536)
    recordGuardKitEvent(GuardKitKind.Window, "create", code: 1, detail: "a\"b", correlation: "w1")
    let snapshot = guardKitSnapshotJson()
    @Expect(snapshot.startsWith("{\"protocol\":\"canghui.guard-kit.v0\""), true)
    @Expect(snapshot.contains("\"kind\":\"window\""), true)
    @Expect(snapshot.contains("\"correlation\":\"w1\""), true)
    @Expect(snapshot.contains("a\\\"b"), true)
    disableGuardKit()
}
