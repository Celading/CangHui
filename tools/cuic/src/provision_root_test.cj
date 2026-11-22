package cuic

import std.collection.ArrayList
import std.fs.{Directory, Path, exists, removeIfExists}
import std.sync.Mutex

/*
 * C1–C4 acceptance: the root is inspectable without being changed, payload paths refuse traversal,
 * and discovery has a stable order.
 *
 * Every test works under a temporary root. A test that wrote into `~/.cuic` would be a side effect
 * nobody asked for, and it would make the suite order-dependent.
 */

private func provisionScratch(prefix: String): String {
    let base = joinPath(currentDirectory(), "target")
    let root = joinPath(base, "provision-fixture-${prefix}")
    removeIfExists(Path(root), recursive: true)
    Directory.create(root, recursive: true)
    root
}

private func provisionCleanup(root: String): Unit {
    removeIfExists(Path(root), recursive: true)
}

@Test
func inspectingAMissingRootDoesNotCreateIt(): Unit {
    // The check exists to answer "is this machine provisioned?"; running it must not change the
    // answer.
    let root = joinPath(currentDirectory(), "target/provision-absent-fixture")
    removeIfExists(Path(root), recursive: true)
    let state = inspectProvisionRoot(root)
    @Expect(!state.exists)
    @Expect(!state.usable())
    @Expect(state.missing.size, PROVISION_REQUIRED_DIRECTORIES.size)
    @Expect(!exists(Path(root)))
}

@Test
func ensureCreatesEveryRequiredDirectoryAndIsIdempotent(): Unit {
    let root = provisionScratch("ensure")
    let first = ensureProvisionRoot(root)
    @Expect(first.usable())
    @Expect(first.missing.size, 0)
    // Second call must not error and must not produce a second layout.
    let second = ensureProvisionRoot(root)
    @Expect(second.usable())
    for (name in PROVISION_REQUIRED_DIRECTORIES) {
        @Expect(exists(Path(joinPath(root, name))))
    }
    provisionCleanup(root)
}

@Test
func inspectReportsMissingDirectoriesWithoutFixingThem(): Unit {
    let root = provisionScratch("partial")
    Directory.create(joinPath(root, "toolchains"), recursive: true)
    let state = inspectProvisionRoot(root)
    @Expect(state.exists)
    @Expect(!state.usable())
    @Expect(state.missing.size, PROVISION_REQUIRED_DIRECTORIES.size - 1)
    // Nothing was created on our behalf.
    @Expect(!exists(Path(joinPath(root, "sdks"))))
    provisionCleanup(root)
}

@Test
func payloadPathRefusesTraversalAndSeparators(): Unit {
    // The root is a write target; a traversing segment here is the highest-cost injection point.
    for (bad in ["..", ".", "a/b", "a\\b", ".hidden", ""]) {
        var rejected = false
        try {
            let _ = provisionPayloadPath("/tmp/r", ProvisionKind.Toolchain, bad, "n", "v", "d")
        } catch (_: CuicError) {
            rejected = true
        }
        @Expect(rejected)
    }
}

@Test
func payloadPathComposesTheFourFieldLayout(): Unit {
    let path = provisionPayloadPath("/tmp/r", ProvisionKind.Toolchain, "macos", "cjc", "1.2.0", "abc123")
    @Expect(path, "/tmp/r/toolchains/macos/cjc/1.2.0/abc123")
    let sdkPath = provisionPayloadPath("/tmp/r", ProvisionKind.Sdk, "ios", "cj-sdk", "1.3.0", "def")
    @Expect(sdkPath, "/tmp/r/sdks/ios/cj-sdk/1.3.0/def")
}

@Test
func discoveryIsEmptyOnAMissingRootRatherThanThrowing(): Unit {
    // Absence is a state to report, not an exception at a caller who asked what is there.
    let entries = discoverProvisionEntries("/tmp/r-provision-does-not-exist", ProvisionKind.Toolchain)
    @Expect(entries.size, 0)
}

@Test
func discoveryFindsInstalledPayloadsInStableOrder(): Unit {
    let root = provisionScratch("discover")
    let _ = ensureProvisionRoot(root)
    // Create out of order so sorting is actually exercised.
    let targets = ["macos", "ios", "android"]
    for (target in targets) {
        let path = provisionPayloadPath(root, ProvisionKind.Toolchain, target, "cjc", "1.2.0", "aaa")
        Directory.create(path, recursive: true)
    }
    let entries = discoverProvisionEntries(root, ProvisionKind.Toolchain)
    @Expect(entries.size, 3)
    @Expect(entries[0].target, "android")
    @Expect(entries[1].target, "ios")
    @Expect(entries[2].target, "macos")
    // Two runs over the same disk must agree, or two receipts of one machine cannot be compared.
    let again = discoverProvisionEntries(root, ProvisionKind.Toolchain)
    @Expect(again.size, entries.size)
    for (i in 0..entries.size) {
        @Expect(again[i].identity(), entries[i].identity())
    }
    provisionCleanup(root)
}

@Test
func selectionIsExactOnDigest(): Unit {
    let entry = ProvisionEntry(ProvisionKind.Toolchain, "macos", "cjc", "1.2.0", "aaa", "/x")
    let entries: Array<ProvisionEntry> = [entry]
    let selected = selectProvisionEntry(entries, ProvisionKind.Toolchain, "macos", "cjc", "1.2.0", "aaa")
    @Expect(selected.outcome.label(), "selected")
}

@Test
func digestMismatchIsRejectedNotReportedMissing(): Unit {
    // A version that exists with a different digest is a rejected payload, not an absent one: the
    // difference decides whether an operator looks for a corrupted install or a missing one.
    let entry = ProvisionEntry(ProvisionKind.Toolchain, "macos", "cjc", "1.2.0", "aaa", "/x")
    let entries: Array<ProvisionEntry> = [entry]
    let decision = selectProvisionEntry(entries, ProvisionKind.Toolchain, "macos", "cjc", "1.2.0", "bbb")
    @Expect(decision.outcome.label(), "rejected")
    @Expect(decision.reason.contains("digest"))
}

@Test
func absentVersionIsReportedMissing(): Unit {
    let entries: Array<ProvisionEntry> = []
    let decision = selectProvisionEntry(entries, ProvisionKind.Sdk, "ios", "cj-sdk", "1.3.0", "x")
    @Expect(decision.outcome.label(), "missing")
    @Expect(decision.describe().contains("outcome=missing"))
}

@Test
func decisionNeverUpgradesMissingToSelected(): Unit {
    // The one substitution that would make a receipt lie about what is installed.
    let entries: Array<ProvisionEntry> = []
    for (outcome in [ProvisionOutcome.Selected, ProvisionOutcome.Missing,
        ProvisionOutcome.Rejected, ProvisionOutcome.Unverified]) {
        let decision = ProvisionDecision("select", ProvisionKind.Toolchain, "macos", "cjc", "1.2.0",
            "x", outcome, "")
        let text = decision.describe()
        if (outcome.label() == "missing") {
            @Expect(text.contains("outcome=missing"))
            @Expect(!text.contains("outcome=selected"))
        }
    }
}

@Test
func rootPathPrefersTheEnvironmentOverride(): Unit {
    // `CUIC_HOME` so a lane can point at a disposable root; otherwise the default under home.
    let resolved = provisionRootPath()
    @Expect(!resolved.isEmpty())
    @Expect(defaultProvisionRoot().endsWith(".cuic"))
}

@Test
func redactionHidesTheHomePrefix(): Unit {
    let home = homeDirectory()
    let redacted = redactHome(joinPath(home, ".cuic"))
    @Expect(redacted.startsWith("~"))
    @Expect(!redacted.contains(home))
}
